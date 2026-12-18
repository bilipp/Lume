//
//  SportsJoinedRefreshTests.swift
//  LumeTests
//
//  What `SportsSyncService` asks for when a refresh is requested while another
//  one is still running.
//

import Foundation
@testable import Lume
import os
import Testing

private final nonisolated class MutableFollows: SportsFollowSource {
    let ids: OSAllocatedUnfairLock<[String]>

    init(_ ids: [String]) {
        self.ids = OSAllocatedUnfairLock(initialState: ids)
    }

    var followedLeagueIds: [String] {
        ids.withLock { $0 }
    }

    var followedTeamIds: [String] {
        []
    }
}

/// Holds every month request of one league until `release()`, then answers
/// nothing for it.
private actor GatedProvider: SportsDataProvider {
    private let gatedLeagueId: String
    private var isOpen = false
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private(set) var monthCalls: [String] = []

    init(gating leagueId: String) {
        gatedLeagueId = leagueId
    }

    func release() {
        isOpen = true
        waiting.forEach { $0.resume() }
        waiting = []
    }

    func fixtures(league: SportsLeague, month _: DateComponents) async throws -> [SportsFixture] {
        monthCalls.append(league.id)
        if league.id == gatedLeagueId, !isOpen {
            await withCheckedContinuation { waiting.append($0) }
        }
        return []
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

@MainActor
struct SportsJoinedRefreshTests {
    private let first = "espn:soccer/ger.1"
    private let second = "espn:basketball/nba"
    private let third = "espn:football/nfl"
    /// Mid-month, so a pass is one month request.
    private let start = ISO8601DateFormatter().date(from: "2026-12-10T12:00:00Z")!
    private let follows = MutableFollows(["espn:soccer/ger.1"])
    private let provider = GatedProvider(gating: "espn:soccer/ger.1")
    private let store = SportsStore(cache: SportsCacheStore(
        directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    ))

    private func service(isEntitled: @escaping () -> Bool = { true }) -> SportsSyncService {
        let sync = SportsSyncService(
            store: store,
            followSource: follows,
            defaults: UserDefaults(suiteName: "sports.test." + UUID().uuidString)!
        )
        sync.configure(provider: provider, isEntitled: isEntitled)
        return sync
    }

    private func waitForFirstRequest() async throws {
        for _ in 0 ..< 500 {
            if await !provider.monthCalls.isEmpty { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("The first refresh never reached the provider")
    }

    /// Starts a refresh after `seconds` and returns once it waits for the running one.
    private func join(_ sync: SportsSyncService, after seconds: TimeInterval = 0) async -> Task<Void, Never> {
        let now = start.addingTimeInterval(seconds)
        let task = Task { await sync.refreshStale(now: now) }
        try? await Task.sleep(for: .milliseconds(50))
        return task
    }

    @Test func `a league followed during a refresh is fetched right after it`() async throws {
        let sync = service()
        let running = await join(sync)
        try await waitForFirstRequest()

        follows.ids.withLock { $0 = [first, second] }
        // Past the first league's retry interval, so it counts as stale again.
        let joined = await join(sync, after: 90)
        follows.ids.withLock { $0 = [first, second, third] }
        let joinedLater = await join(sync, after: 90)
        #expect(await provider.monthCalls == [first])

        await provider.release()
        await running.value
        await joined.value
        await joinedLater.value

        #expect(await provider.monthCalls.sorted() == [first, second, third].sorted())
        #expect(!sync.isSyncing)
    }

    @Test func `a joined refresh sends nothing once Lume Pro is gone`() async throws {
        var isEntitled = true
        let sync = service { isEntitled }
        let running = await join(sync)
        try await waitForFirstRequest()
        follows.ids.withLock { $0 = [first, second] }
        let joined = await join(sync)

        isEntitled = false
        await provider.release()
        await running.value
        await joined.value

        #expect(await provider.monthCalls == [first])
    }
}
