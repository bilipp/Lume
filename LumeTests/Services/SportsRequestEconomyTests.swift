//
//  SportsRequestEconomyTests.swift
//  LumeTests
//
//  What a pass asks for. The live poll: only the leagues with a game on, and only
//  the provider days those games are filed under. The full refresh: an off-season
//  league ever less often, and standings only when they can have changed.
//

import Foundation
@testable import Lume
import Testing

private nonisolated struct FollowedLeagues: SportsFollowSource {
    let followedLeagueIds: [String]
    let followedTeamIds: [String] = []
}

/// Records every call; a day call as the league and the instant asked for.
private actor RecordingProvider: SportsDataProvider {
    struct DayCall: Hashable {
        let leagueId: String
        let day: Date
    }

    private(set) var dayCalls: [DayCall] = []
    private(set) var otherCalls = 0

    func fixtures(league _: SportsLeague, month _: DateComponents) async throws -> [SportsFixture] {
        otherCalls += 1
        return []
    }

    func fixtures(league: SportsLeague, day: Date) async throws -> [SportsFixture] {
        dayCalls.append(DayCall(leagueId: league.id, day: day))
        return []
    }

    nonisolated func dayTimeZone(for league: SportsLeague) -> TimeZone {
        ESPNClient.shared.dayTimeZone(for: league)
    }

    func teams(league _: SportsLeague) async throws -> [SportsTeam] {
        otherCalls += 1
        return []
    }

    func standings(league _: SportsLeague) async throws -> [SportsStandingRow] {
        otherCalls += 1
        return []
    }

    func eventDetail(league _: SportsLeague, eventId _: String) async throws -> SportsEventDetail? {
        otherCalls += 1
        return nil
    }
}

private nonisolated func date(_ iso: String) -> Date {
    ISO8601DateFormatter().date(from: iso)!
}

@MainActor
struct SportsRequestEconomyTests {
    private static let bundesliga = "espn:soccer/ger.1"
    private static let nba = "espn:basketball/nba"
    private static let nfl = "espn:football/nfl"

    private let provider = RecordingProvider()
    private let store = SportsStore(cache: SportsCacheStore(
        directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    ))

    /// A service following every given league, each fresh at `now` and holding
    /// games with these kickoffs and states.
    private func service(
        now: Date,
        games: KeyValuePairs<String, [(kickoff: String, state: SportsFixtureState)]>
    ) -> SportsSyncService {
        for (leagueId, entries) in games {
            let fixtures = entries.enumerated().map { index, entry in
                SportsFixture(
                    id: "\(leagueId)-\(index)",
                    leagueId: leagueId,
                    leagueName: "Test League",
                    leagueAbbreviation: "TEST",
                    startDate: date(entry.kickoff),
                    status: SportsFixtureStatus(state: entry.state)
                )
            }
            store.update(SportsLeagueSnapshot(fetchedAt: now, fixtures: fixtures), for: leagueId)
        }
        let sync = SportsSyncService(
            store: store,
            followSource: FollowedLeagues(followedLeagueIds: games.map(\.key)),
            defaults: UserDefaults(suiteName: "sports.test." + UUID().uuidString)!
        )
        sync.configure(provider: provider)
        return sync
    }

