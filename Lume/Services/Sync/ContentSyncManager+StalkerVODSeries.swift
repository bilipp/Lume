//
//  ContentSyncManager+StalkerVODSeries.swift
//  Lume
//
//  Series that a Stalker portal lists under `type=vod`. They are stored as
//  `Series`, and each `vod` category that holds any gets a stand-in `series`
//  category, so the Series tab can show it. A stand-in's `apiId` is
//  `vod-<category id>`: `vod` and `series` ids are separate on the portal, and
//  the marker keeps them apart here and says which type to request.
//

import Foundation
import OSLog
import SwiftData

nonisolated enum StalkerVODSeries {
    private static let marker = "vod-"

    /// Starts the element id of every series from a `vod` list, and the id of
    /// every stand-in category.
    static func idPrefix(playlistId: UUID) -> String {
        "\(playlistId.uuidString)-\(CategoryType.series.rawValue)-\(marker)"
    }

    static func standInApiId(for vodCategory: String) -> String {
        marker + vodCategory
    }

    /// The `vod` category a stand-in represents; `nil` for a category the
    /// portal itself lists under `series`.
    static func sourceCategory(of seriesApiId: String) -> String? {
        seriesApiId.hasPrefix(marker) ? String(seriesApiId.dropFirst(marker.count)) : nil
    }

    private static let seriesWords: Set = [
        "series", "serie", "serien", "seriale", "serials", "dizi", "diziler"
    ]

    /// Whether a category's name says it holds series. A first guess that costs
    /// no request; opening the category replaces it with what the portal lists.
    static func nameSuggestsSeries(_ name: String) -> Bool {
        let words = name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .split { !$0.isLetter }
            .map(String.init)
        return words.contains(where: seriesWords.contains)
            || zip(words, words.dropFirst()).contains { $0 == "tv" && ($1 == "show" || $1 == "shows") }
    }

    /// Which kinds of title a walk found in each `vod` category.
    struct CategoryContents {
        private(set) var withMovies: Set<String> = []
        private(set) var withSeries: Set<String> = []

        mutating func add(_ items: [(item: StalkerVODItem, categoryId: String)]) {
            for entry in items {
                if entry.item.isSeries {
                    withSeries.insert(entry.categoryId)
                } else {
                    withMovies.insert(entry.categoryId)
                }
            }
        }
    }
}

extension ContentSyncManager {
    // MARK: - Titles

    /// Upserts one batch of a `vod` list, each title as the movie or series it is.
    func upsertStalkerVOD(
        _ items: [(item: StalkerVODItem, categoryId: String)],
        playlistId: UUID,
        skip: SyncSkipSet = .none,
        seenIds: inout Set<String>
    ) -> Int {
        let moviePrefix = "\(playlistId.uuidString)-\(CategoryType.vod.rawValue)-"
        let seriesPrefix = StalkerVODSeries.idPrefix(playlistId: playlistId)
        let movies = Self.stalkerItemsOutsideSkipped(
            items.filter { !$0.item.isSeries },
            playlistPrefix: moviePrefix, idPrefix: "\(playlistId.uuidString)-movie-", skip: skip, seenIds: &seenIds
        )
        var imported = upsertStalkerMovies(
            movies, playlistPrefix: moviePrefix, playlistId: playlistId, seenIds: &seenIds
        )
        guard !skip.skipsKind(.series) else { return imported }
        let series = Self.stalkerItemsOutsideSkipped(
            items.filter(\.item.isSeries),
            playlistPrefix: seriesPrefix, idPrefix: seriesPrefix, skip: skip, seenIds: &seenIds
        )
        guard !series.isEmpty else { return imported }
        // The stand-in carries the parental restriction, so it comes first.
        addStalkerSeriesStandIns(for: Set(series.map(\.categoryId)), playlistId: playlistId)
        imported += upsertStalkerSeries(series, playlistPrefix: seriesPrefix, seenIds: &seenIds)
        removeStalkerMovies(storedFor: series.map(\.item), playlistId: playlistId)
        return imported
    }

