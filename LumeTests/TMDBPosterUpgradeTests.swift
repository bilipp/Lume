//
//  TMDBPosterUpgradeTests.swift
//  LumeTests
//

import Foundation
import Testing
@testable import Lume

struct TMDBPosterUpgradeTests {
    @Test func upgradesSmallTMDBPosterWidthsToW500() {
        for small in ["w92", "w154", "w185", "w342"] {
            let url = URL(string: "https://image.tmdb.org/t/p/\(small)/abc123.jpg")!
            let upgraded = TMDBClient.upgradedPosterURL(url)
            #expect(upgraded?.absoluteString == "https://image.tmdb.org/t/p/w500/abc123.jpg")
        }
    }

    @Test func leavesLargeOrNonTMDBURLsUntouched() {
        let large = URL(string: "https://image.tmdb.org/t/p/w780/abc123.jpg")!
        #expect(TMDBClient.upgradedPosterURL(large) == large)

        let original = URL(string: "https://image.tmdb.org/t/p/original/abc123.jpg")!
        #expect(TMDBClient.upgradedPosterURL(original) == original)

        let provider = URL(string: "https://cdn.example.com/posters/w185/movie.jpg")!
        #expect(TMDBClient.upgradedPosterURL(provider) == provider)

        #expect(TMDBClient.upgradedPosterURL(nil) == nil)
    }
}
