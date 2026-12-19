//
//  ContentSyncManager+XtreamContent.swift
//  Lume
//
//  The Xtream pipeline's three bulk content phases — movies, series and live
//  streams — each written in memory-bounded batches and then swept. Split out
//  of ContentSyncManager.swift, which sits at SwiftLint's type-length limit.
//

import Foundation
import OSLog
import SwiftData

extension ContentSyncManager {
    // MARK: - Content Sync (Batched)

    /// Syncs movies in memory-bounded batches.
    ///
    /// Movies store their category as a plain `categoryId` foreign-key string —
    /// no SwiftData relationship — so each insert avoids the inverse-array
    /// updates that previously slowed sync as categories grew.
    func syncMovies(
        for playlist: Playlist,
        playlistId: UUID,
        progress: SyncProgress? = nil,
        reuseUnchanged: Bool = false,
        skip: SyncSkipSet = .none
    ) async throws {
        let interval = Perf.begin(.syncMovies)
        defer { Perf.end(interval) }
        await progress?.start(XtreamDigestStore.Endpoint.movies.step)
        let payload = try await fetchXtreamPhase(
            .movies, playlist: playlist, playlistId: playlistId, reuseUnchanged: reuseUnchanged, skip: skip
        )
        try await importXtreamPhase(payload, playlistId: playlistId, progress: progress, skip: skip)
    }

    /// Writes a fetched movie payload in memory-bounded batches, then sweeps.
    /// Rows in skipped categories are left exactly as stored.
    func importMovies(
        _ movieDTOs: inout [XtreamVODStream],
        digest: String,
        playlistId: UUID,
        progress: SyncProgress?,
        skip: SyncSkipSet
    ) async throws {
        let interval = Perf.begin(.importMovies)
        defer { Perf.end(interval) }

        let totalCount = movieDTOs.count

        let playlistPrefix = "\(playlistId.uuidString)-\(CategoryType.vod.rawValue)-"

        // Accumulated as the batches are written so the sweep no longer needs
        // the DTO array, which can then be released before the sweep runs.
        var seen = XtreamSeenRows(capacity: totalCount, skip: skip, categoryPrefix: playlistPrefix)
        // Elected once after the last batch; see TitleGroupPrimaries.Deferred.
        var primaries = TitleGroupPrimaries.Deferred(playlistId: playlistId)

        do {
            let upsertInterval = Perf.begin(.upsertMovies)
            defer { Perf.end(upsertInterval) }
            for batchStart in stride(from: 0, to: totalCount, by: batchSize) {
                try Task.checkCancellation()
                try autoreleasepool {
                    let batchEnd = min(batchStart + batchSize, totalCount)
                    let batch = movieDTOs[batchStart ..< batchEnd]

                    let context = ModelContext(modelContainer)
                    context.autosaveEnabled = false

                    // Update existing rows in place; see existingMovies for why.
                    let existing = existingMovies(in: batch, playlistId: playlistId, context: context)

                    for movieDTO in batch {
                        guard let streamId = movieDTO.streamId else { continue }
                        let movieId = "\(playlistId.uuidString)-movie-\(streamId)"
                        guard seen.admit(movieId, categoryId: movieDTO.categoryId) else { continue }

                        let movie: Movie
                        if let found = existing[movieId] {
                            movie = found
                        } else {
                            movie = Movie(id: movieId, streamId: streamId, name: "")
                            context.insert(movie)
                        }
                        primaries.track(movie, as: \.movies) { applyMovieFields(from: movieDTO, to: movie, playlistPrefix: playlistPrefix) }
                    }

                    // A re-sync where the provider changed nothing leaves the
                    // context clean (see applyMovieFields): skip save() entirely
                    // rather than pay a full transaction for zero rows.
                    if context.hasChanges {
                        try context.save()
                    }
                    Logger.database.info("Synced movies \(batchStart + 1)–\(batchEnd) of \(totalCount)")
                }
                await progress?.update(
                    detail: "\(min(batchStart + batchSize, totalCount)) of \(totalCount)",
                    fraction: totalCount == 0 ? 1 : Double(min(batchStart + batchSize, totalCount)) / Double(totalCount)
                )
            }
            try primaries.run(in: modelContainer)
        }

        // The decoded payload is ~178k rows on a large provider; drop it before
        // the sweep starts allocating pages of its own.
        movieDTOs = []

        // Remove movies the provider has dropped (see pruneMovies for the guard).
        await finishXtreamPhase(
            .movies, payload: (skip.combinedDigest(digest), totalCount), playlistId: playlistId, progress: progress
        ) {
            pruneMovies(
                playlistId: playlistId, seenIds: seen.ids, fetchedCount: totalCount, frozen: seen.frozen(.vod, playlistId: playlistId)
            )
        }
    }

