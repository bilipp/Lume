//
//  EuroLeagueClientTests+Live.swift
//  LumeTests
//
//  The live-score and game-detail half of `EuroLeagueClientTests`.
//

import Foundation
@testable import Lume
import os
import Testing

extension EuroLeagueClientTests {
    private static let liveHost = "live.euroleague.net"
    private static let tipOff = "2030-11-10T19:00:00Z"
    private static let duringGame = "2030-11-10T20:00:00Z"

    private static func header(
        live: Bool,
        _ home: String,
        _ away: String,
        quarter: String = "",
        gameTime: String,
        remaining: String
    ) -> StubURLProtocol.Response {
        .init(body: """
        {"Live": \(live), "ScoreA": "\(home)", "ScoreB": "\(away)", "Quarter": "\(quarter)", "GameTime": "\(gameTime)",
         "RemainingPartialTime": "\(remaining)", "CodeTeamA": "AAA       ", "CodeTeamB": "BBB       "}
        """)
    }

    private static let thirdQuarter = header(live: true, "57", "62", quarter: "3", gameTime: "22:30", remaining: "07:30")
    private static let finished = header(live: false, "80", "75", gameTime: "40:00", remaining: "00:00")

    private static func serveLive(_ response: StubURLProtocol.Response) {
        StubURLProtocol.register(host: liveHost) { _ in response }
    }

    private static var liveRequests: [URLRequest] {
        StubURLProtocol.requests(host: liveHost)
    }

    private static func clockedClient(_ start: String) throws -> (EuroLeagueClient, OSAllocatedUnfairLock<Date>) {
        let clock = try OSAllocatedUnfairLock(initialState: date(start))
        let client = EuroLeagueClient(session: StubURLProtocol.makeSession(), calendar: berlin) { clock.withLock { $0 } }
        return (client, clock)
    }

    private func today(_ client: EuroLeagueClient) async throws -> SportsFixture {
        try await #require(client.fixtures(league: league, day: Self.date(Self.tipOff)).first)
    }

    // MARK: - Merge

