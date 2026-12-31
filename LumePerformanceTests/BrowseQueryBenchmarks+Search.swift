//
//  BrowseQueryBenchmarks+Search.swift
//  LumePerformanceTests
//
//  The forgiving search: queries split into words that match in any order,
//  spellings the word list knows (`Søren` for "soren"), typo passes, and the
//  word list itself. Every extra pass is one more `localizedStandardContains`
//  scan of the name column, which no index serves, so the numbers to watch are
//  the no-match and typo queries against `testSearchRareTerm`: that is one full
//  scan, and a query that finds nothing pays for every pass the plan holds.
//
//  The fetch benchmarks run on the same store as `testSearchRareTerm`, plus a
//  few hundred seeded rows near the end of the table. The word list they use
//  holds the store's words and about 250k fabricated ones, the size the list is
//  capped at, so the plan's spelling and correction lookups run at full size.
//

import Foundation
@testable import Lume
import SwiftData
import XCTest

extension BrowseQueryBenchmarks {
    /// Seeded after the main catalog, so their rows sit at the end of the
    /// table: a pass that only finds them has scanned every row before them.
    private var searchSeedCount: Int {
        300
    }

    /// The word list's cap: what a large catalog fills.
    private var fabricatedWordCount: Int {
        SearchVocabulary.maxWords
    }

    // MARK: - Fetches

    /// Two words in the other order than the titles have them, both dense.
    /// One pass with two needles; should stay with `testSearchCommonTerm`.
    func testSearchTwoWordsAnyOrder() {
        seedSearchTitles()
        let vocabulary = makeSearchVocabulary()
        let request = forgivingSearchRequest(query: "feature the")

        measure(metrics: [XCTClockMetric()]) {
            let hits = SearchFetcher.fetch(container: store.container, request: request, vocabulary: vocabulary)
            XCTAssertEqual(hits.movies.count, request.limit)
        }
    }

    /// Four words that match no title, the first needle matching every row.
    /// Each exact and typo pass the plan holds is a full scan.
    func testSearchFourWordsNoMatch() {
        seedSearchTitles()
        let vocabulary = makeSearchVocabulary()
        let request = forgivingSearchRequest(query: "feature zzqxv the show")

        measure(metrics: [XCTClockMetric()]) {
            let hits = SearchFetcher.fetch(container: store.container, request: request, vocabulary: vocabulary)
            XCTAssertTrue(hits.movies.isEmpty)
            XCTAssertTrue(hits.typoMovies.isEmpty)
        }
    }

    /// "soren" for `Søren`: the folded pass scans the table without a hit,
    /// the word list's spelling finds the seeded rows.
    func testSearchSpecialLetter() {
        seedSearchTitles()
        let vocabulary = makeSearchVocabulary()
        let request = forgivingSearchRequest(query: "soren")

        measure(metrics: [XCTClockMetric()]) {
            let hits = SearchFetcher.fetch(container: store.container, request: request, vocabulary: vocabulary)
            XCTAssertFalse(hits.movies.isEmpty)
        }
    }

    /// "harbuor" for `Harbour`: an exact pass that finds nothing, then a typo
    /// pass whose only hits are the seeded rows at the end of the table.
    func testSearchTypo() {
        seedSearchTitles()
        let vocabulary = makeSearchVocabulary()
        let request = forgivingSearchRequest(query: "harbuor")

        measure(metrics: [XCTClockMetric()]) {
            let hits = SearchFetcher.fetch(container: store.container, request: request, vocabulary: vocabulary)
            XCTAssertTrue(hits.movies.isEmpty)
            XCTAssertEqual(hits.typoMovies.count, SearchTypoBudget.maxHits)
        }
    }

    // MARK: - Word list

    /// The background build over this store: paged name reads of every type,
    /// the fold, and the file write. Runs without its pauses between pages.
    func testSearchWordListBuild() {
        seedSearchTitles()
        let fileURL = store.directory.appendingPathComponent("search-words.bin")
        let builder = SearchVocabularyBuilder(modelContainer: store.container, fileURL: fileURL, pagePause: .zero)

        measure(metrics: [XCTClockMetric()]) {
            try? FileManager.default.removeItem(at: fileURL)
            let built = runDetached { try? await builder.run(isBusy: { false }) }
            XCTAssertNotNil(built ?? nil)
        }
    }

    /// The pure builder at the word cap: ~83k three-word names, 250k distinct
    /// words.
    func testSearchWordListBuildAtCap() {
        let names = PerfFixtures.searchNames(wordCount: fabricatedWordCount)

        measure(metrics: [XCTClockMetric()]) {
            let vocabulary = SearchVocabulary.build(
                names: names,
                rowCounts: .init(movies: names.count, series: 0, liveStreams: 0),
                builtAt: .now
            )
            XCTAssertEqual(vocabulary.wordCount, fabricatedWordCount)
        }
    }

