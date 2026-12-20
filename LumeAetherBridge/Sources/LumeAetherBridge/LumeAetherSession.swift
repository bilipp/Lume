internal import AetherEngine
import AVFoundation
import Combine
import Foundation

#if canImport(UIKit)
    import UIKit

    public typealias LumeAetherPlatformView = UIView
#elseif canImport(AppKit)
    import AppKit

    public typealias LumeAetherPlatformView = NSView
#endif

/// One AetherEngine for one playback surface, behind a Lume-facing API made
/// of plain values. Loads replace each other on the same engine; the host
/// owns retries, fallback, overlays and Now Playing.
public final class LumeAetherSession {
    /// The 10 Hz playback tick: current position and duration, in seconds.
    public var onTime: ((Double, Double) -> Void)?
    public var onPhaseChange: ((LumeAetherPhase) -> Void)?
    /// The session failed after `load` returned, or while it ran. A load that
    /// throws reports the same failure here too.
    public var onFailure: ((LumeAetherFailure) -> Void)?
    /// A live session the engine cannot revive asks the host to retune.
    public var onLiveSourceReset: (() -> Void)?
    /// The source has audio and none of it reaches the output.
    public var onAudioDropped: (() -> Void)?
    /// Tracks, the active selections or the video description changed.
    public var onMediaChange: (() -> Void)?
    /// The text of the subtitle cues showing now, nil when none is.
    public var onSubtitleText: ((String?) -> Void)?
    /// The bitmap subtitle cues (PGS, DVB, DVD) showing now, empty when none is.
    public var onSubtitleImages: (([LumeAetherSubtitleImage]) -> Void)?
    /// The route serving the session changed, so `pictureInPictureSource`
    /// may name another layer.
    public var onPictureInPictureSourceChange: (() -> Void)?
    /// The live rewind window, about ten times a second while it moves (a
    /// paused session keeps falling behind); nil when the session has none.
    public var onLiveWindow: ((LumeAetherLiveWindow?) -> Void)?
    /// A resume after a pause longer than the window: the playhead moved
    /// forward to the oldest point still kept.
    public var onLiveResumeClamped: ((_ skippedSeconds: Double, _ behindLiveSeconds: Double) -> Void)?

    let engine: AetherEngine
    private let playerView: AetherPlayerView
    private var cancellables: Set<AnyCancellable> = []
    private var lastSubtitleText: String?
    private var lastSubtitleImages: [LumeAetherSubtitleImage] = []
    /// The source-time span over which the showing cues stay the same, and
    /// those cues, so a tick inside it skips scanning every cue.
    private var subtitleCueWindow: (span: Range<Double>, cues: ShowingCues)?
    private var isMediaChangePending = false
    private var isLiveWindowPending = false
    private var lastLiveWindow: LumeAetherLiveWindow?
    /// Bumped when the item goes, so a window read queued for it is dropped.
    private var liveWindowGeneration = 0
    /// The rewind window and its disk budget the current load asked for;
    /// set only through `setLoadedDVR(for:)`.
    var loadedDVR: (windowSeconds: Double, byteBudget: Int64)?

    public init() throws {
        LumeAetherBridge.hasCreatedSession = true
        engine = try AetherEngine()
        #if os(iOS) || os(tvOS)
            engine.ownsVideoNowPlayingSession = false
        #endif
        engine.ownsSoftwareNowPlaying = false
        playerView = AetherPlayerView(frame: .zero)
        engine.bind(view: playerView)
        observe()
    }

    /// The view the engine presents into, whichever layer the route needs.
    public var videoView: LumeAetherPlatformView {
        playerView
    }

    // MARK: Loading

    /// Replaces whatever this engine was playing. Throws `CancellationError`
    /// when a newer load or a `stop()` superseded this one, else a
    /// `LumeAetherFailure`.
    public func load(_ request: LumeAetherLoadRequest) async throws {
        setLoadedDVR(for: request)
        do {
            try await engine.load(
                url: request.url,
                startPosition: request.startPosition,
                options: Self.loadOptions(for: request),
                audioSourceStreamIndex: request.audioStreamIndex
            )
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw failure(for: error)
        }
    }

    /// Ends the session and releases its shared outputs (audio session,
    /// display criteria). Call it before letting go of the session.
    public func stop() {
        setLoadedDVR(for: nil)
        engine.stop()
        publishSubtitles(.none)
        dropLiveWindow()
    }

