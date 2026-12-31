#if os(iOS)
    import AVFoundation
    import Combine
    import CoreMedia
    import Foundation

    /// AetherEngine for the car, through the phone player's coordinator so
    /// live recovery, log redaction, language preferences and AirPlay
    /// handling stay the same.
    @MainActor
    final class CarPlayAetherHost: CarPlayEngineHost {
        var onEvent: ((CarPlayEngineEvent) -> Void)?

        private let coordinator = AetherEngineCoordinator()
        private var transport: AnyCancellable?

        init() {
            coordinator.isHeadless = true
            coordinator.onTime = { [weak self] current, duration in
                self?.onEvent?(.time(current: current, duration: duration))
            }
            coordinator.onPlaybackFailure = { [weak self] failure in
                self?.onEvent?(.startupFailed(failure))
            }
            coordinator.onStalled = { [weak self] failure in
                self?.onEvent?(.stalled(failure))
            }
            transport = forwardTransport(
                isPlaying: coordinator.$isPlaying,
                isBuffering: coordinator.$isBuffering,
                hasStarted: coordinator.$hasStartedPlayback
            )
        }

        func load(_ media: PlayableMedia) {
            coordinator.configure(media: media)
        }

        func reload(replacingURL url: URL?) {
            coordinator.reload(replacingURL: url)
        }

        func setPaused(_ paused: Bool) {
            if paused == coordinator.isPlaying {
                coordinator.togglePlay()
            }
        }

        func seek(to seconds: TimeInterval) {
            coordinator.seek(to: seconds)
        }

        func stop() {
            coordinator.tearDown()
        }
    }

    /// AVPlayer for the car: the fallback for HLS and progressive files.
    /// External playback stays allowed, which is how the picture reaches the
    /// car's screen.
    @MainActor
    final class CarPlayAVPlayerHost: CarPlayEngineHost {
        var onEvent: ((CarPlayEngineEvent) -> Void)?

        private let coordinator = AVPlayerCoordinator()
        private var transport: AnyCancellable?
        private var duration: TimeInterval = 0
        private var loadedMedia: PlayableMedia?

        init() {
            coordinator.onDuration = { [weak self] duration in
                self?.duration = duration
            }
            coordinator.onTime = { [weak self] current in
                guard let self else { return }
                onEvent?(.time(current: current, duration: duration))
            }
            coordinator.onPlaybackFailure = { [weak self] in
                guard let self else { return }
                onEvent?(coordinator.hasStartedPlayback ? .stalled(.interrupted) : .startupFailed(.interrupted))
            }
            transport = forwardTransport(
                isPlaying: coordinator.$isPlaying,
                isBuffering: coordinator.$isBuffering,
                hasStarted: coordinator.$hasStartedPlayback
            )
        }

        func load(_ media: PlayableMedia) {
            duration = 0
            loadedMedia = media
            coordinator.configure(media: media)
        }

        func reload(replacingURL url: URL?) {
            guard var media = loadedMedia else { return }
            if let url {
                media = media.replacingURL(url)
            }
            let current = coordinator.player.currentTime().seconds
            if !media.isLive, current.isFinite, current > 0 {
                media = media.resuming(at: current)
            }
            coordinator.reload(media: media)
        }

        func setPaused(_ paused: Bool) {
            if paused == coordinator.isPlaying {
                coordinator.togglePlay()
            }
        }

        func seek(to seconds: TimeInterval) {
            coordinator.seek(to: seconds)
        }

        func stop() {
            loadedMedia = nil
            coordinator.tearDown()
        }
    }

    extension CarPlayEngineHost {
        /// Sends an engine's published flags to `onEvent` as transport events.
        func forwardTransport(
            isPlaying: Published<Bool>.Publisher,
            isBuffering: Published<Bool>.Publisher,
            hasStarted: Published<Bool>.Publisher
        ) -> AnyCancellable {
            isPlaying
                .combineLatest(isBuffering, hasStarted)
                .map { playing, buffering, started in
                    CarPlayEngineEvent.transport(isPlaying: playing, isBuffering: buffering, hasStarted: started)
                }
                .removeDuplicates()
                .sink { [weak self] event in self?.onEvent?(event) }
        }
    }

    nonisolated extension CarPlayEngineEvent {
        /// The transport state an engine's published flags amount to.
        static func transport(isPlaying: Bool, isBuffering: Bool, hasStarted: Bool) -> CarPlayEngineEvent {
            guard hasStarted, !isBuffering else { return .buffering }
            return isPlaying ? .playing : .paused
        }
    }
#endif
