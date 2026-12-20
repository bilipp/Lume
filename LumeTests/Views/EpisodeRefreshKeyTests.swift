//
//  EpisodeRefreshKeyTests.swift
//  LumeTests
//
//  The series detail screens re-run their stale-episode check whenever this key
//  changes. It used to be the series id alone, so a sync that finished while
//  the screen was open never re-checked, and a cached list stayed short until
//  the viewer left and came back.
//

import Foundation
@testable import Lume
import Testing

@MainActor
struct EpisodeRefreshKeyTests {
    private func makeFixture() -> (Playlist, Series) {
        let playlist = Playlist(name: "Example", serverURL: "http://localhost:8080", username: "u", password: "p")
        let series = Series(id: "\(playlist.id.uuidString)-series-1", seriesId: 1, name: "Show", lastModified: "1700000000")
        return (playlist, series)
    }

    @Test func `a sync that finishes while the screen is open changes the key`() {
        let (playlist, series) = makeFixture()
        let before = EpisodeRefreshKey(series: series, playlists: [playlist])

        playlist.lastSyncDate = Date()

        #expect(EpisodeRefreshKey(series: series, playlists: [playlist]) != before)
    }

    @Test func `a bumped lastModified changes the key`() {
        let (playlist, series) = makeFixture()
        let before = EpisodeRefreshKey(series: series, playlists: [playlist])

        series.lastModified = "1700009999"

        #expect(EpisodeRefreshKey(series: series, playlists: [playlist]) != before)
    }

    @Test func `nothing changing keeps the key`() {
        let (playlist, series) = makeFixture()
        playlist.lastSyncDate = Date(timeIntervalSince1970: 1_700_000_000)

        #expect(
            EpisodeRefreshKey(series: series, playlists: [playlist])
                == EpisodeRefreshKey(series: series, playlists: [playlist])
        )
    }

    @Test func `another playlist's sync leaves the key alone`() {
        let (playlist, series) = makeFixture()
        let other = Playlist(name: "Other", serverURL: "http://localhost:8081", username: "u", password: "p")
        let before = EpisodeRefreshKey(series: series, playlists: [playlist, other])

        other.lastSyncDate = Date()

        #expect(EpisodeRefreshKey(series: series, playlists: [playlist, other]) == before)
    }
}
