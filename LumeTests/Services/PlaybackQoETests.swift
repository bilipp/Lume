//
//  PlaybackQoETests.swift
//  LumeTests
//
//  Correctness of the QoE accounting — the counters that answer "how slow is
//  startup for real users". Each test uses its own `UserDefaults` suite so these
//  never race the singleton (or each other) through `UserDefaults.standard`.
//

import Foundation
@testable import Lume
import Testing

@MainActor
struct PlaybackQoETests {
    /// A tracker backed by a throwaway suite.
    private func makeTracker() -> (qoe: PlaybackQoE, suiteName: String) {
        let suiteName = "PlaybackQoETests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        return (PlaybackQoE(defaults: defaults), suiteName)
    }

    private func tearDown(_ suiteName: String) {
        UserDefaults.standard.removePersistentDomain(forName: suiteName)
    }

    @Test
    func `a completed startup records one session and one join time`() {
        let (qoe, suite) = makeTracker()
        defer { tearDown(suite) }

        qoe.beginStartup(engine: .ksPlayer, isLive: true)
        qoe.noteFirstFrame()

        let stats = qoe.summary.engines[PlayerEngineKind.ksPlayer.rawValue]
        #expect(stats?.sessions == 1)
        #expect(stats?.firstFrames == 1)
        #expect((stats?.lastJoinTime ?? -1) >= 0)
        #expect(stats?.exitsBeforeVideoStart == 0)
    }

    @Test
    func `join time is recorded once even if the engine reports the first frame twice`() {
        let (qoe, suite) = makeTracker()
        defer { tearDown(suite) }

        qoe.beginStartup(engine: .avPlayer, isLive: false)
        qoe.noteFirstFrame()
        qoe.noteFirstFrame()
        qoe.noteFirstFrame()

        #expect(qoe.summary.engines[PlayerEngineKind.avPlayer.rawValue]?.firstFrames == 1)
    }

    @Test
    func `sessions on AetherEngine are tallied under its own engine key`() {
        let (qoe, suite) = makeTracker()
        defer { tearDown(suite) }

        qoe.beginStartup(engine: .aetherEngine, isLive: true)
        qoe.noteFirstFrame()
        qoe.endSession()

        #expect(qoe.summary.engines[PlayerEngineKind.aetherEngine.rawValue]?.firstFrames == 1)
        #expect(qoe.summary.engines[PlayerEngineKind.lumeEngine.rawValue] == nil)
    }

    @Test
    func `abandoning a stream before the first frame counts as an exit before video start`() {
        let (qoe, suite) = makeTracker()
        defer { tearDown(suite) }

        qoe.beginStartup(engine: .vlcKit, isLive: true)
        qoe.endSession()

        let stats = qoe.summary.engines[PlayerEngineKind.vlcKit.rawValue]
        #expect(stats?.exitsBeforeVideoStart == 1)
        #expect(stats?.firstFrames == 0)
        #expect(stats?.watchedSeconds == 0)
    }

    @Test
    func `stalls before the first frame are join time, not rebuffering`() {
        let (qoe, suite) = makeTracker()
        defer { tearDown(suite) }

        qoe.beginStartup(engine: .ksPlayer, isLive: true)
        // Startup buffering — the spinner before any frame arrives.
        qoe.noteStallBegan()
        qoe.noteStallEnded()
        qoe.noteFirstFrame()

        #expect(qoe.summary.engines[PlayerEngineKind.ksPlayer.rawValue]?.rebuffers == 0)
    }

    @Test
    func `a mid-stream stall is counted once it clears`() {
        let (qoe, suite) = makeTracker()
        defer { tearDown(suite) }

        qoe.beginStartup(engine: .ksPlayer, isLive: true)
        qoe.noteFirstFrame()
        qoe.noteStallBegan()
        // A repeated "still stalled" signal must not double-count.
        qoe.noteStallBegan()
        qoe.noteStallEnded()

        let stats = qoe.summary.engines[PlayerEngineKind.ksPlayer.rawValue]
        #expect(stats?.rebuffers == 1)
        #expect((stats?.rebufferSeconds ?? -1) >= 0)
    }

