//
//  EuroLeagueClientTests.swift
//  LumeTests
//
//  Covers `EuroLeagueClient`'s JSON → `Sports*` mapping, its season cache and its
//  degrade-to-empty contract, on fabricated payloads.
//

import Foundation
@testable import Lume
import os
import Testing

/// Serialized because every test registers its own handlers for the API's hosts;
/// `EuroLeagueClientTests+Live.swift` adds to this suite for the same reason.
@Suite(.serialized)
struct EuroLeagueClientTests {
    static let host = "api-live.euroleague.net"

    let league = SportsLeague(
        source: .euroleague, sport: "basketball", slug: "euroleague",
        name: "EuroLeague", abbreviation: "EuroLeague", region: .basketball
    )

    static let berlin: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }()

    // MARK: - Fixtures

    static let seasonsJSON = """
    {"data": [
      {"code": "E2031", "startDate": "2031-07-01T00:00:00", "endDate": "2032-06-30T23:59:59"},
      {"code": "E2030", "startDate": "2030-07-01T00:00:00", "endDate": "2031-06-30T23:59:59"},
      {"code": "E2029", "startDate": "2029-07-01T00:00:00", "endDate": "2030-06-30T23:59:59"}
    ]}
    """

    static func club(_ code: String) -> String {
        """
        {"code": "\(code)", "name": "\(code) Sponsor Town", "abbreviatedName": "Club \(code)",
         "tvCode": "\(code)T", "images": {"crest": "https://example.com/\(code).png"}}
        """
    }

    static func game(
        _ number: Int,
        _ utcDate: String,
        round: Int = 1,
        score: (Int, Int)? = nil,
        extraPeriods: String = "{}",
        status: String = "Confirmed",
        confirmedDate: Bool = true,
        confirmedHour: Bool = true
    ) -> String {
        """
        {"identifier": "E2030_\(number)", "gameCode": \(number), "round": \(round), "utcDate": "\(utcDate)",
         "played": \(score != nil), "gameStatus": "\(status)",
         "confirmedDate": \(confirmedDate), "confirmedHour": \(confirmedHour), "venue": {"name": "Test Arena"},
         "local": {"club": \(club("AAA")), "score": \(score?.0 ?? 0), "partials": {"partials1": 9, "extraPeriods": \(extraPeriods)}},
         "road": {"club": \(club("BBB")), "score": \(score?.1 ?? 0), "partials": {"partials1": 9, "extraPeriods": \(extraPeriods)}}}
        """
    }

    static func list(_ games: [String]) -> String {
        "{\"data\": [\(games.joined(separator: ","))], \"total\": \(games.count)}"
    }

    /// Serves the seasons list plus `responses` by path suffix; 404 otherwise.
    static func serve(_ responses: [String: StubURLProtocol.Response]) {
        StubURLProtocol.register(host: host) { request in
            let path = request.url?.path ?? ""
            if let match = responses.first(where: { path.hasSuffix($0.key) }) { return match.value }
            return path.hasSuffix("/seasons") ? .init(body: seasonsJSON) : .init(status: 404)
        }
    }

    static func serve(games: [String]) {
        serve(["/seasons/E2030/games": .init(body: list(games))])
    }

    static func requestCount(_ suffix: String) -> Int {
        StubURLProtocol.requests(host: host).count { $0.url?.path.hasSuffix(suffix) == true }
    }

    static func date(_ string: String) throws -> Date {
        try #require(SportsParsing.parseDate(string))
    }

    static func client(now: String) throws -> EuroLeagueClient {
        let now = try date(now)
        return EuroLeagueClient(session: StubURLProtocol.makeSession(), calendar: berlin) { now }
    }

    static let november = DateComponents(year: 2030, month: 11)

    // MARK: - Games

    @Test func `a played game maps to a final fixture`() async throws {
        Self.serve(games: [Self.game(7, "2030-11-05T19:00:00Z", score: (78, 81))])
        let client = try Self.client(now: "2030-11-10T12:00:00Z")

        let fixtures = try await client.fixtures(league: league, month: Self.november)

        let fixture = try #require(fixtures.first)
        #expect(fixtures.count == 1)
        #expect(fixture.id == "E2030_7")
        #expect(fixture.leagueId == "euroleague:basketball/euroleague")
        #expect(fixture.leagueName == "EuroLeague")
        #expect(try fixture.startDate == Self.date("2030-11-05T19:00:00Z"))
        #expect(fixture.status.state == .final)
        #expect(fixture.status.phase == .final)
        #expect(fixture.status.localizedEndingQualifier(family: fixture.periodFamily) == nil)
        #expect(fixture.startTimeIsTentative == nil)
        #expect(fixture.venue == "Test Arena")
        #expect(fixture.home?.team.id == "euroleague:basketball/euroleague:AAA")
        #expect(fixture.home?.team.name == "Club AAA")
        #expect(fixture.home?.team.abbreviation == "AAAT")
        #expect(fixture.home?.team.logoURL?.absoluteString == "https://example.com/AAA.png")
        #expect(fixture.home?.score == 78)
        #expect(fixture.home?.isWinner == false)
        #expect(fixture.away?.score == 81)
        #expect(fixture.away?.isWinner == true)
    }

    @Test func `overtimes count as periods past regulation`() async throws {
        Self.serve(games: [Self.game(1, "2030-11-05T19:00:00Z", score: (90, 88), extraPeriods: #"{"1": 10, "2": 8}"#)])
        let fixtures = try await Self.client(now: "2030-11-10T12:00:00Z").fixtures(league: league, month: Self.november)
        #expect(fixtures.first?.status.period == 6)
    }

    @Test func `an unplayed game never carries the season list's nil-nil`() async throws {
        Self.serve(games: [
            Self.game(1, "2030-11-10T11:00:00Z"),
            Self.game(2, "2030-11-10T13:00:00Z"),
            Self.game(3, "2030-11-09T11:00:00Z"),
            Self.game(4, "2030-11-10T11:00:00Z", status: "Postponed")
        ])
        let fixtures = try await Self.client(now: "2030-11-10T12:00:00Z").fixtures(league: league, month: Self.november)

        #expect(fixtures.map(\.status.state) == [.inProgress, .scheduled, .scheduled, .postponed])
        #expect(fixtures.allSatisfy { $0.home?.score == nil && $0.away?.score == nil })
        #expect(fixtures.last?.status.phase == .postponed)
    }

    @Test(arguments: [(true, false), (false, true), (false, false)])
    func `an unconfirmed date or hour is tentative and never live`(confirmedDate: Bool, confirmedHour: Bool) async throws {
        Self.serve(games: [
            Self.game(1, "2030-11-10T11:00:00Z", confirmedDate: confirmedDate, confirmedHour: confirmedHour)
        ])
        let fixtures = try await Self.client(now: "2030-11-10T12:00:00Z").fixtures(league: league, month: Self.november)
        #expect(fixtures.first?.startTimeIsTentative == true)
        #expect(fixtures.first?.status.state == .scheduled)
    }

    @Test func `games fall on the calendar's own month and day`() async throws {
        Self.serve(games: [
            Self.game(1, "2030-10-31T22:30:00Z"),
            Self.game(2, "2030-10-31T23:30:00Z"),
            Self.game(3, "2030-11-30T23:30:00Z")
        ])
        let client = try Self.client(now: "2030-10-01T12:00:00Z")

        let october = try await client.fixtures(league: league, month: DateComponents(year: 2030, month: 10))
        let november = try await client.fixtures(league: league, month: Self.november)
        let day = try await client.fixtures(league: league, day: Self.date("2030-11-01T12:00:00Z"))

        #expect(october.map(\.id) == ["E2030_1"])
        #expect(november.map(\.id) == ["E2030_2"])
        #expect(day.map(\.id) == ["E2030_2"])
    }

    @Test func `teams are the season's distinct clubs without sponsors`() async throws {
        let asvel = Self.game(2, "2030-11-06T19:00:00Z").replacingOccurrences(of: "BBB", with: "ASV")
        Self.serve(games: [Self.game(1, "2030-11-05T19:00:00Z"), asvel])
        let teams = try await Self.client(now: "2030-11-10T12:00:00Z").teams(league: league)
        #expect(teams.map(\.teamId) == ["ASV", "AAA", "BBB"])
        #expect(teams.map(\.name) == ["ASVEL", "Club AAA", "Club BBB"])
    }

    @Test(arguments: [("MIL", "Olimpia Milano"), ("HTA", "Hapoel Tel Aviv"), ("TEL", "Maccabi Tel Aviv")])
    func `a club whose short name is ambiguous keeps its full one`(code: String, name: String) async throws {
        Self.serve(games: [Self.game(1, "2030-11-05T19:00:00Z").replacingOccurrences(of: "AAA", with: code)])
        let teams = try await Self.client(now: "2030-11-10T12:00:00Z").teams(league: league)
        #expect(teams.first { $0.teamId == code }?.name == name)
    }

    // MARK: - Standings

    @Test func `standings come from the latest round with a played game`() async throws {
        let standings = """
        {"teams": [
          {"position": 1, "gamesPlayed": 17, "gamesWon": 13, "gamesLost": 4, "winPercentage": "76.5%",
           "pointsDifference": "+132", "club": \(Self.club("AAA"))},
          {"position": 2, "gamesPlayed": 17, "gamesWon": 4, "gamesLost": 13, "winPercentage": "23.5%",
           "pointsDifference": "-173", "club": \(Self.club("BBB"))},
          {"position": "garbage"}
        ]}
        """
        Self.serve([
            "/seasons/E2030/games": .init(body: Self.list([
                Self.game(3, "2030-11-20T19:00:00Z", round: 3),
                Self.game(2, "2030-11-06T19:00:00Z", round: 2, score: (80, 70)),
                Self.game(1, "2030-11-01T19:00:00Z", round: 1, score: (80, 70))
            ])),
            "/v3/competitions/E/seasons/E2030/rounds/2/basicstandings": .init(body: standings)
        ])
        let rows = try await Self.client(now: "2030-11-10T12:00:00Z").standings(league: league)

        #expect(rows.map(\.teamId) == ["AAA", "BBB"])
        #expect(rows.map(\.name) == ["Club AAA", "Club BBB"])
        #expect(rows.map(\.rank) == [1, 2])
        #expect(rows.map(\.goalDifference) == [132, -173])
        #expect(rows.first?.played == 17)
        #expect(rows.first?.wins == 13)
        #expect(rows.first?.losses == 4)
        #expect(rows.first?.draws == nil)
        #expect(rows.first?.points == nil)
        #expect(rows.first?.extra["winPercent"] == "76.5%")
    }

    @Test func `no standings are requested before a game was played`() async throws {
        Self.serve(games: [Self.game(1, "2030-11-20T19:00:00Z")])
        let rows = try await Self.client(now: "2030-11-10T12:00:00Z").standings(league: league)
        #expect(rows.isEmpty)
        #expect(Self.requestCount("/basicstandings") == 0)
    }

    // MARK: - Season

    @Test func `the new season without a schedule shows the previous one`() async throws {
        let previous = Self.list([Self.game(1, "2031-05-20T19:00:00Z", score: (80, 70))])
        Self.serve([
            "/seasons/E2031/games": .init(body: Self.list([])),
            "/seasons/E2030/games": .init(body: previous)
        ])
        let teams = try await Self.client(now: "2031-07-02T12:00:00Z").teams(league: league)
        #expect(teams.count == 2)
    }

    @Test func `the new season takes over once it has games`() async throws {
        Self.serve(["/seasons/E2031/games": .init(body: Self.list([Self.game(1, "2031-09-30T19:00:00Z")]))])
        let client = try Self.client(now: "2031-07-20T12:00:00Z")
        let fixtures = try await client.fixtures(league: league, month: DateComponents(year: 2031, month: 9))
        #expect(fixtures.count == 1)
        #expect(Self.requestCount("/seasons/E2030/games") == 0)
    }

    // MARK: - Requests

    @Test func `concurrent calls share one download`() async throws {
        Self.serve(games: [Self.game(1, "2030-11-05T19:00:00Z")])
        let client = try Self.client(now: "2030-11-10T12:00:00Z")
        let day = try Self.date("2030-11-05T12:00:00Z")

        async let month = client.fixtures(league: league, month: Self.november)
        async let nextMonth = client.fixtures(league: league, month: DateComponents(year: 2030, month: 12))
        async let today = client.fixtures(league: league, day: day)
        async let teams = client.teams(league: league)

        #expect(try await month.count == 1)
        #expect(try await nextMonth.isEmpty)
        #expect(try await today.count == 1)
        #expect(try await teams.count == 2)
        #expect(Self.requestCount("/games") == 1)
        #expect(Self.requestCount("/seasons") == 1)
    }

    @Test func `the season is downloaded again after two hours`() async throws {
        Self.serve(games: [Self.game(1, "2030-11-05T19:00:00Z")])
        let clock = try OSAllocatedUnfairLock(initialState: Self.date("2030-11-10T12:00:00Z"))
        let client = EuroLeagueClient(session: StubURLProtocol.makeSession(), calendar: Self.berlin) { clock.withLock { $0 } }

        _ = try await client.teams(league: league)
        clock.withLock { $0 += 2 * 3600 - 1 }
        _ = try await client.teams(league: league)
        #expect(Self.requestCount("/games") == 1)

        clock.withLock { $0 += 1 }
        _ = try await client.teams(league: league)
        #expect(Self.requestCount("/games") == 2)
    }

    @Test func `a 429 is not retried, and asked again only after a pause`() async throws {
        Self.serve(["/seasons/E2030/games": .init(status: 429)])
        let clock = try OSAllocatedUnfairLock(initialState: Self.date("2030-11-10T12:00:00Z"))
        let client = EuroLeagueClient(session: StubURLProtocol.makeSession(), calendar: Self.berlin) { clock.withLock { $0 } }

        #expect(try await client.teams(league: league).isEmpty)
        #expect(try await client.fixtures(league: league, month: Self.november).isEmpty)
        #expect(Self.requestCount("/games") == 1)

        Self.serve(games: [Self.game(1, "2030-11-05T19:00:00Z")])
        clock.withLock { $0 += 2 * 60 }
        #expect(try await client.fixtures(league: league, month: Self.november).count == 1)
    }

    @Test(arguments: [
        StubURLProtocol.Response(status: 404),
        .init(status: 503),
        .init(body: "<html>maintenance</html>"),
        .init(body: "{}"),
        .init(body: #"{"data": [{"identifier": 5}, "x"]}"#)
    ])
    func `an unusable games response degrades to nothing and is not kept`(response: StubURLProtocol.Response) async throws {
        Self.serve(["/seasons/E2030/games": response])
        let clock = try OSAllocatedUnfairLock(initialState: Self.date("2030-11-10T12:00:00Z"))
        let client = EuroLeagueClient(session: StubURLProtocol.makeSession(), calendar: Self.berlin) { clock.withLock { $0 } }

        #expect(try await client.fixtures(league: league, month: Self.november).isEmpty)
        #expect(try await client.standings(league: league).isEmpty)

        Self.serve(games: [Self.game(1, "2030-11-05T19:00:00Z")])
        clock.withLock { $0 += 5 * 60 }
        #expect(try await client.fixtures(league: league, month: Self.november).count == 1)
    }

    @Test func `one malformed game does not cost the others`() async throws {
        Self.serve(games: [#"{"identifier": 5}"#, Self.game(1, "2030-11-05T19:00:00Z")])
        let fixtures = try await Self.client(now: "2030-11-10T12:00:00Z").fixtures(league: league, month: Self.november)
        #expect(fixtures.map(\.id) == ["E2030_1"])
    }

    @Test func `requests carry an Accept header and no other of ours`() async throws {
        Self.serve(games: [Self.game(1, "2030-11-05T19:00:00Z")])
        _ = try await Self.client(now: "2030-11-10T12:00:00Z").teams(league: league)
        let request = try #require(StubURLProtocol.requests(host: Self.host).last)
        #expect(request.value(forHTTPHeaderField: "Accept") == "application/json")
        #expect(request.url?.absoluteString
            == "https://api-live.euroleague.net/v2/competitions/E/seasons/E2030/games")
    }
}
