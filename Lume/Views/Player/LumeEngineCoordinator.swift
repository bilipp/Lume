import AVFoundation
import Combine
import Foundation
import LumeEngine
import OSLog
import SwiftUI

/// Playback surface for the LumeEngine (FFmpeg) backend.
///
/// Wraps a `PlayerSession` per stream — the engine has no rebuild-in-place, so
/// `configure`/`reload` always tear the old session down and build a fresh one
/// (which is exactly the semantics `FullScreenPlayerView` expects from
/// `.id(engineAttempt)` teardown). Mirrors the coordinator surface of
/// `AVPlayerCoordinator`/`VLCPlayerCoordinator` so overlays stay engine-agnostic.
@MainActor
final class LumeEngineCoordinator: NSObject, ObservableObject {
    @Published private(set) var isPlaying = false
    @Published private(set) var isBuffering = false
    /// Set once the first frames are rendering; drives the loading indicator
    /// and the startup-failure watchdog.
    @Published private(set) var hasStartedPlayback = false
    @Published private(set) var videoInfo: PlayerVideoInfo?
    @Published private(set) var audioTrackOptions: [PlayerTrackOption] = []
    @Published private(set) var textTrackOptions: [PlayerTrackOption] = []
    @Published private(set) var isPipActive = false
    /// Active subtitle cue text, on its own observable so the 10 Hz tick that
    /// refreshes it doesn't invalidate this coordinator. A `@Published` here
    /// would fire `objectWillChange` on every tick, re-rendering every overlay
    /// that observes the coordinator (iOS `EngineControlsOverlay`, tvOS
    /// `TVPlayerControlsOverlay`) — which flickers an open audio/subtitle `Menu`
    /// and cancels in-flight taps. Only the subtitle-rendering leaf observes
    /// this model, so a cue change invalidates that leaf alone.
    let subtitleCues = SubtitleCueModel()

    var isPipSupported: Bool {
        pipBridge?.isSupported ?? false
    }

    var playbackRate: Float = 1.0 {
        didSet {
            let session = session
            let rate = playbackRate
            Task { await session?.setRate(rate) }
        }
    }

    /// 10 Hz playback tick: (current, duration) in media-relative seconds.
    var onTime: ((TimeInterval, TimeInterval) -> Void)?
    /// Initial-load failure (hard error or startup timeout before first frame),
    /// with its cause — `.interrupted` for the timeout.
    var onPlaybackFailure: ((LumeEngineFailure) -> Void)?
    /// The PiP window went away, so the host can end the session if the user
    /// closed it rather than restoring the player.
    var onPictureInPictureStop: (() -> Void)?
    /// Mid-stream drop after playback had started — the engine's stall
    /// watchdog, or a failed session — with its cause; the view routes this
    /// through `PlaybackRetryController`.
    var onStalled: ((LumeEngineFailure) -> Void)?
    /// Playback reached a healthy playing state — the view resets its
    /// reconnect budget.
    var onRecovered: (() -> Void)?
    var startupTimeout: TimeInterval = 40

    /// Silences this player without pausing it — Multi-View mutes every tile
    /// except the one carrying the audio.
    ///
    /// For a Multi-View tile this gives the audio lane up entirely rather than
    /// turning the volume down: a muted renderer keeps pulling frames and keeps
    /// its claim on the audio output route, and on tvOS a second claimant never
    /// becomes ready — which stalls the synchronizer that tile's video shares,
    /// freezing it on its first frame. The full-screen player is the only
    /// session playing, so a volume mute is right there and spares it a lane
    /// rebuild on every toggle.
    var isMuted = false {
        didSet {
            guard isMuted != oldValue else { return }
            applyMute()
        }
    }

    private func applyMute() {
        guard let session else { return }
        // Volume first in both directions: unmuting before the lane is built
        // means the first frames are already audible, and muting before it is
        // torn down means nothing leaks out during teardown.
        session.renderer.isMuted = isMuted
        guard isEmbedded else { return }
        let enabled = !isMuted
        Task { await session.setAudioEnabled(enabled) }
    }

