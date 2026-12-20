//
//  PlayerCompanionEpisodeContent.swift
//  Lume
//
//  The data behind the portrait player's episode pane: the playing series'
//  seasons and one season's episodes, read from the episodes already cached in
//  the catalog. Resolved off the main actor into plain values. Never asks the
//  provider: episodes that were never fetched stay absent until the series
//  detail screen loads them.
//

import Foundation
import SwiftData

/// One row of the episode pane, snapshotted so the list never touches a
/// managed `Episode` while it renders.
nonisolated struct PlayerCompanionEpisode: Identifiable, Equatable {
    let id: String
    let seasonNumber: Int
    let episodeNumber: Int
    let title: String
    let imageURL: URL?
    let durationSecs: Int?
    let plot: String?
    let watchProgress: Double
    let isWatched: Bool
}

nonisolated extension PlayerCompanionEpisode {
    init(_ episode: Episode) {
        self.init(
            id: episode.id,
            seasonNumber: episode.seasonNum,
            episodeNumber: episode.episodeNum,
            title: episode.title,
            imageURL: episode.movieImage?.nilIfEmpty.flatMap(URL.init(string:)),
            durationSecs: episode.durationSecs,
            plot: episode.plot?.nilIfEmpty,
            watchProgress: episode.watchProgress,
            isWatched: episode.isWatched
        )
    }
}

/// The episode pane's seasons and the episodes of the season on show.
nonisolated struct PlayerCompanionEpisodeContent: Equatable {
    let playingEpisodeID: String?
    /// The playing series; `nil` when nothing is cached.
    var seriesID: String?
    /// Every season with a cached episode, ascending.
    let seasons: [Int]
    /// The season `episodes` belong to; `nil` when nothing is cached.
    let season: Int?
    /// That season's cached episodes, by episode number.
    let episodes: [PlayerCompanionEpisode]

    static let empty = PlayerCompanionEpisodeContent(
        playingEpisodeID: nil, seriesID: nil, seasons: [], season: nil, episodes: []
    )

    var isEmpty: Bool {
        episodes.isEmpty
    }
}

nonisolated enum PlayerCompanionEpisodeLoader {
    /// The columns a pane row is built from.
    private static let rowProperties: [PartialKeyPath<Episode>] = [
        \.id, \.seasonNum, \.episodeNum, \.title, \.movieImage,
        \.durationSecs, \.plot, \.watchProgress, \.isWatched
    ]

    /// `content(for:…)` on a context of its own, off the main actor.
    @concurrent
    static func load(
        for ref: PlayableMedia.ContentRef,
        season: Int? = nil,
        restriction: ContentRestriction = ContentRestriction(),
        container: ModelContainer
    ) async -> PlayerCompanionEpisodeContent {
        content(for: ref, season: season, restriction: restriction, in: ModelContext(container))
    }

    /// `content` showing `season` instead, off the main actor: only that
    /// season's episodes are read, since its seasons can't change with a pick.
    @concurrent
    static func load(
        season: Int,
        of content: PlayerCompanionEpisodeContent,
        container: ModelContainer
    ) async -> PlayerCompanionEpisodeContent {
        guard let seriesID = content.seriesID, content.seasons.contains(season) else { return content }
        return PlayerCompanionEpisodeContent(
            playingEpisodeID: content.playingEpisodeID,
            seriesID: seriesID,
            seasons: content.seasons,
            season: season,
            episodes: episodes(seriesID: seriesID, season: season, in: ModelContext(container))
        )
    }

    /// The seasons of the series `ref`'s episode belongs to, and the episodes
    /// of `season` — the playing episode's season when `season` is `nil` or
    /// has nothing cached. Empty for anything but an episode, an episode whose
    /// series is gone or sits in a category `restriction` hides, or a series
    /// no installed playlist owns (no row of it could be played).
    static func content(
        for ref: PlayableMedia.ContentRef,
        season: Int?,
        restriction: ContentRestriction = ContentRestriction(),
        in context: ModelContext
    ) -> PlayerCompanionEpisodeContent {
        guard case let .episode(episodeID) = ref,
              let playing = PlayerContentLookup.episode(episodeID, in: context),
              let series = playing.series,
              !restriction.hides(categoryID: series.categoryId),
              PlaylistOwner.playlist(forPrefixedID: series.id, in: context) != nil
        else { return .empty }

        let seriesID = series.id
        let seasons = seasons(seriesID: seriesID, in: context)
        let shown = season.flatMap { seasons.contains($0) ? $0 : nil } ?? playing.seasonNum
        return PlayerCompanionEpisodeContent(
            playingEpisodeID: episodeID,
            seriesID: seriesID,
            seasons: seasons,
            season: shown,
            episodes: episodes(seriesID: seriesID, season: shown, in: context)
        )
    }

    static func seasons(seriesID: String, in context: ModelContext) -> [Int] {
        var descriptor = FetchDescriptor<Episode>(predicate: #Predicate { $0.series?.id == seriesID })
        descriptor.propertiesToFetch = [\.seasonNum]
        let rows = (try? context.fetch(descriptor)) ?? []
        return Set(rows.map(\.seasonNum)).sorted()
    }

    static func episodes(seriesID: String, season: Int, in context: ModelContext) -> [PlayerCompanionEpisode] {
        var descriptor = FetchDescriptor<Episode>(
            predicate: #Predicate { $0.series?.id == seriesID && $0.seasonNum == season },
            sortBy: [SortDescriptor(\.episodeNum)]
        )
        descriptor.propertiesToFetch = rowProperties
        return ((try? context.fetch(descriptor)) ?? []).map(PlayerCompanionEpisode.init)
    }

    /// The stream for a row the viewer picked, for `switchMedia(to:)`.
    static func media(forEpisodeID id: String, in context: ModelContext) -> PlayableMedia? {
        guard let episode = PlayerContentLookup.episode(id, in: context),
              let seriesID = episode.series?.id,
              let playlist = PlaylistOwner.playlist(forPrefixedID: seriesID, in: context)
        else { return nil }
        return PlayableMedia.from(episode: episode, playlist: playlist)
    }
}
