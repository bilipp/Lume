//
//  TMDBPersonDetailsTests.swift
//  LumeTests
//
//  TMDB person pages: decoding of the person payload and its acting credits,
//  the English biography fallback, and the session cache. Every test talks to
//  its own fake host, so the suite runs in parallel with other TMDB stubs.
//

import Foundation
@testable import Lume
import Synchronization
import Testing

struct TMDBPersonDetailsTests {
    private nonisolated static let fullPerson = #"""
    {
      "id": 9101,
      "name": "Mara Ellison",
      "biography": "Mara Ellison is a fictional performer.",
      "birthday": "1971-04-12",
      "deathday": "2019-11-03",
      "place_of_birth": "Lindenfeld, Nowhere",
      "profile_path": "/mara.jpg",
      "known_for_department": "Acting",
      "also_known_as": ["M. Ellison"],
      "combined_credits": {
        "cast": [
          {"id": 501, "media_type": "movie", "title": "Harbor of Glass", "character": "Ines",
           "poster_path": "/harbor.jpg", "release_date": "2004-06-18", "popularity": 12.5,
           "genre_ids": [18, 53], "adult": false},
          {"id": 502, "media_type": "tv", "name": "The Quiet Valley", "character": "Dr. Holm",
           "poster_path": "/valley.jpg", "first_air_date": "2011-09-01", "popularity": 30.25,
           "genre_ids": [10767], "episode_count": 4},
          {"id": 503, "media_type": "movie", "title": "Velvet Night", "adult": true},
          {"id": 504, "media_type": "person", "name": "Someone Else"},
          {"id": 505, "title": "No Media Type"}
        ],
        "crew": [
          {"id": 506, "media_type": "movie", "title": "Directed Short", "job": "Director"}
        ]
      },
      "external_ids": {"imdb_id": "nm0000001", "instagram_id": "mara.fictional"}
    }
    """#

    private func client(host: String, language: String = "en-US", token: String? = "test-token") -> TMDBClient {
        TMDBClient(
            session: StubURLProtocol.makeSession(),
            token: token,
            language: language,
            baseURL: "https://\(host)/3"
        )
    }

    private func requests(_ host: String) -> [URLRequest] {
        StubURLProtocol.requests(host: host)
    }

    @Test func `decodes the person, acting credits and external ids`() async throws {
        let host = "person-decode.tmdb.test"
        StubURLProtocol.register(host: host) { _ in .init(body: Self.fullPerson) }

        let person = try await client(host: host).personDetails(9101)

        #expect(person.id == 9101)
        #expect(person.name == "Mara Ellison")
        #expect(person.biography == "Mara Ellison is a fictional performer.")
        #expect(person.birthday == TMDBPartialDate(year: 1971, month: 4, day: 12))
        #expect(person.deathday == TMDBPartialDate(year: 2019, month: 11, day: 3))
        #expect(person.placeOfBirth == "Lindenfeld, Nowhere")
        #expect(person.profilePath == "/mara.jpg")
        #expect(person.knownForDepartment == "Acting")
        #expect(person.imdbId == "nm0000001")
        #expect(person.instagramId == "mara.fictional")

        #expect(person.credits.map(\.tmdbId) == [501, 502])
        let movie = try #require(person.credits.first)
        #expect(movie.mediaType == .movie)
        #expect(movie.title == "Harbor of Glass")
        #expect(movie.character == "Ines")
        #expect(movie.posterPath == "/harbor.jpg")
        #expect(movie.releaseDate?.year == 2004)
        #expect(movie.popularity == 12.5)
        #expect(movie.genreIds == [18, 53])
        let show = try #require(person.credits.last)
        #expect(show.mediaType == .series)
        #expect(show.title == "The Quiet Valley")
        #expect(show.releaseDate == TMDBPartialDate(year: 2011, month: 9, day: 1))
        #expect(show.genreIds == [10767])

        let path = try #require(requests(host).first?.url)
        let query = try #require(URLComponents(url: path, resolvingAgainstBaseURL: false)?.queryItems)
        #expect(path.path == "/3/person/9101")
        #expect(query.contains(URLQueryItem(name: "append_to_response", value: "combined_credits,external_ids")))
        #expect(query.contains(URLQueryItem(name: "language", value: "en-US")))
    }

    @Test func `null, missing, empty and partial fields decode`() async throws {
        let host = "person-sparse.tmdb.test"
        StubURLProtocol.register(host: host) { _ in
            .init(body: #"""
            {
              "id": 9102,
              "name": "Tobin Rask",
              "biography": "  ",
              "birthday": "1958",
              "deathday": null,
              "place_of_birth": "",
              "profile_path": null,
              "combined_credits": {
                "cast": [
                  {"id": 601, "media_type": "movie", "title": "", "original_title": "Kalter Hafen",
                   "character": "", "poster_path": null, "release_date": "", "popularity": null},
                  {"id": 602, "media_type": "tv", "name": "Signal Lost", "first_air_date": "1999-13"},
                  {"id": 603, "media_type": "movie"},
                  {"media_type": "movie", "title": "No Id"},
                  "not an object"
                ]
              },
              "external_ids": {"imdb_id": "", "instagram_id": null}
            }
            """#)
        }

        let person = try await client(host: host).personDetails(9102)

        #expect(person.biography == nil)
        #expect(person.birthday == TMDBPartialDate(year: 1958))
        #expect(person.deathday == nil)
        #expect(person.placeOfBirth == nil)
        #expect(person.profilePath == nil)
        #expect(person.knownForDepartment == nil)
        #expect(person.imdbId == nil)
        #expect(person.instagramId == nil)
        #expect(person.credits.map(\.tmdbId) == [601, 602])

        let movie = try #require(person.credits.first)
        #expect(movie.title == "Kalter Hafen")
        #expect(movie.character == nil)
        #expect(movie.posterPath == nil)
        #expect(movie.releaseDate == nil)
        #expect(movie.popularity == 0)
        #expect(movie.genreIds.isEmpty)
        #expect(person.credits.last?.releaseDate == TMDBPartialDate(year: 1999))
        // English client: no second request for the empty biography.
        #expect(requests(host).count == 1)
    }

    @Test func `missing credits and external ids decode to an empty person`() async throws {
        let host = "person-bare.tmdb.test"
        StubURLProtocol.register(host: host) { _ in .init(body: #"{"name": "Ilse Varga"}"#) }

        let person = try await client(host: host).personDetails(9103)

        #expect(person.id == 9103)
        #expect(person.name == "Ilse Varga")
        #expect(person.credits.isEmpty)
        #expect(person.imdbId == nil)
    }

    @Test func `partial dates keep only the valid leading components`() {
        #expect(TMDBPartialDate("1980-07-21") == TMDBPartialDate(year: 1980, month: 7, day: 21))
        #expect(TMDBPartialDate("1980-07") == TMDBPartialDate(year: 1980, month: 7))
        #expect(TMDBPartialDate("1980-00-12") == TMDBPartialDate(year: 1980))
        #expect(TMDBPartialDate("1980-02-40") == TMDBPartialDate(year: 1980, month: 2))
        #expect(TMDBPartialDate("") == nil)
        #expect(TMDBPartialDate("soon") == nil)
        #expect(TMDBPartialDate(nil) == nil)
    }

    @Test func `an empty localized biography falls back to English`() async throws {
        let host = "person-fallback.tmdb.test"
        StubURLProtocol.register(host: host) { request in
            let language = request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?
                .queryItems?.first { $0.name == "language" }?.value
            if language == "en-US" {
                return .init(body: #"{"id": 9104, "biography": "An English biography."}"#)
            }
            return .init(body: #"{"id": 9104, "name": "Nele Brandt", "biography": ""}"#)
        }

        let person = try await client(host: host, language: "de-DE").personDetails(9104)

        #expect(person.biography == "An English biography.")
        let recorded = requests(host)
        #expect(recorded.count == 2)
        let english = try #require(recorded.last?.url)
        #expect(english.path == "/3/person/9104")
        #expect(english.query?.contains("append_to_response") == false)
    }

    @Test func `a localized biography skips the English request`() async throws {
        let host = "person-localized.tmdb.test"
        StubURLProtocol.register(host: host) { _ in
            .init(body: #"{"id": 9105, "name": "Nele Brandt", "biography": "Eine Biografie."}"#)
        }

        let person = try await client(host: host, language: "de-DE").personDetails(9105)

        #expect(person.biography == "Eine Biografie.")
        #expect(requests(host).count == 1)
    }

    @Test func `a failed English fallback still returns the person`() async throws {
        let host = "person-fallback-fails.tmdb.test"
        StubURLProtocol.register(host: host) { request in
            if request.url?.query?.contains("append_to_response") == true {
                return .init(body: #"{"id": 9106, "name": "Nele Brandt", "biography": ""}"#)
            }
            return .init(status: 500)
        }

        let person = try await client(host: host, language: "de-DE").personDetails(9106)

        #expect(person.name == "Nele Brandt")
        #expect(person.biography == nil)
        #expect(requests(host).count == 2)
    }

    @Test func `a failed person request throws`() async {
        let host = "person-fails.tmdb.test"
        StubURLProtocol.register(host: host) { _ in .init(status: 404) }

        await #expect(throws: TMDBError.self) {
            try await client(host: host).personDetails(9107)
        }
    }

    // MARK: - Cache

    @Test func `a second load comes from the cache`() async throws {
        let host = "person-cache.tmdb.test"
        StubURLProtocol.register(host: host) { _ in .init(body: Self.fullPerson) }
        let cache = PersonDetailsCache()
        let client = client(host: host)

        let first = try await cache.details(for: 9101, client: client)
        let second = try await cache.details(for: 9101, client: client)

        #expect(first?.name == "Mara Ellison")
        #expect(second == first)
        #expect(requests(host).count == 1)
    }

    @Test func `the cache is keyed by language`() async throws {
        let host = "person-cache-language.tmdb.test"
        StubURLProtocol.register(host: host) { _ in .init(body: Self.fullPerson) }
        let cache = PersonDetailsCache()

        _ = try await cache.details(for: 9101, client: client(host: host, language: "en-US"))
        _ = try await cache.details(for: 9101, client: client(host: host, language: "fr-FR"))

        #expect(requests(host).count == 2)
    }

    @Test func `a failed load is not cached`() async throws {
        let host = "person-cache-retry.tmdb.test"
        let attempts = AttemptCounter()
        StubURLProtocol.register(host: host) { _ in
            attempts.next() == 1 ? .init(status: 503) : .init(body: Self.fullPerson)
        }
        let cache = PersonDetailsCache()
        let client = client(host: host)

        await #expect(throws: TMDBError.self) {
            try await cache.details(for: 9101, client: client)
        }
        let retried = try await cache.details(for: 9101, client: client)

        #expect(retried?.name == "Mara Ellison")
        #expect(requests(host).count == 2)
    }

    @Test func `without a token the cache returns nil and makes no request`() async throws {
        let host = "person-cache-no-token.tmdb.test"
        StubURLProtocol.register(host: host) { _ in .init(body: Self.fullPerson) }
        let cache = PersonDetailsCache()

        let details = try await cache.details(for: 9101, client: client(host: host, token: nil))

        #expect(details == nil)
        #expect(requests(host).isEmpty)
    }
}

private final nonisolated class AttemptCounter: Sendable {
    private let count = Mutex(0)

    func next() -> Int {
        count.withLock { value in
            value += 1
            return value
        }
    }
}
