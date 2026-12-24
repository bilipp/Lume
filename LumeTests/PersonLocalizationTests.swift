//
//  PersonLocalizationTests.swift
//  LumeTests
//
//  Every user-facing string of the actor pages, asserted present and
//  translated in all shipping locales. The tvOS-only keys never compile into
//  the iOS test host, so the catalog is read directly rather than resolved.
//

import Foundation
@testable import Lume
import Testing

@Suite("Person localization")
struct PersonLocalizationTests {
    static let keys = [
        "person.age",
        "person.ageAtDeath",
        "person.biography",
        "person.birthplace",
        "person.born",
        "person.cast.hint",
        "person.department.acting",
        "person.department.art",
        "person.department.camera",
        "person.department.costume",
        "person.department.creator",
        "person.department.crew",
        "person.department.directing",
        "person.department.editing",
        "person.department.lighting",
        "person.department.production",
        "person.department.sound",
        "person.department.visualEffects",
        "person.department.writing",
        "person.died",
        "person.error",
        "person.movies",
        "person.noBiography",
        "person.noCredits",
        "person.noLibraryTitles",
        "person.notInLibrary",
        "person.series"
    ]

    @Test func `every person string is translated in every shipping locale`() throws {
        let catalog = try StringCatalog.localizable()
        for key in Self.keys {
            expectTranslatedEverywhere(key, in: catalog)
        }
    }

    @Test func `the list covers every person key in the catalog`() throws {
        let catalog = try StringCatalog.localizable()
        let catalogKeys = Set(catalog.keys.filter { $0.hasPrefix("person.") })
        #expect(catalogKeys == Set(Self.keys))
    }
}
