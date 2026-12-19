//
//  SportsCacheStore.swift
//  Lume
//
//  On-disk cache for the Sports Hub. Each followed league gets ONE Codable JSON
//  snapshot (`SportsLeagueSnapshot`) written to `Caches/Sports/`, replaced
//  wholesale on every refresh — there is deliberately no SwiftData `@Model` for
//  sports data (see the Sports Hub design decisions). It is derived, re-fetchable
//  cache, so it lives in the caches directory like `ImageDiskCache`, not in the
//  catalog store.
//
//  A `nonisolated struct` so the background refresh (a `nonisolated` provider on a
//  utility Task) can read and write it without hopping to the main actor.
//

import Foundation
import OSLog

/// The full cached state for one league: its fixtures, standings and teams, plus
/// when the snapshot (and, separately, its rarely-changing team roster) was
/// fetched. `teamsFetchedAt` lets the refresh reuse the crest/colour roster for a
/// week instead of re-downloading `/teams` on every pass.
nonisolated struct SportsLeagueSnapshot: Codable, Hashable {
    var fetchedAt: Date
    var fixtures: [SportsFixture]
    var standings: [SportsStandingRow]
    var teams: [SportsTeam]
    /// When `teams` was last downloaded; `nil` for a snapshot written before this
    /// field existed, which the refresh treats as "due for a team refresh".
    var teamsFetchedAt: Date?
    /// When `standings` was last downloaded; `nil` as for `teamsFetchedAt`.
    var standingsFetchedAt: Date?

    init(
        fetchedAt: Date = Date(),
        fixtures: [SportsFixture] = [],
        standings: [SportsStandingRow] = [],
        teams: [SportsTeam] = [],
        teamsFetchedAt: Date? = nil,
        standingsFetchedAt: Date? = nil
    ) {
        self.fetchedAt = fetchedAt
        self.fixtures = fixtures
        self.standings = standings
        self.teams = teams
        self.teamsFetchedAt = teamsFetchedAt
        self.standingsFetchedAt = standingsFetchedAt
    }
}

nonisolated extension SportsLeagueSnapshot {
    /// Adds fetched fixtures to the cached ones. A source that lags behind the
    /// last one read cannot undo a result or a live score, and one that lost a
    /// live game's score cannot blank it. The order is kept, so a merge that brings
    /// nothing new leaves an equal snapshot.
    mutating func mergeFixtures(_ fetched: [SportsFixture]) {
        var positions = Dictionary(fixtures.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { _, new in new })
        for fixture in fetched {
            guard let position = positions[fixture.id] else {
                positions[fixture.id] = fixtures.count
                fixtures.append(fixture)
                continue
            }
            let held = fixtures[position]
            if fixture.isOutdated(comparedTo: held) { continue }
            fixtures[position] = fixture.keepingLiveScore(of: held)
        }
    }

    /// Whether any fixture falls in one of `months`, as counted in `timeZone`.
    func hasFixtures(in months: [DateComponents], timeZone: TimeZone) -> Bool {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return fixtures.contains { fixture in
            let start = calendar.dateComponents([.year, .month], from: fixture.startDate)
            return months.contains { $0.year == start.year && $0.month == start.month }
        }
    }

    /// Whether `fetched` holds a final result this snapshot doesn't have yet.
    func hasNewResult(in fetched: [SportsFixture]) -> Bool {
        let known = Set(fixtures.filter { $0.status.state == .final }.map(\.id))
        return fetched.contains { $0.status.state == .final && !known.contains($0.id) }
    }
}

nonisolated extension SportsFixture {
    /// Whether this copy puts the event at an earlier stage than `held` does. A
    /// postponement or a new kickoff is news, so neither counts — except against
    /// a result from a results-only source, whose result replaces the estimated
    /// start with the actual one, so a lagging copy differs in its start too.
    func isOutdated(comparedTo held: SportsFixture) -> Bool {
        let reportsLiveScores = SportsSource(id: leagueId)?.reportsLiveScores ?? true
        guard startDate == held.startDate || (!reportsLiveScores && held.status.state == .final) else { return false }
        return switch (held.status.state, status.state) {
        case (.final, .inProgress), (.final, .scheduled):
            true
        case (.inProgress, .scheduled):
            // A race weekend is live per session and scheduled again in between.
            sessions.isEmpty
        default:
            false
        }
    }

    /// This copy with the score of `held` when both are the same live game and
    /// only `held` has one. The status comes along, so the period and clock stay
    /// those the score was read at.
    func keepingLiveScore(of held: SportsFixture) -> SportsFixture {
        guard startDate == held.startDate, status.state == .inProgress, held.status.state == .inProgress,
              !hasScore, held.hasScore
        else { return self }
        var copy = self
        copy.status = held.status
        copy.home?.takeScore(from: held.home)
        copy.away?.takeScore(from: held.away)
        return copy
    }

    private var hasScore: Bool {
        [home, away].contains { $0?.score != nil || $0?.scoreText != nil || $0?.sets != nil }
    }
}

private nonisolated extension SportsCompetitor {
    mutating func takeScore(from held: SportsCompetitor?) {
        score = held?.score
        scoreText = held?.scoreText
        sets = held?.sets
    }
}

nonisolated struct SportsCacheStore {
    private let directory: URL
    private let fileManager = FileManager.default

    /// - Parameter directory: overridable for tests; defaults to `Caches/Sports/`.
    init(directory: URL? = nil) {
        if let directory {
            self.directory = directory
        } else {
            let base = fileManager.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            self.directory = base.appendingPathComponent("Sports", isDirectory: true)
        }
        try? fileManager.createDirectory(at: self.directory, withIntermediateDirectories: true)
    }

    func load(leagueId: String) -> SportsLeagueSnapshot? {
        guard let data = try? Data(contentsOf: fileURL(for: leagueId)) else { return nil }
        do {
            return try JSONDecoder().decode(SportsLeagueSnapshot.self, from: data)
        } catch {
            let message = error.localizedDescription
            Logger.sync.warning("Sports cache: decode failed for \(leagueId, privacy: .public): \(message, privacy: .public)")
            return nil
        }
    }

    func save(_ snapshot: SportsLeagueSnapshot, for leagueId: String) {
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        try? data.write(to: fileURL(for: leagueId), options: .atomic)
    }

    func removeAll() {
        try? fileManager.removeItem(at: directory)
        try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    /// A league id ("espn:soccer/ger.1") carries `:` and `/`, neither safe in a
    /// path component, so they collapse to `_`. The catalogue's slugs are unique
    /// once folded this way, so the mapping needs no hashing.
    private func fileURL(for leagueId: String) -> URL {
        let safe = leagueId
            .replacingOccurrences(of: ":", with: "_")
            .replacingOccurrences(of: "/", with: "_")
        return directory.appendingPathComponent(safe).appendingPathExtension("json")
    }
}
