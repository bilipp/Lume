import Foundation
import SwiftData

/// Persists VOD watch progress on a private background `ModelContext` so that
/// saving never runs on the main thread.
///
/// KSPlayer's render loop drops frames if a `ModelContext.save()` blocks the
/// main actor mid-playback — the periodic progress sampler used to do exactly
/// that every 5s. This actor owns its own context off the main thread (the same
/// pattern `ContentSyncManager` uses), so the player host only has to hand it a
/// few `Sendable` values; the fetch and the disk write happen here, away from
/// the render thread.
actor WatchProgressWriter {
    private let context: ModelContext

    /// The ref + progress of the most recent write, so the periodic sampler can
    /// skip redundant saves while playback is paused (the clock isn't moving).
    private var lastRef: PlayableMedia.ContentRef?
    private var lastProgress: TimeInterval = -1

    /// Channels left by a zap, and when, waiting for the next unheld write.
    /// Saving on every zap merged into the main context while the next stream
    /// opened, re-running the Live TV `@Query`s still mounted under the player
    /// inside its first-frame window; a surfing session now saves once.
    private var heldLiveTouches: [String: Date] = [:]

    /// Surfaced when an item crosses the "watched" line on this write, so the
    /// caller can fire a one-time Trakt sync back on the main actor.
    struct Completion {
        let ref: PlayableMedia.ContentRef
    }

    init(container: ModelContainer) {
        context = ModelContext(container)
        // We flush explicitly after each mutation; autosave would add its own
        // unscheduled saves on top.
        context.autosaveEnabled = false
    }

    /// Commit any progress left in `WatchProgressBuffer` by a crashed/killed
    /// session into SwiftData. Runs once at launch, off the main thread, so the
    /// one resulting store merge happens before playback ever starts.
    static func reconcilePending(container: ModelContainer) async {
        let entries = WatchProgressBuffer.drain()
        guard !entries.isEmpty else { return }
        let writer = WatchProgressWriter(container: container)
        for entry in entries {
            await writer.record(
                ref: entry.contentRef,
                progress: entry.progress,
                duration: entry.duration,
                force: true
            )
        }
    }

    /// Write `progress` for `ref` and return a `Completion` if the item just
    /// became watched (≥ 90%). `force` bypasses the paused-playback dedup so
    /// the final save on close/switch always lands. `holdLive` keeps a live
    /// channel's touch in memory for the next write that isn't held — the
    /// player's close, disappear or background flush — instead of saving it now.
    @discardableResult
    func record(
        ref: PlayableMedia.ContentRef,
        progress: TimeInterval,
        duration: TimeInterval,
        force: Bool,
        holdLive: Bool = false
    ) -> Completion? {
        guard progress > 0 else { return nil }

        // Reset dedup state when the active stream changes (in-player episode swaps).
        if ref != lastRef {
            lastRef = ref
            lastProgress = -1
        }
        if !force, progress == lastProgress { return nil }
        lastProgress = progress

        let completed = duration > 0 && progress / duration >= 0.9

        do {
            switch ref {
            case let .movie(id):
                return try writeMovie(id: id, progress: progress, completed: completed, ref: ref)
            case let .episode(id):
                return try writeEpisode(id: id, progress: progress, completed: completed, ref: ref)
            case let .live(id):
                if holdLive {
                    heldLiveTouches[id] = Date()
                } else {
                    try touchLive(id: id)
                }
                return nil
            case .recording:
                // Recordings never write catalog progress; their per-device
                // resume point lives in RecordingProgressStore.
                return nil
            }
        } catch {
            // A dropped progress write is recoverable on the next tick; never
            // crash playback over it.
            return nil
        }
    }

    /// Mark `ref` watched outright, whatever the clock reads, returning a
    /// `Completion` if this is the write that finished it.
    ///
    /// The viewer asking for the next episode is the one case that completes an
    /// item below the 90% line `record` measures: the transport button is live
    /// from the first frame, and without this the episode left behind would keep
    /// its place in Continue Watching and never reach Trakt.
    @discardableResult
    func markWatched(ref: PlayableMedia.ContentRef, duration: TimeInterval) -> Completion? {
        lastRef = ref
        lastProgress = duration
        do {
            switch ref {
            case let .movie(id):
                return try writeMovie(id: id, progress: duration, completed: true, ref: ref)
            case let .episode(id):
                return try writeEpisode(id: id, progress: duration, completed: true, ref: ref)
            case .live, .recording:
                return nil
            }
        } catch {
            return nil
        }
    }

    private func writeMovie(
        id: String,
        progress: TimeInterval,
        completed: Bool,
        ref: PlayableMedia.ContentRef
    ) throws -> Completion? {
        var descriptor = FetchDescriptor<Movie>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        guard let movie = try context.fetch(descriptor).first else { return nil }

        movie.watchProgress = progress
        movie.lastWatchedDate = Date()

        var completion: Completion?
        if completed, !movie.isWatched {
            movie.isWatched = true
            completion = Completion(ref: ref)
        }

        try context.save()
        return completion
    }

    private func writeEpisode(
        id: String,
        progress: TimeInterval,
        completed: Bool,
        ref: PlayableMedia.ContentRef
    ) throws -> Completion? {
        var descriptor = FetchDescriptor<Episode>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        guard let episode = try context.fetch(descriptor).first else { return nil }

        episode.watchProgress = progress
        episode.lastWatchedDate = Date()
        if let series = episode.series {
            series.lastWatchedDate = Date()
        }

        var completion: Completion?
        if completed, !episode.isWatched {
            episode.isWatched = true
            completion = Completion(ref: ref)
        }

        try context.save()
        return completion
    }

    /// Stamps `id` and every held channel, in one save.
    private func touchLive(id: String) throws {
        var touches = heldLiveTouches
        heldLiveTouches = [:]
        touches[id] = Date()
        let ids = Array(touches.keys)
        let streams = try context.fetch(FetchDescriptor<LiveStream>(predicate: #Predicate { ids.contains($0.id) }))
        guard !streams.isEmpty else { return }
        for stream in streams {
            stream.lastWatchedDate = touches[stream.id]
        }
        try context.save()
    }
}

extension WatchProgressWriter {
    /// One queued write: the arguments `record` takes, bundled so `enqueue`
    /// stays inside the parameter cap.
    nonisolated struct Write {
        let ref: PlayableMedia.ContentRef
        let progress: TimeInterval
        let duration: TimeInterval
        let force: Bool
        var holdLive = false
    }

    /// Records after `previous` has landed, so one caller's writes keep their
    /// order, then drops the item's buffered copy. `onCompleted` runs when this
    /// write is the one that finished the item. The save runs under a
    /// background-task assertion, so a suspension right after a flush doesn't
    /// strand it.
    @MainActor
    static func enqueue(
        _ write: Write,
        on writer: WatchProgressWriter,
        after previous: Task<Void, Never>?,
        onCompleted: @escaping @MainActor (PlayableMedia.ContentRef) -> Void
    ) -> Task<Void, Never> {
        Task { @MainActor in
            await previous?.value
            let completion = await BackgroundActivity.perform("Watch progress") {
                await writer.record(
                    ref: write.ref,
                    progress: write.progress,
                    duration: write.duration,
                    force: write.force,
                    holdLive: write.holdLive
                )
            }
            WatchProgressBuffer.remove(ref: write.ref)
            if let completion {
                onCompleted(completion.ref)
            }
        }
    }

    /// Marks the item watched after `previous` has landed, so the completion
    /// is the caller's last word on it, then drops its buffered copy.
    @MainActor
    static func enqueueMarkWatched(
        ref: PlayableMedia.ContentRef,
        duration: TimeInterval,
        on writer: WatchProgressWriter,
        after previous: Task<Void, Never>?,
        onCompleted: @escaping @MainActor (PlayableMedia.ContentRef) -> Void
    ) -> Task<Void, Never> {
        Task { @MainActor in
            await previous?.value
            let completion = await BackgroundActivity.perform("Watch progress") {
                await writer.markWatched(ref: ref, duration: duration)
            }
            WatchProgressBuffer.remove(ref: ref)
            if let completion {
                onCompleted(completion.ref)
            }
        }
    }
}
