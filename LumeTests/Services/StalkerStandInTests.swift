//
//  StalkerStandInTests.swift
//  LumeTests
//
//  What a stand-in category and its series take over from the `vod` category
//  and the movie rows they replace: the lock, other profiles' hidden state,
//  favorites, and where a category shows when its content is known, unknown or
//  its tab is hidden.
//

import Foundation
@testable import Lume
import SwiftData
import Testing

@MainActor
struct StalkerStandInTests {
    private typealias Items = [(item: StalkerVODItem, categoryId: String)]

    // MARK: - Fixtures

    private let container: ModelContainer
    private let context: ModelContext
    private let manager: ContentSyncManager
    private let playlist: Playlist

    init() throws {
        container = try makeTestContainer()
        context = ModelContext(container)
        manager = ContentSyncManager(modelContainer: container)
        playlist = Playlist(name: "Portal", serverURL: "http://portal.example.com", username: "", password: "")
        playlist.sourceType = .stalker
        context.insert(playlist)
        try context.save()
    }

    @discardableResult
    private func addSource(_ apiId: String, name: String, configure: (Lume.Category) -> Void = { _ in }) throws -> Lume.Category {
        let category = Lume.Category(apiId: apiId, name: name, parentId: 0, type: .vod, playlist: playlist)
        configure(category)
        context.insert(category)
        try context.save()
        return category
    }

