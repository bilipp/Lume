//
//  SearchVocabularyTests.swift
//  LumeTests
//

import Foundation
@testable import Lume
import Testing

struct SearchVocabularyTests {
    private static let names = [
        "Søren and the Lighthouse",
        "Grey’s Station",
        "Grey's Station: Night Shift",
        "Spider-Man Returns",
        "V.E.L.O. Night",
        "Amélie Garden",
        "The House of Glass",
        "House Rules",
        "Haunted House",
        "Hawse Pipe",
        "Lighthouses of the North",
        "Lighthouses at Dawn",
        "Mouse Trap",
        "Cats",
        "東京 Nights",
        "2024 --- 1080p",
        String(repeating: "x", count: 41)
    ]

    private static let rowCounts = SearchVocabulary.RowCounts(movies: 12, series: 3, liveStreams: 2)
    private static let builtAt = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private static func vocabulary(maxWords: Int = SearchVocabulary.maxWords) -> SearchVocabulary {
        SearchVocabulary.build(names: names, rowCounts: rowCounts, builtAt: builtAt, maxWords: maxWords)
    }

    // MARK: - Content

    @Test func `counts folded words`() {
        let vocabulary = Self.vocabulary()
        #expect(vocabulary.occurrences(of: "house") == 3)
        #expect(vocabulary.occurrences(of: "greys") == 2)
        #expect(vocabulary.occurrences(of: "spiderman") == 1)
        #expect(vocabulary.occurrences(of: "spider") == 1)
        #expect(vocabulary.occurrences(of: "velo") == 1)
        #expect(vocabulary.occurrences(of: "soren") == 1)
        #expect(vocabulary.occurrences(of: "amelie") == 1)
        #expect(vocabulary.occurrences(of: "1080p") == 1)
    }

    @Test func `skips numbers punctuation long and CJK tokens`() {
        let vocabulary = Self.vocabulary()
        #expect(vocabulary.occurrences(of: "2024") == 0)
        #expect(vocabulary.occurrences(of: "") == 0)
        #expect(vocabulary.occurrences(of: String(repeating: "x", count: 41)) == 0)
        #expect(vocabulary.occurrences(of: "東京") == 0)
        #expect(vocabulary.occurrences(of: "nights") == 1)
        #expect(vocabulary.occurrences(of: "man") == 0)
    }

    @Test func `drops the rarest words past the bound`() {
        let vocabulary = Self.vocabulary(maxWords: 2)
        #expect(vocabulary.wordCount == 2)
        #expect(vocabulary.occurrences(of: "house") == 3)
        #expect(vocabulary.occurrences(of: "soren") == 0)
    }

    // MARK: - File

    @Test func `round trips through the file`() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("words.bin")
        let vocabulary = Self.vocabulary()

        try vocabulary.write(to: url)
        let loaded = try #require(SearchVocabulary.load(from: url))

