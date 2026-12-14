//
//  PlaylistUserAgentTests.swift
//  LumeTests
//
//  How a playlist's custom User-Agent is cleaned before it is stored, and
//  which source types may carry one at all.
//

import Foundation
@testable import Lume
import Testing

struct PlaylistUserAgentTests {
    // MARK: - Sanitizer

    @Test func `empty and whitespace-only input is nil`() {
        #expect(Playlist.sanitizedUserAgent("") == nil)
        #expect(Playlist.sanitizedUserAgent("   ") == nil)
        #expect(Playlist.sanitizedUserAgent(" \t \n ") == nil)
        #expect(Playlist.sanitizedUserAgent("\r\n") == nil)
    }

    @Test func `a normal value is kept verbatim`() {
        let value = "ExamplePlayer/2.1 (Linux; Android 12)"
        #expect(Playlist.sanitizedUserAgent(value) == value)
    }

    @Test func `surrounding whitespace is trimmed`() {
        #expect(Playlist.sanitizedUserAgent("  ExamplePlayer/1.0 \n") == "ExamplePlayer/1.0")
    }

    @Test func `CR and LF inside the value are stripped so the header cannot be split`() {
        let cleaned = Playlist.sanitizedUserAgent("ExamplePlayer/1.0\r\nX-Injected: yes")
        #expect(cleaned == "ExamplePlayer/1.0X-Injected: yes")
        #expect(cleaned?.contains("\r") == false)
        #expect(cleaned?.contains("\n") == false)
    }

    @Test func `other control characters are stripped`() {
        #expect(Playlist.sanitizedUserAgent("Example\u{0}Player\u{7}/1.0\u{1B}\t") == "ExamplePlayer/1.0")
        #expect(Playlist.sanitizedUserAgent("\u{0}\u{1}\u{7F}") == nil)
    }

    // MARK: - Source types

    @Test func `only Xtream and m3u support a custom User-Agent`() {
        let supported: [PlaylistSourceType] = [.xtream, .m3u]
        let unsupported: [PlaylistSourceType] = [.stalker, .webdav, .jellyfin, .emby, .plex, .silo]
        for type in supported {
            #expect(type.supportsCustomUserAgent, "\(type)")
        }
        for type in unsupported {
            #expect(!type.supportsCustomUserAgent, "\(type)")
        }
    }

    @Test func `a stored value only takes effect for a supported source type`() {
        let playlist = Playlist(
            name: "Example",
            serverURL: "http://localhost:8080",
            username: "test",
            password: "test",
            userAgent: "ExamplePlayer/1.0"
        )
        #expect(playlist.effectiveUserAgent == "ExamplePlayer/1.0")

        playlist.sourceType = .m3u
        #expect(playlist.effectiveUserAgent == "ExamplePlayer/1.0")

        playlist.sourceType = .stalker
        #expect(playlist.effectiveUserAgent == nil)

        playlist.sourceType = .jellyfin
        #expect(playlist.effectiveUserAgent == nil)
    }

    @Test func `a new playlist has no custom User-Agent`() {
        let playlist = Playlist(name: "Example", serverURL: "http://localhost:8080", username: "test", password: "test")
        #expect(playlist.userAgent == nil)
        #expect(playlist.effectiveUserAgent == nil)
    }
}