    @Test
    func `an unclosed stall is still accounted for when the session ends`() {
        let (qoe, suite) = makeTracker()
        defer { tearDown(suite) }

        qoe.beginStartup(engine: .lumeEngine, isLive: true)
        qoe.noteFirstFrame()
        qoe.noteStallBegan()
        qoe.endSession()

        #expect(qoe.summary.engines[PlayerEngineKind.lumeEngine.rawValue]?.rebuffers == 1)
    }

    @Test
    func `restarting startup without ending the session closes the previous one`() {
        let (qoe, suite) = makeTracker()
        defer { tearDown(suite) }

        // A live-channel zap: the engine begins a new attempt without a teardown.
        qoe.beginStartup(engine: .ksPlayer, isLive: true)
        qoe.noteFirstFrame()
        qoe.beginStartup(engine: .ksPlayer, isLive: true)
        qoe.noteFirstFrame()

        let stats = qoe.summary.engines[PlayerEngineKind.ksPlayer.rawValue]
        #expect(stats?.sessions == 2)
        #expect(stats?.firstFrames == 2)
    }

    @Test
    func `startup failures and engine fallbacks are counted separately`() {
        let (qoe, suite) = makeTracker()
        defer { tearDown(suite) }

        qoe.beginStartup(engine: .ksPlayer, isLive: true)
        qoe.noteStartupFailure()
        qoe.noteEngineFallback(to: .vlcKit)

        #expect(qoe.summary.engines[PlayerEngineKind.ksPlayer.rawValue]?.startupFailures == 1)
        #expect(qoe.summary.engineFallbacks == 1)
    }

    @Test
    func `counters survive a restart through the persisted summary`() throws {
        let suiteName = "PlaybackQoETests-\(UUID().uuidString)"
        defer { tearDown(suiteName) }
        let defaults = try #require(UserDefaults(suiteName: suiteName))

        let first = PlaybackQoE(defaults: defaults)
        first.beginStartup(engine: .ksPlayer, isLive: false)
        first.noteFirstFrame()

        let second = PlaybackQoE(defaults: defaults)
        #expect(second.summary.engines[PlayerEngineKind.ksPlayer.rawValue]?.firstFrames == 1)
    }

    @Test
    func `rebuffer ratio is nil until something has been watched`() {
        var stats = EngineQoEStats()
        #expect(stats.rebufferRatio == nil)

        stats.watchedSeconds = 100
        stats.rebufferSeconds = 5
        #expect(stats.rebufferRatio == 0.05)
    }

    @Test
    func `reset clears every counter`() {
        let (qoe, suite) = makeTracker()
        defer { tearDown(suite) }

        qoe.beginStartup(engine: .ksPlayer, isLive: true)
        qoe.noteFirstFrame()
        qoe.reset()

        #expect(qoe.summary.engines.isEmpty)
        #expect(qoe.summary.totalSessions == 0)
    }

    // MARK: - Suspension holders

    @Test
    func `suspension lasts until every holder has resumed`() {
        let (qoe, suite) = makeTracker()
        defer { tearDown(suite) }

        qoe.suspend(for: "a")
        qoe.suspend(for: "b")
        qoe.resume(for: "a")
        #expect(qoe.isSuspended)

        qoe.resume(for: "b")
        #expect(!qoe.isSuspended)
    }

    @Test
    func `suspending twice and resuming twice is harmless`() {
        let (qoe, suite) = makeTracker()
        defer { tearDown(suite) }

        qoe.suspend(for: "a")
        qoe.suspend(for: "a")
        qoe.resume(for: "a")
        #expect(!qoe.isSuspended)

        qoe.resume(for: "a")
        qoe.resume(for: "never-suspended")
        #expect(!qoe.isSuspended)

        qoe.suspend(for: "b")
        #expect(qoe.isSuspended)
    }

    @Test
    func `a session started while suspended records nothing`() {
        let (qoe, suite) = makeTracker()
        defer { tearDown(suite) }

        qoe.suspend(for: "multi-view")
        qoe.beginStartup(engine: .ksPlayer, isLive: true)
        qoe.noteFirstFrame()
        qoe.resume(for: "multi-view")

        #expect(qoe.summary.totalSessions == 0)
    }

    // MARK: - Cast handoff

