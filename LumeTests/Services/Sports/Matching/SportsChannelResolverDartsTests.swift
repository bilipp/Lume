//
//  SportsChannelResolverDartsTests.swift
//  LumeTests
//
//  A darts guide names the session ("Darts: World Championship, Session 5"),
//  not the match. A darts match is offered from such a block, or from a
//  programme naming both players beside a darts mention, and never one-tap.
//  Football's Premier League never stands in for darts'.
//

import Foundation
@testable import Lume
import SwiftData
import Testing

@MainActor
struct SportsChannelResolverDartsTests {
    private let playlistID = UUID()
    private let playersLeague = SportsLeague.makeID(source: .pdc, sport: "darts", slug: "players")

    private func player(_ id: String, first: String, last: String) -> SportsCompetitor {
        SportsCompetitor(team: SportsTeam(
            leagueId: playersLeague, teamId: id, name: "\(first) \(last)", shortName: last, abbreviation: ""
        ))
    }

    private func match(at start: Date, slug: String = "world-championship", tournament: String = "Test World Darts Championship") -> SportsFixture {
        SportsFixture(
            id: "pdc-\(slug)-\(start.timeIntervalSince1970)",
            leagueId: SportsLeague.makeID(source: .pdc, sport: "darts", slug: slug),
            leagueName: "World Championship",
            leagueAbbreviation: "WC",
            startDate: start,
            status: SportsFixtureStatus(state: .scheduled),
            home: player("101", first: "Corin", last: "Fernwood"),
            away: player("102", first: "Tobias", last: "Halvorsen"),
            name: tournament,
            round: "Last 64",
            scoreUnit: .sets
        )
    }

    private func makeContainer() throws -> ModelContainer {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathComponent("catalog.store")
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        let config = ModelConfiguration(schema: OnDiskCatalogStore.catalogSchema, url: url, cloudKitDatabase: .none)
        return try ModelContainer(for: OnDiskCatalogStore.catalogSchema, configurations: [config])
    }

    private func stream(_ suffix: String, name: String, epgChannelId: String) -> LiveStream {
        LiveStream(
            id: "\(playlistID.uuidString)-live-\(suffix)",
            streamId: Int.random(in: 1 ... 1_000_000),
            name: name,
            epgChannelId: epgChannelId
        )
    }

    private func listing(channelId: String, title: String, subtitle: String = "", start: Date, hours: Double) -> EPGListing {
        EPGListing(
            id: "\(channelId)-\(Int(start.timeIntervalSince1970))",
            channelId: channelId,
            title: title,
            listingDescription: "",
            start: start,
            end: start.addingTimeInterval(hours * 3600),
            subtitle: subtitle,
            category: "Sport"
        )
    }

    private func resolve(_ fixture: SportsFixture, in container: ModelContainer) async -> [ResolvedChannel] {
        let result = await SportsChannelResolver.resolve(container: container, fixtures: [fixture], now: fixture.startDate)
        return result[fixture.id] ?? []
    }

    // MARK: - Tests

    @Test func `a darts session on air at the start is suggested but not one-tap`() async throws {
        let container = try makeContainer()
        let context = ModelContext(container)
        context.insert(stream("arena", name: "Test Arena 1", epgChannelId: "arena1.test"))
        let start = Date()
        context.insert(listing(
            channelId: "arena1.test", title: "Darts: Test World Championship", subtitle: "Session 5",
            start: start.addingTimeInterval(-3600), hours: 4
        ))
        try context.save()

        let channels = await resolve(match(at: start), in: container)
        #expect(channels.map(\.stream.name) == ["Test Arena 1"])
        #expect(channels.first?.source == .epgCompetition)
        #expect(channels.first?.isConfident == false)
    }

    @Test func `a programme naming both players beside darts is offered, still not one-tap`() async throws {
        let container = try makeContainer()
        let context = ModelContext(container)
        context.insert(stream("arena", name: "Test Arena 1", epgChannelId: "arena1.test"))
        let start = Date()
        context.insert(listing(
            channelId: "arena1.test", title: "PDC Live", subtitle: "Fernwood v Halvorsen", start: start, hours: 1
        ))
        try context.save()

        let channels = await resolve(match(at: start), in: container)
        #expect(channels.map(\.source) == [.epgTitleSubtitle])
        #expect(channels.first?.isConfident == false)
    }

    @Test func `surnames alone are not a darts match`() async throws {
        let container = try makeContainer()
        let context = ModelContext(container)
        context.insert(stream("movies", name: "Test Movies", epgChannelId: "movies.test"))
        let start = Date()
        context.insert(listing(
            channelId: "movies.test", title: "Fernwood & Halvorsen", subtitle: "A Comedy", start: start, hours: 2
        ))
        try context.save()

        #expect(await resolve(match(at: start), in: container).isEmpty)
    }

    @Test func `a darts channel's name stands in for the darts mention`() async throws {
        let container = try makeContainer()
        let context = ModelContext(container)
        context.insert(stream("darts", name: "Test Sport Darts", epgChannelId: "darts.test"))
        let start = Date()
        context.insert(listing(
            channelId: "darts.test", title: "Live", subtitle: "Fernwood v Halvorsen", start: start, hours: 1
        ))
        try context.save()

        let channels = await resolve(match(at: start), in: container)
        #expect(channels.map(\.stream.name) == ["Test Sport Darts"])
        #expect(channels.first?.isConfident == false)
    }

    @Test func `football's Premier League is never darts' Premier League`() async throws {
        let container = try makeContainer()
        let context = ModelContext(container)
        context.insert(stream("football", name: "Test Football", epgChannelId: "football.test"))
        context.insert(stream("arena", name: "Test Arena 1", epgChannelId: "arena1.test"))
        let start = Date()
        context.insert(listing(
            channelId: "football.test", title: "Premier League", subtitle: "Testford United v Exampleton",
            start: start.addingTimeInterval(-1800), hours: 2
        ))
        context.insert(listing(
            channelId: "arena1.test", title: "Premier League Darts", subtitle: "Night 5",
            start: start.addingTimeInterval(-1800), hours: 4
        ))
        try context.save()

        let fixture = match(at: start, slug: "premier-league", tournament: "Test Premier League")
        let channels = await resolve(fixture, in: container)
        #expect(channels.map(\.stream.name) == ["Test Arena 1"])
        #expect(channels.first?.source == .epgCompetition)
    }

    @Test func `every darts competition phrase names darts or the PDC`() {
        for slug in ["players", "world-championship", "premier-league", "world-matchplay", "world-cup"] {
            let phrases = SportsCompetitionMatcher.phrases(leagueId: SportsLeague.makeID(source: .pdc, sport: "darts", slug: slug))
            #expect(!phrases.isEmpty)
            #expect(phrases.allSatisfy { $0.contains("darts") || $0.contains("pdc") })
            #expect(!phrases.contains("premier league"))
        }
    }

    @Test func `a darts player is matched on the surname`() {
        let team = player("101", first: "Corin", last: "Fernwood").team
        #expect(SportsMatcher.tokens(for: team) == ["fernwood"])
    }
}
