//
//  SportsHubStringsTests.swift
//  LumeTests
//
//  Every user-facing literal the Sports Hub added. String(localized:) can't
//  prove a key is in the catalog — an English key resolves to itself either
//  way — so the catalog is read directly and every locale is asserted.
//

import Foundation
@testable import Lume
import Testing

struct SportsHubStringsTests {
    private static let expectedLanguages: Set<String> = ["ar", "de", "es", "fr", "it", "ja", "ko", "nl", "pl", "pt", "ru", "tr", "zh-Hans"]

    /// Keys the Sports Hub feature added across its views, settings pane,
    /// premium entry, Home section and sync error states.
    private static let sportsKeys: [String] = [
        "Add leagues and teams to see fixtures, live scores and standings, with one tap to the "
            + "channel carrying the game.",
        "%@ versus %@",
        "%@, rank %lld",
        "%lld points",
        "%@ to %@",
        "D",
        "Draws %lld",
        "GD",
        "GP",
        "Games played %lld",
        "Goal difference %lld",
        "L",
        "Losses %lld",
        "PCT",
        "PTS",
        "Point difference %lld",
        "Postponed",
        "RK",
        "Team",
        "W",
        "Watch on %@",
        "Win percentage %@",
        "Wins %lld",
        "Americas",
        "Combat Sports",
        "Constructors",
        "Drag to reorder — the first few lead the Home shelf.",
        "Drivers",
        "Europe",
        "FT",
        "Final",
        "Fixtures, live scores and standings refresh whenever you open Home or the Sports tab, and every minute while they're on screen.",
        "Follow",
        "Follow %@",
        "Follow Your Teams",
        "Follow leagues and teams below to build your Sports Hub.",
        "Follow leagues and teams to build your Sports Hub. Each game links to a channel in your playlists.",
        "Follow leagues and teams to see fixtures, live scores and standings here.",
        "Follow your leagues and teams — fixtures, live scores, standings and one tap to the "
            + "channel that's carrying the game.",
        "Following",
        "France",
        "Free Practice 1",
        "Free Practice 2",
        "Free Practice 3",
        "Qualifying",
        "Race",
        "Sprint",
        "Sprint Qualifying",
        "American Football",
        "Australian Football",
        "Cricket",
        "Tennis",
        "Rankings",
        "Retired",
        "Walkover",
        "%@ Set",
        "Round %lld",
        "sports.round.final",
        "sports.round.semifinal",
        "sports.round.quarterfinal",
        "TBD",
        "Time to be decided",
        "Baseball",
        "Basketball",
        "National Teams",
        "Netherlands",
        "Portugal",
        "Rest of World",
        "Rugby",
        "Women's Football",
        "Game",
        "Germany",
        "Ice Hockey",
        "International Club Cups",
        "Italy",
        "Lacrosse",
        "Last Refreshed",
        "Last refreshed %@",
        "Leagues",
        "Lineup",
        "Loading teams…",
        "Manage Teams",
        "Motorsport",
        "My Teams",
        "Never",
        "No Teams",
        "No Teams Followed",
        "No games",
        "Not in your channels",
        "On Your Channels",
        "Open Detail",
        "PP",
        "Pick Channel…",
        "Range",
        "Refresh Now",
        "Refreshing…",
        "Scope",
        "Scores and schedules provided by %@",
        "Scores unavailable — showing your saved data.",
        "Search every league",
        "See All",
        "Select a row to lift it, then move up or down and select again to place — the first few "
            + "lead the Home shelf.",
        "Show Sports Tab",
        "Show the Sports tab. The fixtures rail on Home follows your Home layout settings.",
        "Spain",
        "Sports",
        "Sports Data",
        "Sports Hub",
        "Sports haven't refreshed yet.",
        "Standings",
        "Stats",
        "Table",
        "Teams",
        "This league's teams aren't available right now.",
        "Timeline",
        "Today",
        "Tomorrow",
        "UK & Ireland",
        "Unfollow",
        "Unfollow %@",
        "Unlock Sports Hub",
        "Updating guide…",
        "Yesterday",
        "★ My Teams",
        "Darts",
        "Players",
        "No Players",
        "Loading players…",
        "This league's players aren't available right now.",
        "Follow darts players under PDC Players.",
        "Last %lld",
        "%@ to %@ in sets",
        "%@ to %@ in legs",
        "Set %lld",
        "%@, set %lld",
        "%lld legs",
        "Legs per Set",
        "Match Stats",
        "3-dart average",
        "180s",
        "Checkout %",
        "Highest checkout",
        "Prize Money",
        "Prize money %@",
        "England",
        "Scotland",
        "Wales",
        "Northern Ireland"
    ]

    @Test func `sports literals resolve to A non empty string`() {
        for key in Self.sportsKeys {
            let resolved = String(localized: String.LocalizationValue(key))
            #expect(!resolved.isEmpty, "\(key) resolved to an empty string")
        }
    }

    @Test func `sports literals are translated in every locale`() throws {
        let catalog = try StringCatalog.localizable()
        for key in Self.sportsKeys {
            let localizations = try #require(catalog.localizations(for: key), "\(key) is not in the catalog")
            #expect(
                Self.expectedLanguages.isSubset(of: Set(localizations.keys)),
                "\(key) is missing locales: \(Self.expectedLanguages.subtracting(localizations.keys).sorted())"
            )
            for (language, value) in localizations {
                #expect(!value.isEmpty, "\(key) is untranslated in \(language)")
            }
        }
    }
}
