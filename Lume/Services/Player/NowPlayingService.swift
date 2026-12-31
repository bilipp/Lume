//
//  NowPlayingService.swift
//  Lume
//
//  Publishes the active playback session to the system: `MPNowPlayingInfoCenter`
//  metadata + `MPRemoteCommandCenter` transport on every platform — the lock
//  screen / Control Center player on iOS. On tvOS this is what makes an
//  iPhone's Apple TV remote surface show what Lume is playing.
//
//  One instance serves all four engines. `FullScreenPlayerView` runs a session
//  per active stream; the engine views attach a `Transport` while they are on
//  screen so remote commands can drive whichever engine is playing.
//

import Foundation
import MediaPlayer
import OSLog
import SwiftData
#if os(macOS)
    // `PlatformImage` is `NSImage` here, and `MediaPlayer` does not pull AppKit
    // in the way it pulls UIKit on iOS.
    import AppKit
#endif

final class NowPlayingService {
    static let shared = NowPlayingService()

    /// The engine-agnostic transport surface remote commands drive.
    struct Transport {
        let isPlaying: () -> Bool
        let play: () -> Void
        let pause: () -> Void
        let seek: (TimeInterval) -> Void
        /// Play the stream on `step`'s side — the episode either side of this
        /// one, or the channel one position along the live list — reporting
        /// whether anything actually started. Supplied by the player host, which
        /// owns both the swap and the resolved neighbours; the engine only
        /// carries it here. `nil` where the host offers no in-player navigation.
        var advance: ((PlayerMediaSwapper.Step) -> Bool)?
        /// Whether the live session currently has a rewind window. `nil` for
        /// engines that never keep one.
        var hasTimeshiftWindow: (() -> Bool)?
        /// A relative skip the engine keeps inside the live window.
        var skip: ((TimeInterval) -> Void)?
    }

    /// The stream whose session is currently published, if any. Read by the
    /// `lume://resume` deep-link handler to avoid re-presenting a player that
    /// is already up.
    private(set) var currentMedia: PlayableMedia?

    private var transport: Transport?
    /// Identity of the engine coordinator that attached the current transport.
    /// Engine swaps overlap (the new engine's `onAppear` can precede the old
    /// one's `onDisappear`), so a detach only clears its own attach.
    private var transportOwner: ObjectIdentifier?

    private var clock: PlaybackClock?
    /// The player that published the current session.
    private var sessionOwner = PlaybackOwnership.Owner.none
    private var artwork: MPMediaItemArtwork?
    private var channelName: String?
    private var channelEPG: ChannelEPG?

    private init() {}

    // MARK: - Session lifecycle

    /// Attach the transport of the engine currently on screen. `owner` is the
    /// engine's coordinator, so a stale detach from a torn-down engine can't
    /// drop a newer engine's transport.
    func attachTransport(_ transport: Transport, owner: AnyObject) {
        self.transport = transport
        transportOwner = ObjectIdentifier(owner)
        // An engine swap mid-session tears the old engine down, and KSPlayer's
        // layer deinit strips every target from the shared command center —
        // ours included. Re-registering on each attach keeps commands alive
        // across engine fallbacks.
        if let media = currentMedia {
            registerCommands(for: media)
        }
    }

    func detachTransport(owner: AnyObject) {
        guard transportOwner == ObjectIdentifier(owner) else { return }
        transport = nil
        transportOwner = nil
    }

    /// Publishes `media` for as long as the calling `.task(id:)` lives — the
    /// host cancels and restarts it on every stream swap (channel surf, next
    /// episode). Registers remote commands, publishes metadata + artwork,
    /// and keeps live-TV EPG now/next fresh across programme boundaries.
    func runSession(
        media: PlayableMedia,
        clock: PlaybackClock,
        container: ModelContainer,
        owner: PlaybackOwnership.Owner = .phone
    ) async {
        currentMedia = media
        self.clock = clock
        sessionOwner = owner
        channelName = nil
        channelEPG = nil
        artwork = nil
        PlaybackResumeStore.save(media)
        registerCommands(for: media)
        publish()

        await withTaskGroup(of: Void.self) { group in
            group.addTask { await self.loadArtwork(for: media) }
            if media.isLive {
                group.addTask { await self.refreshEPGLoop(media: media, container: container) }
            }
            group.addTask { await self.samplerLoop() }
        }
    }

