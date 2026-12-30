//
//  SearchResultMergeTests.swift
//  LumeTests
//
//  The order Search lists its hits in: portal, ranked exact sections, then
//  typo matches, with restrictions, row dedupe and title grouping applied.
//

import Foundation
@testable import Lume
import SwiftData
import Testing

struct SearchResultMergeTests {
    private static let first = UUID()
    private static let second = UUID()

    private static let combined = CatalogScope.combined([
        (id: first, tabs: Set(PlaylistTab.allCases)),
        (id: second, tabs: Set(PlaylistTab.allCases))
    ])

    private func merge(_ query: String, limit: Int = 50, hidden: Set<String> = [], grouped: Bool = false) -> SearchResultMerge {
        SearchResultMerge(
            words: SearchText.queryWords(query),
            limit: limit,
            hides: { $0.map(hidden.contains) ?? false },
            grouping: grouped ? TitleGrouping.Ranking(scope: Self.combined, preferredLanguages: []) : nil
        )
    }

    private func movie(
        _ suffix: String, _ name: String, playlist: UUID = first, category: String = "cat",
        tmdbId: Int? = nil, in context: ModelContext
    ) -> Movie {
        let movie = Movie(id: "\(playlist.uuidString)-movie-\(suffix)", streamId: 0, name: name)
        movie.categoryId = category
        movie.titleGroupKey = TitleGroupKey.movie(tmdbId: tmdbId, name: name)
        context.insert(movie)
        return movie
    }

    private func series(_ suffix: String, _ name: String, in context: ModelContext) -> Series {
        let series = Series(id: "\(Self.first.uuidString)-series-\(suffix)", seriesId: 0, name: name)
        series.categoryId = "cat"
        context.insert(series)
        return series
    }

    private func stream(_ suffix: String, _ name: String, in context: ModelContext) -> LiveStream {
        let stream = LiveStream(id: "\(Self.first.uuidString)-live-\(suffix)", streamId: 0, name: name, categoryId: "cat")
        context.insert(stream)
        return stream
    }

    @Test func `sections rank exact hits and list typo hits after all of them`() throws {
        try OnDiskCatalogStore.withContext { context in
            let substring = movie("1", "Lighthouse of Dr Hollow", in: context)
            let exact = movie("2", "Dr. House", in: context)
            let typoMovie = movie("3", "Dr. Houser", in: context)
            let show = series("1", "Dr House Returns", in: context)
            let channel = stream("1", "Dr House TV", in: context)
            let typoChannel = stream("2", "Dr Hose Channel", in: context)

            let results = merge("dr house").merge(
                movies: SearchSectionRows(exact: [substring, exact], typo: [typoMovie]),
                series: SearchSectionRows(exact: [show]),
                streams: SearchSectionRows(exact: [channel], typo: [typoChannel])
            )
            let expected: [String] = [exact.id, substring.id, show.id, channel.id, typoMovie.id, typoChannel.id]
            #expect(results.map(\.contentID) == expected)
        }
    }

    @Test func `portal hits stay first in portal order`() throws {
        try OnDiskCatalogStore.withContext { context in
            let portalB = movie("1", "Zebra Harbour", in: context)
            let portalA = movie("2", "Harbour", in: context)
            let local = movie("3", "Harbour Lights", in: context)
            let results = merge("harbour").merge(
                movies: SearchSectionRows(portal: [portalB, portalA], exact: [local]),
                series: SearchSectionRows(),
                streams: SearchSectionRows()
            )
            #expect(results.map(\.contentID) == [portalB.id, portalA.id, local.id])
        }
    }

    @Test func `hidden categories and repeated rows are dropped, typo included`() throws {
        try OnDiskCatalogStore.withContext { context in
            let shown = movie("1", "Copper Valley", in: context)
            let hidden = movie("2", "Copper Valley Kids", category: "locked", in: context)
            let hiddenTypo = movie("3", "Coper Valley", category: "locked", in: context)
            let results = merge("copper valley", hidden: ["locked"]).merge(
                movies: SearchSectionRows(exact: [shown, hidden], typo: [shown, hiddenTypo]),
                series: SearchSectionRows(),
                streams: SearchSectionRows()
            )
            #expect(results.map(\.contentID) == [shown.id])
        }
    }