    /// Readies a running session to be replaced by the next `load`, in
    /// place of `stop()`. The TV keeps its display mode, so a zap between
    /// channels of the same format re-syncs nothing, and the outgoing item
    /// holds its last picture, paused, until the next one is attached.
    public func prepareForReplacement() {
        engine.prepareForItemReplacement()
        publishSubtitles(.none)
        dropLiveWindow()
    }

    // MARK: Transport

    public func play() {
        engine.play()
    }

    public func pause() {
        engine.pause()
    }

    public func seek(to seconds: Double) async {
        await engine.seek(to: seconds)
    }

    /// Back to the newest moment of a live session, inside its window or not.
    public func seekToLiveEdge() async {
        await engine.seekToLiveEdge()
    }

    public func setRate(_ rate: Float) {
        engine.setRate(rate)
    }

    /// 0...1; remembered before a session exists and applied at load.
    public var volume: Float {
        get { engine.volume }
        set { engine.volume = newValue }
    }

    public var currentTime: Double {
        engine.clock.currentTime
    }

    public var isLive: Bool {
        engine.isLive
    }

    /// Resumes a live source the engine gave up on (after `onLiveSourceReset`)
    /// into the same session, keeping its cache and replay history, where a
    /// fresh `load` would discard both. True when the session took the
    /// request or already has one in flight; false when only a fresh load
    /// can continue (stopped or replaced, a route that can't reopen, a
    /// changed track layout). The host owns the backoff and the limit.
    @discardableResult
    public func retryLiveSourceRecovery() -> Bool {
        engine.retryLiveSourceRecovery()
    }

    /// Startup work finished so far for the current load, 0 before any.
    public var startupCheckpointsCompleted: Int {
        engine.startupProgress?.completed ?? 0
    }

    // MARK: Media

    public var audioTracks: [LumeAetherTrack] {
        engine.audioTracks.map(Self.track)
    }

    public var subtitleTracks: [LumeAetherTrack] {
        engine.subtitleTracks.map(Self.track)
    }

    public var activeAudioTrackID: Int? {
        engine.activeAudioTrackIndex
    }

    public var activeSubtitleTrackID: Int? {
        engine.activeSubtitleTrackIndex
    }

    public var videoInfo: LumeAetherVideoInfo? {
        guard engine.sourceVideoWidth > 0, engine.sourceVideoHeight > 0 else { return nil }
        return LumeAetherVideoInfo(
            width: Int(engine.sourceVideoWidth),
            height: Int(engine.sourceVideoHeight),
            frameRate: engine.sourceVideoFrameRate,
            codec: engine.sourceVideoCodecName
        )
    }

    public var dynamicRange: LumeAetherDynamicRange {
        switch engine.sourceVideoFormat {
        case .sdr: .sdr
        case .hdr10: .hdr10
        case .hdr10Plus: .hdr10Plus
        case .hlg: .hlg
        case .dolbyVision: .dolbyVision
        }
    }

    /// The rate of the media actually played over the last ~10 s, in Mbit/s,
    /// falling back to the session average; `nil` until something has played.
    public var playedBitrateMbps: Double? {
        let telemetry = engine.liveTelemetry
        return telemetry?.instantBitrateMbps ?? telemetry?.averageBitrateMbps
    }

    public func selectAudioTrack(id: Int) {
        engine.selectAudioTrack(index: id)
    }

    /// nil turns subtitles off.
    public func selectSubtitleTrack(id: Int?) {
        if let id {
            engine.selectSubtitleTrack(index: id)
        } else {
            engine.clearSubtitle()
            publishSubtitles(.none)
        }
    }

    /// Lists a local subtitle file as a track and returns its id. A load
    /// forgets it, so it is added again after each one.
    public func addExternalSubtitle(fileURL: URL, name: String) -> Int {
        engine.addExternalSubtitleTrack(ExternalSubtitleTrack(url: fileURL, name: name)).id
    }

    // MARK: Picture in Picture

    /// The layer a Picture in Picture controller is built around for the
    /// route serving now: the software path's display layer, else the native
    /// path's player layer. Read it again after `onPictureInPictureSourceChange`
    /// and after each load; a fresh session can bring a fresh layer.
    public var pictureInPictureSource: LumeAetherPictureInPictureSource? {
        if let source = engine.softwarePiPSource {
            return .sampleBuffer(source.layer)
        }
        if let layer = engine.nativePlayerLayer {
            return .player(layer)
        }
        return nil
    }

