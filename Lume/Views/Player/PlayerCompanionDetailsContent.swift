//
//  PlayerCompanionDetailsContent.swift
//  Lume
//
//  The data behind the portrait player's details pane: what the catalog
//  already stores about the playing movie, or what the recording server last
//  reported about the playing recording. Never fetches metadata during
//  playback; a field nothing stored is simply absent.
//

import Foundation
import SwiftData

nonisolated struct PlayerCompanionDetails: Equatable {
    let title: String
    let year: String?
    let durationSecs: Int?
    let rating: Double?
    let synopsis: String?
    /// Cast names, top-billed first.
    let cast: [String]

    init(
        title: String,
        year: String? = nil,
        durationSecs: Int? = nil,
        rating: Double? = nil,
        synopsis: String? = nil,
        cast: [String] = []
    ) {
        self.title = title
        self.year = year
        self.durationSecs = durationSecs
        self.rating = rating
        self.synopsis = synopsis
        self.cast = cast
    }
}

nonisolated extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}

nonisolated extension PlayerCompanionDetails {
    init(_ movie: Movie) {
        let cast = movie.castMembers.sorted { $0.order < $1.order }.map(\.name).filter { !$0.isEmpty }
        self.init(
            title: movie.name,
            year: DetailFormat.year(releaseDate: movie.releaseDate, name: movie.name),
            durationSecs: movie.durationSecs.flatMap { $0 > 0 ? $0 : nil },
            rating: movie.rating > 0 ? movie.rating : nil,
            synopsis: Self.nonEmpty(movie.plot),
            cast: cast.isEmpty ? Self.names(fromActors: movie.actors) : cast
        )
    }

    /// The provider's comma-separated actor list, for a movie TMDB never
    /// enriched with cast.
    private static func names(fromActors actors: String?) -> [String] {
        (actors ?? "")
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    fileprivate static func nonEmpty(_ text: String?) -> String? {
        text?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
    }
}

nonisolated enum PlayerCompanionDetailsLoader {
    private static let movieProperties: [PartialKeyPath<Movie>] = [
        \.id, \.name, \.categoryId, \.releaseDate, \.durationSecs, \.rating, \.plot, \.actors
    ]

    /// `movieDetails(for:in:)` on a context of its own, off the main actor.
    @concurrent
    static func load(
        for ref: PlayableMedia.ContentRef,
        restriction: ContentRestriction = ContentRestriction(),
        container: ModelContainer
    ) async -> PlayerCompanionDetails? {
        movieDetails(for: ref, restriction: restriction, in: ModelContext(container))
    }

    /// The stored details of the movie `ref` names; `nil` for anything but a
    /// movie, a movie that is gone, one no installed playlist owns, or one in a
    /// category `restriction` hides.
    static func movieDetails(
        for ref: PlayableMedia.ContentRef,
        restriction: ContentRestriction = ContentRestriction(),
        in context: ModelContext
    ) -> PlayerCompanionDetails? {
        guard case let .movie(id) = ref,
              PlaylistOwner.playlist(forPrefixedID: id, in: context) != nil
        else { return nil }
        var descriptor = FetchDescriptor<Movie>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        descriptor.propertiesToFetch = movieProperties
        descriptor.relationshipKeyPathsForPrefetching = [\.castMembers]
        guard let movie = try? context.fetch(descriptor).first,
              !restriction.hides(categoryID: movie.categoryId)
        else { return nil }
        return PlayerCompanionDetails(movie)
    }

    /// The playing recording's programme title and description, from the
    /// recordings the store already holds in memory. `recordings` and
    /// `namespace` are `RecordingServerStore`'s list and its active server's
    /// `progressNamespace`. Falls back to the title the media carries when the
    /// list no longer has the recording; `nil` for anything but a recording.
    static func recordingDetails(
        for media: PlayableMedia,
        among recordings: [ServerRecording],
        namespace: String?
    ) -> PlayerCompanionDetails? {
        guard case let .recording(identifier) = media.contentRef else { return nil }
        let recording = recordings.first {
            RecordingProgressStore.identifier(for: $0.id, namespace: namespace) == identifier
        }
        return PlayerCompanionDetails(
            title: recording?.title ?? media.title,
            synopsis: PlayerCompanionDetails.nonEmpty(recording?.programmeDescription)
        )
    }
}
