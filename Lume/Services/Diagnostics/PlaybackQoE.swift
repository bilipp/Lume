//
//  PlaybackQoE.swift
//  Lume
//
//  Quality-of-experience accounting for playback — the metric set video
//  services actually measure, rather than CPU time:
//
//  * **Join time** (time-to-first-frame): playback requested → first frame
//    rendered, per engine. This is the number behind "streams take ages to
//    start".
//  * **Rebuffer ratio**: seconds stalled mid-stream over seconds watched.
//  * **Exit before video start**: sessions the user abandoned while still
//    spinning — the harshest signal that startup is too slow.
//  * **Startup failures / engine fallbacks**: how often the preferred engine
//    can't open a stream and hands off.
//
//  All four engines report into this one object at choke points they already
//  have (`hasStartedPlayback` flipping true, the startup watchdog arming), so
//  the numbers are directly comparable across KSPlayer, VLCKit, AVPlayer and
//  LumeEngine. It also emits the `PlayerStartup` signpost interval, which is
//  what `LumePerformanceTests` and Instruments read.
//
//  Counters are aggregated in memory and flushed to `UserDefaults` at session
//  boundaries only — never periodically. A recurring write during playback is
//  exactly what used to hitch KSPlayer every few seconds.
//

import Foundation
import OSLog

// MARK: - Persisted summary

/// Rolling per-engine startup statistics. Plain values, `nonisolated` so tests
/// and the debug screen can build and inspect one off the main actor.
nonisolated struct EngineQoEStats: Codable, Equatable {
    var sessions = 0
    var firstFrames = 0
    var joinTimeTotal: TimeInterval = 0
    var joinTimeWorst: TimeInterval = 0
    var lastJoinTime: TimeInterval = 0
    var startupFailures = 0
    var exitsBeforeVideoStart = 0
    var rebuffers = 0
    var rebufferSeconds: TimeInterval = 0
    /// Wall-clock seconds since the first frame, summed across sessions. The
    /// denominator for `rebufferRatio` — stall time included, matching how
    /// player analytics vendors report it.
    var watchedSeconds: TimeInterval = 0

    var meanJoinTime: TimeInterval {
        firstFrames > 0 ? joinTimeTotal / Double(firstFrames) : 0
    }

    /// Fraction of watch time spent stalled. `nil` until something was watched.
    var rebufferRatio: Double? {
        watchedSeconds > 0 ? rebufferSeconds / watchedSeconds : nil
    }
}

/// The whole QoE picture, keyed by `PlayerEngineKind.rawValue`.
nonisolated struct PlaybackQoESummary: Codable, Equatable {
    var engines: [String: EngineQoEStats] = [:]
    var engineFallbacks = 0
    var updatedAt: Date?

    var totalSessions: Int {
        engines.values.reduce(0) { $0 + $1.sessions }
    }
}

// MARK: - Tracker

/// Records QoE for the current playback session. `MainActor`-isolated (project
/// default) because every engine reports from the main thread.
@Observable
final class PlaybackQoE {
    static let shared = PlaybackQoE()

    /// Rolling totals, restored from `UserDefaults` at launch.
    private(set) var summary: PlaybackQoESummary

    private static let storageKey = "playbackQoESummary"

    // Current session
    private var engine: PlayerEngineKind?
    private var isLive = false
    private var startupBegan: Date?
    private var firstFrameAt: Date?
    private var stallBegan: Date?
    private var interval: PerfInterval?
    /// The viewer paused. Paused time is neither join time nor watch time,
    /// and nothing that happens while paused is a stall.
    private var userPauseBegan: Date?
    private var pausedBeforeFirstFrame: TimeInterval = 0
    private var pausedSinceFirstFrame: TimeInterval = 0
    /// The viewer resumed or moved inside the live window: the refill that
    /// follows is theirs, not a stall, until the engine plays or pauses again.
    private var awaitsUserRefill = false

    /// Internal rather than private so tests can build an instance backed by a
    /// scratch suite. Sharing `UserDefaults.standard` between a test and the
    /// singleton is a known source of cross-test flakiness in this project.
    init(defaults: UserDefaults = .standard, now: @escaping () -> Date = Date.init) {
        self.defaults = defaults
        self.now = now
        if let data = defaults.data(forKey: Self.storageKey),
           let decoded = try? JSONDecoder().decode(PlaybackQoESummary.self, from: data)
        {
            summary = decoded
        } else {
            summary = PlaybackQoESummary()
        }
    }

