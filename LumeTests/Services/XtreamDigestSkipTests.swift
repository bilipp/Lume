//
//  XtreamDigestSkipTests.swift
//  LumeTests
//
//  A scheduled Xtream sync skips a bulk phase whose payload is byte-identical
//  to the one it last imported — and never when the rows that import left
//  behind are gone, or when the user asked for a full sync.
//

import Foundation
@testable import Lume
import SwiftData
import Testing

struct XtreamDigestSkipTests {
    private struct World {
        let container: ModelContainer
        let manager: ContentSyncManager
        let playlist: Playlist
        let playlistId: UUID
        let host: String
    }

    private func makeWorld() throws -> World {
        let container = try makeTestContainer()
        let host = "xtream-digest-\(UUID().uuidString.lowercased()).test"
        let client = XtreamClient(
            configuration: XtreamClient.Configuration(serverURL: "", username: "", password: ""),
            urlSession: StubURLProtocol.makeSession()
        )
        let context = ModelContext(container)
        let playlist = Playlist(name: "Digest", serverURL: "http://\(host)", username: "u", password: "p")
        context.insert(playlist)
        try context.save()
        return World(
            container: container,
            manager: ContentSyncManager(modelContainer: container, xtreamClient: client),
            playlist: playlist,
            playlistId: playlist.id,
            host: host
        )
    }

    private func serveMovies(_ names: [String], in world: World) {
        let rows = names.enumerated().map { index, name in
            "{\"stream_id\":\(index + 1),\"name\":\"\(name)\",\"category_id\":\"1\"}"
        }
        StubURLProtocol.register(
            host: world.host,
            query: ("action", "get_vod_streams"),
            response: .init(body: "[" + rows.joined(separator: ",") + "]")
        )
    }

    private func movieNames(_ world: World) throws -> [String] {
        try ModelContext(world.container).fetch(
            FetchDescriptor<Movie>(sortBy: [SortDescriptor(\.streamId)])
        ).map(\.name)
    }

    /// Stamps a local edit an import would overwrite, so a test can tell a
    /// skipped phase from one that re-imported the same payload.
    private func renameFirstMovie(_ world: World) throws {
        let context = ModelContext(world.container)
        let movie = try #require(try context.fetch(FetchDescriptor<Movie>(sortBy: [SortDescriptor(\.streamId)])).first)
        movie.name = "Edited"
        try context.save()
    }

    @Test func `an unchanged payload skips the import`() async throws {
        let world = try makeWorld()
        defer { XtreamDigestStore.removeAll(playlistId: world.playlistId) }
        serveMovies(["Alpha", "Bravo"], in: world)

        try await world.manager.syncMovies(for: world.playlist, playlistId: world.playlistId, reuseUnchanged: true)
        try renameFirstMovie(world)
        try await world.manager.syncMovies(for: world.playlist, playlistId: world.playlistId, reuseUnchanged: true)

        #expect(try movieNames(world) == ["Edited", "Bravo"])
    }

    @Test func `a changed payload imports`() async throws {
        let world = try makeWorld()
        defer { XtreamDigestStore.removeAll(playlistId: world.playlistId) }
        serveMovies(["Alpha", "Bravo"], in: world)
        try await world.manager.syncMovies(for: world.playlist, playlistId: world.playlistId, reuseUnchanged: true)

        serveMovies(["Alpha", "Bravo", "Charlie"], in: world)
        try await world.manager.syncMovies(for: world.playlist, playlistId: world.playlistId, reuseUnchanged: true)

        #expect(try movieNames(world) == ["Alpha", "Bravo", "Charlie"])
    }

    @Test func `a full sync imports an unchanged payload`() async throws {
        let world = try makeWorld()
        defer { XtreamDigestStore.removeAll(playlistId: world.playlistId) }
        serveMovies(["Alpha", "Bravo"], in: world)
        try await world.manager.syncMovies(for: world.playlist, playlistId: world.playlistId, reuseUnchanged: true)

        try renameFirstMovie(world)
        try await world.manager.syncMovies(for: world.playlist, playlistId: world.playlistId, reuseUnchanged: false)

        #expect(try movieNames(world) == ["Alpha", "Bravo"])
    }

