//
//  BrowseCategoryPrewarmer.swift
//  Lume
//
//  Pre-warms inline Movies and Series category preview rows, title-group states,
//  and series watched badges in a single off-main-thread SwiftData batch so
//  scrolling browse tabs does not run synchronous `@Query` SQLite fetches on the
//  main thread.
//

import SwiftData
import SwiftUI

extension EnvironmentValues {
    /// Pre-computed fully-watched series IDs supplied by `BrowseCategoryPrewarmer`.
    /// When non-nil, `SeriesCardView` reads membership in O(1) instead of running
    /// a per-card `Episode` count query.
    @Entry var precomputedWatchedSeriesIDs: Set<String>?
}

@MainActor
@Observable
final class BrowseCategoryPrewarmer {
    struct MovieCategorySlice {
        let items: [CategoryTitle]
        let hasMore: Bool
    }

    struct SeriesCategorySlice {
        let items: [Series]
        let hasMore: Bool
    }

    private(set) var movieSlices: [String: MovieCategorySlice] = [:]
    private(set) var seriesSlices: [String: SeriesCategorySlice] = [:]
    private(set) var movieGroupStates = TitleGroupStates()
    private(set) var seriesGroupStates: [String: TitleGroupState] = [:]
    private(set) var fullyWatchedSeriesIDs: Set<String> = []
    private(set) var isLoaded = false

    @ObservationIgnored private var loadedKey: String?
    @ObservationIgnored private var lastMovieKeys: [String] = []
    @ObservationIgnored private var lastSeriesKeys: [String] = []

    struct CategorySpec: Sendable {
        let id: String
        let stalkerSeriesCategoryId: String?
    }

