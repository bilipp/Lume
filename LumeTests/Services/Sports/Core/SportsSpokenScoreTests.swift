//
//  SportsSpokenScoreTests.swift
//  LumeTests
//
//  Covers when a fixture card's spoken summary reads a score.
//

import Foundation
@testable import Lume
import Testing

struct SportsSpokenScoreTests {
    private func side(_ name: String, score: Int? = nil, text: String? = nil, sets: [SportsSetScore]? = nil) -> SportsCompetitor {
        let team = SportsTeam(leagueId: "test:league", teamId: name, name: name, shortName: name, abbreviation: name)
        return SportsCompetitor(team: team, score: score, scoreText: text, sets: sets)
    }

    private func liveGame(home: SportsCompetitor?, away: SportsCompetitor?) -> SportsFixture {
        SportsFixture(
            id: "1", leagueId: "test:league", leagueName: "", leagueAbbreviation: "",
            startDate: Date(timeIntervalSince1970: 0), status: SportsFixtureStatus(state: .inProgress),
            home: home, away: away
        )
    }

    @Test func `a live game without any score has none to speak`() {
        #expect(!liveGame(home: side("A"), away: side("B")).hasSpokenScore)
        #expect(!liveGame(home: nil, away: nil).hasSpokenScore)
    }

    @Test func `a real nil-nil is spoken`() {
        #expect(liveGame(home: side("A", score: 0), away: side("B", score: 0)).hasSpokenScore)
    }

    @Test func `one side's score is enough`() {
        #expect(liveGame(home: side("A", text: "225/6"), away: side("B")).hasSpokenScore)
        #expect(liveGame(home: side("A"), away: side("B", score: 3)).hasSpokenScore)
    }

    @Test func `a tennis match counts once a set has games`() {
        #expect(!liveGame(home: side("A", score: 0, sets: []), away: side("B", score: 0, sets: [])).hasSpokenScore)
        let set = SportsSetScore(games: 3, tiebreak: nil)
        #expect(liveGame(home: side("A", score: 0, sets: [set]), away: side("B", score: 0, sets: [set])).hasSpokenScore)
    }

    @Test func `a darts score is read with what it counts`() {
        let sets = SportsFixture(
            id: "1", leagueId: "pdc:darts/world-championship", leagueName: "", leagueAbbreviation: "",
            startDate: Date(timeIntervalSince1970: 0), status: SportsFixtureStatus(state: .final),
            home: side("A", score: 3), away: side("B", score: 1), scoreUnit: .sets
        )
        #expect(sets.hasSpokenScore)
        #expect(sets.spokenScore == "3 to 1 in sets")
        let legs = SportsFixture(
            id: "2", leagueId: "pdc:darts/premier-league", leagueName: "", leagueAbbreviation: "",
            startDate: Date(timeIntervalSince1970: 0), status: SportsFixtureStatus(state: .final),
            home: side("A", score: 6), away: side("B", score: 4), scoreUnit: .legs
        )
        #expect(legs.spokenScore == "6 to 4 in legs")
        #expect(liveGame(home: side("A", score: 2), away: side("B", score: 1)).spokenScore == "2 to 1")
    }
}