    private let defaults: UserDefaults
    private let now: () -> Date

    /// While any owner holds a suspension, every session hook below is a no-op.
    /// The summary models one stream at a time — join time, rebuffer ratio,
    /// exits before video start — so Multi-View, which runs up to four streams
    /// concurrently through the same coordinators, would fill it with
    /// meaningless numbers. Held for the lifetime of `MultiViewScreen` rather
    /// than checked at each call site.
    ///
    /// Keyed by owner so one surface going away can't re-enable QoE under
    /// another that still holds it.
    private var suspensionHolders = SuspensionHolders()

    var isSuspended: Bool {
        suspensionHolders.isActive
    }

    /// Bumped by every `suspend(for:)`, so a bracket that spans one — even one
    /// already resumed — can tell its numbers are incomplete.
    @ObservationIgnored private(set) var suspensionEpoch = 0

    /// `handingOff`: the open session's engine is torn down because the stream
    /// moved elsewhere (a Cast receiver), not abandoned — watch time so far
    /// still counts, and a session without a first frame is dropped rather
    /// than counted as an exit before video start.
    func suspend(for owner: String, handingOff: Bool = false) {
        if handingOff, !isSuspended {
            closeSession(countingExit: false)
        }
        suspensionHolders.insert(owner)
        suspensionEpoch += 1
    }

    func resume(for owner: String) {
        suspensionHolders.remove(owner)
    }

    // MARK: - Session lifecycle

    /// A playback attempt has started: the engine has been handed a URL and the
    /// spinner is up. Opens the `PlayerStartup` interval.
    ///
    /// Safe to call again for a retry or a live-channel swap — the previous
    /// attempt is closed out first, so a zap counts as its own session.
    func beginStartup(engine: PlayerEngineKind, isLive: Bool) {
        guard !isSuspended else { return }
        if startupBegan != nil {
            endSession()
        }
        self.engine = engine
        self.isLive = isLive
        startupBegan = now()
        firstFrameAt = nil
        stallBegan = nil
        resetUserTransport()
        interval = Perf.begin(.playerStartup)
        mutate(engine) { $0.sessions += 1 }
    }

    /// The first frame is on screen. Closes the startup interval and records
    /// join time. Idempotent within a session.
    func noteFirstFrame() {
        guard !isSuspended, let startupBegan, firstFrameAt == nil, let engine else { return }
        let frameTime = now()
        if userPauseBegan != nil {
            closeUserPause()
            userPauseBegan = frameTime
        }
        let joinTime = max(0, frameTime.timeIntervalSince(startupBegan) - pausedBeforeFirstFrame)
        firstFrameAt = frameTime
        if let interval {
            Perf.end(interval)
            self.interval = nil
        }
        mutate(engine) {
            $0.firstFrames += 1
            $0.joinTimeTotal += joinTime
            $0.lastJoinTime = joinTime
            $0.joinTimeWorst = max($0.joinTimeWorst, joinTime)
        }
        let name = engine.rawValue
        let live = isLive
        Logger.performance.log(
            "join time \(joinTime, format: .fixed(precision: 2), privacy: .public)s engine=\(name, privacy: .public) live=\(live, privacy: .public)"
        )
        persist()
    }

    /// A mid-stream stall began (startup buffering doesn't count — that's join
    /// time). No-op before the first frame, while already stalled, while the
    /// viewer has paused, or during the refill after their resume or seek.
    func noteStallBegan() {
        guard !isSuspended, firstFrameAt != nil, stallBegan == nil,
              userPauseBegan == nil, !awaitsUserRefill
        else { return }
        stallBegan = now()
        Perf.event(.playerRebuffer)
    }

    /// The stall cleared, or the engine settled into playing or paused. Adds
    /// any open stall's duration to the rebuffer total.
    func noteStallEnded() {
        awaitsUserRefill = false
        guard !isSuspended, stallBegan != nil else { return }
        closeStall()
        persist()
    }

    /// The viewer paused. A stall already under way ends here; the time
    /// paused counts as neither join time nor watch time.
    func noteUserPause() {
        guard !isSuspended, startupBegan != nil, userPauseBegan == nil else { return }
        if stallBegan != nil {
            closeStall()
            persist()
        }
        awaitsUserRefill = false
        userPauseBegan = now()
    }

