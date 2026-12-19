//
//  SportsRefreshBackoff.swift
//  Lume
//
//  When `SportsSyncService` may ask again for something that came back empty, and
//  when a league's standings are worth fetching at all. Pure state, no requests.
//

import Foundation

/// When something was last asked for, and how many answers in a row were empty.
nonisolated struct SportsBackoff {
    var attemptedAt: Date
    var emptyAnswers = 0

    /// The wait doubles with every empty answer after the first.
    func allowsRetry(now: Date) -> Bool {
        let doublings = Double(max(0, emptyAnswers - 1))
        let interval = min(SportsSyncService.retryInterval * pow(2, doublings), SportsSyncService.maxRetryInterval)
        return now.timeIntervalSince(attemptedAt) >= interval
    }
}

/// Decides when each league's standings are due: missing, `lifetime` old, or
/// after one of the league's games turned final.
nonisolated struct SportsStandingsSchedule {
    /// Also bounds how long a table the source updated late stays wrong.
    static let lifetime: TimeInterval = 60 * 60

    /// Leagues whose standings came back empty, which a cup's always do.
    private var attempts: [String: SportsBackoff] = [:]
    private var outdated: Set<String> = []

    func isDue(_ snapshot: SportsLeagueSnapshot?, leagueId: String, now: Date) -> Bool {
        guard let snapshot, !snapshot.standings.isEmpty else {
            return attempts[leagueId]?.allowsRetry(now: now) ?? true
        }
        guard !outdated.contains(leagueId), let fetchedAt = snapshot.standingsFetchedAt else { return true }
        return now.timeIntervalSince(fetchedAt) >= Self.lifetime
    }

    /// Makes the league's standings due, whatever came back last.
    mutating func reset(_ leagueId: String) {
        outdated.insert(leagueId)
        attempts[leagueId] = nil
    }

    /// Call before `fetched` is merged into `snapshot`.
    mutating func noteResults(_ fetched: [SportsFixture], snapshot: SportsLeagueSnapshot?, leagueId: String) {
        if snapshot?.hasNewResult(in: fetched) == true { outdated.insert(leagueId) }
    }

    /// Call before the request, so a game ending during it still counts.
    mutating func willFetch(_ leagueId: String) {
        outdated.remove(leagueId)
    }

    mutating func didFetch(_ rows: [SportsStandingRow], leagueId: String, now: Date) {
        if rows.isEmpty {
            outdated.insert(leagueId)
            let emptyAnswers = attempts[leagueId]?.emptyAnswers ?? 0
            attempts[leagueId] = SportsBackoff(attemptedAt: now, emptyAnswers: emptyAnswers + 1)
        } else {
            attempts[leagueId] = nil
        }
    }
}
