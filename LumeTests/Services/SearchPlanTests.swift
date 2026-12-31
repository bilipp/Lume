//
//  SearchPlanTests.swift
//  LumeTests
//

import Foundation
@testable import Lume
import SwiftData
import Testing

struct SearchPlanTests {
    private static let vocabulary = SearchVocabulary.build(
        names: [
            "Søren and the Lighthouse",
            "Grey’s Station",
            "Grey’s Station: Night Shift",
            "Grey's Valley",
            "V.E.L.O. Night",
            "Dr. House",
            "The House of Glass",
            "Haunted House",
            "Hawse Pipe",
            "Lighthouses of the North",
            "Æon Rising"
        ],
        rowCounts: SearchVocabulary.RowCounts(movies: 11, series: 0, liveStreams: 0),
        builtAt: Date(timeIntervalSinceReferenceDate: 800_000_000)
    )

    private static func needles(_ passes: [SearchPlan.Pass]) -> [[String]] {
        passes.map(\.needles)
    }

    // MARK: - Exact passes

    @Test func `folded words in any order make the first pass`() {
        let plan = SearchPlan(query: "House Dr.", vocabulary: nil)
        #expect(plan.words == ["house", "dr"])
        #expect(plan.exactPasses == [SearchPlan.Pass(needles: ["house", "dr"], words: ["house", "dr"])])
        #expect(plan.typoPasses.isEmpty)
        #expect(!plan.checksWords)
    }

    @Test func `longest words go first`() {
        let plan = SearchPlan(query: "dr house", vocabulary: nil)
        #expect(Self.needles(plan.exactPasses) == [["house", "dr"]])
        #expect(plan.words == ["dr", "house"])
    }

    @Test func `repeated words count once`() {
        let plan = SearchPlan(query: "house HOUSE Hóuse", vocabulary: nil)
        #expect(plan.words == ["house"])
        #expect(Self.needles(plan.exactPasses) == [["house"]])
    }

    @Test(arguments: [
        ("Grey's", [["greys"], ["Grey's"]]),
        ("Søren", [["soren"], ["Søren"]]),
        ("Æon", [["aeon"], ["Æon"]]),
        ("Straße", [["strasse"], ["Straße"]]),
        ("V.E.L.O.", [["velo"], ["V.E.L.O"]]),
        ("Amélie", [["amelie"]]),
        ("Spider-Man", [["spider", "man"]])
    ])
    func `special characters add the typed spelling`(query: String, expected: [[String]]) {
        #expect(Self.needles(SearchPlan(query: query, vocabulary: nil).exactPasses) == expected)
    }

    @Test func `typed spelling keeps the other words folded`() {
        let plan = SearchPlan(query: "Grey's station", vocabulary: nil)
        #expect(Self.needles(plan.exactPasses) == [["station", "greys"], ["station", "Grey's"]])
    }

    @Test func `word list spellings follow`() {
        let plan = SearchPlan(query: "soren", vocabulary: Self.vocabulary)
        #expect(Self.needles(plan.exactPasses) == [["soren"], ["Søren"]])
    }

    @Test func `most frequent spelling comes first`() {
        let plan = SearchPlan(query: "greys", vocabulary: Self.vocabulary)
        #expect(Self.needles(plan.exactPasses) == [["greys"], ["Grey’s"], ["Grey's"]])
    }

    @Test func `typed spelling is not repeated from the word list`() {
        let plan = SearchPlan(query: "Grey's", vocabulary: Self.vocabulary)
        #expect(Self.needles(plan.exactPasses) == [["greys"], ["Grey's"], ["Grey’s"]])
    }

