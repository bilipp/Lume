#if os(iOS)
    import Foundation
    import Observation
    import OSLog
    import SwiftData

    /// Which engines may play a media in the car, in order. AetherEngine
    /// first; AVPlayer only for a source it can open (HLS or a progressive
    /// file). KSPlayer, VLC and LumeEngine never play in the car.
    nonisolated enum CarPlayEnginePolicy {
        static let order: [PlayerEngineKind] = [.aetherEngine, .avPlayer]

        static let progressiveExtensions: Set<String> = ["mp4", "m4v", "mov", "m4a", "mp3", "aac"]

        static func engines(for media: PlayableMedia) -> [PlayerEngineKind] {
            let unsupported = media.unsupportedEngines
            return order.filter { engine in
                guard !unsupported.contains(engine) else { return false }
                return engine != .avPlayer || avPlayerOpens(media.url)
            }
        }

        /// By path extension: a raw MPEG-TS or MKV stream is beyond AVPlayer.
        static func avPlayerOpens(_ url: URL) -> Bool {
            AetherLoadContext.isHLS(url) || progressiveExtensions.contains(url.pathExtension.lowercased())
        }

        /// The engine to try after `failed` could not start the stream, nil
        /// when the car gives up. A missing stream is missing for every engine.
        static func engine(
            after failed: PlayerEngineKind,
            failure: AetherEngineFailure,
            in engines: [PlayerEngineKind]
        ) -> PlayerEngineKind? {
            guard failure.fallsBackToNextEngine(reportsStartupFailure: true, hasStartedPlayback: false),
                  let index = engines.firstIndex(of: failed), engines.indices.contains(index + 1)
            else { return nil }
            return engines[index + 1]
        }
    }

    /// What an engine host reports to the car's controller.
    nonisolated enum CarPlayEngineEvent: Equatable {
        case buffering
        case playing
        case paused
        /// The stream never played.
        case startupFailed(AetherEngineFailure)
        /// A stream that played dropped.
        case stalled(AetherEngineFailure)
        case time(current: TimeInterval, duration: TimeInterval)
    }

    /// One engine driven without a view. A host keeps its engine across
    /// loads; `stop` leaves no source connection open.
    @MainActor
    protocol CarPlayEngineHost: AnyObject {
        var onEvent: ((CarPlayEngineEvent) -> Void)? { get set }
        func load(_ media: PlayableMedia)
        /// The same stream again after a drop, on `url` when given.
        func reload(replacingURL url: URL?)
        func setPaused(_ paused: Bool)
        func seek(to seconds: TimeInterval)
        func stop()
    }

    /// Plays one stream at a time for the CarPlay scene, with no SwiftUI
    /// view: AetherEngine, then AVPlayer once if Aether can't start it.
    /// Retries a dropped stream like the phone player does; reports a stream
    /// no engine could start through `onFailure`. Runs the phone player's
    /// session around it: audio session, Now Playing and its remote commands,
    /// channel history, watch progress, and the indexing and guide holds.
    @available(iOS 27.0, *)
    @MainActor
    @Observable
    final class CarPlayPlaybackController {
        enum Phase: Equatable {
            case idle
            /// Resolving the stream URL or waiting for the first frame.
            case starting
            case playing
            case paused
            case failed
        }

        typealias Resolver = (PlayableMedia) async throws -> PlayableMedia
        typealias URLRefresher = (PlayableMedia) async -> URL?

        private(set) var phase = Phase.idle
        /// The media as it was asked for, before any URL resolution.
        private(set) var media: PlayableMedia?
        private(set) var engine: PlayerEngineKind?
        /// What Now Playing and the progress writes read.
        @ObservationIgnored let clock = PlaybackClock()
        var position: TimeInterval {
            clock.current
        }

        var duration: TimeInterval {
            clock.duration
        }

        /// No engine could start the stream, or a drop used up its reconnects.
        @ObservationIgnored var onFailure: (() -> Void)?

        @ObservationIgnored private let makeHost: (PlayerEngineKind) -> CarPlayEngineHost
        @ObservationIgnored private let resolve: Resolver
        @ObservationIgnored private let refreshURL: URLRefresher
        @ObservationIgnored private let services: CarPlaySessionServices
        @ObservationIgnored private var hosts: [PlayerEngineKind: CarPlayEngineHost] = [:]
        @ObservationIgnored private var resolvedMedia: PlayableMedia?
        @ObservationIgnored private var engines: [PlayerEngineKind] = []
        @ObservationIgnored private var hasStarted = false
        @ObservationIgnored private var generation = 0
        @ObservationIgnored private var startTask: Task<Void, Never>?
        @ObservationIgnored private var urlRefresh: Task<Void, Never>?
        @ObservationIgnored private let reconnector = PlaybackRetryController()
        @ObservationIgnored private var isSessionActive = false
        @ObservationIgnored private var holdsAudio = false
        @ObservationIgnored private var nowPlayingTask: Task<Void, Never>?
        @ObservationIgnored private var neighboursTask: Task<Void, Never>?
        @ObservationIgnored private var samplerTask: Task<Void, Never>?
        @ObservationIgnored private(set) var neighbours = PlayerItemNavigation.Neighbours.none
        @ObservationIgnored private let swapper = PlayerMediaSwapper()
        /// The episode an explicit "next" marked watched; the swap's flush
        /// must not walk it back.
        @ObservationIgnored private var completedRef: PlayableMedia.ContentRef?

        init(
            makeHost: @escaping (PlayerEngineKind) -> CarPlayEngineHost,
            resolve: @escaping Resolver,
            refreshURL: @escaping URLRefresher,
            services: CarPlaySessionServices
        ) {
            self.makeHost = makeHost
            self.resolve = resolve
            self.refreshURL = refreshURL
            self.services = services
        }

        /// The app's engines and services, with Stalker placeholders resolved
        /// against `container` before each load.
        convenience init(container: ModelContainer, isChildProfile: @escaping () -> Bool) {
            self.init(
                makeHost: { kind -> CarPlayEngineHost in
                    kind == .avPlayer ? CarPlayAVPlayerHost() : CarPlayAetherHost()
                },
                resolve: { try await StalkerStreamResolver.resolve($0, container: container) },
                refreshURL: { await StalkerStreamResolver.freshURL(for: $0, container: container) },
                services: CarPlayAppSessionServices(container: container, isChildProfile: isChildProfile)
            )
        }

        private var activeHost: CarPlayEngineHost? {
            engine.flatMap { hosts[$0] }
        }

        // MARK: Transport

        /// Replaces whatever plays. Returns once the stream is handed to an
        /// engine, or has failed.
        func play(_ media: PlayableMedia) async {
            if isSessionActive {
                flushProgress(holdingLive: true)
            } else {
                beginSession()
            }
            completedRef = nil
            stopEngine()
            generation += 1
            let generation = generation
            self.media = media
            resolvedMedia = nil
            engines = CarPlayEnginePolicy.engines(for: media)
            clock.reset()
            clock.current = media.startTime
            phase = .starting
            services.recordHistory(media)
            publish(media)
            let task = Task {
                await self.start(media, generation: generation)
            }
            startTask = task
            await task.value
        }

        func setPaused(_ paused: Bool) {
            guard phase == .playing || phase == .paused else { return }
            activeHost?.setPaused(paused)
        }

        func togglePlay() {
            setPaused(phase == .playing)
        }

        func seek(to seconds: TimeInterval) {
            guard media?.isLive == false else { return }
            activeHost?.seek(to: seconds)
        }

        /// Plays the stream on `step`'s side, the next episode or the next
        /// channel in the list the stream was picked from. Reports whether
        /// anything started.
        @discardableResult
        func advance(_ step: PlayerMediaSwapper.Step) -> Bool {
            guard let media, neighbours.anchorID == media.id else { return false }
            return swapper.step(
                step,
                in: neighbours,
                onCompleteCurrentItem: { [weak self] in self?.completeEpisode() },
                select: { [weak self] target in
                    Task { await self?.play(target) }
                }
            )
        }

        /// Ends the stream, writes its progress and releases the engine's
        /// connection, the audio session and Now Playing.
        func stop() {
            generation += 1
            tearDown(to: .idle)
            media = nil
            resolvedMedia = nil
        }

        // MARK: Internals

        private func start(_ media: PlayableMedia, generation: Int) async {
            let resolved: PlayableMedia
            do {
                resolved = try await resolve(media)
            } catch {
                guard generation == self.generation else { return }
                Logger.carPlay.error("Stream URL could not be resolved: \(LogRedaction.describe(error), privacy: .public)")
                fail()
                return
            }
            guard generation == self.generation, !Task.isCancelled else { return }
            guard let first = engines.first else {
                Logger.carPlay.error("No car engine can open this stream")
                fail()
                return
            }
            resolvedMedia = resolved
            load(resolved, on: first)
        }

        private func load(_ media: PlayableMedia, on kind: PlayerEngineKind) {
            let host = host(for: kind)
            engine = kind
            hasStarted = false
            let generation = generation
            host.onEvent = { [weak self] event in
                guard let self, generation == self.generation, engine == kind else { return }
                handle(event)
            }
            if !holdsAudio {
                holdsAudio = true
                services.activateAudio(for: self)
            }
            Logger.carPlay.info("Car playback on \(kind.rawValue, privacy: .public), live: \(media.isLive)")
            host.load(media)
        }

        private func host(for kind: PlayerEngineKind) -> CarPlayEngineHost {
            if let host = hosts[kind] {
                return host
            }
            let host = makeHost(kind)
            hosts[kind] = host
            return host
        }

        private func handle(_ event: CarPlayEngineEvent) {
            switch event {
            case .playing:
                hasStarted = true
                reconnector.reset()
                phase = .playing
            case .paused:
                guard hasStarted else { return }
                if phase == .playing {
                    flushProgress(holdingLive: false)
                }
                phase = .paused
            case .buffering:
                if !hasStarted { phase = .starting }
            case let .time(current, total):
                clock.current = current
                if total.isFinite, total > 0, total != clock.duration { clock.duration = total }
            case let .startupFailed(failure):
                fallBack(after: failure)
            case let .stalled(failure):
                reconnect(after: failure)
            }
        }

        private func fallBack(after failure: AetherEngineFailure) {
            guard let failed = engine, let resolvedMedia,
                  let next = CarPlayEnginePolicy.engine(after: failed, failure: failure, in: engines)
            else {
                fail()
                return
            }
            hosts[failed]?.stop()
            services.noteEngineFallback(to: next)
            Logger.carPlay.info("\(failed.rawValue, privacy: .public) could not start the stream → \(next.rawValue, privacy: .public)")
            load(resolvedMedia, on: next)
        }

        private func reconnect(after failure: AetherEngineFailure) {
            let engineName = engine?.rawValue ?? "-"
            let givesUp = reconnector.reconnect(
                after: failure,
                engine: engineName,
                refreshStreamURL: refreshStreamURL,
                holdURLRefresh: { [weak self] in self?.urlRefresh = $0 },
                reload: { [weak self] url in self?.activeHost?.reload(replacingURL: url) }
            )
            if givesUp { fail() }
        }

        /// A refused Stalker link asks the portal for a fresh one; any other
        /// source reloads the URL it has.
        private var refreshStreamURL: (() async -> URL?)? {
            guard let media, StalkerLink.isPlaceholder(media.url) else { return nil }
            let refreshURL = refreshURL
            return { await refreshURL(media) }
        }

        private func fail() {
            tearDown(to: .failed)
            onFailure?()
        }

        private func tearDown(to end: Phase) {
            stopEngine()
            endSession()
            phase = end
        }

        private func stopEngine() {
            startTask?.cancel()
            startTask = nil
            urlRefresh?.cancel()
            urlRefresh = nil
            reconnector.reset()
            activeHost?.onEvent = nil
            activeHost?.stop()
            engine = nil
            hasStarted = false
        }

        // MARK: Session

        private func beginSession() {
            isSessionActive = true
            services.sessionBegan()
            samplerTask = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(PlaybackProgressPolicy.sampleInterval))
                    guard !Task.isCancelled, let self else { return }
                    bufferProgress()
                }
            }
        }

        /// Writes the stream's progress and lets go of everything the session
        /// held. Each release is guarded, so the phone player that took over
        /// keeps its own.
        private func endSession() {
            guard isSessionActive else { return }
            isSessionActive = false
            flushProgress(holdingLive: false)
            samplerTask?.cancel()
            samplerTask = nil
            neighboursTask?.cancel()
            neighboursTask = nil
            neighbours = .none
            nowPlayingTask?.cancel()
            nowPlayingTask = nil
            services.unpublish(clock: clock, owner: self)
            if holdsAudio {
                holdsAudio = false
                services.releaseAudio(for: self)
            }
            services.sessionEnded()
        }

        private func publish(_ media: PlayableMedia) {
            nowPlayingTask?.cancel()
            nowPlayingTask = services.publish(media, clock: clock, transport: transport, owner: self)
            neighboursTask?.cancel()
            neighbours = PlayerItemNavigation.Neighbours(
                axis: PlayerItemNavigation.axis(for: media), neighboursUnknown: true
            )
            let services = services
            neighboursTask = Task { [weak self] in
                let resolved = await services.neighbours(for: media)
                guard !Task.isCancelled, let self, self.media?.id == media.id else { return }
                neighbours = resolved
            }
        }

        private var transport: NowPlayingService.Transport {
            .init(
                isPlaying: { [weak self] in self?.phase == .playing },
                play: { [weak self] in self?.setPaused(false) },
                pause: { [weak self] in self?.setPaused(true) },
                seek: { [weak self] in self?.seek(to: $0) },
                advance: { [weak self] in self?.advance($0) ?? false }
            )
        }

        private func bufferProgress() {
            guard phase == .playing, let media,
                  let write = PlaybackProgressPolicy.sample(media, position: clock.current, duration: clock.duration)
            else { return }
            services.buffer(write)
        }

        private func flushProgress(holdingLive: Bool) {
            guard let media, let write = PlaybackProgressPolicy.flush(
                media, position: clock.current, duration: clock.duration,
                holdingLive: holdingLive, completedRef: completedRef
            ) else { return }
            services.persist(write)
        }

        private func completeEpisode() {
            guard let media, case .episode = media.contentRef else { return }
            completedRef = media.contentRef
            services.markWatched(media.contentRef, duration: clock.duration)
        }
    }
#endif
