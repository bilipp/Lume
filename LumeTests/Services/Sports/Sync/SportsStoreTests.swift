//
//  SportsStoreTests.swift
//  LumeTests
//
//  Fills the gaps around the in-memory hub store the resolver/sync suites don't
//  reach: the cross-league per-day fixture merge and its sort, team/palette
//  lookup by full id vs raw provider id, the in-progress flag live polling keys
//  off, and the pure quality-badge parser the channel rows show.
//

import Foundation
@testable import Lume
import Testing

// MARK: - Quality badge

struct SportsQualityBadgeTests {
    @Test func `reports the most specific token first`() {
        #expect(sportsQualityBadge(from: "Lume Sport 4K UHD") == "4K")
        #expect(sportsQualityBadge(from: "Fieldcast 1 UHD") == "UHD")
        #expect(sportsQualityBadge(from: "Fieldcast 1 FHD") == "FHD")
        #expect(sportsQualityBadge(from: "Pitchside HD") == "HD")
    }

    @Test func `is case insensitive`() {
        #expect(sportsQualityBadge(from: "lume+ fhd") == "FHD")
        #expect(sportsQualityBadge(from: "lume 4k") == "4K")
    }

    @Test func `returns nil when no quality token is present`() {
        #expect(sportsQualityBadge(from: "Lume Liga") == nil)
        #expect(sportsQualityBadge(from: "") == nil)
    }

    @Test func `shows no badge for resolution-only tags`() {
        #expect(sportsQualityBadge(from: "Lume Sport 1080p") == nil)
        #expect(sportsQualityBadge(from: "Fieldcast 8K") == nil)
    }
}

// MARK: - Store day merge / lookups

@MainActor
struct SportsStoreTests {
    private func gregorianUTC() -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private func day(_ year: Int, _ month: Int, _ dayOfMonth: Int, hour: Int = 12) -> Date {
        var comps = DateComponents()
        comps.year = year
        comps.month = month
        comps.day = dayOfMonth
        comps.hour = hour
        return gregorianUTC().date(from: comps)!
    }

    private func fixture(id: String, leagueId: String, start: Date) -> SportsFixture {
        SportsFixture(
            id: id,
            leagueId: leagueId,
            leagueName: "League",
            leagueAbbreviation: "LG",
            startDate: start,
            status: SportsFixtureStatus(state: .scheduled)
        )
    }

    private func store() -> SportsStore {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        return SportsStore(cache: SportsCacheStore(directory: dir))
    }

    @Test func `fixtures(for:) merges leagues, filters to the day and sorts by kickoff`() {
        let store = store()
        let ger = "espn:soccer/ger.1"
        let eng = "espn:soccer/eng.1"
        store.update(SportsLeagueSnapshot(fixtures: [
            fixture(id: "ger-late", leagueId: ger, start: day(2026, 9, 18, hour: 20)),
            fixture(id: "ger-other-day", leagueId: ger, start: day(2026, 9, 19, hour: 15))
        ]), for: ger)
        store.update(SportsLeagueSnapshot(fixtures: [
            fixture(id: "eng-early", leagueId: eng, start: day(2026, 9, 18, hour: 14))
        ]), for: eng)

        let today = store.fixtures(for: day(2026, 9, 18), calendar: gregorianUTC())
        #expect(today.map(\.id) == ["eng-early", "ger-late"])
    }

    @Test func `fixtures(for:) is empty when nothing kicks off that day`() {
        let store = store()
        store.update(SportsLeagueSnapshot(fixtures: [
            fixture(id: "1", leagueId: "espn:soccer/ger.1", start: day(2026, 9, 18))
        ]), for: "espn:soccer/ger.1")
        #expect(store.fixtures(for: day(2026, 9, 20), calendar: gregorianUTC()).isEmpty)
    }

    @Test func `team(by:) resolves by full id and by raw provider id`() {
        let store = store()
        let leagueId = "espn:soccer/ger.1"
        let team = SportsTeam(leagueId: leagueId, teamId: "132", name: "Bayern", shortName: "Bayern", abbreviation: "FCB", colorHex: "dc052d")
        store.update(SportsLeagueSnapshot(teams: [team]), for: leagueId)

        #expect(store.team(by: "espn:soccer/ger.1:132")?.name == "Bayern")
        #expect(store.team(by: "132")?.name == "Bayern")
        #expect(store.team(by: "999") == nil)
    }

