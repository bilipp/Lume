//
//  PDCClientTests+Photos.swift
//  LumeTests
//
//  The player-portrait half of `PDCClientTests`.
//

import Foundation
@testable import Lume
import Testing

extension PDCClientTests {
    @Test func `a player's portrait is the CDN's 200 px copy, and nothing without one`() async throws {
        StubURLProtocol.register(host: Self.participantsHost) { _ in
            .init(body: Self.page([
                Self.listedPlayer(Self.alder, ranking: 1),
                Self.listedPlayer(Self.pell, ranking: 2, media: "[]"),
                Self.listedPlayer(Self.quist, ranking: 3, media: "null")
            ], total: 3))
        }
        let teams = try await Self.client().teams(league: Self.players)

        #expect(teams.map(\.photoURL?.absoluteString) == [
            "https://images.gc.pdcservices.co.uk/fit-in/200x200/portrait-101.png", nil, nil
        ])
        #expect(teams.last?.logoURL != nil)
    }

    @Test func `a fixture's players carry the portrait the feed sends with them`() async throws {
        Self.serve([Self.fixture("1")])
        let fixture = try #require(try await Self.client().fixtures(league: Self.worldChampionship, month: Self.december).first)

        let photo = try #require(fixture.home?.team.photoURL)
        #expect(photo.absoluteString.contains("/fit-in/200x200/"))
        #expect(photo.lastPathComponent == "portrait-101.png")
    }

    @Test func `a player without media has no portrait`() throws {
        let participant = try JSONDecoder().decode(PDCParticipant.self, from: Data("""
        {"participantID": "104", "firstName": "Orrin", "lastName": "Vestergaard", "countryCode": "DK", "media": []}
        """.utf8))
        let team = try #require(PDCClient.mapPlayer(participant, fallbackID: nil, leagueId: PDCSeries.playersLeagueID))
        #expect(team.photoURL == nil)
        #expect(team.logoURL != nil)
    }

    @Test func `a ranking row carries its player's portrait and flag, a tennis row neither`() async throws {
        Self.serveRankings(["2YEAR": Self.ranking("2YEAR", metric: "pounds", [(1, "1131250", Self.alder)])])
        let row = try #require(try await Self.client().standings(league: Self.players).first)

        let player = try #require(row.portraitPlayer)
        #expect(player.photoURL?.absoluteString == "https://images.gc.pdcservices.co.uk/fit-in/200x200/portrait-101.png")
        #expect(player.logoURL != nil)
        #expect(player.name == "Brannoc Alderwick")
        #expect(SportsStandingRow(id: "7", kind: .player, name: "Mira Tollund", rank: 1, extra: ["country": "Norway"])
            .portraitPlayer == nil)
    }

    @Test func `a team cached before portraits existed still decodes`() throws {
        let json = """
        {"id": "pdc:darts/players:101", "leagueId": "pdc:darts/players", "teamId": "101",
         "name": "Brannoc Alderwick", "shortName": "Alderwick", "abbreviation": "",
         "logoURL": "https://a.espncdn.com/i/teamlogos/countries/500/wal.png"}
        """
        let team = try JSONDecoder().decode(SportsTeam.self, from: Data(json.utf8))
        #expect(team.name == "Brannoc Alderwick")
        #expect(team.photoURL == nil)
        #expect(team.countryCode == nil)
        #expect(team.countryName == nil)

        let photographed = SportsTeam(
            leagueId: "pdc:darts/players", teamId: "101", name: "Brannoc Alderwick", shortName: "Alderwick",
            abbreviation: "", photoURL: PDCClient.imageURL("portrait-101.png")
        )
        let roundTrip = try JSONDecoder().decode(SportsTeam.self, from: JSONEncoder().encode(photographed))
        #expect(roundTrip == photographed)
    }

    @Test func `a player keeps their country for the game page's label, a nation's pair does not`() throws {
        let player = try #require(PDCClient.mapPlayer(
            id: "101", firstName: "Brannoc", lastName: "Alderwick", countryCode: "GB-WLS",
            leagueId: PDCSeries.playersLeagueID
        ))
        #expect(player.countryCode == "GB-WLS")
        #expect(player.countryName == String(localized: "Wales"))

        let dane = try #require(PDCClient.mapPlayer(
            id: "104", firstName: "Orrin", lastName: "Vestergaard", countryCode: "DK",
            leagueId: PDCSeries.playersLeagueID
        ))
        #expect(dane.countryName == Locale.current.localizedString(forRegionCode: "DK"))

        let nation = try #require(PDCClient.mapPlayer(
            id: "900", firstName: "Orrin", lastName: "Vestergaard", countryCode: "DK",
            leagueId: PDCSeries.playersLeagueID, isNation: true
        ))
        #expect(nation.countryCode == nil)
        #expect(nation.countryName == nil)
    }
}