    /// The full-screen player's volume; every new `PlayerSession` inherits it.
    var userVolume: Float = 1 {
        didSet { session?.renderer.volume = userVolume }
    }

    /// Set before `configure` for a Multi-View tile: with several tiles playing
    /// at once, Picture in Picture belongs to the full-screen player alone.
    var isEmbedded = false

    /// The engine's video surface for the hosting representable.
    private(set) var displayLayer: LumeDisplayLayer?

    private(set) var session: PlayerSession?
    private var pipBridge: PictureInPictureBridge?
    private(set) var mediaInfo: MediaInfo?
    private(set) var languageOptions = PlayerLanguageOptions(preferredAudioLanguages: [])
    private var currentMedia: PlayableMedia?
    private var eventTask: Task<Void, Never>?
    private var tickTask: Task<Void, Never>?
    /// 10 Hz tick counter driving the diagnostics heartbeat cadence.
    private var tickCount = 0
    private var startupTask: Task<Void, Never>?
    /// Set once this session has been reported as failed; see `streamFailed`.
    var reportedFailure = false
    /// Whether this stream played in an earlier session. A reconnect that fails
    /// before its first frame is still a drop of a stream that played, so it
    /// goes back through the reconnect budget rather than the startup-failure
    /// path (engine fallback). Survives `reload`, cleared by `configure`.
    private(set) var hasPlayedStream = false
    /// Set by a `.failed` state until the `.error` that follows it names the
    /// cause; the engine reports the two back to back.
    private var isAwaitingFailureCause = false
    /// Shutdown of every session torn down so far. The next session opens
    /// only once it finishes (or `shutdownGrace` passes): a connection-capped
    /// account answers 403 while the old session still holds its slot.
    private var pendingShutdown: Task<Void, Never>?
    /// Mirrors `PlayerSession.selectedAudioTrackIndex`, read back after `open`
    /// rather than assumed: the engine starts on its own preferred/default
    /// pick, which is not necessarily the first track.
    private(set) var selectedAudioID: String?
    var selectedSubtitleID: String?
    /// The audio and subtitle picks made in the menus, re-applied to every
    /// session that follows on this stream (the engine has no rebuild in
    /// place, so a stall recovery re-opens through `makeConfiguration`) and
    /// to the next episode. Cleared on any other stream change, so a pick
    /// cannot leak into the next channel or film. Persisted nowhere.
    private(set) var trackCarry = TrackCarryOver()
    /// The sidecar subtitle file loaded from the OpenSubtitles search, if any.
    /// Kept so the track survives a switch to an embedded track and back — the
    /// engine's sidecar loader is a one-shot parse, so re-selecting means
    /// re-reading the file.
    private var externalSubtitle: ExternalSubtitle?
    /// The audio codecs last logged, so a republish of the same tracks
    /// doesn't log them again. Not `private`: written by `logAudioCodecs` in
    /// LumeEngineCoordinator+AudioCodecs.swift.
    var loggedAudioCodecs: String?
    /// The FFmpeg codec names of the audio tracks, on every track publish.
    var onAudioCodecs: (([String]) -> Void)?

    // MARK: Lifecycle

    func configure(media: PlayableMedia) {
        if !TrackCarryOver.carries(from: currentMedia, to: media) {
            trackCarry = TrackCarryOver()
        }
        hasPlayedStream = false
        start(media)
    }

    /// Fresh session for the same stream (stall recovery), resuming from the
    /// current position for VOD. `url` swaps in a freshly resolved stream URL
    /// (a Stalker link the provider refused) without counting as a new stream,
    /// so a manual track pick survives it.
    func reload(replacingURL url: URL? = nil) {
        guard var media = currentMedia else { return }
        if let url {
            media = media.replacingURL(url)
        }
        if media.kind == .vod, let session {
            let resumeAt = sessionPositionSnapshot(session)
            media = media.resuming(at: resumeAt)
        }
        start(media)
    }

