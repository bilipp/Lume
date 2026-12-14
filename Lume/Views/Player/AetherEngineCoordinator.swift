#if !os(visionOS)

    import Combine
    import Foundation
    import LumeAetherBridge
    import OSLog
    import SwiftUI

    /// Playback surface for the AetherEngine backend.
    ///
    /// Owns one engine (`LumeAetherSession`) for its whole life and loads each
    /// stream into it; a load replaces the previous session on the same engine.
    /// Mirrors the coordinator surface of `LumeEngineCoordinator` so overlays
    /// stay engine-agnostic. Reconnects, engine fallback, overlays and Now
    /// Playing stay Lume's: the engine only reports.
    @MainActor
    final class AetherEngineCoordinator: NSObject, ObservableObject {
        @Published private(set) var isPlaying = false
        @Published var isBuffering = false
        /// Set once the picture is moving; drives the loading indicator and
        /// the startup-failure watchdog.
        @Published private(set) var hasStartedPlayback = false
        @Published private(set) var videoInfo: PlayerVideoInfo?
        @Published private(set) var audioTrackOptions: [PlayerTrackOption] = []
        @Published private(set) var textTrackOptions: [PlayerTrackOption] = []
        @Published private(set) var isPipActive = false
        /// Follows the route: the PiP layer comes and goes with the session.
        @Published private(set) var isPipSupported = false
        /// Active subtitle cue text, on its own observable so a cue change
        /// invalidates only the subtitle leaf, never every overlay observing
        /// this coordinator (see `LumeEngineCoordinator.subtitleCues`).
        let subtitleCues = SubtitleCueModel()
        /// The live rewind window, on its own observable for the same reason
        /// as `subtitleCues`; see `AetherEngineCoordinator+Timeshift`.
        let timeshiftState = LiveTimeshiftState()

        var playbackRate: Float = 1.0 {
            didSet { session?.setRate(playbackRate) }
        }

        /// The engine's playback tick: (current, duration) in seconds. A
        /// callback rather than `@Published`, so the host writes it into its
        /// `PlaybackClock` and nothing observing this coordinator re-renders.
        var onTime: ((TimeInterval, TimeInterval) -> Void)?
        /// Initial-load failure (hard error or startup timeout before the
        /// picture moved), with its cause.
        var onPlaybackFailure: ((AetherEngineFailure) -> Void)?
        /// The PiP window went away, so the host can end the session if the
        /// user closed it rather than restoring the player.
        var onPictureInPictureStop: (() -> Void)?
        /// Mid-stream drop after playback had started, with its cause; the
        /// view routes this through `PlaybackRetryController`.
        var onStalled: ((AetherEngineFailure) -> Void)?
        /// Playback reached a healthy playing state — the view resets its
        /// reconnect budget.
        var onRecovered: (() -> Void)?
        /// The FFmpeg codec names of the audio tracks, whenever the set changes.
        var onAudioCodecs: (([String]) -> Void)?

        /// Set before `configure` for a Multiview tile or a guide preview:
        /// secondary output role, no display criteria, no Picture in Picture.
        /// The host sets `isMuted` and `startupTimeout` itself.
        var isEmbedded = false
        /// The startup-failure window for each load, set by the host before
        /// `configure`.
        var startupTimeout = AetherEngineCoordinator.defaultStartupTimeout
        static let defaultStartupTimeout: TimeInterval = 40
        /// Gives up early so the next engine gets its turn sooner.
        static let quickStartupTimeout: TimeInterval = 15
        /// The floor for a live load on the standard join profile. Aether holds
        /// the first playlist until ~18 s of a 1x origin has arrived, and gives
        /// up on its own after 30 s; a shorter watchdog kills a healthy join.
        static let standardLiveJoinStartupTimeout: TimeInterval = 35

        /// Silences this player without pausing it. Every engine keeps
        /// decoding its audio, so switching the audible tile is a volume
        /// change, not a reload.
        var isMuted = false {
            didSet {
                guard isMuted != oldValue else { return }
                applyAudioLevel()
            }
        }

        /// The full-screen player's volume; every load inherits it. Written
        /// only through `applyUserVolume`.
        var userVolume: Float = 1

        /// The engine's video surface for the hosting representable; nil until
        /// the first `configure`.
        var videoView: LumeAetherPlatformView? {
            session?.videoView
        }

        /// Published so the hosting surface re-renders and installs the
        /// engine's view once the first `configure` builds the session; the
        /// native route never reaches readiness without a layer in a window.
        @Published private(set) var session: LumeAetherSession?
        var pictureInPicture: AetherPictureInPictureController?
        private(set) var currentMedia: PlayableMedia?
        private var loadTask: Task<Void, Never>?
        /// Bumped by every load and teardown, so a late result from a
        /// superseded load is dropped.
        private(set) var loadGeneration = 0
        var startupTask: Task<Void, Never>?
        /// Set once this load has been reported as failed; see `streamFailed`.
        var reportedFailure = false
        /// Whether this stream played in an earlier load. A reconnect that
        /// fails before its first frame is still a drop of a stream that
        /// played, so it goes back through the reconnect budget rather than
        /// the startup-failure path. Survives `reload`, cleared by `configure`.
        private(set) var hasPlayedStream = false
        /// An audio track picked by hand, carried into a reload (a fresh load)
        /// so it outranks the preferred languages. Cleared when the URL
        /// changes: a stream index names a track in this file only.
        /// Persisted nowhere.
        private var manualAudioTrackID: Int?
        /// The audio and subtitle picks made in the menus, matched by language
        /// into a reload and into the next episode. Cleared on any other
        /// stream change. Persisted nowhere.
        private(set) var trackCarry = TrackCarryOver()
        /// The carried subtitle pick still has to be applied to this load. It
        /// waits for the engine to list the stream's tracks, which can come
        /// after `load` returns.
        var hasPendingCarriedSubtitle = false
        /// The language preferences read for the current load.
        private(set) var languageOptions = PlayerLanguageOptions(preferredAudioLanguages: [])
        /// This load's forced-subtitle check is still to run; see
        /// `AetherEngineCoordinator+ForcedSubtitles`.
        var awaitsForcedSubtitleCheck = false
        /// The sidecar subtitle file loaded from the OpenSubtitles search. A
        /// load forgets runtime tracks, so it is listed again after each one.
        private var externalSubtitle: ExternalSubtitle?
        private var externalSubtitleTrackID: Int?
        private(set) var isExternalSubtitleSelected = false
        /// The audio codecs last reported, so a republish of the same tracks
        /// doesn't report them again. Cleared by `configure`: the host resets
        /// its codecs when it swaps streams.
        private var loggedAudioCodecs: String?
        /// The viewer paused: the overlay, the remote, Now Playing or leaving
        /// the app. A pause on live TV nobody asked for is the engine running
        /// out of buffer; see `AetherEngineCoordinator+LiveRecovery`.
        var isPauseRequested = false
        /// A seek, skip or background video rebuild is under way: the refill
        /// it causes is the viewer's, not a stall.
        var isWindowSeekPending = false
        /// The phase last reported by the engine.
        var lastPhase: LumeAetherPhase = .idle
        /// Re-asserts play on a live channel the engine paused by itself.
        var unrequestedPauseRecovery: Task<Void, Never>?
        /// An in-place retry of a parked live source: its backoff, then the
        /// check that the picture moves again. See
        /// `AetherEngineCoordinator+LiveSourceRecovery`.
        var liveSourceRecovery: Task<Void, Never>?
        /// The retry was accepted and `liveSourceRecovery` is now only
        /// watching whether the picture recovers.
        var liveSourceRecoveryIsChecking = false
        var liveSourceRecoveryBudget = LiveSourceRecoveryBudget()
        let timeshiftDiskLease = TimeshiftDiskLeaseRenewer()
        /// The scene phase the host last reported, for PiP start/stop.
        var timeshiftScenePhase: ScenePhase = .active
        /// The values registered with the engine's log redaction for the
        /// current load; see `AetherLogSecrets`. Never logged.
        private var registeredLogSecrets: Set<String> = []

        // MARK: Lifecycle

        func configure(media: PlayableMedia) {
            if !TrackCarryOver.carries(from: currentMedia, to: media) {
                trackCarry = TrackCarryOver()
            }
            if media.url != currentMedia?.url {
                manualAudioTrackID = nil
            }
            hasPlayedStream = false
            loggedAudioCodecs = nil
            start(media)
        }

        /// Fresh load of the same stream (stall recovery), resuming from the
        /// current position for VOD. `url` swaps in a freshly resolved stream
        /// URL without counting as a new stream, so a manual track pick
        /// survives it.
        func reload(replacingURL url: URL? = nil) {
            guard var media = currentMedia else { return }
            if let url {
                media = media.replacingURL(url)
            }
            if media.kind == .vod, let session, session.currentTime > 0 {
                media = media.resuming(at: session.currentTime)
            }
            start(media)
        }

        private func start(_ media: PlayableMedia) {
            let returnsToLive = reloadReturnsToLive(media)
            // The next load replaces the running one in place rather than
            // after a stop: the TV keeps its display mode across a zap (a stop
            // returns it to the menu's mode, and the next channel would re-sync
            // the HDMI link twice), the last picture holds until the next item is
            // attached, and a Picture in Picture window stays up.
            endLoad(stopsSession: false)
            hasPendingCarriedSubtitle = trackCarry.subtitle != nil
            session?.prepareForReplacement()
            currentMedia = media
            registerLogSecrets(for: media)
            reportedFailure = false
            isPauseRequested = false
            timeshiftState.post(returnsToLive ? .returnedToLive : nil)
            // After `tearDown` (which ends any previous session) so a reload
            // counts as its own startup attempt rather than extending the last.
            PlaybackQoE.shared.beginStartup(engine: .aetherEngine, isLive: media.isLive)

            let session: LumeAetherSession
            do {
                session = try engineSession()
            } catch {
                Logger.player.error("AetherEngine could not start: \(LogRedaction.describe(error), privacy: .public)")
                streamFailed(.unsupported)
                return
            }
            languageOptions = PlayerLanguageOptions.load()
            let plan = AetherLoadPlan.make(options: .load(), context: loadContext(for: media))
            applyAudioLevel()
            let waitsForStandardLiveJoin = plan.isLive && plan.liveJoinProfile == .standard
            startupTask = makeStartupWatchdog(
                timeout: waitsForStandardLiveJoin
                    ? max(startupTimeout, Self.standardLiveJoinStartupTimeout)
                    : startupTimeout
            )

            let request = LumeAetherLoadRequest(plan: plan, media: media, audioStreamIndex: manualAudioTrackID)
            let generation = loadGeneration
            loadTask = Task {
                do {
                    try await session.load(request)
                    guard generation == self.loadGeneration else { return }
                    self.attachLoadedSession(session)
                    self.startTimeshiftDiskLease(for: plan, on: session)
                    self.awaitsForcedSubtitleCheck = true
                    self.publishMedia()
                } catch is CancellationError {
                    // A newer load or a teardown superseded this one.
                    return
                } catch {
                    guard generation == self.loadGeneration else { return }
                    self.engineFailed(error as? LumeAetherFailure)
                }
            }
        }

        /// Post-load wiring: subtitle restore, rate and Picture in Picture.
        private func attachLoadedSession(_ session: LumeAetherSession) {
            restoreExternalSubtitle(on: session)
            if playbackRate != 1 {
                session.setRate(playbackRate)
            }
            guard !isEmbedded else { return }
            if let pictureInPicture {
                pictureInPicture.refresh()
            } else {
                pictureInPicture = makePictureInPicture(for: session)
            }
        }

        /// Ends the session. The engine stays for the next `configure`, so a
        /// stopped coordinator holds no source connection, audio session or
        /// display criteria.
        func tearDown() {
            pictureInPicture?.stop()
            endLoad(stopsSession: true)
            timeshiftState.post(nil)
            releaseLogSecrets()
        }

        /// Registers the load's credentials before the engine sees its URL,
        /// and releases the previous load's after, so a value both share
        /// stays redacted throughout. Registrations are counted engine-wide,
        /// so every one is paired with a release.
        private func registerLogSecrets(for media: PlayableMedia) {
            let secrets = AetherLogSecrets.values(url: media.url, httpHeaders: media.httpHeaders)
            for secret in secrets.subtracting(registeredLogSecrets) {
                LumeAetherBridge.registerLogSecret(secret)
            }
            for secret in registeredLogSecrets.subtracting(secrets) {
                LumeAetherBridge.unregisterLogSecret(secret)
            }
            registeredLogSecrets = secrets
        }

        private func releaseLogSecrets() {
            for secret in registeredLogSecrets {
                LumeAetherBridge.unregisterLogSecret(secret)
            }
            registeredLogSecrets = []
        }

        private func endLoad(stopsSession: Bool) {
            PlaybackQoE.shared.endSession()
            loadGeneration += 1
            loadTask?.cancel()
            startupTask?.cancel()
            loadTask = nil
            startupTask = nil
            cancelUnrequestedPauseRecovery()
            cancelLiveSourceRecovery()
            timeshiftDiskLease.cancel()
            isWindowSeekPending = false
            lastPhase = .idle
            if stopsSession {
                session?.stop()
            }
            isPlaying = false
            isBuffering = false
            hasStartedPlayback = false
            timeshiftState.update(nil)
            subtitleCues.clear()
            externalSubtitleTrackID = nil
            awaitsForcedSubtitleCheck = false
        }

        // MARK: Transport

        func togglePlay() {
            if isPlaying {
                isPauseRequested = true
                cancelUnrequestedPauseRecovery()
                PlaybackQoE.shared.noteUserPause()
                session?.pause()
            } else {
                isPauseRequested = false
                PlaybackQoE.shared.noteUserResume()
                session?.play()
            }
        }

        func togglePictureInPicture() {
            pictureInPicture?.toggle()
        }

        // MARK: Tracks

        func selectAudioTrack(id: String) {
            guard let index = Int(id) else { return }
            manualAudioTrackID = index
            trackCarry.audio = session?.audioTracks.first { $0.id == index }.map(Self.carryTrack)
            session?.selectAudioTrack(id: index)
        }

        func selectTextTrack(id: String?) {
            let index = id.flatMap(Int.init)
            isExternalSubtitleSelected = index != nil && index == externalSubtitleTrackID
            hasPendingCarriedSubtitle = false
            awaitsForcedSubtitleCheck = false
            trackCarry.subtitle = carriedSubtitle(forTrackID: index)
            session?.selectSubtitleTrack(id: index)
            if index == nil {
                subtitleCues.clear()
            }
        }

        // MARK: Internals

        /// The engine, built on first use and kept for every later load.
        private func engineSession() throws -> LumeAetherSession {
            if let session {
                return session
            }
            let session = try LumeAetherSession()
            session.onTime = { [weak self] current, duration in
                self?.onTime?(current, duration)
            }
            session.onPhaseChange = { [weak self] phase in
                self?.handle(phase: phase)
            }
            session.onFailure = { [weak self] failure in
                self?.engineFailed(failure)
            }
            session.onLiveSourceReset = { [weak self] in
                self?.liveSourceDidReset()
            }
            session.onAudioDropped = { [weak self] in
                Logger.player.error("AetherEngine dropped the audio: no pipeline for the source's audio")
                self?.streamFailed(.unsupported)
            }
            wireTimeshift(on: session)
            session.onMediaChange = { [weak self] in
                self?.publishMedia()
            }
            session.onSubtitleText = { [weak self] text in
                self?.subtitleCues.update(text)
            }
            session.onSubtitleImages = { [weak self] images in
                self?.subtitleCues.updateBitmaps(images.map {
                    SubtitleBitmap(
                        id: $0.id,
                        image: $0.image,
                        position: $0.position,
                        canvasSize: $0.canvasSize,
                        recognizedText: $0.recognizedText,
                        recognizedTextConfidence: $0.recognizedTextConfidence
                    )
                })
            }
            self.session = session
            return session
        }

        private func loadContext(for media: PlayableMedia) -> AetherLoadContext {
            AetherLoadContext(
                isLive: media.isLive,
                isHLSSource: AetherLoadContext.isHLS(media.url),
                httpHeaders: media.httpHeaders,
                preferredAudioLanguages: trackCarry.audioLanguages(over: languageOptions.preferredAudioLanguages),
                preferredSubtitleLanguages: trackCarry.subtitle == nil
                    ? SubtitleAutoSelect.preferredLanguages(for: languageOptions, isEmbedded: isEmbedded, isLive: media.isLive)
                    : [],
                isEmbedded: isEmbedded
            )
        }

        private func handle(phase: LumeAetherPhase) {
            let label = String(describing: phase)
            Logger.player.info("AetherEngine phase → \(label, privacy: .public)")
            pictureInPicture?.refresh()
            pictureInPicture?.invalidatePlaybackState()
            lastPhase = phase
            switch phase {
            case .playing:
                cancelUnrequestedPauseRecovery()
                isWindowSeekPending = false
                isPlaying = true
                isBuffering = false
                PlaybackQoE.shared.noteUserResume()
                PlaybackQoE.shared.noteStallEnded()
                if !hasStartedPlayback {
                    hasStartedPlayback = true
                    hasPlayedStream = true
                    startupTask?.cancel()
                    PlaybackQoE.shared.noteFirstFrame()
                    liveWindowDidChange(session?.liveWindow)
                }
                onRecovered?()
            case .paused where isUnrequestedLivePause:
                recoverUnrequestedPause()
            case .paused, .idle:
                isWindowSeekPending = false
                resetTransportFlags()
                PlaybackQoE.shared.noteStallEnded()
            case .loading, .seeking:
                isBuffering = true
            case .rebuffering, .stalled:
                isBuffering = true
                if rebufferCountsAsStall {
                    PlaybackQoE.shared.noteStallBegan()
                }
            case .ended:
                resetTransportFlags()
                // `.ended` is terminal: nothing revives it but a new load. A
                // live channel that ends is a lost source.
                if currentMedia?.isLive == true {
                    streamFailed(.sourceEnded)
                }
            case .failed:
                // Reported with its cause through `onFailure`.
                resetTransportFlags()
            }
        }

        private func resetTransportFlags() {
            (isPlaying, isBuffering) = (false, false)
        }

        func publishMedia() {
            guard let session else { return }
            applyCarriedSubtitle(on: session)
            applyForcedSubtitle(on: session)
            let audio = session.audioTracks
            reportAudioCodecs(audio)
            preferAudioChannels(of: audio.first { $0.id == session.activeAudioTrackID } ?? audio.first)
            let audioOptions = audio.enumerated().map { position, track in
                PlayerTrackOption(
                    id: String(track.id),
                    label: trackLabel(track, fallback: "Audio \(position + 1)"),
                    isSelected: session.activeAudioTrackID.map { $0 == track.id } ?? (position == 0)
                )
            }
            let textOptions = session.subtitleTracks.enumerated().map { position, track in
                PlayerTrackOption(
                    id: String(track.id),
                    label: track.isExternal && track.id == externalSubtitleTrackID
                        ? externalSubtitle?.label ?? track.name
                        : trackLabel(track, fallback: "Subtitle \(position + 1)"),
                    isSelected: session.activeSubtitleTrackID == track.id
                )
            }
            if audioOptions != audioTrackOptions {
                audioTrackOptions = audioOptions
            }
            if textOptions != textTrackOptions {
                textTrackOptions = textOptions
            }
            if let info = session.videoInfo {
                let published = PlayerVideoInfo(
                    width: info.width,
                    height: info.height,
                    fps: info.frameRate ?? 0,
                    codec: info.codec,
                    dynamicRange: PlayerDynamicRange(session.dynamicRange)
                )
                if published != videoInfo {
                    videoInfo = published
                }
            }
        }

        private func makePictureInPicture(for session: LumeAetherSession) -> AetherPictureInPictureController {
            let controller = AetherPictureInPictureController(session: session)
            controller.onActiveChange = { [weak self] active in
                self?.isPipActive = active
                self?.updateTimeshiftSuspension()
            }
            controller.onStop = { [weak self] in
                self?.onPictureInPictureStop?()
            }
            controller.onSupportChange = { [weak self] supported in
                self?.isPipSupported = supported
            }
            isPipSupported = controller.isSupported
            return controller
        }

        private func trackLabel(_ track: LumeAetherTrack, fallback: String) -> String {
            if !track.name.isEmpty {
                return track.name
            }
            if let language = track.language, !language.isEmpty {
                return TrackLanguageMatcher.displayName(for: language)
            }
            return fallback
        }

        /// Hands the tracks' codecs to `onAudioCodecs` and logs them, once per
        /// set: a Cast receiver plays only some of them.
        private func reportAudioCodecs(_ tracks: [LumeAetherTrack]) {
            let codecs = tracks.map { "\($0.codec) \($0.channels)ch \($0.sampleRate)Hz" }.joined(separator: " | ")
            guard codecs != loggedAudioCodecs else { return }
            loggedAudioCodecs = codecs
            onAudioCodecs?(tracks.map(\.codec))
            Logger.player.notice("AetherEngine audio tracks: \(codecs, privacy: .public)")
        }

        private func restoreExternalSubtitle(on session: LumeAetherSession) {
            guard let externalSubtitle else { return }
            let id = session.addExternalSubtitle(fileURL: externalSubtitle.fileURL, name: externalSubtitle.label)
            externalSubtitleTrackID = id
            if isExternalSubtitleSelected {
                session.selectSubtitleTrack(id: id)
            }
        }
    }

    // MARK: - External subtitles

    extension AetherEngineCoordinator: ExternalSubtitleLoading {
        func loadExternalSubtitle(_ subtitle: ExternalSubtitle) {
            externalSubtitle = subtitle
            isExternalSubtitleSelected = true
            subtitleCues.clear()
            guard let session else { return }
            restoreExternalSubtitle(on: session)
            publishMedia()
        }
    }

    private extension PlayerDynamicRange {
        init?(_ range: LumeAetherDynamicRange) {
            switch range {
            case .sdr: return nil
            case .hdr10: self = .hdr10
            case .hdr10Plus: self = .hdr10Plus
            case .hlg: self = .hlg
            case .dolbyVision: self = .dolbyVision
            @unknown default: return nil
            }
        }
    }

    #if os(tvOS)
        /// The shared Apple TV overlay drives AetherEngine through the same
        /// surface as every other engine; every requirement already exists.
        extension AetherEngineCoordinator: TVPlaybackEngine {
            static var engineKind: PlayerEngineKind {
                .aetherEngine
            }
        }
    #endif

#endif
