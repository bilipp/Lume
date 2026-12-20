//
//  SportsCatalogTests.swift
//  LumeTests
//
//  The curated league catalogue and per-region default follows are pure static
//  data, so these tests need no container or network.
//

import Foundation
@testable import Lume
import Testing

struct SportsCatalogTests {
    private func id(_ sport: String, _ slug: String) -> String {
        SportsLeague.makeID(sport: sport, slug: slug)
    }

    @Test func `league ids are provider-prefixed`() {
        let bundesliga = SportsCatalog.league(sport: "soccer", slug: "ger.1")
        #expect(bundesliga?.id == "espn:soccer/ger.1")
        #expect(SportsCatalog.league(id: "espn:soccer/ger.1")?.slug == "ger.1")
    }

    @Test func `ESPN league ids never change`() {
        let ids = SportsCatalog.leagues.filter { $0.source == .espn }.map(\.id)
        #expect(Set(ids) == Set(Self.frozenESPNLeagueIDs))
    }

    @Test func `the EuroLeague is the one league from its own source`() throws {
        let league = try #require(SportsCatalog.league(id: "euroleague:basketball/euroleague"))
        #expect(SportsCatalog.leagues.filter { $0.source == .euroleague } == [league])
        #expect(league.source == .euroleague)
        #expect(league.sport == "basketball")
        #expect(league.slug == "euroleague")
        #expect(league.name == "EuroLeague")
        #expect(league.abbreviation == "EuroLeague")
        #expect(SportsCatalog.leagues(in: .basketball).contains(league))
        #expect(SportsCatalog.league(id: "espn:basketball/euroleague") == nil)

        let withLogo = league.withLogo(URL(string: "https://example.com/logo.png"))
        #expect(withLogo.id == league.id)
        #expect(withLogo.source == .euroleague)
    }

    @MainActor
    @Test func `league, sport and slug are read back from EuroLeague ids`() {
        let leagueId = "euroleague:basketball/euroleague"
        let teamId = SportsTeam.makeID(leagueId: leagueId, teamId: "ABC")
        #expect(teamId == "euroleague:basketball/euroleague:ABC")
        #expect(SportsSyncService.leagueId(fromTeamID: teamId) == leagueId)
        #expect(SportsHubView.leagueId(fromTeamKey: teamId) == leagueId)

        let fixture = SportsFixture(
            id: "E2026_1",
            leagueId: leagueId,
            leagueName: "EuroLeague",
            leagueAbbreviation: "EuroLeague",
            startDate: Date(timeIntervalSince1970: 0),
            status: SportsFixtureStatus(state: .scheduled)
        )
        #expect(fixture.sport == "basketball")
        #expect(fixture.leagueSlug == "euroleague")
        #expect(fixture.periodFamily == .quarters)
    }

    // MARK: - Darts

    @Test func `PDC league ids never change`() {
        let ids = SportsCatalog.leagues.filter { $0.source == .pdc }.map(\.id)
        #expect(ids == Self.frozenPDCLeagueIDs)
    }

    @Test func `darts leagues come from the PDC, PDC Players first`() throws {
        let darts = SportsCatalog.leagues(in: .darts)
        #expect(darts == SportsCatalog.leagues.filter { $0.source == .pdc })
        #expect(darts.allSatisfy { $0.sport == "darts" })
        let players = try #require(darts.first)
        #expect(players.id == "pdc:darts/players")
        #expect(players.name == "PDC Players")
        #expect(players.abbreviation == "PDC")
        #expect(SportsCatalog.league(id: "espn:darts/players") == nil)
    }

    @MainActor
    @Test func `a darts player key resolves to the PDC Players league`() throws {
        let leagueId = "pdc:darts/players"
        let playerKey = SportsTeam.makeID(leagueId: leagueId, teamId: "4711")
        #expect(playerKey == "pdc:darts/players:4711")
        #expect(SportsSyncService.leagueId(fromTeamID: playerKey) == leagueId)
        #expect(SportsHubView.leagueId(fromTeamKey: playerKey) == leagueId)
        #expect(SportsSource(id: playerKey) == .pdc)
        let league = try #require(SportsCatalog.league(id: leagueId))
        #expect(league.listsFollowedPlayers)
    }

    @Test func `darts is never pre-followed`() {
        let codes = ["GB", "IE", "NL", "DE", "US", "AU"]
        for region in codes.map({ Locale.Region($0) }) + [nil] {
            #expect(!SportsCatalog.regionPreFollows(for: region).contains { $0.hasPrefix("pdc:") })
        }
    }

