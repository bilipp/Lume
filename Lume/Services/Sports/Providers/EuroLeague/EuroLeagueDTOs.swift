//
//  EuroLeagueDTOs.swift
//  Lume
//
//  Decodable mirrors of the EuroLeague's public competition API (seasons, a
//  season's games, round standings). Every field is optional: a missing key must
//  degrade to a nil value rather than fail the decode of a whole season. All
//  types are `nonisolated` so `EuroLeagueClient` can decode them off the main
//  actor, and transport detail only — the client maps them into the
//  provider-neutral `Sports*` value types.
//

import Foundation

/// An array element that decodes to `nil` instead of failing its whole array:
/// a season arrives as one payload, so one malformed game would cost all 380.
nonisolated struct EuroLeagueLossy<Value: Decodable>: Decodable {
    let value: Value?

    init(from decoder: Decoder) throws {
        value = try? Value(from: decoder)
    }
}

/// `{data: […]}`, the envelope of the seasons and games lists.
nonisolated struct EuroLeagueListResponse<Element: Decodable>: Decodable {
    let data: [EuroLeagueLossy<Element>]?
}

nonisolated struct EuroLeagueSeasonInfo: Decodable {
    let code: String?
    /// A local timestamp without a zone: "2026-07-01T00:00:00".
    let startDate: String?
}

// MARK: - Games

nonisolated struct EuroLeagueGame: Decodable {
    /// "E2026_379": season code plus game code.
    let identifier: String?
    let round: Int?
    let utcDate: String?
    let played: Bool?
    let gameStatus: String?
    let confirmedDate: Bool?
    let confirmedHour: Bool?
    let venue: EuroLeagueVenue?
    let local: EuroLeagueGameSide?
    let road: EuroLeagueGameSide?
}

nonisolated struct EuroLeagueVenue: Decodable {
    let name: String?
}

nonisolated struct EuroLeagueGameSide: Decodable {
    let club: EuroLeagueClub?
    /// 0 until the game is played, so it only counts with `played`.
    let score: Int?
    let partials: EuroLeagueLossy<EuroLeaguePartials>?
}

nonisolated struct EuroLeaguePartials: Decodable {
    /// Points per overtime, keyed "1", "2"…; empty without one.
    let extraPeriods: [String: ESPNFlexibleValue]?
}

nonisolated struct EuroLeagueClub: Decodable {
    let code: String?
    /// The full name, title sponsor included.
    let name: String?
    let abbreviatedName: String?
    let tvCode: String?
    let images: EuroLeagueClubImages?
}

nonisolated struct EuroLeagueClubImages: Decodable {
    let crest: String?
}

// MARK: - Standings

nonisolated struct EuroLeagueStandingsResponse: Decodable {
    let teams: [EuroLeagueLossy<EuroLeagueStanding>]?
}

nonisolated struct EuroLeagueStanding: Decodable {
    let position: Int?
    let gamesPlayed: Int?
    let gamesWon: Int?
    let gamesLost: Int?
    /// "76.5%"
    let winPercentage: ESPNFlexibleValue?
    /// "+132"
    let pointsDifference: ESPNFlexibleValue?
    let club: EuroLeagueClub?
}

// MARK: - Live

/// The live service's game header. Team A is the home side.
nonisolated struct EuroLeagueHeader: Decodable {
    let live: Bool?
    let scoreA: ESPNFlexibleValue?
    let scoreB: ESPNFlexibleValue?
    /// Empty once the game is over.
    let quarter: ESPNFlexibleValue?
    /// Playing time so far: "40:00" at the end of regulation.
    let gameTime: String?
    let remainingPartialTime: String?

    private enum CodingKeys: String, CodingKey {
        case live = "Live"
        case scoreA = "ScoreA"
        case scoreB = "ScoreB"
        case quarter = "Quarter"
        case gameTime = "GameTime"
        case remainingPartialTime = "RemainingPartialTime"
    }
}

// MARK: - Game stats

nonisolated struct EuroLeagueGameStats: Decodable {
    let local: EuroLeagueSideStats?
    let road: EuroLeagueSideStats?
}

nonisolated struct EuroLeagueSideStats: Decodable {
    let total: EuroLeagueStatTotals?
}

/// A team's totals. The spellings ("foulsCommited") are the API's.
nonisolated struct EuroLeagueStatTotals: Decodable {
    let points: Double?
    let fieldGoalsMadeTotal: Double?
    let fieldGoalsAttemptedTotal: Double?
    let fieldGoalsMade3: Double?
    let fieldGoalsAttempted3: Double?
    let freeThrowsMade: Double?
    let freeThrowsAttempted: Double?
    let totalRebounds: Double?
    let offensiveRebounds: Double?
    let defensiveRebounds: Double?
    let assistances: Double?
    let steals: Double?
    let blocksFavour: Double?
    let turnovers: Double?
    let foulsCommited: Double?
}