    /// Syncs series in memory-bounded batches.
    func syncSeries(
        for playlist: Playlist,
        playlistId: UUID,
        progress: SyncProgress? = nil,
        reuseUnchanged: Bool = false,
        skip: SyncSkipSet = .none
    ) async throws {
        let interval = Perf.begin(.syncSeries)
        defer { Perf.end(interval) }
        await progress?.start(XtreamDigestStore.Endpoint.series.step)
        let payload = try await fetchXtreamPhase(
            .series, playlist: playlist, playlistId: playlistId, reuseUnchanged: reuseUnchanged, skip: skip
        )
        try await importXtreamPhase(payload, playlistId: playlistId, progress: progress, skip: skip)
    }

    /// Writes a fetched series payload in memory-bounded batches, then sweeps.
    /// Rows in skipped categories are left exactly as stored.
    func importSeries(
        _ seriesDTOs: inout [XtreamSeries],
        digest: String,
        playlistId: UUID,
        progress: SyncProgress?,
        skip: SyncSkipSet
    ) async throws {
        let interval = Perf.begin(.importSeries)
        defer { Perf.end(interval) }

        let totalCount = seriesDTOs.count

        let playlistPrefix = "\(playlistId.uuidString)-\(CategoryType.series.rawValue)-"

        // Accumulated as the batches are written so the sweep no longer needs
        // the DTO array, which can then be released before the sweep runs.
        var seen = XtreamSeenRows(capacity: totalCount, skip: skip, categoryPrefix: playlistPrefix)
        // Elected once after the last batch; see TitleGroupPrimaries.Deferred.
        var primaries = TitleGroupPrimaries.Deferred(playlistId: playlistId)

        do {
            let upsertInterval = Perf.begin(.upsertSeries)
            defer { Perf.end(upsertInterval) }
            for batchStart in stride(from: 0, to: totalCount, by: batchSize) {
                try Task.checkCancellation()
                try autoreleasepool {
                    let batchEnd = min(batchStart + batchSize, totalCount)
                    let batch = seriesDTOs[batchStart ..< batchEnd]

                    let context = ModelContext(modelContainer)
                    context.autosaveEnabled = false

                    // Update existing rows in place; see existingSeries for why.
                    let existing = existingSeries(in: batch, playlistId: playlistId, context: context)

                    for seriesDTO in batch {
                        guard let seriesId = seriesDTO.seriesId else { continue }
                        let id = "\(playlistId.uuidString)-series-\(seriesId)"
                        guard seen.admit(id, categoryId: seriesDTO.categoryId) else { continue }

                        let series: Series
                        if let found = existing[id] {
                            series = found
                        } else {
                            series = Series(id: id, seriesId: seriesId, name: "")
                            context.insert(series)
                        }
                        primaries.track(series, as: \.series) { applySeriesFields(from: seriesDTO, to: series, playlistPrefix: playlistPrefix) }
                    }

                    // A re-sync where the provider changed nothing leaves the
                    // context clean (see applySeriesFields): skip save() entirely
                    // rather than pay a full transaction for zero rows.
                    if context.hasChanges {
                        try context.save()
                    }
                    Logger.database.info("Synced series \(batchStart + 1)–\(batchEnd) of \(totalCount)")
                }
                await progress?.update(
                    detail: "\(min(batchStart + batchSize, totalCount)) of \(totalCount)",
                    fraction: totalCount == 0 ? 1 : Double(min(batchStart + batchSize, totalCount)) / Double(totalCount)
                )
            }
            try primaries.run(in: modelContainer)
        }

        // Series rows carry ~1 KB of plot/cast text each; drop the payload
        // before the sweep starts allocating pages of its own.
        seriesDTOs = []

        // Remove series the provider has dropped (episodes/cast cascade).
        await finishXtreamPhase(
            .series, payload: (skip.combinedDigest(digest), totalCount), playlistId: playlistId, progress: progress
        ) {
            pruneSeries(
                playlistId: playlistId, seenIds: seen.ids, fetchedCount: totalCount, frozen: seen.frozen(.series, playlistId: playlistId)
            )
        }
    }