    private func start(_ media: PlayableMedia) {
        tearDown()
        currentMedia = media
        reportedFailure = false
        // After `tearDown` (which closes any previous session) so a reload counts
        // as its own startup attempt rather than extending the last one.
        PlaybackQoE.shared.beginStartup(engine: .lumeEngine, isLive: media.isLive)

        let session = PlayerSession(configuration: makeConfiguration(for: media))
        self.session = session
        displayLayer = session.renderer.displayLayer
        session.renderer.audioTimePitchAlgorithm = .timeDomain
        applyAudioLevel(to: session)

        eventTask = Task { [events = session.events] in
            for await event in events {
                guard self.session === session else { return }
                self.handle(event: event)
            }
        }
        tickTask = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                await self.tick()
            }
        }
        startupTask = makeStartupWatchdog()

        let previousShutdown = pendingShutdown
        Task {
            await Self.waitForShutdown(previousShutdown)
            // Superseded while the previous session was closing.
            guard self.session === session else { return }
            do {
                let info = try await session.open(url: media.url.absoluteString)
                self.mediaInfo = info
                self.selectedAudioID = await session.selectedAudioTrackIndex.map { String($0) }
                await self.syncSubtitleSelection(on: session, info: info, media: media)
                self.publishTracks(info: info)
                self.publishVideoInfo(info: info)
                if !self.isEmbedded {
                    let bridge = PictureInPictureBridge(session: session, mediaInfo: info)
                    // Follows the system rather than the button: PiP also ends
                    // from its own window, which the toggle never sees.
                    bridge.onActiveChange = { [weak self] active in
                        self?.isPipActive = active
                        if !active { self?.onPictureInPictureStop?() }
                    }
                    self.pipBridge = bridge
                }
                // Resume position is handled by the engine via
                // configuration.startPosition (seek-before-first-read).
                if media.startTime > 1, !media.isLive, !info.isSeekable {
                    Logger.player.warning("LumeEngine cannot resume: source is not seekable")
                }
                await session.play()
            } catch {
                // `tearDown` shuts a still-opening session down, which throws
                // here; that is not this coordinator's stream failing.
                guard self.session === session else { return }
                self.streamFailed((error as? EngineError).map(LumeEngineFailure.init) ?? .interrupted)
            }
        }
    }

    func tearDown() {
        PlaybackQoE.shared.endSession()
        eventTask?.cancel()
        tickTask?.cancel()
        startupTask?.cancel()
        eventTask = nil
        tickTask = nil
        startupTask = nil
        pipBridge = nil
        if let session {
            let previous = pendingShutdown
            pendingShutdown = Task {
                await session.shutdown()
                await previous?.value
            }
        }
        session = nil
        isAwaitingFailureCause = false
        mediaInfo = nil
        displayLayer = nil
        isPlaying = false
        isBuffering = false
        hasStartedPlayback = false
        subtitleCues.update(nil)
        // The sidecar lane belongs to the session that just went away; a fresh
        // session starts with no cues, so the menu must not keep advertising it.
        externalSubtitle = nil
        selectedAudioID = nil
        selectedSubtitleID = nil
        isPipActive = false
    }

    // MARK: Transport

    func togglePlay() {
        let session = session
        let playing = isPlaying
        Task {
            if playing {
                await session?.pause()
            } else {
                await session?.play()
            }
        }
    }

    func skip(by seconds: Double) {
        let session = session
        Task {
            guard let session else { return }
            let position = await session.position
            await session.seek(to: max(0, position + seconds))
        }
    }

    func seek(to seconds: TimeInterval) {
        let session = session
        Task { await session?.seek(to: seconds) }
    }

    func togglePictureInPicture() {
        #if os(macOS)
            let isStarting = pipBridge?.isActive == false
        #endif
        pipBridge?.toggle()
        #if os(macOS)
            // Sample-buffer PiP comes out cropped on macOS without this.
            if isStarting {
                MacPictureInPictureScaler.shared.pictureInPictureDidStart()
            } else {
                MacPictureInPictureScaler.shared.pictureInPictureDidStop()
            }
        #endif
    }

    // MARK: Tracks

    func selectAudioTrack(id: String) {
        guard let index = Int32(id) else { return }
        trackCarry.audio = mediaInfo?.audioTracks.first { $0.index == index }.map(Self.carryTrack)
        let session = session
        Task { await session?.selectAudioTrack(index) }
        selectedAudioID = id
        if let info = mediaInfo {
            publishTracks(info: info)
        }
    }

    func selectTextTrack(id: String?) {
        trackCarry.subtitle = carriedSubtitle(forTrackID: id)
        selectedSubtitleID = id
        if let external = externalSubtitle, id == Self.externalTrackID {
            loadExternalSubtitleFile(external)
            return
        }
        let session = session
        let index = id.flatMap(Int32.init)
        Task { await session?.selectSubtitleTrack(index) }
        if id == nil {
            subtitleCues.update(nil)
        }
        if let info = mediaInfo {
            publishTracks(info: info)
        }
    }

    // MARK: Internals

    /// Builds the session configuration from the stored Lume Engine options
    /// (Settings → Lume Engine Options), re-read on every configure/reload.
    private func makeConfiguration(for media: PlayableMedia) -> PlayerConfiguration {
        let options = LumeEngineOptions.load()
        var configuration = PlayerConfiguration()
        // Resume position goes through the engine (seek-before-first-read):
        // an open-then-seek from here seeks a connection that is already
        // streaming, which some IPTV providers kill (dead stream, no data).
        if media.startTime > 1, !media.isLive {
            configuration.startPosition = media.startTime
        }
        configuration.hardwareDecode = options.hardwareDecode ? .videoToolbox : .software
        configuration.deinterlace = Self.deinterlacing(for: options)
        configuration.bufferTarget = Double(media.isLive ? options.liveBuffer : options.vodBuffer) / 1000
        configuration.videoQueueDepth = options.videoQueueDepth
        configuration.audioQueueDepth = options.audioQueueDepth
        // A Multi-View tile opens with an audio lane only if it is the audible
        // one. A muted tile that decodes audio anyway still claims the audio
        // output route, and on tvOS a second claimant never becomes ready —
        // which stalls the synchronizer its video lane shares, freezing the tile
        // on its first frame with no failure event. It also spares an Apple TV
        // three audio decoders it would throw away. `isMuted` moves the lane
        // afterwards (see `applyMute`); this is only the opening state.
        configuration.enableAudio = !(isEmbedded && isMuted)
        configuration.muted = isMuted
        configuration.stallThreshold = Double(options.stallThreshold)
        // Resolved engine-side while the pipeline is built, before the demuxer
        // streams a byte: selecting after `open()` would route through a seek
        // that discards `startPosition` on a VOD resume and that many live IPTV
        // endpoints do not survive. An empty list (the default) means the
        // engine keeps the container's own selection. A carried audio pick goes
        // first, so the next episode and a stall recovery reopen in the
        // language the viewer chose.
        languageOptions = PlayerLanguageOptions.load()
        configuration.preferredAudioLanguages = trackCarry.audioLanguages(over: languageOptions.preferredAudioLanguages)
        // Subtitling untranslated dialogue is Lume's rule, not the engine's —
        // the same one `AVPlayerCoordinator+Languages` applies on AVFoundation.
        // Never against a viewer who turned subtitles off.
        configuration.autoEnableForcedSubtitlesForForeignAudio = trackCarry.subtitle != .off
        if let headers = media.httpHeaders, !headers.isEmpty {
            configuration.demuxer.httpHeaders = headers
        }
        configuration.demuxer.userAgent = media.userAgent
        configuration.demuxer.enableReconnect = options.httpReconnect
        configuration.demuxer.ioTimeout = options.ioTimeout
        // The open timeout stays tied to the engine-fallback budget rather than
        // a user option, so the fallback chain keeps its timing guarantees.
        configuration.demuxer.openTimeout = startupTimeout
        if let probeSize = options.probeSize {
            configuration.demuxer.probeSize = probeSize
        }
        if let analyzeDuration = options.analyzeDuration {
            configuration.demuxer.maxAnalyzeDuration = analyzeDuration
        }
        return configuration
    }

    /// Translates the stored deinterlace choices into the engine's policy.
    /// Kept out of `makeConfiguration` so it stays a pure mapping between two
    /// vocabularies — Lume's settings on one side, the engine's on the other.
    private static func deinterlacing(for options: LumeEngineOptions) -> VideoDecoder.Deinterlacing {
        let mode: VideoDecoder.Deinterlacing.Mode = switch options.deinterlaceMode {
        case .off: .off
        case .auto: .auto
        case .always: .always
        }
        let rate: VideoDecoder.Deinterlacing.Rate = switch options.deinterlaceRate {
        case .field: .field
        case .frame: .frame
        }
        return VideoDecoder.Deinterlacing(mode: mode, rate: rate)
    }

    private func handle(event: PlayerEvent) {
        switch event {
        case let .stateChanged(state):
            Logger.player.info("LumeEngine state → \(String(describing: state), privacy: .public)")
            isPlaying = state == .playing
            isBuffering = state == .buffering || state == .opening
            if isBuffering {
                PlaybackQoE.shared.noteStallBegan()
            } else {
                PlaybackQoE.shared.noteStallEnded()
            }
            if state == .playing {
                hasStartedPlayback = true
                hasPlayedStream = true
                PlaybackQoE.shared.noteFirstFrame()
                onRecovered?()
            }
            if state == .failed {
                isAwaitingFailureCause = true
            }
        case let .stalled(position):
            Logger.player.warning("LumeEngine stalled at \(position, format: .fixed(precision: 2))s")
            onStalled?(.interrupted)
        case let .error(error):
            Logger.player.error("LumeEngine error: \(LogRedaction.scrubURLs(in: String(describing: error)), privacy: .public)")
            if isAwaitingFailureCause {
                isAwaitingFailureCause = false
                streamFailed(LumeEngineFailure(error))
            }
        case let .didSeek(position):
            Logger.player.info("LumeEngine didSeek → \(position, format: .fixed(precision: 2))s")
        case let .decoderDowngraded(error):
            Logger.player.warning("LumeEngine decoder downgraded: \(LogRedaction.scrubURLs(in: String(describing: error)), privacy: .public)")
        case .opened:
            break
        }
    }

    private func tick() async {
        guard let session else { return }
        let position = await session.position
        let duration = await session.duration ?? 0
        onTime?(position, duration)

        // Pipeline-health heartbeat: every ~3 s until playback settles, then
        // every ~30 s. Ground truth for triaging device-only failures (silent
        // audio, wedged buffering, throttled delivery) from a sysdiagnose or
        // Console stream without a debugger.
        tickCount += 1
        let heartbeatEvery = hasStartedPlayback && isPlaying ? 300 : 30
        if tickCount % heartbeatEvery == 0 {
            let diagnostics = await session.diagnostics
            Logger.player.info("LumeEngine \(diagnostics.description, privacy: .public)")
        }

        let now = session.renderer.currentTime
        if now != .min {
            let cues = session.subtitles.activeCues(at: now)
            let text = cues.map(\.text).joined(separator: "\n")
            subtitleCues.update(text.isEmpty ? nil : text)
        }
    }

    private func publishTracks(info: MediaInfo) {
        // `selectedAudioID` mirrors the engine's own `selectedAudioTrackIndex`,
        // which it sets whenever an audio track exists. Falling back to the
        // first row while it is still nil keeps the menu from rendering with no
        // checkmark at all.
        let audioFallsBackToFirst = selectedAudioID == nil
        logAudioCodecs(info.audioTracks)
        preferAudioChannels(of: info.audioTracks.first { String($0.index) == selectedAudioID } ?? info.audioTracks.first)
        audioTrackOptions = info.audioTracks.enumerated().map { position, track in
            let id = String(track.index)
            return PlayerTrackOption(
                id: id,
                label: trackLabel(track, fallback: "Audio \(position + 1)"),
                isSelected: selectedAudioID == id || (audioFallsBackToFirst && position == 0)
            )
        }
        var options = info.subtitleTracks.enumerated().map { position, track in
            let id = String(track.index)
            return PlayerTrackOption(
                id: id,
                label: trackLabel(track, fallback: "Subtitle \(position + 1)"),
                isSelected: selectedSubtitleID == id
            )
        }
        if let external = externalSubtitle {
            options.append(PlayerTrackOption(
                id: Self.externalTrackID,
                label: external.label,
                isSelected: selectedSubtitleID == Self.externalTrackID
            ))
        }
        textTrackOptions = options
    }

    private func publishVideoInfo(info: MediaInfo) {
        guard let track = info.videoTracks.first, let video = track.video else { return }
        videoInfo = PlayerVideoInfo(
            width: video.width,
            height: video.height,
            fps: video.fps,
            codec: track.codecName,
            dynamicRange: PlayerDynamicRange(
                transferCode: Int(video.colorTransfer),
                isDolbyVision: video.dolbyVision != nil
            )
        )
    }

    private func trackLabel(_ track: TrackInfo, fallback: String) -> String {
        if let title = track.title, !title.isEmpty {
            return title
        }
        if let language = track.language, !language.isEmpty {
            return TrackLanguageMatcher.displayName(for: language)
        }
        return fallback
    }

    private func sessionPositionSnapshot(_ session: PlayerSession) -> TimeInterval {
        let now = session.renderer.currentTime
        guard let info = mediaInfo, now != .min else { return 0 }
        return max(0, MediaTime.seconds(now - info.startTime))
    }
}

