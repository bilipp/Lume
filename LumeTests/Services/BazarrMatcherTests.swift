//
//  BazarrMatcherTests.swift
//  LumeTests
//
//  Matching a title against the canned Radarr/Sonarr library: key precedence,
//  title cleaning, the episode pick and the language filter.
//

import Foundation
@testable import Lume
import Testing

struct BazarrMatcherTests {
    // MARK: - IMDb id

    @Test func `a stored IMDb id is used without asking TMDB`() async {
        var asked: [Int] = []
        let id = await BazarrMatcher.imdbID(
            for: BazarrLookup(kind: .movie, imdbID: "tt9900001", tmdbID: 4242)
        ) { tmdbID, _ in
            asked.append(tmdbID)
            return "tt9900003"
        }

        #expect(id == "tt9900001")
        #expect(asked.isEmpty)
    }

    @Test func `without a stored id TMDB resolves one for the right kind`() async {
        var asked: [(Int, Bool)] = []
        let movie = await BazarrMatcher.imdbID(
            for: BazarrLookup(kind: .movie, imdbID: "n/a", tmdbID: 4242)
        ) { tmdbID, isMovie in
            asked.append((tmdbID, isMovie))
            return "9900001"
        }
        let series = await BazarrMatcher.imdbID(
            for: BazarrLookup(kind: .episode(season: 1, episode: 1), tmdbID: 77)
        ) { tmdbID, isMovie in
            asked.append((tmdbID, isMovie))
            return nil
        }

        #expect(movie == "tt9900001")
        #expect(series == nil)
        #expect(asked.map(\.0) == [4242, 77])
        #expect(asked.map(\.1) == [true, false])
    }

    @Test func `no ids at all leaves nothing to resolve`() async {
        var asked = false
        let id = await BazarrMatcher.imdbID(for: BazarrLookup(kind: .movie, title: "Example Title")) { _, _ in
            asked = true
            return "tt9900001"
        }

        #expect(id == nil)
        #expect(!asked)
    }

    @Test(arguments: [
        ("tt9900001", "tt9900001"),
        ("9900001", "tt9900001"),
        (" TT9900001 ", "tt9900001"),
        ("", nil),
        ("n/a", nil)
    ] as [(String, String?)])
    func `IMDb ids normalize to the tt form`(raw: String, expected: String?) {
        #expect(BazarrMatcher.normalizedIMDbID(raw) == expected)
    }

    // MARK: - Library match

    @Test func `the IMDb id wins over the title`() throws {
        let movies = try Self.movies()

        let byID = BazarrMatcher.match(
            BazarrLookup(kind: .movie, title: "Quiet Harbor", year: 2019),
            imdbID: "tt9900001",
            in: movies
        )

        #expect(byID?.radarrID == 1)
    }

    @Test func `an IMDb id the library lacks falls back to the title`() throws {
        let movies = try Self.movies()

        let byTitle = BazarrMatcher.match(
            BazarrLookup(kind: .movie, title: "Quiet Harbor", year: 2019),
            imdbID: "tt0000001",
            in: movies
        )

        #expect(byTitle?.radarrID == 2)
    }

    @Test(arguments: [
        ("EN | Exámple Title (2024)", nil, 1),
        ("example title", 2024, 1),
        ("EXAMPLE TITLE - 2024", nil, 1),
        ("Example Title", 2023, nil),
        ("Example Title", nil, nil),
        ("Example", 2024, nil),
        ("Example Title Returns", 2024, nil)
    ] as [(String, Int?, Int?)])
    func `the title must equal the cleaned title and the year`(title: String, year: Int?, expected: Int?) throws {
        let hit = try BazarrMatcher.match(
            BazarrLookup(kind: .movie, title: title, year: year),
            imdbID: nil,
            in: Self.movies()
        )

        #expect(hit?.radarrID == expected)
    }

    @Test func `a series matches the same way`() throws {
        let series = try Self.series()

        #expect(BazarrMatcher.match(
            BazarrLookup(kind: .episode(season: 1, episode: 1)),
            imdbID: "tt9900002",
            in: series
        )?.sonarrSeriesID == 7)
        #expect(BazarrMatcher.match(
            BazarrLookup(kind: .episode(season: 1, episode: 1), title: "DE | Example Series", year: 2023),
            imdbID: nil,
            in: series
        )?.sonarrSeriesID == 7)
        #expect(BazarrMatcher.match(
            BazarrLookup(kind: .episode(season: 1, episode: 1), title: "Example Series", year: 2022),
            imdbID: nil,
            in: series
        ) == nil)
    }

    // MARK: - Episodes

    @Test func `an episode is picked by season and number`() throws {
        let episodes = try Self.episodes()

        #expect(BazarrMatcher.episode(season: 1, episode: 1, in: episodes)?.title == "Pilot")
        #expect(BazarrMatcher.episode(season: 1, episode: 2, in: episodes)?.title == "Second Wind")
        #expect(BazarrMatcher.episode(season: 2, episode: 1, in: episodes) == nil)
    }

    // MARK: - Languages

    @Test func `languages filter on Bazarr's two- and three-letter codes`() throws {
        let english = try Self.file(code2: "en", code3: "eng")
        let brazilian = try Self.file(code2: "pb", code3: "pob")

        #expect(BazarrMatcher.matches(english, languages: []))
        #expect(BazarrMatcher.matches(english, languages: ["de", "en"]))
        #expect(BazarrMatcher.matches(english, languages: ["eng"]))
        #expect(!BazarrMatcher.matches(english, languages: ["de"]))
        #expect(BazarrMatcher.matches(brazilian, languages: ["pt-br"]))
        #expect(!BazarrMatcher.matches(brazilian, languages: ["pt"]))
    }

    @Test func `only external files in the chosen languages are kept`() throws {
        let files = try #require(Self.movies().first { $0.radarrID == 1 }).subtitles

        let all = BazarrMatcher.subtitles(in: files, languages: [])
        let chosen = BazarrMatcher.subtitles(in: files, languages: ["en", "fr", "es"])

        // `fr` is a track inside the media file and `es` has no path.
        #expect(all.map(\.languageCode).sorted() == ["de", "en"])
        #expect(chosen.map(\.languageCode) == ["en"])
    }

    // MARK: - Helpers

    private static func movies() throws -> [BazarrMovie] {
        try decoded("bazarr-movies.json")
    }

    private static func series() throws -> [BazarrSeries] {
        try decoded("bazarr-series.json")
    }

    private static func episodes() throws -> [BazarrEpisode] {
        try decoded("bazarr-episodes.json")
    }

    private static func decoded<T: Decodable & Sendable>(_ fixture: String) throws -> [T] {
        let data = try Data(bazarrFixture(fixture).utf8)
        return try JSONDecoder().decode(BazarrList<T>.self, from: data).items
    }

    private static func file(code2: String, code3: String) throws -> BazarrSubtitleFile {
        let json = #"{"name":"X","code2":"\#(code2)","code3":"\#(code3)","path":"/movies/a.srt","forced":false,"hi":false,"embedded_track_id":null,"id":1}"#
        return try JSONDecoder().decode(BazarrSubtitleFile.self, from: Data(json.utf8))
    }
}