    /// Deletes the movie rows that earlier versions stored for these series.
    private func removeStalkerMovies(storedFor series: [StalkerVODItem], playlistId: UUID) {
        let context = ModelContext(modelContainer)
        context.autosaveEnabled = false
        let ids = series.compactMap { item in
            item.id.map { "\(playlistId.uuidString)-movie-\(Self.streamId(for: $0))" }
        }
        let movies = (try? context.fetch(FetchDescriptor<Movie>(predicate: #Predicate { ids.contains($0.id) }))) ?? []
        guard !movies.isEmpty else { return }
        let touched = TitleGroupPrimaries.Touched(movies: TitleGroupPrimaries.categoryKeys(of: movies))
        for movie in movies {
            context.delete(movie)
        }
        TitleGroupPrimaries.recompute(categoryKeys: touched, in: context)
        try? context.save()
    }

    // MARK: - On-demand import

    /// Imports one `vod` category's titles, for the category itself and for its
    /// stand-in.
    func importStalkerVODCategory(apiId: String, client: StalkerClient, playlistId: UUID) async throws -> Int {
        let walk = try await client.getAllOrderedItems(type: "vod", categoryId: apiId)
        let entries = walk.items.map { (item: $0, categoryId: apiId) }
        var seen = Set<String>()
        var imported = 0
        let batchSize = 2000
        for start in stride(from: 0, to: entries.count, by: batchSize) {
            try Task.checkCancellation()
            let batch = Array(entries[start ..< min(start + batchSize, entries.count)])
            autoreleasepool {
                imported += upsertStalkerVOD(batch, playlistId: playlistId, seenIds: &seen)
            }
        }
        if walk.complete {
            var contents = StalkerVODSeries.CategoryContents()
            contents.add(entries)
            markStalkerCategoryImported(apiId: apiId, type: .vod, playlistId: playlistId)
            markStalkerCategoryImported(
                apiId: StalkerVODSeries.standInApiId(for: apiId), type: .series, playlistId: playlistId
            )
            settleStalkerVODCategories(contents, playlistId: playlistId)
        }
        Logger.database.info("Stalker: imported \(imported) items for category \(apiId)")
        return imported
    }

    // MARK: - Categories

    /// Records what a completed walk found: whether each category holds only
    /// series, and that its stand-in is up to date.
    func settleStalkerVODCategories(
        _ contents: StalkerVODSeries.CategoryContents,
        playlistId: UUID,
        skip: SyncSkipSet = .none
    ) {
        guard !skip.skipsKind(.series) else { return }
        let context = ModelContext(modelContainer)
        context.autosaveEnabled = false
        let sources = buildExistingCategoryLookup(context: context, playlistId: playlistId, type: .vod)
        let standIns = buildExistingCategoryLookup(context: context, playlistId: playlistId, type: .series)
        for apiId in contents.withMovies.union(contents.withSeries) {
            guard let source = sources[apiId] else { continue }
            let holdsOnlySeries = !contents.withMovies.contains(apiId)
            if source.holdsOnlySeries != holdsOnlySeries { source.holdsOnlySeries = holdsOnlySeries }
            if let standIn = standIns[StalkerVODSeries.standInApiId(for: apiId)], !skip.skipsCategory(standIn.id) {
                standIn.contentImportedAt = Date()
            }
        }
        if context.hasChanges { try? context.save() }
    }

    /// Adds the missing stand-ins for these `vod` categories.
    private func addStalkerSeriesStandIns(for apiIds: Set<String>, playlistId: UUID) {
        let context = ModelContext(modelContainer)
        context.autosaveEnabled = false
        let sources = buildExistingCategoryLookup(context: context, playlistId: playlistId, type: .vod)
        let standIns = buildExistingCategoryLookup(context: context, playlistId: playlistId, type: .series)
        for apiId in apiIds where standIns[StalkerVODSeries.standInApiId(for: apiId)] == nil {
            guard let source = sources[apiId] else { continue }
            insertStalkerSeriesStandIn(for: source, in: context)
        }
        if context.hasChanges { try? context.save() }
    }

    /// The stand-in starts with everything the user set on its source.
    private func insertStalkerSeriesStandIn(for source: Category, in context: ModelContext) {
        let standIn = Category(
            apiId: StalkerVODSeries.standInApiId(for: source.apiId),
            name: source.name, parentId: 0, type: .series, playlist: source.playlist
        )
        standIn.sortOrder = source.sortOrder
        standIn.customOrder = source.customOrder
        standIn.customIcon = source.customIcon
        standIn.isHidden = source.isHidden
        standIn.isRestricted = source.isRestricted
        standIn.lastRefreshed = Date()
        context.insert(standIn)
    }

    /// Brings the stand-ins in line with a sync's category lists. On a portal
    /// with no series section, a category whose name says "series" gets one
    /// before its content is known.
    func syncStalkerSeriesStandIns(
        vodCategories: [StalkerCategory],
        seriesCategories: [StalkerCategory],
        playlistId: UUID
    ) {
        guard !vodCategories.isEmpty else { return }
        let context = ModelContext(modelContainer)
        context.autosaveEnabled = false
        let sources = buildExistingCategoryLookup(context: context, playlistId: playlistId, type: .vod)
        let series = buildExistingCategoryLookup(context: context, playlistId: playlistId, type: .series)
        let hasSeriesSection = seriesCategories.contains { $0.id != "*" }
            || series.keys.contains { $0 != "*" && StalkerVODSeries.sourceCategory(of: $0) == nil }

        for (apiId, standIn) in series {
            guard let sourceId = StalkerVODSeries.sourceCategory(of: apiId) else { continue }
            guard let source = sources[sourceId], !isEmptyStalkerStandIn(standIn, of: source, in: context) else {
                context.delete(standIn)
                continue
            }
            if standIn.name != source.name { standIn.name = source.name }
            if standIn.sortOrder != source.sortOrder { standIn.sortOrder = source.sortOrder }
        }
        if !hasSeriesSection {
            guessStalkerSeriesCategories(sources: sources, standIns: series, in: context)
        }
        if context.hasChanges { try? context.save() }
    }

    private func guessStalkerSeriesCategories(
        sources: [String: Category],
        standIns: [String: Category],
        in context: ModelContext
    ) {
        for (apiId, source) in sources where source.holdsOnlySeries == nil {
            guard StalkerVODSeries.nameSuggestsSeries(source.name) else { continue }
            source.holdsOnlySeries = true
            if standIns[StalkerVODSeries.standInApiId(for: apiId)] == nil {
                insertStalkerSeriesStandIn(for: source, in: context)
            }
        }
    }

    /// Whether the source turned out to hold movies and no series.
    private func isEmptyStalkerStandIn(_ standIn: Category, of source: Category, in context: ModelContext) -> Bool {
        guard source.holdsOnlySeries == false, standIn.contentImportedAt != nil else { return false }
        let id = standIn.id
        let count = try? context.fetchCount(FetchDescriptor<Series>(predicate: #Predicate { $0.categoryId == id }))
        return count == 0
    }

    /// The `vod` categories a full walk requests: the visible ones, and the
    /// hidden ones whose stand-in is visible.
    func stalkerVODCategoriesToWalk(
        _ categories: [StalkerCategory],
        playlistId: UUID,
        skip: SyncSkipSet
    ) -> [StalkerCategory] {
        let prefix = "\(playlistId.uuidString)-\(CategoryType.vod.rawValue)-"
        let walked = Set(Self.stalkerCategoriesToWalk(categories, playlistPrefix: prefix, skip: skip).map(\.id))
        guard walked.count < categories.count, !skip.skipsKind(.series) else {
            return categories.filter { walked.contains($0.id) }
        }
        let standIns = buildExistingCategoryLookup(
            context: ModelContext(modelContainer), playlistId: playlistId, type: .series
        )
        return categories.filter { category in
            if walked.contains(category.id) { return true }
            guard let standIn = standIns[StalkerVODSeries.standInApiId(for: category.id)] else { return false }
            return !skip.skipsCategory(standIn.id)
        }
    }
}
