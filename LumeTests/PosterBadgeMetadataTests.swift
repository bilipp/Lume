//
//  PosterBadgeMetadataTests.swift
//  LumeTests
//

import Foundation
import Testing
@testable import Lume

struct PosterBadgeMetadataTests {
    @Test func extracts4KAndDVAndHDRQualityBadgesFromTitles() {
        let movie = Movie(id: "m1", streamId: 1, name: "Dune Part Two (2024) 4K Dolby Vision HDR10")
        let meta = PosterBadgeMetadata.forMovie(movie)
        #expect(meta.quality.contains(.uhd4K))
        #expect(meta.quality.contains(.dolbyVision))
        #expect(meta.quality.contains(.hdr10) || meta.quality.contains(.hdr))
    }

    @Test func extractsIMDbRottenTomatoesAndMetacriticScores() {
        let movie = Movie(id: "m2", streamId: 2, name: "Arrival")
        movie.externalRatings = [
            ExternalRating(source: .imdb, value: "7.9/10"),
            ExternalRating(source: .rottenTomatoes, value: "94%"),
            ExternalRating(source: .metacritic, value: "81/100"),
        ]
        let meta = PosterBadgeMetadata.forMovie(movie)
        #expect(meta.scores.first { $0.kind == .imdb }?.value == "7.9")
        #expect(meta.scores.first { $0.kind == .rottenTomatoes }?.value == "94%")
        #expect(meta.scores.first { $0.kind == .metacritic }?.value == "81")
    }
}
