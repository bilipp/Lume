//
//  SearchRankTests.swift
//  LumeTests
//
//  Plain input/output vectors: LumeAndroid ports them one to one.
//

@testable import Lume
import Testing

struct SearchRankTests {
    @Test(arguments: [
        ("Dr. House", "dr house", SearchRank.exactTitle),
        ("Amélie", "AMELIE", .exactTitle),
        ("Spider-Man", "spiderman", .exactTitle),
        ("Dr. House: Season Finale", "dr house", .titlePrefix),
        ("Spider-Man: Lantern Bay", "spiderman", .titlePrefix),
        ("Dr. House", "house dr", .wordPrefix),
        ("The Glass Harbour", "harb gla", .wordPrefix),
        ("Lighthouse Keepers", "house", .substring),
        ("Anything", "...", .substring)
    ])
    func `ranks a title against the typed words`(title: String, query: String, rank: SearchRank) {
        #expect(SearchRank(title: title, words: SearchText.queryWords(query)) == rank)
    }

    @Test func `orders by tier, then by name`() {
        let titles = [
            "Lighthouse Keepers",
            "House of Lanterns",
            "Brick House",
            "House",
            "Housewarming",
            "A Lighthouse"
        ]
        let ordered = SearchRank.ordered(titles, words: ["house"]) { $0 }
        #expect(ordered == [
            "House",
            "House of Lanterns",
            "Housewarming",
            "Brick House",
            "A Lighthouse",
            "Lighthouse Keepers"
        ])
    }

    @Test func `name ties use the numeric-aware comparison`() {
        let ordered = SearchRank.ordered(["Orbit 10", "Orbit 2", "orbit 1"], words: ["orbit"]) { $0 }
        #expect(ordered == ["orbit 1", "Orbit 2", "Orbit 10"])
    }

    @Test func `no words keeps name order`() {
        #expect(SearchRank.ordered(["Beta", "alpha"], words: []) { $0 } == ["alpha", "Beta"])
    }
}
