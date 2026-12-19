import AVFoundation
import AVKit
import Combine
import CoreMedia
import Foundation
import OSLog

#if canImport(UIKit)
    import UIKit
#elseif canImport(AppKit)
    import AppKit
#endif

/// Owns the `AVPlayer` + `AVPlayerLayer` and bridges them to SwiftUI, mirroring
/// the surface the VLCKit and KSPlayer coordinators expose so the three engines
/// can share one set of custom controls.
///
/// The engine view used to host an `AVPlayerViewController` and lean on AVKit's
/// built-in transport. To match the other two engines' Apple-TV-style overlay,
/// this renders straight into an `AVPlayerLayer` (so there are no native
/// controls to fight with) and re-implements transport, track selection,
/// content-mode and Picture in Picture on top.
///
/// KVO / time-observer callbacks may arrive off the main thread, so every
/// UI-facing mutation hops to the main actor — the same discipline the VLCKit
/// coordinator follows.
final class AVPlayerCoordinator: NSObject, ObservableObject {
    @Published private(set) var isPlaying = false
    /// True while the player intends to play but is waiting on the buffer, so
    /// the host can raise a loading indicator (parity with KSPlayer/VLCKit).
    @Published private(set) var isBuffering = true
    @Published private(set) var isPipActive = false
    @Published private(set) var isPipSupported = false

    /// True once the stream has actually started playing. The host uses this to
    /// tell an initial-load failure (eligible for engine fallback) apart from a
    /// mid-stream drop.
    @Published private(set) var hasStartedPlayback = false

    /// Invoked when the stream can't be started: the item reports `.failed`, or
    /// no frame plays within `startupTimeout`. The engine view either falls back
    /// to the next engine or raises the failure overlay.
    var onPlaybackFailure: (() -> Void)?

    /// Invoked when the PiP window goes away, so the host can end the session
    /// if the user closed it rather than restoring the player.
    var onPictureInPictureStop: (() -> Void)?

    /// How long to wait for playback to start before declaring the stream dead.
    /// Set by the host before `configure` — shorter when a fallback engine is
    /// available so the hand-off is prompt.
    var startupTimeout: TimeInterval = 40

    /// Drives the content-mode (fit / fill) toggle in the overlay; applied to
    /// the player layer's `videoGravity`.
    @Published var isScaleAspectFill = false {
        didSet { applyVideoGravity() }
    }

    /// Live technical characteristics of the current video track, surfaced in
    /// the tvOS overlay's right-hand caption. `nil` until the item is ready.
    @Published private(set) var videoInfo: PlayerVideoInfo?

    /// Selectable audio / subtitle tracks, flattened for the overlay menus.
    @Published private(set) var audioTrackOptions: [PlayerTrackOption] = []
    @Published private(set) var textTrackOptions: [PlayerTrackOption] = []

    /// Current playback rate (1.0 == normal). Remembered across pause/resume so
    /// resuming honours a chosen speed.
    var playbackRate: Float {
        get { selectedRate }
        set {
            selectedRate = newValue
            if player.timeControlStatus != .paused {
                player.rate = newValue
            }
            objectWillChange.send()
        }
    }

    /// Silences this player without pausing it — Multi-View mutes every tile
    /// except the one carrying the audio.
    var isMuted: Bool {
        get { player.isMuted }
        set { player.isMuted = newValue }
    }

    /// Set before `attach` for a Multi-View tile. Several tiles play at once, so
    /// a tile must claim neither Picture in Picture nor the AirPlay route —
    /// those are single-stream affordances belonging to the full-screen player,
    /// and four players each grabbing external playback fight over one route.
    var isEmbedded = false {
        didSet {
            #if !os(visionOS)
                player.allowsExternalPlayback = !isEmbedded
            #endif
            #if os(iOS)
                player.usesExternalPlaybackWhileExternalScreenIsActive = !isEmbedded
            #endif
        }
    }

    var isAdoptedFromPreview = false

    /// Not `private`: set by the AVPlayerCoordinator+Volume extension (separate file).
    @Published var isExternalPlaybackActive = false
    var externalPlaybackObservation: NSKeyValueObservation?

    var onTime: ((TimeInterval) -> Void)?
    var onDuration: ((TimeInterval) -> Void)?

    let player = AVPlayer()