    @Test func `only leagues with a game on are asked, each for its own days`() async {
        let now = date("2026-12-17T01:00:00Z")
        let sync = service(now: now, games: [
            Self.bundesliga: [("2026-12-15T19:30:00Z", .inProgress)],
            Self.nba: [("2026-12-17T00:30:00Z", .inProgress)],
            Self.nfl: [("2026-12-18T01:15:00Z", .scheduled), ("2026-12-14T18:00:00Z", .final)]
        ])

        await sync.pollTick(now: now)

        #expect(await Set(provider.dayCalls) == [
            .init(leagueId: Self.bundesliga, day: date("2026-12-15T19:30:00Z")),
            .init(leagueId: Self.nba, day: date("2026-12-17T00:30:00Z"))
        ])
        #expect(await provider.dayCalls.count == 2)
        #expect(await provider.otherCalls == 0)
    }

    @Test func `games on one provider day cost one request`() async {
        // 23:00Z and 02:30Z are two UTC days but one Eastern evening; the next
        // evening's game is a second day.
        let now = date("2026-12-18T01:00:00Z")
        let sync = service(now: now, games: [
            Self.nba: [
                ("2026-12-17T02:30:00Z", .inProgress),
                ("2026-12-16T23:00:00Z", .inProgress),
                ("2026-12-18T00:00:00Z", .scheduled)
            ]
        ])

        await sync.pollTick(now: now)

        let days = await provider.dayCalls.map(\.day).sorted()
        #expect(days == [date("2026-12-16T23:00:00Z"), date("2026-12-18T00:00:00Z")])
    }

    @Test func `nothing is asked when no game is on`() async {
        let now = date("2026-12-17T12:00:00Z")
        let sync = service(now: now, games: [
            Self.bundesliga: [("2026-12-17T19:30:00Z", .scheduled), ("2026-12-16T19:30:00Z", .final)],
            Self.nba: [("2026-12-17T00:30:00Z", .postponed)],
            Self.nfl: []
        ])

        await sync.pollTick(now: now)

        #expect(await provider.dayCalls.isEmpty)
        #expect(await provider.otherCalls == 0)
    }

    @Test func `a darts league is never day-polled, whatever its matches say`() async {
        let darts = "pdc:darts/world-championship"
        let now = date("2026-12-17T21:00:00Z")
        let sync = service(now: now, games: [
            darts: [("2026-12-17T19:30:00Z", .scheduled), ("2026-12-17T20:15:00Z", .inProgress)],
            Self.nba: [("2026-12-17T20:30:00Z", .inProgress)]
        ])

        await sync.pollTick(now: now)

        #expect(await provider.dayCalls == [.init(leagueId: Self.nba, day: date("2026-12-17T20:30:00Z"))])
        #expect(await provider.otherCalls == 0)
    }

    @Test func `the poll follows the clock past a kickoff`() async {
        let kickoff = "2026-12-17T19:30:00Z"
        let before = date("2026-12-17T19:29:00Z")
        let sync = service(now: before, games: [Self.bundesliga: [(kickoff, .scheduled)]])

        await sync.pollTick(now: before)
        #expect(await provider.dayCalls.isEmpty)

        await sync.pollTick(now: date("2026-12-17T19:31:00Z"))
        #expect(await provider.dayCalls == [.init(leagueId: Self.bundesliga, day: date(kickoff))])
    }
}

// MARK: - ESPN's day

/// The `dates` value is the provider's day of the kickoff, whatever zone the
/// viewer is in: the request is built from the instant alone.
extension SportsRequestEconomyTests {
    @Test(arguments: [
        // An afternoon Bundesliga game, 15:30 in Berlin.
        ("espn:soccer/ger.1", "2031-12-13T14:30:00Z", "20311213"),
        // 01:30 in Berlin, the evening before in New York.
        ("espn:basketball/nba", "2031-12-17T00:30:00Z", "20311216"),
        ("espn:soccer/usa.1", "2031-10-25T02:30:00Z", "20311024"),
        // A tennis placeholder start is Eastern midnight, in winter and summer time.
        ("espn:tennis/atp", "2031-01-11T05:00:00Z", "20310111"),
        ("espn:tennis/atp", "2031-07-06T04:00:00Z", "20310706"),
        // Cricket goes by the date at the ground: Ranchi 09:30, Sydney 10:30, London 18:30.
        ("espn:cricket/8050", "2031-11-02T04:00:00Z", "20311102"),
        ("espn:cricket/8043", "2031-12-02T23:30:00Z", "20311203"),
        ("espn:cricket/8053", "2031-07-10T17:30:00Z", "20310710")
    ])
    func `ESPN is asked for its own day of the kickoff`(leagueId: String, kickoff: String, expected: String) async throws {
        let league = try #require(SportsCatalog.league(id: leagueId))
        let event = """
        {"events": [{"id": "1", "date": "2031-01-01T00:00Z", "groupings": [{"grouping": {"slug": "mens-singles"},
          "competitions": [{"id": "1", "date": "2031-01-01T00:00Z", "competitors": [
            {"homeAway": "home", "athlete": {"displayName": "A"}, "id": "1"},
            {"homeAway": "away", "athlete": {"displayName": "B"}, "id": "2"}]}]}]}]}
        """
        StubURLProtocol.register(
            host: "site.api.espn.com",
            query: (name: "dates", value: expected),
            response: .init(body: event)
        )

        let fixtures = try await ESPNClient(session: StubURLProtocol.makeSession())
            .fixtures(league: league, day: date(kickoff))

        #expect(!fixtures.isEmpty)
    }
}

