//
//  PlayerCompanionDetailsContentTests.swift
//  LumeTests
//
//  The portrait player's details pane data: what the catalog stores about a
//  movie, and what the recording server reported about a recording.
//

import Foundation
@testable import Lume
import SwiftData
import Testing

struct PlayerCompanionDetailsContentTests {
    private func makeWorld(_ configure: (Movie, ModelContext) -> Void) throws -> (ModelContext, Movie) {
        let container = try makeTestContainer()
        let context = ModelContext(container)
        let playlist = Playlist(
            name: "Test", serverURL: "http://example.com:8080", username: "user", password: "pass"
        )
        context.insert(playlist)
        let movie = Movie(id: "\(playlist.id.uuidString)-movie-7", streamId: 7, name: "The Quiet Orchard")
        context.insert(movie)
        configure(movie, context)
        try context.save()
        return (context, movie)
    }

    @Test func `movie details map every stored field`() throws {
        let (context, movie) = try makeWorld { movie, context in
            movie.releaseDate = "2014-05-02"
            movie.durationSecs = 6300
            movie.rating = 7.4
            movie.plot = "  A gardener keeps a secret.  "
            movie.actors = "Ignored Name"
            for (order, name) in [(1, "Mara Velden"), (0, "Tomas Reiher")] {
                context.insert(CastMember(
                    id: "\(movie.id)-cast-\(order)", tmdbPersonId: order, name: name, order: order, movie: movie
                ))
            }
        }

        let details = try #require(PlayerCompanionDetailsLoader.movieDetails(for: .movie(movie.id), in: context))

        #expect(details.title == "The Quiet Orchard")
        #expect(details.year == "2014")
        #expect(details.durationSecs == 6300)
        #expect(details.rating == 7.4)
        #expect(details.synopsis == "A gardener keeps a secret.")
        #expect(details.cast == ["Tomas Reiher", "Mara Velden"])
    }

    @Test func `missing movie fields are omitted`() throws {
        let (context, movie) = try makeWorld { movie, _ in
            movie.plot = "   "
            movie.durationSecs = 0
        }

        let details = try #require(PlayerCompanionDetailsLoader.movieDetails(for: .movie(movie.id), in: context))

        #expect(details.year == nil)
        #expect(details.durationSecs == nil)
        #expect(details.rating == nil)
        #expect(details.synopsis == nil)
        #expect(details.cast.isEmpty)
    }

    @Test func `provider actors stand in for missing cast`() throws {
        let (context, movie) = try makeWorld { movie, _ in
            movie.actors = "Ada Lindqvist, , Pell Marrow "
        }

        let details = try #require(PlayerCompanionDetailsLoader.movieDetails(for: .movie(movie.id), in: context))

        #expect(details.cast == ["Ada Lindqvist", "Pell Marrow"])
    }

    @Test func `year falls back to the name`() throws {
        let (context, movie) = try makeWorld { movie, _ in
            movie.name = "The Quiet Orchard (2009)"
        }

        let details = try #require(PlayerCompanionDetailsLoader.movieDetails(for: .movie(movie.id), in: context))

        #expect(details.year == "2009")
    }

    @Test func `no details for other refs or unknown movies`() throws {
        let (context, movie) = try makeWorld { _, _ in }

        #expect(PlayerCompanionDetailsLoader.movieDetails(for: .episode(movie.id), in: context) == nil)
        #expect(PlayerCompanionDetailsLoader.movieDetails(for: .movie("\(UUID().uuidString)-movie-7"), in: context) == nil)
    }

    @Test func `no details for a movie in a hidden category`() throws {
        let (context, movie) = try makeWorld { movie, _ in
            movie.categoryId = "cat-hidden"
            movie.plot = "A gardener keeps a secret."
        }
        let restriction = ContentRestriction(hiddenCategoryIDs: ["cat-hidden"])

        #expect(PlayerCompanionDetailsLoader.movieDetails(
            for: .movie(movie.id), restriction: restriction, in: context
        ) == nil)
        #expect(PlayerCompanionDetailsLoader.movieDetails(
            for: .movie(movie.id), restriction: ContentRestriction(), in: context
        ) != nil)
    }

    // MARK: - Recordings

    private func recording(id: String, title: String, description: String?) -> ServerRecording {
        ServerRecording(
            id: RecordingID(rawValue: id),
            title: title,
            channelName: "Channel One",
            programmeDescription: description,
            start: .now,
            end: .now.addingTimeInterval(3600),
            status: .completed,
            createdAt: .now
        )
    }

    private func media(for recording: ServerRecording, namespace: String?) throws -> PlayableMedia {
        try PlayableMedia.recording(
            recording,
            playback: RecordingPlayback(url: #require(URL(string: "http://example.com/rec.m3u8"))),
            progressNamespace: namespace,
            startTime: 0
        )
    }

    @Test(arguments: [nil, "dispatcharr-00000000-0000-0000-0000-000000000001"])
    func `recording details come from the matching recording`(namespace: String?) throws {
        let playing = recording(id: "42", title: "Evening Bulletin", description: "Headlines of the day.")
        let other = recording(id: "43", title: "Morning Show", description: "Wake up.")

        let details = try #require(PlayerCompanionDetailsLoader.recordingDetails(
            for: media(for: playing, namespace: namespace), among: [other, playing], namespace: namespace
        ))

        #expect(details.title == "Evening Bulletin")
        #expect(details.synopsis == "Headlines of the day.")
        #expect(details.year == nil)
        #expect(details.cast.isEmpty)
    }

    @Test func `recording missing from the list keeps the media title`() throws {
        let playing = recording(id: "42", title: "Evening Bulletin", description: "Headlines of the day.")

        let details = try #require(PlayerCompanionDetailsLoader.recordingDetails(
            for: media(for: playing, namespace: nil), among: [], namespace: nil
        ))

        #expect(details.title == "Evening Bulletin")
        #expect(details.synopsis == nil)
    }

    @Test func `no recording details for a movie`() throws {
        let media = try PlayableMedia(
            id: "m", url: #require(URL(string: "http://example.com/m.mkv")), title: "The Quiet Orchard",
            subtitle: nil, posterURL: nil, kind: .vod, startTime: 0, contentRef: .movie("m")
        )

        #expect(PlayerCompanionDetailsLoader.recordingDetails(for: media, among: [], namespace: nil) == nil)
    }
}