// MARK: - External subtitles

extension LumeEngineCoordinator: ExternalSubtitleLoading {
    /// Id for the sidecar track in the overlay's subtitle menu. Prefixed so it
    /// can never collide with an embedded track's stream index.
    static var externalTrackID: String {
        "external"
    }

    func loadExternalSubtitle(_ subtitle: ExternalSubtitle) {
        externalSubtitle = subtitle
        selectedSubtitleID = Self.externalTrackID
        loadExternalSubtitleFile(subtitle)
    }

    /// Hands the file to the engine, which parses it in full and replaces
    /// whatever subtitle lane was active. On failure the track is dropped from
    /// the menu rather than left selected but silent.
    private func loadExternalSubtitleFile(_ subtitle: ExternalSubtitle) {
        subtitleCues.update(nil)
        if let info = mediaInfo {
            publishTracks(info: info)
        }
        let session = session
        Task {
            do {
                try await session?.loadExternalSubtitles(url: subtitle.fileURL.absoluteString)
            } catch {
                Logger.player.error("LumeEngine could not load external subtitles: \(LogRedaction.describe(error), privacy: .public)")
                self.externalSubtitle = nil
                self.selectedSubtitleID = nil
                if let info = self.mediaInfo {
                    self.publishTracks(info: info)
                }
            }
        }
    }
}

#if os(tvOS)
    /// The shared Apple TV overlay drives LumeEngine through the same surface
    /// as every other engine. All requirements already exist with matching
    /// signatures, so the conformance is empty.
    extension LumeEngineCoordinator: TVPlaybackEngine {
        static var engineKind: PlayerEngineKind {
            .lumeEngine
        }
    }
#endif