    /// `endSession` for the player whose session runs on `clock`. The phone
    /// player and the CarPlay player hand the stream to each other, and the
    /// one leaving must not clear the one taking over.
    func endSession(for clock: PlaybackClock) {
        endSession(if: .session(ObjectIdentifier(clock)))
    }

    /// `endSession` for whatever session `owner` published, for a teardown
    /// that doesn't know its clock.
    func endSession(ownedBy owner: PlaybackOwnership.Owner) {
        endSession(if: .anySession(publishedBy: owner))
    }

    private func endSession(if end: PlaybackOwnership.NowPlayingEnd) {
        guard PlaybackOwnership.endsNowPlaying(
            end, publishedBy: sessionOwner, clock: clock.map(ObjectIdentifier.init)
        ) else { return }
        endSession()
    }

    /// Tear the whole session down: player dismissed. Also snapshots the final
    /// position so `lume://resume` can reopen where playback left off even
    /// after the session is gone.
    private func endSession() {
        if let media = currentMedia {
            let position = clock?.current ?? 0
            PlaybackResumeStore.save(
                !media.isLive && position > 1 ? media.resuming(at: position) : media
            )
        }
        currentMedia = nil
        clock = nil
        sessionOwner = .none
        artwork = nil
        channelEPG = nil
        channelName = nil
        removeCommands()
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        #if os(macOS)
            PlaybackDisplaySleepGuard.shared.release()
        #endif
    }

    // MARK: - Remote commands

    private var commandTargets: [(MPRemoteCommand, Any)] = []

    /// Whether the lock screen should offer next/previous track at all.
    ///
    /// Both halves are required. A stream with no axis (a movie) must not show
    /// the buttons, and neither must a host that supplies no advance handler:
    /// tvOS deliberately hands over a `nil` one — it drives stream changes from
    /// the Siri Remote's own mapping — so enabling on the axis alone advertises
    /// two buttons whose every press can only answer
    /// `.noActionableNowPlayingItem`.
    ///
    /// Split out as a pure function because the service is a `@MainActor`
    /// singleton with no injection seam, and this rule is the part worth
    /// testing.
    nonisolated static func advanceCommandsEnabled(
        for media: PlayableMedia,
        hasAdvanceHandler: Bool
    ) -> Bool {
        hasAdvanceHandler && PlayerItemNavigation.axis(for: media) != nil
    }

    nonisolated struct SeekCommandAvailability: Equatable {
        let changePlaybackPosition: Bool
        let skip: Bool
    }

    /// Which seek commands the lock screen offers. A live session with a rewind
    /// window gets skip back/forward but never a position bar: it is still
    /// published as a live stream, which has no seekable timeline there.
    nonisolated static func seekCommandAvailability(
        for media: PlayableMedia,
        hasTimeshiftWindow: Bool
    ) -> SeekCommandAvailability {
        guard media.isLive else {
            return SeekCommandAvailability(changePlaybackPosition: true, skip: true)
        }
        return SeekCommandAvailability(changePlaybackPosition: false, skip: hasTimeshiftWindow)
    }

    private var hasTimeshiftWindow: Bool {
        transport?.hasTimeshiftWindow?() ?? false
    }