    @Test func `darts leads the browse order only in GB, IE, NL and DE`() {
        for code in ["GB", "IE", "NL", "DE"] {
            #expect(SportsCatalog.browseRegions(for: Locale.Region(code)).first == .darts, "\(code)")
        }
        for code in ["US", "AT", "ES", "AU"] {
            #expect(SportsCatalog.browseRegions(for: Locale.Region(code)).first != .darts, "\(code)")
        }
        #expect(SportsCatalog.browseRegions(for: Locale.Region("DE"))[1] == .germany)
        #expect(SportsCatalog.browseRegions(for: Locale.Region("NL"))[1] == .netherlands)
    }

    @Test func `catalog league ids are unique`() {
        let ids = SportsCatalog.leagues.map(\.id)
        #expect(Set(ids).count == ids.count)
    }

    @Test func `regionPreFollows Germany leads with Bundesliga then UCL`() {
        let follows = SportsCatalog.regionPreFollows(for: Locale.Region("DE"))
        #expect(follows == [id("soccer", "ger.1"), id("soccer", "uefa.champions")])
    }

    @Test func `regionPreFollows US returns the four US leagues`() {
        let follows = SportsCatalog.regionPreFollows(for: Locale.Region("US"))
        #expect(follows == [
            id("football", "nfl"),
            id("basketball", "nba"),
            id("baseball", "mlb"),
            id("hockey", "nhl")
        ])
    }

    @Test func `regionPreFollows Spain leads with LaLiga`() {
        let follows = SportsCatalog.regionPreFollows(for: Locale.Region("ES"))
        #expect(follows.first == id("soccer", "esp.1"))
        #expect(follows.contains(id("soccer", "uefa.champions")))
    }

    @Test func `regionPreFollows falls back for unknown region`() {
        let unknown = SportsCatalog.regionPreFollows(for: Locale.Region("ZZ"))
        let none = SportsCatalog.regionPreFollows(for: nil)
        let expected = [id("soccer", "uefa.champions"), id("soccer", "eng.1")]
        #expect(unknown == expected)
        #expect(none == expected)
    }

    @Test func `every pre-follow id resolves to a catalog league`() {
        let codes = [
            "DE", "AT", "CH", "GB", "IE", "US", "CA", "ES", "IT", "FR", "NL", "PT", "BE", "TR", "GR", "DK", "NO",
            "SE", "RU", "MX", "BR", "AR", "CL", "CO", "PE", "UY", "PY", "EC", "BO", "VE", "AU", "NZ", "ZA", "SA",
            "JP", "CN", "KR"
        ]
        let regions: [Locale.Region?] = codes.map { Locale.Region($0) } + [nil]
        for region in regions {
            let follows = SportsCatalog.regionPreFollows(for: region)
            #expect(!follows.isEmpty)
            #expect(!follows.contains("euroleague:basketball/euroleague"))
            for leagueID in follows {
                #expect(SportsCatalog.league(id: leagueID) != nil, "\(String(describing: region)) → \(leagueID)")
            }
        }
    }

    @Test func `regionPreFollows Australia leads with the AFL and NRL`() {
        let follows = SportsCatalog.regionPreFollows(for: Locale.Region("AU"))
        #expect(follows.first == id("australian-football", "afl"))
        #expect(follows.contains(id("rugby-league", "3")))
    }

    @Test func `regionPreFollows India leads with the IPL`() {
        let follows = SportsCatalog.regionPreFollows(for: Locale.Region("IN"))
        #expect(follows == [id("cricket", "8048"), id("cricket", "8604")])
        #expect(SportsCatalog.browseRegions(for: Locale.Region("IN")).first == .cricket)
    }

    // MARK: - Catalogue shape

    @Test func `every region section has at least one league`() {
        for region in SportsRegion.allCases {
            #expect(!SportsCatalog.leagues(in: region).isEmpty, "\(region)")
        }
    }

    @Test func `the catalogue spans football and the other sports`() {
        let sports = Set(SportsCatalog.leagues.map(\.sport))
        let expected = [
            "soccer", "football", "basketball", "hockey", "baseball", "rugby", "rugby-league",
            "australian-football", "cricket", "tennis", "darts", "lacrosse", "racing", "mma"
        ]
        for sport in expected {
            #expect(sports.contains(sport), "\(sport)")
        }
        #expect(SportsCatalog.leagues.count(where: { $0.sport == "soccer" }) >= 100)
        #expect(SportsCatalog.leagues.count >= 140)
    }

    @Test func `every league has a name and a short abbreviation`() {
        for league in SportsCatalog.leagues {
            #expect(!league.name.isEmpty, "\(league.id)")
            #expect(!league.abbreviation.isEmpty, "\(league.id)")
            #expect(league.abbreviation.count <= 12, "\(league.id)")
        }
    }

    // MARK: - Browse order

    @Test func `browse order lifts the home sections and keeps every region once`() {
        let base = SportsCatalog.regionsInOrder
        #expect(base.first == .germany)
        #expect(Set(base).count == base.count)
        #expect(Set(base) == Set(SportsRegion.allCases))

        let unitedStates = SportsCatalog.browseRegions(for: Locale.Region("US"))
        #expect(Array(unitedStates.prefix(4)) == [.americanFootball, .basketball, .baseball, .iceHockey])
        #expect(Set(unitedStates) == Set(base))
        #expect(unitedStates.count == base.count)

        let britain = SportsCatalog.browseRegions(for: Locale.Region("GB"))
        #expect(britain.first == .darts)
        #expect(britain[1] == .ukAndIreland)
        #expect(britain[2] == .germany)

        #expect(SportsCatalog.browseRegions(for: Locale.Region("ZZ")) == base)
        #expect(SportsCatalog.browseRegions(for: nil) == base)
    }
}