    @Test func `palette(for:) returns the cached colour pair or nil when uncached`() {
        let store = store()
        let leagueId = "espn:soccer/ger.1"
        let team = SportsTeam(
            leagueId: leagueId, teamId: "132", name: "Bayern", shortName: "Bayern",
            abbreviation: "FCB", colorHex: "dc052d", alternateColorHex: "ffffff"
        )
        store.update(SportsLeagueSnapshot(teams: [team]), for: leagueId)

        let palette = store.palette(for: "espn:soccer/ger.1:132")
        #expect(palette?.primaryHex == "dc052d")
        #expect(palette?.alternateHex == "ffffff")
        #expect(store.palette(for: "espn:soccer/ger.1:000") == nil)
    }

    @Test func `isInProgress reflects the fixture state`() {
        let live = SportsFixture(
            id: "live", leagueId: "espn:soccer/ger.1", leagueName: "L", leagueAbbreviation: "L",
            startDate: Date(), status: SportsFixtureStatus(state: .inProgress)
        )
        let done = SportsFixture(
            id: "done", leagueId: "espn:soccer/ger.1", leagueName: "L", leagueAbbreviation: "L",
            startDate: Date(), status: SportsFixtureStatus(state: .final)
        )
        #expect(live.isInProgress)
        #expect(!done.isInProgress)
    }

    // MARK: - Merging

    @Test func `mergeTeams leaves the age and fixtures of a refreshed league alone`() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let leagueId = "espn:soccer/ger.1"
        let refreshed = day(2026, 9, 18)
        SportsCacheStore(directory: dir).save(
            SportsLeagueSnapshot(fetchedAt: refreshed, fixtures: [fixture(id: "1", leagueId: leagueId, start: refreshed)]),
            for: leagueId
        )
        let store = SportsStore(cache: SportsCacheStore(directory: dir))
        let team = SportsTeam(leagueId: leagueId, teamId: "132", name: "Bayern", shortName: "Bayern", abbreviation: "FCB")

        store.mergeTeams([team], for: leagueId)