    /// Set from the PiP controller's delegate, at *will* start: it keeps the
    /// pipeline alive across the background transition (tvOS tears down
    /// otherwise), keeps the software path decoding video, draws subtitles
    /// into the window's frames there and hands them to AVKit on the native
    /// path.
    public var isPictureInPictureActive: Bool {
        get { engine.pictureInPictureActive }
        set {
            guard newValue != engine.pictureInPictureActive else { return }
            engine.pictureInPictureActive = newValue
            if engine.nativePlayerLayer != nil {
                engine.setNativeSubtitleRendering(newValue)
            }
        }
    }

    /// Sample-buffer PiP's playable range, on the enqueued frames' axis.
    /// Indefinite for live, so the window shows its live controls.
    public func pictureInPictureTimeRange() -> CMTimeRange {
        engine.softwarePiPSource?.timeRange()
            ?? CMTimeRange(start: .negativeInfinity, duration: .positiveInfinity)
    }

    public var isPictureInPicturePaused: Bool {
        engine.softwarePiPSource?.isPaused ?? true
    }

    public func setPictureInPicturePlaying(_ playing: Bool) {
        engine.softwarePiPSource?.setPlaying(playing)
    }

    public func skipPictureInPicture(by seconds: Double) {
        engine.softwarePiPSource?.skip(by: seconds)
    }

    #if !os(visionOS)

        // MARK: Frame sampling

        /// The native path's player, for a host that reads the picture from
        /// it (ambient lighting); nil while nothing plays or another path
        /// serves the picture.
        public var nativePlayer: AVPlayer? {
            Self.isNative(engine.videoRoute) ? engine.nativePlayerLayer?.player : nil
        }

        /// False only while the audio-only path plays: there is no picture.
        public var isSampleable: Bool {
            engine.videoRoute != .audio
        }

        /// The picture the software path shows now (interlaced live channels,
        /// VP9, AV1 without a hardware decoder), read back from its
        /// sample-buffer layer; nil on every other path or before the first
        /// frame. A full-size frame in the decoder's own format.
        public func displayedSoftwareFrame() -> CVPixelBuffer? {
            guard engine.videoRoute == .software else { return nil }
            #if canImport(UIKit)
                let sublayers = playerView.layer.sublayers
            #else
                let sublayers = playerView.layer?.sublayers
            #endif
            guard let layer = sublayers?.lazy.compactMap({ $0 as? AVSampleBufferDisplayLayer }).first else {
                return nil
            }
            return layer.sampleBufferRenderer.displayedPixelBuffer()
        }

        private static func isNative(_ route: VideoRoute) -> Bool {
            route == .loopback || route == .remoteBypass
        }
    #endif

    // MARK: Internals

    private func observe() {
        engine.clock.$currentTime
            .sink { [weak self] current in
                guard let self else { return }
                onTime?(current, engine.duration)
                publishSubtitles(showingSubtitleCues())
            }
            .store(in: &cancellables)
        engine.$playbackPhase
            .removeDuplicates()
            .sink { [weak self] phase in
                self?.onPhaseChange?(Self.phase(phase))
            }
            .store(in: &cancellables)
        engine.$state
            .sink { [weak self] state in
                guard let self, case let .error(message) = state else { return }
                onFailure?(failure(message: message))
            }
            .store(in: &cancellables)
        Publishers.Merge(
            engine.$softwarePiPSource.map { _ in () }.eraseToAnyPublisher(),
            engine.$videoRoute.removeDuplicates().map { _ in () }.eraseToAnyPublisher()
        )
        // `@Published` emits before the property changes; read after it has.
        .receive(on: DispatchQueue.main)
        .sink { [weak self] in self?.onPictureInPictureSourceChange?() }
        .store(in: &cancellables)
        engine.$audioDelivery
            .removeDuplicates()
            .filter { $0 == .droppedNoPipeline }
            .sink { [weak self] _ in self?.onAudioDropped?() }
            .store(in: &cancellables)
        Publishers.MergeMany(
            engine.$audioTracks.map { _ in () }.eraseToAnyPublisher(),
            engine.$subtitleTracks.map { _ in () }.eraseToAnyPublisher(),
            engine.$activeAudioTrackIndex.map { _ in () }.eraseToAnyPublisher(),
            engine.$activeSubtitleTrackIndex.map { _ in () }.eraseToAnyPublisher(),
            engine.$sourceVideoWidth.map { _ in () }.eraseToAnyPublisher(),
            engine.$sourceVideoCodecName.map { _ in () }.eraseToAnyPublisher()
        )
        .sink { [weak self] in self?.scheduleMediaChange() }
        .store(in: &cancellables)
        Publishers.Merge(
            engine.$subtitleCues.map { _ in () },
            engine.$isSubtitleActive.map { _ in () }
        )
        .sink { [weak self] in self?.subtitleCueWindow = nil }
        .store(in: &cancellables)
        observeLiveWindow()
    }

