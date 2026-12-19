//
//  MediaServerSkipSyncTests.swift
//  LumeTests
//
//  The Jellyfin/Emby/Silo pipeline under a skip set: a hidden library is not
//  read and a hidden tab's kind is not requested, and the rows of both stay
//  as stored. Uses `MediaServerSyncTests`' stub server.
//
//  The pipeline keeps no digest, so a library or tab shown again is read by
//  the very next sync; the last case pins that.
//

import Foundation
@testable import Lume
import SwiftData
import Testing

struct MediaServerSkipSyncTests {
    private func install(host: String, movies: [String], series: [String]) {
        JellyfinServerStubProtocol.install(host: host, replies: [
            "/Users/AuthenticateByName": .init(status: 200, body: """
            {"AccessToken": "sess", "User": {"Id": "user1"}}
            """),
            "/Users/user1/Views": .init(status: 200, body: """
            {"Items": [
              {"Id": "libMovies", "Name": "Movies", "CollectionType": "movies"},
              {"Id": "libFamily", "Name": "Family", "CollectionType": "movies"},
              {"Id": "libShows", "Name": "TV Shows", "CollectionType": "tvshows"}
            ], "TotalRecordCount": 3}
            """),
            "/Users/user1/Items|libMovies|Movie": jellyfinPage(movies, total: movies.count),
            "/Users/user1/Items|libFamily|Movie": jellyfinPage([], total: 0),
            "/Users/user1/Items|libShows|Series": jellyfinPage(series, total: series.count),
            "/Users/user1/Items|libShows|Episode": jellyfinPage([], total: 0)
        ])
    }

    private func makeManager(container: ModelContainer) -> ContentSyncManager {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [JellyfinServerStubProtocol.self]
        return ContentSyncManager(modelContainer: container, jellyfinClient: JellyfinClient(urlSession: URLSession(configuration: config)))
    }

    @Test func `a hidden library and a hidden tab keep their rows`() async throws {
        let host = "jellyfin-\(UUID().uuidString.prefix(8).lowercased()).test"
        defer { JellyfinServerStubProtocol.remove(host: host) }
        install(host: host, movies: [jellyfinMovie(id: "m1", name: "Arrival")], series: [jellyfinSeries(id: "s1", name: "Harbor Lights")])

        let container = try makeTestContainer()
        let seed = ModelContext(container)
        let playlist = Playlist(name: "Test Jellyfin", serverURL: "http://\(host):8096", username: "viewer", password: "test")
        playlist.sourceType = .jellyfin
        seed.insert(playlist)
        try seed.save()
        let playlistId = playlist.id
        let manager = makeManager(container: container)
        try await manager.syncPlaylist(playlist)

        let edit = ModelContext(container)
        let hiddenLibrary = "\(playlistId.uuidString)-vod-libMovies"
        try edit.fetch(FetchDescriptor<Lume.Category>()).first { $0.id == hiddenLibrary }?.isHidden = true
        try edit.fetch(FetchDescriptor<Movie>()).first?.isFavorite = true
        try edit.fetch(FetchDescriptor<Playlist>()).first?.hiddenTabs = [.series]
        try edit.save()

        // The server drops both titles; neither is read, so neither goes.
        install(host: host, movies: [], series: [])
        let progress = await SyncProgress(steps: [.movies, .series])
        try await manager.syncPlaylist(playlist, progress: progress)

        let context = ModelContext(container)
        let movies = try context.fetch(FetchDescriptor<Movie>())
        #expect(movies.map(\.name) == ["Arrival"])
        #expect(movies.first?.isFavorite == true)
        #expect(try context.fetch(FetchDescriptor<Series>()).map(\.name) == ["Harbor Lights"])
        #expect(await progress.state(for: .series) == .skipped)
        #expect(await progress.state(for: .movies) == .completed)
    }

    @Test func `a visible library still prunes next to a hidden one`() async throws {
        let host = "jellyfin-\(UUID().uuidString.prefix(8).lowercased()).test"
        defer { JellyfinServerStubProtocol.remove(host: host) }
        install(host: host, movies: [jellyfinMovie(id: "m1", name: "Arrival"), jellyfinMovie(id: "m2", name: "Gone")], series: [])

        let container = try makeTestContainer()
        let seed = ModelContext(container)
        let playlist = Playlist(name: "Test Jellyfin", serverURL: "http://\(host):8096", username: "viewer", password: "test")
        playlist.sourceType = .jellyfin
        seed.insert(playlist)
        try seed.save()
        let playlistId = playlist.id
        let manager = makeManager(container: container)
        try await manager.syncPlaylist(playlist)

        // A row filed under the other (empty) library, which is then hidden.
        let edit = ModelContext(container)
        let frozen = Movie(id: "\(playlistId.uuidString)-jellyfin-f1", streamId: 9, name: "Kept")
        frozen.categoryId = "\(playlistId.uuidString)-vod-libFamily"
        edit.insert(frozen)
        try edit.fetch(FetchDescriptor<Lume.Category>()).first { $0.id == frozen.categoryId }?.isHidden = true
        try edit.save()

        install(host: host, movies: [jellyfinMovie(id: "m1", name: "Arrival")], series: [])
        try await manager.syncPlaylist(playlist)

        let names = try Set(ModelContext(container).fetch(FetchDescriptor<Movie>()).map(\.name))
        #expect(names == ["Arrival", "Kept"])
    }

    @Test func `a library and a tab shown again are read by the next sync`() async throws {
        let host = "jellyfin-\(UUID().uuidString.prefix(8).lowercased()).test"
        defer { JellyfinServerStubProtocol.remove(host: host) }
        install(host: host, movies: [jellyfinMovie(id: "m1", name: "Arrival")], series: [])

        let container = try makeTestContainer()
        let seed = ModelContext(container)
        let playlist = Playlist(name: "Test Jellyfin", serverURL: "http://\(host):8096", username: "viewer", password: "test")
        playlist.sourceType = .jellyfin
        seed.insert(playlist)
        try seed.save()
        let playlistId = playlist.id
        let manager = makeManager(container: container)
        try await manager.syncPlaylist(playlist)

        let library = "\(playlistId.uuidString)-vod-libMovies"
        let hide = ModelContext(container)
        try hide.fetch(FetchDescriptor<Lume.Category>()).first { $0.id == library }?.isHidden = true
        try hide.fetch(FetchDescriptor<Playlist>()).first?.hiddenTabs = [.series]
        try hide.save()
        install(
            host: host,
            movies: [jellyfinMovie(id: "m1", name: "Arrival"), jellyfinMovie(id: "m2", name: "Bravo")],
            series: [jellyfinSeries(id: "s1", name: "Harbor Lights")]
        )
        try await manager.syncPlaylist(playlist)
        #expect(try ModelContext(container).fetch(FetchDescriptor<Movie>()).map(\.name) == ["Arrival"])
        #expect(try ModelContext(container).fetchCount(FetchDescriptor<Series>()) == 0)

        let reveal = ModelContext(container)
        try reveal.fetch(FetchDescriptor<Lume.Category>()).first { $0.id == library }?.isHidden = false
        try reveal.fetch(FetchDescriptor<Playlist>()).first?.hiddenTabs = []
        try reveal.save()
        try await manager.syncPlaylist(playlist)

        let context = ModelContext(container)
        #expect(try Set(context.fetch(FetchDescriptor<Movie>()).map(\.name)) == ["Arrival", "Bravo"])
        #expect(try context.fetch(FetchDescriptor<Series>()).map(\.name) == ["Harbor Lights"])
    }
}
