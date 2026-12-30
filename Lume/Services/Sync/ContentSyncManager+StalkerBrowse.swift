//
//  ContentSyncManager+StalkerBrowse.swift
//  Lume
//
//  On-demand Stalker browsing: a default sync pulls only the category lists
//  and live channels, so VOD/series content is fetched from the portal when a
//  category is opened (`importStalkerCategory`) and searched through the
//  portal's own API (`searchStalker`) rather than a local index. Both reuse the
//  upsert helpers in `ContentSyncManager+Stalker.swift`.
//

import Foundation
import OSLog
import SwiftData

extension ContentSyncManager {
    // MARK: - On-demand category import

    /// One Stalker VOD/series category's full content, fetched from the portal
    /// and upserted, with the category marked imported so opening it again
    /// reads local rows. The default sync fetches no VOD/series content, so a
    /// category is empty until the user opens it. Returns the number of items
    /// imported. Marks the category imported only when the walk reached its
    /// end, so a truncated fetch retries on the next open.
    @discardableResult
    func importStalkerCategory(apiId: String, type: CategoryType, playlist: Playlist) async throws -> Int {
        guard type == .vod || type == .series, !apiId.isEmpty else { return 0 }
        let client = StalkerClient(configuration: StalkerClient.Configuration(playlist: playlist))
        if let vodCategory = type == .vod ? apiId : StalkerVODSeries.sourceCategory(of: apiId) {
            let hiddenKinds = SyncSkipResolver.skippedKinds(
                hiddenTabsRaw: playlist.hiddenTabsRaw, combinedTypesRaw: playlist.combinedTypesRaw
            )
            return try await importStalkerVODCategory(
                apiId: vodCategory, client: client, playlistId: playlist.id,
                hidesSeriesTab: hiddenKinds.contains(.series)
            )
        }
        let playlistId = playlist.id
        let walk = try await client.getAllOrderedItems(
            type: "series", categoryId: apiId
        )
        let playlistPrefix = "\(playlistId.uuidString)-\(type.rawValue)-"
        let entries = walk.items.map { (item: $0, categoryId: apiId) }

        var seen = Set<String>()
        var imported = 0
        let batchSize = 2000
        for start in stride(from: 0, to: entries.count, by: batchSize) {
            try Task.checkCancellation()
            let batch = Array(entries[start ..< min(start + batchSize, entries.count)])
            autoreleasepool {
                imported += upsertStalkerSeries(batch, playlistPrefix: playlistPrefix, seenIds: &seen)
            }
        }
        if walk.complete {
            markStalkerCategoryImported(apiId: apiId, type: type, playlistId: playlistId)
        }
        Logger.database.info("Stalker: imported \(imported) items for category \(apiId)")
        return imported
    }

