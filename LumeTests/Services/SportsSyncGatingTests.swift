//
//  SportsSyncGatingTests.swift
//  LumeTests
//
//  When `SportsSyncService` may send a request at all: never without Lume Pro,
//  and for the automatic triggers only while a sports surface is on screen.
//

import Foundation
@testable import Lume
import Observation
import os
import Testing

private nonisolated struct FollowedLeague: SportsFollowSource {
    let followedLeagueIds: [String]
    let followedTeamIds: [String] = []
}

private final nonisolated class CallCounter: Sendable {
    private let value = OSAllocatedUnfairLock(initialState: 0)

    var count: Int {
        value.withLock { $0 }
    }

    func increment() {
        value.withLock { $0 += 1 }
    }
}

private nonisolated func makeFixture(id: String, leagueId: String, start: Date, state: SportsFixtureState) -> SportsFixture {
    SportsFixture(
        id: id,
        leagueId: leagueId,
        leagueName: "Bundesliga",
        leagueAbbreviation: "BUND",
        startDate: start,
        status: SportsFixtureStatus(state: state)
    )
}

/// Records every provider call, so a test can assert that none was made.
private nonisolated struct RecordingProvider: SportsDataProvider {
    let calls = CallCounter()

    func fixtures(league: SportsLeague, month _: DateComponents) async throws -> [SportsFixture] {
        calls.increment()
        return [makeFixture(id: "1", leagueId: league.id, start: Date().addingTimeInterval(3600), state: .scheduled)]
    }

    func fixtures(league _: SportsLeague, day _: Date) async throws -> [SportsFixture] {
        calls.increment()
        return []
    }

    func teams(league _: SportsLeague) async throws -> [SportsTeam] {
        calls.increment()
        return []
    }

    func standings(league _: SportsLeague) async throws -> [SportsStandingRow] {
        calls.increment()
        return []
    }

    func eventDetail(league _: SportsLeague, eventId _: String) async throws -> SportsEventDetail? {
        calls.increment()
        return nil
    }
}

@MainActor
@Observable
private final class Entitlement {
    var isPremium: Bool

    init(_ isPremium: Bool) {
        self.isPremium = isPremium
    }
}

@MainActor
struct SportsSyncGatingTests {
    private let leagueId = "espn:soccer/ger.1"
    private let store = SportsStore(cache: SportsCacheStore(
        directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    ))
    private let provider = RecordingProvider()

    private func service(entitlement: Entitlement, leagueId: String? = nil) -> SportsSyncService {
        let sync = SportsSyncService(
            store: store,
            followSource: FollowedLeague(followedLeagueIds: [leagueId ?? self.leagueId]),
            defaults: UserDefaults(suiteName: "sports.test." + UUID().uuidString)!
        )
        sync.configure(provider: provider, isEntitled: { entitlement.isPremium })
        return sync
    }

    private func holdOverdueGame(fetchedAt: Date = Date(), leagueId: String? = nil) {
        let leagueId = leagueId ?? self.leagueId
        store.update(
            SportsLeagueSnapshot(
                fetchedAt: fetchedAt,
                fixtures: [makeFixture(id: "live", leagueId: leagueId, start: Date().addingTimeInterval(-3600), state: .inProgress)]
            ),
            for: leagueId
        )
    }

    /// Waits for the fire-and-forget triggers to reach the provider.
    private func waitForCalls() async -> Bool {
        for _ in 0 ..< 200 where provider.calls.count == 0 {
            try? await Task.sleep(for: .milliseconds(10))
        }
        return provider.calls.count > 0
    }

    private func settle() async {
        try? await Task.sleep(for: .milliseconds(150))
    }

    @Test(arguments: ["espn:soccer/ger.1", "euroleague:basketball/euroleague", "pdc:darts/world-championship"])
    func `without Lume Pro no trigger reaches the provider`(leagueId: String) async {
        let sync = service(entitlement: Entitlement(false), leagueId: leagueId)
        sync.beginLivePolling()
        defer { sync.endLivePolling() }

        await sync.refreshStale()
        await sync.refreshAll()
        sync.syncNow()
        sync.isForeground = false
        sync.isForeground = true
        holdOverdueGame(leagueId: leagueId)
        await sync.pollTick()
        await settle()

        #expect(provider.calls.count == 0)
    }

    @Test func `with Lume Pro the poll asks for an overdue game`() async {
        let sync = service(entitlement: Entitlement(true))
        holdOverdueGame()

        await sync.pollTick()

        #expect(provider.calls.count == 1)
    }

    @Test func `with Lume Pro a darts match past its start costs no poll`() async {
        let darts = "pdc:darts/world-championship"
        let sync = service(entitlement: Entitlement(true), leagueId: darts)
        holdOverdueGame(leagueId: darts)

        await sync.pollTick()

        #expect(provider.calls.count == 0)
    }

    @Test func `an entitlement arriving while a surface is visible fetches`() async {
        let entitlement = Entitlement(false)
        let sync = service(entitlement: entitlement)
        sync.beginLivePolling()
        defer { sync.endLivePolling() }
        await sync.refreshStale()
        await settle()
        #expect(provider.calls.count == 0)

        entitlement.isPremium = true

        #expect(await waitForCalls())
    }

    @Test func `an entitlement arriving with no surface sends nothing`() async {
        let entitlement = Entitlement(false)
        let sync = service(entitlement: entitlement)

        entitlement.isPremium = true
        await settle()

        #expect(provider.calls.count == 0)
        await sync.refreshStale()
        #expect(provider.calls.count > 0)
    }

    @Test func `foreground and follow changes with no surface send nothing`() async {
        let sync = service(entitlement: Entitlement(true))

        sync.isForeground = false
        sync.isForeground = true
        sync.refreshIfVisible()
        sync.beginLivePolling()
        sync.endLivePolling()
        sync.refreshIfVisible()
        await settle()

        #expect(provider.calls.count == 0)
    }

    @Test func `foreground with a surface visible refreshes what went stale`() async {
        let sync = service(entitlement: Entitlement(true))
        sync.isForeground = false
        sync.beginLivePolling()
        defer { sync.endLivePolling() }
        await settle()
        #expect(provider.calls.count == 0)

        sync.isForeground = true

        #expect(await waitForCalls())
    }
}