    /// Syncs live streams in memory-bounded batches.
    func syncLiveStreams(
        for playlist: Playlist,
        playlistId: UUID,
        progress: SyncProgress? = nil,
        reuseUnchanged: Bool = false,
        skip: SyncSkipSet = .none
    ) async throws {
        let interval = Perf.begin(.syncLiveStreams)
        defer { Perf.end(interval) }
        await progress?.start(XtreamDigestStore.Endpoint.live.step)
        let payload = try await fetchXtreamPhase(
            .live, playlist: playlist, playlistId: playlistId, reuseUnchanged: reuseUnchanged, skip: skip
        )
        try await importXtreamPhase(payload, playlistId: playlistId, progress: progress, skip: skip)
    }

    /// Writes a fetched live payload in memory-bounded batches, then sweeps.
    /// Rows in skipped categories are left exactly as stored.
    func importLiveStreams(
        _ streamDTOs: inout [XtreamLiveStream],
        digest: String,
        playlistId: UUID,
        progress: SyncProgress?,
        skip: SyncSkipSet
    ) async throws {
        let interval = Perf.begin(.importLiveStreams)
        defer { Perf.end(interval) }

        let totalCount = streamDTOs.count

        let playlistPrefix = "\(playlistId.uuidString)-\(CategoryType.live.rawValue)-"

        // Accumulated as the batches are written so the sweep no longer needs
        // the DTO array, which can then be released before the sweep runs.
        var seen = XtreamSeenRows(capacity: totalCount, skip: skip, categoryPrefix: playlistPrefix)

        do {
            let upsertInterval = Perf.begin(.upsertLiveStreams)
            defer { Perf.end(upsertInterval) }
            for batchStart in stride(from: 0, to: totalCount, by: batchSize) {
                try Task.checkCancellation()
                try autoreleasepool {
                    let batchEnd = min(batchStart + batchSize, totalCount)
                    let batch = streamDTOs[batchStart ..< batchEnd]

                    let context = ModelContext(modelContainer)
                    context.autosaveEnabled = false

                    // Update existing rows in place; see existingLiveStreams for why.
                    let existing = existingLiveStreams(in: batch, playlistId: playlistId, context: context)

                    for streamDTO in batch {
                        guard let streamId = streamDTO.streamId else { continue }
                        let id = "\(playlistId.uuidString)-live-\(streamId)"
                        guard seen.admit(id, categoryId: streamDTO.categoryId) else { continue }

                        let liveStream: LiveStream
                        if let found = existing[id] {
                            liveStream = found
                        } else {
                            liveStream = LiveStream(id: id, streamId: streamId, name: "")
                            context.insert(liveStream)
                        }
                        applyLiveStreamFields(from: streamDTO, to: liveStream, playlistPrefix: playlistPrefix)
                    }

                    // A re-sync where the provider changed nothing leaves the
                    // context clean (see applyLiveStreamFields): skip save() entirely
                    // rather than pay a full transaction for zero rows.
                    if context.hasChanges {
                        try context.save()
                    }
                    Logger.database.info("Synced streams \(batchStart + 1)–\(batchEnd) of \(totalCount)")
                }
                await progress?.update(
                    detail: "\(min(batchStart + batchSize, totalCount)) of \(totalCount)",
                    fraction: totalCount == 0 ? 1 : Double(min(batchStart + batchSize, totalCount)) / Double(totalCount)
                )
            }
        }

        // Drop the payload before the sweep starts allocating pages of its own.
        streamDTOs = []

        // Remove live channels the provider has dropped.
        await finishXtreamPhase(
            .live, payload: (skip.combinedDigest(digest), totalCount), playlistId: playlistId, progress: progress
        ) {
            pruneLiveStreams(
                playlistId: playlistId, seenIds: seen.ids, fetchedCount: totalCount, frozen: seen.frozen(.live, playlistId: playlistId)
            )
        }
    }
}