    /// Stamps one category's `contentImportedAt`.
    func markStalkerCategoryImported(apiId: String, type: CategoryType, playlistId: UUID) {
        let context = ModelContext(modelContainer)
        context.autosaveEnabled = false
        let categoryId = "\(playlistId.uuidString)-\(type.rawValue)-\(apiId)"
        guard let category = try? context.fetch(
            FetchDescriptor<Category>(predicate: #Predicate { $0.id == categoryId })
        ).first else { return }
        category.contentImportedAt = Date()
        try? context.save()
    }

    /// Stamps every category of `type` imported — used after a completed full
    /// catalog download, which already pulled all of them. The series stand-ins
    /// of VOD categories are left to `settleStalkerVODCategories`.
    func markAllStalkerCategoriesImported(type: CategoryType, playlistId: UUID, except skipped: Set<String> = []) {
        let context = ModelContext(modelContainer)
        context.autosaveEnabled = false
        let typeRaw = type.rawValue
        let prefix = playlistId.uuidString
        let cats = (try? context.fetch(
            FetchDescriptor<Category>(predicate: #Predicate { $0.typeRaw == typeRaw })
        )) ?? []
        let now = Date()
        for category in cats where category.id.hasPrefix(prefix) && !skipped.contains(category.id)
            && !(type == .series && StalkerVODSeries.sourceCategory(of: category.apiId) != nil)
        {
            category.contentImportedAt = now
        }
        try? context.save()
    }

    // MARK: - Search

    /// Searches the portal for `query` and upserts the hits so they surface as
    /// ordinary `Movie` / `Series` rows. Returns the upserted element ids in
    /// the portal's relevance order. Stalker VOD/series aren't synced locally,
    /// so this dedicated search API is the only way to find them — the portal
    /// middleware matches `query` against name, original name, actors,
    /// director and year across the whole catalog. Best-effort: a failed
    /// request just yields no ids for that kind.
    func searchStalker(
        query: String,
        playlist: Playlist,
        includeMovies: Bool,
        includeSeries: Bool,
        limit: Int = 60
    ) async -> (movies: [String], series: [String]) {
        guard playlist.sourceType == .stalker, !query.isEmpty else { return ([], []) }
        let client = StalkerClient(configuration: StalkerClient.Configuration(playlist: playlist))
        let playlistId = playlist.id
        var movieIds: [String] = []
        var seriesIds: [String] = []
        // The `vod` list can hold series too, so a series-only search asks it as well.
        if includeMovies || includeSeries {
            let items = await (try? client.getAllOrderedItems(
                type: "vod", categoryId: "*", search: query, maxItems: limit
            ))?.items ?? []
            let hits = await upsertStalkerVODSearchHits(
                items, playlistId: playlistId, profiles: AutoSync.profileHiddenStateSource()
            )
            if includeMovies { movieIds = hits.movies }
            if includeSeries { seriesIds = hits.series }
        }
        if includeSeries {
            let items = await (try? client.getAllOrderedItems(
                type: "series", categoryId: "*", search: query, maxItems: limit
            ))?.items ?? []
            seriesIds += upsertStalkerSeriesSearchHits(items, playlistId: playlistId)
        }
        return (movieIds, seriesIds)
    }

    /// Upserts the hits of a `vod` search, movies and series alike.
    func upsertStalkerVODSearchHits(
        _ items: [StalkerVODItem],
        playlistId: UUID,
        profiles: ProfileHiddenStateSource? = nil
    ) -> (movies: [String], series: [String]) {
        var seen = Set<String>()
        let entries = items.map { (item: $0, categoryId: $0.categoryId ?? "*") }
        _ = upsertStalkerVOD(entries, playlistId: playlistId, profiles: profiles, seenIds: &seen)
        // Movies without a `cmd` aren't upserted (see `upsertStalkerMovies`).
        let movies = items.filter { !$0.isSeries && $0.cmd != nil }
        return (
            Self.stalkerElementIDs(of: movies, prefix: "\(playlistId.uuidString)-movie-"),
            Self.stalkerElementIDs(of: items.filter(\.isSeries), prefix: StalkerVODSeries.idPrefix(playlistId: playlistId))
        )
    }

    private func upsertStalkerSeriesSearchHits(_ items: [StalkerVODItem], playlistId: UUID) -> [String] {
        guard !items.isEmpty else { return [] }
        let prefix = "\(playlistId.uuidString)-\(CategoryType.series.rawValue)-"
        var seen = Set<String>()
        let entries = items.map { (item: $0, categoryId: $0.categoryId ?? "*") }
        _ = upsertStalkerSeries(entries, playlistPrefix: prefix, seenIds: &seen)
        return Self.stalkerElementIDs(of: items, prefix: prefix)
    }

    /// The items' element ids in the portal's order, without duplicates.
    private static func stalkerElementIDs(of items: [StalkerVODItem], prefix: String) -> [String] {
        var unique = Set<String>()
        return items.compactMap { item in
            guard let stalkerId = item.id else { return nil }
            let id = prefix + String(streamId(for: stalkerId))
            return unique.insert(id).inserted ? id : nil
        }
    }
}
