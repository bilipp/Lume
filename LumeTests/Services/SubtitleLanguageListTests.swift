//
//  SubtitleLanguageListTests.swift
//  LumeTests
//
//  The device-built language list the subtitle language picker falls back to
//  when OpenSubtitles has none: it must use the same bare lowercase codes the
//  shared selection stores, so a pick there still filters Bazarr.
//

import Foundation
@testable import Lume
import Testing

struct SubtitleLanguageListTests {
    private let languages = SubtitleLanguageList.deviceLanguages(locale: Locale(identifier: "en"))

    @Test func `the list is not empty and holds English and German`() {
        #expect(!languages.isEmpty)
        let names = Dictionary(uniqueKeysWithValues: languages.map { ($0.code, $0.name) })
        #expect(names["en"] == "English")
        #expect(names["de"] == "German")
    }

    @Test func `codes are unique`() {
        let codes = languages.map(\.code)
        #expect(Set(codes).count == codes.count)
    }

    @Test func `codes match the stored selection format`() {
        for language in languages {
            #expect(language.code.count == 2)
            #expect(language.code == language.code.lowercased())
            let isLetters = language.code.allSatisfy(\.isLetter)
            #expect(isLetters)
            #expect(!language.name.isEmpty)
        }
    }

    @Test func `entries are sorted by their localized name`() {
        let names = languages.map(\.name)
        let english = Locale(identifier: "en")
        let sorted = names.sorted { $0.compare($1, locale: english) == .orderedAscending }
        #expect(names == sorted)
    }
}