// MARK: - Game detail

@MainActor
struct SportsDetailRequestTests {
    private let store = SportsStore(cache: SportsCacheStore(
        directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    ))

    private func game(_ state: SportsFixtureState, leagueId: String = "espn:soccer/ger.1") -> SportsFixture {
        SportsFixture(
            id: "1",
            leagueId: leagueId,
            leagueName: "Test League",
            leagueAbbreviation: "TEST",
            startDate: date("2026-12-17T19:30:00Z"),
            status: SportsFixtureStatus(state: state)
        )
    }

    private func hold(_ fixture: SportsFixture) {
        store.update(SportsLeagueSnapshot(fixtures: [fixture]), for: fixture.leagueId)
    }

    @Test func `detail is requested only for live and finished games`() {
        #expect(SportsFixtureState.inProgress.hasEventDetail)
        #expect(SportsFixtureState.final.hasEventDetail)
        #expect(!SportsFixtureState.scheduled.hasEventDetail)
        #expect(!SportsFixtureState.postponed.hasEventDetail)
    }

    @Test func `a darts match's detail is requested only once it is over`() {
        let darts = "pdc:darts/world-championship"
        #expect(game(.final, leagueId: darts).hasEventDetail)
        #expect(!game(.inProgress, leagueId: darts).hasEventDetail)
        #expect(!game(.scheduled, leagueId: darts).hasEventDetail)
        #expect(!game(.postponed, leagueId: darts).hasEventDetail)
        #expect(game(.inProgress, leagueId: "euroleague:basketball/euroleague").hasEventDetail)
    }

    @Test func `a game that starts while its sheet is open becomes due for detail`() {
        let opened = game(.scheduled)
        hold(opened)
        #expect(!store.current(opened).status.state.hasEventDetail)

        hold(game(.inProgress))

        #expect(store.current(opened).status.state.hasEventDetail)
    }

    @Test func `an opened game keeps its state when the cache has none or an older one`() {
        let opened = game(.final)
        #expect(store.current(opened) == opened)

        hold(game(.inProgress))

        #expect(store.current(opened) == opened)
    }
}

// MARK: - Poll after a refresh

