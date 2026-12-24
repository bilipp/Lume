//
//  PersonPageFormatTests.swift
//  LumeTests
//

import Foundation
@testable import Lume
import Testing

struct PersonPageFormatTests {
    private let english = Locale(identifier: "en_US_POSIX")

    @Test func `formats dates at their precision`() {
        #expect(PersonPageFormat.date(TMDBPartialDate(year: 1950), locale: english) == "1950")
        #expect(PersonPageFormat.date(TMDBPartialDate(year: 1950, month: 5), locale: english) == "May 1950")
        #expect(PersonPageFormat.date(TMDBPartialDate(year: 1950, month: 5, day: 12), locale: english) == "May 12, 1950")
    }

    @Test func `an imdb link needs a person id`() {
        #expect(PersonPageFormat.imdbURL("nm0000001")?.absoluteString == "https://www.imdb.com/name/nm0000001/")
        #expect(PersonPageFormat.imdbURL(nil) == nil)
        #expect(PersonPageFormat.imdbURL("") == nil)
        #expect(PersonPageFormat.imdbURL("tt0000001") == nil)
        #expect(PersonPageFormat.imdbURL("nm1/../x") == nil)
    }

    @Test func `an instagram link needs a plain handle`() {
        #expect(PersonPageFormat.instagramURL("fabricated.actor_1")?.absoluteString == "https://www.instagram.com/fabricated.actor_1/")
        #expect(PersonPageFormat.instagramURL(nil) == nil)
        #expect(PersonPageFormat.instagramURL("") == nil)
        #expect(PersonPageFormat.instagramURL("a/b") == nil)
        #expect(PersonPageFormat.instagramURL("name?x=1") == nil)
    }

    @Test func `maps known departments only`() {
        #expect(PersonPageFormat.departmentKey("Acting") == "person.department.acting")
        #expect(PersonPageFormat.departmentKey("Costume & Make-Up") == "person.department.costume")
        #expect(PersonPageFormat.departmentKey("Something New") == nil)
    }
}