    /// `corrections(for:)` over a full list, for 25 typed words: 20 known words
    /// with two letters swapped and 5 that are near nothing.
    func testSearchCorrectionsFullList() {
        let words = PerfFixtures.searchWords(count: fabricatedWordCount)
        let vocabulary = SearchVocabulary.build(
            names: stride(from: 0, to: words.count, by: 3).map { words[$0 ..< min($0 + 3, words.count)].joined(separator: " ") },
            rowCounts: .init(movies: 0, series: 0, liveStreams: 0),
            builtAt: .now
        )
        let typed = stride(from: 0, to: 20, by: 1).map { swappedTypo(words[$0 * 9973 % words.count]) }
            + ["kazzqx", "lozzqxa", "mizzqxv", "renzzqxk", "dorzzqxo"]

        measure(metrics: [XCTClockMetric()]) {
            var found = 0
            for word in typed {
                found += vocabulary.corrections(for: word).isEmpty ? 0 : 1
            }
            XCTAssertGreaterThan(found, 0)
        }
    }

    // MARK: - Helpers

    private func forgivingSearchRequest(query: String) -> SearchRequest {
        SearchRequest(
            query: query,
            playlistIDs: [],
            wantMovies: true,
            wantSeries: false,
            wantLive: false,
            excludedCategoryIDs: [],
            limit: 50
        )
    }

    /// Fabricated titles with a special letter and a word the typo query
    /// misspells, in the active playlist after every other movie.
    private func seedSearchTitles() {
        let context = ModelContext(store.container)
        context.autosaveEnabled = false
        for index in 0 ..< searchSeedCount {
            let name = index.isMultiple(of: 2) ? "Søren Vale \(index)" : "Lantern Harbour \(index)"
            context.insert(Movie(
                id: "\(prefix)vod-search-\(index)",
                streamId: 1_000_000 + index,
                name: name,
                added: String(1_600_000_000 + index),
                num: index,
                categoryId: "\(prefix)vod-cat\(index % 200)"
            ))
        }
        try? context.save()
    }

    /// The store's titles plus fabricated words up to the cap. Built outside
    /// the measured block; its own cost is `testSearchWordListBuildAtCap`.
    private func makeSearchVocabulary() -> SearchVocabulary {
        var builder = SearchVocabulary.Builder()
        let context = ModelContext(store.container)
        var movies = FetchDescriptor<Movie>()
        movies.propertiesToFetch = [\.name]
        var series = FetchDescriptor<Series>()
        series.propertiesToFetch = [\.name]
        var streams = FetchDescriptor<LiveStream>()
        streams.propertiesToFetch = [\.name]
        for movie in (try? context.fetch(movies)) ?? [] {
            builder.add(movie.name)
        }
        for show in (try? context.fetch(series)) ?? [] {
            builder.add(show.name)
        }
        for stream in (try? context.fetch(streams)) ?? [] {
            builder.add(stream.name)
        }
        for name in PerfFixtures.searchNames(wordCount: fabricatedWordCount) {
            builder.add(name)
        }
        return builder.build(rowCounts: .init(movies: 0, series: 0, liveStreams: 0), builtAt: .now)
    }

    /// Two adjacent letters swapped in the middle: one edit, as the list counts.
    private func swappedTypo(_ word: String) -> String {
        var letters = Array(word)
        let middle = letters.count / 2
        letters.swapAt(middle - 1, middle)
        return String(letters)
    }

    /// Detached for the reason `EPGRefreshBenchmarks.refresh` gives.
    private func runDetached<Value: Sendable>(_ body: @escaping @Sendable () async -> Value) -> Value? {
        let semaphore = DispatchSemaphore(value: 0)
        let box = ResultBox<Value>()
        Task.detached {
            box.value = await body()
            semaphore.signal()
        }
        semaphore.wait()
        return box.value
    }
}

/// Written once by the detached task before the semaphore is signalled, read
/// after the wait.
private final class ResultBox<Value>: @unchecked Sendable {
    var value: Value?
}

// MARK: - Fabricated words

extension PerfFixtures {
    /// Syllables that make plausible, entirely invented words; adjacent ones
    /// share letters, so words sit within an edit or two of each other the way
    /// a real catalog's do.
    private static let searchSyllables = [
        "ka", "lo", "mi", "ren", "dor", "sa", "vel", "tu", "ni", "bar",
        "qua", "ze", "li", "an", "or", "eth", "mon", "pri", "sel", "va",
        "gor", "hu", "ist", "ja", "kel", "ru", "po", "fen", "dra", "wi"
    ]

    /// `count` distinct invented words of two to four syllables, the same on
    /// every run.
    static func searchWords(count: Int) -> [String] {
        var generator = SeededGenerator(seed: 0x5EA2_C4F0_0D5E_0001)
        var seen = Set<String>()
        var words: [String] = []
        words.reserveCapacity(count)
        while words.count < count {
            let syllables = Int.random(in: 2 ... 4, using: &generator)
            var word = ""
            for _ in 0 ..< syllables {
                word += pick(searchSyllables, using: &generator)
            }
            if word.count >= 4, seen.insert(word).inserted {
                words.append(word)
            }
        }
        return words
    }

    /// Three-word titles over `searchWords(count: wordCount)`, capitalised.
    static func searchNames(wordCount: Int) -> [String] {
        let words = searchWords(count: wordCount).map(\.capitalized)
        return stride(from: 0, to: words.count, by: 3).map {
            words[$0 ..< min($0 + 3, words.count)].joined(separator: " ")
        }
    }
}
