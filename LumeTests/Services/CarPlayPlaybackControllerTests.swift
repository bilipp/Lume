#if os(iOS)
    import Foundation
    @testable import Lume
    import Testing

    @MainActor
    private final class StubEngineHost: CarPlayEngineHost {
        var onEvent: ((CarPlayEngineEvent) -> Void)?
        private(set) var loaded: [PlayableMedia] = []
        private(set) var reloadedURLs: [URL?] = []
        private(set) var pauses: [Bool] = []
        private(set) var seeks: [TimeInterval] = []
        private(set) var stopCount = 0

        func load(_ media: PlayableMedia) {
            loaded.append(media)
        }

        func reload(replacingURL url: URL?) {
            reloadedURLs.append(url)
        }

        func setPaused(_ paused: Bool) {
            pauses.append(paused)
        }

        func seek(to seconds: TimeInterval) {
            seeks.append(seconds)
        }

        func stop() {
            stopCount += 1
        }

        func send(_ event: CarPlayEngineEvent) {
            onEvent?(event)
        }
    }

    private struct ResolveError: Error {}

    @MainActor
    private final class RecordingServices: CarPlaySessionServices {
        enum Event: Equatable {
            case began, ended, audioOn, audioOff, history(String), published(String), unpublished
        }

        private(set) var events: [Event] = []
        private(set) var buffered: [WatchProgressWriter.Write] = []
        private(set) var persisted: [WatchProgressWriter.Write] = []
        private(set) var watched: [PlayableMedia.ContentRef] = []
        private(set) var fallbacks: [PlayerEngineKind] = []
        private(set) var transport: NowPlayingService.Transport?
        var neighbours = PlayerItemNavigation.Neighbours.none

        func sessionBegan() {
            events.append(.began)
        }

        func sessionEnded() {
            events.append(.ended)
        }

        func activateAudio(for _: AnyObject) {
            events.append(.audioOn)
        }

        func releaseAudio(for _: AnyObject) {
            events.append(.audioOff)
        }

        func recordHistory(_ media: PlayableMedia) {
            events.append(.history(media.id))
        }

        func publish(
            _ media: PlayableMedia,
            clock _: PlaybackClock,
            transport: NowPlayingService.Transport,
            owner _: AnyObject
        ) -> Task<Void, Never> {
            events.append(.published(media.id))
            self.transport = transport
            return Task {}
        }

        func unpublish(clock _: PlaybackClock, owner _: AnyObject) {
            events.append(.unpublished)
        }

        func buffer(_ write: WatchProgressWriter.Write) {
            buffered.append(write)
        }

        func persist(_ write: WatchProgressWriter.Write) {
            persisted.append(write)
        }

        func markWatched(_ ref: PlayableMedia.ContentRef, duration _: TimeInterval) {
            watched.append(ref)
        }

        func noteEngineFallback(to engine: PlayerEngineKind) {
            fallbacks.append(engine)
        }

        func neighbours(for media: PlayableMedia) async -> PlayerItemNavigation.Neighbours {
            var resolved = neighbours
            resolved.anchorID = media.id
            return resolved
        }
    }

    @Suite("CarPlay playback controller")
    @MainActor
    struct CarPlayPlaybackControllerTests {
        private static func media(
            _ path: String,
            kind: PlayableMedia.Kind = .live,
            ref: PlayableMedia.ContentRef? = nil,
            url: URL? = nil
        ) -> PlayableMedia {
            PlayableMedia(
                id: path,
                url: url ?? URL(string: "http://example.invalid/\(path)")!,
                title: "Fictional Channel",
                subtitle: nil,
                posterURL: nil,
                kind: kind,
                startTime: 0,
                contentRef: ref ?? (kind == .live ? .live(path) : .movie(path))
            )
        }

        @available(iOS 27.0, *)
        @MainActor
        private final class Harness {
            var hosts: [PlayerEngineKind: StubEngineHost] = [:]
            var resolveFails = false
            var refreshed: [String] = []
            let services = RecordingServices()

            func controller() -> CarPlayPlaybackController {
                CarPlayPlaybackController(
                    makeHost: { kind in
                        let host = StubEngineHost()
                        self.hosts[kind] = host
                        return host
                    },
                    resolve: { media in
                        if self.resolveFails { throw ResolveError() }
                        return media
                    },
                    refreshURL: { media in
                        self.refreshed.append(media.id)
                        return nil
                    },
                    services: services
                )
            }
        }

        // MARK: Policy

        @Test
        func `HLS may fall back to AVPlayer`() {
            #expect(CarPlayEnginePolicy.engines(for: Self.media("live/1.m3u8")) == [.aetherEngine, .avPlayer])
        }

        @Test
        func `a progressive file may fall back to AVPlayer`() {
            #expect(CarPlayEnginePolicy.engines(for: Self.media("movie/1.mp4", kind: .vod)) == [.aetherEngine, .avPlayer])
        }

        @Test
        func `raw MPEG-TS and MKV play on AetherEngine only`() {
            #expect(CarPlayEnginePolicy.engines(for: Self.media("live/1.ts")) == [.aetherEngine])
            #expect(CarPlayEnginePolicy.engines(for: Self.media("movie/1.mkv", kind: .vod)) == [.aetherEngine])
        }

        @Test
        func `a missing stream never falls back`() {
            let engines: [PlayerEngineKind] = [.aetherEngine, .avPlayer]
            #expect(CarPlayEnginePolicy.engine(after: .aetherEngine, failure: .notFound, in: engines) == nil)
            #expect(CarPlayEnginePolicy.engine(after: .aetherEngine, failure: .unsupported, in: engines) == .avPlayer)
            #expect(CarPlayEnginePolicy.engine(after: .avPlayer, failure: .unsupported, in: engines) == nil)
        }

        @Test
        func `transport flags map to one event`() {
            #expect(CarPlayEngineEvent.transport(isPlaying: true, isBuffering: false, hasStarted: false) == .buffering)
            #expect(CarPlayEngineEvent.transport(isPlaying: true, isBuffering: false, hasStarted: true) == .playing)
            #expect(CarPlayEngineEvent.transport(isPlaying: true, isBuffering: true, hasStarted: true) == .buffering)
            #expect(CarPlayEngineEvent.transport(isPlaying: false, isBuffering: false, hasStarted: true) == .paused)
        }

        // MARK: Controller

        @Test
        @available(iOS 27.0, *)
        func `plays on AetherEngine first`() async {
            let harness = Harness()
            let controller = harness.controller()
            await controller.play(Self.media("live/1.m3u8"))
            #expect(controller.engine == .aetherEngine)
            #expect(controller.phase == .starting)
            #expect(harness.hosts[.aetherEngine]?.loaded.count == 1)

            harness.hosts[.aetherEngine]?.send(.playing)
            #expect(controller.phase == .playing)
            harness.hosts[.aetherEngine]?.send(.paused)
            #expect(controller.phase == .paused)
        }

        @Test
        @available(iOS 27.0, *)
        func `a startup failure falls back to AVPlayer once`() async {
            let harness = Harness()
            var failures = 0
            let controller = harness.controller()
            controller.onFailure = { failures += 1 }
            await controller.play(Self.media("live/1.m3u8"))
            harness.hosts[.aetherEngine]?.send(.startupFailed(.unsupported))
            #expect(controller.engine == .avPlayer)
            #expect(harness.hosts[.aetherEngine]?.stopCount == 1)
            #expect(harness.hosts[.avPlayer]?.loaded.count == 1)
            #expect(failures == 0)

            harness.hosts[.avPlayer]?.send(.startupFailed(.interrupted))
            #expect(controller.phase == .failed)
            #expect(failures == 1)
            #expect(harness.services.fallbacks == [.avPlayer])
        }

        @Test
        @available(iOS 27.0, *)
        func `a stream AVPlayer can't open fails without a fallback`() async {
            let harness = Harness()
            var failures = 0
            let controller = harness.controller()
            controller.onFailure = { failures += 1 }
            await controller.play(Self.media("live/1.ts"))
            harness.hosts[.aetherEngine]?.send(.startupFailed(.unsupported))
            #expect(controller.phase == .failed)
            #expect(harness.hosts[.avPlayer] == nil)
            #expect(failures == 1)
        }

        @Test
        @available(iOS 27.0, *)
        func `an unresolvable stream fails before any engine loads`() async {
            let harness = Harness()
            harness.resolveFails = true
            let controller = harness.controller()
            await controller.play(Self.media("live/1.m3u8"))
            #expect(controller.phase == .failed)
            #expect(harness.hosts.isEmpty)
        }

        @Test
        @available(iOS 27.0, *)
        func `a late event from the previous engine is ignored`() async {
            let harness = Harness()
            let controller = harness.controller()
            await controller.play(Self.media("live/1.m3u8"))
            let aether = harness.hosts[.aetherEngine]
            let staleHandler = aether?.onEvent
            aether?.send(.startupFailed(.unsupported))
            staleHandler?(.playing)
            #expect(controller.phase == .starting)
            harness.hosts[.avPlayer]?.send(.playing)
            #expect(controller.phase == .playing)
        }

        @Test
        @available(iOS 27.0, *)
        func `a new stream replaces the playing one`() async {
            let harness = Harness()
            let controller = harness.controller()
            await controller.play(Self.media("live/1.m3u8"))
            harness.hosts[.aetherEngine]?.send(.playing)
            await controller.play(Self.media("live/2.m3u8"))
            #expect(harness.hosts[.aetherEngine]?.stopCount == 1)
            #expect(harness.hosts[.aetherEngine]?.loaded.map(\.id) == ["live/1.m3u8", "live/2.m3u8"])
            #expect(controller.phase == .starting)
            #expect(controller.media?.id == "live/2.m3u8")
        }

        @Test
        @available(iOS 27.0, *)
        func `pause and resume reach the engine only once playing`() async {
            let harness = Harness()
            let controller = harness.controller()
            await controller.play(Self.media("live/1.m3u8"))
            controller.togglePlay()
            #expect(harness.hosts[.aetherEngine]?.pauses.isEmpty == true)
            harness.hosts[.aetherEngine]?.send(.playing)
            controller.togglePlay()
            harness.hosts[.aetherEngine]?.send(.paused)
            controller.togglePlay()
            #expect(harness.hosts[.aetherEngine]?.pauses == [true, false])
        }

        @Test
        @available(iOS 27.0, *)
        func `stop releases the engine`() async {
            let harness = Harness()
            let controller = harness.controller()
            await controller.play(Self.media("movie/1.mp4", kind: .vod))
            harness.hosts[.aetherEngine]?.send(.time(current: 12, duration: 600))
            #expect(controller.position == 12)
            #expect(controller.duration == 600)
            controller.stop()
            #expect(controller.phase == .idle)
            #expect(controller.engine == nil)
            #expect(controller.media == nil)
            #expect(harness.hosts[.aetherEngine]?.stopCount == 1)
            #expect(harness.hosts[.aetherEngine]?.onEvent == nil)
        }

        @Test
        @available(iOS 27.0, *)
        func `a missing stream after playing fails without reconnecting`() async {
            let harness = Harness()
            let controller = harness.controller()
            await controller.play(Self.media("live/1.m3u8"))
            harness.hosts[.aetherEngine]?.send(.playing)
            harness.hosts[.aetherEngine]?.send(.stalled(.notFound))
            #expect(controller.phase == .failed)
            #expect(harness.hosts[.aetherEngine]?.reloadedURLs.isEmpty == true)
        }

        // MARK: Progress policy

        @Test
        func `a flush writes the live touch, held on a swap`() {
            let media = Self.media("live/1.m3u8")
            let write = PlaybackProgressPolicy.flush(media, position: 40, duration: 0, holdingLive: true, completedRef: nil)
            #expect(write?.ref == .live("live/1.m3u8"))
            #expect(write?.holdLive == true)
            #expect(write?.force == true)
        }

        @Test
        func `a flush skips the episode an explicit next completed`() {
            let media = Self.media("episode/1.mp4", kind: .vod, ref: .episode("e1"))
            #expect(PlaybackProgressPolicy.flush(media, position: 60, duration: 600, holdingLive: false, completedRef: .episode("e1")) == nil)
            #expect(PlaybackProgressPolicy.flush(media, position: 60, duration: 600, holdingLive: false, completedRef: nil)?.progress == 60)
        }

        @Test
        func `only movies and episodes buffer samples`() {
            #expect(PlaybackProgressPolicy.sample(Self.media("live/1.m3u8"), position: 40, duration: 0) == nil)
            let write = PlaybackProgressPolicy.sample(Self.media("movie/1.mp4", kind: .vod), position: 40, duration: 600)
            #expect(write?.ref == .movie("movie/1.mp4"))
            #expect(write?.force == false)
        }

        // MARK: Session

        @Test
        @available(iOS 27.0, *)
        func `a session holds audio from the first load until stop`() async {
            let harness = Harness()
            let controller = harness.controller()
            await controller.play(Self.media("live/1.m3u8"))
            #expect(harness.services.events == [.began, .history("live/1.m3u8"), .published("live/1.m3u8"), .audioOn])
            harness.hosts[.aetherEngine]?.send(.startupFailed(.unsupported))
            #expect(harness.services.events.count(where: { $0 == .audioOn }) == 1)

            controller.stop()
            #expect(Array(harness.services.events.suffix(3)) == [.unpublished, .audioOff, .ended])
        }

        @Test
        @available(iOS 27.0, *)
        func `an unresolvable stream never takes the audio session`() async {
            let harness = Harness()
            harness.resolveFails = true
            let controller = harness.controller()
            await controller.play(Self.media("live/1.m3u8"))
            #expect(!harness.services.events.contains(.audioOn))
            #expect(harness.services.events.last == .ended)
        }

        @Test
        @available(iOS 27.0, *)
        func `a swap keeps one session and holds the outgoing touch`() async {
            let harness = Harness()
            let controller = harness.controller()
            await controller.play(Self.media("live/1.m3u8"))
            harness.hosts[.aetherEngine]?.send(.time(current: 30, duration: 0))
            await controller.play(Self.media("live/2.m3u8"))
            #expect(harness.services.events.count(where: { $0 == .began }) == 1)
            #expect(harness.services.events.contains(.history("live/2.m3u8")))
            #expect(harness.services.persisted.map(\.ref) == [.live("live/1.m3u8")])
            #expect(harness.services.persisted.first?.holdLive == true)
            #expect(controller.position == 0)
        }

        @Test
        @available(iOS 27.0, *)
        func `pausing and stopping flush the position`() async {
            let harness = Harness()
            let controller = harness.controller()
            await controller.play(Self.media("movie/1.mp4", kind: .vod))
            let host = harness.hosts[.aetherEngine]
            host?.send(.playing)
            host?.send(.time(current: 120, duration: 3600))
            host?.send(.paused)
            #expect(harness.services.persisted.map(\.progress) == [120])
            controller.stop()
            #expect(harness.services.persisted.map(\.progress) == [120, 120])
            #expect(harness.services.persisted.last?.holdLive == false)
        }

        @Test
        @available(iOS 27.0, *)
        func `the Now Playing commands drive the engine`() async {
            let harness = Harness()
            let controller = harness.controller()
            await controller.play(Self.media("movie/1.mp4", kind: .vod))
            let host = harness.hosts[.aetherEngine]
            host?.send(.playing)
            let transport = harness.services.transport
            #expect(transport?.isPlaying() == true)
            transport?.pause()
            transport?.seek(300)
            #expect(host?.pauses == [true])
            #expect(host?.seeks == [300])
        }

        @Test
        @available(iOS 27.0, *)
        func `next episode marks the current one watched and plays the next`() async {
            let harness = Harness()
            let next = Self.media("episode/2.mp4", kind: .vod, ref: .episode("e2"))
            harness.services.neighbours = PlayerItemNavigation.Neighbours(axis: .episode, next: next)
            let controller = harness.controller()
            await controller.play(Self.media("episode/1.mp4", kind: .vod, ref: .episode("e1")))
            harness.hosts[.aetherEngine]?.send(.time(current: 200, duration: 1800))
            for _ in 0 ..< 50 where controller.neighbours.anchorID == nil {
                await Task.yield()
            }
            #expect(controller.advance(.next))
            #expect(harness.services.watched == [.episode("e1")])
            for _ in 0 ..< 50 where controller.media?.id != next.id {
                await Task.yield()
            }
            #expect(controller.media?.id == next.id)
            #expect(harness.services.persisted.isEmpty)
        }

        @Test
        @available(iOS 27.0, *)
        func `only a Stalker stream asks for a fresh URL on reconnect`() async throws {
            let harness = Harness()
            let controller = harness.controller()
            let stalker = try #require(URL(string: "lumestalker://itv?cmd=fictional"))
            await controller.play(Self.media("live/1", url: stalker))
            harness.hosts[.aetherEngine]?.send(.playing)
            harness.hosts[.aetherEngine]?.send(.stalled(.unauthorized))
            for _ in 0 ..< 200 where harness.refreshed.isEmpty {
                try await Task.sleep(for: .milliseconds(20))
            }
            #expect(harness.refreshed == ["live/1"])
        }
    }
#endif