    private func category(_ type: CategoryType, _ apiId: String) throws -> Lume.Category? {
        let id = "\(playlist.id.uuidString)-\(type.rawValue)-\(apiId)"
        return try ModelContext(container).fetch(
            FetchDescriptor<Lume.Category>(predicate: #Predicate { $0.id == id })
        ).first
    }

    private func title(_ id: String, series: Bool) throws -> StalkerVODItem {
        let json = #"{"id":"\#(id)","name":"Title \#(id)","is_series":\#(series),"cmd":"/media/\#(id).mpg"}"#
        return try JSONDecoder().decode(StalkerVODItem.self, from: Data(json.utf8))
    }

    private func portal(_ entries: [(id: String, name: String)]) throws -> [StalkerCategory] {
        let json = entries.map { #"{"id":"\#($0.id)","title":"\#($0.name)"}"# }.joined(separator: ",")
        return try JSONDecoder().decode([StalkerCategory].self, from: Data("[\(json)]".utf8))
    }

    private func settle(_ items: Items, skip: SyncSkipSet = .none, hidesSeriesTab: Bool = false) async {
        var contents = StalkerVODSeries.CategoryContents()
        contents.add(items)
        await manager.settleStalkerVODCategories(
            contents, playlistId: playlist.id, skip: skip, hidesSeriesTab: hidesSeriesTab
        )
    }

    private func upsert(
        _ items: Items, skip: SyncSkipSet = .none, profiles: ProfileHiddenStateSource? = nil
    ) async -> Set<String> {
        await manager.upsertForStandInTest(items, playlistId: playlist.id, skip: skip, profiles: profiles)
    }

    private func syncStandIns(_ entries: [(id: String, name: String)], skip: SyncSkipSet = .none) async throws {
        try await manager.syncStalkerSeriesStandIns(
            vodCategories: portal(entries), seriesCategories: [], playlistId: playlist.id, skip: skip
        )
    }

    // MARK: - Name guess

    @Test func `an opened category is not moved by its name`() async throws {
        try addSource("1", name: "Movie Series") { $0.contentImportedAt = Date() }
        try await syncStandIns([("1", "Movie Series")])
        #expect(try category(.vod, "1")?.holdsOnlySeries == nil)
        #expect(try category(.series, "vod-1") == nil)
    }

    @Test func `a category with stored movies is not moved by its name`() async throws {
        let source = try addSource("1", name: "Movie Series")
        let movie = Movie(id: "\(playlist.id.uuidString)-movie-5", streamId: 5, name: "Title 5")
        movie.categoryId = source.id
        context.insert(movie)
        try context.save()
        try await syncStandIns([("1", "Movie Series")])
        #expect(try category(.vod, "1")?.holdsOnlySeries == nil)
    }

    @Test func `a hidden Series tab keeps every category in Movies`() async throws {
        try addSource("1", name: "World Series")
        try await syncStandIns([("1", "World Series")])
        #expect(try category(.vod, "1")?.holdsOnlySeries == true)

        let skip = SyncSkipSet(kinds: [.series])
        try await syncStandIns([("1", "World Series")], skip: skip)
        #expect(try category(.vod, "1")?.holdsOnlySeries == nil)

        let items: Items = try [(title("2", series: true), "1")]
        await settle(items, hidesSeriesTab: true)
        #expect(try category(.vod, "1")?.holdsOnlySeries == nil)
    }

    @Test func `series a full download left out still load when opened`() async throws {
        try addSource("1", name: "Mixed") { $0.contentImportedAt = Date() }
        try addSource("2", name: "Films") { $0.contentImportedAt = Date() }
        let items: Items = try [
            (title("5", series: false), "1"), (title("6", series: true), "1"), (title("7", series: false), "2")
        ]
        await settle(items, skip: SyncSkipSet(kinds: [.series]))
        #expect(try category(.vod, "1")?.contentImportedAt == nil)
        #expect(try category(.vod, "1")?.holdsOnlySeries == false)
        #expect(try category(.vod, "2")?.contentImportedAt != nil)
    }

    // MARK: - Lock

    @Test func `a category and its stand-in share the lock`() async throws {
        let source = try addSource("9", name: "Mixed")
        _ = try await upsert([(title("2", series: true), "9")])

        source.toggleRestricted(in: context)
        try context.save()
        #expect(try category(.series, "vod-9")?.isRestricted == true)

        let standInId = try #require(try category(.series, "vod-9")).id
        let standIn = try #require(context.fetch(
            FetchDescriptor<Lume.Category>(predicate: #Predicate { $0.id == standInId })
        ).first)
        standIn.toggleRestricted(in: context)
        try context.save()
        #expect(try category(.vod, "9")?.isRestricted == false)
    }

    @Test func `a sync locks the stand-in of a locked category`() async throws {
        let source = try addSource("9", name: "Mixed")
        _ = try await upsert([(title("2", series: true), "9")])
        source.isRestricted = true
        try context.save()
        try await syncStandIns([("9", "Mixed")])
        #expect(try category(.series, "vod-9")?.isRestricted == true)
    }

    // MARK: - Lifetime

    @Test func `a stand-in stays when another category takes its series`() async throws {
        try addSource("9", name: "Mixed")
        try addSource("*", name: "All")
        let own: Items = try [(title("1", series: false), "9"), (title("2", series: true), "9")]
        _ = await upsert(own)
        await settle(own)
        let all: Items = own.map { ($0.item, "*") }
        _ = await upsert(all)
        await settle(all)

        try await syncStandIns([("*", "All"), ("9", "Mixed")])
        #expect(try category(.series, "vod-9") != nil)
    }

    // MARK: - Full download

    @Test func `a hidden Movies tab still walks a list that holds series`() async throws {
        let skip = SyncSkipSet(kinds: [.vod])
        let id = playlist.id
        #expect(await manager.walksStalkerVOD(seriesCategories: [], playlistId: id, skip: skip))
        let section = try portal([("1", "Drama")])
        #expect(await !manager.walksStalkerVOD(seriesCategories: section, playlistId: id, skip: skip))
        #expect(await !manager.walksStalkerVOD(seriesCategories: [], playlistId: id, skip: SyncSkipSet(kinds: [.vod, .series])))

        try addSource("9", name: "Mixed")
        _ = try await upsert([(title("1", series: false), "9"), (title("2", series: true), "9")], skip: skip)
        #expect(try ModelContext(container).fetch(FetchDescriptor<Movie>()).isEmpty)
        #expect(try ModelContext(container).fetch(FetchDescriptor<Series>()).map(\.seriesId) == [2])
        #expect(await manager.walksStalkerVOD(seriesCategories: section, playlistId: id, skip: skip))
    }

    // MARK: - Rows stored as movies

    @Test func `favorites move from the movie row to the series`() async throws {
        try addSource("9", name: "Mixed")
        let listed = Date(timeIntervalSince1970: 1_790_000_000)
        let movie = Movie(id: "\(playlist.id.uuidString)-movie-2", streamId: 2, name: "Title 2")
        movie.isFavorite = true
        movie.favoriteOrder = 4
        movie.addedToWatchlistDate = listed
        movie.recommendationVoteRaw = 1
        context.insert(movie)
        try context.save()

        _ = try await upsert([(title("2", series: true), "9")])

        let fresh = ModelContext(container)
        #expect(try fresh.fetch(FetchDescriptor<Movie>()).isEmpty)
        let series = try #require(fresh.fetch(FetchDescriptor<Series>()).first)
        #expect(series.isFavorite)
        #expect(series.favoriteOrder == 4)
        #expect(series.addedToWatchlistDate == listed)
        #expect(series.recommendationVoteRaw == 1)
    }

    @Test func `a series that isn't written keeps its movie row through the sweep`() async throws {
        try addSource("9", name: "Mixed")
        let seen = try await upsert([(title("2", series: true), "9")], skip: SyncSkipSet(kinds: [.series]))
        #expect(seen.contains("\(playlist.id.uuidString)-movie-2"))
    }

    // MARK: - Other profiles

    @Test func `other profiles keep what they hid and favorited`() async throws {
        let mirror = try makeICloudMirrorTestContainer()
        let active = UUID()
        let other = UUID()
        let profiles = ProfileHiddenStateSource(mirrorContainer: mirror, activeProfileID: active)
        let source = try addSource("9", name: "Mixed")
        let movieId = "\(playlist.id.uuidString)-movie-2"
        context.insert(Movie(id: movieId, streamId: 2, name: "Title 2"))
        try context.save()
        let writer = ModelContext(mirror)
        writer.insert(UserContentState(contentId: source.id, kind: .category, profileID: other, isHidden: true))
        writer.insert(UserContentState(contentId: source.id, kind: .category, profileID: active, isHidden: true))
        writer.insert(UserContentState(contentId: movieId, kind: .movie, profileID: other, isFavorite: true))
        try writer.save()

        _ = try await upsert([(title("2", series: true), "9")], profiles: profiles)

        let prefix = StalkerVODSeries.idPrefix(playlistId: playlist.id)
        let records = try ModelContext(mirror).fetch(FetchDescriptor<UserContentState>())
            .filter { $0.contentId.hasPrefix(prefix) }
        #expect(records.count == 2)
        #expect(records.allSatisfy { $0.profileID == other })
        #expect(records.first { $0.contentId == prefix + "9" }?.isHidden == true)
        #expect(records.first { $0.contentId == prefix + "2" }?.isFavorite == true)
        #expect(try category(.series, "vod-9")?.isHidden == false)
    }

    // MARK: - Episodes

    @Test func `a refetch gives stored episodes their number`() throws {
        let series = Series(id: "show", seriesId: 1, name: "Show")
        context.insert(series)
        let row = try JSONDecoder().decode(StalkerVODItem.self, from: Data(
            #"{"id":"501","name":"Season 2","is_season":true,"season_number":2,"series":[1,2],"cmd":"/media/s2.mpg"}"#.utf8
        ))
        let stored = Episode(
            id: "show-episode-501-2", episodeId: "501-2", title: "Season 2", containerExtension: "mpegts",
            seasonNum: 1, episodeNum: 2, directSource: "/media/s2.mpg"
        )
        stored.watchProgress = 60
        context.insert(stored)
        series.episodes.append(stored)
        try context.save()

        series.insertEpisodes(ContentSyncManager.stalkerEpisodes(from: [row], seriesElementId: "show"), into: context)

        #expect(series.episodes.count == 2)
        let link = try #require(stored.directSource.flatMap(URL.init(string:)).flatMap(StalkerLink.decode))
        #expect(link.series == 2)
        #expect(stored.seasonNum == 2)
        #expect(stored.watchProgress == 60)
    }
}

private extension ContentSyncManager {
    /// An actor method can't take a caller's `inout` set across the hop.
    func upsertForStandInTest(
        _ items: [(item: StalkerVODItem, categoryId: String)],
        playlistId: UUID,
        skip: SyncSkipSet,
        profiles: ProfileHiddenStateSource?
    ) -> Set<String> {
        var seen = Set<String>()
        _ = upsertStalkerVOD(items, playlistId: playlistId, skip: skip, profiles: profiles, seenIds: &seen)
        return seen
    }
}
