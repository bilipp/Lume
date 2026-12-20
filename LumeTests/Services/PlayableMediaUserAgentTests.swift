//
//  PlayableMediaUserAgentTests.swift
//  LumeTests
//
//  A playlist's custom User-Agent travels in `PlayableMedia.userAgent`, never
//  in `httpHeaders`: a header there marks the media as header-authenticated,
//  which stops Cast and changes VLC's and AVPlayer's open path.
//

import AVFoundation
import Foundation
import KSPlayer
@testable import Lume
import Testing

struct PlayableMediaUserAgentTests {
    private static let userAgent = "ExamplePlayer/1.0 (Lume tests)"

    private func xtreamPlaylist(userAgent: String? = Self.userAgent) -> Playlist {
        Playlist(name: "Example", serverURL: "http://localhost:8080", username: "test", password: "test", userAgent: userAgent)
    }

    private func m3uPlaylist(userAgent: String? = Self.userAgent) -> Playlist {
        let playlist = Playlist(
            name: "Example M3U",
            m3uURL: "http://localhost:8080/get.php?username=test&password=test&type=m3u_plus&output=ts"
        )
        playlist.userAgent = userAgent
        return playlist
    }

    private func movie() -> Movie {
        Movie(id: "p-1", streamId: 100, name: "Example Movie", containerExtension: "mp4")
    }

    private func episode() -> Episode {
        Episode(
            id: "e-1",
            episodeId: "50",
            title: "Pilot",
            containerExtension: "mkv",
            seasonNum: 1,
            episodeNum: 1,
            series: Series(id: "s-1", seriesId: 1, name: "Example Series")
        )
    }

    private func stream() -> LiveStream {
        LiveStream(id: "l-1", streamId: 200, name: "Example Channel")
    }

    private func media(userAgent: String? = Self.userAgent, httpHeaders: [String: String]? = nil) -> PlayableMedia {
        PlayableMedia(
            id: "live-l-1",
            url: URL(string: "http://localhost:8080/live/test/test/200.ts")!,
            title: "Example Channel",
            subtitle: nil,
            posterURL: nil,
            kind: .live,
            startTime: 0,
            contentRef: .live("l-1"),
            httpHeaders: httpHeaders,
            userAgent: userAgent
        )
    }

    // MARK: - Factories

    @Test func `xtream movie episode and channel carry the user agent outside the headers`() throws {
        let playlist = xtreamPlaylist()
        let built = try [
            #require(PlayableMedia.from(movie: movie(), playlist: playlist)),
            #require(PlayableMedia.from(episode: episode(), playlist: playlist)),
            #require(PlayableMedia.from(stream: stream(), playlist: playlist))
        ]
        for media in built {
            #expect(media.userAgent == Self.userAgent)
            #expect(media.httpHeaders == nil)
        }
    }

    @Test func `m3u movie episode and channel carry the user agent outside the headers`() throws {
        let playlist = m3uPlaylist()
        let movie = movie()
        movie.directURL = "http://localhost:8080/movie/test/test/100.mp4"
        let episode = episode()
        episode.directSource = "http://localhost:8080/series/test/test/50.mkv"
        let stream = stream()
        stream.directURL = "http://localhost:8080/live/test/test/200.ts"
        let built = try [
            #require(PlayableMedia.from(movie: movie, playlist: playlist)),
            #require(PlayableMedia.from(episode: episode, playlist: playlist)),
            #require(PlayableMedia.from(stream: stream, playlist: playlist))
        ]
        for media in built {
            #expect(media.userAgent == Self.userAgent)
            #expect(media.httpHeaders == nil)
        }
    }

    @Test func `a playlist without a user agent builds media without one`() throws {
        let media = try #require(PlayableMedia.from(movie: movie(), playlist: xtreamPlaylist(userAgent: nil)))
        #expect(media.userAgent == nil)
        #expect(media.httpHeaders == nil)
    }

    @Test func `a combined channel takes the user agent of the member that owns it`() throws {
        let plain = xtreamPlaylist(userAgent: nil)
        let custom = xtreamPlaylist()
        let stream = LiveStream(id: "\(custom.id.uuidString)-live-7", streamId: 7, name: "Channel 7")
        let media = try #require(PlayableMedia.from(stream: stream, ownedByOneOf: [plain, custom]))
        #expect(media.userAgent == Self.userAgent)
    }

    @Test func `a webdav playlist never applies a stored user agent`() throws {
        let playlist = Playlist(name: "NAS", webdavURL: "http://localhost:8080/dav/", username: "test", password: "test")
        playlist.userAgent = Self.userAgent
        let movie = movie()
        movie.directURL = "http://localhost:8080/dav/Example.Movie.mkv"
        let media = try #require(PlayableMedia.from(movie: movie, playlist: playlist))
        #expect(media.userAgent == nil)
    }