    private weak var playerLayer: AVPlayerLayer?
    private(set) var item: AVPlayerItem?

    /// Not `private`: read by the AVPlayerCoordinator+Languages extension.
    private(set) var isLive = false
    private var startTime: TimeInterval = 0
    private var needsResume = false
    private var didSeekResume = false
    private var selectedRate: Float = 1.0

    /// The stream currently loaded, kept so the failure-retry path can rebuild it.
    private var currentMedia: PlayableMedia?

    /// Fires `onPlaybackFailure` if playback never starts within `startupTimeout`.
    private var startupWatchdog: Task<Void, Never>?
    /// Guards `onPlaybackFailure` so a failure is reported at most once per load.
    private var didReportFailure = false

    // Cached media-selection groups so the overlay can map an opaque option id
    // back to the `AVMediaSelectionOption` to select.
    // Not `private`: read by the AVPlayerCoordinator+Languages extension
    // (separate file).
    var audioGroup: AVMediaSelectionGroup?
    var legibleGroup: AVMediaSelectionGroup?
    var audioOptions: [AVMediaSelectionOption] = []
    var legibleOptions: [AVMediaSelectionOption] = []

    /// The viewer's ordered preferred track languages, snapshotted when a
    /// stream starts. Deliberately not re-read mid-session: changing the
    /// setting applies the next time playback starts. Not `private`: read by
    /// the AVPlayerCoordinator+Languages extension (separate file).
    var languageOptions = PlayerLanguageOptions(preferredAudioLanguages: [])
    /// A manual pick in the audio or subtitle menu outranks the preference for
    /// the rest of this stream. Kept across a same-URL rebuild (Try Again,
    /// stall recovery) and cleared when the URL changes, so it can never leak
    /// into the next channel or episode. Persisted nowhere. Not `private`:
    /// read by the AVPlayerCoordinator+Languages extension (separate file).
    var hasManualTrackSelection = false

    private var timeObserver: Any?
    private var statusObservation: NSKeyValueObservation?
    private var durationObservation: NSKeyValueObservation?
    private var timeControlObservation: NSKeyValueObservation?
    private var presentationSizeObservation: NSKeyValueObservation?
    private var trackLoadTask: Task<Void, Never>?

    private var pipController: AVPictureInPictureController?

    override init() {
        player.automaticallyWaitsToMinimizeStalling = true
        // Hand video to an AirPlay receiver natively when one is picked — the
        // other two engines render into their own layers and can't do this, so
        // AVPlayer is the engine that delivers full-screen AirPlay video (#103).
        #if !os(visionOS)
            player.allowsExternalPlayback = true
        #endif
        #if os(iOS)
            player.usesExternalPlaybackWhileExternalScreenIsActive = true
        #endif
        super.init()
    }

    /// Multi-View tiles must be marked embedded *before* the container mounts —
    /// `attach(layer:)` is where Picture in Picture would otherwise be wired, and
    /// that runs during layout, ahead of any `onAppear`.
    convenience init(isEmbedded: Bool) {
        self.init()
        self.isEmbedded = isEmbedded
    }

    // MARK: - Layer attachment

    /// The container view hands its `AVPlayerLayer` over once it mounts. PiP can
    /// only be set up against a real layer, so it is wired here too.
    func attach(layer: AVPlayerLayer) {
        // A coordinator full screen adopted from the tvOS Guide preview is
        // still on that tile's layer, which stays mounted under the cover.
        if isAdoptedFromPreview, let previous = playerLayer, previous !== layer {
            previous.player = nil
        }
        playerLayer = layer
        layer.player = player
        applyVideoGravity()
        if !isEmbedded {
            setUpPictureInPicture(with: layer)
        }
    }

    // MARK: - Configure / reload

    func configure(media: PlayableMedia) {
        load(media: media)
    }

    /// Swap the current stream for a different one without tearing down the
    /// player or its render surface — used when the viewer picks another episode
    /// or surfs to another live channel.
    func reload(media: PlayableMedia) {
        load(media: media)
    }