    @Test func `missing rows make the digest untrusted`() async throws {
        let world = try makeWorld()
        defer { XtreamDigestStore.removeAll(playlistId: world.playlistId) }
        serveMovies(["Alpha", "Bravo"], in: world)
        try await world.manager.syncMovies(for: world.playlist, playlistId: world.playlistId, reuseUnchanged: true)

        // The store lost a row the last import wrote; the bytes still match.
        let context = ModelContext(world.container)
        let first = try #require(try context.fetch(FetchDescriptor<Movie>(sortBy: [SortDescriptor(\.streamId)])).first)
        context.delete(first)
        try context.save()

        try await world.manager.syncMovies(for: world.playlist, playlistId: world.playlistId, reuseUnchanged: true)

        #expect(try movieNames(world) == ["Alpha", "Bravo"])
    }

    // MARK: - Skip set

    /// Alpha in category 1, Bravo in category 2.
    private func serveTwoCategories(in world: World) {
        StubURLProtocol.register(
            host: world.host,
            query: ("action", "get_vod_streams"),
            response: .init(body: """
            [{"stream_id":1,"name":"Alpha","category_id":"1"},{"stream_id":2,"name":"Bravo","category_id":"2"}]
            """)
        )
    }

    private func skippingSecondCategory(_ world: World) -> SyncSkipSet {
        SyncSkipSet(categoryIDs: ["\(world.playlistId.uuidString)-\(CategoryType.vod.rawValue)-2"])
    }

    private func syncMovies(_ world: World, skip: SyncSkipSet) async throws {
        try await world.manager.syncMovies(
            for: world.playlist, playlistId: world.playlistId, reuseUnchanged: true, skip: skip
        )
    }

    @Test func `the same skip set reuses an unchanged payload`() async throws {
        let world = try makeWorld()
        defer { XtreamDigestStore.removeAll(playlistId: world.playlistId) }
        serveTwoCategories(in: world)
        let skip = skippingSecondCategory(world)

        try await syncMovies(world, skip: skip)
        #expect(try movieNames(world) == ["Alpha"])
        try renameFirstMovie(world)
        try await syncMovies(world, skip: skip)

        #expect(try movieNames(world) == ["Edited"])
    }

    @Test func `a changed skip set re-imports an unchanged payload`() async throws {
        let world = try makeWorld()
        defer { XtreamDigestStore.removeAll(playlistId: world.playlistId) }
        serveTwoCategories(in: world)

        try await syncMovies(world, skip: skippingSecondCategory(world))
        try renameFirstMovie(world)
        try await syncMovies(world, skip: .none)

        #expect(try movieNames(world) == ["Alpha", "Bravo"])
    }

    @Test func `a digest written without skips is untrusted once categories are skipped`() async throws {
        let world = try makeWorld()
        defer { XtreamDigestStore.removeAll(playlistId: world.playlistId) }
        serveTwoCategories(in: world)
        let skip = skippingSecondCategory(world)

        try await syncMovies(world, skip: .none)
        try renameFirstMovie(world)
        try await syncMovies(world, skip: skip)

        // Alpha re-imported; Bravo, now in a skipped category, is kept as stored.
        #expect(try movieNames(world) == ["Alpha", "Bravo"])
        let entry = XtreamDigestStore.entry(playlistId: world.playlistId, endpoint: .movies)
        #expect(entry.flatMap { skip.payloadDigest(inCombined: $0.digest) } != nil)
    }

    // MARK: - Shown again, through a sync