    func warmMovies(
        key: String,
        categories: [CategorySpec],
        limit: Int,
        sort: ContentSortOption,
        grouped: Bool,
        excludedCategoryIDs: Set<String>,
        in context: ModelContext
    ) async {
        if loadedKey == key, isLoaded {
            await refreshMovieGroupStates(in: context)
            return
        }

        let container = context.container
        let result = await Task.detached(priority: .userInitiated) {
            let bg = ModelContext(container)
            var slices: [(categoryID: String, movieIDs: [String], seriesIDs: [String], hasMore: Bool)] = []
            var allMovieIDs = Set<String>()
            var allSeriesIDs = Set<String>()
            var movieKeys = Set<String>()
            var seriesKeys = Set<String>()
            let movieDescriptors = sort.movieDescriptors
            let seriesDescriptors = sort.seriesDescriptors

            for spec in categories {
                if Task.isCancelled { break }
                var movieDesc = CategoryGridQuery.movies(categoryId: spec.id, grouped: grouped, sortBy: movieDescriptors)
                movieDesc.fetchLimit = limit + 1
                let movies = (try? bg.fetch(movieDesc)) ?? []

                let series: [Series]
                if let stalkerSeriesID = spec.stalkerSeriesCategoryId,
                   !stalkerSeriesID.isEmpty,
                   !excludedCategoryIDs.contains(stalkerSeriesID) {
                    var seriesDesc = CategoryGridQuery.series(categoryId: stalkerSeriesID, grouped: grouped, sortBy: seriesDescriptors)
                    seriesDesc.fetchLimit = limit + 1
                    series = (try? bg.fetch(seriesDesc)) ?? []
                } else {
                    series = []
                }

                let hasMore = movies.count + series.count > limit
                let mIDs = Array(movies.prefix(limit)).map(\.id)
                let sIDs = Array(series.prefix(limit)).map(\.id)
                slices.append((spec.id, mIDs, sIDs, hasMore))
                allMovieIDs.formUnion(mIDs)
                allSeriesIDs.formUnion(sIDs)
                for m in movies.prefix(limit) {
                    if let k = m.titleGroupKey { movieKeys.insert(k) }
                }
                for s in series.prefix(limit) {
                    if let k = s.titleGroupKey { seriesKeys.insert(k) }
                }
            }

            let mKeys = Array(movieKeys)
            let sKeys = Array(seriesKeys)
            let mStates = mKeys.isEmpty ? [:] : TitleGroupStateLookup.movies(keys: mKeys, in: bg)
            let sStates = sKeys.isEmpty ? [:] : TitleGroupStateLookup.series(keys: sKeys, in: bg)
            let fullyWatched = Self.computeFullyWatched(seriesIDs: allSeriesIDs, in: bg)
            return (slices, allMovieIDs, allSeriesIDs, mStates, sStates, mKeys, sKeys, fullyWatched)
        }.value

        guard !Task.isCancelled else { return }

        let (rawSlices, allMovieIDs, allSeriesIDs, mStates, sStates, mKeys, sKeys, fullyWatched) = result
        let movies: [Movie] = if allMovieIDs.isEmpty {
            []
        } else {
            (try? context.fetch(FetchDescriptor<Movie>(predicate: #Predicate { allMovieIDs.contains($0.id) }))) ?? []
        }
        let series: [Series] = if allSeriesIDs.isEmpty {
            []
        } else {
            (try? context.fetch(FetchDescriptor<Series>(predicate: #Predicate { allSeriesIDs.contains($0.id) }))) ?? []
        }

        let moviesByID = Dictionary(movies.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let seriesByID = Dictionary(series.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        var built: [String: MovieCategorySlice] = [:]
        built.reserveCapacity(rawSlices.count)
        for slice in rawSlices {
            let resolvedMovies = slice.movieIDs.compactMap { moviesByID[$0] }
            let resolvedSeries = slice.seriesIDs.compactMap { seriesByID[$0] }
            let merged = Array(CategoryTitle.merge(movies: resolvedMovies, series: resolvedSeries, sort: sort).prefix(limit))
            built[slice.categoryID] = MovieCategorySlice(items: merged, hasMore: slice.hasMore)
        }

        movieSlices = built
        movieGroupStates = TitleGroupStates(movies: mStates, series: sStates)
        fullyWatchedSeriesIDs = fullyWatched
        lastMovieKeys = mKeys
        lastSeriesKeys = sKeys
        loadedKey = key
        isLoaded = true

        let prefetchURLs = rawSlices.prefix(3).flatMap { slice in
            slice.movieIDs.prefix(6).compactMap { id -> URL? in
                guard let raw = moviesByID[id]?.streamIcon else { return nil }
                return TMDBClient.upgradedPosterURL(URL(string: raw))
            }
        }
        if !prefetchURLs.isEmpty {
            let targetSize = PosterCardMetrics.posterHeight
            Task { await ImagePipeline.shared.prefetch(prefetchURLs, maxPixelSize: targetSize) }
        }
    }

    func warmSeries(
        key: String,
        categoryIDs: [String],
        limit: Int,
        sort: ContentSortOption,
        grouped: Bool,
        in context: ModelContext
    ) async {
        if loadedKey == key, isLoaded {
            await refreshSeriesGroupStates(in: context)
            return
        }

        let container = context.container
        let result = await Task.detached(priority: .userInitiated) {
            let bg = ModelContext(container)
            var slices: [(categoryID: String, ids: [String], hasMore: Bool)] = []
            var allIDs = Set<String>()
            var allKeys = Set<String>()
            var watchedCandidates = Set<String>()
            let descriptors = sort.seriesDescriptors

            for categoryID in categoryIDs {
                if Task.isCancelled { break }
                var desc = CategoryGridQuery.series(categoryId: categoryID, grouped: grouped, sortBy: descriptors)
                desc.fetchLimit = limit + 1
                let rows = (try? bg.fetch(desc)) ?? []
                let hasMore = rows.count > limit
                let kept = rows.prefix(limit)
                let ids = kept.map(\.id)
                slices.append((categoryID, ids, hasMore))
                allIDs.formUnion(ids)
                for row in kept {
                    if let k = row.titleGroupKey { allKeys.insert(k) }
                    if row.lastWatchedDate != nil { watchedCandidates.insert(row.id) }
                }
            }

            let keysArray = Array(allKeys)
            let states = keysArray.isEmpty ? [:] : TitleGroupStateLookup.series(keys: keysArray, in: bg)
            let fullyWatched = Self.computeFullyWatched(seriesIDs: watchedCandidates, in: bg)
            return (slices, allIDs, states, fullyWatched, keysArray)
        }.value

        guard !Task.isCancelled else { return }

        let (rawSlices, allIDs, states, fullyWatched, keysArray) = result
        let fetched: [Series] = if allIDs.isEmpty {
            []
        } else {
            (try? context.fetch(FetchDescriptor<Series>(predicate: #Predicate { allIDs.contains($0.id) }))) ?? []
        }
        let byID = Dictionary(fetched.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        var built: [String: SeriesCategorySlice] = [:]
        built.reserveCapacity(rawSlices.count)
        for slice in rawSlices {
            let resolved = slice.ids.compactMap { byID[$0] }
            built[slice.categoryID] = SeriesCategorySlice(items: resolved, hasMore: slice.hasMore)
        }

        seriesSlices = built
        seriesGroupStates = states
        fullyWatchedSeriesIDs = fullyWatched
        lastSeriesKeys = keysArray
        loadedKey = key
        isLoaded = true

        let prefetchURLs = rawSlices.prefix(3).flatMap { slice in
            slice.ids.prefix(6).compactMap { id -> URL? in
                guard let raw = byID[id]?.cover else { return nil }
                return TMDBClient.upgradedPosterURL(URL(string: raw))
            }
        }
        if !prefetchURLs.isEmpty {
            let targetSize = PosterCardMetrics.posterHeight
            Task { await ImagePipeline.shared.prefetch(prefetchURLs, maxPixelSize: targetSize) }
        }
    }

    func toggleFavorite(title: CategoryTitle, in context: ModelContext) {
        movieGroupStates.toggleFavorite(title: title, in: context)
    }

    func toggleFavorite(_ series: Series, in context: ModelContext) {
        TitleGroupFavorites.toggle(series, updating: &seriesGroupStates, in: context)
    }

    private func refreshMovieGroupStates(in context: ModelContext) async {
        let mKeys = lastMovieKeys
        let sKeys = lastSeriesKeys
        guard !mKeys.isEmpty || !sKeys.isEmpty else { return }
        let container = context.container
        let (mStates, sStates) = await Task.detached(priority: .utility) {
            let bg = ModelContext(container)
            let m = mKeys.isEmpty ? [:] : TitleGroupStateLookup.movies(keys: mKeys, in: bg)
            let s = sKeys.isEmpty ? [:] : TitleGroupStateLookup.series(keys: sKeys, in: bg)
            return (m, s)
        }.value
        if !Task.isCancelled {
            movieGroupStates = TitleGroupStates(movies: mStates, series: sStates)
        }
    }

    private func refreshSeriesGroupStates(in context: ModelContext) async {
        guard !lastSeriesKeys.isEmpty else { return }
        let keys = lastSeriesKeys
        let container = context.container
        let updated = await Task.detached(priority: .utility) {
            TitleGroupStateLookup.series(keys: keys, in: ModelContext(container))
        }.value
        if !Task.isCancelled {
            seriesGroupStates = updated
        }
    }

    private nonisolated static func computeFullyWatched(seriesIDs: Set<String>, in context: ModelContext) -> Set<String> {
        var result = Set<String>()
        for seriesID in seriesIDs {
            if Task.isCancelled { break }
            if SeriesEpisodeProgress.allEpisodesWatched(seriesID: seriesID, in: context) {
                result.insert(seriesID)
            }
        }
        return result
    }
}
