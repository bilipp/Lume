//
//  BazarrClientTests.swift
//  LumeTests
//
//  `BazarrClient` against the canned 1.6.3 responses in
//  `LumeTests/Fixtures/Bazarr/`: address normalisation, the key in the header
//  and never in the URL, DTO decoding, dropping embedded tracks, status
//  mapping and SRT writing. Each test talks to its own host so the shared stub
//  protocol keeps suites independent.
//

import Foundation
@testable import Lume
import Testing

struct BazarrClientTests {
    private static let apiKey = "fixture-bazarr-key-0000"

    // MARK: - Address

    @Test(arguments: [
        ("192.168.1.10", "http://192.168.1.10:6767"),
        ("  bazarr.local:7000 ", "http://bazarr.local:7000"),
        ("http://bazarr.local/", "http://bazarr.local:6767"),
        ("https://bazarr.example.com", "https://bazarr.example.com"),
        ("https://media.example.com:8443/bazarr/", "https://media.example.com:8443/bazarr"),
        ("http://media.example.com/apps/bazarr//", "http://media.example.com/apps/bazarr"),
        ("HTTP://bazarr.local:6767/?apikey=secret", "http://bazarr.local:6767")
    ])
    func `typed addresses normalize with the Bazarr default port`(input: String, expected: String) {
        #expect(BazarrClient.normalizedBaseURL(from: input)?.absoluteString == expected)
    }

    @Test(arguments: ["", "   ", "ftp://bazarr.local", "bazarr local", "http://:6767", "http://bazarr.local:70000"])
    func `implausible addresses are rejected`(input: String) {
        #expect(BazarrClient.normalizedBaseURL(from: input) == nil)
    }

    // MARK: - Requests

    @Test func `the API key travels in the header, never in the URL`() async throws {
        let (client, host) = try makeClient()
        let body = try bazarrFixture("bazarr-status.json")
        StubURLProtocol.register(host: host) { _ in .init(body: body) }

        let status = try await client.status()

        #expect(status.bazarrVersion == "1.6.3")
        let request = try #require(StubURLProtocol.requests(host: host).first)
        #expect(request.httpMethod == "GET")
        #expect(request.value(forHTTPHeaderField: "X-API-KEY") == Self.apiKey)
        let url = try #require(request.url?.absoluteString)
        #expect(url == "http://\(host):6767/api/system/status")
        #expect(!url.contains(Self.apiKey))
        #expect(!url.lowercased().contains("apikey"))
    }

    @Test func `a reverse-proxy base path prefixes every endpoint`() throws {
        let baseURL = try #require(BazarrClient.normalizedBaseURL(from: "https://media.example.com/bazarr/"))
        let client = BazarrClient(baseURL: baseURL, apiKey: Self.apiKey, session: StubURLProtocol.makeSession())

        let request = try client.request(path: "api/movies", query: [.init(name: "start", value: "0")])

        #expect(request.url?.absoluteString == "https://media.example.com/bazarr/api/movies?start=0")
    }

    @Test func `the episode list asks for one series`() throws {
        let (client, host) = try makeClient()

        let request = try client.request(path: "api/episodes", query: [.init(name: "seriesid[]", value: "7")])

        #expect(request.url?.absoluteString == "http://\(host):6767/api/episodes?seriesid%5B%5D=7")
    }

    @Test func `a subtitle path is encoded strictly`() async throws {
        let (client, host) = try makeClient()
        let body = try bazarrFixture("bazarr-subtitle-contents-srt.json")
        StubURLProtocol.register(host: host) { _ in .init(body: body) }
        let path = "/movies/Example + Title & Co (2024)/Example Title (2024).en.srt"

        _ = try await client.subtitleContents(path: path)

        let request = try #require(StubURLProtocol.requests(host: host).first)
        let url = try #require(request.url)
        #expect(url.path(percentEncoded: false) == "/api/subtitles/contents")
        let query = try #require(url.query(percentEncoded: true))
        #expect(!query.contains("+"))
        #expect(!query.contains(" "))
        #expect(query.contains("%2B"))
        #expect(query.contains("%26"))
        let item = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first
        #expect(item?.name == "subtitlePath")
        #expect(item?.value == path)
    }

