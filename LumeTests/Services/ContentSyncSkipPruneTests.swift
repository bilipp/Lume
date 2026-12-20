//
//  ContentSyncSkipPruneTests.swift
//  LumeTests
//
//  Rows of hidden categories and hidden tabs are frozen: the sweeps keep them
//  and the coverage gate leaves them out, so its bounded tolerance for thin
//  payloads can never delete them. Its own suite so `ContentSyncPruneTests`
//  stays inside SwiftLint's type-body limit.
//

import Foundation
@testable import Lume
import SwiftData
import Testing

struct ContentSyncSkipPruneTests {
    private let categoryCount = 10
    private let moviesPerCategory = 300

    // MARK: - Fixtures

    private func movieId(_ streamId: Int, playlistId: UUID) -> String {
        "\(playlistId.uuidString)-movie-\(streamId)"
    }

    private func categoryId(_ apiId: Int, playlistId: UUID) -> String {
        "\(playlistId.uuidString)-\(CategoryType.vod.rawValue)-\(apiId)"
    }

    /// `moviesPerCategory` movies in each of `categoryCount` categories; stream
    /// id `n` sits in category `n / moviesPerCategory`.
    private func insertCatalog(playlistId: UUID, container: ModelContainer) throws {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        for streamId in 0 ..< categoryCount * moviesPerCategory {
            context.insert(Movie(
                id: movieId(streamId, playlistId: playlistId),
                streamId: streamId,
                name: "Movie \(streamId)",
                categoryId: categoryId(streamId / moviesPerCategory, playlistId: playlistId)
            ))
        }
        try context.save()
    }

    private func storedMovieIds(_ container: ModelContainer) throws -> Set<String> {
        try Set(ModelContext(container).fetch(FetchDescriptor<Movie>()).map(\.id))
    }

    /// Mirrors what `importMovies` hands the sweep for a payload of `streamIds`.
    private func seenRows(_ streamIds: [Int], skip: SyncSkipSet, playlistId: UUID) -> XtreamSeenRows {
        let prefix = "\(playlistId.uuidString)-\(CategoryType.vod.rawValue)-"
        var seen = XtreamSeenRows(capacity: streamIds.count, skip: skip, categoryPrefix: prefix)
        for streamId in streamIds {
            _ = seen.admit(movieId(streamId, playlistId: playlistId), categoryId: "\(streamId / moviesPerCategory)")
        }
        return seen
    }

    private func prune(_ seen: XtreamSeenRows, count: Int, playlistId: UUID, manager: ContentSyncManager) async {
        await manager.pruneMovies(
            playlistId: playlistId, seenIds: seen.ids, fetchedCount: count, frozen: seen.frozen(.vod, playlistId: playlistId)
        )
    }

    // MARK: - Hidden categories

    @Test func `hiding most categories deletes nothing across consecutive syncs`() async throws {
        let container = try makeTestContainer()
        let playlistId = UUID()
        defer { SweepSkipDefaults.removeAll(playlistId: playlistId) }
        try insertCatalog(playlistId: playlistId, container: container)
        let skip = SyncSkipSet(categoryIDs: Set((1 ..< categoryCount).map { categoryId($0, playlistId: playlistId) }))

        // The hidden categories' titles have left the payload too: measured
        // against every stored row it covers under the gate's floor, which
        // after the tolerated refusals would sweep the whole hidden catalog.
        let payload = Array(0 ..< moviesPerCategory)
        let manager = ContentSyncManager(modelContainer: container)
        for _ in 0 ..< 4 {
            await prune(seenRows(payload, skip: skip, playlistId: playlistId), count: payload.count, playlistId: playlistId, manager: manager)
            #expect(try storedMovieIds(container).count == categoryCount * moviesPerCategory)
        }
        #expect(!SweepSkipDefaults.hasAny(playlistId: playlistId))
    }

    @Test func `a title removed from a visible category is still pruned`() async throws {
        let container = try makeTestContainer()
        let playlistId = UUID()
        defer { SweepSkipDefaults.removeAll(playlistId: playlistId) }
        try insertCatalog(playlistId: playlistId, container: container)
        let skip = SyncSkipSet(categoryIDs: Set((1 ..< categoryCount).map { categoryId($0, playlistId: playlistId) }))

        let dropped = Set(0 ..< 50)
        let visible = (0 ..< moviesPerCategory).filter { !dropped.contains($0) }
        let manager = ContentSyncManager(modelContainer: container)

        // Whether the hidden titles are still listed or not, only the visible
        // category's dropped ones go.
        let withHidden = visible + Array(moviesPerCategory ..< categoryCount * moviesPerCategory)
        await prune(seenRows(withHidden, skip: skip, playlistId: playlistId), count: withHidden.count, playlistId: playlistId, manager: manager)
        let expected = categoryCount * moviesPerCategory - dropped.count
        #expect(try storedMovieIds(container).count == expected)

        await prune(seenRows(visible, skip: skip, playlistId: playlistId), count: visible.count, playlistId: playlistId, manager: manager)
        let remaining = try storedMovieIds(container)
        #expect(remaining.count == expected)
        #expect(dropped.allSatisfy { !remaining.contains(movieId($0, playlistId: playlistId)) })
    }

