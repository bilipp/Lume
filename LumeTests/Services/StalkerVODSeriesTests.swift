//
//  StalkerVODSeriesTests.swift
//  LumeTests
//
//  Series that a portal lists under `type=vod`: how they decode, where they are
//  stored, which tab their category shows in, and how an episode is addressed.
//

import Foundation
@testable import Lume
import SwiftData
import Testing

struct StalkerVODSeriesTests {
    // MARK: - Fixtures

    private struct Store {
        let container: ModelContainer
        let manager: ContentSyncManager
        let playlistId: UUID

        func fetch<Row: PersistentModel>(_: Row.Type) throws -> [Row] {
            try ModelContext(container).fetch(FetchDescriptor<Row>())
        }

        func categories(_ type: CategoryType) throws -> [Lume.Category] {
            try fetch(Lume.Category.self).filter { $0.type == type }
        }
    }

    private func makeStore(
        vodCategories: [(id: String, name: String)] = [],
        configure: (Lume.Category) -> Void = { _ in }
    ) throws -> Store {
        let container = try makeTestContainer()
        let context = ModelContext(container)
        let playlist = Playlist(name: "Portal", serverURL: "http://portal.example.com", username: "", password: "")
        context.insert(playlist)
        for entry in vodCategories {
            let category = Lume.Category(apiId: entry.id, name: entry.name, parentId: 0, type: .vod, playlist: playlist)
            configure(category)
            context.insert(category)
        }
        try context.save()
        return Store(
            container: container, manager: ContentSyncManager(modelContainer: container), playlistId: playlist.id
        )
    }

    private func item(_ json: String) throws -> StalkerVODItem {
        try JSONDecoder().decode(StalkerVODItem.self, from: Data(json.utf8))
    }