private extension SportsCatalogTests {
    /// Synced in `SyncedSportsFollow`, so these never change.
    static let frozenPDCLeagueIDs = [
        "pdc:darts/players",
        "pdc:darts/world-championship",
        "pdc:darts/premier-league",
        "pdc:darts/world-matchplay",
        "pdc:darts/world-grand-prix",
        "pdc:darts/grand-slam",
        "pdc:darts/uk-open",
        "pdc:darts/players-championship-finals",
        "pdc:darts/european-championship",
        "pdc:darts/world-masters",
        "pdc:darts/world-series",
        "pdc:darts/world-cup"
    ]

    /// The shipped ESPN league ids, written out literally: follows sync by these
    /// strings, so add entries for new leagues but never edit one.
    static let frozenESPNLeagueIDs = [
        "espn:soccer/ger.1",
        "espn:soccer/ger.2",
        "espn:soccer/ger.dfb_pokal",
        "espn:soccer/ger.super_cup",
        "espn:soccer/ger.playoff.relegation",
        "espn:soccer/eng.1",
        "espn:soccer/eng.2",
        "espn:soccer/eng.3",
        "espn:soccer/eng.4",
        "espn:soccer/eng.5",
        "espn:soccer/eng.fa",
        "espn:soccer/eng.league_cup",
        "espn:soccer/eng.trophy",
        "espn:soccer/eng.charity",
        "espn:soccer/sco.1",
        "espn:soccer/sco.2",
        "espn:soccer/sco.tennents",
        "espn:soccer/sco.cis",
        "espn:soccer/esp.1",
        "espn:soccer/esp.2",
        "espn:soccer/esp.copa_del_rey",
        "espn:soccer/esp.super_cup",
        "espn:soccer/ita.1",
        "espn:soccer/ita.2",
        "espn:soccer/ita.coppa_italia",
        "espn:soccer/ita.super_cup",
        "espn:soccer/fra.1",
        "espn:soccer/fra.2",
        "espn:soccer/fra.coupe_de_france",
        "espn:soccer/fra.super_cup",
        "espn:soccer/ned.1",
        "espn:soccer/ned.2",
        "espn:soccer/ned.cup",
        "espn:soccer/ned.supercup",
        "espn:soccer/por.1",
        "espn:soccer/por.taca.portugal",
        "espn:soccer/bel.1",
        "espn:soccer/aut.1",
        "espn:soccer/tur.1",
        "espn:soccer/gre.1",
        "espn:soccer/den.1",
        "espn:soccer/nor.1",
        "espn:soccer/swe.1",
        "espn:soccer/rus.1",
        "espn:soccer/uefa.champions",
        "espn:soccer/uefa.europa",
        "espn:soccer/uefa.europa.conf",
        "espn:soccer/uefa.super_cup",
        "espn:soccer/fifa.cwc",
        "espn:soccer/conmebol.libertadores",
        "espn:soccer/conmebol.sudamericana",
        "espn:soccer/conmebol.recopa",
        "espn:soccer/concacaf.champions",
        "espn:soccer/concacaf.leagues.cup",
        "espn:soccer/caf.champions",
        "espn:soccer/caf.confed",
        "espn:soccer/afc.champions",
        "espn:soccer/afc.cup",
        "espn:soccer/club.friendly",
        "espn:soccer/fifa.world",
        "espn:soccer/fifa.worldq.uefa",
        "espn:soccer/fifa.worldq.conmebol",
        "espn:soccer/fifa.worldq.concacaf",
        "espn:soccer/fifa.worldq.caf",
        "espn:soccer/fifa.worldq.afc",
        "espn:soccer/uefa.euro",
        "espn:soccer/uefa.euroq",
        "espn:soccer/uefa.nations",
        "espn:soccer/conmebol.america",
        "espn:soccer/concacaf.gold",
        "espn:soccer/concacaf.nations.league",
        "espn:soccer/caf.nations",
        "espn:soccer/caf.nations_qual",
        "espn:soccer/afc.asian.cup",
        "espn:soccer/fifa.friendly",
        "espn:soccer/fifa.wwc",
        "espn:soccer/uefa.weuro",
        "espn:soccer/uefa.w.nations",
        "espn:soccer/uefa.wchampions",
        "espn:soccer/eng.w.1",
        "espn:soccer/eng.w.fa",
        "espn:soccer/esp.w.1",
        "espn:soccer/esp.copa_de_la_reina",
        "espn:soccer/fra.w.1",
        "espn:soccer/ned.w.1",
        "espn:soccer/usa.nwsl",
        "espn:soccer/usa.w.usl.1",
        "espn:soccer/can.w.nsl",
        "espn:soccer/aus.w.1",
        "espn:soccer/fifa.friendly.w",
        "espn:soccer/usa.1",
        "espn:soccer/usa.open",
        "espn:soccer/usa.usl.1",
        "espn:soccer/usa.usl.l1",
        "espn:soccer/mex.1",
        "espn:soccer/mex.2",
        "espn:soccer/bra.1",
        "espn:soccer/bra.2",
        "espn:soccer/bra.copa_do_brazil",
        "espn:soccer/arg.1",
        "espn:soccer/arg.copa",
        "espn:soccer/chi.1",
        "espn:soccer/col.1",
        "espn:soccer/per.1",
        "espn:soccer/uru.1",
        "espn:soccer/par.1",
        "espn:soccer/ecu.1",
        "espn:soccer/bol.1",
        "espn:soccer/ven.1",
        "espn:soccer/ksa.1",
        "espn:soccer/ksa.kings.cup",
        "espn:soccer/jpn.1",
        "espn:soccer/chn.1",
        "espn:soccer/aus.1",
        "espn:soccer/rsa.1",
        "espn:football/nfl",
        "espn:football/college-football",
        "espn:football/ufl",
        "espn:basketball/nba",
        "espn:basketball/wnba",
        "espn:basketball/mens-college-basketball",
        "espn:basketball/womens-college-basketball",
        "espn:basketball/nba-development",
        "espn:basketball/nbl",
        "espn:basketball/fiba",
        "espn:hockey/nhl",
        "espn:hockey/mens-college-hockey",
        "espn:hockey/womens-college-hockey",
        "espn:baseball/mlb",
        "espn:baseball/college-baseball",
        "espn:baseball/college-softball",
        "espn:baseball/world-baseball-classic",
        "espn:rugby/267979",
        "espn:rugby/270559",
        "espn:rugby/270557",
        "espn:rugby/242041",
        "espn:rugby/244293",
        "espn:rugby/289234",
        "espn:rugby/289262",
        "espn:rugby-league/3",
        "espn:australian-football/afl",
        "espn:cricket/8048",
        "espn:cricket/8604",
        "espn:cricket/8044",
        "espn:cricket/8043",
        "espn:cricket/8052",
        "espn:cricket/8053",
        "espn:cricket/8050",
        "espn:lacrosse/pll",
        "espn:lacrosse/nll",
        "espn:tennis/atp",
        "espn:tennis/wta",
        "espn:racing/f1",
        "espn:racing/irl",
        "espn:racing/nascar-premier",
        "espn:racing/nascar-secondary",
        "espn:racing/nascar-truck",
        "espn:mma/ufc",
        "espn:mma/pfl"
    ]
}
