//
//  SportsProviderRouterTests.swift
//  LumeTests
//
//  Each league's requests reach the client of its own source, and only that one.
//

import Foundation
@testable import Lume
import Testing

private actor RecordingProvider: SportsDataProvider {
    private(set) var calls: [String] = []

    func fixtures(league: SportsLeague, month: DateComponents) async throws -> [SportsFixture] {
        calls.append("month \(league.id) \(month.year ?? 0)-\(month.month ?? 0)")
        return []
    }

    func fixtures(league: SportsLeague, day: Date) async throws -> [SportsFixture] {
        calls.append("day \(league.id) \(Int(day.timeIntervalSince1970))")
        return []
    }

    func teams(league: SportsLeague) async throws -> [SportsTeam] {
        calls.append("teams \(league.id)")
        return []
    }

    func standings(league: SportsLeague) async throws -> [SportsStandingRow] {
        calls.append("standings \(league.id)")
        return []
    }

    func eventDetail(league: SportsLeague, eventId: String) async throws -> SportsEventDetail? {
        calls.append("detail \(league.id) \(eventId)")
        return nil
    }
}

struct SportsProviderRouterTests {
    static let darts = SportsLeague(
        source: .pdc, sport: "darts", slug: "world-championship",
        name: "World Championship", abbreviation: "WC", region: .darts
    )

    @Test(arguments: [SportsSource.espn, .euroleague, .pdc])
    func `every request goes to the league's own source only`(source: SportsSource) async throws {
        let espn = RecordingProvider()
        let euroleague = RecordingProvider()
        let pdc = RecordingProvider()
        let router = SportsProviderRouter(espn: espn, euroleague: euroleague, pdc: pdc)
        let league = SportsLeague(
            source: source,
            sport: "basketball",
            slug: "test",
            name: "Test League",
            abbreviation: "TEST",
            region: .europe
        )

        _ = try await router.fixtures(league: league, month: DateComponents(year: 2026, month: 12))
        _ = try await router.fixtures(league: league, day: Date(timeIntervalSince1970: 1000))
        _ = try await router.teams(league: league)
        _ = try await router.standings(league: league)
        _ = try await router.eventDetail(league: league, eventId: "game-1")

        let expected = [
            "month \(league.id) 2026-12",
            "day \(league.id) 1000",
            "teams \(league.id)",
            "standings \(league.id)",
            "detail \(league.id) game-1"
        ]
        #expect(await espn.calls == (source == .espn ? expected : []))
        #expect(await euroleague.calls == (source == .euroleague ? expected : []))
        #expect(await pdc.calls == (source == .pdc ? expected : []))
    }

    @Test func `the router answers with the day zone of the league's client`() throws {
        let router = SportsProviderRouter()
        let nba = try #require(SportsCatalog.league(id: "espn:basketball/nba"))
        let euroleague = try #require(SportsCatalog.league(id: "euroleague:basketball/euroleague"))

        #expect(router.dayTimeZone(for: nba).identifier == "America/New_York")
        #expect(router.dayTimeZone(for: euroleague) == .autoupdatingCurrent)
        #expect(router.dayTimeZone(for: Self.darts).identifier == "Europe/London")
    }

    @Test func `the router says whose month requests carry live scores`() throws {
        let router = SportsProviderRouter()
        let nba = try #require(SportsCatalog.league(id: "espn:basketball/nba"))
        let euroleague = try #require(SportsCatalog.league(id: "euroleague:basketball/euroleague"))

        #expect(router.monthFixturesIncludeLiveScores(for: nba))
        #expect(!router.monthFixturesIncludeLiveScores(for: euroleague))
        #expect(router.monthFixturesIncludeLiveScores(for: Self.darts))
    }
}