/// Like the EuroLeague's client: a month has the live game without a score, its
/// day has the score.
private actor LiveGameProvider: SportsDataProvider {
    private let kickoff: Date
    private(set) var monthCalls: [String] = []
    private(set) var dayCalls: [String] = []

    init(kickoff: Date) {
        self.kickoff = kickoff
    }

    private func game(_ league: SportsLeague, score: Int?) -> SportsFixture {
        func side(_ id: String) -> SportsCompetitor {
            SportsCompetitor(
                team: SportsTeam(leagueId: league.id, teamId: id, name: id, shortName: id, abbreviation: id),
                score: score
            )
        }
        return SportsFixture(
            id: "\(league.id)-1",
            leagueId: league.id,
            leagueName: "Test League",
            leagueAbbreviation: "TEST",
            startDate: kickoff,
            status: SportsFixtureStatus(state: .inProgress),
            home: side("AAA"),
            away: side("BBB")
        )
    }

    func fixtures(league: SportsLeague, month _: DateComponents) async throws -> [SportsFixture] {
        monthCalls.append(league.id)
        return [game(league, score: nil)]
    }

    func fixtures(league: SportsLeague, day _: Date) async throws -> [SportsFixture] {
        dayCalls.append(league.id)
        return [game(league, score: 57)]
    }

    nonisolated func monthFixturesIncludeLiveScores(for league: SportsLeague) -> Bool {
        league.source != .euroleague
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
struct SportsPollAfterRefreshTests {
    @Test func `a just refreshed league is day-polled in the same tick only for the EuroLeague`() async {
        let euroleague = "euroleague:basketball/euroleague"
        let nba = "espn:basketball/nba"
        // Mid-month, so a pass is one month request.
        let now = date("2026-12-17T20:00:00Z")
        let provider = LiveGameProvider(kickoff: date("2026-12-17T19:00:00Z"))
        let store = SportsStore(cache: SportsCacheStore(
            directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        ))
        let sync = SportsSyncService(
            store: store,
            followSource: FollowedLeagues(followedLeagueIds: [euroleague, nba]),
            defaults: UserDefaults(suiteName: "sports.test." + UUID().uuidString)!
        )
        sync.configure(provider: provider)

        await sync.pollTick(now: now)

        #expect(await provider.monthCalls.sorted() == [nba, euroleague].sorted())
        #expect(await provider.dayCalls == [euroleague])
        #expect(store.snapshot(for: euroleague)?.fixtures.first?.home?.score == 57)
    }
}

// MARK: - Full refresh

/// Answers with whatever it currently holds and counts the calls.
private actor SeasonProvider: SportsDataProvider {
    private var held: [SportsFixture]
    private var table: [SportsStandingRow]
    private(set) var monthPasses = 0
    private(set) var standingsCalls = 0

    init(fixtures: [SportsFixture] = [], hasTable: Bool = false) {
        held = fixtures
        table = hasTable ? [SportsStandingRow(id: "1", teamId: "1", name: "Test Team", rank: 1, points: 3)] : []
    }

    func set(fixtures: [SportsFixture]) {
        held = fixtures
    }

    func failEverything() {
        held = []
        table = []
    }

    func fixtures(league _: SportsLeague, month _: DateComponents) async throws -> [SportsFixture] {
        monthPasses += 1
        return held
    }

    func fixtures(league _: SportsLeague, day _: Date) async throws -> [SportsFixture] {
        held
    }

    func teams(league _: SportsLeague) async throws -> [SportsTeam] {
        []
    }

    func standings(league _: SportsLeague) async throws -> [SportsStandingRow] {
        standingsCalls += 1
        return table
    }

    func eventDetail(league _: SportsLeague, eventId _: String) async throws -> SportsEventDetail? {
        nil
    }
}

@MainActor
struct SportsRefreshEconomyTests {
    private let leagueId = "espn:soccer/ger.1"
    /// Mid-month, so a pass is one month request.
    private let start = date("2026-12-10T12:00:00Z")
    private let store = SportsStore(cache: SportsCacheStore(
        directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    ))

    private func service(_ provider: SeasonProvider, leagueId: String? = nil) -> SportsSyncService {
        let sync = SportsSyncService(
            store: store,
            followSource: FollowedLeagues(followedLeagueIds: [leagueId ?? self.leagueId]),
            defaults: UserDefaults(suiteName: "sports.test." + UUID().uuidString)!
        )
        sync.configure(provider: provider)
        return sync
    }

    private func game(_ state: SportsFixtureState) -> SportsFixture {
        SportsFixture(
            id: "1",
            leagueId: leagueId,
            leagueName: "Test League",
            leagueAbbreviation: "TEST",
            startDate: start.addingTimeInterval(-3600),
            status: SportsFixtureStatus(state: state)
        )
    }

    /// Refreshes once a minute, as the live loop does while a surface is open.
    private func refreshEveryMinute(_ sync: SportsSyncService, minutes: Range<Int>) async {
        for minute in minutes {
            await sync.refreshStale(now: start.addingTimeInterval(Double(minute) * 60))
        }
    }

    @Test func `a league that keeps answering empty is asked ever less often`() async {
        let provider = SeasonProvider()
        let sync = service(provider)

        // Minutes 0, 1, 3, 7, 15, 30 and 45.
        await refreshEveryMinute(sync, minutes: 0 ..< 60)

        #expect(await provider.monthPasses == 7)
    }

    @Test func `a darts series between its events is asked ever less often`() async {
        let provider = SeasonProvider()
        let sync = service(provider, leagueId: "pdc:darts/world-matchplay")

        await refreshEveryMinute(sync, minutes: 0 ..< 60)

        #expect(await provider.monthPasses == 7)
    }

    @Test func `an off-season league with a table outlasts the freshness window`() async {
        let provider = SeasonProvider(hasTable: true)
        let sync = service(provider)

        // Minutes 0, 5, 10, 15, 23, 38 and 53, against twelve at five-minute steps.
        await refreshEveryMinute(sync, minutes: 0 ..< 60)

        #expect(await provider.monthPasses == 7)
        #expect(store.refreshError == false)
    }

    @Test func `a league whose known fixtures stop arriving is retried every minute`() async {
        let provider = SeasonProvider(fixtures: [game(.final)], hasTable: true)
        let sync = service(provider)
        await sync.refreshStale(now: start)
        await provider.failEverything()

        await refreshEveryMinute(sync, minutes: 5 ..< 15)

        #expect(await provider.monthPasses == 11)
        #expect(store.refreshError)
    }

    @Test func `fixtures arriving end the backoff`() async {
        let provider = SeasonProvider()
        let sync = service(provider)
        await refreshEveryMinute(sync, minutes: 0 ..< 10)
        await provider.set(fixtures: [game(.scheduled)])
        await refreshEveryMinute(sync, minutes: 10 ..< 16)
        let filled = await provider.monthPasses

        await sync.refreshStale(now: start.addingTimeInterval(20 * 60))

        #expect(await provider.monthPasses == filled + 1)
    }

    @Test func `standings are kept until they are an hour old`() async {
        let provider = SeasonProvider(fixtures: [game(.final)], hasTable: true)
        let sync = service(provider)

        await refreshEveryMinute(sync, minutes: 0 ..< 60)
        #expect(await provider.monthPasses == 12)
        #expect(await provider.standingsCalls == 1)

        await sync.refreshStale(now: start.addingTimeInterval(SportsStandingsSchedule.lifetime))
        #expect(await provider.standingsCalls == 2)
    }

    @Test func `a result in the month refresh brings the standings along once`() async {
        let provider = SeasonProvider(fixtures: [game(.inProgress)], hasTable: true)
        let sync = service(provider)
        await sync.refreshStale(now: start)
        await provider.set(fixtures: [game(.final)])

        await refreshEveryMinute(sync, minutes: 5 ..< 20)

        #expect(await provider.standingsCalls == 2)
    }

    @Test func `a result in the live poll makes the next refresh fetch standings`() async {
        let provider = SeasonProvider(fixtures: [game(.inProgress)], hasTable: true)
        let sync = service(provider)
        await sync.refreshStale(now: start)
        await provider.set(fixtures: [game(.final)])

        await sync.pollTick(now: start.addingTimeInterval(60))
        #expect(store.snapshot(for: leagueId)?.fixtures.first?.status.state == .final)
        #expect(await provider.standingsCalls == 1)

        await sync.refreshStale(now: start.addingTimeInterval(SportsSyncService.freshness))
        #expect(await provider.standingsCalls == 2)
    }

    @Test func `a competition without a table is not asked for one on every refresh`() async {
        let provider = SeasonProvider(fixtures: [game(.scheduled)])
        let sync = service(provider)

        // Minutes 0, 5, 10, 15, 25, 40 and 55.
        await refreshEveryMinute(sync, minutes: 0 ..< 60)

        #expect(await provider.monthPasses == 12)
        #expect(await provider.standingsCalls == 7)
    }

    @Test func `a manual refresh asks for the standings whatever their age`() async {
        let provider = SeasonProvider(fixtures: [game(.final)], hasTable: true)
        let sync = service(provider)

        await sync.refreshAll()
        await sync.refreshAll()

        #expect(await provider.standingsCalls == 2)
    }
}
