//
//  XtreamSyncOrderTests.swift
//  LumeTests
//
//  An Xtream sync imports live channels before the movie and series lists, and
//  a phase that fails leaves the others to run, so Live TV stays usable.
//

import Foundation
@testable import Lume
import SwiftData
import Testing

struct XtreamSyncOrderTests {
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

    @Test func `channels are stored and series still requested when the movie list fails`() async throws {
        let container = try makeTestContainer()
        let host = "xtream-order-\(UUID().uuidString.lowercased()).test"
        StubURLProtocol.register(host: host) { request in
            let query = request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems } ?? []
            switch query.first(where: { $0.name == "action" })?.value {
            case nil:
                return .init(body: #"{"user_info":{"username":"u","status":"Active"},"server_info":{}}"#)
            case "get_live_categories":
                return .init(body: #"[{"category_id":"1","category_name":"News","parent_id":0}]"#)
            case "get_live_streams":
                return .init(body: #"[{"stream_id":1,"name":"Channel One","category_id":"1"}]"#)
            case "get_vod_streams":
                return .init(status: 404)
            default:
                return .init(body: "[]")
            }
        }

        let context = ModelContext(container)
        let playlist = Playlist(name: "Order", serverURL: "http://\(host)", username: "u", password: "p")
        context.insert(playlist)
        try context.save()
        let playlistId = playlist.id
        defer {
            XtreamDigestStore.removeAll(playlistId: playlistId)
            SyncPartialFailureStore.clear(playlistId: playlistId)
        }

        let manager = makeManager(container)
        let progress = await SyncProgress()
        try await manager.syncPlaylist(playlist, progress: progress)

        let channels = try ModelContext(container).fetch(FetchDescriptor<LiveStream>())
        #expect(channels.map(\.name) == ["Channel One"])
        let actions = requestedActions(host: host)
        #expect(actions.contains("get_vod_streams"))
        #expect(actions.contains("get_series"))
        let liveIndex = try #require(actions.firstIndex(of: "get_live_streams"))
        let movieIndex = try #require(actions.firstIndex(of: "get_vod_streams"))
        #expect(liveIndex < movieIndex)
        #expect(await progress.state(for: .movies) == .failed)
        #expect(SyncPartialFailureStore.date(playlistId: playlistId) != nil)
        let stored = try ModelContext(container).fetch(FetchDescriptor<Playlist>()).first { $0.id == playlistId }
        #expect(stored?.lastSyncDate != nil)
    }

    @Test func `hidden tabs and categories are not downloaded or written`() async throws {
        let container = try makeTestContainer()
        let host = "xtream-skip-\(UUID().uuidString.lowercased()).test"
        StubURLProtocol.register(host: host) { request in
            let query = request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems } ?? []
            switch query.first(where: { $0.name == "action" })?.value {
            case nil:
                return .init(body: #"{"user_info":{"username":"u","status":"Active"},"server_info":{}}"#)
            case "get_live_categories":
                return .init(body: #"[{"category_id":"1","category_name":"News","parent_id":0},{"category_id":"2","category_name":"Sport","parent_id":0}]"#)
            case "get_live_streams":
                return .init(body: #"[{"stream_id":1,"name":"Channel One","category_id":"1"},{"stream_id":2,"name":"Channel Two","category_id":"2"}]"#)
            default:
                return .init(body: "[]")
            }
        }

        let context = ModelContext(container)
        let playlist = Playlist(name: "Skip", serverURL: "http://\(host)", username: "u", password: "p")
        playlist.hiddenTabs = [.movies, .series]
        context.insert(playlist)
        let hidden = Category(apiId: "2", name: "Sport", parentId: 0, type: .live, playlist: playlist)
        hidden.isHidden = true
        context.insert(hidden)
        let frozen = LiveStream(id: "\(playlist.id.uuidString)-live-9", streamId: 9, name: "Kept")
        frozen.categoryId = hidden.id
        context.insert(frozen)
        let stale = LiveStream(id: "\(playlist.id.uuidString)-live-2", streamId: 2, name: "Old Two")
        stale.categoryId = hidden.id
        context.insert(stale)
        let visible = LiveStream(id: "\(playlist.id.uuidString)-live-1", streamId: 1, name: "Old One")
        visible.categoryId = "\(playlist.id.uuidString)-live-1"
        context.insert(visible)
        try context.save()
        let playlistId = playlist.id
        defer {
            XtreamDigestStore.removeAll(playlistId: playlistId)
            SweepSkipDefaults.removeAll(playlistId: playlistId)
        }

        let manager = makeManager(container)
        let progress = await SyncProgress()
        try await manager.syncPlaylist(playlist, progress: progress)

        let names = try Set(ModelContext(container).fetch(FetchDescriptor<LiveStream>()).map(\.name))
        #expect(names == ["Channel One", "Old Two", "Kept"])
        let actions = requestedActions(host: host)
        #expect(!actions.contains("get_vod_streams"))
        #expect(!actions.contains("get_series"))
        #expect(actions.contains("get_live_streams"))
        #expect(actions.contains("get_vod_categories"))
        #expect(actions.contains("get_series_categories"))
        #expect(await progress.state(for: .movies) == .skipped)
        #expect(await progress.overallFraction == 1)
    }
}