    /// The viewer resumed. The refill until the engine plays again is theirs.
    func noteUserResume() {
        guard !isSuspended, startupBegan != nil, userPauseBegan != nil else { return }
        closeUserPause()
        awaitsUserRefill = true
    }

    /// The viewer seeked or skipped inside the live window. The refill until
    /// the engine plays or pauses again is theirs; a stall already under way
    /// ends here.
    func noteTimeshiftSeek() {
        guard !isSuspended, startupBegan != nil else { return }
        if stallBegan != nil {
            closeStall()
            persist()
        }
        awaitsUserRefill = true
    }

    /// The engine gave up before producing a frame.
    func noteStartupFailure() {
        guard !isSuspended, let engine else { return }
        Perf.event(.playerStartupFailure)
        mutate(engine) { $0.startupFailures += 1 }
        persist()
    }

    /// The host is switching to the next engine in the priority list.
    func noteEngineFallback(to next: PlayerEngineKind) {
        guard !isSuspended else { return }
        Perf.event(.playerEngineFallback)
        summary.engineFallbacks += 1
        let previous = engine?.rawValue ?? "none"
        let replacement = next.rawValue
        Logger.performance.log(
            "engine fallback \(previous, privacy: .public) -> \(replacement, privacy: .public)"
        )
        persist()
    }

    /// Playback ended (view torn down, channel closed, app backgrounded). Closes
    /// any open interval and — if no frame ever arrived — counts an exit before
    /// video start.
    func endSession() {
        guard !isSuspended else { return }
        closeSession(countingExit: true)
    }

    private func closeSession(countingExit: Bool) {
        guard let engine, let startupBegan else { return }
        if let interval {
            Perf.end(interval)
            self.interval = nil
        }
        closeStall()
        closeUserPause()
        if let firstFrameAt {
            let watched = max(0, now().timeIntervalSince(firstFrameAt) - pausedSinceFirstFrame)
            mutate(engine) { $0.watchedSeconds += watched }
        } else if !countingExit {
            mutate(engine) { $0.sessions = max(0, $0.sessions - 1) }
        } else {
            let waited = now().timeIntervalSince(startupBegan)
            mutate(engine) { $0.exitsBeforeVideoStart += 1 }
            let name = engine.rawValue
            Logger.performance.log(
                "exit before video start after \(waited, format: .fixed(precision: 1), privacy: .public)s engine=\(name, privacy: .public)"
            )
        }
        self.engine = nil
        self.startupBegan = nil
        firstFrameAt = nil
        stallBegan = nil
        resetUserTransport()
        persist()
    }

    private func closeStall() {
        guard let stallBegan, let engine else { return }
        let seconds = now().timeIntervalSince(stallBegan)
        self.stallBegan = nil
        mutate(engine) {
            $0.rebuffers += 1
            $0.rebufferSeconds += seconds
        }
    }

    private func closeUserPause() {
        guard let userPauseBegan else { return }
        let seconds = max(0, now().timeIntervalSince(userPauseBegan))
        self.userPauseBegan = nil
        if firstFrameAt == nil {
            pausedBeforeFirstFrame += seconds
        } else {
            pausedSinceFirstFrame += seconds
        }
    }

    private func resetUserTransport() {
        userPauseBegan = nil
        pausedBeforeFirstFrame = 0
        pausedSinceFirstFrame = 0
        awaitsUserRefill = false
    }

    // MARK: - Maintenance

    /// Clears every counter (debug screen "Reset statistics").
    func reset() {
        summary = PlaybackQoESummary()
        persist()
    }

    // MARK: - Private

    private func mutate(_ engine: PlayerEngineKind, _ body: (inout EngineQoEStats) -> Void) {
        var stats = summary.engines[engine.rawValue] ?? EngineQoEStats()
        body(&stats)
        summary.engines[engine.rawValue] = stats
    }

    /// Flushed only at boundaries — first frame, stall end, session end — never
    /// on a timer, so playback is never interrupted by our own bookkeeping.
    private func persist() {
        summary.updatedAt = now()
        guard let data = try? JSONEncoder().encode(summary) else { return }
        defaults.set(data, forKey: Self.storageKey)
    }
}
