//
//  ContentSyncManager+Stalker.swift
//  Lume
//
//  The Stalker (Ministra) portal sync pipeline. Authenticates by MAC, then maps
//  the portal's `itv` / `vod` / `series` endpoints onto the same SwiftData models
//  the Xtream and m3u pipelines fill — so browsing, search, favorites and EPG all
//  work identically across source types.
//
//  Stalker hands out short-lived stream URLs, so the catalog stores each item's
//  `cmd` (in `directURL` / `directSource`) and the real URL is resolved at
//  playback time via `create_link` (see `StalkerStreamResolver`).
//

import Foundation
import OSLog
import SwiftData

extension ContentSyncManager {
    /// A positive `Int` stream id for a Stalker element. Stalker ids are numeric
    /// strings (`"123"`); fall back to a stable hash for the rare non-numeric id
    /// so element ids stay constant across re-syncs.
    /// Not `private`: the on-demand/search extension lives in a separate file.
    static func streamId(for stalkerId: String) -> Int {
        if let int = Int(stalkerId), int > 0 { return int }
        return M3UIdentity.numericId(for: stalkerId)
    }

    /// The Stalker pipeline: authenticate, then pull categories and live
    /// channels. VOD/series *content* is intentionally not synced here.
    ///
    /// The portal serves ordered lists at a fixed ~14 items per page with no
    /// bulk endpoint, so a large catalog (100k+ titles) is thousands of
    /// requests. Rather than prefetch, the default sync (`full == false`)
    /// fetches only the category lists; movie/series content loads per-category
    /// on demand when opened (`importStalkerCategory`) and search goes through
    /// the portal's search API (`searchStalker`). `full == true` — the
    /// "Download Full Catalog" action — walks the entire VOD/series catalog for
    /// users who want it all local.
    func performStalkerSync(
        playlist: Playlist,
        playlistId: UUID,
        progress: SyncProgress?,
        full: Bool = false,
        skip: SyncSkipSet = .none
    ) async throws -> [SyncStep] {
        let client = StalkerClient(configuration: StalkerClient.Configuration(playlist: playlist))

        await progress?.start(.authenticating)
        let profile = try await client.authenticate()
        updateStalkerPlaylistInfo(playlistId, profile: profile)
        await progress?.complete(.authenticating)

        // Fetch the category/genre lists once and reuse them to both persist the
        // categories and walk each one's content.
        await progress?.start(.liveCategories)
        let genres = await stalkerCategories("live") { try await client.getLiveGenres() }
        try syncStalkerCategories(genres, type: .live, playlistId: playlistId)
        await progress?.update(detail: "\(genres.count) categories")
        await progress?.complete(.liveCategories)

        await progress?.start(.movieCategories)
        let vodCategories = await stalkerCategories("vod") { try await client.getCategories(type: "vod") }
        try syncStalkerCategories(vodCategories, type: .vod, playlistId: playlistId)
        await progress?.update(detail: "\(vodCategories.count) categories")
        await progress?.complete(.movieCategories)

        await progress?.start(.seriesCategories)
        let seriesCategories = await stalkerCategories("series") { try await client.getCategories(type: "series") }
        try syncStalkerCategories(seriesCategories, type: .series, playlistId: playlistId)
        await progress?.update(detail: "\(seriesCategories.count) categories")
        await progress?.complete(.seriesCategories)

        var failures: [SyncStep] = []

        // Channels before the catalog walk, which can take thousands of requests.
        if !skip.skipsKind(.live) {
            try await runStalkerPhase(.liveStreams, progress: progress, failures: &failures) {
                try await syncStalkerChannels(client: client, playlistId: playlistId, progress: progress, skip: skip)
            }
        }

        // VOD and series content is loaded per-category on demand (see
        // `importStalkerCategory`), so a default sync fetches no movie/series
        // items — only the "Download Full Catalog" action (`full`) walks them.
        if full {
            let walk = try await walkStalkerCatalog(
                client: client, categories: (vod: vodCategories, series: seriesCategories),
                playlistId: playlistId, progress: progress, skip: skip
            )
            failures += walk
        }

        markStalkerPlaylistUpdated(playlistId)
        return failures
    }

