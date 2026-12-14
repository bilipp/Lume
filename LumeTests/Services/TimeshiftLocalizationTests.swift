//
//  TimeshiftLocalizationTests.swift
//  LumeTests
//
//  Every user-facing literal Pause Live TV added or reuses (the settings row
//  and footers, the live timeline, its notices) plus its What's New highlight,
//  asserted present and translated in every shipping locale. The catalogs are
//  read directly: an English key resolves to itself whether or not it is
//  catalogued.
//

import Foundation
@testable import Lume
import Testing

@Suite("Pause Live TV localization")
struct TimeshiftLocalizationTests {
    static let newKeys = [
        "Pause Live TV",
        "Pause a live channel and rewind it up to this far. Works when the channel plays with AetherEngine, the default player engine.",
        "While a live channel is paused or rewound, left and right skip back and forward instead.",
        "Jump to Live",
        "%@ behind live",
        "Playback Position",
        "Skipped %lld min",
        "Playback returned to live"
    ]

    /// Existing keys the feature reuses.
    static let reusedKeys = [
        "Off",
        "Live"
    ]

    /// Each key with the placeholder every translation must keep.
    static let placeholders = [
        ("%@ behind live", "%@"),
        ("Skipped %lld min", "%lld")
    ]

    @Test func `every Pause Live TV string is translated in every shipping locale`() throws {
        let catalog = try StringCatalog.localizable()
        for key in Self.newKeys + Self.reusedKeys {
            expectTranslatedEverywhere(key, in: catalog)
        }
    }

    @Test func `every translation keeps its placeholder`() throws {
        let catalog = try StringCatalog.localizable()
        for (key, placeholder) in Self.placeholders {
            var values = catalog.localizations(for: key) ?? [:]
            values[catalog.sourceLanguage] = catalog.sourceValue(for: key)
            for locale in shippingLocales {
                #expect(values[locale]?.contains(placeholder) == true, "\(key) in \(locale) lost \(placeholder)")
            }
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

    @Test func `the Pause Live TV highlight skips visionOS and is translated everywhere`() throws {
        let release = try #require(WhatsNewCatalog.releases.first { $0.version == AppVersion(3, 6) })
        let item = try #require(release.highlights.first { $0.id == "3.6.live-pause" })
        #expect(item.platforms == [.iOS, .macOS, .tvOS])
        #expect(!item.isPro)
        #expect(item.title.key == "whatsNew.3_6.livePause.title")
        #expect(item.summary.key == "whatsNew.3_6.livePause.summary")
        let catalog = try StringCatalog.table("WhatsNew")
        expectTranslatedEverywhere("whatsNew.3_6.livePause.title", in: catalog)
        expectTranslatedEverywhere("whatsNew.3_6.livePause.summary", in: catalog)
    }
}