    @Test
    func `handing off before the first frame drops the session instead of counting an exit`() {
        let (qoe, suite) = makeTracker()
        defer { tearDown(suite) }

        qoe.beginStartup(engine: .ksPlayer, isLive: true)
        qoe.suspend(for: "cast", handingOff: true)

        let stats = qoe.summary.engines[PlayerEngineKind.ksPlayer.rawValue]
        #expect(stats?.sessions == 0)
        #expect(stats?.exitsBeforeVideoStart == 0)
        #expect(stats?.startupFailures == 0)
    }

    @Test
    func `handing off after the first frame keeps the session and its watch time`() {
        let (qoe, suite) = makeTracker()
        defer { tearDown(suite) }

        qoe.beginStartup(engine: .avPlayer, isLive: false)
        qoe.noteFirstFrame()
        qoe.noteStallBegan()
        qoe.suspend(for: "cast", handingOff: true)

        let stats = qoe.summary.engines[PlayerEngineKind.avPlayer.rawValue]
        #expect(stats?.sessions == 1)
        #expect(stats?.firstFrames == 1)
        #expect(stats?.rebuffers == 1)
        #expect(stats?.exitsBeforeVideoStart == 0)
        #expect((stats?.watchedSeconds ?? -1) >= 0)
    }

    @Test
    func `the engine torn down for a cast is neither an exit nor a startup failure`() {
        let (qoe, suite) = makeTracker()
        defer { tearDown(suite) }

        qoe.beginStartup(engine: .ksPlayer, isLive: true)
        qoe.suspend(for: "cast", handingOff: true)
        #expect(qoe.isSuspended)
        // The engine view's teardown and its startup watchdog, mid-cast.
        qoe.noteStartupFailure()
        qoe.endSession()
        qoe.resume(for: "cast")
        #expect(!qoe.isSuspended)

        // Local playback resumes once the cast ends.
        qoe.beginStartup(engine: .ksPlayer, isLive: true)
        qoe.noteFirstFrame()
        qoe.endSession()

        let stats = qoe.summary.engines[PlayerEngineKind.ksPlayer.rawValue]
        #expect(stats?.sessions == 1)
        #expect(stats?.firstFrames == 1)
        #expect(stats?.exitsBeforeVideoStart == 0)
        #expect(stats?.startupFailures == 0)
    }

    @Test
    func `a handoff under another owner's suspension leaves the session open`() {
        let (qoe, suite) = makeTracker()
        defer { tearDown(suite) }

        qoe.suspend(for: "multi-view")
        qoe.suspend(for: "cast", handingOff: true)
        qoe.resume(for: "cast")

        #expect(qoe.isSuspended)
    }

    // MARK: - Viewer pause and timeshift seeks

    /// A tracker on a scratch suite whose clock the test moves by hand.
    private func makeClockedTracker() -> (qoe: PlaybackQoE, clock: TestClock, suiteName: String) {
        let suiteName = "PlaybackQoETests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let clock = TestClock()
        return (PlaybackQoE(defaults: defaults, now: { clock.now }), clock, suiteName)
    }

    @Test
    func `pausing and resuming live adds no rebuffer and no watch time`() {
        let (qoe, clock, suite) = makeClockedTracker()
        defer { tearDown(suite) }

        qoe.beginStartup(engine: .aetherEngine, isLive: true)
        qoe.noteFirstFrame()
        clock.advance(10)
        qoe.noteUserPause()
        // The engine reports nothing a stall could be read from while paused.
        qoe.noteStallBegan()
        clock.advance(600)
        qoe.noteUserResume()
        // The refill after the resume is the viewer's.
        qoe.noteStallBegan()
        clock.advance(2)
        qoe.noteStallEnded()
        clock.advance(8)
        qoe.endSession()

        let stats = qoe.summary.engines[PlayerEngineKind.aetherEngine.rawValue]
        #expect(stats?.rebuffers == 0)
        #expect(stats?.rebufferSeconds == 0)
        #expect(stats?.watchedSeconds == 20)
    }

    @Test
    func `a pause before the first frame is not join time`() {
        let (qoe, clock, suite) = makeClockedTracker()
        defer { tearDown(suite) }

        qoe.beginStartup(engine: .aetherEngine, isLive: true)
        clock.advance(1)
        qoe.noteUserPause()
        clock.advance(30)
        qoe.noteUserResume()
        clock.advance(1)
        qoe.noteFirstFrame()

        #expect(qoe.summary.engines[PlayerEngineKind.aetherEngine.rawValue]?.lastJoinTime == 2)
    }

