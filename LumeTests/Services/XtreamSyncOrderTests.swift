//
//  XtreamSyncOrderTests.swift
//  LumeTests
//
//  An Xtream sync imports live channels before the movie and series lists, so
//  a sync that dies during those still leaves Live TV usable.
//

import Foundation
@testable import Lume
import SwiftData
import Testing

struct XtreamSyncOrderTests {
    @Test func `channels are stored when the movie list fails`() async throws {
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
        defer { XtreamDigestStore.removeAll(playlistId: playlistId) }

        let manager = ContentSyncManager(
            modelContainer: container,
            xtreamClient: XtreamClient(
                configuration: XtreamClient.Configuration(serverURL: "", username: "", password: ""),
                urlSession: StubURLProtocol.makeSession()
            )
        )
        await #expect(throws: (any Error).self) {
            try await manager.syncPlaylist(playlist)
        }

        let channels = try ModelContext(container).fetch(FetchDescriptor<LiveStream>())
        #expect(channels.map(\.name) == ["Channel One"])
        let actions = StubURLProtocol.requests(host: host).compactMap { request in
            request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems }?
                .first { $0.name == "action" }?.value
        }
        #expect(actions.contains("get_vod_streams"))
    }
}
