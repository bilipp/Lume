//
//  EuroLeagueLiveScores.swift
//  Lume
//
//  Live scores for `EuroLeagueClient`. The season's games list is up to two hours
//  old, so a game under way is asked for one by one at the league's live service,
//  whose answers are kept here: a failed request then falls back to the last known
//  score, and a finished game is not asked for again while the list lags behind.
//

import Foundation

/// The score and status of a game that has tipped off, as the live service gave it.
nonisolated struct EuroLeagueLiveResult: Equatable {
    /// Both `nil` unless the service named both.
    let homeScore: Int?
    let awayScore: Int?
    let status: SportsFixtureStatus
}

nonisolated extension EuroLeagueLiveResult {
    /// `nil` for a header that shows no sign of play: the service may answer
    /// before tip-off, with the same `Live: false` it uses for a finished game.
    init?(header: EuroLeagueHeader) {
        let home = header.scoreA?.stringValue.flatMap(Self.number)
        let away = header.scoreB?.stringValue.flatMap(Self.number)
        let elapsed = Self.seconds(header.gameTime) ?? 0
        let remaining = Self.seconds(header.remainingPartialTime)
        let hasPoints = (home ?? 0) + (away ?? 0) > 0
        let isLive = header.live == true
        guard isLive || hasPoints else { return nil }

        let period = Self.number(header.quarter?.stringValue ?? "").flatMap { $0 > 0 ? $0 : nil }
            ?? Self.period(endingAt: elapsed + (remaining ?? 0))
        let isComplete = home != nil && away != nil
        homeScore = isComplete ? home : nil
        awayScore = isComplete ? away : nil
        // A level score is the break before overtime, never a result.
        if !isLive, elapsed >= Self.regulation, let home, let away, home != away {
            status = SportsFixtureStatus(state: .final, typeName: "STATUS_FINAL", period: period)
        } else if remaining == 0, elapsed > 0 {
            let typeName = period == 2 ? "STATUS_HALFTIME" : "STATUS_END_PERIOD"
            status = SportsFixtureStatus(state: .inProgress, typeName: typeName, period: period)
        } else {
            status = SportsFixtureStatus(
                state: .inProgress,
                typeName: "STATUS_IN_PROGRESS",
                period: period,
                clock: remaining.map { String(format: "%d:%02d", $0 / 60, $0 % 60) }
            )
        }
    }

    private static let quarter = 10 * 60
    private static let regulation = 4 * quarter
    private static let overtime = 5 * 60

    /// The period that ends at `end` seconds of playing time, overtimes counting
    /// on from 5.
    private static func period(endingAt end: Int) -> Int? {
        guard end > 0 else { return nil }
        if end <= regulation { return (end + quarter - 1) / quarter }
        return 4 + (end - regulation + overtime - 1) / overtime
    }

    private static func number(_ text: String) -> Int? {
        Int(text.trimmingCharacters(in: .whitespaces))
    }

    /// "07:30" in seconds.
    private static func seconds(_ clock: String?) -> Int? {
        let parts = (clock ?? "").split(separator: ":").map { number(String($0)) }
        guard parts.count == 2, let minutes = parts[0], let seconds = parts[1] else { return nil }
        return minutes * 60 + seconds
    }
}

/// The last known live result of every game asked for, by game identifier.
actor EuroLeagueLiveScores {
    /// How long a game counts as under way after its tip-off, or after it was
    /// last seen live. Covers the game itself plus the season list's delay.
    static let inProgressWindow: TimeInterval = 4 * 60 * 60

    /// How long a game past its window is left alone after an answer without a
    /// sign of play: one called off that the season list still shows as due.
    private static let emptyAnswerBackoff: TimeInterval = 5 * 60

    private struct Record {
        let result: EuroLeagueLiveResult
        let expires: Date
    }

    private let http: EuroLeagueHTTP
    private var records: [String: Record] = [:]
    private var emptyAnswers: [String: Date] = [:]

    init(http: EuroLeagueHTTP) {
        self.http = http
    }

    /// The results still worth showing at `now`. Sends nothing.
    func held(now: Date) -> [String: EuroLeagueLiveResult] {
        records.filter { $0.value.expires > now }.mapValues(\.result)
    }

    /// Asks for each game without a known final result. A request that fails or
    /// says nothing of use leaves what is held.
    func refresh(_ games: [(id: String, tipOff: Date)], now: Date) async {
        let open = games.filter { game in
            if records[game.id]?.result.status.state == .final { return false }
            guard let emptyAt = emptyAnswers[game.id],
                  now >= game.tipOff.addingTimeInterval(Self.inProgressWindow)
            else { return true }
            return now.timeIntervalSince(emptyAt) >= Self.emptyAnswerBackoff
        }
        let http = http
        await withTaskGroup(of: (String, Record?).self) { group in
            for game in open {
                group.addTask {
                    guard let url = EuroLeagueHTTP.headerURL(gameId: game.id),
                          let header: EuroLeagueHeader = await http.fetch(url, ignoringCache: true),
                          let result = EuroLeagueLiveResult(header: header)
                    else { return (game.id, nil) }
                    let expires: Date = if result.status.state == .final {
                        .distantFuture
                    } else {
                        (header.live == true ? now : game.tipOff).addingTimeInterval(Self.inProgressWindow)
                    }
                    return (game.id, Record(result: result, expires: expires))
                }
            }
            for await (id, record) in group {
                emptyAnswers[id] = record == nil ? now : nil
                if let record { store(record, for: id) }
            }
        }
    }

    /// Overlapping refreshes can answer out of order, so a final result stays, and
    /// a score is not given up for an answer without one.
    private func store(_ record: Record, for id: String) {
        if let held = records[id]?.result {
            if held.status.state == .final { return }
            if held.homeScore != nil, record.result.homeScore == nil { return }
        }
        records[id] = record
    }
}