    private func show(_ id: String) throws -> StalkerVODItem {
        try item(#"{"id":"\#(id)","name":"Show \#(id)","is_series":"1","series":[],"cmd":"/media/\#(id).mpg"}"#)
    }

    private func movie(_ id: String) throws -> StalkerVODItem {
        try item(#"{"id":"\#(id)","name":"Movie \#(id)","is_series":"0","series":[],"cmd":"/media/\#(id).mpg"}"#)
    }

    private func portalCategories(_ entries: [(id: String, name: String)]) throws -> [StalkerCategory] {
        let json = entries.map { #"{"id":"\#($0.id)","title":"\#($0.name)"}"# }.joined(separator: ",")
        return try JSONDecoder().decode([StalkerCategory].self, from: Data("[\(json)]".utf8))
    }

    @discardableResult
    private func upsert(
        _ items: [(item: StalkerVODItem, categoryId: String)], in store: Store, skip: SyncSkipSet = .none
    ) async -> Set<String> {
        await store.manager.upsertStalkerVODForTest(items, playlistId: store.playlistId, skip: skip)
    }

    // MARK: - Decoding

    @Test(arguments: [#""1""#, "1", "true"])
    func `a series flag decodes from every form`(flag: String) throws {
        #expect(try item(#"{"id":"1","is_series":\#(flag)}"#).isSeries)
    }

    @Test(arguments: [#""0""#, "0", "false", "null", #""""#])
    func `a title without the flag is a movie`(flag: String) throws {
        #expect(try !item(#"{"id":"1","is_series":\#(flag)}"#).isSeries)
        #expect(try !item(#"{"id":"1"}"#).isSeries)
    }

    @Test func `episode numbers decode from strings and numbers`() throws {
        #expect(try item(#"{"id":"1","series":["1","2","3"]}"#).seriesNumbers == [1, 2, 3])
        #expect(try item(#"{"id":"1","series":[1,2]}"#).seriesNumbers == [1, 2])
        #expect(try item(#"{"id":"1","series":[]}"#).seriesNumbers.isEmpty)
    }

    // MARK: - Episodes

    @Test func `season rows become numbered seasons`() throws {
        let seasons = try [
            item(#"{"id":"501","name":"Season 1","is_season":true,"season_number":"1","series":["1","2"],"cmd":"/media/s1.mpg"}"#),
            item(#"{"id":"502","name":"Season 2","is_season":true,"season_number":"2","series":["1"],"cmd":"/media/s2.mpg"}"#)
        ]
        let episodes = ContentSyncManager.stalkerEpisodes(from: seasons, seriesElementId: "show")

        #expect(episodes.map(\.seasonNum) == [1, 1, 2])
        #expect(episodes.map(\.episodeNum) == [1, 2, 1])
        #expect(Set(episodes.map(\.id)).count == 3)
        #expect(episodes.map(\.title) == ["", "", ""])

        let source = try #require(episodes[1].directSource.flatMap(URL.init(string:)))
        let link = try #require(StalkerLink.decode(source))
        #expect(link.cmd == "/media/s1.mpg")
        #expect(link.series == 2)
    }

    @Test func `a season without episodes adds none`() throws {
        let season = try item(#"{"id":"501","is_season":true,"season_number":"1","series":[],"cmd":"/media/s1.mpg"}"#)
        #expect(ContentSyncManager.stalkerEpisodes(from: [season], seriesElementId: "show").isEmpty)
    }

    @Test func `a flat list keeps its own commands and order`() throws {
        let rows = try [movie("7"), movie("8")]
        let episodes = ContentSyncManager.stalkerEpisodes(from: rows, seriesElementId: "show")
        #expect(episodes.map(\.episodeNum) == [1, 2])
        #expect(episodes.map(\.seasonNum) == [1, 1])
        #expect(episodes.map(\.directSource) == ["/media/7.mpg", "/media/8.mpg"])
        #expect(episodes.map(\.title) == ["Movie 7", "Movie 8"])
    }

    @Test func `playback keeps the episode number`() throws {
        let playlist = Playlist(name: "Portal", serverURL: "http://portal.example.com", username: "", password: "")
        playlist.sourceType = .stalker
        let stored = try #require(StalkerLink.placeholder(type: .vod, cmd: "/media/s1.mpg", series: 4))
        let episode = Episode(
            id: "e", episodeId: "e", title: "", containerExtension: "mpegts",
            seasonNum: 1, episodeNum: 4, directSource: stored.absoluteString
        )
        let media = try #require(PlayableMedia.from(episode: episode, playlist: playlist))
        let link = try #require(StalkerLink.decode(media.url))
        #expect(link.cmd == "/media/s1.mpg")
        #expect(link.series == 4)
    }

    // MARK: - Storage

    @Test func `a vod list is split into movies and series`() async throws {
        let store = try makeStore(vodCategories: [("9", "Mixed")])
        try await upsert([(movie("1"), "9"), (show("2"), "9")], in: store)

        #expect(try store.fetch(Movie.self).map(\.streamId) == [1])
        let series = try #require(store.fetch(Series.self).first)
        #expect(series.seriesId == 2)
        #expect(series.id.hasPrefix(StalkerVODSeries.idPrefix(playlistId: store.playlistId)))
        let standIn = try #require(store.categories(.series).first)
        #expect(standIn.name == "Mixed")
        #expect(series.categoryId == standIn.id)
    }

    @Test func `a series stored as a movie moves over`() async throws {
        let store = try makeStore(vodCategories: [("9", "Mixed")])
        let context = ModelContext(store.container)
        for id in [2, 3] {
            context.insert(Movie(id: "\(store.playlistId.uuidString)-movie-\(id)", streamId: id, name: "Title \(id)"))
        }
        try context.save()

        try await upsert([(show("2"), "9")], in: store)

        #expect(try store.fetch(Movie.self).map(\.streamId) == [3])
        #expect(try store.fetch(Series.self).map(\.seriesId) == [2])
    }

    @Test func `a stand-in keeps the restriction and visibility of its source`() async throws {
        let store = try makeStore(vodCategories: [("9", "Mixed")]) {
            $0.isRestricted = true
            $0.isHidden = true
        }
        try await upsert([(show("2"), "9")], in: store)

        let standIn = try #require(store.categories(.series).first)
        #expect(standIn.isRestricted)
        #expect(standIn.isHidden)
    }

    @Test func `a hidden series tab writes no series`() async throws {
        let store = try makeStore(vodCategories: [("9", "Mixed")])
        try await upsert([(movie("1"), "9"), (show("2"), "9")], in: store, skip: SyncSkipSet(kinds: [.series]))
        #expect(try store.fetch(Movie.self).count == 1)
        #expect(try store.fetch(Series.self).isEmpty)
        #expect(try store.categories(.series).isEmpty)
    }

    @Test func `search returns movies and series apart`() async throws {
        let store = try makeStore(vodCategories: [("*", "All")])
        let items = try [show("2"), movie("1"), show("2")]
        let hits = await store.manager.upsertStalkerVODSearchHits(items, playlistId: store.playlistId)
        #expect(hits.movies == ["\(store.playlistId.uuidString)-movie-1"])
        #expect(hits.series == ["\(StalkerVODSeries.idPrefix(playlistId: store.playlistId))2"])
        #expect(try store.fetch(Series.self).map(\.id) == hits.series)
    }

    // MARK: - Categories

    private func settle(_ items: [(item: StalkerVODItem, categoryId: String)], in store: Store) async {
        var contents = StalkerVODSeries.CategoryContents()
        contents.add(items)
        await store.manager.settleStalkerVODCategories(contents, playlistId: store.playlistId)
    }

    @Test func `only a category without movies leaves the Movies tab`() async throws {
        let store = try makeStore(vodCategories: [("1", "A"), ("2", "B"), ("3", "C"), ("4", "D")])
        let items = try [(show("10"), "1"), (show("20"), "2"), (movie("21"), "2"), (movie("30"), "3")]
        await upsert(items, in: store)
        await settle(items, in: store)

        let shown = try ModelContext(store.container).fetch(
            FetchDescriptor<Lume.Category>(predicate: Lume.Category.shownInMovies)
        )
        // "4" is not known yet, so it stays.
        #expect(Set(shown.map(\.apiId)) == ["2", "3", "4"])
        #expect(try Set(store.categories(.series).map(\.apiId)) == ["vod-1", "vod-2"])
    }

    @Test func `only an unopened Stalker category awaits its import`() {
        let playlist = Playlist(name: "Portal", serverURL: "http://portal.example.com", username: "", password: "")
        let category = Lume.Category(apiId: "1", name: "A", parentId: 0, type: .vod, playlist: playlist)
        #expect(!category.awaitsStalkerImport)
        playlist.sourceType = .stalker
        #expect(category.awaitsStalkerImport)
        category.contentImportedAt = Date()
        #expect(!category.awaitsStalkerImport)
    }

    @Test(arguments: [("ENGLISH | TV SERIES", true), ("Séries FR", true), ("Dizi", true), ("TV Shows", true),
                      ("Action", false), ("Showtime Movies", false), ("Stage Shows", false), ("Miniseriesque", false)])
    func `a category name can suggest series`(name: String, expected: Bool) {
        #expect(StalkerVODSeries.nameSuggestsSeries(name) == expected)
    }

    @Test func `without a series section the name decides until the content is known`() async throws {
        let entries = [(id: "1", name: "TV Series"), (id: "2", name: "Action")]
        let store = try makeStore(vodCategories: entries)
        try await store.manager.syncStalkerSeriesStandIns(
            vodCategories: portalCategories(entries), seriesCategories: [], playlistId: store.playlistId
        )
        #expect(try store.categories(.series).map(\.apiId) == ["vod-1"])
        #expect(try store.categories(.vod).first { $0.apiId == "1" }?.holdsOnlySeries == true)
        #expect(try store.categories(.vod).first { $0.apiId == "2" }?.holdsOnlySeries == nil)
    }

    @Test func `a wrong guess is taken back`() async throws {
        let entries = [(id: "1", name: "World Series")]
        let store = try makeStore(vodCategories: entries)
        let categories = try portalCategories(entries)
        await store.manager.syncStalkerSeriesStandIns(
            vodCategories: categories, seriesCategories: [], playlistId: store.playlistId
        )
        let items = try [(item: movie("5"), categoryId: "1")]
        await upsert(items, in: store)
        await settle(items, in: store)
        #expect(try store.categories(.vod).first?.holdsOnlySeries == false)

        await store.manager.syncStalkerSeriesStandIns(
            vodCategories: categories, seriesCategories: [], playlistId: store.playlistId
        )
        #expect(try store.categories(.series).isEmpty)
        #expect(try store.categories(.vod).first?.holdsOnlySeries == false)
    }

    @Test func `a portal with a series section gets no guesses`() async throws {
        let entries = [(id: "1", name: "TV Series")]
        let store = try makeStore(vodCategories: entries)
        try await store.manager.syncStalkerSeriesStandIns(
            vodCategories: portalCategories(entries), seriesCategories: portalCategories([("1", "Drama")]),
            playlistId: store.playlistId
        )
        #expect(try store.categories(.series).isEmpty)
        #expect(try store.categories(.vod).first?.holdsOnlySeries == nil)
    }

    @Test func `a stand-in goes when its source does`() async throws {
        let store = try makeStore(vodCategories: [("1", "A"), ("2", "B")])
        try await upsert([(show("10"), "1"), (show("20"), "2")], in: store)
        let context = ModelContext(store.container)
        for category in try context.fetch(FetchDescriptor<Lume.Category>()) where category.apiId == "1" {
            context.delete(category)
        }
        try context.save()

        try await store.manager.syncStalkerSeriesStandIns(
            vodCategories: portalCategories([("2", "B")]), seriesCategories: [], playlistId: store.playlistId
        )
        #expect(try store.categories(.series).map(\.apiId) == ["vod-2"])
    }

    @Test func `a hidden category is walked while its stand-in is visible`() async throws {
        let store = try makeStore(vodCategories: [("1", "A"), ("2", "B")])
        try await upsert([(show("10"), "1")], in: store)
        let prefix = "\(store.playlistId.uuidString)-vod-"
        let categories = try portalCategories([("1", "A"), ("2", "B")])
        let walked = await store.manager.stalkerVODCategoriesToWalk(
            categories, playlistId: store.playlistId, skip: SyncSkipSet(categoryIDs: [prefix + "1", prefix + "2"])
        )
        #expect(walked.map(\.id) == ["1"])
    }

    @Test func `a series sweep spares exempt rows`() async throws {
        let store = try makeStore(vodCategories: [("1", "A")])
        try await upsert([(show("10"), "1")], in: store)
        let context = ModelContext(store.container)
        context.insert(Series(id: "\(store.playlistId.uuidString)-series-10", seriesId: 10, name: "Dropped"))
        try context.save()

        let vodPrefix = StalkerVODSeries.idPrefix(playlistId: store.playlistId)
        await store.manager.pruneStaleSeries(
            playlistId: store.playlistId, seenIds: ["other"], isExempt: { $0.hasPrefix(vodPrefix) }
        )
        #expect(try store.fetch(Series.self).map(\.id) == [vodPrefix + "10"])
    }
}

private extension ContentSyncManager {
    /// An actor method can't take a caller's `inout` set across the hop.
    func upsertStalkerVODForTest(
        _ items: [(item: StalkerVODItem, categoryId: String)], playlistId: UUID, skip: SyncSkipSet
    ) -> Set<String> {
        var seen = Set<String>()
        _ = upsertStalkerVOD(items, playlistId: playlistId, skip: skip, seenIds: &seen)
        return seen
    }
}