    @Test func `a typo copy never displaces the exact copy of a grouped title`() throws {
        try OnDiskCatalogStore.withContext { context in
            let exact = movie("1", "Amber Coast", playlist: Self.second, tmdbId: 4242, in: context)
            // Same title by TMDB id, from the higher-priority member, found only
            // through a corrected word.
            let typoCopy = movie("2", "Ambre Coast 4K", playlist: Self.first, tmdbId: 4242, in: context)
            let otherTypo = movie("3", "Amber Coats", in: context)
            let results = merge("amber coast", grouped: true).merge(
                movies: SearchSectionRows(exact: [exact], typo: [typoCopy, otherTypo]),
                series: SearchSectionRows(),
                streams: SearchSectionRows()
            )
            #expect(results.map(\.contentID) == [exact.id, otherTypo.id])
        }
    }

    @Test func `grouped exact titles are capped at the limit`() throws {
        try OnDiskCatalogStore.withContext { context in
            let rows = (0 ..< 5).map { movie("\($0)", "Signal \($0)", in: context) }
            let results = merge("signal", limit: 3, grouped: true).merge(
                movies: SearchSectionRows(exact: rows.reversed()),
                series: SearchSectionRows(),
                streams: SearchSectionRows()
            )
            #expect(results.map(\.contentID) == rows.prefix(3).map(\.id))
        }
    }

    @Test func `typo hits are shared between sections and capped in total`() throws {
        try OnDiskCatalogStore.withContext { context in
            let typoMovies = (0 ..< 12).map { movie("t\($0)", "Harbour Tide \($0)", in: context) }
            let typoChannels = (0 ..< 3).map { stream("t\($0)", "Harbour Tide TV \($0)", in: context) }
            let results = merge("harbuor").merge(
                movies: SearchSectionRows(typo: typoMovies),
                series: SearchSectionRows(),
                streams: SearchSectionRows(typo: typoChannels)
            )
            #expect(results.count == SearchTypoBudget.maxHits)
            let channels = results.filter { if case .liveStream = $0 { true } else { false } }
            #expect(channels.count == 3)
            #expect(results.suffix(3).map(\.contentID) == channels.map(\.contentID))
        }
    }

    @Test func `grouped copies of one typo title count once`() throws {
        try OnDiskCatalogStore.withContext { context in
            let copies = (0 ..< 10).map {
                movie("c\($0)", "Harbour Tide", playlist: $0.isMultiple(of: 2) ? Self.first : Self.second, tmdbId: 5150, in: context)
            }
            let others = (0 ..< 3).map { movie("o\($0)", "Harbour Gate \($0)", tmdbId: 5200 + $0, in: context) }
            let results = merge("harbuor", grouped: true).merge(
                movies: SearchSectionRows(typo: copies + others),
                series: SearchSectionRows(),
                streams: SearchSectionRows()
            )
            #expect(results.count == 4)
            #expect(Set(results.map(\.contentID)).isSuperset(of: others.map(\.id)))
        }
    }

    @Test func `the typo share skips copies the exact hits already list`() throws {
        try OnDiskCatalogStore.withContext { context in
            let exact = movie("e", "Harbour Tide", tmdbId: 6100, in: context)
            let typoCopies = (0 ..< 10).map { movie("c\($0)", "Harbour Tide", tmdbId: 6100, in: context) }
            let typoTitles = (0 ..< 12).map { movie("t\($0)", "Harbour Gate \($0)", tmdbId: 6200 + $0, in: context) }
            let results = merge("harbour tide", grouped: true).merge(
                movies: SearchSectionRows(exact: [exact], typo: typoCopies + typoTitles),
                series: SearchSectionRows(),
                streams: SearchSectionRows()
            )
            #expect(results.first?.contentID == exact.id)
            #expect(results.count == 1 + SearchTypoBudget.maxHits)
            #expect(!results.dropFirst().contains { typoCopies.map(\.id).contains($0.contentID) })
        }
    }
}