    // MARK: - Codable

    @Test func `a snapshot written before the user agent existed decodes as nil`() throws {
        let encoded = try JSONEncoder().encode(media())
        var object = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        #expect(object["userAgent"] as? String == Self.userAgent)
        object.removeValue(forKey: "userAgent")
        let legacy = try JSONSerialization.data(withJSONObject: object)

        let decoded = try JSONDecoder().decode(PlayableMedia.self, from: legacy)
        #expect(decoded.userAgent == nil)
        #expect(decoded.id == "live-l-1")
    }

    @Test func `the user agent survives an encode decode round trip`() throws {
        let decoded = try JSONDecoder().decode(PlayableMedia.self, from: JSONEncoder().encode(media()))
        #expect(decoded.userAgent == Self.userAgent)
    }

    // MARK: - Copies

    @Test func `every copy helper keeps the user agent`() throws {
        let original = media()
        let other = try #require(URL(string: "http://localhost:8080/live/test/test/201.m3u8"))
        #expect(original.resuming(at: 30).userAgent == Self.userAgent)
        #expect(original.replacingURL(other).userAgent == Self.userAgent)
        #expect(original.replacingStream(url: other, httpHeaders: ["X-Test": "1"], startTime: 12).userAgent == Self.userAgent)
        #expect(original.asQualityVariant(anchoredAt: "l-0").userAgent == Self.userAgent)
    }

    // MARK: - Cast

    @Test func `media with only a user agent stays castable`() {
        let media = media()
        guard case let .castable(request) = CastStreamResolver.verdict(for: media) else {
            Issue.record("Expected media with only a User-Agent to be castable")
            return
        }
        #expect(request.contentURL == media.url)
    }

    // MARK: - KSPlayer

    @Test @MainActor func `KSPlayer options take the user agent only when one is set`() {
        let custom = KSPlayerOptionsFactory.make(for: media())
        #expect(custom.userAgent == Self.userAgent)
        #expect(custom.avOptions[AVURLAssetHTTPUserAgentKey] as? String == Self.userAgent)

        let plain = KSPlayerOptionsFactory.make(for: media(userAgent: nil))
        #expect(plain.userAgent == KSOptions().userAgent)
        #expect(plain.avOptions[AVURLAssetHTTPUserAgentKey] == nil)
    }
}

#if !os(visionOS)
    struct AetherUserAgentTests {
        private static let userAgent = "ExamplePlayer/1.0 (Lume tests)"

        private static func context(httpHeaders: [String: String]?, userAgent: String?) -> AetherLoadContext {
            AetherLoadContext(
                isLive: true,
                isHLSSource: false,
                httpHeaders: httpHeaders,
                userAgent: userAgent,
                preferredAudioLanguages: [],
                preferredSubtitleLanguages: [],
                isEmbedded: false,
                honorsMatchContentToggle: true
            )
        }

        @Test func `the user agent is never registered as a log secret`() throws {
            let url = try #require(URL(string: "http://localhost:8080/live/test/test/200.ts"))
            let media = PlayableMedia(
                id: "live-l-1",
                url: url,
                title: "Example Channel",
                subtitle: nil,
                posterURL: nil,
                kind: .live,
                startTime: 0,
                contentRef: .live("l-1"),
                userAgent: Self.userAgent
            )
            let secrets = AetherLogSecrets.values(url: media.url, httpHeaders: media.httpHeaders)
            #expect(!secrets.contains(Self.userAgent))
            #expect(!secrets.contains { $0.contains("ExamplePlayer") })
        }

        @Test func `the load plan sends the user agent beside the credential headers`() {
            withIsolatedDefaults { defaults in
                let plan = AetherLoadPlan.make(
                    options: .load(from: defaults),
                    context: Self.context(httpHeaders: ["X-Test": "1", "user-agent": "Old/1"], userAgent: Self.userAgent)
                )
                #expect(plan.httpHeaders == ["X-Test": "1", "User-Agent": Self.userAgent])
            }
        }

        @Test func `without a user agent the load plan headers are unchanged`() {
            withIsolatedDefaults { defaults in
                let options = AetherEngineOptions.load(from: defaults)
                #expect(AetherLoadPlan.make(options: options, context: Self.context(httpHeaders: nil, userAgent: nil)).httpHeaders == [:])
                #expect(
                    AetherLoadPlan.make(options: options, context: Self.context(httpHeaders: ["X-Test": "1"], userAgent: nil))
                        .httpHeaders == ["X-Test": "1"]
                )
            }
        }
    }
#endif