    /// Takes `media` over without replacing the item when the current one is
    /// already healthily playing that same stream, as a session adopted from
    /// the tvOS Guide preview is; `false` means the caller has to load it.
    func keepLoadedItem(as media: PlayableMedia) -> Bool {
        guard let currentMedia, let item, player.currentItem === item,
              item.status != .failed, !didReportFailure,
              media.url == currentMedia.url,
              media.httpHeaders == currentMedia.httpHeaders,
              media.userAgent == currentMedia.userAgent,
              media.startTime == currentMedia.startTime
        else { return false }
        self.currentMedia = media
        isLive = media.isLive
        beginStartupTracking(isLive: media.isLive)
        let duration = item.duration.seconds
        if duration.isFinite, duration > 0 {
            onDuration?(duration)
        }
        Logger.player.log("AVPlayer load skipped: this stream is already loaded")
        return true
    }

    private func load(media: PlayableMedia) {
        teardownItemObservers()
        trackLoadTask?.cancel()

        if media.url != currentMedia?.url {
            hasManualTrackSelection = false
        }
        languageOptions = PlayerLanguageOptions.load()
        currentMedia = media
        isLive = media.isLive
        startTime = media.startTime
        needsResume = !media.isLive && media.startTime > 1
        didSeekResume = false
        videoInfo = nil
        audioTrackOptions = []
        textTrackOptions = []
        isBuffering = true
        hasStartedPlayback = false
        didReportFailure = false
        beginStartupTracking(isLive: media.isLive)

        var assetOptions: [String: Any] = [:]
        if let headers = media.httpHeaders, !headers.isEmpty {
            assetOptions["AVURLAssetHTTPHeaderFieldsKey"] = headers
        }
        if let userAgent = media.userAgent {
            assetOptions[AVURLAssetHTTPUserAgentKey] = userAgent
        }
        let asset = AVURLAsset(url: media.url, options: assetOptions.isEmpty ? nil : assetOptions)
        let newItem = AVPlayerItem(asset: asset)
        newItem.preferredForwardBufferDuration = media.isLive ? 4 : 8
        newItem.textStyleRules = SubtitleStyle.current().avTextStyleRules
        item = newItem

        attachItemObservers(to: newItem)
        loadTracks(from: asset, item: newItem)

        player.replaceCurrentItem(with: newItem)
        // swiftlint:disable:next line_length
        Logger.player.log("AVPlayer load: live=\(media.isLive, privacy: .public) startTime=\(media.startTime, format: .fixed(precision: 1), privacy: .public)s url=\(media.url.absoluteString, privacy: .private(mask: .hash))")
        player.playImmediately(atRate: selectedRate)
    }

    private func beginStartupTracking(isLive: Bool) {
        PlaybackQoE.shared.beginStartup(engine: .avPlayer, isLive: isLive)
        if hasStartedPlayback {
            PlaybackQoE.shared.noteFirstFrame()
        } else {
            startStartupWatchdog()
        }
    }

    // MARK: - Failure handling

    /// Arm the startup watchdog. Cancelled once playback actually starts.
    private func startStartupWatchdog() {
        startupWatchdog?.cancel()
        startupWatchdog = Task { @MainActor [weak self] in
            guard let self else { return }
            try? await Task.sleep(nanoseconds: UInt64(startupTimeout * 1_000_000_000))
            guard !Task.isCancelled, !hasStartedPlayback else { return }
            Logger.player.error("AVPlayer startup watchdog: no playback within \(startupTimeout, format: .fixed(precision: 0), privacy: .public)s, declaring stream dead")
            reportFailure()
        }
    }

    private func cancelStartupWatchdog() {
        startupWatchdog?.cancel()
        startupWatchdog = nil
    }

    /// Report a stream that couldn't be started. Fires `onPlaybackFailure` at
    /// most once per load; the engine view decides whether to fall back or show
    /// the failure overlay.
    private func reportFailure() {
        guard !didReportFailure else { return }
        didReportFailure = true
        if !hasStartedPlayback {
            PlaybackQoE.shared.noteStartupFailure()
        }
        cancelStartupWatchdog()
        Logger.player.error("AVPlayer playback failure reported")
        onPlaybackFailure?()
    }

    /// Re-prepare the current stream after a failure (the Try Again button).
    func retryAfterFailure() {
        guard let currentMedia else { return }
        load(media: currentMedia)
    }

    // MARK: - Teardown

    func tearDown() {
        teardownItemObservers()
        trackLoadTask?.cancel()
        cancelStartupWatchdog()
        PlaybackQoE.shared.endSession()
        pipController?.stopPictureInPicture()
        pipController = nil
        player.pause()
        player.replaceCurrentItem(with: nil)
        playerLayer?.player = nil
        Logger.player.log("AVPlayer tearDown")
    }

