//
//  StalkerEpisodeLinkTests.swift
//  LumeTests
//
//  The `create_link` request for an episode whose `cmd` a whole season shares.
//

import Foundation
@testable import Lume
import Testing

/// Answers every portal request and keeps the last `create_link` query per host.
private final nonisolated class LinkStubProtocol: URLProtocol {
    private static let lock = NSLock()
    private nonisolated(unsafe) static var queries: [String: [URLQueryItem]] = [:]

    static func lastQuery(host: String) -> [URLQueryItem] {
        lock.withLock { queries[host] ?? [] }
    }

    // swiftlint:disable:next static_over_final_class
    override class func canInit(with _: URLRequest) -> Bool {
        true
    }

    // swiftlint:disable:next static_over_final_class
    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        guard let url = request.url,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)
        else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let query = components.queryItems ?? []
        let body: String
        switch query.first(where: { $0.name == "action" })?.value {
        case "handshake":
            body = #"{"js":{"token":"TESTTOKEN"}}"#
        case "create_link":
            Self.lock.withLock { Self.queries[components.host ?? ""] = query }
            body = #"{"js":{"cmd":"ffmpeg http://media.example.com/video.m3u8"}}"#
        default:
            body = #"{"js":{"status":"1"}}"#
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

struct StalkerEpisodeLinkTests {
    private func seriesParameter(host: String, series: Int?) async throws -> String? {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [LinkStubProtocol.self]
        let client = StalkerClient(
            configuration: .init(portalURL: "http://\(host)/c", macAddress: "00:1A:79:00:00:04"),
            urlSession: URLSession(configuration: config)
        )
        let url = try await client.resolveStreamURL(type: .vod, cmd: "/media/s1.mpg", series: series)
        #expect(url.absoluteString == "http://media.example.com/video.m3u8")
        let query = LinkStubProtocol.lastQuery(host: host)
        #expect(query.first { $0.name == "cmd" }?.value == "/media/s1.mpg")
        return query.first { $0.name == "series" }?.value
    }

    @Test func `an episode is requested by its number`() async throws {
        #expect(try await seriesParameter(host: "link-episode.test", series: 3) == "3")
    }

    @Test func `a movie sends no episode number`() async throws {
        #expect(try await seriesParameter(host: "link-movie.test", series: nil) == nil)
    }
}
