//
//  CategoryTitleTests.swift
//  LumeTests
//
//  A Movies category that holds series too: the order of the two and paging.
//

import Foundation
@testable import Lume
import SwiftData
import Testing

@MainActor
struct CategoryTitleTests {
    private let context: ModelContext
    private let category: Lume.Category
    private let seriesCategoryId: String

    init() throws {
        context = try ModelContext(makeTestContainer())
        let playlist = Playlist(name: "Portal", serverURL: "http://portal.example.com", username: "", password: "")
        playlist.sourceType = .stalker
        context.insert(playlist)
        category = Lume.Category(apiId: "9", name: "Mixed", parentId: 0, type: .vod, playlist: playlist)
        context.insert(category)
        seriesCategoryId = try #require(category.stalkerSeriesCategoryId)
    }

    private func insert(movies: [(name: String, added: String)], series: [(name: String, added: String)]) throws {
        for (index, entry) in movies.enumerated() {
            let movie = Movie(id: "movie-\(index)", streamId: index, name: entry.name)
            movie.added = entry.added
            movie.categoryId = category.id
            context.insert(movie)
        }
        for (index, entry) in series.enumerated() {
            let show = Series(id: "series-\(index)", seriesId: index, name: entry.name)
            show.lastModified = entry.added
            show.categoryId = seriesCategoryId
            context.insert(show)
        }
        try context.save()
    }

    private func fetch(
        sort: ContentSortOption, after loaded: [CategoryTitle] = [], limit: Int = 100, withSeries: Bool = true
    ) -> [CategoryTitle] {
        CategoryTitleQuery(
            categoryId: category.id, seriesCategoryId: withSeries ? seriesCategoryId : nil, grouped: false, sort: sort
        )
        .fetch(after: loaded, limit: limit, in: context)
    }

    private func names(_ titles: [CategoryTitle]) -> [String] {
        titles.map {
            switch $0 {
            case let .movie(movie): movie.name
            case let .series(series): series.name
            }
        }
    }

    @Test(arguments: [
        (ContentSortOption.playlist, ["Alpha", "Bravo", "Charlie", "Delta"]),
        (.nameAscending, ["Alpha", "Bravo", "Charlie", "Delta"]),
        (.nameDescending, ["Delta", "Charlie", "Bravo", "Alpha"]),
        (.newest, ["Bravo", "Alpha", "Delta", "Charlie"]),
        (.oldest, ["Charlie", "Delta", "Alpha", "Bravo"])
    ])
    func `movies and series share one order`(sort: ContentSortOption, expected: [String]) throws {
        try insert(
            movies: [("Alpha", "1700000003"), ("Charlie", "1700000001")],
            series: [("Bravo", "1700000004"), ("Delta", "1700000002")]
        )
        #expect(names(fetch(sort: sort)) == expected)
    }

    @Test(arguments: [1, 2, 3, 100])
    func `pages neither skip nor repeat a title`(pageSize: Int) throws {
        try insert(
            movies: [("A", "1"), ("B", "1"), ("E", "1"), ("G", "1")],
            series: [("C", "1"), ("D", "1"), ("F", "1")]
        )
        var loaded: [CategoryTitle] = []
        while true {
            let page = fetch(sort: .nameAscending, after: loaded, limit: pageSize)
            loaded += page
            if page.count < pageSize { break }
        }
        #expect(names(loaded) == ["A", "B", "C", "D", "E", "F", "G"])
    }

    @Test func `a category of series only is not empty`() throws {
        try insert(movies: [], series: [("Bravo", "1"), ("Alpha", "1")])
        #expect(names(fetch(sort: .nameAscending)) == ["Alpha", "Bravo"])
    }

    @Test func `without a series category only movies are listed`() throws {
        try insert(movies: [("Alpha", "1")], series: [("Bravo", "1")])
        #expect(names(fetch(sort: .nameAscending, withSeries: false)) == ["Alpha"])
    }

    @Test func `only a Stalker vod category can hold series`() {
        #expect(seriesCategoryId.hasSuffix("-series-vod-9"))
        category.playlist?.sourceType = .xtream
        #expect(category.stalkerSeriesCategoryId == nil)
    }
}