    /// A provider whose live list is News (Channel One) and Sport (Channel
    /// Two), and whose movie list is `movies` (stream ids from 7) in one
    /// category. Registering again replaces the previous answers.
    private func serveWholeProvider(host: String, movies: [String] = ["Alpha"]) {
        let movieRows = movies.enumerated().map { index, name in
            "{\"stream_id\":\(index + 7),\"name\":\"\(name)\",\"category_id\":\"5\"}"
        }
        let movieList = "[" + movieRows.joined(separator: ",") + "]"
        StubURLProtocol.register(host: host) { request in
            let query = request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems } ?? []
            switch query.first(where: { $0.name == "action" })?.value {
            case nil:
                return .init(body: #"{"user_info":{"username":"u","status":"Active"},"server_info":{}}"#)
            case "get_live_categories":
                return .init(body: #"[{"category_id":"1","category_name":"News","parent_id":0},{"category_id":"2","category_name":"Sport","parent_id":0}]"#)
            case "get_live_streams":
                return .init(body: #"[{"stream_id":1,"name":"Channel One","category_id":"1"},{"stream_id":2,"name":"Channel Two","category_id":"2"}]"#)
            case "get_vod_categories":
                return .init(body: #"[{"category_id":"5","category_name":"Drama","parent_id":0}]"#)
            case "get_vod_streams":
                return .init(body: movieList)
            default:
                return .init(body: "[]")
            }
        }
    }

    private func makeSyncedPlaylist(container: ModelContainer, host: String) throws -> Playlist {
        let context = ModelContext(container)
        let playlist = Playlist(name: "Shown", serverURL: "http://\(host)", username: "u", password: "p")
        context.insert(playlist)
        try context.save()
        return playlist
    }

    private func clearSyncDefaults(playlistId: UUID) {
        XtreamDigestStore.removeAll(playlistId: playlistId)
        SweepSkipDefaults.removeAll(playlistId: playlistId)
        SyncPartialFailureStore.clear(playlistId: playlistId)
    }

    private func setCategory(_ id: String, hidden: Bool, in container: ModelContainer) throws {
        let context = ModelContext(container)
        let category = try #require(try context.fetch(FetchDescriptor<Lume.Category>(predicate: #Predicate { $0.id == id })).first)
        category.isHidden = hidden
        try context.save()
    }

    private func setHiddenTabs(_ tabs: Set<PlaylistTab>, playlistId: UUID, in container: ModelContainer) throws {
        let context = ModelContext(container)
        let stored = try #require(try context.fetch(FetchDescriptor<Playlist>(predicate: #Predicate { $0.id == playlistId })).first)
        stored.hiddenTabs = tabs
        try context.save()
    }

    private func movieNames(_ container: ModelContainer) throws -> [String] {
        try ModelContext(container).fetch(FetchDescriptor<Movie>(sortBy: [SortDescriptor(\.streamId)])).map(\.name)
    }

    private func liveNames(_ container: ModelContainer) throws -> Set<String> {
        try Set(ModelContext(container).fetch(FetchDescriptor<LiveStream>()).map(\.name))
    }

    @Test func `a category shown again is imported by the next scheduled sync`() async throws {
        let container = try makeTestContainer()
        let host = "xtream-shown-\(UUID().uuidString.lowercased()).test"
        serveWholeProvider(host: host)
        let playlist = try makeSyncedPlaylist(container: container, host: host)
        let playlistId = playlist.id
        defer { clearSyncDefaults(playlistId: playlistId) }
        let manager = ContentSyncManager(
            modelContainer: container,
            xtreamClient: XtreamClient(
                configuration: XtreamClient.Configuration(serverURL: "", username: "", password: ""),
                urlSession: StubURLProtocol.makeSession()
            )
        )

        try await manager.syncPlaylist(playlist)
        let sport = "\(playlistId.uuidString)-\(CategoryType.live.rawValue)-2"
        try setCategory(sport, hidden: true, in: container)
        let context = ModelContext(container)
        try context.delete(#require(try context.fetch(FetchDescriptor<LiveStream>()).first { $0.name == "Channel Two" }))
        try context.save()

        try await manager.syncPlaylist(playlist)
        #expect(try liveNames(container) == ["Channel One"], "A hidden category is not written")

        try setCategory(sport, hidden: false, in: container)
        try await manager.syncPlaylist(playlist)

        #expect(try liveNames(container) == ["Channel One", "Channel Two"])
    }

    @Test func `a tab shown again imports what the provider added while it was hidden`() async throws {
        let container = try makeTestContainer()
        let host = "xtream-shown-tab-\(UUID().uuidString.lowercased()).test"
        serveWholeProvider(host: host)
        let playlist = try makeSyncedPlaylist(container: container, host: host)
        let playlistId = playlist.id
        defer { clearSyncDefaults(playlistId: playlistId) }
        let manager = ContentSyncManager(
            modelContainer: container,
            xtreamClient: XtreamClient(
                configuration: XtreamClient.Configuration(serverURL: "", username: "", password: ""),
                urlSession: StubURLProtocol.makeSession()
            )
        )

        try await manager.syncPlaylist(playlist)
        try setHiddenTabs([.movies], playlistId: playlistId, in: container)
        serveWholeProvider(host: host, movies: ["Alpha", "Bravo"])

        try await manager.syncPlaylist(playlist)
        #expect(try movieNames(container) == ["Alpha"], "A hidden tab is not written")

        try setHiddenTabs([], playlistId: playlistId, in: container)
        try await manager.syncPlaylist(playlist)

        #expect(try movieNames(container) == ["Alpha", "Bravo"])
    }
}
