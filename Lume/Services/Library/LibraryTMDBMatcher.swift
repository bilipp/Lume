//
//  LibraryTMDBMatcher.swift
//  Lume
//
//  The library copies of a list of TMDB titles, in one batched fetch per type.
//  Movie ids match only `Movie.tmdbId` and tv ids only `Series.tmdbId`: TMDB's
//  movie and tv id namespaces overlap, so the two results stay apart.
//

import Foundation
import SwiftData

nonisolated struct LibraryTMDBMatcher {
    /// The in-scope copy standing for each TMDB id that has one.
    struct Matches {
        var movies: [Int: Movie] = [:]
        var series: [Int: Series] = [:]
    }

    /// Decides scope membership as well as which copy of a title wins.
    let ranking: TitleGrouping.Ranking
    /// Hidden categories always, restricted ones for a child profile.
    let restriction: ContentRestriction
    let grouped: Bool
    /// Rows to leave out by id, such as a locked playlist's: `CatalogScope`
    /// never lists one as a member, but with no playlist in scope it matches
    /// every row.
    let excludes: ((String) -> Bool)?

    init(
        ranking: TitleGrouping.Ranking,
        restriction: ContentRestriction,
        grouped: Bool,
        excludes: ((String) -> Bool)? = nil
    ) {
        self.ranking = ranking
        self.restriction = restriction
        self.grouped = grouped
        self.excludes = excludes
    }

    func matches(movieIDs: some Sequence<Int>, seriesIDs: some Sequence<Int>, in context: ModelContext) -> Matches {
        Matches(movies: movies(tmdbIds: movieIDs, in: context), series: series(tmdbIds: seriesIDs, in: context))
    }

    func movies(tmdbIds: some Sequence<Int>, in context: ModelContext) -> [Int: Movie] {
        let ids = Set(tmdbIds)
        guard !ids.isEmpty else { return [:] }
        let rows = (try? context.fetch(FetchDescriptor<Movie>(predicate: movieTmdbIdPredicate(ids: ids)))) ?? []
        return best(of: rows, tab: .movies)
    }

    func series(tmdbIds: some Sequence<Int>, in context: ModelContext) -> [Int: Series] {
        let ids = Set(tmdbIds)
        guard !ids.isEmpty else { return [:] }
        let rows = (try? context.fetch(FetchDescriptor<Series>(predicate: seriesTmdbIdPredicate(ids: ids)))) ?? []
        return best(of: rows, tab: .series)
    }

    private func best<Row: TitleGroupedRow>(of rows: [Row], tab: PlaylistTab) -> [Int: Row] {
        let scope = ranking.matcher
        var copies: [Int: [Row]] = [:]
        for row in rows
            where scope.contains(row.id, tab) && !restriction.hides(categoryID: row.categoryId)
            && excludes?(row.id) != true
        {
            guard let tmdbId = row.tmdbId else { continue }
            copies[tmdbId, default: []].append(row)
        }
        return copies.mapValues { ranking.best(of: $0, grouped: grouped) }
    }
}