    @Test
    func `buffering after a seek inside the live window is not a stall`() {
        let (qoe, clock, suite) = makeClockedTracker()
        defer { tearDown(suite) }

        qoe.beginStartup(engine: .aetherEngine, isLive: true)
        qoe.noteFirstFrame()
        clock.advance(5)
        qoe.noteTimeshiftSeek()
        qoe.noteStallBegan()
        clock.advance(3)
        qoe.noteStallEnded()
        qoe.endSession()

        let stats = qoe.summary.engines[PlayerEngineKind.aetherEngine.rawValue]
        #expect(stats?.rebuffers == 0)
        #expect(stats?.rebufferSeconds == 0)
    }

    @Test
    func `a real stall after the seek has settled still counts`() {
        let (qoe, clock, suite) = makeClockedTracker()
        defer { tearDown(suite) }

        qoe.beginStartup(engine: .aetherEngine, isLive: true)
        qoe.noteFirstFrame()
        qoe.noteTimeshiftSeek()
        // The engine plays again: the seek's refill is over.
        qoe.noteStallEnded()
        clock.advance(5)
        qoe.noteStallBegan()
        clock.advance(4)
        qoe.noteStallEnded()

        let stats = qoe.summary.engines[PlayerEngineKind.aetherEngine.rawValue]
        #expect(stats?.rebuffers == 1)
        #expect(stats?.rebufferSeconds == 4)
    }

    @Test
    func `a stall under way when the viewer pauses counts only up to the pause`() {
        let (qoe, clock, suite) = makeClockedTracker()
        defer { tearDown(suite) }

        qoe.beginStartup(engine: .aetherEngine, isLive: true)
        qoe.noteFirstFrame()
        qoe.noteStallBegan()
        clock.advance(3)
        qoe.noteUserPause()
        clock.advance(120)
        qoe.noteStallEnded()
        qoe.endSession()

        let stats = qoe.summary.engines[PlayerEngineKind.aetherEngine.rawValue]
        #expect(stats?.rebuffers == 1)
        #expect(stats?.rebufferSeconds == 3)
        #expect(stats?.watchedSeconds == 3)
    }

    @Test
    func `a long pause on live leaves the session healthy`() {
        let (qoe, clock, suite) = makeClockedTracker()
        defer { tearDown(suite) }

        let opening = PlaybackHealthSnapshot(qoe.summary)
        qoe.beginStartup(engine: .aetherEngine, isLive: true)
        qoe.noteFirstFrame()
        clock.advance(40)
        qoe.noteUserPause()
        clock.advance(3600)
        qoe.noteUserResume()
        qoe.noteStallBegan()
        clock.advance(5)
        qoe.noteStallEnded()
        clock.advance(40)
        qoe.endSession()

        let verdict = PlaybackSessionHealth.verdict(from: opening, to: PlaybackHealthSnapshot(qoe.summary))
        #expect(verdict == .healthy)
    }

    @Test
    func `real stalls still make a live session unhealthy`() {
        let (qoe, clock, suite) = makeClockedTracker()
        defer { tearDown(suite) }

        let opening = PlaybackHealthSnapshot(qoe.summary)
        qoe.beginStartup(engine: .aetherEngine, isLive: true)
        qoe.noteFirstFrame()
        clock.advance(60)
        qoe.noteStallBegan()
        clock.advance(20)
        qoe.noteStallEnded()
        clock.advance(20)
        qoe.endSession()

        let verdict = PlaybackSessionHealth.verdict(from: opening, to: PlaybackHealthSnapshot(qoe.summary))
        #expect(verdict == .unhealthy(.rebuffering))
    }

    @Test
    func `every suspension advances the epoch`() {
        let (qoe, suite) = makeTracker()
        defer { tearDown(suite) }
        let start = qoe.suspensionEpoch

        qoe.suspend(for: "cast", handingOff: true)
        qoe.resume(for: "cast")

        #expect(qoe.suspensionEpoch == start + 1)
    }
}

/// A hand-moved clock for the pause and seek accounting.
private final class TestClock {
    private(set) var now = Date(timeIntervalSinceReferenceDate: 0)

    func advance(_ seconds: TimeInterval) {
        now = now.addingTimeInterval(seconds)
    }
}
