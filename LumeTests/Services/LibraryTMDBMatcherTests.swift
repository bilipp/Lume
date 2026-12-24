//
//  LibraryTMDBMatcherTests.swift
//  LumeTests
//
//  The batched TMDB-id lookup behind Home's trending and watchlist rows. Runs on
//  a real store file: the `IN` predicate over an optional column only fails in
//  SQL, which an in-memory store never generates.
//

import Foundation
@testable import Lume
import SwiftData
import Testing

struct LibraryTMDBMatcherTests {
    private static let first = UUID()
    private static let second = UUID()
    private static let category = "vod-1"

    private func movie(
        _ name: String,
        tmdbId: Int,
        playlist: UUID = first,
        number: Int = 1,
        category: String = category,
        in context: ModelContext
    ) -> Movie {
        let movie = Movie(id: "\(CatalogScope.prefix(playlist))movie-\(number)", streamId: number, name: name)
        movie.tmdbId = tmdbId
        movie.categoryId = category
        context.insert(movie)
        return movie
    }

    private func series(
        _ name: String,
        tmdbId: Int,
        playlist: UUID = first,
        number: Int = 1,
        category: String = category,
        in context: ModelContext
    ) -> Series {
        let series = Series(id: "\(CatalogScope.prefix(playlist))series-\(number)", seriesId: number, name: name)
        series.tmdbId = tmdbId
        series.categoryId = category
        context.insert(series)
        return series
    }

    private func matcher(
        scope: CatalogScope = .isolated(first),
        restriction: ContentRestriction = ContentRestriction(),
        grouped: Bool = true,
        locked: Set<UUID> = []
    ) -> LibraryTMDBMatcher {
        LibraryTMDBMatcher(
            ranking: TitleGrouping.Ranking(matcher: CatalogScope.Matcher(scope), preferredLanguages: []),
            restriction: restriction,
            grouped: grouped,
            excludes: { id in locked.contains { id.hasPrefix(CatalogScope.prefix($0)) } }
        )
    }

    private static var combined: CatalogScope {
        .combined([(id: first, tabs: Set(PlaylistTab.allCases)), (id: second, tabs: Set(PlaylistTab.allCases))])
    }

    @Test func `matches only titles of the playlists in scope`() throws {
        try OnDiskCatalogStore.withContext { context in
            let inScope = movie("Fabricated Voyage", tmdbId: 10, in: context)
            _ = movie("Fabricated Harbor", tmdbId: 11, playlist: Self.second, in: context)
            try context.save()
            let found = matcher().movies(tmdbIds: [10, 11, 12], in: context)
            #expect(found.mapValues(\.id) == [10: inScope.id])
        }
    }

    @Test func `a combined member that does not contribute the type is out of scope`() throws {
        try OnDiskCatalogStore.withContext { context in
            _ = movie("Fabricated Voyage", tmdbId: 10, playlist: Self.second, in: context)
            try context.save()
            let scope = CatalogScope.combined([
                (id: Self.first, tabs: Set(PlaylistTab.allCases)),
                (id: Self.second, tabs: [.liveTV])
            ])
            #expect(matcher(scope: scope).movies(tmdbIds: [10], in: context).isEmpty)
        }
    }

    @Test func `hidden categories are excluded for every profile`() throws {
        try OnDiskCatalogStore.withContext { context in
            _ = movie("Fabricated Voyage", tmdbId: 10, category: "hidden", in: context)
            _ = series("Fabricated Saga", tmdbId: 20, category: "hidden", in: context)
            try context.save()
            let restriction = ContentRestriction(isActive: false, hiddenCategoryIDs: ["hidden"])
            let found = matcher(restriction: restriction).matches(movieIDs: [10], seriesIDs: [20], in: context)
            #expect(found.movies.isEmpty)
            #expect(found.series.isEmpty)
        }
    }

    @Test func `restricted categories are excluded only for a child profile`() throws {
        try OnDiskCatalogStore.withContext { context in
            _ = series("Fabricated Saga", tmdbId: 20, category: "restricted", in: context)
            try context.save()
            let child = ContentRestriction(isActive: true, restrictedCategoryIDs: ["restricted"])
            let parent = ContentRestriction(isActive: false, restrictedCategoryIDs: ["restricted"])
            #expect(matcher(restriction: child).series(tmdbIds: [20], in: context).isEmpty)
            #expect(matcher(restriction: parent).series(tmdbIds: [20], in: context).count == 1)
        }
    }

    @Test func `locked playlists are excluded even when nothing is in scope`() throws {
        try OnDiskCatalogStore.withContext { context in
            _ = movie("Fabricated Voyage", tmdbId: 10, playlist: Self.second, in: context)
            let open = movie("Fabricated Voyage", tmdbId: 10, number: 2, in: context)
            try context.save()
            let found = matcher(scope: .empty, locked: [Self.second]).movies(tmdbIds: [10], in: context)
            #expect(found[10]?.id == open.id)
            #expect(matcher(scope: .empty, locked: [Self.first, Self.second]).movies(tmdbIds: [10], in: context).isEmpty)
        }
    }

    @Test func `grouped copies of one playlist pick the best quality`() throws {
        try OnDiskCatalogStore.withContext { context in
            _ = movie("Fabricated Voyage (2020) FHD", tmdbId: 10, number: 1, in: context)
            let uhd = movie("Fabricated Voyage (2020) 4K", tmdbId: 10, number: 2, in: context)
            try context.save()
            #expect(matcher(grouped: true).movies(tmdbIds: [10], in: context)[10]?.id == uhd.id)
        }
    }

    @Test func `copies across playlists pick the higher-priority member`() throws {
        try OnDiskCatalogStore.withContext { context in
            let preferred = series("Fabricated Saga SD", tmdbId: 20, in: context)
            _ = series("Fabricated Saga 4K", tmdbId: 20, playlist: Self.second, in: context)
            try context.save()
            for grouped in [true, false] {
                let found = matcher(scope: Self.combined, grouped: grouped).series(tmdbIds: [20], in: context)
                #expect(found[20]?.id == preferred.id)
            }
        }
    }

    @Test func `a movie and a series sharing a TMDB id stay apart`() throws {
        try OnDiskCatalogStore.withContext { context in
            let film = movie("Fabricated Voyage", tmdbId: 30, in: context)
            let show = series("Fabricated Saga", tmdbId: 30, in: context)
            try context.save()
            let onlyMovie = matcher().matches(movieIDs: [30], seriesIDs: [], in: context)
            #expect(onlyMovie.movies[30]?.id == film.id)
            #expect(onlyMovie.series.isEmpty)
            let both = matcher().matches(movieIDs: [30], seriesIDs: [30], in: context)
            #expect(both.movies[30]?.id == film.id)
            #expect(both.series[30]?.id == show.id)
        }
    }
}
