//
//  PortraitPlayerLocalizationTests.swift
//  LumeTests
//
//  Every user-facing literal the portrait player (video on top, guide,
//  episodes or details below) added or reuses, asserted present and translated
//  in every shipping locale. The catalog is read directly: an English key
//  resolves to itself whether or not it is catalogued.
//

import Foundation
@testable import Lume
import Testing

@Suite("Portrait player localization")
struct PortraitPlayerLocalizationTests {
    /// The Settings › Player toggle with its footers, and the compact
    /// controls' full-screen button.
    static let newKeys = [
        "Guide and Episodes Below Player",
        "In portrait, the player stays at the top with the TV guide, episodes or details below it.",
        "Not available while Rotate to Landscape is on.",
        "Full Screen",
        "Exit Full Screen"
    ]

    /// Existing keys the panes and the compact controls reuse.
    static let reusedKeys = [
        "Episodes",
        "Season %lld",
        "E%lld",
        "Playing",
        "No episodes available",
        "Cast",
        "No Guide",
        "No programme information",
        "%@ to %@ on %@",
        "Close player",
        "Picture in Picture",
        "Exit Picture in Picture",
        "Skip back %lld seconds",
        "Skip forward %lld seconds",
        "Play",
        "Pause",
        "LIVE"
    ]

    @Test func `every portrait player string is translated in every shipping locale`() throws {
        let catalog = try StringCatalog.localizable()
        for key in Self.newKeys + Self.reusedKeys {
            expectTranslatedEverywhere(key, in: catalog)
        }
    }

    @Test func `new keys carry a translator comment`() throws {
        let url = repoRootURL().appendingPathComponent("Lume/Localizable.xcstrings")
        let data = try Data(contentsOf: url)
        let root = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let strings = try #require(root["strings"] as? [String: Any])
        for key in Self.newKeys {
            let entry = strings[key] as? [String: Any]
            let comment = entry?["comment"] as? String
            #expect(comment?.isEmpty == false, "\(key) has no translator comment")
        }
    }
}
