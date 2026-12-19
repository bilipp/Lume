//
//  StandingsLayoutTests.swift
//  LumeTests
//
//  The column decision behind every Sports Hub table.
//

import Foundation
@testable import Lume
import Testing

struct StandingsLayoutTests {
    private func row(
        _ id: String = "1",
        kind: SportsStandingKind = .team,
        played: Int? = nil,
        wins: Int? = nil,
        draws: Int? = nil,
        losses: Int? = nil,
        difference: Int? = nil,
        points: Int? = nil,
        winPercent: String? = nil
    ) -> SportsStandingRow {
        SportsStandingRow(
            id: id, kind: kind, name: "Team \(id)", rank: 1, played: played, wins: wins, draws: draws,
            losses: losses, goalDifference: difference, points: points,
            extra: winPercent.map { ["winPercent": $0] } ?? [:]
        )
    }

    private static let footballColumns: [StandingsColumn] = [.played, .wins, .draws, .losses, .difference, .points]

    @Test func `a football table keeps every column`() {
        let full = row(played: 3, wins: 1, draws: 1, losses: 1, difference: 0, points: 4, winPercent: "50%")
        #expect(StandingsLayout(rows: [full], sport: "soccer").columns == Self.footballColumns)
        #expect(StandingsLayout(rows: [row()], sport: "soccer").columns == Self.footballColumns)
        #expect(!StandingsLayout(rows: [full], sport: "soccer").countsPointDifference)
    }

    @Test func `a EuroLeague table trades draws and points for win percentage`() {
        let rows = [row(played: 17, wins: 13, losses: 4, difference: 132, winPercent: "76.5%")]
        let layout = StandingsLayout(rows: rows, sport: "basketball")
        #expect(layout.columns == [.played, .wins, .losses, .difference, .winPercentage])
        #expect(layout.countsPointDifference)
    }

    @Test func `games above even in the NBA points field are not points`() {
        let rows = [row(wins: 5, losses: 23, difference: -298, points: -9, winPercent: ".179")]
        #expect(StandingsLayout(rows: rows, sport: "basketball").columns
            == [.played, .wins, .losses, .difference, .winPercentage])
    }

    @Test func `one row with a value keeps the column for the whole group`() {
        let rows = (1 ... 9).map { row("\($0)", wins: 2, losses: 1) }
            + [row("10", wins: 1, draws: 1, losses: 1, difference: 4)]
        #expect(StandingsLayout(rows: rows, sport: "football").columns
            == [.played, .wins, .draws, .losses, .difference, .winPercentage])
    }

    @Test func `a table with points shows no win percentage`() {
        let rows = [row(played: 33, wins: 26, losses: 4, difference: 69, points: 55)]
        #expect(StandingsLayout(rows: rows, sport: "hockey").columns
            == [.played, .wins, .losses, .difference, .points])
    }

    @Test func `a championship table shows points only`() {
        let layout = StandingsLayout(rows: [row(kind: .driver, points: 10)], sport: "racing")
        #expect(layout.isChampionship)
        #expect(layout.columns == [.points])
    }

    private func player(_ id: String, prizeMoney: Int? = nil, points: Int? = nil) -> SportsStandingRow {
        SportsStandingRow(
            id: id, kind: .player, teamId: id, name: "Player \(id)", rank: Int(id) ?? 1, points: points,
            extra: prizeMoney.map { [SportsStandingRow.prizeMoneyKey: String($0)] } ?? [:]
        )
    }

    @Test func `the darts Order of Merit ranks on prize money, never points`() {
        let rows = [player("1", prizeMoney: 1_250_000), player("2", prizeMoney: 980_500)]
        let layout = StandingsLayout(rows: rows, sport: "darts")
        #expect(layout.isChampionship)
        #expect(layout.columns == [.prizeMoney])
        #expect(!layout.columns.contains(.points))
    }

    @Test func `the Premier League darts table ranks on points`() {
        let layout = StandingsLayout(rows: [player("1", points: 24), player("2", points: 18)], sport: "darts")
        #expect(layout.columns == [.points])
    }

    @Test func `prize money reads as whole pounds sterling`() {
        let formatted = SportsStandingRow.formattedPrizeMoney(1_250_000)
        #expect(formatted.contains("£"))
        #expect(formatted.filter(\.isNumber) == "1250000")
    }

    @Test func `a long ranking is cut to its top rows but keeps followed players`() {
        let rows = (1 ... 40).map { player("\($0)", prizeMoney: 1000 - $0) }
        let followed: Set = ["pdc:darts/players:37"]
        let capped = SportsStandingRow.capped(rows, limit: 32, followedTeamIds: followed)
        #expect(capped.map(\.id) == (1 ... 32).map(String.init) + ["37"])
        #expect(SportsStandingRow.capped(Array(rows.prefix(10)), limit: 32, followedTeamIds: followed).count == 10)
    }

    @Test func `win fraction reads both provider spellings and else counts the games`() throws {
        #expect(try abs(#require(row(winPercent: "76.5%").winFraction) - 0.765) < 0.0001)
        #expect(row(winPercent: ".179").winFraction == 0.179)
        #expect(row(winPercent: "1.000").winFraction == 1)
        #expect(row(wins: 3, losses: 1).winFraction == 0.75)
        #expect(row(wins: 1, draws: 2, losses: 1).winFraction == 0.5)
        #expect(row(wins: 0, losses: 0).winFraction == nil)
        #expect(row().winFraction == nil)
    }
}