    private func registerCommands(for media: PlayableMedia) {
        removeCommands()
        let center = MPRemoteCommandCenter.shared()

        addTarget(center.playCommand) { [weak self] _ in self?.remotePlay() ?? .commandFailed }
        addTarget(center.pauseCommand) { [weak self] _ in self?.remotePause() ?? .commandFailed }
        addTarget(center.togglePlayPauseCommand) { [weak self] _ in
            guard let self, let transport else { return .noActionableNowPlayingItem }
            return transport.isPlaying() ? remotePause() : remotePlay()
        }

        // Next/previous track: the neighbouring episode, or — on live TV —
        // channel up/down. Configured before the seek commands' early return,
        // which live streams take. A press that finds nothing reports
        // `.noSuchContent`.
        let canAdvance = Self.advanceCommandsEnabled(
            for: media,
            hasAdvanceHandler: transport?.advance != nil
        )
        center.nextTrackCommand.isEnabled = canAdvance
        center.previousTrackCommand.isEnabled = canAdvance
        if canAdvance {
            addTarget(center.nextTrackCommand) { [weak self] _ in self?.remoteAdvance(.next) ?? .commandFailed }
            addTarget(center.previousTrackCommand) { [weak self] _ in self?.remoteAdvance(.previous) ?? .commandFailed }
        }

        let availability = Self.seekCommandAvailability(for: media, hasTimeshiftWindow: hasTimeshiftWindow)
        center.changePlaybackPositionCommand.isEnabled = availability.changePlaybackPosition
        center.skipForwardCommand.isEnabled = availability.skip
        center.skipBackwardCommand.isEnabled = availability.skip

        if availability.changePlaybackPosition {
            addTarget(center.changePlaybackPositionCommand) { [weak self] event in
                guard let self, let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
                return remoteSeek(to: event.positionTime)
            }
        }
        guard availability.skip else { return }
        let skipInterval = NSNumber(value: PlayerSkipInterval.stored().seconds)
        center.skipForwardCommand.preferredIntervals = [skipInterval]
        addTarget(center.skipForwardCommand) { [weak self] event in
            guard let self, let event = event as? MPSkipIntervalCommandEvent else { return .commandFailed }
            return remoteSkip(by: event.interval)
        }
        center.skipBackwardCommand.preferredIntervals = [skipInterval]
        addTarget(center.skipBackwardCommand) { [weak self] event in
            guard let self, let event = event as? MPSkipIntervalCommandEvent else { return .commandFailed }
            return remoteSkip(by: -event.interval)
        }
    }