    @Test func `a repeated hidden title does not thin the gate's seen count`() {
        let playlistId = UUID()
        let skip = SyncSkipSet(categoryIDs: [categoryId(1, playlistId: playlistId)])
        let seen = seenRows([0, moviesPerCategory, moviesPerCategory, moviesPerCategory + 1], skip: skip, playlistId: playlistId)
        #expect(seen.ids.count == 3)
        #expect(seen.frozen(.vod, playlistId: playlistId).seenCount == 2)
    }

    // MARK: - Through a sync

    private func makeManager(_ container: ModelContainer) -> ContentSyncManager {
        ContentSyncManager(
            modelContainer: container,
            xtreamClient: XtreamClient(
                configuration: XtreamClient.Configuration(serverURL: "", username: "", password: ""),
                urlSession: StubURLProtocol.makeSession()
            )
        )
    }

    private func requestedActions(host: String) -> [String] {
        StubURLProtocol.requests(host: host).compactMap { request in
            request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems }?
                .first { $0.name == "action" }?.value
        }
    }

    /// Serves one movie category list and whatever `movies` currently holds.
    private final nonisolated class MoviePayload: @unchecked Sendable {
        var movies = "[]"
    }

    private func registerProvider(host: String, payload: MoviePayload) {
        StubURLProtocol.register(host: host) { request in
            let query = request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems } ?? []
            switch query.first(where: { $0.name == "action" })?.value {
            case nil:
                return .init(body: #"{"user_info":{"username":"u","status":"Active"},"server_info":{}}"#)
            case "get_vod_categories":
                return .init(body: #"[{"category_id":"1","category_name":"Drama","parent_id":0},{"category_id":"2","category_name":"Comedy","parent_id":0}]"#)
            case "get_vod_streams":
                return .init(body: payload.movies)
            default:
                return .init(body: "[]")
            }
        }
    }

    @Test func `a hidden tab keeps every row and its user state across syncs`() async throws {
        let container = try makeTestContainer()
        let host = "xtream-frozen-tab-\(UUID().uuidString.lowercased()).test"
        let payload = MoviePayload()
        registerProvider(host: host, payload: payload)

        let context = ModelContext(container)
        let playlist = Playlist(name: "Frozen Tab", serverURL: "http://\(host)", username: "u", password: "p")
        playlist.hiddenTabs = [.movies]
        context.insert(playlist)
        let playlistId = playlist.id
        for streamId in 0 ..< 5 {
            let movie = Movie(id: movieId(streamId, playlistId: playlistId), streamId: streamId, name: "Movie \(streamId)")
            movie.categoryId = categoryId(1, playlistId: playlistId)
            movie.isFavorite = streamId == 0
            movie.watchProgress = streamId == 1 ? 0.5 : 0
            context.insert(movie)
        }
        try context.save()
        defer {
            XtreamDigestStore.removeAll(playlistId: playlistId)
            SweepSkipDefaults.removeAll(playlistId: playlistId)
            SyncPartialFailureStore.clear(playlistId: playlistId)
        }

        let manager = makeManager(container)
        for _ in 0 ..< 2 {
            try await manager.syncPlaylist(playlist, progress: nil)
        }

        let movies = try ModelContext(container).fetch(FetchDescriptor<Movie>())
        #expect(movies.count == 5)
        #expect(movies.first { $0.streamId == 0 }?.isFavorite == true)
        #expect(movies.first { $0.streamId == 1 }?.watchProgress == 0.5)
        #expect(!requestedActions(host: host).contains("get_vod_streams"))
    }

    @Test func `a hidden category's rows keep favorites and downloads untouched`() async throws {
        let container = try makeTestContainer()
        let host = "xtream-frozen-category-\(UUID().uuidString.lowercased()).test"
        let payload = MoviePayload()
        registerProvider(host: host, payload: payload)

        let context = ModelContext(container)
        let playlist = Playlist(name: "Frozen Category", serverURL: "http://\(host)", username: "u", password: "p")
        context.insert(playlist)
        let hidden = Category(apiId: "2", name: "Comedy", parentId: 0, type: .vod, playlist: playlist)
        hidden.isHidden = true
        context.insert(hidden)
        let playlistId = playlist.id
        let kept = Movie(id: movieId(7, playlistId: playlistId), streamId: 7, name: "Stored Title", categoryId: hidden.id)
        kept.isFavorite = true
        kept.localFileURL = "frozen-download.mkv"
        context.insert(kept)
        try context.save()
        defer {
            XtreamDigestStore.removeAll(playlistId: playlistId)
            SweepSkipDefaults.removeAll(playlistId: playlistId)
            SyncPartialFailureStore.clear(playlistId: playlistId)
        }

        let manager = makeManager(container)
        // First the provider renames the hidden title, then drops it.
        payload.movies = #"[{"stream_id":1,"name":"Visible","category_id":"1"},{"stream_id":7,"name":"Renamed","category_id":"2"}]"#
        try await manager.syncPlaylist(playlist, progress: nil)
        payload.movies = #"[{"stream_id":1,"name":"Visible","category_id":"1"},{"stream_id":2,"name":"Also Visible","category_id":"1"}]"#
        try await manager.syncPlaylist(playlist, progress: nil)

        let movies = try ModelContext(container).fetch(FetchDescriptor<Movie>())
        #expect(Set(movies.map(\.name)) == ["Visible", "Also Visible", "Stored Title"])
        let frozen = try #require(movies.first { $0.streamId == 7 })
        #expect(frozen.isFavorite)
        #expect(frozen.localFileURL == "frozen-download.mkv")
        #expect(frozen.categoryId == hidden.id)
    }
}
