//
//  StandingsLayout.swift
//  Lume
//
//  Which columns a standings table shows. Decided once from a whole group's
//  rows and its sport, so tvOS, which deals one table out in chunks, gives every
//  chunk the same columns.
//

import Foundation

nonisolated enum StandingsColumn: Hashable {
    case played
    case wins
    case draws
    case losses
    case difference
    case points
    case winPercentage
}

nonisolated struct StandingsLayout: Equatable {
    let columns: [StandingsColumn]
    /// A championship table of drivers, constructors or players, whose rows are
    /// not teams.
    let isChampionship: Bool
    /// Basketball's difference counts points, not goals.
    let countsPointDifference: Bool

    /// ESPN fills `points` for these sports with games above .500, which is not
    /// a table score.
    private static let sportsWithoutPoints: Set<String> = ["basketball", "baseball"]

    init(rows: [SportsStandingRow], sport: String?) {
        countsPointDifference = sport == "basketball"
        isChampionship = !rows.isEmpty && rows.allSatisfy { $0.kind != .team }
        guard !isChampionship else {
            columns = [.points]
            return
        }
        guard sport != "soccer" else {
            columns = [.played, .wins, .draws, .losses, .difference, .points]
            return
        }

        let hasPoints = !Self.sportsWithoutPoints.contains(sport ?? "") && rows.contains { $0.points != nil }
        var columns: [StandingsColumn] = [.played, .wins]
        if rows.contains(where: { $0.draws != nil }) { columns.append(.draws) }
        columns.append(.losses)
        if rows.contains(where: { $0.goalDifference != nil }) { columns.append(.difference) }
        if hasPoints {
            columns.append(.points)
        } else if rows.contains(where: { $0.winFraction != nil }) {
            columns.append(.winPercentage)
        }
        self.columns = columns
    }
}

nonisolated extension SportsStandingRow {
    /// The share of games won, from 0 to 1: the provider's own figure ("76.5%"
    /// or ".179"), else wins against games decided, a draw counting half.
    var winFraction: Double? {
        if let text = extra["winPercent"] {
            if text.hasSuffix("%"), let percent = Double(text.dropLast()) { return percent / 100 }
            if let fraction = Double(text) { return fraction }
        }
        guard let wins, let losses else { return nil }
        let draws = draws ?? 0
        let games = wins + losses + draws
        guard games > 0 else { return nil }
        return (Double(wins) + Double(draws) / 2) / Double(games)
    }
}