    @Test func `a day request adds the live score and clock`() async throws {
        Self.serve(games: [Self.game(7, Self.tipOff)])
        Self.serveLive(Self.thirdQuarter)
        let fixture = try await today(Self.client(now: Self.duringGame))

        #expect(fixture.status.state == .inProgress)
        #expect(fixture.status.period == 3)
        #expect(fixture.status.localizedLiveDetail(family: fixture.periodFamily) == "7:30 · 3rd Quarter")
        #expect(fixture.scoreLine == "57 – 62")
        #expect(fixture.away?.isWinner == false)
        #expect(Self.liveRequests.map { $0.url?.absoluteString }
            == ["https://live.euroleague.net/api/Header?gamecode=7&seasoncode=E2030"])
    }

    @Test func `a month request shows the held live score without asking`() async throws {
        Self.serve(games: [Self.game(7, Self.tipOff)])
        Self.serveLive(Self.thirdQuarter)
        let client = try Self.client(now: Self.duringGame)

        let before = try await client.fixtures(league: league, month: Self.november)
        #expect(before.first?.home?.score == nil)
        #expect(Self.liveRequests.isEmpty)

        _ = try await today(client)
        let after = try await client.fixtures(league: league, month: Self.november)
        #expect(after.first?.home?.score == 57)
        #expect(after.first?.status.period == 3)
        #expect(Self.liveRequests.count == 1)
    }

    @Test func `only games that can be under way are asked for`() async throws {
        Self.serve(games: [
            Self.game(1, "2030-11-10T17:00:00Z", score: (80, 70)),
            Self.game(2, "2030-11-10T17:00:00Z", status: "Postponed"),
            Self.game(3, "2030-11-10T17:00:00Z", confirmedHour: false),
            Self.game(4, "2030-11-10T21:00:00Z"),
            Self.game(5, "2030-11-07T19:00:00Z"),
            Self.game(6, Self.tipOff)
        ])
        Self.serveLive(.init())
        let client = try Self.client(now: Self.duringGame)
        _ = try await client.fixtures(league: league, day: Self.date("2030-11-07T19:00:00Z"))
        #expect(Self.liveRequests.isEmpty)
        _ = try await today(client)
        #expect(Self.liveRequests.map { $0.url?.query } == ["gamecode=6&seasoncode=E2030"])
    }

    // MARK: - Failures

    @Test(arguments: [
        StubURLProtocol.Response(status: 429),
        .init(status: 404),
        .init(),
        .init(body: "<html>error</html>"),
        header(live: false, "0", "0", gameTime: "00:00", remaining: "00:00"),
        header(live: false, "", "", gameTime: "", remaining: "")
    ])
    func `a header without a score leaves the game live and scoreless`(response: StubURLProtocol.Response) async throws {
        Self.serve(games: [Self.game(7, Self.tipOff)])
        Self.serveLive(response)
        let fixture = try await today(Self.client(now: Self.duringGame))
        #expect(fixture.status.state == .inProgress)
        #expect(fixture.home?.score == nil)
        #expect(fixture.away?.score == nil)
        #expect(fixture.scoreLine == "–")
        #expect(Self.liveRequests.count == 1)
    }

    @Test(arguments: [
        StubURLProtocol.Response(status: 429),
        .init(),
        header(live: true, "", "", gameTime: "", remaining: "")
    ])
    func `a failed header keeps the last live score`(failure: StubURLProtocol.Response) async throws {
        Self.serve(games: [Self.game(7, Self.tipOff)])
        Self.serveLive(Self.thirdQuarter)
        let (client, clock) = try Self.clockedClient(Self.duringGame)
        _ = try await today(client)

        Self.serveLive(failure)
        clock.withLock { $0 += 60 }
        let fixture = try await today(client)
        #expect(fixture.scoreLine == "57 – 62")
        #expect(fixture.status.period == 3)
        #expect(Self.liveRequests.count == 1)
    }

    @Test func `a live score is dropped hours after it was last seen`() async throws {
        Self.serve(games: [Self.game(7, Self.tipOff)])
        Self.serveLive(Self.thirdQuarter)
        let (client, clock) = try Self.clockedClient(Self.duringGame)
        _ = try await today(client)

        Self.serveLive(.init(status: 404))
        clock.withLock { $0 += 4 * 3600 }
        let fixture = try await today(client)
        #expect(fixture.status.state == .scheduled)
        #expect(fixture.home?.score == nil)
    }

    @Test func `a game long past tip-off without a sign of play is asked for less often`() async throws {
        Self.serve(games: [Self.game(7, Self.tipOff)])
        Self.serveLive(.init())
        let (client, clock) = try Self.clockedClient("2030-11-10T22:58:00Z")
        func requests(after delay: TimeInterval) async throws -> Int {
            clock.withLock { $0 += delay }
            Self.serveLive(.init())
            _ = try await today(client)
            return Self.liveRequests.count
        }
        #expect(try await requests(after: 0) == 1)
        #expect(try await requests(after: 60) == 1)
        #expect(try await requests(after: 60) == 0)
        #expect(try await requests(after: 180) == 0)
        #expect(try await requests(after: 60) == 1)
    }

    // MARK: - Final

    @Test func `a final header is remembered and not asked for again`() async throws {
        Self.serve(games: [Self.game(7, Self.tipOff)])
        Self.serveLive(Self.finished)
        let (client, clock) = try Self.clockedClient("2030-11-10T21:00:00Z")

        let final = try await today(client)
        #expect(final.status.state == .final)
        #expect(final.scoreLine == "80 – 75")
        #expect(final.home?.isWinner == true)
        #expect(final.status.localizedEndingQualifier(family: final.periodFamily) == nil)

        clock.withLock { $0 += 6 * 3600 }
        #expect(try await today(client).status.state == .final)
        let month = try await client.fixtures(league: league, month: Self.november)
        #expect(month.first?.home?.score == 80)
        #expect(Self.liveRequests.count == 1)
    }

    @Test func `the season list's result replaces the header's`() async throws {
        Self.serve(games: [Self.game(7, Self.tipOff)])
        Self.serveLive(Self.finished)
        let (client, clock) = try Self.clockedClient("2030-11-10T21:00:00Z")
        _ = try await today(client)

        Self.serve(games: [Self.game(7, Self.tipOff, score: (81, 75))])
        clock.withLock { $0 += 2 * 3600 }
        #expect(try await today(client).scoreLine == "81 – 75")
    }

    @Test(arguments: [(finished, 3), (thirdQuarter, 2)])
    func `only a final live result moves the standings on to a round the season list lags behind`(
        header: StubURLProtocol.Response,
        round: Int
    ) async throws {
        func standings(_ code: String) -> StubURLProtocol.Response {
            .init(body: #"{"teams": [{"position": 1, "club": \#(Self.club(code))}]}"#)
        }
        Self.serve([
            "/seasons/E2030/games": .init(body: Self.list([
                Self.game(7, Self.tipOff, round: 3),
                Self.game(1, "2030-11-03T19:00:00Z", round: 2, score: (80, 70))
            ])),
            "/rounds/2/basicstandings": standings("AAA"),
            "/rounds/3/basicstandings": standings("BBB")
        ])
        Self.serveLive(header)
        let client = try Self.client(now: "2030-11-10T21:00:00Z")
        _ = try await today(client)

        let rows = try await client.standings(league: league)

        #expect(rows.map(\.teamId) == [round == 3 ? "BBB" : "AAA"])
        #expect(Self.requestCount("/rounds/\(round)/basicstandings") == 1)
        #expect(Self.requestCount("/basicstandings") == 1)
    }

    @Test func `a level score after regulation is the break before overtime`() async throws {
        Self.serve(games: [Self.game(7, Self.tipOff)])
        Self.serveLive(Self.header(live: false, "75", "75", gameTime: "40:00", remaining: "00:00"))
        let client = try Self.client(now: "2030-11-10T21:00:00Z")
        let level = try await today(client)
        #expect(level.status.state == .inProgress)
        #expect(level.status.phase == .endOfPeriod)

        Self.serveLive(Self.header(live: true, "80", "78", gameTime: "43:15", remaining: "01:45"))
        let overtime = try await today(client)
        #expect(overtime.status.localizedLiveDetail(family: overtime.periodFamily) == "1:45 · Overtime")

        Self.serveLive(Self.header(live: false, "90", "88", gameTime: "50:00", remaining: "00:00"))
        let final = try await today(client)
        #expect(final.status.state == .final)
        #expect(final.status.period == 6)
        #expect(final.status.localizedEndingQualifier(family: final.periodFamily) == "After overtime")
    }

    @Test(arguments: [("10:00", SportsStatusPhase.endOfPeriod, 1), ("20:00", .halftime, 2)])
    func `a stopped period clock is a break`(gameTime: String, phase: SportsStatusPhase, period: Int) async throws {
        Self.serve(games: [Self.game(7, Self.tipOff)])
        Self.serveLive(Self.header(live: true, "20", "21", gameTime: gameTime, remaining: "00:00"))
        let fixture = try await today(Self.client(now: Self.duringGame))
        #expect(fixture.status.phase == phase)
        #expect(fixture.status.period == period)
    }

    // MARK: - Detail

    private static let statsJSON = """
    {"local": {"players": [], "total": {"points": 57.0, "fieldGoalsMadeTotal": 22.0, "fieldGoalsAttemptedTotal": 71.0,
      "fieldGoalsMade3": 5.0, "fieldGoalsAttempted3": 36.0, "freeThrowsMade": 0.0, "freeThrowsAttempted": 0.0,
      "totalRebounds": 36.0, "assistances": 9.0, "blocksFavour": 4.0, "foulsCommited": 13.0}},
     "road": {"players": [], "total": {"points": 62.0, "fieldGoalsMadeTotal": 20.0, "fieldGoalsAttemptedTotal": 50.0,
      "fieldGoalsMade3": 9.0, "fieldGoalsAttempted3": 27.0, "freeThrowsMade": 13.0, "freeThrowsAttempted": 20.0,
      "totalRebounds": 41.0, "assistances": 17.0, "blocksFavour": 1.0, "foulsCommited": 20.0}}}
    """

    @Test func `team totals map to the known stat keys`() async throws {
        Self.serve([
            "/seasons/E2030/games": .init(body: Self.list([Self.game(7, Self.tipOff, score: (57, 62))])),
            "/v2/competitions/E/seasons/E2030/games/7/stats": .init(body: Self.statsJSON)
        ])
        let client = try Self.client(now: "2030-11-12T12:00:00Z")
        let detail = try #require(try await client.eventDetail(league: league, eventId: "E2030_7"))

        #expect(detail.keyEvents.isEmpty)
        #expect(detail.lineups.isEmpty)
        #expect(detail.teamStats.map(\.key) == [
            "fieldGoalsMade-fieldGoalsAttempted", "fieldGoalPct",
            "threePointFieldGoalsMade-threePointFieldGoalsAttempted", "threePointFieldGoalPct",
            "freeThrowsMade-freeThrowsAttempted", "freeThrowPct",
            "totalRebounds", "assists", "blocks", "fouls"
        ])
        #expect(detail.teamStats.map(\.homeDisplay) == ["22-71", "31", "5-36", "14", "0-0", "0", "36", "9", "4", "13"])
        #expect(detail.teamStats.map(\.awayDisplay) == ["20-50", "40", "9-27", "33", "13-20", "65", "41", "17", "1", "20"])
        #expect(detail.teamStats.last?.homeValue == 13)
    }

    @Test func `a scheduled game's detail sends nothing`() async throws {
        Self.serve(games: [Self.game(7, Self.tipOff)])
        Self.serveLive(Self.thirdQuarter)
        let client = try Self.client(now: "2030-11-10T12:00:00Z")
        _ = try await client.teams(league: league)
        let sent = StubURLProtocol.requests(host: Self.host).count

        #expect(try await client.eventDetail(league: league, eventId: "E2030_7") == nil)
        #expect(StubURLProtocol.requests(host: Self.host).count == sent)
        #expect(Self.liveRequests.isEmpty)
    }

    @Test(arguments: [
        StubURLProtocol.Response(status: 404),
        .init(body: "{}"),
        .init(body: #"{"local": {"total": {"points": 0, "steals": 0}}, "road": {"total": {"points": 0, "steals": 0}}}"#)
    ])
    func `unusable stats are no detail`(response: StubURLProtocol.Response) async throws {
        Self.serve([
            "/seasons/E2030/games": .init(body: Self.list([Self.game(7, Self.tipOff)])),
            "/games/7/stats": response
        ])
        let client = try Self.client(now: Self.duringGame)
        #expect(try await client.eventDetail(league: league, eventId: "E2030_7") == nil)
    }
}
