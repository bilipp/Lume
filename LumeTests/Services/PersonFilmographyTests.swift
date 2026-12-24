//
//  PersonFilmographyTests.swift
//  LumeTests
//

import Foundation
@testable import Lume
import Testing

struct PersonFilmographyTests {
    private func credit(
        _ id: Int,
        _ type: TMDBPersonCredit.MediaType = .movie,
        title: String? = nil,
        character: String? = nil,
        poster: String? = nil,
        date: String? = nil,
        popularity: Double = 1,
        genres: [Int] = []
    ) -> TMDBPersonCredit {
        TMDBPersonCredit(
            tmdbId: id,
            mediaType: type,
            title: title ?? "Title \(id)",
            character: character,
            posterPath: poster,
            releaseDate: TMDBPartialDate(date),
            popularity: popularity,
            genreIds: genres
        )
    }

    private func build(
        _ credits: [TMDBPersonCredit],
        movies: Set<Int> = [],
        series: Set<Int> = [],
        libraryOnly: Bool = false
    ) -> PersonFilmography {
        PersonFilmography(credits: credits, libraryMovieIDs: movies, librarySeriesIDs: series, libraryOnly: libraryOnly)
    }

    @Test func `library titles come first newest first then others by popularity`() {
        let filmography = build([
            credit(1, date: "2001-05-01", popularity: 90),
            credit(2, date: "2015-01-01", popularity: 2),
            credit(3, date: "2015-03", popularity: 1),
            credit(4, popularity: 50),
            credit(5, date: "1990", popularity: 70),
            credit(6, date: "2020-01-01", popularity: 10)
        ], movies: [2, 3, 4, 5])

        #expect(filmography.movies.map(\.tmdbId) == [3, 2, 5, 4, 1, 6])
        #expect(filmography.movies.map(\.isInLibrary) == [true, true, true, true, false, false])
        #expect(filmography.series.isEmpty)
    }

    @Test func `movies and series stay apart even with the same ID`() {
        let filmography = build([
            credit(7, .movie, title: "Film Seven"),
            credit(7, .series, title: "Show Seven")
        ], series: [7])

        #expect(filmography.movies.map(\.title) == ["Film Seven"])
        #expect(filmography.movies.first?.isInLibrary == false)
        #expect(filmography.series.map(\.title) == ["Show Seven"])
        #expect(filmography.series.first?.isInLibrary == true)
    }

    @Test func `several credits for one title merge`() {
        let filmography = build([
            credit(8, .series, character: "Ada", popularity: 3),
            credit(9, .series, character: "Bo"),
            credit(8, .series, character: " Ada ", poster: "/eight.jpg", date: "2012-02-02", popularity: 9),
            credit(8, .series, character: "Clara (voice)"),
            credit(8, .series, character: "")
        ])

        let merged = filmography.series.first { $0.tmdbId == 8 }
        #expect(filmography.series.count == 2)
        #expect(merged?.character == "Ada, Clara (voice)")
        #expect(merged?.posterPath == "/eight.jpg")
        #expect(merged?.releaseDate == TMDBPartialDate(year: 2012, month: 2, day: 2))
        #expect(merged?.popularity == 9)
    }

    @Test func `merged title without characters has none`() {
        let filmography = build([credit(10), credit(10, character: "  ")])
        #expect(filmography.movies.count == 1)
        #expect(filmography.movies.first?.character == nil)
    }

    @Test func `each row is capped at thirty with library titles kept`() {
        let movieCredits = (1 ... 40).map { credit($0, popularity: Double($0)) }
        let seriesCredits = (101 ... 135).map { credit($0, .series, popularity: Double($0)) }
        let filmography = build(movieCredits + seriesCredits, movies: [1, 2])

        #expect(filmography.movies.count == PersonFilmography.maximumEntriesPerRow)
        #expect(filmography.series.count == PersonFilmography.maximumEntriesPerRow)
        #expect(Array(filmography.movies.prefix(3).map(\.tmdbId)) == [2, 1, 40])
        #expect(filmography.series.first?.tmdbId == 135)
    }