    private func observeLiveWindow() {
        engine.liveSourceReset
            .sink { [weak self] in self?.onLiveSourceReset?() }
            .store(in: &cancellables)
        Publishers.MergeMany(
            engine.clock.$seekableLiveRange.map { _ in () }.eraseToAnyPublisher(),
            engine.clock.$liveEdgeTime.map { _ in () }.eraseToAnyPublisher(),
            engine.clock.$behindLiveSeconds.map { _ in () }.eraseToAnyPublisher(),
            engine.clock.$isAtLiveEdge.map { _ in () }.eraseToAnyPublisher()
        )
        .sink { [weak self] in self?.scheduleLiveWindow() }
        .store(in: &cancellables)
        engine.liveResumeClamped
            .sink { [weak self] clamp in
                self?.onLiveResumeClamped?(clamp.skippedSeconds, clamp.behindLiveSeconds)
            }
            .store(in: &cancellables)
    }

    /// The engine sets the four window fields one after another on each tick;
    /// they reach the host as one value, read once all of them have changed.
    private func scheduleLiveWindow() {
        guard !isLiveWindowPending else { return }
        isLiveWindowPending = true
        let generation = liveWindowGeneration
        DispatchQueue.main.async { [weak self] in
            guard let self, generation == liveWindowGeneration else { return }
            isLiveWindowPending = false
            publishLiveWindow(currentLiveWindow())
        }
    }

    /// The window now; the outgoing item's until the next load starts.
    public var liveWindow: LumeAetherLiveWindow? {
        currentLiveWindow()
    }

    private func currentLiveWindow() -> LumeAetherLiveWindow? {
        guard engine.isLive, let range = engine.clock.seekableLiveRange else { return nil }
        return LumeAetherLiveWindow(
            lowerBound: range.lowerBound,
            upperBound: range.upperBound,
            liveEdge: engine.clock.liveEdgeTime,
            behindLiveSeconds: engine.clock.behindLiveSeconds,
            isAtLiveEdge: engine.clock.isAtLiveEdge
        )
    }

    private func dropLiveWindow() {
        liveWindowGeneration += 1
        isLiveWindowPending = false
        publishLiveWindow(nil)
    }

    private func publishLiveWindow(_ window: LumeAetherLiveWindow?) {
        guard window != lastLiveWindow else { return }
        lastLiveWindow = window
        onLiveWindow?(window)
    }

    /// One load sets several of the observed properties in a row; they reach
    /// the host as one change. `@Published` emits before the property
    /// changes, so the host reads them on the next main-queue turn.
    private func scheduleMediaChange() {
        guard !isMediaChangePending else { return }
        isMediaChangePending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            isMediaChangePending = false
            onMediaChange?()
        }
    }

    /// The cues showing at the presented frame, text and bitmaps apart.
    private struct ShowingCues {
        var text: String?
        var images: [LumeAetherSubtitleImage]

        static let none = ShowingCues(text: nil, images: [])
    }

    private func showingSubtitleCues() -> ShowingCues {
        guard engine.isSubtitleActive else { return .none }
        let now = engine.clock.sourceTime
        if let window = subtitleCueWindow, window.span.contains(now) {
            return window.cues
        }
        var lower = -Double.infinity
        var upper = Double.infinity
        var lines: [String] = []
        var images: [LumeAetherSubtitleImage] = []
        for cue in engine.subtitleCues {
            if cue.startTime <= now, now < cue.endTime {
                lower = max(lower, cue.startTime)
                upper = min(upper, cue.endTime)
                if case let .image(bitmap) = cue.body {
                    images.append(LumeAetherSubtitleImage(
                        id: cue.id,
                        image: bitmap.cgImage,
                        position: bitmap.position,
                        canvasSize: bitmap.canvasSize,
                        recognizedText: bitmap.recognizedText?.text,
                        recognizedTextConfidence: bitmap.recognizedText?.lines.map(\.confidence).min()
                    ))
                } else if let text = cue.text, !text.isEmpty {
                    lines.append(text)
                }
            } else if cue.endTime <= now {
                lower = max(lower, cue.endTime)
            } else if cue.startTime > now {
                upper = min(upper, cue.startTime)
            }
        }
        let cues = ShowingCues(text: lines.isEmpty ? nil : lines.joined(separator: "\n"), images: images)
        subtitleCueWindow = lower <= upper ? (lower ..< upper, cues) : nil
        return cues
    }

    private func publishSubtitles(_ cues: ShowingCues) {
        if cues.text != lastSubtitleText {
            lastSubtitleText = cues.text
            onSubtitleText?(cues.text)
        }
        if cues.images != lastSubtitleImages {
            lastSubtitleImages = cues.images
            onSubtitleImages?(cues.images)
        }
    }
}

