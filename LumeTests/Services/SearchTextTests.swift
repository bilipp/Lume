//
//  SearchTextTests.swift
//  LumeTests
//
//  Plain input/output vectors: LumeAndroid ports them one to one.
//

@testable import Lume
import Testing

struct SearchTextTests {
    @Test(arguments: [
        ("Amélie", "amelie"),
        ("Ame\u{301}lie", "amelie"),
        ("Straße", "strasse"),
        ("STRASSE", "strasse"),
        ("Søren", "soren"),
        ("ØRSTED", "orsted"),
        ("Łódź", "lodz"),
        ("Æon", "aeon"),
        ("Œuvre", "oeuvre"),
        ("Đorđe", "dorde"),
        ("Dr. House", "dr house"),
        ("L’Été", "lete"),
        ("Grey's Harbour", "greys harbour"),
        ("Grey’s Harbour", "greys harbour"),
        ("Greys Harbour", "greys harbour"),
        ("Rock ʼn´ Roll", "rock n roll"),
        ("‘Quoted’ `Title`", "quoted title"),
        ("V.E.L.O.", "v e l o"),
        ("Spider-Man", "spider man"),
        ("İstanbul", "istanbul"),
        ("ＡＢＣ　１２３", "abc 123"),
        ("مُحَمَّد عـربي", "محمد عربي"),
        ("東京 ラブストーリー", "東京 ラブストーリー"),
        ("김치 Show", "김치 show"),
        ("नमस्ते दुनिया", "नमस्ते दुनिया"),
        ("  Movie:  The — Sequel!! ", "movie the sequel"),
        ("...!?", ""),
        ("", "")
    ])
    func fold(input: String, expected: String) {
        #expect(SearchText.fold(input) == expected)
    }

    @Test(arguments: [
        ("Dr. House", ["dr", "house"]),
        ("house  dr", ["house", "dr"]),
        ("V.E.L.O.", ["velo"]),
        ("V.E.L.O", ["velo"]),
        ("v.e.l.o. 2017", ["velo", "2017"]),
        ("Spider-Man", ["spider", "man"]),
        ("Mr.Kestrel", ["mr", "kestrel"]),
        ("A-1", ["a", "1"]),
        ("Grey’s", ["greys"]),
        ("...!?", []),
        ("", [])
    ])
    func `query words`(query: String, expected: [String]) {
        #expect(SearchText.queryWords(query) == expected)
    }

    @Test(arguments: [
        ("Dr. House", "Dr House", true),
        ("Dr. House", "House Dr", true),
        ("Dr. House", "dr. house md", false),
        ("Amélie", "AMELIE", true),
        ("Amelie", "Amélie", true),
        ("Straße der Stadt", "strasse", true),
        ("Søren", "soren", true),
        ("Łódź Nights", "lodz", true),
        ("L’Été", "l'ete", true),
        ("Grey’s Harbour", "greys", true),
        ("Greys Harbour", "Grey's", true),
        ("V.E.L.O.", "velo", true),
        ("VELO", "V.E.L.O.", true),
        ("Spider-Man", "spiderman", true),
        ("Spider-Man", "spider man", true),
        ("Spider-Man", "man spider", true),
        ("The Hous", "house", false),
        ("Morning News", "news morn", true),
        ("東京 ラブストーリー", "ラブ", true),
        ("Any Title", "", true),
        ("Any Title", "...!?", true)
    ])
    func matches(title: String, query: String, expected: Bool) {
        #expect(SearchText.matches(title, words: SearchText.queryWords(query)) == expected)
    }

    @Test func `pre-folded words match like the raw query`() {
        let words = SearchText.queryWords("house DR.")
        #expect(SearchText.matches("Dr. House", words: words))
        #expect(!SearchText.matches("Dr. Wren", words: words))
        #expect(SearchText.matches("Anything", words: []))
    }

    @Test func `language search ignores accents and keeps the code prefix`() {
        let norwegian = { (query: String) in PreferredLanguageCatalog.search(query).contains { $0.code == "nb" } }
        #expect(norwegian("bokmal"))
        #expect(norwegian("BOKMÅL"))
        #expect(norwegian("nb"))
        #expect(PreferredLanguageCatalog.search("...").isEmpty)
    }

    @Test(arguments: [
        ("abc", 0),
        ("abcd", 1),
        ("abcdefg", 1),
        ("abcdefgh", 2),
        ("interstellar", 2),
        ("2049", 0),
        ("1999abc", 1),
        ("東京タワー", 0),
        ("ラブストーリー", 0),
        ("김치찌개찌개", 0)
    ])
    func `allowed edits`(word: String, expected: Int) {
        #expect(SearchText.allowedEdits(for: word) == expected)
    }

    @Test(arguments: [
        ("house", "house", 1, 0),
        ("house", "hose", 1, 1),
        ("house", "houses", 1, 1),
        ("house", "horse", 1, 1),
        ("house", "hosue", 1, 1),
        ("matrix", "matirx", 1, 1),
        ("interstellar", "intersteller", 2, 1),
        ("interstellar", "intrstelar", 2, 2),
        ("kitten", "sitting", 3, 3),
        ("", "abc", 3, 3)
    ] as [(String, String, Int, Int)])
    func `edit distance within limit`(lhs: String, rhs: String, limit: Int, expected: Int) {
        #expect(editDistance(lhs, rhs, limit: limit) == expected)
        #expect(editDistance(rhs, lhs, limit: limit) == expected)
    }

    @Test(arguments: [
        ("house", "hues", 1),
        ("kitten", "sitting", 2),
        ("ca", "abc", 2),
        ("interstellar", "stellar", 2),
        ("abc", "abd", 0)
    ] as [(String, String, Int)])
    func `edit distance over limit is nil`(lhs: String, rhs: String, limit: Int) {
        #expect(editDistance(lhs, rhs, limit: limit) == nil)
        #expect(editDistance(rhs, lhs, limit: limit) == nil)
    }

    private func editDistance(_ lhs: String, _ rhs: String, limit: Int) -> Int? {
        let distance = BoundedEditDistance(maxLength: max(lhs.unicodeScalars.count, rhs.unicodeScalars.count))
        defer { distance.deallocate() }
        let lhs = lhs.unicodeScalars.map(\.value)
        let rhs = rhs.unicodeScalars.map(\.value)
        return lhs.withUnsafeBufferPointer { lhs in
            rhs.withUnsafeBufferPointer { rhs in distance.measure(lhs, rhs, limit: limit) }
        }
    }
}
