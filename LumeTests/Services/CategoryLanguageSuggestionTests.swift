//
//  CategoryLanguageSuggestionTests.swift
//  LumeTests
//

import Foundation
@testable import Lume
import Testing

#if canImport(FoundationModels) && !os(tvOS)
    import FoundationModels
#endif

struct CategoryLanguageSuggestionTests {
    private let allowed: Set<String> = ["de", "en", "fr", "ar"]

    @Test
    func `guesses map to input indices of their batch`() {
        let guesses = [
            RawCategoryLanguageGuess(index: 0, code: "de"),
            RawCategoryLanguageGuess(index: 2, code: "fr")
        ]
        let result = CategoryLanguageSuggestions.validated(guesses, batch: 40 ..< 43, allowedCodes: allowed)
        #expect(result == [40: "de", 42: "fr"])
    }

    @Test(arguments: [-1, 3, 40])
    func `an index outside the batch is dropped`(index: Int) {
        let guesses = [RawCategoryLanguageGuess(index: index, code: "de")]
        #expect(CategoryLanguageSuggestions.validated(guesses, batch: 0 ..< 3, allowedCodes: allowed).isEmpty)
    }

    @Test(arguments: ["it", "", "  ", "xx", "Klingon", "unknown", "und"])
    func `a code outside the allowed set or unreadable is dropped`(code: String) {
        let guesses = [RawCategoryLanguageGuess(index: 0, code: code)]
        #expect(CategoryLanguageSuggestions.validated(guesses, batch: 0 ..< 1, allowedCodes: allowed).isEmpty)
    }

    @Test(arguments: [("DE", "de"), ("ger", "de"), ("deu", "de"), ("English", "en"), (" fr ", "fr"), ("ara", "ar")])
    func `codes are normalised before the allowed check`(raw: String, expected: String) {
        let guesses = [RawCategoryLanguageGuess(index: 0, code: raw)]
        #expect(CategoryLanguageSuggestions.validated(guesses, batch: 0 ..< 1, allowedCodes: allowed) == [0: expected])
    }

    @Test
    func `a name answered twice keeps its first valid answer`() {
        let guesses = [
            RawCategoryLanguageGuess(index: 0, code: "zz"),
            RawCategoryLanguageGuess(index: 0, code: "en"),
            RawCategoryLanguageGuess(index: 0, code: "de")
        ]
        #expect(CategoryLanguageSuggestions.validated(guesses, batch: 0 ..< 1, allowedCodes: allowed) == [0: "en"])
    }

    @Test(arguments: [
        (0, 40, [Range<Int>]()),
        (1, 40, [0 ..< 1]),
        (40, 40, [0 ..< 40]),
        (95, 40, [0 ..< 40, 40 ..< 80, 80 ..< 95])
    ])
    func `batches cover every name in order`(count: Int, size: Int, expected: [Range<Int>]) {
        #expect(CategoryLanguageSuggestions.batchRanges(count: count, size: size) == expected)
    }

    @Test
    func `the stub delivers validated batches`() async {
        let names = ["Sport Mix", "Kinderwelt", "Cinéma Classique", "Retro Hits"]
        let stub = StubCategoryLanguageSuggester(
            answers: ["Kinderwelt": "de", "Cinéma Classique": "fr", "Retro Hits": "it"],
            batchSize: 3
        )
        var batches: [CategoryLanguageSuggestionBatch] = []
        for await batch in stub.suggestions(for: names, allowedCodes: allowed) {
            batches.append(batch)
        }
        #expect(batches == [
            CategoryLanguageSuggestionBatch(range: 0 ..< 3, codes: [1: "de", 2: "fr"]),
            CategoryLanguageSuggestionBatch(range: 3 ..< 4, codes: [:])
        ])
        #expect(stub.requests == [names])
    }

    #if canImport(FoundationModels) && !os(tvOS)
        static var modelIsAvailable: Bool {
            guard #available(iOS 26, macOS 26, visionOS 26, *) else { return false }
            if case .available = SystemLanguageModel.default.availability { return true }
            return false
        }

        @Test(.enabled(if: modelIsAvailable))
        func `the model only suggests allowed codes for names in range`() async {
            guard let suggester = CategoryLanguageSuggestions.suggesterForThisDevice() else { return }
            let names = ["Kinderfilme und Serien", "Films pour enfants", "Sport Mix", "PPV Events"]
            var seen: [Int] = []
            for await batch in suggester.suggestions(for: names, allowedCodes: allowed) {
                #expect(batch.codes.keys.allSatisfy(batch.range.contains))
                #expect(batch.codes.values.allSatisfy(allowed.contains))
                seen += Array(batch.range)
            }
            #expect(seen == Array(names.indices))
        }
    #endif
}
