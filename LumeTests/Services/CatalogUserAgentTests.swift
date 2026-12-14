//
//  CatalogUserAgentTests.swift
//  LumeTests
//
//  A playlist's custom User-Agent reaches every catalog, guide and download
//  request, and a playlist without one keeps the default the clients always
//  sent.
//

import Foundation
@testable import Lume
import Testing

struct CatalogUserAgentTests {
    private let customUserAgent = "ExamplePlayer/2.1 (Linux; Android 12)"

    /// A stub session configured like the clients' own sessions, whose
    /// default User-Agent comes from `httpAdditionalHeaders`.
    private func makeSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubURLProtocol.self]
        config.httpAdditionalHeaders = ["User-Agent": lumeCatalogUserAgent]
        return URLSession(configuration: config)
    }

    private func makeHost(_ label: String) -> String {
        "ua-\(label)-\(UUID().uuidString.lowercased()).test"
    }

    private func serve(_ body: String, on host: String) {
        StubURLProtocol.register(host: host) { _ in .init(body: body) }
    }

    private func sentUserAgents(host: String) -> [String?] {
        StubURLProtocol.requests(host: host).map { $0.value(forHTTPHeaderField: "User-Agent") }
    }

    private func makePlaylist(host: String, userAgent: String? = nil) -> Playlist {
        Playlist(name: "Example", serverURL: "http://\(host)", username: "test", password: "test", userAgent: userAgent)
    }

    private func makeXtreamClient() -> XtreamClient {
        XtreamClient(
            configuration: XtreamClient.Configuration(serverURL: "", username: "", password: ""),
            urlSession: makeSession()
        )
    }

    // MARK: - Request helper

    @Test func `the request helper sets no header without a custom value`() throws {
        let url = try #require(URL(string: "http://localhost:8080/player_api.php"))
        let session = makeSession()
        let request = CatalogRequestTemplate(session: session).request(url, userAgent: nil)
        #expect(request.value(forHTTPHeaderField: "User-Agent") == nil)
        #expect(request.cachePolicy == session.configuration.requestCachePolicy)
        #expect(request.timeoutInterval == session.configuration.timeoutIntervalForRequest)
    }

    @Test func `the request helper sets the custom value`() throws {
        let url = try #require(URL(string: "http://localhost:8080/player_api.php"))
        let request = CatalogRequestTemplate(session: makeSession()).request(url, userAgent: customUserAgent)
        #expect(request.value(forHTTPHeaderField: "User-Agent") == customUserAgent)
    }

    // MARK: - Xtream

    @Test func `xtream API calls send the custom User-Agent`() async throws {
        let host = makeHost("xtream-custom")
        serve("[]", on: host)
        _ = try await makeXtreamClient().getLiveCategories(playlist: makePlaylist(host: host, userAgent: customUserAgent))
        #expect(sentUserAgents(host: host) == [customUserAgent])
    }

    @Test func `xtream API calls keep the default User-Agent without a custom value`() async throws {
        let host = makeHost("xtream-default")
        serve("[]", on: host)
        _ = try await makeXtreamClient().getLiveCategories(playlist: makePlaylist(host: host))
        #expect(sentUserAgents(host: host) == [lumeCatalogUserAgent])
    }

    @Test func `xtream XMLTV downloads send the custom User-Agent`() async throws {
        let host = makeHost("xtream-xmltv")
        serve("<tv></tv>", on: host)
        let file = try await makeXtreamClient().downloadXMLTV(playlist: makePlaylist(host: host, userAgent: customUserAgent))
        defer { try? FileManager.default.removeItem(at: file) }
        #expect(sentUserAgents(host: host) == [customUserAgent])
    }

    // MARK: - m3u

    @Test func `m3u playlist downloads send the custom User-Agent`() async throws {
        let host = makeHost("m3u-custom")
        serve("#EXTM3U\n#EXTINF:-1,Example Channel\nhttp://localhost:8080/live/test/test/1.ts\n", on: host)
        let client = M3UClient(urlSession: makeSession())
        let file = try await client.downloadPlaylist(
            from: "http://\(host)/get.php?username=test&password=test&type=m3u_plus",
            userAgent: customUserAgent
        )
        defer { try? FileManager.default.removeItem(at: file.url) }
        #expect(sentUserAgents(host: host) == [customUserAgent])
    }

    @Test func `m3u playlist downloads keep the default User-Agent without a custom value`() async throws {
        let host = makeHost("m3u-default")
        serve("#EXTM3U\n", on: host)
        let client = M3UClient(urlSession: makeSession())
        let file = try await client.downloadPlaylist(from: "http://\(host)/get.php?username=test&password=test&type=m3u_plus")
        defer { try? FileManager.default.removeItem(at: file.url) }
        #expect(sentUserAgents(host: host) == [lumeCatalogUserAgent])
    }

    @Test func `m3u validation sends the custom User-Agent`() async throws {
        let host = makeHost("m3u-validate")
        serve("#EXTM3U\n", on: host)
        let client = M3UClient(urlSession: makeSession())
        try await client.validatePlaylist(
            at: "http://\(host)/get.php?username=test&password=test&type=m3u_plus",
            userAgent: customUserAgent
        )
        #expect(sentUserAgents(host: host) == [customUserAgent])
    }

    // MARK: - EPG

    @Test func `guide downloads send the custom User-Agent`() async throws {
        let host = makeHost("epg-custom")
        serve("<tv></tv>", on: host)
        let client = M3UClient(urlSession: makeSession())
        let file = try await client.downloadEPG(
            from: "http://\(host)/xmltv.php?username=test&password=test",
            userAgent: customUserAgent
        )
        defer { try? FileManager.default.removeItem(at: file) }
        #expect(sentUserAgents(host: host) == [customUserAgent])
    }

    @Test func `guide downloads keep the default User-Agent without a custom value`() async throws {
        let host = makeHost("epg-default")
        serve("<tv></tv>", on: host)
        let client = M3UClient(urlSession: makeSession())
        let file = try await client.downloadEPG(from: "http://\(host)/xmltv.php?username=test&password=test")
        defer { try? FileManager.default.removeItem(at: file) }
        #expect(sentUserAgents(host: host) == [lumeCatalogUserAgent])
    }

    // MARK: - Downloads

    @Test func `download headers are unchanged without a custom value`() {
        #expect(PlayableMedia.headers(nil, addingUserAgent: nil) == nil)
        let auth = ["Authorization": "Bearer example-token"]
        #expect(PlayableMedia.headers(auth, addingUserAgent: nil) == auth)
    }

    @Test func `download headers carry the custom User-Agent beside the credentials`() throws {
        #expect(PlayableMedia.headers(nil, addingUserAgent: customUserAgent) == ["User-Agent": customUserAgent])

        let auth = ["Authorization": "Bearer example-token"]
        let headers = PlayableMedia.headers(auth, addingUserAgent: customUserAgent)
        #expect(headers == ["Authorization": "Bearer example-token", "User-Agent": customUserAgent])

        let url = try #require(URL(string: "http://localhost:8080/movie/test/test/1.mp4"))
        let request = DownloadSource.request(url: url, headers: headers)
        #expect(request.value(forHTTPHeaderField: "User-Agent") == customUserAgent)
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer example-token")
    }
}
