//
//  SportsDataProvider.swift
//  Lume
//
//  The source-agnostic seam for sports data. `ESPNClient` (ESPN's site API) and
//  `EuroLeagueClient` (the EuroLeague API) conform; `SportsProviderRouter` sits in
//  front of both and sends each league to its source, so the hub sees one provider.
//  Requirements are `async throws` and the protocol is `nonisolated` so a
//  nonisolated client (or actor) can conform under the project's default
//  MainActor isolation.
//

import Foundation

nonisolated protocol SportsDataProvider: Sendable {
    /// All fixtures for `league` in the given calendar month. `month` need only
    /// carry `year` and `month`; other components are ignored.
    func fixtures(league: SportsLeague, month: DateComponents) async throws -> [SportsFixture]

    /// Fixtures for `league` on a single day — used to refresh live scores. `day`
    /// is an instant, normally a kickoff, and means the provider's calendar day it
    /// falls on (`dayTimeZone(for:)`). Never pass the viewer's local midnight: it
    /// can fall on the provider's previous day.
    func fixtures(league: SportsLeague, day: Date) async throws -> [SportsFixture]

    /// The time zone `fixtures(league:day:)` cuts days in, so a caller can tell
    /// which kickoffs one request covers. Defaults to the viewer's.
    func dayTimeZone(for league: SportsLeague) -> TimeZone

    /// Whether `fixtures(league:month:)` brings the live score of a game under way.
    /// If not, the live poll asks for its day even right after a full refresh.
    func monthFixturesIncludeLiveScores(for league: SportsLeague) -> Bool

    /// The league's teams, with colours and crests, for the browse-and-follow
    /// picker and to join colours onto standings.
    func teams(league: SportsLeague) async throws -> [SportsTeam]

    /// The league's standings table (or driver/constructor tables for F1).
    func standings(league: SportsLeague) async throws -> [SportsStandingRow]

    /// Timeline, team stats and lineups for one event; `nil` when unavailable.
    func eventDetail(league: SportsLeague, eventId: String) async throws -> SportsEventDetail?
}

nonisolated extension SportsDataProvider {
    func dayTimeZone(for _: SportsLeague) -> TimeZone {
        .autoupdatingCurrent
    }

    func monthFixturesIncludeLiveScores(for _: SportsLeague) -> Bool {
        true
    }
}