        let snapshot = store.snapshot(for: leagueId)
        #expect(snapshot?.fetchedAt == refreshed)
        #expect(snapshot?.fixtures.map(\.id) == ["1"])
        #expect(snapshot?.teams == [team])
    }

    private func merged(_ held: SportsFixture, with fetched: SportsFixture) -> SportsFixture? {
        var snapshot = SportsLeagueSnapshot(fixtures: [held])
        snapshot.mergeFixtures([fetched])
        return snapshot.fixtures.first
    }

    @Test(arguments: [
        (SportsFixtureState.final, SportsFixtureState.inProgress, SportsFixtureState.final),
        (.final, .scheduled, .final),
        (.inProgress, .scheduled, .inProgress),
        (.scheduled, .inProgress, .inProgress),
        (.inProgress, .final, .final),
        (.inProgress, .postponed, .postponed),
        (.final, .postponed, .postponed),
        (.postponed, .scheduled, .scheduled)
    ])
    func `a merge never moves a fixture backwards`(
        held: SportsFixtureState, fetched: SportsFixtureState, expected: SportsFixtureState
    ) {
        let result = merged(fixture("1", state: held, hour: 18), with: fixture("1", state: fetched, hour: 18))
        #expect(result?.status.state == expected)
    }

    private func game(
        _ state: SportsFixtureState, hour: Int = 18, period: Int? = nil, clock: String? = nil,
        score: (Int, Int)? = nil, venue: String? = nil
    ) -> SportsFixture {
        func side(_ id: String, _ score: Int?) -> SportsCompetitor {
            SportsCompetitor(
                team: SportsTeam(leagueId: "euroleague:basketball/euroleague", teamId: id, name: id, shortName: id, abbreviation: id),
                score: score
            )
        }
        return SportsFixture(
            id: "1", leagueId: "euroleague:basketball/euroleague", leagueName: "L", leagueAbbreviation: "L",
            startDate: day(2026, 9, 19, hour: hour),
            status: SportsFixtureStatus(state: state, period: period, clock: clock),
            home: side("AAA", score?.0), away: side("BBB", score?.1), venue: venue
        )
    }

    @Test func `a live copy without a score keeps the cached live score`() {
        let held = game(.inProgress, period: 3, clock: "7:30", score: (57, 62), venue: "Old Arena")
        let result = merged(held, with: game(.inProgress, venue: "New Arena"))

        #expect(result?.home?.score == 57)
        #expect(result?.away?.score == 62)
        #expect(result?.status == held.status)
        #expect(result?.venue == "New Arena")
    }

    @Test func `a cached live score gives way to a newer score, a new kickoff and a postponement`() {
        let held = game(.inProgress, period: 3, clock: "7:30", score: (57, 62))
        let newer = game(.inProgress, period: 4, clock: "9:00", score: (70, 71))

        #expect(merged(held, with: newer) == newer)
        #expect(merged(held, with: game(.inProgress, hour: 19)) == game(.inProgress, hour: 19))
        #expect(merged(held, with: game(.postponed)) == game(.postponed))
    }

    @Test func `a new kickoff time reopens a fixture`() {
        let result = merged(fixture("1", state: .final, hour: 18), with: fixture("1", state: .scheduled, hour: 20))
        #expect(result?.status.state == .scheduled)
        #expect(result?.startDate == day(2026, 9, 19, hour: 20))
    }

    @Test func `a darts result stays when a lagging copy brings back its estimated start`() {
        func match(_ state: SportsFixtureState, hour: Int) -> SportsFixture {
            SportsFixture(
                id: "1", leagueId: "pdc:darts/world-championship", leagueName: "L", leagueAbbreviation: "L",
                startDate: day(2026, 12, 18, hour: hour), status: SportsFixtureStatus(state: state)
            )
        }
        #expect(merged(match(.final, hour: 20), with: match(.scheduled, hour: 19)) == match(.final, hour: 20))
        #expect(merged(match(.scheduled, hour: 19), with: match(.scheduled, hour: 20)) == match(.scheduled, hour: 20))
        #expect(merged(match(.scheduled, hour: 19), with: match(.final, hour: 20)) == match(.final, hour: 20))
        #expect(merged(match(.final, hour: 20), with: match(.postponed, hour: 19)) == match(.postponed, hour: 19))
    }

    @Test func `a darts snapshot round-trips and an unreadable one is a cache miss`() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let cache = SportsCacheStore(directory: dir)
        let leagueId = "pdc:darts/players"
        let snapshot = SportsLeagueSnapshot(
            fetchedAt: day(2026, 12, 18),
            fixtures: [fixture(id: "1", leagueId: leagueId, start: day(2026, 12, 18))]
        )
        cache.save(snapshot, for: leagueId)
        #expect(cache.load(leagueId: leagueId) == snapshot)

        try Data(#"{"fetchedAt": "yesterday"}"#.utf8).write(to: dir.appendingPathComponent("pdc_darts_players.json"))
        #expect(cache.load(leagueId: leagueId) == nil)
    }

    @Test func `a race weekend is scheduled again between sessions`() {
        func weekend(_ state: SportsFixtureState) -> SportsFixture {
            SportsFixture(
                id: "1", leagueId: "espn:racing/f1", leagueName: "L", leagueAbbreviation: "L",
                startDate: day(2026, 9, 18), status: SportsFixtureStatus(state: state),
                sessions: [
                    SportsSession(kind: .fp1, date: day(2026, 9, 18)),
                    SportsSession(kind: .race, date: day(2026, 9, 20))
                ]
            )
        }
        #expect(merged(weekend(.inProgress), with: weekend(.scheduled))?.status.state == .scheduled)
        #expect(merged(weekend(.final), with: weekend(.scheduled))?.status.state == .final)
    }

    // MARK: - Display order

    private func fixture(_ id: String, state: SportsFixtureState, hour: Int, league: String = "espn:soccer/ger.1") -> SportsFixture {
        SportsFixture(
            id: id, leagueId: league, leagueName: "L", leagueAbbreviation: "L",
            startDate: day(2026, 9, 19, hour: hour), status: SportsFixtureStatus(state: state)
        )
    }

    @Test func `displayOrder puts live first, then upcoming by kickoff, then finished newest-first`() {
        let fixtures = [
            fixture("done-early", state: .final, hour: 13),
            fixture("later", state: .scheduled, hour: 20),
            fixture("done-late", state: .final, hour: 15),
            fixture("soon", state: .scheduled, hour: 18),
            fixture("live", state: .inProgress, hour: 16),
            fixture("postponed", state: .postponed, hour: 19)
        ]
        let ordered = fixtures.sorted(by: SportsFixture.displayOrder).map(\.id)
        #expect(ordered == ["live", "soon", "postponed", "later", "done-late", "done-early"])
    }

    @Test func `displayOrder is deterministic for equal kickoffs`() {
        let fixtures = [
            fixture("b", state: .scheduled, hour: 15, league: "espn:soccer/ger.1"),
            fixture("a", state: .scheduled, hour: 15, league: "espn:soccer/ger.1"),
            fixture("z", state: .scheduled, hour: 15, league: "espn:soccer/eng.1")
        ]
        let once = fixtures.sorted(by: SportsFixture.displayOrder).map(\.id)
        let again = fixtures.reversed().sorted(by: SportsFixture.displayOrder).map(\.id)
        #expect(once == ["z", "a", "b"])
        #expect(once == again)
    }
}
