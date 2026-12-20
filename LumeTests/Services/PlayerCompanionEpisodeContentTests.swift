//
//  PlayerCompanionEpisodeContentTests.swift
//  LumeTests
//
//  The portrait player's episode pane data: seasons and one season's episodes
//  from the cached catalog only.
//

import Foundation
@testable import Lume
import SwiftData
import Testing

struct PlayerCompanionEpisodeContentTests {
    private func makeWorld(
        episodes: [(season: Int, number: Int)],
        otherSeriesEpisodes: [(season: Int, number: Int)] = []
    ) throws -> (ModelContext, Series) {
        let container = try makeTestContainer()
        let context = ModelContext(container)
        let playlist = Playlist(
            name: "Test", serverURL: "http://example.com:8080", username: "user", password: "pass"
        )
        context.insert(playlist)
        let series = Series(id: "\(playlist.id.uuidString)-series-1", seriesId: 1, name: "The Lighthouse Keepers")
        context.insert(series)
        let other = Series(id: "\(playlist.id.uuidString)-series-2", seriesId: 2, name: "Harbour Lights")
        context.insert(other)
        insert(episodes, into: series, context: context)
        insert(otherSeriesEpisodes, into: other, context: context)
        try context.save()
        return (context, series)
    }

    private func insert(_ specs: [(season: Int, number: Int)], into series: Series, context: ModelContext) {
        for spec in specs {
            let episode = Episode(
                id: episodeID(series, spec.season, spec.number),
                episodeId: "\(spec.season)\(spec.number)",
                title: "Chapter \(spec.number)",
                containerExtension: "mkv",
                seasonNum: spec.season,
                episodeNum: spec.number,
                series: series
            )
            context.insert(episode)
        }
    }

    private func episodeID(_ series: Series, _ season: Int, _ number: Int) -> String {
        "\(series.id)-episode-s\(season)e\(number)"
    }

    @Test func `seasons are distinct and ascending`() throws {
        let (context, series) = try makeWorld(episodes: [
            (3, 1), (1, 2), (1, 1), (2, 1), (3, 2)
        ])

        let content = PlayerCompanionEpisodeLoader.content(
            for: .episode(episodeID(series, 2, 1)), season: nil, in: context
        )

        #expect(content.seasons == [1, 2, 3])
    }

    @Test func `defaults to the playing episode's season, ordered by episode number`() throws {
        let (context, series) = try makeWorld(episodes: [
            (1, 1), (2, 3), (2, 1), (2, 2), (3, 1)
        ])
        let playing = episodeID(series, 2, 2)

        let content = PlayerCompanionEpisodeLoader.content(for: .episode(playing), season: nil, in: context)

        #expect(content.season == 2)
        #expect(content.playingEpisodeID == playing)
        #expect(content.episodes.map(\.episodeNumber) == [1, 2, 3])
        #expect(content.episodes.allSatisfy { $0.seasonNumber == 2 })
    }

    @Test(arguments: [1, 3])
    func `a picked season shows only its episodes`(season: Int) throws {
        let (context, series) = try makeWorld(
            episodes: [(1, 1), (1, 2), (2, 1), (3, 1)],
            otherSeriesEpisodes: [(1, 1), (1, 2), (1, 3), (3, 1)]
        )

        let content = PlayerCompanionEpisodeLoader.content(
            for: .episode(episodeID(series, 2, 1)), season: season, in: context
        )

        #expect(content.season == season)
        #expect(content.episodes.allSatisfy { $0.id.hasPrefix(series.id) && $0.seasonNumber == season })
        #expect(content.episodes.count == (season == 1 ? 2 : 1))
    }

    @Test func `a season with nothing cached falls back to the playing season`() throws {
        let (context, series) = try makeWorld(episodes: [(1, 1), (2, 1)])

        let content = PlayerCompanionEpisodeLoader.content(
            for: .episode(episodeID(series, 2, 1)), season: 7, in: context
        )

        #expect(content.season == 2)
    }

    @Test func `an empty cache yields an empty result`() throws {
        let (context, series) = try makeWorld(episodes: [])

        let content = PlayerCompanionEpisodeLoader.content(
            for: .episode(episodeID(series, 1, 1)), season: nil, in: context
        )

        #expect(content == .empty)
        #expect(content.isEmpty)
        #expect(PlayerCompanionEpisodeLoader.seasons(seriesID: series.id, in: context).isEmpty)
    }

    @Test func `a series in a hidden category yields an empty result`() throws {
        let (context, series) = try makeWorld(episodes: [(1, 1)])
        series.categoryId = "category-hidden"
        try context.save()
        let restriction = ContentRestriction(hiddenCategoryIDs: ["category-hidden"])

        let content = PlayerCompanionEpisodeLoader.content(
            for: .episode(episodeID(series, 1, 1)), season: nil, restriction: restriction, in: context
        )

        #expect(content == .empty)
    }

    @Test func `anything but an episode yields an empty result`() throws {
        let (context, series) = try makeWorld(episodes: [(1, 1)])

        let content = PlayerCompanionEpisodeLoader.content(for: .movie(series.id), season: nil, in: context)

        #expect(content == .empty)
    }

    @Test func `rows carry the stored fields and watch state`() throws {
        let (context, series) = try makeWorld(episodes: [(1, 1)])
        let id = episodeID(series, 1, 1)
        let stored = try #require(PlayerContentLookup.episode(id, in: context))
        stored.durationSecs = 1800
        stored.plot = "A storm reaches the coast."
        stored.movieImage = "https://images.example.com/still.jpg"
        stored.watchProgress = 600
        try context.save()

        let row = try #require(
            PlayerCompanionEpisodeLoader.content(for: .episode(id), season: nil, in: context).episodes.first
        )

        #expect(row.title == "Chapter 1")
        #expect(row.durationSecs == 1800)
        #expect(row.plot == "A storm reaches the coast.")
        #expect(row.imageURL == URL(string: "https://images.example.com/still.jpg"))
        #expect(row.watchProgress == 600)
        #expect(!row.isWatched)
    }

    @Test func `a picked row resolves to the episode's stream`() throws {
        let (context, series) = try makeWorld(episodes: [(1, 1), (1, 2)])
        let id = episodeID(series, 1, 2)

        let media = try #require(PlayerCompanionEpisodeLoader.media(forEpisodeID: id, in: context))

        #expect(media.contentRef == .episode(id))
    }
}