    // MARK: - Decoding

    @Test func `movies decode with a string year and drop embedded tracks`() async throws {
        let (client, host) = try makeClient()
        let body = try bazarrFixture("bazarr-movies.json")
        StubURLProtocol.register(host: host) { _ in .init(body: body) }

        let movies = try await client.movies()

        let request = try #require(StubURLProtocol.requests(host: host).first)
        #expect(request.url?.query == "start=0&length=-1")
        #expect(movies.count == 2)
        let movie = try #require(movies.first)
        #expect(movie.radarrID == 1)
        #expect(movie.title == "Example Title")
        #expect(movie.year == 2024)
        #expect(movie.imdbID == "tt9900001")
        #expect(movie.subtitles.count == 4)
        #expect(movie.externalSubtitles.map(\.code2) == ["en", "de"])
        let english = try #require(movie.externalSubtitles.first)
        #expect(english.embeddedTrackID == nil)
        #expect(english.code3 == "eng")
        #expect(english.name == "English")
        #expect(english.fileSize == 131)
        #expect(movie.externalSubtitles.last?.hearingImpaired == true)
        #expect(movies.last?.imdbID == nil)
        #expect(movies.last?.year == 2019)
        #expect(movies.last?.externalSubtitles.isEmpty == true)
    }

    @Test func `series and episodes decode`() async throws {
        let (client, host) = try makeClient()
        let series = try bazarrFixture("bazarr-series.json")
        let episodes = try bazarrFixture("bazarr-episodes.json")
        StubURLProtocol.register(host: host) { request in
            .init(body: request.url?.path() == "/api/series" ? series : episodes)
        }

        let show = try #require(await client.series().first)
        let list = try await client.episodes(seriesID: show.sonarrSeriesID)

        #expect(show.sonarrSeriesID == 7)
        #expect(show.title == "Example Series")
        #expect(show.year == 2023)
        #expect(show.imdbID == "tt9900002")
        #expect(show.tvdbID == 990_001)
        #expect(list.map(\.episode) == [1, 2])
        #expect(list.first?.season == 1)
        #expect(list.first?.sonarrEpisodeID == 70)
        #expect(list.first?.externalSubtitles.count == 1)
        #expect(list.last?.externalSubtitles.isEmpty == true)
    }

    @Test func `a row that doesn't decode is skipped, not fatal`() async throws {
        let (client, host) = try makeClient()
        let body = #"{"data":[{"title":"No Id"},{"radarrId":3,"title":"Kept","year":"2020","imdbId":"tt9900003","subtitles":[]}],"total":2}"#
        StubURLProtocol.register(host: host) { _ in .init(body: body) }

        let movies = try await client.movies()

        #expect(movies.map(\.radarrID) == [3])
    }

    @Test func `subtitle contents decode microseconds`() async throws {
        let (client, host) = try makeClient()
        let body = try bazarrFixture("bazarr-subtitle-contents-srt.json")
        StubURLProtocol.register(host: host) { _ in .init(body: body) }

        let cues = try await client.subtitleContents(path: "/movies/Example Title (2024)/Example Title (2024).en.srt")

        #expect(cues.count == 2)
        #expect(cues.last?.start.seconds == 5.5)
        #expect(cues.last?.content == "Second line\nwith a line break")
    }

    // MARK: - Errors

    @Test(arguments: [
        (401, false, BazarrError.unauthorized),
        (403, false, .unauthorized),
        (404, true, .unsupportedVersion),
        (404, false, .server(status: 404)),
        (400, true, .server(status: 400)),
        (500, false, .server(status: 500))
    ])
    func `statuses map to errors`(status: Int, isContents: Bool, expected: BazarrError) {
        #expect(BazarrClient.error(status: status, isContents: isContents) == expected)
    }