        #expect(loaded == vocabulary)
        #expect(loaded.rowCounts == Self.rowCounts)
        #expect(loaded.builtAt == Self.builtAt)
        #expect(loaded.corrections(for: "hosue") == ["house"])
    }

    @Test func `missing file is no list`() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).bin")
        #expect(SearchVocabulary.load(from: url) == nil)
    }

    @Test func `empty list round trips`() {
        let empty = SearchVocabulary.build(names: [String](), rowCounts: Self.rowCounts, builtAt: Self.builtAt)
        #expect(SearchVocabulary(fileData: empty.fileData()) == empty)
        #expect(empty.corrections(for: "house").isEmpty)
    }

    @Test func `truncated file is no list`() {
        let data = Self.vocabulary().fileData()
        for length in [0, 3, 40, data.count / 2, data.count - 1] {
            #expect(SearchVocabulary(fileData: data.prefix(length)) == nil)
        }
        #expect(SearchVocabulary(fileData: data + Data([0])) == nil)
    }

    @Test func `corrupt file is no list`() {
        let data = Self.vocabulary().fileData()
        for index in [0, 20, 70, data.count / 2, data.count - 1] {
            var corrupt = data
            corrupt[index] ^= 0xFF
            #expect(SearchVocabulary(fileData: corrupt) == nil)
        }
    }

    @Test func `other version is no list`() {
        var data = Self.vocabulary().fileData()
        data[4] = UInt8(truncatingIfNeeded: SearchVocabulary.fileVersion + 1)
        #expect(SearchVocabulary(fileData: data) == nil)
    }

    @Test func `garbage is no list`() {
        let garbage = Data((0 ..< 4096).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        #expect(SearchVocabulary(fileData: garbage) == nil)
    }

    // MARK: - Spellings

    @Test(arguments: [
        ("soren", ["Søren"]),
        ("ore", ["Søren"]),
        ("spiderman", ["Spider-Man"]),
        ("velo", ["V.E.L.O"])
    ])
    func `spellings plain search misses`(word: String, expected: [String]) {
        #expect(Self.vocabulary().spellings(containing: word) == expected)
    }

    @Test func `spellings keep each apostrophe`() {
        #expect(Set(Self.vocabulary().spellings(containing: "greys")) == ["Grey’s", "Grey's"])
    }

    @Test(arguments: ["spider", "amelie", "house", "grey", "", "zzzz"])
    func `no spellings when plain search finds them`(word: String) {
        #expect(Self.vocabulary().spellings(containing: word).isEmpty)
    }

    // MARK: - Corrections

    @Test(arguments: [
        ("hosue", ["house"]),
        ("huose", ["house"]),
        ("hause", ["house", "hawse"]),
        ("lighthose", ["lighthouse", "lighthouses"]),
        ("spidreman", ["spiderman"]),
        ("ameli", ["amelie"])
    ])
    func `corrects typos`(word: String, expected: [String]) {
        #expect(Self.vocabulary().corrections(for: word) == expected)
    }

    @Test(arguments: [
        ("nouse", ["house", "mouse"]),
        ("jouse", ["house", "mouse"])
    ])
    func `corrects a wrong first letter`(word: String, expected: [String]) {
        #expect(Self.vocabulary().corrections(for: word) == expected)
    }

    @Test func `corrects the first two letters swapped`() {
        #expect(Self.vocabulary().corrections(for: "ohuse") == ["house"])
    }

    @Test func `prefers the same first letter at the same distance`() {
        let names = ["Hole Story", "Hole Rising", "Hole Garden", "Bolt Story"]
        let vocabulary = SearchVocabulary.build(names: names, rowCounts: Self.rowCounts, builtAt: Self.builtAt)
        #expect(vocabulary.occurrences(of: "hole") > vocabulary.occurrences(of: "bolt"))
        #expect(vocabulary.corrections(for: "bole") == ["bolt", "hole"])
    }

    @Test func `never corrects a word to itself`() {
        #expect(Self.vocabulary().corrections(for: "house") == ["mouse"])
    }

    @Test(arguments: [
        "cts", // under 4 characters
        "cat",
        "東京",
        "2025",
        "",
        "zebra"
    ])
    func `no corrections`(word: String) {
        #expect(Self.vocabulary().corrections(for: word).isEmpty)
    }

    @Test func `spellings of a word are the ones plain search misses`() {
        let vocabulary = Self.vocabulary()
        #expect(vocabulary.spellings(of: "spiderman") == ["Spider-Man"])
        #expect(vocabulary.spellings(of: "soren") == ["Søren"])
        #expect(vocabulary.spellings(of: "house").isEmpty)
        #expect(vocabulary.spellings(of: "sore").isEmpty)
    }

    @Test func `corrections are capped at three`() {
        let names = ["Bard", "Bark", "Barn", "Bars", "Bart"]
        let vocabulary = SearchVocabulary.build(names: names, rowCounts: Self.rowCounts, builtAt: Self.builtAt)
        #expect(vocabulary.corrections(for: "barx").count == 3)
    }
}