    /// The "Download Full Catalog" walk of every movie and series category.
    private func walkStalkerCatalog(
        client: StalkerClient,
        categories: (vod: [StalkerCategory], series: [StalkerCategory]),
        playlistId: UUID,
        progress: SyncProgress?,
        skip: SyncSkipSet
    ) async throws -> [SyncStep] {
        var failures: [SyncStep] = []
        if !skip.skipsKind(.vod) {
            try await Task.sleep(for: .seconds(1))
            try await runStalkerPhase(.movies, progress: progress, failures: &failures) {
                try await syncStalkerMovies(
                    client: client, categories: categories.vod, playlistId: playlistId, progress: progress, skip: skip
                )
            }
        }
        if !skip.skipsKind(.series) {
            try await Task.sleep(for: .seconds(1))
            try await runStalkerPhase(.series, progress: progress, failures: &failures) {
                try await syncStalkerSeries(
                    client: client, categories: categories.series, playlistId: playlistId, progress: progress, skip: skip
                )
            }
        }
        return failures
    }

    // MARK: - Categories

    /// A category list, or `[]` when the portal won't serve it — some portals
    /// lack a VOD or series section, and that mustn't fail the whole sync. The
    /// failure is logged so a diagnostic report still shows it.
    private func stalkerCategories(
        _ kind: String,
        _ fetch: () async throws -> [StalkerCategory]
    ) async -> [StalkerCategory] {
        do {
            return try await fetch()
        } catch {
            let reason = (error as? StalkerError)?.logDescription ?? String(describing: type(of: error))
            Logger.network.warning("Stalker: \(kind, privacy: .public) categories unavailable (\(reason, privacy: .public))")
            return []
        }
    }