    @Test func `several spelled words are combined before single ones`() {
        let plan = SearchPlan(query: "soren greys", vocabulary: Self.vocabulary)
        #expect(Self.needles(plan.exactPasses) == [
            ["soren", "greys"],
            ["Søren", "Grey’s"],
            ["Søren", "greys"],
            ["soren", "Grey’s"]
        ])
    }

    @Test func `exact passes are capped`() {
        let plan = SearchPlan(query: "Grey's soren", vocabulary: Self.vocabulary)
        #expect(plan.exactPasses.count == SearchPlan.maxExactPasses)
        #expect(plan.exactPasses.first?.needles == ["greys", "soren"])
        #expect(plan.exactPasses.dropFirst().first?.needles == ["Grey's", "soren"])
    }

    @Test func `every exact pass checks the query words`() {
        let plan = SearchPlan(query: "Grey's soren", vocabulary: Self.vocabulary)
        #expect(plan.exactPasses.allSatisfy { $0.words == ["greys", "soren"] })
    }

    // MARK: - More than four words

    @Test func `five or more words send the four longest`() {
        let plan = SearchPlan(query: "the house of glass night shift", vocabulary: nil)
        #expect(plan.words == ["the", "house", "of", "glass", "night", "shift"])
        #expect(plan.checksWords)
        #expect(Self.needles(plan.exactPasses) == [["house", "glass", "night", "shift"]])
        #expect(plan.exactPasses.first?.words == plan.words)
    }

    @Test func `four words need no check`() {
        #expect(!SearchPlan(query: "the house of glass", vocabulary: nil).checksWords)
    }

    // MARK: - No words

    @Test func `punctuation only searches the raw text`() {
        let plan = SearchPlan(query: "  ?!  ", vocabulary: Self.vocabulary)
        #expect(plan.words.isEmpty)
        #expect(plan.exactPasses == [SearchPlan.Pass(needles: ["?!"], words: [])])
        #expect(plan.typoPasses.isEmpty)
    }

    @Test(arguments: ["", "   "])
    func `empty query has no passes`(query: String) {
        let plan = SearchPlan(query: query, vocabulary: Self.vocabulary)
        #expect(plan.exactPasses.isEmpty)
        #expect(plan.typoPasses.isEmpty)
    }

    // MARK: - Typo passes

    @Test func `no vocabulary means no typo passes`() {
        let plan = SearchPlan(query: "hosue", vocabulary: nil)
        #expect(Self.needles(plan.exactPasses) == [["hosue"]])
        #expect(plan.typoPasses.isEmpty)
    }

    @Test func `typos are corrected from the word list`() {
        let plan = SearchPlan(query: "hosue", vocabulary: Self.vocabulary)
        #expect(Self.needles(plan.exactPasses) == [["hosue"]])
        #expect(plan.typoPasses == [SearchPlan.Pass(needles: ["house"], words: ["house"])])
    }

    @Test func `known words stay as typed`() {
        let plan = SearchPlan(query: "glass hosue", vocabulary: Self.vocabulary)
        #expect(plan.typoPasses == [SearchPlan.Pass(needles: ["glass", "house"], words: ["glass", "house"])])
    }

    @Test func `next corrections follow the best one`() {
        let plan = SearchPlan(query: "hause", vocabulary: Self.vocabulary)
        #expect(Self.needles(plan.typoPasses) == [["house"], ["hawse"]])
    }

    @Test func `a corrected word also tries its spelling from titles`() {
        let plan = SearchPlan(query: "soern", vocabulary: Self.vocabulary)
        #expect(plan.typoPasses == [
            SearchPlan.Pass(needles: ["soren"], words: ["soren"]),
            SearchPlan.Pass(needles: ["Søren"], words: ["soren"])
        ])
    }

    @Test func `several corrected spellings are combined before single ones`() {
        let plan = SearchPlan(query: "soern gerys", vocabulary: Self.vocabulary)
        #expect(Self.needles(plan.typoPasses) == [
            ["soren", "greys"],
            ["Søren", "Grey’s"],
            ["Søren", "greys"],
            ["soren", "Grey’s"]
        ])
    }

    @Test(arguments: ["house", "lighth", "hou", "zzzzz", "東京"])
    func `no typo pass`(query: String) {
        #expect(SearchPlan(query: query, vocabulary: Self.vocabulary).typoPasses.isEmpty)
    }

    @Test func `typo passes are capped`() {
        let names = ["Bard Bend", "Bark Bent", "Barn Bell", "Bars Belt", "Bart Bets"]
        let vocabulary = SearchVocabulary.build(
            names: names, rowCounts: .init(movies: 5, series: 0, liveStreams: 0), builtAt: .now
        )
        let plan = SearchPlan(query: "barx benx", vocabulary: vocabulary)
        #expect(plan.typoPasses.count == SearchPlan.maxTypoPasses)
    }

    @Test func `typo words carry the correction beyond the needles`() {
        let plan = SearchPlan(query: "the hosue of glass night shift", vocabulary: Self.vocabulary)
        #expect(plan.checksWords)
        #expect(plan.typoPasses.first?.needles == ["house", "glass", "night", "shift"])
        #expect(plan.typoPasses.first?.words == ["the", "house", "of", "glass", "night", "shift"])
    }

    // MARK: - Predicates

    @Test func `needle predicates require every needle and keep the scope`() throws {
        let playlist = UUID().uuidString
        try OnDiskCatalogStore.withContext { context in
            for (id, name) in [("\(playlist)-m-1", "Dr. House"), ("\(playlist)-m-2", "House of Glass"), ("other-m-3", "Dr. House")] {
                context.insert(Movie(id: id, streamId: 1, name: name))
            }
            for (id, name) in [("\(playlist)-s-1", "Glass Night Shift House")] {
                context.insert(Series(id: id, seriesId: 1, name: name))
            }
            let hidden = LiveStream(id: "\(playlist)-l-2", streamId: 2, name: "Dr House Live")
            hidden.isHidden = true
            context.insert(LiveStream(id: "\(playlist)-l-1", streamId: 1, name: "Dr House Live"))
            context.insert(hidden)
            try context.save()

            let scoped = SearchScope(playlistID: playlist, restrictToPlaylist: true, excluded: [])
            let unscoped = SearchScope(playlistID: "", restrictToPlaylist: false, excluded: ["x"])

            let movies = try context.fetch(FetchDescriptor(predicate: searchMoviePredicate(needles: ["house", "dr"], scope: scoped)))
            #expect(movies.map(\.id) == ["\(playlist)-m-1"])
            let allMovies = try context.fetch(FetchDescriptor(predicate: searchMoviePredicate(needles: ["house", "dr"], scope: unscoped)))
            #expect(allMovies.count == 2)

            for needles in [["glass"], ["glass", "night"], ["glass", "night", "shift"], ["glass", "night", "shift", "house"]] {
                let series = try context.fetch(FetchDescriptor(predicate: searchSeriesPredicate(needles: needles, scope: scoped)))
                #expect(series.count == 1)
            }
            let none = try context.fetch(FetchDescriptor(predicate: searchSeriesPredicate(needles: ["glass", "night", "shift", "dr"], scope: unscoped)))
            #expect(none.isEmpty)

            let streams = try context.fetch(FetchDescriptor(predicate: searchLiveStreamPredicate(needles: ["live", "dr", "house"], scope: scoped)))
            #expect(streams.map(\.id) == ["\(playlist)-l-1"])
        }
    }
}
