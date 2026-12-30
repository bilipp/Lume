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
        profiles: ProfileHiddenStateSource? = nil,
        seenIds: inout Set<String>
    ) -> Int {
        let shows = items.filter(\.item.isSeries)
        // Movie rows an earlier version stored for these series. The sweep must
        // not take the ones whose series isn't written: their favorites move
        // over once it is.
        seenIds.formUnion(shows.compactMap { Self.stalkerMovieId(of: $0.item, playlistId: playlistId) })
        let moviePrefix = "\(playlistId.uuidString)-\(CategoryType.vod.rawValue)-"
        let seriesPrefix = StalkerVODSeries.idPrefix(playlistId: playlistId)
        let movies = skip.skipsKind(.vod) ? [] : Self.stalkerItemsOutsideSkipped(
            items.filter { !$0.item.isSeries },
            playlistPrefix: moviePrefix, idPrefix: "\(playlistId.uuidString)-movie-", skip: skip, seenIds: &seenIds
        )
        var imported = upsertStalkerMovies(
            movies, playlistPrefix: moviePrefix, playlistId: playlistId, seenIds: &seenIds
        )
        guard !skip.skipsKind(.series) else { return imported }
        let series = Self.stalkerItemsOutsideSkipped(
            shows,
            playlistPrefix: seriesPrefix, idPrefix: seriesPrefix, skip: skip, seenIds: &seenIds
        )
        guard !series.isEmpty else { return imported }
        // The stand-in carries the parental restriction, so it comes first.
        addStalkerSeriesStandIns(for: Set(series.map(\.categoryId)), playlistId: playlistId, profiles: profiles)
        imported += upsertStalkerSeries(series, playlistPrefix: seriesPrefix, seenIds: &seenIds)
        replaceStalkerMovies(storedFor: series.map(\.item), playlistId: playlistId, profiles: profiles)
        return imported
    }

    private static func stalkerMovieId(of item: StalkerVODItem, playlistId: UUID) -> String? {
        item.id.map { "\(playlistId.uuidString)-movie-\(streamId(for: $0))" }
    }

    /// Deletes the movie rows that earlier versions stored for these series,
    /// moving what the user set on them to the series.
    private func replaceStalkerMovies(
        storedFor items: [StalkerVODItem],
        playlistId: UUID,
        profiles: ProfileHiddenStateSource?
    ) {
        let context = ModelContext(modelContainer)
        context.autosaveEnabled = false
        let ids = items.compactMap { Self.stalkerMovieId(of: $0, playlistId: playlistId) }
        let movies = (try? context.fetch(FetchDescriptor<Movie>(predicate: #Predicate { ids.contains($0.id) }))) ?? []
        guard !movies.isEmpty else { return }
        let seriesPrefix = StalkerVODSeries.idPrefix(playlistId: playlistId)
        let seriesIds = Dictionary(
            movies.map { ($0.id, seriesPrefix + String($0.streamId)) }, uniquingKeysWith: { first, _ in first }
        )
        let targets = Array(seriesIds.values)
        let stored = (try? context.fetch(FetchDescriptor<Series>(predicate: #Predicate { targets.contains($0.id) }))) ?? []
        let seriesById = Dictionary(stored.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for movie in movies {
            seriesIds[movie.id].flatMap { seriesById[$0] }?.adoptUserState(of: movie)
        }
        copyOtherProfilesState(from: seriesIds, to: .series, profiles: profiles)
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
    func importStalkerVODCategory(
        apiId: String,
        client: StalkerClient,
        playlistId: UUID,
        hidesSeriesTab: Bool
    ) async throws -> Int {
        let profiles = await AutoSync.profileHiddenStateSource()
        let walk = try await client.getAllOrderedItems(type: "vod", categoryId: apiId)
        let entries = walk.items.map { (item: $0, categoryId: apiId) }
        var seen = Set<String>()
        var imported = 0
        let batchSize = 2000
        for start in stride(from: 0, to: entries.count, by: batchSize) {
            try Task.checkCancellation()
            let batch = Array(entries[start ..< min(start + batchSize, entries.count)])
            autoreleasepool {
                imported += upsertStalkerVOD(batch, playlistId: playlistId, profiles: profiles, seenIds: &seen)
            }
        }
        if walk.complete {
            var contents = StalkerVODSeries.CategoryContents()
            contents.add(entries)
            markStalkerCategoryImported(apiId: apiId, type: .vod, playlistId: playlistId)
            markStalkerCategoryImported(
                apiId: StalkerVODSeries.standInApiId(for: apiId), type: .series, playlistId: playlistId
            )
            settleStalkerVODCategories(contents, playlistId: playlistId, hidesSeriesTab: hidesSeriesTab)
        }
        Logger.database.info("Stalker: imported \(imported) items for category \(apiId)")
        return imported
    }
}

private extension Series {
    /// Takes over what the user set on the movie row this series was stored as.
    func adoptUserState(of movie: Movie) {
        if movie.isFavorite, !isFavorite {
            isFavorite = true
            favoriteOrder = movie.favoriteOrder
        }
        if addedToWatchlistDate == nil { addedToWatchlistDate = movie.addedToWatchlistDate }
        if recommendationVoteRaw == 0 { recommendationVoteRaw = movie.recommendationVoteRaw }
    }
}
