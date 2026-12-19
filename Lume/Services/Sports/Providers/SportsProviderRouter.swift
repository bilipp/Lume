//
//  SportsProviderRouter.swift
//  Lume
//
//  The app's default `SportsDataProvider`: hands each request to the client of
//  the league's `SportsSource`.
//

import Foundation

nonisolated struct SportsProviderRouter: SportsDataProvider {
    static let shared = SportsProviderRouter()

    private let espn: any SportsDataProvider
    private let euroleague: any SportsDataProvider
    private let pdc: any SportsDataProvider

    init(
        espn: any SportsDataProvider = ESPNClient.shared,
        euroleague: any SportsDataProvider = EuroLeagueClient.shared,
        pdc: any SportsDataProvider = PDCClient.shared
    ) {
        self.espn = espn
        self.euroleague = euroleague
        self.pdc = pdc
    }

    private func provider(for league: SportsLeague) -> any SportsDataProvider {
        switch league.source {
        case .espn: espn
        case .euroleague: euroleague
        case .pdc: pdc
        }
    }

    // MARK: - SportsDataProvider

    func fixtures(league: SportsLeague, month: DateComponents) async throws -> [SportsFixture] {
        try await provider(for: league).fixtures(league: league, month: month)
    }

    func fixtures(league: SportsLeague, day: Date) async throws -> [SportsFixture] {
        try await provider(for: league).fixtures(league: league, day: day)
    }

    func dayTimeZone(for league: SportsLeague) -> TimeZone {
        provider(for: league).dayTimeZone(for: league)
    }

    func monthFixturesIncludeLiveScores(for league: SportsLeague) -> Bool {
        provider(for: league).monthFixturesIncludeLiveScores(for: league)
    }

    func teams(league: SportsLeague) async throws -> [SportsTeam] {
        try await provider(for: league).teams(league: league)
    }

    func standings(league: SportsLeague) async throws -> [SportsStandingRow] {
        try await provider(for: league).standings(league: league)
    }

    func eventDetail(league: SportsLeague, eventId: String) async throws -> SportsEventDetail? {
        try await provider(for: league).eventDetail(league: league, eventId: eventId)
    }
}
