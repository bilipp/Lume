//
//  BazarrServiceTests.swift
//  LumeTests
//
//  The keychain store under a test service name, the subtitle cache kept apart
//  from OpenSubtitles' and the service end to end against the canned Bazarr
//  responses.
//

import Foundation
@testable import Lume
import Testing

/// Serialized: every test shares the test service's keychain item.
@Suite(.serialized)
@MainActor
struct BazarrServiceTests {
    private static let service = "bilipp.Lume.bazarr.tests"
    private static let apiKey = "fixture-bazarr-key-0000"

    // MARK: - Credential store

    @Test func `credentials round-trip and clear`() {
        let store = BazarrCredentialStore(service: Self.service)
        defer { store.clear() }
        store.clear()
        #expect(store.load() == nil)

        let first = BazarrCredentials(baseURL: "http://192.0.2.10:6767", apiKey: Self.apiKey)
        #expect(store.save(first))
        #expect(store.load() == first)

        let second = BazarrCredentials(baseURL: "https://media.example.com/bazarr", apiKey: "fixture-other-key")
        #expect(store.save(second))
        #expect(store.load() == second)

        #expect(store.clear())
        #expect(store.load() == nil)
        #expect(store.clear())
    }

    @Test func `credentials never describe themselves`() {
        let credentials = BazarrCredentials(baseURL: "http://192.0.2.10:6767", apiKey: Self.apiKey)
        for text in ["\(credentials)", String(reflecting: credentials), "\(Mirror(reflecting: credentials).children.count)"] {
            #expect(!text.contains(Self.apiKey))
            #expect(!text.contains("192.0.2.10"))
        }
    }

    @Test func `the diagnostic report only says whether Bazarr is configured`() {
        #expect(DebugLogExporter.bazarrLine(configured: true) == "Bazarr: configured yes")
        #expect(DebugLogExporter.bazarrLine(configured: false) == "Bazarr: configured no")
    }

    // MARK: - Cache

    @Test func `the cache lives apart from OpenSubtitles'`() throws {
        let subtitle = try #require(Self.subtitle(path: "/movies/Example Title (2024)/Example Title (2024).en.srt"))
        let cache = BazarrSubtitleCache()

        #expect(cache.directory.lastPathComponent == "Bazarr")
        #expect(cache.directory != OnlineSubtitleCache.directory)
        #expect(cache.directory.deletingLastPathComponent() == OnlineSubtitleCache.directory.deletingLastPathComponent())
        let name = cache.fileURL(for: subtitle).lastPathComponent
        #expect(name == "bazarr-\(subtitle.id).en.srt")
        #expect(!name.contains("Example"))
    }

    @Test func `clearing the Bazarr cache keeps OpenSubtitles' files`() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let openSubtitles = root.appendingPathComponent("OpenSubtitles", isDirectory: true)
        try FileManager.default.createDirectory(at: openSubtitles, withIntermediateDirectories: true)
        let openSubtitlesFile = openSubtitles.appendingPathComponent("123.en.srt")
        try Data("1\n".utf8).write(to: openSubtitlesFile)

        let cache = BazarrSubtitleCache(root: root)
        let subtitle = try #require(Self.subtitle(path: "/movies/Example Title (2024)/Example Title (2024).en.srt"))
        let stored = try await cache.store(Data("1\n".utf8), for: subtitle)
        #expect(cache.cachedFile(for: subtitle) == stored)

        cache.clear()

