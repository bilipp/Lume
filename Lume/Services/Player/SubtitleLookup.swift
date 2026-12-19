//
//  SubtitleLookup.swift
//  Lume
//
//  What the subtitle search knows about the content currently playing, in
//  terms of no particular source: each source (OpenSubtitles, Bazarr) derives
//  its own query from it.
//
//  Mirrors `IntroSkipResolver`: the player view owns the SwiftData fetch and
//  hands a plain value down, so the search sheet never touches the catalog
//  models. Live channels and recordings resolve to `nil`: subtitle sources
//  index films and episodes, and neither has an id or a stable title to match on.
//

import Foundation
import SwiftData

nonisolated struct SubtitleLookup: Hashable {
    nonisolated enum Kind: Hashable {
        case movie
        case episode(season: Int, episode: Int)
    }

    var kind: Kind
    /// The movie's name, or the episode's own title.
    var title: String?
    var year: Int?
    var imdbId: String?
    var tmdbId: Int?
    var seriesTitle: String?
    var seriesYear: Int?
    var seriesImdbId: String?
    var seriesTmdbId: Int?

    /// The lookup for `ref`, or `nil` when the content isn't something a
    /// subtitle source indexes (a live channel, a recording) or can't be resolved.
    static func resolve(for ref: PlayableMedia.ContentRef, in context: ModelContext) -> SubtitleLookup? {
        switch ref {
        case let .movie(id):
            var descriptor = FetchDescriptor<Movie>(predicate: #Predicate { $0.id == id })
            descriptor.fetchLimit = 1
            guard let movie = try? context.fetch(descriptor).first else { return nil }
            return SubtitleLookup(
                kind: .movie,
                title: movie.name,
                year: ContentIndexText.year(fromReleaseDate: movie.releaseDate),
                imdbId: movie.imdbId,
                tmdbId: movie.tmdbId
            )

        case let .episode(id):
            var descriptor = FetchDescriptor<Episode>(predicate: #Predicate { $0.id == id })
            descriptor.fetchLimit = 1
            guard let episode = try? context.fetch(descriptor).first else { return nil }
            let series = episode.series
            return SubtitleLookup(
                kind: .episode(season: episode.seasonNum, episode: episode.episodeNum),
                title: episode.title,
                seriesTitle: series?.name,
                seriesYear: ContentIndexText.year(fromReleaseDate: series?.releaseDate),
                seriesImdbId: series?.imdbId,
                seriesTmdbId: series?.tmdbId
            )

        case .live, .recording:
            return nil
        }
    }

    /// Ids beat text every time (a TMDB/IMDb id pins the exact feature, while a
    /// title match drags in remakes and same-named releases), so both are sent
    /// when known and the title only rides along as a fallback for titles the
    /// library hasn't enriched yet.
    var openSubtitlesQuery: OpenSubtitlesQuery {
        switch kind {
        case .movie:
            OpenSubtitlesQuery(text: title, imdbId: imdbId, tmdbId: tmdbId)
        case let .episode(season, episode):
            OpenSubtitlesQuery(
                // The series name, not the episode title: OpenSubtitles matches
                // episodes under their show plus season/episode numbers.
                text: seriesTitle ?? title,
                parentImdbId: seriesImdbId,
                parentTmdbId: seriesTmdbId,
                season: season,
                episode: episode
            )
        }
    }

    /// `nil` for an episode without its series: Bazarr lists episodes only
    /// under a Sonarr series, and the episode's own title would match nothing.
    var bazarrLookup: BazarrLookup? {
        switch kind {
        case .movie:
            return BazarrLookup(kind: kind, title: title, year: year, imdbID: imdbId, tmdbID: tmdbId)
        case .episode:
            guard seriesTitle != nil || seriesImdbId != nil || seriesTmdbId != nil else { return nil }
            return BazarrLookup(
                kind: kind,
                title: seriesTitle,
                year: seriesYear,
                imdbID: seriesImdbId,
                tmdbID: seriesTmdbId
            )
        }
    }
}