    @Test func `a wrong key is unauthorized`() async throws {
        let (client, host) = try makeClient()
        let body = try bazarrFixture("bazarr-error-401.json")
        StubURLProtocol.register(host: host) { _ in .init(status: 401, body: body) }

        await #expect(throws: BazarrError.unauthorized) { try await client.status() }
        #expect(StubURLProtocol.requests(host: host).count == 1)
    }

    @Test func `a missing contents endpoint is an unsupported version`() async throws {
        let (client, host) = try makeClient()
        StubURLProtocol.register(host: host) { _ in .init(status: 404, body: "") }

        await #expect(throws: BazarrError.unsupportedVersion) {
            try await client.subtitleContents(path: "/movies/Example Title (2024)/Example Title (2024).en.srt")
        }
    }

    @Test func `an unexpected body is a decoding error`() async throws {
        let (client, host) = try makeClient()
        StubURLProtocol.register(host: host) { _ in .init(body: "<html></html>") }

        await #expect(throws: BazarrError.decoding) { try await client.movies() }
    }

    @Test func `the client never describes its address or key`() throws {
        let (client, host) = try makeClient()
        let text = String(describing: client) + String(reflecting: client)
        #expect(!text.contains(Self.apiKey))
        #expect(!text.contains(host))
        #expect(Mirror(reflecting: client).children.isEmpty)
    }

    // MARK: - SRT

    @Test func `SRT is written from the cues`() throws {
        let data = try #require(bazarrFixture("bazarr-subtitle-contents-srt.json").data(using: .utf8))
        let cues = try JSONDecoder().decode(BazarrList<BazarrCue>.self, from: data).items

        let srt = BazarrSRTWriter.srt(from: cues)

        #expect(srt == """
        1
        00:00:01,000 --> 00:00:04,000
        <i>Fabricated English line one</i>

        2
        00:00:05,500 --> 00:00:08,000
        Second line
        with a line break


        """)
    }

    @Test func `ASS overrides are dropped and hard breaks kept`() throws {
        let data = try #require(bazarrFixture("bazarr-subtitle-contents-ass.json").data(using: .utf8))
        let cues = try JSONDecoder().decode(BazarrList<BazarrCue>.self, from: data).items
        let start = BazarrCueTime(totalSeconds: 9, microseconds: 0)
        let end = BazarrCueTime(totalSeconds: 10, microseconds: 0)
        let extra = [
            BazarrCue(index: 2, content: #"{\i1}Zwei\NZeilen{\i0}"#, start: start, end: end),
            BazarrCue(index: 3, content: "{\\an8}", start: start, end: end),
            BazarrCue(index: 4, content: "Leer\n\nzeile", start: start, end: end)
        ]

        let srt = BazarrSRTWriter.srt(from: cues + extra)

        #expect(srt == """
        1
        00:00:01,000 --> 00:00:04,000
        Erste deutsche Zeile

        2
        00:00:09,000 --> 00:00:10,000
        Zwei
        Zeilen

        3
        00:00:09,000 --> 00:00:10,000
        Leer
        zeile


        """)
    }

    @Test(arguments: [
        (0, 0, "00:00:00,000"),
        (5, 500_000, "00:00:05,500"),
        (3725, 42999, "01:02:05,042"),
        (3600 * 100, 0, "100:00:00,000")
    ])
    func `timestamps format as SRT`(totalSeconds: Int, microseconds: Int, expected: String) {
        let time = BazarrCueTime(totalSeconds: totalSeconds, microseconds: microseconds)
        #expect(BazarrSRTWriter.timestamp(time) == expected)
    }

    // MARK: - Helpers

    private func makeClient() throws -> (BazarrClient, String) {
        let host = "bazarr-\(UUID().uuidString.lowercased()).test"
        let client = try BazarrClient(
            baseURL: #require(URL(string: "http://\(host):6767")),
            apiKey: Self.apiKey,
            session: StubURLProtocol.makeSession()
        )
        return (client, host)
    }
}
