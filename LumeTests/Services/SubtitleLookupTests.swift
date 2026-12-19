//
//  SubtitleLookupTests.swift
//  LumeTests
//
//  Covers the source-neutral lookup the in-player subtitle search runs on
//  (`SubtitleLookup.resolve`) and the queries each source derives from it:
//  the OpenSubtitles query must stay exactly what it was before Bazarr, movies
//  keyed on their own ids, episodes on their *series'* ids plus season/episode.
//

import Foundation
@testable import Lume
import SwiftData
import Testing

struct SubtitleLookupTests {
    private func makeContext() throws -> ModelContext {
        try ModelContext(makeTestContainer())
    }

    // MARK: - Movies

    @Test func `a movie resolves to its own title and ids`() throws {
        let context = try makeContext()
        let movie = Movie(id: "movie-1", streamId: 1, name: "Example Feature (2024)")
        movie.imdbId = "tt9900001"
        movie.tmdbId = 990_001
        movie.releaseDate = "2024-03-01"
        context.insert(movie)
        try context.save()

        let lookup = try #require(SubtitleLookup.resolve(for: .movie("movie-1"), in: context))
        #expect(lookup.openSubtitlesQuery == OpenSubtitlesQuery(
            text: "Example Feature (2024)",
            imdbId: "tt9900001",
            tmdbId: 990_001
        ))
        #expect(lookup.bazarrLookup == BazarrLookup(
            kind: .movie,
            title: "Example Feature (2024)",
            year: 2024,
            imdbID: "tt9900001",
            tmdbID: 990_001
        ))
    }

    /// An unenriched movie still searches — by title alone, which is the whole
    /// reason the text field rides along with the ids.
    @Test func `a movie with no ids still resolves on its title`() throws {
        let context = try makeContext()
        context.insert(Movie(id: "movie-2", streamId: 2, name: "Some Import"))
        try context.save()

        let lookup = try #require(SubtitleLookup.resolve(for: .movie("movie-2"), in: context))
        let query = lookup.openSubtitlesQuery
        #expect(query == OpenSubtitlesQuery(text: "Some Import"))
        #expect(query.isEmpty == false)
        #expect(lookup.bazarrLookup?.year == nil)
    }

    // MARK: - Episodes

    @Test func `an episode resolves to the series ids plus season and episode`() throws {
        let context = try makeContext()
        let series = Series(id: "series-1", seriesId: 1, name: "Example Series", releaseDate: "2023")
        series.imdbId = "tt9900002"
        series.tmdbId = 990_002
        context.insert(series)
        let episode = Episode(
            id: "ep-1",
            episodeId: "1",
            title: "Pilot",
            containerExtension: "mkv",
            seasonNum: 1,
            episodeNum: 2,
            series: series
        )
        context.insert(episode)
        series.episodes.append(episode)
        try context.save()

        let lookup = try #require(SubtitleLookup.resolve(for: .episode("ep-1"), in: context))
        // The show's name and ids, never the *feature* ids, which would search
        // for a movie of the same name.
        #expect(lookup.openSubtitlesQuery == OpenSubtitlesQuery(
            text: "Example Series",
            parentImdbId: "tt9900002",
            parentTmdbId: 990_002,
            season: 1,
            episode: 2
        ))
        #expect(lookup.bazarrLookup == BazarrLookup(
            kind: .episode(season: 1, episode: 2),
            title: "Example Series",
            year: 2023,
            imdbID: "tt9900002",
            tmdbID: 990_002
        ))
    }

    @Test func `an orphaned episode falls back to its own title`() throws {
        let context = try makeContext()
        let episode = Episode(
            id: "ep-2",
            episodeId: "2",
            title: "Loose Episode",
            containerExtension: "mkv",
            seasonNum: 2,
            episodeNum: 3,
            series: nil
        )
        context.insert(episode)
        try context.save()

        let lookup = try #require(SubtitleLookup.resolve(for: .episode("ep-2"), in: context))
        #expect(lookup.openSubtitlesQuery == OpenSubtitlesQuery(text: "Loose Episode", season: 2, episode: 3))
        // Bazarr lists episodes only under a series.
        #expect(lookup.bazarrLookup == nil)
    }

    // MARK: - Nothing to search

    @Test func `a live channel resolves to nothing`() throws {
        let context = try makeContext()
        #expect(SubtitleLookup.resolve(for: .live("live-1"), in: context) == nil)
    }

    @Test func `an unknown title resolves to nothing`() throws {
        let context = try makeContext()
        #expect(SubtitleLookup.resolve(for: .movie("missing"), in: context) == nil)
        #expect(SubtitleLookup.resolve(for: .episode("missing"), in: context) == nil)
    }

    // MARK: - OpenSubtitles cache

    @Test func `the OpenSubtitles cache keeps its folder and file names`() {
        let subtitle = OnlineSubtitle(
            id: "42",
            fileID: 7,
            languageCode: "de",
            releaseName: "",
            downloadCount: 0,
            isHearingImpaired: false,
            isMachineTranslated: false,
            isFromTrusted: false,
            rating: 0
        )
        let url = OnlineSubtitleCache.fileURL(for: subtitle)
        #expect(url.deletingLastPathComponent().lastPathComponent == "OpenSubtitles")
        #expect(url.lastPathComponent == "42.de.srt")
    }

    // MARK: - Search availability

    @MainActor
    @Test func `search is never offered for a live stream`() throws {
        let live = try PlayableMedia(
            id: "live-1",
            url: #require(URL(string: "http://example.com/live.ts")),
            title: "Channel",
            subtitle: nil,
            posterURL: nil,
            kind: .live,
            startTime: 0,
            contentRef: .live("live-1")
        )
        #expect(SubtitleSources.supportsSearch(for: live) == false)
    }

    @MainActor
    @Test func `search is never offered for a recording`() throws {
        let recording = try PlayableMedia(
            id: "rec-1",
            url: #require(URL(string: "http://example.com/rec.mkv")),
            title: "Recording",
            subtitle: nil,
            posterURL: nil,
            kind: .vod,
            startTime: 0,
            contentRef: .recording("rec-1")
        )
        #expect(SubtitleSources.supportsSearch(for: recording) == false)
    }
}
