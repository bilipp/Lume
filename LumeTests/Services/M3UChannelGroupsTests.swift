//
//  M3UChannelGroupsTests.swift
//  LumeTests
//
//  A curated playlist lists the same stream in several
//  groups. Each occurrence must land in its own group: keying live rows on the
//  URL alone let later groups steal every channel from earlier ones, which left
//  a group whose channels all reappear further down the file empty. Differently
//  named entries on one feed inside a group (separator rows) stay apart too.
//

import Foundation
@testable import Lume
import SwiftData
import Testing

struct M3UChannelGroupsTests {
    init() {
        clearM3UDigests()
    }

    private let curatedPlaylist = """
    #EXTM3U
    #EXTINF:-1 tvg-id="news.1" group-title="Guide",News One
    http://example.com/live/u/p/1.ts
    #EXTINF:-1 tvg-id="sport.1" group-title="Guide",Sport One
    http://example.com/live/u/p/2.ts
    #EXTINF:-1 tvg-id="sport.1" group-title="Sport Networks",Sport One
    http://example.com/live/u/p/2.ts
    #EXTINF:-1 tvg-id="news.1" group-title="News",News One
    http://example.com/live/u/p/1.ts
    #EXTINF:-1 tvg-id="news.1" group-title="News",News One
    http://example.com/live/u/p/1.ts
    #EXTINF:-1 tvg-id="dummy.1" group-title="Regional",### SECTION ###
    http://example.com/live/u/p/9.ts
    #EXTINF:-1 tvg-id="dummy.1" group-title="Regional",Regional One
    http://example.com/live/u/p/9.ts
    """

    private func sync(_ content: String, container: ModelContainer) async throws -> (Playlist, URL) {
        let fileURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".m3u")
        try content.write(to: fileURL, atomically: true, encoding: .utf8)
        let context = ModelContext(container)
        let playlist = Playlist(name: "Curated", m3uURL: fileURL.absoluteString)
        context.insert(playlist)
        try context.save()
        try await ContentSyncManager(modelContainer: container).syncPlaylist(playlist)
        return (playlist, fileURL)
    }

    private func channelsByGroup(_ container: ModelContainer, playlistId: UUID) throws -> [String: Set<String>] {
        let prefix = "\(playlistId.uuidString)-live-"
        var result: [String: Set<String>] = [:]
        for stream in try ModelContext(container).fetch(FetchDescriptor<LiveStream>()) {
            let group = String(stream.categoryId?.dropFirst(prefix.count) ?? "")
            result[group, default: []].insert(stream.directURL ?? "")
        }
        return result
    }

    @Test func `a stream listed in several groups shows in each of them`() async throws {
        let container = try makeTestContainer()
        let (playlist, fileURL) = try await sync(curatedPlaylist, container: container)
        defer { try? FileManager.default.removeItem(at: fileURL) }

        let groups = try channelsByGroup(container, playlistId: playlist.id)
        #expect(groups["Guide"] == ["http://example.com/live/u/p/1.ts", "http://example.com/live/u/p/2.ts"])
        #expect(groups["Sport Networks"] == ["http://example.com/live/u/p/2.ts"])
        #expect(groups["News"] == ["http://example.com/live/u/p/1.ts"])
        // The exact repeat inside "News" collapses into that group's one row.
        #expect(try ModelContext(container).fetchCount(FetchDescriptor<LiveStream>()) == 6)
    }

    @Test func `differently named entries on one feed in one group each get a row`() async throws {
        let container = try makeTestContainer()
        let (playlist, fileURL) = try await sync(curatedPlaylist, container: container)
        defer { try? FileManager.default.removeItem(at: fileURL) }

        let category = "\(playlist.id.uuidString)-live-Regional"
        let names = try ModelContext(container).fetch(FetchDescriptor<LiveStream>())
            .filter { $0.categoryId == category }
            .sorted { $0.num < $1.num }
            .map(\.name)
        #expect(names == ["### SECTION ###", "Regional One"])
    }

    @Test func `the first group keeps the URL-only id earlier builds wrote`() async throws {
        let container = try makeTestContainer()
        let (playlist, fileURL) = try await sync(curatedPlaylist, container: container)
        defer { try? FileManager.default.removeItem(at: fileURL) }

        let legacyId = "\(playlist.id.uuidString)-live-\(M3UIdentity.key(for: "http://example.com/live/u/p/1.ts"))"
        let row = try #require(
            try ModelContext(container).fetch(FetchDescriptor<LiveStream>(predicate: #Predicate { $0.id == legacyId }))
                .first
        )
        #expect(row.categoryId == "\(playlist.id.uuidString)-live-Guide")
    }

    @Test func `a re-sync keeps every group's rows and their user state`() async throws {
        let container = try makeTestContainer()
        let (playlist, fileURL) = try await sync(curatedPlaylist, container: container)
        defer { try? FileManager.default.removeItem(at: fileURL) }

        let sportsCategory = "\(playlist.id.uuidString)-live-Sport Networks"
        do {
            let context = ModelContext(container)
            let row = try #require(
                try context.fetch(FetchDescriptor<LiveStream>()).first { $0.categoryId == sportsCategory }
            )
            row.isFavorite = true
            try context.save()
        }

        clearM3UDigests()
        try await ContentSyncManager(modelContainer: container).syncPlaylist(playlist)

        let streams = try ModelContext(container).fetch(FetchDescriptor<LiveStream>())
        #expect(streams.count == 6)
        let favorite = try #require(streams.first { $0.categoryId == sportsCategory })
        #expect(favorite.isFavorite)
    }

    @Test func `a channel in a hidden group still imports in its visible one`() async throws {
        let container = try makeTestContainer()
        let (playlist, fileURL) = try await sync(curatedPlaylist, container: container)
        defer { try? FileManager.default.removeItem(at: fileURL) }

        let guideId = "\(playlist.id.uuidString)-live-Guide"
        do {
            let context = ModelContext(container)
            let guide = try #require(try context.fetch(FetchDescriptor<Lume.Category>(predicate: #Predicate { $0.id == guideId })).first)
            guide.isHidden = true
            try context.delete(model: LiveStream.self)
            try context.save()
        }

        try await ContentSyncManager(modelContainer: container).syncPlaylist(playlist)

        let groups = try channelsByGroup(container, playlistId: playlist.id)
        #expect(groups["Guide"] == nil)
        #expect(groups["Sport Networks"] == ["http://example.com/live/u/p/2.ts"])
        #expect(groups["News"] == ["http://example.com/live/u/p/1.ts"])
        #expect(try ModelContext(container).fetchCount(FetchDescriptor<LiveStream>()) == 4)
    }
}
