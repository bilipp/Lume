//
//  M3USkipPruneTests.swift
//  LumeTests
//
//  The m3u side of frozen rows: the file is still read in full, but rows of
//  hidden categories and hidden tabs are neither written nor swept, and the
//  coverage gate leaves them out, so a file that stops listing them can never
//  wear the gate down into deleting them. Its own suite so
//  `ContentSyncPruneTests` stays inside SwiftLint's type-body limit.
//

import Foundation
@testable import Lume
import SwiftData
import Testing

struct M3USkipPruneTests {
    init() {
        clearM3UDigests()
    }

    // MARK: - Fixtures

    private func channels(_ group: String, _ range: Range<Int>) -> String {
        range.map { """
        #EXTINF:-1 group-title="\(group)",\(group) \($0)
        http://example.com/live/u/p/\(group.lowercased())-\($0).ts
        """ }.joined(separator: "\n")
    }

    private let movie = """
    #EXTINF:-1 group-title="VOD | Action",Fixture Movie
    http://example.com/movie/u/p/1001.mp4
    """

    private let episode = """
    #EXTINF:-1 group-title="Series | Crime",Fixture Show S01E01 Pilot
    http://example.com/series/u/p/2001.mp4
    """

    private func file(_ parts: String...) -> String {
        (["#EXTM3U"] + parts).joined(separator: "\n")
    }

    private final class Fixture {
        let container: ModelContainer
        let fileURL: URL
        let playlist: Playlist
        let manager: ContentSyncManager

        init(_ content: String) throws {
            container = try makeTestContainer()
            fileURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".m3u")
            try content.write(to: fileURL, atomically: true, encoding: .utf8)
            let context = ModelContext(container)
            playlist = Playlist(name: "Frozen M3U", m3uURL: fileURL.absoluteString)
            context.insert(playlist)
            try context.save()
            manager = ContentSyncManager(modelContainer: container)
        }

        func tearDown() {
            try? FileManager.default.removeItem(at: fileURL)
            M3UDigestStore.remove(playlistId: playlist.id)
            SweepSkipDefaults.removeAll(playlistId: playlist.id)
        }

        /// Writes `content` and syncs it, dropping the digest first so every
        /// call runs the import and the sweeps.
        func sync(_ content: String? = nil) async throws {
            if let content { try content.write(to: fileURL, atomically: true, encoding: .utf8) }
            M3UDigestStore.remove(playlistId: playlist.id)
            try await manager.syncPlaylist(playlist)
        }

        func hide(_ group: String, type: CategoryType) throws {
            let id = "\(playlist.id.uuidString)-\(type.rawValue)-\(group)"
            let context = ModelContext(container)
            let category = try #require(try context.fetch(FetchDescriptor<Lume.Category>(predicate: #Predicate { $0.id == id })).first)
            category.isHidden = true
            try context.save()
        }

        func hideTab(_ tab: PlaylistTab) throws {
            let id = playlist.id
            let context = ModelContext(container)
            let stored = try #require(try context.fetch(FetchDescriptor<Playlist>(predicate: #Predicate { $0.id == id })).first)
            stored.hiddenTabs = [tab]
            try context.save()
        }

        func count<T: PersistentModel>(_: T.Type) throws -> Int {
            try ModelContext(container).fetchCount(FetchDescriptor<T>())
        }

        func liveNames() throws -> Set<String> {
            try Set(ModelContext(container).fetch(FetchDescriptor<LiveStream>()).map(\.name))
        }
    }

    // MARK: - Hidden categories

    @Test func `a hidden group the file stops listing survives every sync`() async throws {
        let fixture = try Fixture(file(channels("Sports", 0 ..< 2), channels("News", 0 ..< 30), movie))
        defer { fixture.tearDown() }
        try await fixture.sync()
        try fixture.hide("News", type: .live)

        // Measured against every stored live row the two Sports channels cover
        // under the gate's floor, which after the tolerated refusals would
        // sweep the whole hidden group.
        for _ in 0 ..< 4 {
            try await fixture.sync(file(channels("Sports", 0 ..< 2), movie))
            #expect(try fixture.count(LiveStream.self) == 32)
        }
        #expect(!SweepSkipDefaults.hasAny(playlistId: fixture.playlist.id))
        let newsId = "\(fixture.playlist.id.uuidString)-live-News"
        let category = try ModelContext(fixture.container)
            .fetch(FetchDescriptor<Lume.Category>(predicate: #Predicate { $0.id == newsId })).first
        #expect(category?.isHidden == true, "A hidden category must outlive its group leaving the file")
    }

    @Test func `a channel dropped from a visible group is still pruned`() async throws {
        let fixture = try Fixture(file(channels("Sports", 0 ..< 2), channels("News", 0 ..< 30)))
        defer { fixture.tearDown() }
        try await fixture.sync()
        try fixture.hide("News", type: .live)

        try await fixture.sync(file(channels("Sports", 0 ..< 1), channels("News", 0 ..< 30)))

        let names = try fixture.liveNames()
        #expect(names.count == 31)
        #expect(!names.contains("Sports 1"))
    }

    @Test func `a hidden group's rows are neither updated nor added to`() async throws {
        let fixture = try Fixture(file(channels("Sports", 0 ..< 1), channels("News", 0 ..< 2)))
        defer { fixture.tearDown() }
        try await fixture.sync()
        try fixture.hide("News", type: .live)

        let renamed = channels("News", 0 ..< 3).replacingOccurrences(of: ",News 0", with: ",Renamed News")
        try await fixture.sync(file(channels("Sports", 0 ..< 2), renamed))

        #expect(try fixture.liveNames() == ["Sports 0", "Sports 1", "News 0", "News 1"])
    }

    @Test func `a hidden series group keeps its episodes`() async throws {
        let fixture = try Fixture(file(channels("Sports", 0 ..< 1), episode))
        defer { fixture.tearDown() }
        try await fixture.sync()
        try fixture.hide("Series | Crime", type: .series)

        for _ in 0 ..< 3 {
            try await fixture.sync(file(channels("Sports", 0 ..< 1)))
        }

        #expect(try fixture.count(Series.self) == 1)
        #expect(try fixture.count(Episode.self) == 1)
    }

    // MARK: - Hidden tabs

    @Test func `a hidden tab keeps its rows and their user state`() async throws {
        let fixture = try Fixture(file(channels("Sports", 0 ..< 1), movie))
        defer { fixture.tearDown() }
        try await fixture.sync()
        do {
            let context = ModelContext(fixture.container)
            let stored = try #require(try context.fetch(FetchDescriptor<Movie>()).first)
            stored.isFavorite = true
            stored.localFileURL = "frozen-download.mkv"
            try context.save()
        }
        try fixture.hideTab(.movies)

        // The movie leaves the file and another arrives: neither is written.
        let other = movie.replacingOccurrences(of: "Fixture Movie", with: "Other Movie")
            .replacingOccurrences(of: "1001", with: "1002")
        for _ in 0 ..< 3 {
            try await fixture.sync(file(channels("Sports", 0 ..< 1), other))
        }

        let movies = try ModelContext(fixture.container).fetch(FetchDescriptor<Movie>())
        #expect(movies.map(\.name) == ["Fixture Movie"])
        #expect(movies.first?.isFavorite == true)
        #expect(movies.first?.localFileURL == "frozen-download.mkv")
    }
}