    func pauseForBackground() {
        guard !isPipActive, player.timeControlStatus != .paused else { return }
        player.pause()
    }

    // MARK: - Transport

    func togglePlay() {
        if player.timeControlStatus == .paused {
            player.playImmediately(atRate: selectedRate)
        } else {
            player.pause()
        }
    }

    func skip(by seconds: Double) {
        let current = player.currentTime().seconds
        let base = current.isFinite ? current : 0
        var target = base + seconds
        if let duration = item?.duration.seconds, duration.isFinite {
            target = min(target, duration)
        }
        seek(to: max(target, 0))
    }

    /// Seek to an absolute time (in seconds).
    func seek(to seconds: TimeInterval) {
        let time = CMTime(seconds: seconds, preferredTimescale: 600)
        player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero)
    }

    // MARK: - Picture in Picture

    func togglePictureInPicture() {
        guard let pipController else { return }
        if pipController.isPictureInPictureActive {
            pipController.stopPictureInPicture()
        } else {
            pipController.startPictureInPicture()
        }
    }

    private func setUpPictureInPicture(with layer: AVPlayerLayer) {
        guard AVPictureInPictureController.isPictureInPictureSupported() else {
            isPipSupported = false
            return
        }
        let controller = AVPictureInPictureController(playerLayer: layer)
        controller?.delegate = self
        #if os(iOS)
            controller?.canStartPictureInPictureAutomaticallyFromInline = true
        #endif
        pipController = controller
        isPipSupported = controller != nil
    }

    // MARK: - Track selection

    func selectAudioTrack(id: String) {
        guard let audioGroup, let index = Int(id), audioOptions.indices.contains(index) else { return }
        hasManualTrackSelection = true
        item?.select(audioOptions[index], in: audioGroup)
        refreshTrackSelection()
    }

    /// `nil` disables subtitles ("Off").
    func selectTextTrack(id: String?) {
        guard let legibleGroup else { return }
        hasManualTrackSelection = true
        if let id, let index = Int(id), legibleOptions.indices.contains(index) {
            item?.select(legibleOptions[index], in: legibleGroup)
        } else {
            item?.select(nil, in: legibleGroup)
        }
        refreshTrackSelection()
    }

    private func loadTracks(from asset: AVAsset, item: AVPlayerItem) {
        trackLoadTask = Task { [weak self] in
            let audio = try? await asset.loadMediaSelectionGroup(for: .audible)
            let legible = try? await asset.loadMediaSelectionGroup(for: .legible)
            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                guard let self, self.item === item else { return }
                audioGroup = audio
                legibleGroup = legible
                audioOptions = audio?.options ?? []
                legibleOptions = legible?.options ?? []
                applyPreferredLanguages(to: item)
                refreshTrackSelection()
            }
        }
    }

    /// Rebuild the published track lists from the item's current selection.
    private func refreshTrackSelection() {
        guard let item else {
            audioTrackOptions = []
            textTrackOptions = []
            return
        }
        let selection = item.currentMediaSelection

        if let audioGroup, audioOptions.count > 1 {
            let selected = selection.selectedMediaOption(in: audioGroup)
            audioTrackOptions = audioOptions.enumerated().map { index, option in
                PlayerTrackOption(id: String(index), label: option.displayName, isSelected: option == selected)
            }
        } else {
            audioTrackOptions = []
        }

        if let legibleGroup, !legibleOptions.isEmpty {
            let selected = selection.selectedMediaOption(in: legibleGroup)
            textTrackOptions = legibleOptions.enumerated().map { index, option in
                PlayerTrackOption(id: String(index), label: option.displayName, isSelected: option == selected)
            }
        } else {
            textTrackOptions = []
        }
    }

    /// Raw BCP-47 tag for a selection option. `extendedLanguageTag` keeps the
    /// region ("pt-BR"); `locale` is the fallback for options that only carry
    /// one. Handed on un-normalized — `TrackLanguageMatcher` does that.
    /// Not `private`: read by the AVPlayerCoordinator+Languages extension
    /// (separate file).
    nonisolated static func languageTag(of option: AVMediaSelectionOption) -> String? {
        option.extendedLanguageTag ?? option.locale?.identifier
    }

    // MARK: - Content mode

    private func applyVideoGravity() {
        playerLayer?.videoGravity = isScaleAspectFill ? .resizeAspectFill : .resizeAspect
    }

    // MARK: - Observers

    private func attachItemObservers(to item: AVPlayerItem) {
        let interval = CMTime(seconds: 0.5, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            guard let self else { return }
            let secs = time.seconds
            guard secs.isFinite else { return }
            MainActor.assumeIsolated { self.onTime?(secs) }
        }

        durationObservation = item.observe(\.duration, options: [.new, .initial]) { [weak self] item, _ in
            let secs = item.duration.seconds
            guard secs.isFinite, secs > 0 else { return }
            DispatchQueue.main.async { [weak self] in self?.onDuration?(secs) }
        }

        statusObservation = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            switch item.status {
            case .readyToPlay:
                DispatchQueue.main.async { [weak self] in
                    self?.seekToResumeIfNeeded()
                    self?.refreshVideoInfo()
                    self?.refreshTrackSelection()
                }
            case .failed:
                // The item can't be played (bad URL, unsupported container/codec).
                DispatchQueue.main.async { [weak self] in self?.reportFailure() }
            default:
                break
            }
        }

        timeControlObservation = player.observe(\.timeControlStatus, options: [.new, .initial]) { [weak self] player, _ in
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                isPlaying = player.timeControlStatus != .paused
                isBuffering = player.timeControlStatus == .waitingToPlayAtSpecifiedRate
                if isBuffering {
                    PlaybackQoE.shared.noteStallBegan()
                } else {
                    PlaybackQoE.shared.noteStallEnded()
                }
                if player.timeControlStatus == .playing {
                    hasStartedPlayback = true
                    PlaybackQoE.shared.noteFirstFrame()
                    cancelStartupWatchdog()
                }
            }
        }

        presentationSizeObservation = item.observe(\.presentationSize, options: [.new]) { [weak self] _, _ in
            DispatchQueue.main.async { [weak self] in self?.refreshVideoInfo() }
        }
    }

    private func teardownItemObservers() {
        if let timeObserver {
            player.removeTimeObserver(timeObserver)
            self.timeObserver = nil
        }
        statusObservation?.invalidate()
        statusObservation = nil
        durationObservation?.invalidate()
        durationObservation = nil
        timeControlObservation?.invalidate()
        timeControlObservation = nil
        presentationSizeObservation?.invalidate()
        presentationSizeObservation = nil
    }

    // MARK: - Resume

    /// Seek to the saved position once the item is ready. Acts at most once.
    private func seekToResumeIfNeeded() {
        guard needsResume, !didSeekResume, let item, item.status == .readyToPlay else { return }
        didSeekResume = true
        let target = CMTime(seconds: startTime, preferredTimescale: 600)
        player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
    }

    // MARK: - Video info

    private func refreshVideoInfo() {
        let size = item?.presentationSize ?? .zero
        let width = Int(size.width.rounded())
        let height = Int(size.height.rounded())
        guard width > 0, height > 0 else {
            if videoInfo != nil { videoInfo = nil }
            return
        }
        let info = PlayerVideoInfo(width: width, height: height, fps: 0, codec: nil)
        if info != videoInfo { videoInfo = info }
    }
}

// MARK: - AVPictureInPictureControllerDelegate

extension AVPlayerCoordinator: AVPictureInPictureControllerDelegate {
    /// Raised at *will* start: automatic PiP begins as the app leaves the
    /// foreground, and `pauseForBackground` must already see it by the time
    /// the scene reaches `.background`, before `didStart` arrives.
    func pictureInPictureControllerWillStartPictureInPicture(_: AVPictureInPictureController) {
        isPipActive = true
    }

    func pictureInPictureControllerDidStartPictureInPicture(_: AVPictureInPictureController) {
        isPipActive = true
    }

    func pictureInPictureControllerDidStopPictureInPicture(_: AVPictureInPictureController) {
        isPipActive = false
        onPictureInPictureStop?()
    }

    func pictureInPictureController(
        _: AVPictureInPictureController,
        failedToStartPictureInPictureWithError error: Error
    ) {
        isPipActive = false
        Logger.player.error("AVPlayer PiP failed to start: \(error.localizedDescription, privacy: .public)")
    }
}