    private func addTarget(_ command: MPRemoteCommand, handler: @escaping (MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus) {
        command.isEnabled = true
        commandTargets.append((command, command.addTarget(handler: handler)))
    }

    private func removeCommands() {
        for (command, target) in commandTargets {
            command.removeTarget(target)
        }
        commandTargets.removeAll()
    }

    private func remotePlay() -> MPRemoteCommandHandlerStatus {
        guard let transport else { return .noActionableNowPlayingItem }
        if !transport.isPlaying() { transport.play() }
        publishDynamic(forcePlaying: true)
        return .success
    }

    private func remotePause() -> MPRemoteCommandHandlerStatus {
        guard let transport else { return .noActionableNowPlayingItem }
        if transport.isPlaying() { transport.pause() }
        publishDynamic(forcePlaying: false)
        return .success
    }

    private func remoteAdvance(_ step: PlayerMediaSwapper.Step) -> MPRemoteCommandHandlerStatus {
        guard let advance = transport?.advance else { return .noActionableNowPlayingItem }
        return advance(step) ? .success : .noSuchContent
    }

    /// Live skips go through the engine, which keeps them inside the window;
    /// the shared clock isn't on the window's time axis.
    private func remoteSkip(by seconds: TimeInterval) -> MPRemoteCommandHandlerStatus {
        if currentMedia?.isLive == true {
            guard let skip = transport?.skip else { return .noActionableNowPlayingItem }
            skip(seconds)
            publishDynamic()
            return .success
        }
        return remoteSeek(to: max(0, (clock?.current ?? 0) + seconds))
    }

    private func remoteSeek(to position: TimeInterval) -> MPRemoteCommandHandlerStatus {
        guard let transport else { return .noActionableNowPlayingItem }
        transport.seek(position)
        clock?.current = position
        publishDynamic()
        return .success
    }

    // MARK: - Publishing

    /// Full metadata publish — on session start, EPG programme change, or after
    /// an engine cleared the info center behind our back.
    private func publish() {
        guard let media = currentMedia else { return }
        var info: [String: Any] = [:]
        info[MPNowPlayingInfoPropertyMediaType] = MPNowPlayingInfoMediaType.video.rawValue
        info[MPNowPlayingInfoPropertyIsLiveStream] = media.isLive
        if media.isLive, let programme = channelEPG?.current {
            info[MPMediaItemPropertyTitle] = programme.title
            info[MPMediaItemPropertyArtist] = channelName ?? media.title
        } else {
            info[MPMediaItemPropertyTitle] = media.title
            if let subtitle = media.subtitle {
                info[MPMediaItemPropertyArtist] = subtitle
            }
        }
        if let artwork {
            info[MPMediaItemPropertyArtwork] = artwork
        }
        let playing = transport?.isPlaying() ?? true
        info[MPNowPlayingInfoPropertyPlaybackRate] = playing ? 1.0 : 0.0
        if let clock, !media.isLive {
            info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = clock.current
            if clock.duration > 0 {
                info[MPMediaItemPropertyPlaybackDuration] = clock.duration
            }
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        setPlaybackState(playing: playing)
    }

    /// Cheap update of the values that move — elapsed / duration / rate —
    /// preserving the metadata keys already published.
    private func publishDynamic(forcePlaying: Bool? = nil) {
        guard let media = currentMedia else { return }
        var info = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
        // An engine teardown (KSPlayer's stop clears the info center) leaves an
        // empty dict — fall back to a full publish so the metadata comes back.
        guard info[MPMediaItemPropertyTitle] != nil else {
            publish()
            return
        }
        let playing = forcePlaying ?? transport?.isPlaying() ?? true
        info[MPNowPlayingInfoPropertyPlaybackRate] = playing ? 1.0 : 0.0
        if let clock, !media.isLive {
            info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = clock.current
            if clock.duration > 0 {
                info[MPMediaItemPropertyPlaybackDuration] = clock.duration
            }
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        setPlaybackState(playing: playing)
    }

    /// `playbackState` drives the macOS Now Playing widget; iOS/tvOS infer the
    /// state from `playbackRate` and ignore it.
    /// Also holds the Mac's display awake while playing — every state change
    /// already flows through here, whichever engine is on screen.
    private func setPlaybackState(playing: Bool) {
        #if os(macOS)
            MPNowPlayingInfoCenter.default().playbackState = playing ? .playing : .paused
            PlaybackDisplaySleepGuard.shared.update(playing: playing)
        #endif
    }

    // MARK: - Artwork

    private func loadArtwork(for media: PlayableMedia) async {
        guard let posterURL = media.posterURL else { return }
        guard let image = try? await ImagePipeline.shared.image(for: posterURL, maxPixelSize: 600) else { return }
        guard currentMedia?.id == media.id else { return }
        artwork = Self.makeArtwork(image)
        publish()
    }

    /// The request handler is invoked by the system from arbitrary threads;
    /// capturing the immutable image by value keeps it isolation-safe.
    private nonisolated static func makeArtwork(_ image: PlatformImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { [image] _ in image }
    }

    // MARK: - Live TV EPG

    /// Keeps the published programme fresh: resolves now/next for the channel,
    /// then sleeps until the programme boundary and resolves again.
    private func refreshEPGLoop(media: PlayableMedia, container: ModelContainer) async {
        guard case let .live(streamID) = media.contentRef else { return }
        while !Task.isCancelled {
            let resolved = await Task.detached {
                Self.resolveChannelEPG(streamID: streamID, container: container)
            }.value
            guard !Task.isCancelled, currentMedia?.id == media.id else { return }
            channelName = resolved?.channelName
            channelEPG = resolved?.epg
            publish()
            // Re-resolve at the programme boundary; when the guide has no
            // current entry, retry on a slow cadence in case a sync lands one.
            let boundary = resolved?.epg.current?.end ?? Date.now.addingTimeInterval(15 * 60)
            let delay = max(30, boundary.timeIntervalSinceNow + 2)
            try? await Task.sleep(for: .seconds(delay))
        }
    }

    private nonisolated static func resolveChannelEPG(
        streamID: String, container: ModelContainer
    ) -> (channelName: String, epg: ChannelEPG)? {
        let context = ModelContext(container)
        var descriptor = FetchDescriptor<LiveStream>(predicate: #Predicate { $0.id == streamID })
        descriptor.fetchLimit = 1
        guard let stream = try? context.fetch(descriptor).first else { return nil }
        guard let channelId = stream.epgChannelId, !channelId.isEmpty else {
            return (stream.name, ChannelEPG(current: nil, next: nil))
        }
        let epg = ChannelEPGLoader.load(container: container, channelIds: [channelId], now: .now)
        return (stream.name, epg[channelId] ?? ChannelEPG(current: nil, next: nil))
    }

    // MARK: - State sampler

    /// A cheap once-a-second look at the clock and transport. Catches the state
    /// changes that don't flow through the remote commands — in-app play/pause,
    /// scrubber seeks, engine restarts, and KSPlayer wiping the info center on
    /// an engine rebuild — without touching SwiftData or the render loop.
    private func samplerLoop() async {
        var lastElapsed = clock?.current ?? 0
        var lastDuration = clock?.duration ?? 0
        var lastPlaying = transport?.isPlaying() ?? true
        var lastHasWindow = hasTimeshiftWindow
        var lastWall = Date.now
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, let clock else { return }
            let playing = transport?.isPlaying() ?? lastPlaying
            let wallDelta = Date.now.timeIntervalSince(lastWall)
            let expected = lastElapsed + (lastPlaying ? wallDelta : 0)
            let drifted = abs(clock.current - expected) > 3
            let durationChanged = clock.duration != lastDuration
            let cleared = MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPMediaItemPropertyTitle] == nil
            let hasWindow = hasTimeshiftWindow
            if cleared || hasWindow != lastHasWindow, let media = currentMedia {
                // An engine teardown wiped the info center (and, for KSPlayer,
                // the command targets with it) — take the session back. A live
                // window arrives after load and goes with a reload, so the
                // skip commands follow it.
                registerCommands(for: media)
            }
            if playing != lastPlaying || drifted || durationChanged || cleared {
                publishDynamic()
            }
            lastElapsed = clock.current
            lastDuration = clock.duration
            lastPlaying = playing
            lastHasWindow = hasWindow
            lastWall = .now
        }
    }
}

/// Snapshot of the last played stream, for `lume://resume` to reopen it after
/// the player — or the whole app — is gone.
/// `PlayableMedia` is `Codable`, so the snapshot round-trips as JSON.
enum PlaybackResumeStore {
    private static let key = "nowPlaying.lastMediaSnapshot"

    /// Media with an expiring URL is never snapshotted; it also clears the
    /// previous stream's snapshot, which the tap would otherwise reopen in its
    /// place.
    static func save(_ media: PlayableMedia) {
        guard !media.hasEphemeralURL else {
            UserDefaults.standard.removeObject(forKey: key)
            return
        }
        guard let data = try? JSONEncoder().encode(media) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }

    static func load() -> PlayableMedia? {
        guard let data = UserDefaults.standard.data(forKey: key),
              let media = try? JSONDecoder().decode(PlayableMedia.self, from: data),
              !media.hasEphemeralURL
        else { return nil }
        return media
    }
}
