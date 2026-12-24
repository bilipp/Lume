//
//  PersonLibrary.swift
//  Lume
//
//  What the iOS/macOS/visionOS and tvOS person pages share: the load phase
//  and the match of a performer's credits against the library.
//

import SwiftData
import SwiftUI

enum PersonPagePhase {
    case loading
    /// No TMDB token: the page keeps the route's name and photo only.
    case unavailable
    case failed
    case loaded(TMDBPersonDetails)

    var details: TMDBPersonDetails? {
        if case let .loaded(details) = self { return details }
        return nil
    }

    /// The phase after fetching `personId`'s details; nil when the task was
    /// cancelled.
    static func load(personId: Int) async -> PersonPagePhase? {
        do {
            guard let details = try await PersonDetailsCache.shared.details(for: personId) else {
                return .unavailable
            }
            return .loaded(details)
        } catch {
            return Task.isCancelled ? nil : .failed
        }
    }
}

/// A person page's credit rows, each library title with the copy it opens.
struct PersonCredits {
    struct Item: Identifiable {
        let entry: PersonFilmography.Entry
        /// Nil outside the library.
        let item: HomeMediaItem?

        var id: Int {
            entry.id
        }
    }

    let movies: [Item]
    let series: [Item]

    var isEmpty: Bool {
        movies.isEmpty && series.isEmpty
    }
}

/// The library state a person page matches credits against.
struct PersonLibraryMatching {
    /// Changes whenever the matches could.
    struct Key: Hashable {
        let scope: String
        let visibility: String
        let libraryOnly: Bool
        let grouped: Bool
        let locked: Set<UUID>
    }

    let scope: CatalogScope
    let restriction: ContentRestriction
    let grouped: Bool
    let playlists: [Playlist]
    /// See `PersonFilmography.init`.
    let libraryOnly: Bool

    var key: Key {
        Key(
            scope: scope.token,
            visibility: restriction.visibilityToken,
            libraryOnly: libraryOnly,
            grouped: grouped,
            locked: Set(playlists.filter { playlists.isLocked($0) }.map(\.id))
        )
    }

    func credits(for details: TMDBPersonDetails, in context: ModelContext) -> PersonCredits {
        let matcher = LibraryTMDBMatcher(
            ranking: TitleGrouping.Ranking(scope: scope),
            restriction: restriction,
            grouped: grouped,
            excludes: { [playlists] in playlists.isLocked(contentID: $0) }
        )
        var movieIDs: [Int] = []
        var seriesIDs: [Int] = []
        for credit in details.credits {
            switch credit.mediaType {
            case .movie: movieIDs.append(credit.tmdbId)
            case .series: seriesIDs.append(credit.tmdbId)
            }
        }
        let matches = matcher.matches(movieIDs: movieIDs, seriesIDs: seriesIDs, in: context)
        let filmography = PersonFilmography(
            credits: details.credits,
            libraryMovieIDs: Set(matches.movies.keys),
            librarySeriesIDs: Set(matches.series.keys),
            libraryOnly: libraryOnly
        )
        return PersonCredits(
            movies: filmography.movies.map { PersonCredits.Item(entry: $0, item: matches.movies[$0.tmdbId].map(HomeMediaItem.movie)) },
            series: filmography.series.map { PersonCredits.Item(entry: $0, item: matches.series[$0.tmdbId].map(HomeMediaItem.series)) }
        )
    }
}