extension LumeAetherSession {
    private func failure(message: String) -> LumeAetherFailure {
        LumeAetherFailure(
            kind: engine.errorInfo?.kind.rawValue ?? "",
            underlyingCode: engine.errorInfo?.underlyingCode,
            message: message
        )
    }

    func failure(for error: Error) -> LumeAetherFailure {
        if let info = engine.errorInfo {
            return LumeAetherFailure(kind: info.kind.rawValue, underlyingCode: info.underlyingCode, message: info.message)
        }
        return LumeAetherFailure(kind: "", underlyingCode: nil, message: String(describing: error))
    }

    private static func phase(_ phase: PlaybackPhase) -> LumeAetherPhase {
        switch phase {
        case .idle: .idle
        case .loading: .loading
        case .playing: .playing
        case .paused: .paused
        case .seeking: .seeking
        case .rebuffering: .rebuffering
        case let .stalled(reconnecting): .stalled(reconnecting: reconnecting)
        case .ended: .ended
        case .error: .failed
        }
    }

    private static func track(_ info: TrackInfo) -> LumeAetherTrack {
        LumeAetherTrack(
            id: info.id,
            name: info.name,
            codec: info.codec,
            language: info.language,
            channels: info.channels,
            sampleRate: info.sampleRate,
            isDefault: info.isDefault,
            isForced: info.isForced,
            isExternal: info.isExternal
        )
    }

    /// Fields the request does not carry keep the engine's defaults.
    private static func loadOptions(for request: LumeAetherLoadRequest) -> LoadOptions {
        var options = LoadOptions(
            dolbyVisionHandling: DolbyVisionHandling(rawValue: request.dolbyVisionHandling) ?? .automatic,
            upscalesLowResolutionVideo: request.upscalesLowResolutionVideo,
            audioBridgeMode: AudioBridgeMode(rawValue: request.audioBridgeMode) ?? .surroundCompat,
            isLive: request.isLive,
            dvrWindowSeconds: request.dvrWindowSeconds,
            liveJoinProfile: request.usesFastZapLiveJoin ? .fastZap : .standard,
            nativeRemoteHLS: request.nativeRemoteHLS,
            prepareNativeSubtitles: request.prepareNativeSubtitles,
            probesize: request.probesize,
            maxAnalyzeDuration: request.maxAnalyzeDuration,
            preferredAudioLanguages: request.preferredAudioLanguages,
            forwardBufferSegments: request.forwardBufferSegments,
            audioDelaySeconds: request.audioDelaySeconds,
            deinterlaceMode: DeinterlaceMode(rawValue: request.deinterlaceMode) ?? .auto,
            deinterlaceFieldRate: DeinterlaceFieldRate(rawValue: request.deinterlaceFieldRate) ?? .field,
            preferredDecodePath: DecodePath(rawValue: request.preferredDecodePath) ?? .automatic,
            escalatesToSoftwarePath: request.escalatesToSoftwarePath,
            sharedOutputRole: request.isSecondaryOutput ? .secondary : .primary
        )
        options.httpHeaders = request.httpHeaders
        options.preferredSubtitleLanguages = request.preferredSubtitleLanguages
        options.maxConcurrentSourceRequests = request.maxConcurrentSourceRequests
        options.liveStartupGraceSeconds = request.liveStartupGraceSeconds
        options.sessionCacheByteBudget = request.sessionCacheByteBudget
        options.liveDVRByteBudget = request.liveDVRByteBudget.map { Int(clamping: $0) }
        options.upscalesFullHDVideo = request.upscalesFullHDVideo
        options.untaggedVideoColor = switch request.untaggedVideoColor {
        case "hdr10": .hdr10
        case "hlg": .hlg
        default: .standard
        }
        options.recognizesBitmapSubtitleText = request.recognizesBitmapSubtitleText
        // `matchContentEnabled` stays the engine default: it mirrors the
        // system's own Match Content flag, which the engine reads live. What
        // decides whether the TV switches is who owns the criteria.
        options.displayCriteriaOwner = request.writesDisplayCriteria ? .engine : .host
        return options
    }
}