    private func syncStalkerCategories(_ cats: [StalkerCategory], type: CategoryType, playlistId: UUID) throws {
        let context = ModelContext(modelContainer)
        context.autosaveEnabled = false

        let lookup = buildExistingCategoryLookup(context: context, playlistId: playlistId, type: type)
        guard let playlist = try context.fetch(
            FetchDescriptor<Playlist>(predicate: #Predicate { $0.id == playlistId })
        ).first else { return }

        for (index, cat) in cats.enumerated() where !cat.id.isEmpty {
            if let existing = lookup[cat.id] {
                // Written only when changed, so an unchanged sync saves nothing.
                // `lastRefreshed` is stamped on insert only: nothing reads it.
                if existing.name != cat.title { existing.name = cat.title }
                if existing.sortOrder != index { existing.sortOrder = index }
            } else {
                let category = Category(apiId: cat.id, name: cat.title, parentId: 0, type: type, playlist: playlist)
                category.sortOrder = index
                category.lastRefreshed = Date()
                context.insert(category)
            }
        }
        if context.hasChanges { try context.save() }

        if !cats.isEmpty {
            pruneStaleCategories(playlistId: playlistId, type: type, seenApiIds: Set(cats.map(\.id)))
        }
    }

    // MARK: - Catalog walk (vod / series)

    /// Walks a portal's entire `vod` or `series` catalog and upserts it in
    /// fixed-size batches (mirroring `syncStalkerChannels` and the Xtream/m3u
    /// pipelines — one save, and one main-context merge, per batch rather than
    /// per category). Returns the imported count, every element id seen, and
    /// whether the walk reached the end of the catalog. Used only by the
    /// "Download Full Catalog" action; the default sync loads content
    /// per-category on demand (`importStalkerCategory`).
    ///
    /// Ministra portals expose a `*` "All" pseudo-category whose items each
    /// carry their real `category_id`, so one walk over it covers every
    /// category in ceil(total / page-size) requests. Walking category by
    /// category instead re-pages the same catalog once per category — tens of
    /// thousands of sequential requests on large portals. The per-category
    /// walk remains only as the fallback for portals without `*`.
    private func syncStalkerCatalog(
        client: StalkerClient,
        type: String,
        categories: [StalkerCategory],
        progress: SyncProgress?,
        upsert: ([(item: StalkerVODItem, categoryId: String)], inout Set<String>) -> Int
    ) async throws -> (imported: Int, seenIds: Set<String>, complete: Bool) {
        var seenIds = Set<String>()
        var imported = 0
        let batchSize = 2000
        var pending: [(item: StalkerVODItem, categoryId: String)] = []
        var walkedFullCatalog = true

        if categories.contains(where: { $0.id == "*" }) {
            let walk = await (try? client.getAllOrderedItems(type: type, categoryId: "*", maxItems: .max) { count, total in
                let target = total ?? count
                await progress?.update(
                    detail: "\(count) of \(target)",
                    fraction: target > 0 ? Double(count) / Double(target) : 0
                )
            })
            walkedFullCatalog = walk?.complete ?? false
            pending = (walk?.items ?? []).map { (item: $0, categoryId: $0.categoryId ?? "*") }
        } else {
            for category in categories where !category.id.isEmpty {
                try Task.checkCancellation()
                let walk = await (try? client.getAllOrderedItems(type: type, categoryId: category.id))
                if walk?.complete != true { walkedFullCatalog = false }
                let items = walk?.items ?? []
                guard !items.isEmpty else { continue }

                pending.append(contentsOf: items.map { (item: $0, categoryId: category.id) })
                while pending.count >= batchSize {
                    let batch = Array(pending.prefix(batchSize))
                    pending.removeFirst(batchSize)
                    autoreleasepool {
                        imported += upsert(batch, &seenIds)
                    }
                }
                await progress?.update(detail: "\(imported + pending.count) items")
            }
        }
        while !pending.isEmpty {
            try Task.checkCancellation()
            let batch = Array(pending.prefix(batchSize))
            pending.removeFirst(batch.count)
            autoreleasepool {
                imported += upsert(batch, &seenIds)
            }
        }
        return (imported, seenIds, walkedFullCatalog)
    }

    // MARK: - Movies (vod)

    private func syncStalkerMovies(
        client: StalkerClient,
        categories: [StalkerCategory],
        playlistId: UUID,
        progress: SyncProgress?,
        skip: SyncSkipSet
    ) async throws {
        await progress?.start(.movies)
        let playlistPrefix = "\(playlistId.uuidString)-\(CategoryType.vod.rawValue)-"
        let result = try await syncStalkerCatalog(
            client: client, type: "vod",
            categories: Self.stalkerCategoriesToWalk(categories, playlistPrefix: playlistPrefix, skip: skip),
            progress: progress
        ) { batch, seenIds in
            let kept = Self.stalkerItemsOutsideSkipped(
                batch, playlistPrefix: playlistPrefix, idPrefix: "\(playlistId.uuidString)-movie-", skip: skip, seenIds: &seenIds
            )
            return upsertStalkerMovies(
                kept, playlistPrefix: playlistPrefix,
                playlistId: playlistId, seenIds: &seenIds
            )
        }

        // Prune only after the walk reached the catalog's end; a truncated
        // walk (mid-walk page failure) has a partial `seenIds`, and pruning
        // against it would delete titles still on the portal.
        let frozen = skip.categoryIDs(of: .vod, playlistId: playlistId)
        if result.complete, !result.seenIds.isEmpty {
            pruneStaleMovies(playlistId: playlistId, seenIds: result.seenIds, keepingCategories: frozen)
        }
        // A completed full walk pulled every category's content, so none needs
        // an on-demand fetch when opened — except the skipped ones.
        if result.complete {
            markAllStalkerCategoriesImported(type: .vod, playlistId: playlistId, except: frozen)
        }
        let imported = result.imported
        Logger.database.info("Stalker: synced \(imported) movies")
        await progress?.complete(.movies)
    }

    /// Upserts one batch of VOD items (each carrying its category) on a fresh
    /// context and returns how many were imported.
    /// Not `private`: reused by the on-demand/search extension.
    func upsertStalkerMovies(
        _ items: [(item: StalkerVODItem, categoryId: String)],
        playlistPrefix: String,
        playlistId: UUID,
        seenIds: inout Set<String>
    ) -> Int {
        let context = ModelContext(modelContainer)
        context.autosaveEnabled = false
        let ids = items.compactMap { entry -> String? in
            guard let stalkerId = entry.item.id else { return nil }
            return "\(playlistId.uuidString)-movie-\(Self.streamId(for: stalkerId))"
        }
        var existing: [String: Movie] = [:]
        let fetched = (try? context.fetch(
            FetchDescriptor<Movie>(predicate: #Predicate { ids.contains($0.id) })
        )) ?? []
        for movie in fetched {
            existing[movie.id] = movie
        }

        var imported = 0
        var touched = TitleGroupPrimaries.Touched()
        for (item, categoryId) in items {
            guard let stalkerId = item.id, let cmd = item.cmd else { continue }
            let streamId = Self.streamId(for: stalkerId)
            let movieId = "\(playlistId.uuidString)-movie-\(streamId)"
            seenIds.insert(movieId)

            let movie: Movie
            if let found = existing[movieId] {
                movie = found
            } else {
                movie = Movie(id: movieId, streamId: streamId, name: "")
                context.insert(movie)
            }
            TitleGroupPrimaries.track(movie, into: &touched.movies) {
                applyStalkerMovieFields(from: item, cmd: cmd, to: movie, categoryId: playlistPrefix + categoryId)
            }
            imported += 1
        }
        TitleGroupPrimaries.recompute(categoryKeys: touched, in: context)
        // An unchanged page leaves the context clean (see applyStalkerMovieFields).
        if context.hasChanges { try? context.save() }
        return imported
    }

    // MARK: - Series

    private func syncStalkerSeries(
        client: StalkerClient,
        categories: [StalkerCategory],
        playlistId: UUID,
        progress: SyncProgress?,
        skip: SyncSkipSet
    ) async throws {
        await progress?.start(.series)
        let playlistPrefix = "\(playlistId.uuidString)-\(CategoryType.series.rawValue)-"
        let result = try await syncStalkerCatalog(
            client: client, type: "series",
            categories: Self.stalkerCategoriesToWalk(categories, playlistPrefix: playlistPrefix, skip: skip),
            progress: progress
        ) { batch, seenIds in
            let kept = Self.stalkerItemsOutsideSkipped(
                batch, playlistPrefix: playlistPrefix, idPrefix: "\(playlistId.uuidString)-series-", skip: skip, seenIds: &seenIds
            )
            return upsertStalkerSeries(
                kept, playlistPrefix: playlistPrefix,
                playlistId: playlistId, seenIds: &seenIds
            )
        }

        // Prune only after the walk reached the catalog's end — see
        // `syncStalkerMovies`.
        let frozen = skip.categoryIDs(of: .series, playlistId: playlistId)
        if result.complete, !result.seenIds.isEmpty {
            pruneStaleSeries(playlistId: playlistId, seenIds: result.seenIds, keepingCategories: frozen)
        }
        if result.complete {
            markAllStalkerCategoriesImported(type: .series, playlistId: playlistId, except: frozen)
        }
        let imported = result.imported
        Logger.database.info("Stalker: synced \(imported) series")
        await progress?.complete(.series)
    }

    /// Upserts one batch of series items (each carrying its category) on a
    /// fresh context and returns how many were imported.
    /// Not `private`: reused by the on-demand/search extension.
    func upsertStalkerSeries(
        _ items: [(item: StalkerVODItem, categoryId: String)],
        playlistPrefix: String,
        playlistId: UUID,
        seenIds: inout Set<String>
    ) -> Int {
        let context = ModelContext(modelContainer)
        context.autosaveEnabled = false
        let ids = items.compactMap { entry -> String? in
            guard let stalkerId = entry.item.id else { return nil }
            return "\(playlistId.uuidString)-series-\(Self.streamId(for: stalkerId))"
        }
        var existing: [String: Series] = [:]
        let fetched = (try? context.fetch(
            FetchDescriptor<Series>(predicate: #Predicate { ids.contains($0.id) })
        )) ?? []
        for series in fetched {
            existing[series.id] = series
        }

        var imported = 0
        var touched = TitleGroupPrimaries.Touched()
        for (item, categoryId) in items {
            guard let stalkerId = item.id else { continue }
            let seriesId = Self.streamId(for: stalkerId)
            let id = "\(playlistId.uuidString)-series-\(seriesId)"
            seenIds.insert(id)

            let series: Series
            if let found = existing[id] {
                series = found
            } else {
                series = Series(id: id, seriesId: seriesId, name: "")
                context.insert(series)
            }
            TitleGroupPrimaries.track(series, into: &touched.series) {
                applyStalkerSeriesFields(from: item, to: series, categoryId: playlistPrefix + categoryId)
            }
            imported += 1
        }
        TitleGroupPrimaries.recompute(categoryKeys: touched, in: context)
        if context.hasChanges { try? context.save() }
        return imported
    }

    /// Fetches a Stalker series' episodes on demand (the series detail screen
    /// calls this through `fetchEpisodes`). Best-effort: the portal returns each
    /// episode as an ordered-list item carrying its own `cmd`, which is stored in
    /// `directSource` for playback-time `create_link` resolution. Portals that
    /// don't expose episodes this way yield an empty list, leaving the series
    /// browsable with no episodes rather than failing.
    func fetchStalkerEpisodes(seriesId: Int, seriesElementId: String, playlist: Playlist) async throws -> [ParsedEpisode] {
        let client = StalkerClient(configuration: StalkerClient.Configuration(playlist: playlist))
        let items = try await client.getAllOrderedItems(
            type: "series",
            categoryId: "*",
            movieId: String(seriesId),
            maxItems: 2000
        ).items
        var result: [ParsedEpisode] = []
        for (index, item) in items.enumerated() {
            guard let cmd = item.cmd else { continue }
            // Stalker series carry a flat episode list; use the provider order
            // (1-based) for the episode number and group everything under one
            // season, which is how most portals present a series.
            let episodeNumbers = item.seriesNumbers.isEmpty ? [index + 1] : item.seriesNumbers
            for episodeNum in episodeNumbers {
                let episodeKey = "\(item.id ?? "\(index)")-\(episodeNum)"
                result.append(ParsedEpisode(
                    id: "\(seriesElementId)-episode-\(episodeKey)",
                    episodeId: episodeKey,
                    title: item.name ?? "",
                    containerExtension: "mpegts",
                    seasonNum: 1,
                    episodeNum: episodeNum,
                    added: nil,
                    directSource: cmd,
                    durationSecs: nil,
                    movieImage: item.screenshot,
                    rating: nil,
                    airDate: item.year,
                    plot: item.description
                ))
            }
        }
        return result
    }

    // MARK: - Live channels (itv)

    private func syncStalkerChannels(
        client: StalkerClient,
        playlistId: UUID,
        progress: SyncProgress?,
        skip: SyncSkipSet
    ) async throws {
        await progress?.start(.liveStreams)
        let channels = try await client.getAllChannels()
        let totalCount = channels.count
        await progress?.update(detail: "0 of \(totalCount)", fraction: 0)

        let playlistPrefix = "\(playlistId.uuidString)-\(CategoryType.live.rawValue)-"
        var seenIds = Set<String>()
        // Local copy: ContentSyncManager.batchSize is file-private to the main
        // file, so it isn't visible from this extension.
        let batchSize = 2000

        for batchStart in stride(from: 0, to: totalCount, by: batchSize) {
            try Task.checkCancellation()
            let batchEnd = min(batchStart + batchSize, totalCount)
            autoreleasepool {
                upsertStalkerChannels(
                    Array(channels[batchStart ..< batchEnd]),
                    playlistPrefix: playlistPrefix, playlistId: playlistId, skip: skip, seenIds: &seenIds
                )
            }
            await progress?.update(
                detail: "\(batchEnd) of \(totalCount)",
                fraction: totalCount == 0 ? 1 : Double(batchEnd) / Double(totalCount)
            )
        }

        if !seenIds.isEmpty {
            pruneStaleLiveStreams(
                playlistId: playlistId, seenIds: seenIds,
                keepingCategories: skip.categoryIDs(of: .live, playlistId: playlistId)
            )
        }
        Logger.database.info("Stalker: synced \(totalCount) live channels")
        await progress?.complete(.liveStreams)
    }

    /// Upserts one batch of channels on a fresh context.
    private func upsertStalkerChannels(
        _ channels: [StalkerChannel],
        playlistPrefix: String,
        playlistId: UUID,
        skip: SyncSkipSet,
        seenIds: inout Set<String>
    ) {
        let context = ModelContext(modelContainer)
        context.autosaveEnabled = false
        var channels = channels
        if !skip.categoryIDs.isEmpty {
            channels.removeAll { channel in
                guard skip.skipsCategory(channel.genreId.map { playlistPrefix + $0 }) else { return false }
                if let stalkerId = channel.id {
                    seenIds.insert("\(playlistId.uuidString)-live-\(Self.streamId(for: stalkerId))")
                }
                return true
            }
        }
        let ids = channels.compactMap { channel -> String? in
            guard let stalkerId = channel.id else { return nil }
            return "\(playlistId.uuidString)-live-\(Self.streamId(for: stalkerId))"
        }
        var existing: [String: LiveStream] = [:]
        let fetched = (try? context.fetch(
            FetchDescriptor<LiveStream>(predicate: #Predicate { ids.contains($0.id) })
        )) ?? []
        for stream in fetched {
            existing[stream.id] = stream
        }

        for channel in channels {
            guard let stalkerId = channel.id, let cmd = channel.cmd else { continue }
            let streamId = Self.streamId(for: stalkerId)
            let id = "\(playlistId.uuidString)-live-\(streamId)"
            seenIds.insert(id)

            let stream: LiveStream
            if let found = existing[id] {
                stream = found
            } else {
                stream = LiveStream(id: id, streamId: streamId, name: "")
                context.insert(stream)
            }
            applyStalkerChannelFields(
                from: channel,
                cmd: cmd,
                to: stream,
                playlistPrefix: playlistPrefix,
                epgChannelId: StalkerPortalGuide.epgChannelId(
                    xmltvId: channel.xmltvId,
                    playlistID: playlistId,
                    streamId: streamId
                )
            )
        }
        if context.hasChanges { try? context.save() }
    }

    // MARK: - Playlist bookkeeping

    private func updateStalkerPlaylistInfo(_ playlistId: UUID, profile: StalkerProfile) {
        let context = ModelContext(modelContainer)
        context.autosaveEnabled = false
        guard let playlist = try? context.fetch(
            FetchDescriptor<Playlist>(predicate: #Predicate { $0.id == playlistId })
        ).first else { return }
        playlist.userStatus = profile.status
        playlist.expDate = profile.expDate
        playlist.lastUpdated = Date()
        try? context.save()
    }

    /// Also links the portal's own guide as the playlist's EPG source, so the
    /// guide refresh every content sync is owed reads it.
    private func markStalkerPlaylistUpdated(_ playlistId: UUID) {
        let context = ModelContext(modelContainer)
        context.autosaveEnabled = false
        guard let playlist = try? context.fetch(
            FetchDescriptor<Playlist>(predicate: #Predicate { $0.id == playlistId })
        ).first else { return }
        playlist.lastUpdated = Date()
        EPGSourceReconciler.apply(playlist, in: context)
        try? context.save()
    }
}
