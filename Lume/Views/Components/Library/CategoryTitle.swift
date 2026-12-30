//
//  CategoryTitle.swift
//  Lume
//
//  A title in a Movies category. A Stalker portal can list series in the same
//  category as movies, so the category's screens show both.
//

import SwiftData
import SwiftUI

/// The favorite menu of a card in the category grid and preview row.
protocol CategoryGridItem {
    var isFavorite: Bool { get }
    func toggleFavorite(in context: ModelContext)
}

extension CategoryGridItem where Self: WatchlistFavoritable {
    func toggleFavorite(in context: ModelContext) {
        MediaFavorites.toggle(self, in: context)
    }
}

extension Movie: CategoryGridItem {}
extension Series: CategoryGridItem {}

enum CategoryTitle: Identifiable, Hashable, CategoryGridItem {
    case movie(Movie)
    case series(Series)

    var id: String {
        switch self {
        case let .movie(movie): movie.id
        case let .series(series): series.id
        }
    }

    var isFavorite: Bool {
        switch self {
        case let .movie(movie): movie.isFavorite
        case let .series(series): series.isFavorite
        }
    }

    func toggleFavorite(in context: ModelContext) {
        switch self {
        case let .movie(movie): movie.toggleFavorite(in: context)
        case let .series(series): series.toggleFavorite(in: context)
        }
    }

    var titleGroupKey: String? {
        switch self {
        case let .movie(movie): movie.titleGroupKey
        case let .series(series): series.titleGroupKey
        }
    }

    /// Merges two lists that are each in `sort` order. Every title of both is
    /// kept, so a page can be cut from the front.
    static func merge(movies: [Movie], series: [Series], sort: ContentSortOption) -> [CategoryTitle] {
        guard !series.isEmpty else { return movies.map(CategoryTitle.movie) }
        var merged: [CategoryTitle] = []
        merged.reserveCapacity(movies.count + series.count)
        var remaining = series[...]
        for movie in movies {
            while let next = remaining.first, sort.places(next, before: movie) {
                merged.append(.series(remaining.removeFirst()))
            }
            merged.append(.movie(movie))
        }
        return merged + remaining.map(CategoryTitle.series)
    }

    var isMovie: Bool {
        if case .movie = self { return true }
        return false
    }
}

/// Reads a `vod` category's titles page by page.
struct CategoryTitleQuery {
    let categoryId: String
    /// Nil when the category can hold no series.
    let seriesCategoryId: String?
    let grouped: Bool
    let sort: ContentSortOption

    /// At most `limit` titles, from the first one after `loaded` on.
    func fetch(after loaded: [CategoryTitle] = [], limit: Int, in context: ModelContext) -> [CategoryTitle] {
        let movieCount = loaded.count { $0.isMovie }
        var movies = CategoryGridQuery.movies(categoryId: categoryId, grouped: grouped, sortBy: sort.movieDescriptors)
        movies.fetchOffset = movieCount
        movies.fetchLimit = limit
        var shows: [Series] = []
        if let seriesCategoryId {
            var series = CategoryGridQuery.series(
                categoryId: seriesCategoryId, grouped: grouped, sortBy: sort.seriesDescriptors
            )
            series.fetchOffset = loaded.count - movieCount
            series.fetchLimit = limit
            shows = (try? context.fetch(series)) ?? []
        }
        let merged = CategoryTitle.merge(movies: (try? context.fetch(movies)) ?? [], series: shows, sort: sort)
        return Array(merged.prefix(limit))
    }
}

private extension ContentSortOption {
    /// The order of `movieDescriptors` and `seriesDescriptors` across the two.
    func places(_ series: Series, before movie: Movie) -> Bool {
        switch self {
        case .playlist:
            series.num == movie.num
                ? series.name.localizedStandardCompare(movie.name) == .orderedAscending
                : series.num < movie.num
        case .nameAscending: series.name.localizedStandardCompare(movie.name) == .orderedAscending
        case .nameDescending: series.name.localizedStandardCompare(movie.name) == .orderedDescending
        case .newest: (series.lastModified ?? "") > (movie.added ?? "")
        case .oldest: (series.lastModified ?? "") < (movie.added ?? "")
        }
    }
}

// MARK: - Card

struct CategoryTitleCard: View {
    let title: CategoryTitle
    var fillsWidth = false

    var body: some View {
        switch title {
        case let .movie(movie): MovieCardView(movie: movie, fillsWidth: fillsWidth)
        case let .series(series): SeriesCardView(series: series, fillsWidth: fillsWidth)
        }
    }
}

// MARK: - Group states

extension TitleGroupStates {
    init(of titles: [CategoryTitle], in context: ModelContext) {
        self.init()
        add(titles, in: context)
    }

    mutating func add(_ titles: [CategoryTitle], in context: ModelContext) {
        let movies = titles.compactMap { if case let .movie(movie) = $0 { movie } else { nil } }
        let series = titles.compactMap { if case let .series(series) = $0 { series } else { nil } }
        self.movies.replace(keys: movies.compactMap(\.titleGroupKey), with: TitleGroupStateLookup.states(of: movies, in: context))
        self.series.replace(keys: series.compactMap(\.titleGroupKey), with: TitleGroupStateLookup.states(of: series, in: context))
    }

    func isFavorite(title: CategoryTitle) -> Bool {
        switch title {
        case let .movie(movie): state(of: movie).isFavorite
        case let .series(series): state(of: series).isFavorite
        }
    }

    mutating func toggleFavorite(title: CategoryTitle, in context: ModelContext) {
        switch title {
        case let .movie(movie): TitleGroupFavorites.toggle(movie, updating: &movies, in: context)
        case let .series(show): TitleGroupFavorites.toggle(show, updating: &series, in: context)
        }
    }
}