    @Test func `talk and news series are dropped unless in the library`() {
        let filmography = build([
            credit(20, .series, popularity: 99, genres: [35, 10767]),
            credit(21, .series, popularity: 98, genres: [10763]),
            credit(22, .series, popularity: 97, genres: [10767]),
            credit(23, .series, popularity: 1, genres: [18]),
            credit(10767, .movie, genres: [10767])
        ], series: [22])

        #expect(filmography.series.map(\.tmdbId) == [22, 23])
        #expect(filmography.movies.map(\.tmdbId) == [10767])
    }

    @Test func `library only keeps just library titles`() {
        let filmography = build([
            credit(30, date: "2000-01-01"),
            credit(31, popularity: 100),
            credit(32, .series, genres: [10767]),
            credit(33, .series)
        ], movies: [30], series: [32], libraryOnly: true)

        #expect(filmography.movies.map(\.tmdbId) == [30])
        #expect(filmography.series.map(\.tmdbId) == [32])
        #expect(filmography.movies.map(\.isInLibrary) == [true])
    }

    @Test func `no credits means empty rows`() {
        let filmography = build([], movies: [1], series: [2])
        #expect(filmography.movies.isEmpty)
        #expect(filmography.series.isEmpty)
    }
}

struct PersonAgeTests {
    private static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        return calendar
    }

    private func day(_ year: Int, _ month: Int, _ day: Int) -> Date {
        Self.calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12)) ?? .distantPast
    }

    private func age(_ birth: String?, _ death: String? = nil, on now: Date) -> Int? {
        PersonAge.years(
            birthday: TMDBPartialDate(birth),
            deathday: TMDBPartialDate(death),
            now: now,
            calendar: Self.calendar
        )
    }

    @Test func `age today counts only reached birthdays`() {
        #expect(age("1980-06-15", on: day(2026, 6, 14)) == 45)
        #expect(age("1980-06-15", on: day(2026, 6, 15)) == 46)
        #expect(age("1980-06-15", on: day(2026, 12, 24)) == 46)
        #expect(age("1980-12-31", on: day(2026, 1, 1)) == 45)
    }

    @Test func `age at death ignores today`() {
        #expect(age("1931-02-08", "1955-09-30", on: day(2026, 12, 24)) == 24)
        #expect(age("1931-10-08", "1955-09-30", on: day(2026, 12, 24)) == 23)
    }

    @Test func `leap day birthday is reached on first of march in other years`() {
        #expect(age("2000-02-29", on: day(2023, 2, 28)) == 22)
        #expect(age("2000-02-29", on: day(2023, 3, 1)) == 23)
        #expect(age("2000-02-29", on: day(2024, 2, 28)) == 23)
        #expect(age("2000-02-29", on: day(2024, 2, 29)) == 24)
        #expect(age("1960-02-29", "2021-02-28", on: day(2026, 1, 1)) == 60)
    }

    @Test func `missing or partial birth date has no age`() {
        let now = day(2026, 12, 24)
        #expect(age(nil, on: now) == nil)
        #expect(age("", on: now) == nil)
        #expect(age("1950", on: now) == nil)
        #expect(age("1950-05", on: now) == nil)
        #expect(age("not-a-date", on: now) == nil)
        #expect(age("1950-02-30", on: now) == nil)
        #expect(age("1951-02-29", on: now) == nil)
    }

    @Test func `partial death date has no age rather than A guess`() {
        let now = day(2026, 12, 24)
        #expect(age("1950-05-05", "2010", on: now) == nil)
        #expect(age("1950-05-05", "2010-07", on: now) == nil)
    }

    @Test func `birth after now has no age`() {
        #expect(age("2030-01-01", on: day(2026, 12, 24)) == nil)
        #expect(age("2026-12-24", on: day(2026, 12, 24)) == 0)
    }
}
