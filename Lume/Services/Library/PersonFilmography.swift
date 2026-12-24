//
//  PersonFilmography.swift
//  Lume
//
//  A performer's acting credits as the Movies and Series rows of their person
//  page: one entry per title, library titles first.
//

import Foundation

nonisolated struct PersonFilmography: Hashable {
    nonisolated struct Entry: Hashable, Identifiable {
        let tmdbId: Int
        let mediaType: TMDBPersonCredit.MediaType
        let title: String
        /// Every distinct role on the title, joined.
        let character: String?
        let posterPath: String?
        let releaseDate: TMDBPartialDate?
        let popularity: Double
        let isInLibrary: Bool

        var id: Int {
            tmdbId
        }
    }

    static let maximumEntriesPerRow = 30
    /// TMDB TV genres "Talk" and "News": guest spots there are not roles.
    static let excludedSeriesGenreIDs: Set<Int> = [10767, 10763]

    let movies: [Entry]
    let series: [Entry]

    /// - Parameter libraryOnly: drop every title outside the library, for
    ///   tvOS (a dimmed poster can't be focused) and restricted profiles
    ///   (an unmatched title can't be checked against the profile).
    init(
        credits: [TMDBPersonCredit],
        libraryMovieIDs: Set<Int>,
        librarySeriesIDs: Set<Int>,
        libraryOnly: Bool
    ) {
        movies = Self.row(
            credits.filter { $0.mediaType == .movie },
            libraryIDs: libraryMovieIDs,
            libraryOnly: libraryOnly
        )
        series = Self.row(
            credits.filter { $0.mediaType == .series },
            libraryIDs: librarySeriesIDs,
            libraryOnly: libraryOnly
        )
    }

    private static func row(_ credits: [TMDBPersonCredit], libraryIDs: Set<Int>, libraryOnly: Bool) -> [Entry] {
        let groups = Dictionary(grouping: credits, by: \.tmdbId).values
        var library = groups.filter { libraryIDs.contains($0[0].tmdbId) }.map { merge($0, isInLibrary: true) }
        var others = libraryOnly ? [] : groups
            .filter { !libraryIDs.contains($0[0].tmdbId) && !$0.contains(where: isExcludedSeries) }
            .map { merge($0, isInLibrary: false) }

        library.sort(by: newestFirst)
        others.sort(by: mostPopularFirst)
        return Array((library + others).prefix(maximumEntriesPerRow))
    }

    private static func isExcludedSeries(_ credit: TMDBPersonCredit) -> Bool {
        credit.mediaType == .series && credit.genreIds.contains { excludedSeriesGenreIDs.contains($0) }
    }

    private static func merge(_ group: [TMDBPersonCredit], isInLibrary: Bool) -> Entry {
        var characters: [String] = []
        for credit in group {
            guard let character = credit.character?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !character.isEmpty, !characters.contains(character) else { continue }
            characters.append(character)
        }
        let first = group[0]
        return Entry(
            tmdbId: first.tmdbId,
            mediaType: first.mediaType,
            title: first.title,
            character: characters.isEmpty ? nil : characters.joined(separator: ", "),
            posterPath: group.lazy.compactMap(\.posterPath).first,
            releaseDate: group.lazy.compactMap(\.releaseDate).first,
            popularity: group.map(\.popularity).max() ?? 0,
            isInLibrary: isInLibrary
        )
    }

    /// Undated titles go last.
    private static func newestFirst(_ lhs: Entry, _ rhs: Entry) -> Bool {
        switch (lhs.releaseDate.map(sortKey), rhs.releaseDate.map(sortKey)) {
        case let (left?, right?) where left != right:
            left > right
        case (.some, nil):
            true
        case (nil, .some):
            false
        default:
            mostPopularFirst(lhs, rhs)
        }
    }

    private static func mostPopularFirst(_ lhs: Entry, _ rhs: Entry) -> Bool {
        if lhs.popularity != rhs.popularity { return lhs.popularity > rhs.popularity }
        return lhs.tmdbId < rhs.tmdbId
    }

    private static func sortKey(_ date: TMDBPartialDate) -> Int {
        date.year * 10000 + (date.month ?? 0) * 100 + (date.day ?? 0)
    }
}
