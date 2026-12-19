//
//  SportsSyncService+LivePoll.swift
//  Lume
//
//  Which games, and so which days, the live poll asks for. A league of a
//  results-only source (`SportsSource.reportsLiveScores`, darts) is never asked.
//

import Foundation

nonisolated extension SportsSyncService {
    /// A game is worth polling while the snapshot calls it live — or still
    /// "scheduled" for a kickoff that has passed, which is what a stale snapshot
    /// looks like once the day's games have started. Both are bounded by
    /// `overdueLookback`: a game "live" since last night is polled (and its own
    /// day fetched) until the provider closes it out; one from last week is
    /// left to the month refresh.
    static func isOverdue(_ fixture: SportsFixture, now: Date) -> Bool {
        switch fixture.status.state {
        case .inProgress, .scheduled:
            fixture.startDate <= now && fixture.startDate > now.addingTimeInterval(-overdueLookback)
        case .final, .postponed:
            false
        }
    }

    /// The days the live poll fetches for one league, each as the earliest kickoff
    /// of an overdue fixture on that day in `timeZone`, the provider's. Empty when
    /// nothing is live or overdue, so an idle hub costs no requests.
    static func pollDays(fixtures: [SportsFixture], now: Date, timeZone: TimeZone) -> [Date] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        var seen: Set<Date> = []
        return fixtures
            .filter { isOverdue($0, now: now) }
            .map(\.startDate)
            .sorted()
            .filter { seen.insert(calendar.startOfDay(for: $0)).inserted }
    }
}
