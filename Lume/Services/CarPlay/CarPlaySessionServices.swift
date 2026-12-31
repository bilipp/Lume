#if os(iOS)
    import Foundation
    import SwiftData

    /// The app services a car playback session touches, the same ones the
    /// phone player's host uses: the audio session, Now Playing, the channel
    /// history, watch progress, background indexing and the guide refresh.
    @MainActor
    protocol CarPlaySessionServices: AnyObject {
        /// A session took the provider connection: the phone player and any
        /// cast let go of it, background indexing pauses and a background
        /// guide refresh waits.
        func sessionBegan()
        func sessionEnded()
        func activateAudio(for owner: AnyObject)
        func releaseAudio(for owner: AnyObject)
        /// `media` is now the stream playing, first or after a swap.
        func recordHistory(_ media: PlayableMedia)
        /// Publishes `media` to Now Playing until the returned task is cancelled.
        func publish(_ media: PlayableMedia, clock: PlaybackClock, transport: NowPlayingService.Transport, owner: AnyObject)
            -> Task<Void, Never>
        func unpublish(clock: PlaybackClock, owner: AnyObject)
        /// Stashes a progress sample in `WatchProgressBuffer`; no SwiftData.
        func buffer(_ write: WatchProgressWriter.Write)
        /// Writes progress on the writer's background context, in call order.
        func persist(_ write: WatchProgressWriter.Write)
        func markWatched(_ ref: PlayableMedia.ContentRef, duration: TimeInterval)
        /// Counts a switch to `engine` in the playback statistics.
        func noteEngineFallback(to engine: PlayerEngineKind)
        /// The previous and next stream for `media`.
        func neighbours(for media: PlayableMedia) async -> PlayerItemNavigation.Neighbours
    }

    /// The app's services for a car session, reading the catalog in
    /// `container`.
    @MainActor
    final class CarPlayAppSessionServices: CarPlaySessionServices {
        private let container: ModelContainer
        private let isChildProfile: () -> Bool
        private let indexingHoldOwner = "carplay-\(UUID().uuidString)"
        private lazy var writer = WatchProgressWriter(container: container)
        private var pendingWrite: Task<Void, Never>?

        init(container: ModelContainer, isChildProfile: @escaping () -> Bool) {
            self.container = container
            self.isChildProfile = isChildProfile
        }

        func sessionBegan() {
            PlaybackOwnershipCoordinator.shared.carWillPlay()
            ContentIndexingService.shared.suspend(for: indexingHoldOwner)
            ScreenOccupancy.shared.noteHeadlessPlayer(isActive: true)
        }

        func sessionEnded() {
            ContentIndexingService.shared.resume(for: indexingHoldOwner)
            ScreenOccupancy.shared.noteHeadlessPlayer(isActive: false)
            PlaybackOwnershipCoordinator.shared.carStopped()
        }

        func activateAudio(for owner: AnyObject) {
            PlayerAudioSession.activateForPlayback(for: owner)
        }

        func releaseAudio(for owner: AnyObject) {
            PlayerAudioSession.release(for: owner)
        }

        func recordHistory(_ media: PlayableMedia) {
            LiveChannelHistory.record(media)
        }

        func publish(
            _ media: PlayableMedia,
            clock: PlaybackClock,
            transport: NowPlayingService.Transport,
            owner: AnyObject
        ) -> Task<Void, Never> {
            NowPlayingService.shared.attachTransport(transport, owner: owner)
            let container = container
            return Task {
                await NowPlayingService.shared.runSession(media: media, clock: clock, container: container, owner: .car)
            }
        }

        func unpublish(clock: PlaybackClock, owner: AnyObject) {
            NowPlayingService.shared.detachTransport(owner: owner)
            NowPlayingService.shared.endSession(for: clock)
        }

        func buffer(_ write: WatchProgressWriter.Write) {
            WatchProgressBuffer.record(ref: write.ref, progress: write.progress, duration: write.duration)
        }

        func persist(_ write: WatchProgressWriter.Write) {
            let container = container
            pendingWrite = WatchProgressWriter.enqueue(write, on: writer, after: pendingWrite) { ref in
                WatchedServicesSync.sync(ref: ref, in: container.mainContext)
            }
        }

        func markWatched(_ ref: PlayableMedia.ContentRef, duration: TimeInterval) {
            let container = container
            pendingWrite = WatchProgressWriter.enqueueMarkWatched(
                ref: ref, duration: duration, on: writer, after: pendingWrite
            ) { ref in
                WatchedServicesSync.sync(ref: ref, in: container.mainContext)
            }
        }

        func noteEngineFallback(to engine: PlayerEngineKind) {
            PlaybackQoE.shared.noteEngineFallback(to: engine)
        }

        func neighbours(for media: PlayableMedia) async -> PlayerItemNavigation.Neighbours {
            let sort = PlayerItemNavigation.liveSort(raw: UserDefaults.standard.string(forKey: SortStorageKey.liveContent))
            let restriction = await Self.restriction(container: container, isChildProfile: isChildProfile())
            return await PlayerItemNavigation.resolveNeighbours(
                for: media, sort: sort, restriction: restriction, container: container
            )
        }

        @concurrent
        private nonisolated static func restriction(container: ModelContainer, isChildProfile: Bool) async
            -> ContentRestriction
        {
            LibraryQueries.restriction(in: ModelContext(container), isChildProfile: isChildProfile)
        }
    }
#endif
