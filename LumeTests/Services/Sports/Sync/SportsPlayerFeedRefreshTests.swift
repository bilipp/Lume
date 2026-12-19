//
//  SportsPlayerFeedRefreshTests.swift
//  LumeTests
//
//  The PDC Players league's feed is the followed players' matches, so a follow
//  change makes it stale and drops an unfollowed player's matches. Stub
//  provider and follows only, no network.
//

import Foundation
@testable import Lume
import Testing

/// Answers every month with the seeded fixtures and counts the requests.
private nonisolated struct PlayerFeedProvider: SportsDataProvider {
    var monthFixtures: [SportsFixture] = []
    var monthCalls = PlayerFeedRequestCounter()

    func fixtures(league _: SportsLeague, month _: DateComponents) async throws -> [SportsFixture] {
        monthCalls.increment()
        return monthFixtures
    }

    func fixtures(league _: SportsLeague, day _: Date) async throws -> [SportsFixture] {
        []
    }

    func teams(league _: SportsLeague) async throws -> [SportsTeam] {
        []
    }

    func standings(league _: SportsLeague) async throws -> [SportsStandingRow] {
        []
    }

    func eventDetail(league _: SportsLeague, eventId _: String) async throws -> SportsEventDetail? {
        nil
    }
}

private final nonisolated class PlayerFeedRequestCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0

    func increment() {
        lock.lock()
        value += 1
        lock.unlock()
    }

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}

/// Follows that change between passes, for the PDC Players league, whose feed
/// is the followed players' matches.
private final nonisolated class MutableFollowSource: SportsFollowSource, @unchecked Sendable {
    private let lock = NSLock()
    private var leagues: [String]
    private var teams: [String]

    init(leagues: [String] = [], teams: [String] = []) {
        self.leagues = leagues
        self.teams = teams
    }

    var followedLeagueIds: [String] {
        lock.lock()
        defer { lock.unlock() }
        return leagues
    }

    var followedTeamIds: [String] {
        lock.lock()
        defer { lock.unlock() }
        return teams
    }

    func setTeams(_ teams: [String]) {
        lock.lock()
        self.teams = teams
        lock.unlock()
    }
}

@MainActor
struct SportsPlayerFeedRefreshTests {
    private let leagueId = "pdc:darts/players"

    private func isolatedDefaults() -> UserDefaults {
        UserDefaults(suiteName: "sports.test." + UUID().uuidString)!
    }

    private func tempStore() -> SportsStore {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        return SportsStore(cache: SportsCacheStore(directory: dir))
    }

    private func match(_ id: String, _ home: String, _ away: String) -> SportsFixture {
        func player(_ playerId: String) -> SportsCompetitor {
            SportsCompetitor(team: SportsTeam(
                leagueId: leagueId, teamId: playerId, name: "Player \(playerId)", shortName: playerId, abbreviation: ""
            ))
        }
        return SportsFixture(
            id: id,
            leagueId: leagueId,
            leagueName: "PDC Players",
            leagueAbbreviation: "PDC",
            startDate: Date().addingTimeInterval(3600),
            status: SportsFixtureStatus(state: .scheduled),
            home: player(home),
            away: player(away)
        )
    }

    @Test func `a player follow pulls in the PDC Players league`() {
        let follows = MutableFollowSource(teams: ["\(leagueId):101"])
        let sync = SportsSyncService(store: tempStore(), followSource: follows, defaults: isolatedDefaults())
        #expect(sync.leaguesToRefresh() == [leagueId])
        #expect(SportsCatalog.league(id: leagueId)?.listsFollowedPlayers == true)
        #expect(SportsCatalog.league(id: "pdc:darts/world-championship")?.listsFollowedPlayers == false)
    }

    @Test func `a changed player follow refetches the feed and drops unfollowed players' matches`() async {
        let store = tempStore()
        let counter = PlayerFeedRequestCounter()
        let follows = MutableFollowSource(leagues: [leagueId], teams: ["\(leagueId):101"])
        let sync = SportsSyncService(store: store, followSource: follows, defaults: isolatedDefaults())
        sync.configure(provider: PlayerFeedProvider(
            monthFixtures: [match("a", "101", "201"), match("b", "102", "202")],
            monthCalls: counter
        ))

        await sync.refreshStale()
        #expect(store.snapshot(for: leagueId)?.fixtures.map(\.id) == ["a"])
        let firstFill = counter.count
        await sync.refreshStale()
        #expect(counter.count == firstFill)

        follows.setTeams(["\(leagueId):102"])
        await sync.refreshStale()
        #expect(counter.count > firstFill)
        #expect(store.snapshot(for: leagueId)?.fixtures.map(\.id) == ["b"])
    }

    @Test func `unfollowing the last player empties the feed`() async {
        let store = tempStore()
        let follows = MutableFollowSource(leagues: [leagueId], teams: ["\(leagueId):101"])
        let sync = SportsSyncService(store: store, followSource: follows, defaults: isolatedDefaults())
        sync.configure(provider: PlayerFeedProvider(monthFixtures: [match("a", "101", "201")]))
        await sync.refreshStale()
        #expect(store.snapshot(for: leagueId)?.fixtures.map(\.id) == ["a"])

        follows.setTeams([])
        sync.configure(provider: PlayerFeedProvider())
        await sync.refreshStale()
        #expect(store.snapshot(for: leagueId)?.fixtures.isEmpty == true)
    }
}
