//
//  AspectRatioLocalizationTests.swift
//  LumeTests
//
//  Every user-facing string the aspect ratio option added or reuses (the
//  player menu, the tvOS control, the Settings row and its footers) plus its
//  two What's New highlights, asserted present and translated in every
//  shipping locale. Some of them only compile on tvOS, so the catalogs are
//  read directly rather than resolved.
//

import Foundation
@testable import Lume
import Testing

@Suite("Aspect ratio localization")
struct AspectRatioLocalizationTests {
    static let newKeys = [
        "Aspect Ratio",
        "player.aspect.original",
        "Fill",
        "Stretch",
        "16:9",
        "4:3",
        "How the picture fits the screen when the player opens. Off keeps its original shape.",
        "How the picture fits the screen when the player opens. Off keeps its original shape. While watching, pinch out to fill the screen."
    ]

    /// Existing keys the feature reuses.
    static let reusedKeys = [
        "Off"
    ]

    static let whatsNewKeys = [
        "whatsNew.3_8.aspectRatio.title",
        "whatsNew.3_8.aspectRatio.summary",
        "whatsNew.3_8.pinchToFill.title",
        "whatsNew.3_8.pinchToFill.summary"
    ]

    @Test func `every aspect ratio string is translated in every shipping locale`() throws {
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

    @Test func `the forced ratios stay verbatim in every locale`() throws {
        let catalog = try StringCatalog.localizable()
        for key in ["16:9", "4:3"] {
            let values = catalog.localizations(for: key) ?? [:]
            for locale in shippingLocales.subtracting([catalog.sourceLanguage]) {
                #expect(values[locale] == key, "\(key) in \(locale) is \(values[locale] ?? "missing")")
            }
        }
    }

    @Test func `the aspect ratio highlights are in 3.8 and translated everywhere`() throws {
        let release = try #require(WhatsNewCatalog.releases.first { $0.version == AppVersion(3, 8) })
        let aspect = try #require(release.highlights.first { $0.id == "3.8.aspect-ratio" })
        #expect(aspect.symbol == "aspectratio")
        #expect(aspect.platforms == Set(WhatsNewPlatform.allCases))
        #expect(!aspect.isPro)
        #expect(aspect.title.key == "whatsNew.3_8.aspectRatio.title")
        #expect(aspect.summary.key == "whatsNew.3_8.aspectRatio.summary")

        let pinch = try #require(release.highlights.first { $0.id == "3.8.pinch-to-fill" })
        #expect(pinch.symbol == "arrow.up.left.and.arrow.down.right")
        #expect(pinch.platforms == [.iOS, .macOS])
        #expect(!pinch.isPro)
        #expect(pinch.title.key == "whatsNew.3_8.pinchToFill.title")
        #expect(pinch.summary.key == "whatsNew.3_8.pinchToFill.summary")

        let catalog = try StringCatalog.table("WhatsNew")
        for key in Self.whatsNewKeys {
            expectTranslatedEverywhere(key, in: catalog)
        }
    }
}
