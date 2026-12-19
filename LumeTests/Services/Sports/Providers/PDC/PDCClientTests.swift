//
//  PDCClientTests.swift
//  LumeTests
//
//  Covers `PDCClient`'s JSON:API → `Sports*` mapping, its shared month cache and
//  its degrade-to-empty contract, on fabricated payloads with fictional players.
//

import Foundation
@testable import Lume
import os
import Testing

/// Serialized because every test registers its own handler for the fixtures host.
@Suite(.serialized)
struct PDCClientTests {
    static let host = "fixtures.darts.web.gc.pdcservices.co.uk"

    static func league(_ slug: String) -> SportsLeague {
        SportsLeague(source: .pdc, sport: "darts", slug: slug, name: "Darts \(slug)", abbreviation: "PDC", region: .darts)
    }

    static let worldChampionship = league("world-championship")
    static let premierLeague = league("premier-league")
    static let players = league("players")

    // MARK: - Payloads

    struct Player {
        let id: String
        let first: String
        let last: String
        var country = "NL"
    }

    static let alder = Player(id: "101", first: "Brannoc", last: "Alderwick", country: "GB-WLS")
    static let pell = Player(id: "102", first: "Teodor", last: "Pellinore")
    static let quist = Player(id: "103", first: "Ansel", last: "Quistgaard", country: "AU")

    static func participant(_ player: Player?) -> String {
        guard let player else {
            return #"{"participantID": null, "firstName": null, "lastName": null, "nickname": null, "countryCode": null}"#
        }
        return """
        {"participantID": "\(player.id)", "firstName": "\(player.first)", "lastName": "\(player.last)",
         "nickname": "The Test", "countryCode": "\(player.country)",
         "media": {"image": "portrait-\(player.id).png", "type": "profile"}}
        """
    }

    static func fixture(
        _ id: String,
        type: String = "1",
        status: String = "Fixture",
        date: String = "2031-12-20",
        time: String? = "19:00:00",
        _ player1: Player? = alder,
        _ player2: Player? = pell,
        score: (Int, Int)? = nil,
        winner: String? = nil,
        stage: String = "Last 32"
    ) -> String {
        let time = time.map { "\"\($0)\"" } ?? "null"
        let names = "\(player1.map { "\($0.first) \($0.last)" } ?? "N/A") vs \(player2.map { "\($0.first) \($0.last)" } ?? "N/A")"
        return """
        {"type": "fixture", "id": "\(id)", "attributes": {
          "tournamentID": "900", "name": "\(names)", "status": "\(status)",
          "startDate": "\(date)", "startTime": \(time),
          "participant1ID": \(player1.map { "\"\($0.id)\"" } ?? "null"),
          "participant2ID": \(player2.map { "\"\($0.id)\"" } ?? "null"),
          "participant1Score": \(score.map { String($0.0) } ?? "null"),
          "participant2Score": \(score.map { String($0.1) } ?? "null"),
          "winnerParticipantID": \(winner.map { "\"\($0)\"" } ?? "null"),
          "dartBoardName": "Board 1",
          "participant1": \(participant(player1)), "participant2": \(participant(player2)),
          "stage": {"tournamentStageID": "4", "name": "\(stage)"},
          "tournament": {"tournamentID": "900", "name": "Test Darts Open", "seasonID": 2031,
                         "venue": "Test Hall, Testford", "city": "Testford", "isTelevised": true,
                         "tournamentTypeID": "\(type)", "tournamentLogo": "logo-900.png"},
          "type": {"tournamentTypeID": "\(type)", "name": "Type \(type)"}
        }}
        """
    }