        #expect(cache.cachedFile(for: subtitle) == nil)
        #expect(FileManager.default.fileExists(atPath: openSubtitlesFile.path))
    }

    @Test func `the cache id follows the file and its size`() {
        let path = "/movies/Example Title (2024)/Example Title (2024).en.srt"
        #expect(BazarrSubtitle.identifier(path: path, fileSize: 131) == BazarrSubtitle.identifier(path: path, fileSize: 131))
        #expect(BazarrSubtitle.identifier(path: path, fileSize: 131) != BazarrSubtitle.identifier(path: path, fileSize: 132))
        #expect(BazarrSubtitle.identifier(path: path, fileSize: 131) != BazarrSubtitle.identifier(
            path: path.replacingOccurrences(of: ".en.", with: ".de."), fileSize: 131
        ))
    }

    // MARK: - Service

    @Test func `connect keeps the server only when it answers`() async throws {
        let (service, host, store) = makeService()
        defer { store.clear() }
        StubURLProtocol.register(host: host) { _ in .init(status: 401, body: "{}") }

        #expect(await !service.connect(urlString: host, apiKey: Self.apiKey))
        #expect(service.connectError == .unauthorized)
        #expect(!service.isConfigured)
        #expect(store.load() == nil)

        let body = try bazarrFixture("bazarr-status.json")
        StubURLProtocol.register(host: host) { _ in .init(body: body) }
        #expect(await service.connect(urlString: " \(host) ", apiKey: " \(Self.apiKey) "))
        #expect(service.isConfigured)
        #expect(service.displayHost == "\(host):6767")
        #expect(store.load() == BazarrCredentials(baseURL: "http://\(host):6767", apiKey: Self.apiKey))

        service.disconnect()
        #expect(!service.isConfigured)
        #expect(service.displayHost == nil)
        #expect(store.load() == nil)
    }

    @Test func `restore reads the keychain without the network`() {
        let (service, host, store) = makeService()
        defer { store.clear() }
        store.save(BazarrCredentials(baseURL: "https://\(host)/bazarr", apiKey: Self.apiKey))

        service.restore()

        #expect(service.isConfigured)
        #expect(service.displayHost == host)
        #expect(StubURLProtocol.requests(host: host).isEmpty)
    }

    @Test func `a movie lists its external files in the chosen languages`() async throws {
        let (service, host, store) = try connectedService()
        defer { store.clear() }

        let result = try await service.availableSubtitles(
            for: BazarrLookup(kind: .movie, title: "Example Title", year: 2024, imdbID: "tt9900001"),
            languages: ["en", "de", "fr", "es"]
        )

        guard case let .subtitles(subtitles) = result else {
            Issue.record("expected subtitles, got \(result)")
            return
        }
        #expect(subtitles.map(\.languageCode).sorted() == ["de", "en"])
        #expect(subtitles.first { $0.languageCode == "de" }?.isHearingImpaired == true)

        _ = try await service.availableSubtitles(
            for: BazarrLookup(kind: .movie, title: "Example Title", year: 2024),
            languages: ["en"]
        )
        let libraryFetches = StubURLProtocol.requests(host: host)
            .count(where: { $0.url?.path().hasSuffix("/api/movies") == true })
        #expect(libraryFetches == 1)
    }

    @Test func `a title Radarr doesn't have is not in the library`() async throws {
        let (service, _, store) = try connectedService()
        defer { store.clear() }

        let result = try await service.availableSubtitles(
            for: BazarrLookup(kind: .movie, title: "Unknown Feature", year: 2020),
            languages: []
        )

        #expect(result == .notInLibrary)
    }

    @Test func `an episode is picked by season and number`() async throws {
        let (service, host, store) = try connectedService()
        defer { store.clear() }

        let result = try await service.availableSubtitles(
            for: BazarrLookup(kind: .episode(season: 1, episode: 1), title: "Example Series", year: 2023),
            languages: []
        )

        guard case .subtitles = result else {
            Issue.record("expected subtitles, got \(result)")
            return
        }
        let episodeRequest = StubURLProtocol.requests(host: host).first { $0.url?.path().hasSuffix("/api/episodes") == true }
        #expect(episodeRequest?.url?.query()?.contains("=7") == true)
    }

    @Test func `the TMDB id resolves to an IMDb id when none is stored`() async throws {
        var asked: [Int] = []
        let (service, _, store) = try connectedService { tmdbID, _ in
            asked.append(tmdbID)
            return "tt9900001"
        }
        defer { store.clear() }

        let result = try await service.availableSubtitles(
            for: BazarrLookup(kind: .movie, title: "Renamed By Provider", tmdbID: 4242),
            languages: ["en"]
        )

        #expect(asked == [4242])
        guard case let .subtitles(subtitles) = result else {
            Issue.record("expected subtitles, got \(result)")
            return
        }
        #expect(subtitles.map(\.languageCode) == ["en"])
    }

    @Test func `a download is written as SRT into the Bazarr cache`() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let (service, host, store) = try connectedService(cacheRoot: root)
        defer { store.clear() }

        let result = try await service.availableSubtitles(
            for: BazarrLookup(kind: .movie, title: "Example Title", year: 2024),
            languages: ["en"]
        )
        guard case let .subtitles(subtitles) = result, let subtitle = subtitles.first else {
            Issue.record("expected a subtitle, got \(result)")
            return
        }

        let url = try await service.download(subtitle)
        let again = try await service.download(subtitle)

        #expect(url == again)
        #expect(url.deletingLastPathComponent().lastPathComponent == "Bazarr")
        #expect(url.lastPathComponent.hasPrefix("bazarr-"))
        #expect(url.pathExtension == "srt")
        let text = try String(contentsOf: url, encoding: .utf8)
        #expect(text.hasPrefix("1\n00:00:"))
        let contentFetches = StubURLProtocol.requests(host: host)
            .count(where: { $0.url?.path().hasSuffix("/api/subtitles/contents") == true })
        #expect(contentFetches == 1)
    }

    // MARK: - Helpers

    private func makeService(
        cacheRoot: URL? = nil,
        resolveIMDbID: @escaping (Int, Bool) async -> String? = { _, _ in nil }
    ) -> (BazarrService, String, BazarrCredentialStore) {
        let host = "bazarr-\(UUID().uuidString.lowercased()).test"
        let store = BazarrCredentialStore(service: Self.service)
        store.clear()
        let cache = cacheRoot.map(BazarrSubtitleCache.init(root:))
            ?? BazarrSubtitleCache(root: FileManager.default.temporaryDirectory.appendingPathComponent(host))
        let service = BazarrService(
            store: store,
            session: StubURLProtocol.makeSession(),
            cache: cache,
            resolveIMDbID: resolveIMDbID
        )
        return (service, host, store)
    }

    /// A service restored onto a stub host that answers every endpoint from
    /// the fixtures.
    private func connectedService(
        cacheRoot: URL? = nil,
        resolveIMDbID: @escaping (Int, Bool) async -> String? = { _, _ in nil }
    ) throws -> (BazarrService, String, BazarrCredentialStore) {
        let (service, host, store) = makeService(cacheRoot: cacheRoot, resolveIMDbID: resolveIMDbID)
        let bodies = try [
            "/api/system/status": bazarrFixture("bazarr-status.json"),
            "/api/movies": bazarrFixture("bazarr-movies.json"),
            "/api/series": bazarrFixture("bazarr-series.json"),
            "/api/episodes": bazarrFixture("bazarr-episodes.json"),
            "/api/subtitles/contents": bazarrFixture("bazarr-subtitle-contents-srt.json")
        ]
        StubURLProtocol.register(host: host) { request in
            let path = request.url?.path() ?? ""
            guard let body = bodies.first(where: { path.hasSuffix($0.key) })?.value else {
                return .init(status: 404, body: "{}")
            }
            return .init(body: body)
        }
        store.save(BazarrCredentials(baseURL: "http://\(host):6767", apiKey: Self.apiKey))
        service.restore()
        return (service, host, store)
    }

    private static func subtitle(path: String) -> BazarrSubtitle? {
        let json = #"{"name":"English","code2":"en","code3":"eng","path":"\#(path)","forced":false,"hi":false,"file_size":131,"embedded_track_id":null,"id":2}"#
        guard let file = try? JSONDecoder().decode(BazarrSubtitleFile.self, from: Data(json.utf8)) else { return nil }
        return BazarrSubtitle(file: file)
    }
}