    static func page(_ fixtures: [String], total: Int? = nil) -> String {
        let meta = total.map { #", "meta": {"totalCount": \#($0), "count": \#(fixtures.count)}"# } ?? ""
        return "{\"data\": [\(fixtures.joined(separator: ","))]\(meta)}"
    }

    /// Answers every request with `response`.
    static func serve(_ response: StubURLProtocol.Response) {
        StubURLProtocol.register(host: host) { _ in response }
    }

    static func serve(_ fixtures: [String]) {
        serve(.init(body: page(fixtures, total: fixtures.count)))
    }

    static var requests: [URLRequest] {
        StubURLProtocol.requests(host: host)
    }

    static func date(_ string: String) throws -> Date {
        try #require(SportsParsing.parseDate(string))
    }

    static func client(
        now: Date = Date(timeIntervalSince1970: 1_955_000_000),
        following: [String] = []
    ) -> PDCClient {
        PDCClient(session: StubURLProtocol.makeSession(), now: { now }, followedTeamIds: { following })
    }

    static let december = DateComponents(year: 2031, month: 12)

    // MARK: - Requests

    @Test func `a month is one filtered request with the largest page`() async throws {
        Self.serve([Self.fixture("1")])
        _ = try await Self.client().fixtures(league: Self.worldChampionship, month: DateComponents(year: 2031, month: 2))

        let request = try #require(Self.requests.first)
        let items = try URLComponents(url: #require(request.url), resolvingAgainstBaseURL: false)?.queryItems ?? []
        #expect(Self.requests.count == 1)
        #expect(request.url?.path == "/v2")
        #expect(items.first { $0.name == "page.size" }?.value == "1000")
        #expect(items.filter { $0.name == "filter" }.map(\.value) == ["startDate:gte:2031-02-01", "startDate:lte:2031-02-28"])
        #expect(!items.contains { $0.name == "page.number" })
        #expect(request.value(forHTTPHeaderField: "Accept") == "application/json")
        #expect(request.value(forHTTPHeaderField: "User-Agent")?.contains("Mozilla") != true)
    }

    @Test func `a month past one page is paged until the total is reached`() async throws {
        StubURLProtocol.register(host: Self.host) { request in
            let page = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?
                .queryItems?.first { $0.name == "page.number" }?.value ?? "1"
            return .init(body: Self.page([Self.fixture("p\(page)")], total: 1500))
        }
        let fixtures = try await Self.client().fixtures(league: Self.worldChampionship, month: Self.december)

        #expect(fixtures.map(\.id) == ["p1", "p2"])
        #expect(Self.requests.count == 2)
    }

    @Test func `every league of a month shares one download`() async throws {
        Self.serve([Self.fixture("1"), Self.fixture("2", type: "3")])
        let client = Self.client()

        async let championship = client.fixtures(league: Self.worldChampionship, month: Self.december)
        async let premier = client.fixtures(league: Self.premierLeague, month: Self.december)
        let (first, second) = try await (championship, premier)
        _ = try await client.fixtures(league: Self.worldChampionship, day: Self.date("2031-12-20T20:00:00Z"))

        #expect(first.map(\.id) == ["1"])
        #expect(second.map(\.id) == ["2"])
        #expect(Self.requests.count == 1)
    }

    // MARK: - Times

    @Test func `UK times become instants in winter and in summer time`() async throws {
        Self.serve([
            Self.fixture("winter", date: "2031-12-20", time: "19:00:00"),
            Self.fixture("summer", date: "2031-07-20", time: "19:00:00"),
            Self.fixture("undated", date: "2031-12-21", time: nil)
        ])
        let client = Self.client()
        let winter = try await client.fixtures(league: Self.worldChampionship, month: Self.december)
        let summer = try await client.fixtures(league: Self.worldChampionship, month: DateComponents(year: 2031, month: 7))

        #expect(try winter.first { $0.id == "winter" }?.startDate == Self.date("2031-12-20T19:00:00Z"))
        #expect(try summer.first { $0.id == "summer" }?.startDate == Self.date("2031-07-20T18:00:00Z"))
        let undated = try #require(winter.first { $0.id == "undated" })
        #expect(try undated.startDate == Self.date("2031-12-21T00:00:00Z"))
        #expect(undated.startTimeIsTentative == true)
        #expect(winter.first { $0.id == "winter" }?.startTimeIsTentative == nil)
    }

    @Test func `a day is the UK day, which in summer starts an hour before UTC`() async throws {
        Self.serve([
            Self.fixture("late", date: "2031-07-20", time: "23:30:00"),
            Self.fixture("early", date: "2031-07-21", time: "00:15:00")
        ])
        let client = Self.client()

        // 23:20 UTC on the 20th is already 00:20 on the 21st in London.
        let fixtures = try await client.fixtures(league: Self.worldChampionship, day: Self.date("2031-07-20T23:20:00Z"))

        #expect(fixtures.map(\.id) == ["early"])
        #expect(try fixtures.first?.startDate == Self.date("2031-07-20T23:15:00Z"))
        #expect(client.dayTimeZone(for: Self.worldChampionship).identifier == "Europe/London")
    }

    // MARK: - Mapping

    @Test(arguments: [
        ("Fixture", SportsFixtureState.scheduled, "STATUS_SCHEDULED"),
        ("Live", .inProgress, "STATUS_IN_PROGRESS"),
        ("Result", .final, "STATUS_FINAL"),
        ("Postponed", .postponed, "STATUS_POSTPONED"),
        ("Abandoned", .postponed, "STATUS_ABANDONED"),
        ("Something New", .scheduled, "STATUS_SCHEDULED")
    ])
    func `feed statuses map to fixture states`(status: String, state: SportsFixtureState, typeName: String) {
        let mapped = PDCClient.mapStatus(status)
        #expect(mapped.state == state)
        #expect(mapped.typeName == typeName)
    }

    @Test func `a result carries the event's own score and its winner`() async throws {
        Self.serve([
            Self.fixture("sets", status: "Result", score: (3, 2), winner: "101", stage: "Quarter-Final"),
            Self.fixture("legs", status: "Result", date: "2031-12-21", score: (4, 6), winner: "102")
        ])
        let fixtures = try await Self.client().fixtures(league: Self.worldChampionship, month: Self.december)
        let sets = try #require(fixtures.first { $0.id == "sets" })
        let legs = try #require(fixtures.first { $0.id == "legs" })

        #expect(sets.status.state == .final)
        #expect(sets.home?.score == 3)
        #expect(sets.away?.score == 2)
        #expect(sets.home?.isWinner == true)
        #expect(sets.away?.isWinner == false)
        #expect(sets.home?.sets == nil)
        #expect(sets.round == "Quarter-Final")
        #expect(legs.home?.score == 4)
        #expect(legs.away?.score == 6)
        #expect(legs.away?.isWinner == true)
    }

    @Test func `a score counts sets in a sets stage or series, legs otherwise`() throws {
        func unit(_ json: String) throws -> SportsScoreUnit {
            try PDCClient.scoreUnit(JSONDecoder().decode(PDCFixture.self, from: Data(json.utf8)))
        }
        #expect(try unit(#"{"type": {"tournamentTypeID": "1"}}"#) == .sets)
        #expect(try unit(#"{"type": {"tournamentTypeID": "6"}}"#) == .sets)
        #expect(try unit(#"{"type": {"tournamentTypeID": "3"}}"#) == .legs)
        #expect(try unit(#"{"type": {"tournamentTypeID": "3"}, "stage": {"name": "Final", "numberOfSets": 7}}"#) == .sets)
        #expect(try unit(#"{"type": {"tournamentTypeID": "1"}, "stage": {"name": "Final", "numberOfSets": 1}}"#) == .legs)
    }

    @Test func `a match not yet played shows no score`() async throws {
        Self.serve([Self.fixture("1", score: (0, 0))])
        let fixture = try #require(try await Self.client().fixtures(league: Self.worldChampionship, month: Self.december).first)

        #expect(fixture.status.state == .scheduled)
        #expect(fixture.home?.score == nil)
        #expect(fixture.away?.score == nil)
        #expect(fixture.home?.isWinner == false)
    }

    @Test func `players stand in for teams, crested with their flag`() async throws {
        Self.serve([Self.fixture("1")])
        let fixture = try #require(try await Self.client().fixtures(league: Self.worldChampionship, month: Self.december).first)
        let home = try #require(fixture.home?.team)

        #expect(fixture.leagueId == "pdc:darts/world-championship")
        #expect(home.id == "pdc:darts/players:101")
        #expect(home.name == "Brannoc Alderwick")
        #expect(home.shortName == "Alderwick")
        #expect(home.logoURL?.absoluteString == "https://a.espncdn.com/i/teamlogos/countries/500/wal.png")
        #expect(fixture.away?.team.logoURL?.absoluteString == "https://a.espncdn.com/i/teamlogos/countries/500/ned.png")
        #expect(fixture.name == "Test Darts Open")
        #expect(fixture.venue == "Test Hall, Testford")
        #expect(fixture.leagueLogoURL?.absoluteString == "https://images.gc.pdcservices.co.uk/fit-in/200x200/logo-900.png")
    }

    @Test func `a World Cup side is named by its country`() async throws {
        let pair = Player(id: "201", first: " ", last: "Pairone/Pairtwo (NED)", country: "NL")
        Self.serve([Self.fixture("1", type: "17", pair, Self.quist)])
        let fixture = try #require(try await Self.client().fixtures(league: Self.league("world-cup"), month: Self.december).first)

        #expect(fixture.home?.team.name == Locale.current.localizedString(forRegionCode: "NL"))
        #expect(fixture.home?.team.shortName == fixture.home?.team.name)
        #expect(fixture.home?.team.teamId == "201")
    }

    @Test func `a match waits until both players are known`() async throws {
        Self.serve([
            Self.fixture("undrawn", nil, nil),
            Self.fixture("half", Self.alder, nil),
            Self.fixture("drawn")
        ])
        let fixtures = try await Self.client().fixtures(league: Self.worldChampionship, month: Self.december)
        #expect(fixtures.map(\.id) == ["drawn"])
    }

    // MARK: - Leagues

    @Test func `each series league keeps its own tournament types`() async throws {
        Self.serve([
            Self.fixture("wc", type: "1"),
            Self.fixture("night", type: "3"),
            Self.fixture("finals", type: "54"),
            Self.fixture("floor", type: "29"),
            Self.fixture("tour", type: "14"),
            Self.fixture("other", type: "83")
        ])
        let client = Self.client()

        #expect(try await client.fixtures(league: Self.worldChampionship, month: Self.december).map(\.id) == ["wc"])
        #expect(try await client.fixtures(league: Self.premierLeague, month: Self.december).map(\.id) == ["night", "finals"])
        #expect(try await client.fixtures(league: Self.league("world-series"), month: Self.december).isEmpty)
    }

    @Test func `the players league shows only followed players, floor events included`() async throws {
        Self.serve([
            Self.fixture("tv", type: "1", Self.alder, Self.pell),
            Self.fixture("floor", type: "29", Self.quist, Self.alder),
            Self.fixture("tour", type: "14", Self.pell, Self.quist),
            Self.fixture("other", type: "83", Self.alder, Self.quist)
        ])
        let following = [
            "pdc:darts/players:101",
            "pdc:darts/world-championship:102",
            "espn:soccer/eng.1:103"
        ]
        let fixtures = try await Self.client(following: following).fixtures(league: Self.players, month: Self.december)

        #expect(fixtures.map(\.id) == ["tv", "floor"])
        #expect(fixtures.first?.home?.team.id == "pdc:darts/players:101")
    }

    @Test func `the players league without followed players asks for nothing`() async throws {
        Self.serve([Self.fixture("tv")])
        let fixtures = try await Self.client().fixtures(league: Self.players, month: Self.december)

        #expect(fixtures.isEmpty)
        #expect(Self.requests.isEmpty)
    }

    // MARK: - Failures

    @Test func `a 429 is not retried, and asked again only after a pause`() async throws {
        Self.serve(.init(status: 429))
        let clock = OSAllocatedUnfairLock(initialState: Date(timeIntervalSince1970: 1_955_000_000))
        let client = PDCClient(session: StubURLProtocol.makeSession(), now: { clock.withLock { $0 } }, followedTeamIds: { [] })

        #expect(try await client.fixtures(league: Self.worldChampionship, month: Self.december).isEmpty)
        #expect(try await client.fixtures(league: Self.premierLeague, month: Self.december).isEmpty)
        #expect(Self.requests.count == 1)

        Self.serve([Self.fixture("1")])
        clock.withLock { $0 += PDCMonthCache.failureBackoff }
        #expect(try await client.fixtures(league: Self.worldChampionship, month: Self.december).count == 1)
        #expect(Self.requests.count == 1)
    }

    @Test(arguments: [
        StubURLProtocol.Response(status: 404),
        .init(status: 503),
        .init(body: "<html>maintenance</html>"),
        .init(body: "{}"),
        .init(body: #"{"data": [{"id": 5}, "x"]}"#)
    ])
    func `an unusable month degrades to nothing and is not kept`(response: StubURLProtocol.Response) async throws {
        Self.serve(response)
        let clock = OSAllocatedUnfairLock(initialState: Date(timeIntervalSince1970: 1_955_000_000))
        let client = PDCClient(session: StubURLProtocol.makeSession(), now: { clock.withLock { $0 } }, followedTeamIds: { [] })

        #expect(try await client.fixtures(league: Self.worldChampionship, month: Self.december).isEmpty)

        Self.serve([Self.fixture("1")])
        clock.withLock { $0 += PDCMonthCache.failureBackoff }
        #expect(try await client.fixtures(league: Self.worldChampionship, month: Self.december).map(\.id) == ["1"])
    }

    @Test func `an empty month is an answer, kept like any other`() async throws {
        Self.serve([])
        let client = Self.client()

        #expect(try await client.fixtures(league: Self.worldChampionship, month: Self.december).isEmpty)
        #expect(try await client.fixtures(league: Self.premierLeague, month: Self.december).isEmpty)
        #expect(Self.requests.count == 1)
    }

    @Test func `a month is downloaded again once its lifetime has passed`() async throws {
        Self.serve([Self.fixture("1")])
        let clock = OSAllocatedUnfairLock(initialState: Date(timeIntervalSince1970: 1_955_000_000))
        let client = PDCClient(session: StubURLProtocol.makeSession(), now: { clock.withLock { $0 } }, followedTeamIds: { [] })

        _ = try await client.fixtures(league: Self.worldChampionship, month: Self.december)
        clock.withLock { $0 += PDCMonthCache.lifetime - 1 }
        _ = try await client.fixtures(league: Self.worldChampionship, month: Self.december)
        #expect(Self.requests.count == 1)

        Self.serve([Self.fixture("1", status: "Result", score: (3, 1), winner: "101")])
        clock.withLock { $0 += 1 }
        let fixtures = try await client.fixtures(league: Self.worldChampionship, month: Self.december)
        #expect(fixtures.first?.status.state == .final)
        #expect(PDCMonthCache.lifetime < SportsSyncService.freshness)
    }
}

// MARK: - Standings, players and match detail

extension PDCClientTests {
    static let rankingsHost = "rankings.darts.web.gc.pdcservices.co.uk"
    static let participantsHost = "participants.darts.web.gc.pdcservices.co.uk"

    static func ranking(_ id: String, metric: String, _ positions: [(Int, String, Player)]) -> String {
        let entries = positions.map { position, value, player in
            #"{"position": \#(position), "value": "\#(value)", "participant": \#(participant(player))}"#
        }
        return """
        {"data": {"type": "rankings", "id": "\(id)", "attributes": {
          "rankingsID": "\(id)", "name": "Test \(id)", "metric": "\(metric)",
          "positions": [\(entries.joined(separator: ","))]
        }}, "meta": {"totalCount": \(positions.count), "count": \(positions.count)}}
        """
    }

    /// Answers each ranking by the last part of its path; anything else is a 404.
    static func serveRankings(_ rankings: [String: String]) {
        StubURLProtocol.register(host: rankingsHost) { request in
            guard let id = request.url?.lastPathComponent, let body = rankings[id] else { return .init(status: 404) }
            return .init(body: body)
        }
    }

    static var rankingRequests: [URLRequest] {
        StubURLProtocol.requests(host: rankingsHost)
    }

    @Test func `the PDC Players standings are the Order of Merit on prize money`() async throws {
        Self.serveRankings(["2YEAR": Self.ranking("2YEAR", metric: "pounds", [
            (1, "2947500", Self.quist),
            (2, "1131250", Self.alder)
        ])])
        let rows = try await Self.client().standings(league: Self.players)

        #expect(rows.map(\.id) == ["103", "101"])
        #expect(rows.map(\.rank) == [1, 2])
        #expect(rows.first?.name == "Ansel Quistgaard")
        #expect(rows.first?.kind == .player)
        #expect(rows.first?.teamId == "103")
        #expect(rows.first?.prizeMoney == 2_947_500)
        #expect(rows.first?.points == nil)
        #expect(rows.first?.extra["country"] == Locale.current.localizedString(forRegionCode: "AU"))

        let request = try #require(Self.rankingRequests.first)
        let items = try URLComponents(url: #require(request.url), resolvingAgainstBaseURL: false)?.queryItems ?? []
        #expect(request.url?.path == "/v2/2YEAR")
        #expect(items.first { $0.name == "page.size" }?.value == "250")
    }

    @Test func `the Premier League table ranks on points, last year's until this year's has a night`() async throws {
        Self.serveRankings([
            "PL-2031": Self.ranking("PL-2031", metric: "points", []),
            "PL-2030": Self.ranking("PL-2030", metric: "points", [(1, "43", Self.pell), (2, "34", Self.alder)])
        ])
        let rows = try await Self.client().standings(league: Self.premierLeague)

        #expect(rows.map(\.name) == ["Teodor Pellinore", "Brannoc Alderwick"])
        #expect(rows.map(\.points) == [43, 34])
        #expect(rows.allSatisfy { $0.prizeMoney == nil && $0.wins == nil && $0.goalDifference == nil })
        #expect(Self.rankingRequests.compactMap(\.url?.lastPathComponent) == ["PL-2031", "PL-2030"])
    }

    @Test func `a Premier League table under way is the only one asked for`() async throws {
        Self.serveRankings(["PL-2031": Self.ranking("PL-2031", metric: "points", [(1, "12", Self.alder)])])
        let rows = try await Self.client().standings(league: Self.premierLeague)

        #expect(rows.map(\.points) == [12])
        #expect(Self.rankingRequests.count == 1)
    }

    @Test func `the other darts leagues have no standings and ask for none`() async throws {
        Self.serveRankings([:])
        #expect(try await Self.client().standings(league: Self.worldChampionship).isEmpty)
        #expect(Self.rankingRequests.isEmpty)
    }

    @Test func `a failed ranking degrades to no standings`() async throws {
        StubURLProtocol.register(host: Self.rankingsHost) { _ in .init(status: 429) }
        #expect(try await Self.client().standings(league: Self.players).isEmpty)
        #expect(try await Self.client().standings(league: Self.premierLeague).isEmpty)
        #expect(Self.rankingRequests.count == 2)
    }

    // MARK: - Players

    static func listedPlayer(
        _ player: Player,
        ranking: Int?,
        media: String? = nil
    ) -> String {
        """
        {"type": "participant", "id": "\(player.id)", "attributes": {
          "firstName": "\(player.first)", "lastName": "\(player.last)", "nickname": "The Test",
          "countryCode": "\(player.country)", "ranking": \(ranking.map(String.init) ?? "null"),
          "media": \(media ?? #"[{"image": "portrait-\#(player.id).png", "type": "profile"}]"#),
          "isCurrentTourCardHolder": true
        }}
        """
    }

    @Test func `the PDC Players league lists the Tour Card holders by ranking`() async throws {
        StubURLProtocol.register(host: Self.participantsHost) { _ in
            .init(body: Self.page([
                Self.listedPlayer(Self.alder, ranking: 7),
                Self.listedPlayer(Self.pell, ranking: nil),
                Self.listedPlayer(Self.quist, ranking: 2)
            ], total: 3))
        }
        let teams = try await Self.client().teams(league: Self.players)

        #expect(teams.map(\.id) == ["pdc:darts/players:103", "pdc:darts/players:101", "pdc:darts/players:102"])
        #expect(teams.first?.name == "Ansel Quistgaard")
        #expect(teams.first?.shortName == "Quistgaard")
        #expect(teams.first?.logoURL?.absoluteString == "https://a.espncdn.com/i/teamlogos/countries/500/aus.png")

        let request = try #require(StubURLProtocol.requests(host: Self.participantsHost).first)
        let items = try URLComponents(url: #require(request.url), resolvingAgainstBaseURL: false)?.queryItems ?? []
        #expect(items.first { $0.name == "filter" }?.value == "isCurrentTourCardHolder:eq:1")
        #expect(items.first { $0.name == "page.size" }?.value == "250")
    }

    @Test func `only the PDC Players league has players to follow`() async throws {
        StubURLProtocol.register(host: Self.participantsHost) { _ in
            .init(body: Self.page([Self.listedPlayer(Self.alder, ranking: 1)], total: 1))
        }
        #expect(try await Self.client().teams(league: Self.worldChampionship).isEmpty)
        #expect(StubURLProtocol.requests(host: Self.participantsHost).isEmpty)
    }

    @Test func `a failed player list degrades to no players`() async throws {
        StubURLProtocol.register(host: Self.participantsHost) { _ in .init(status: 503) }
        #expect(try await Self.client().teams(league: Self.players).isEmpty)
    }

    // MARK: - Match detail

    static func timeline(metric: String, sets: [(Int, Int)], stats: Bool) -> String {
        let setScores = sets.enumerated().map { index, set in
            #"{"setNumber": \#(index + 1), "participant1Legs": \#(set.0), "participant2Legs": \#(set.1)}"#
        }
        let meta = stats ? """
        {"participant1Data": {"threeDartAverage": 98.4, "first9Average": 104.1, "score180": 6, "score140plus": 12,
                              "score100plus": 20, "checkoutPercentage": 45.5, "highestCheckout": 121,
                              "checkouts": 10, "checkoutAttempts": 22},
         "participant2Data": {"threeDartAverage": 91, "first9Average": 99.2, "score180": 2, "score140plus": 9,
                              "score100plus": 18, "checkoutPercentage": 40, "highestCheckout": 84,
                              "checkouts": 6, "checkoutAttempts": 15}}
        """ : "null"
        return """
        {"data": {"type": "fixture", "id": "77", "attributes": {
          "status": "Result", "resultMetric": "\(metric)", "fixtureMeta": \(meta),
          "legs": [], "summary": {"setScores": [\(setScores.joined(separator: ","))]}
        }}}
        """
    }

    @Test func `a finished sets match has legs per set and each player's stats`() async throws {
        Self.serve(.init(body: Self.timeline(metric: "sets", sets: [(3, 1), (2, 3), (3, 0)], stats: true)))
        let detail = try #require(try await Self.client().eventDetail(league: Self.worldChampionship, eventId: "77"))

        #expect(Self.requests.first?.url?.path == "/v2/77/timeline")
        #expect(detail.periodScores == [
            SportsPeriodScore(home: 3, away: 1), SportsPeriodScore(home: 2, away: 3), SportsPeriodScore(home: 3, away: 0)
        ])
        #expect(detail.teamStats.map(\.key) == ["threeDartAverage", "score180", "checkoutPercentage", "highestCheckout"])
        let average = try #require(detail.teamStats.first)
        #expect(average.homeValue == 98.4)
        #expect(average.awayValue == 91)
        #expect(average.homeDisplay == 98.4.formatted(.number.precision(.fractionLength(2))))
        #expect(detail.teamStats[1].homeDisplay == 6.formatted())
        #expect(detail.teamStats[2].homeDisplay == 0.455.formatted(.percent.precision(.fractionLength(0 ... 2))))
        #expect(detail.teamStats[3].awayValue == 84)
        #expect(detail.keyEvents.isEmpty)
        #expect(detail.lineups.isEmpty)
    }

    @Test func `a legs match has stats but no sets`() async throws {
        Self.serve(.init(body: Self.timeline(metric: "legs", sets: [(6, 4)], stats: true)))
        let detail = try #require(try await Self.client().eventDetail(league: Self.premierLeague, eventId: "77"))

        #expect(detail.periodScores == nil)
        #expect(detail.teamStats.count == 4)
    }

    @Test func `a match not yet over has no detail`() async throws {
        Self.serve(.init(body: Self.timeline(metric: "sets", sets: [], stats: false)))
        #expect(try await Self.client().eventDetail(league: Self.worldChampionship, eventId: "77") == nil)
    }

    @Test func `a failed timeline or a malformed id has no detail`() async throws {
        Self.serve(.init(status: 404))
        let client = Self.client()
        #expect(try await client.eventDetail(league: Self.worldChampionship, eventId: "77") == nil)
        #expect(try await client.eventDetail(league: Self.worldChampionship, eventId: "../2YEAR") == nil)
        #expect(Self.requests.count == 1)
    }

    @Test func `darts stats have their own labels`() {
        let stat = SportsTeamStat(name: "x", key: "highestCheckout", homeValue: 1, awayValue: 1, homeDisplay: "1", awayDisplay: "1")
        #expect(stat.localizedName == String(localized: "Highest checkout"))
    }
}
