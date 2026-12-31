//
//  CarPlayLocalizationTests.swift
//  LumeTests
//
//  Every user-facing string the CarPlay feature added, asserted present and
//  translated in all shipping locales. They only compile on iOS 27 and show
//  only in the car, so the catalog is read directly rather than resolved.
//

import Foundation
@testable import Lume
import Testing

@Suite("CarPlay localization")
struct CarPlayLocalizationTests {
    static let newKeys = [
        "Channels you watch appear here.",
        "Favorite channels appear here.",
        "Live channel categories appear here.",
        "Movies and episodes you start appear here.",
        "No Categories",
        "No Favorites",
        "No Recent Channels",
        "Nothing to Continue",
        "This can't be played right now.",
        "This category has no channels to show.",
        "This is no longer available."
    ]

    /// Existing keys CarPlay reuses; their values must stay what the rest of
    /// the app shows.
    static let reusedKeys = [
        "Categories",
        "Continue Watching",
        "Favorites",
        "No Channels",
        "OK",
        "Recent",
        "S%lld E%lld · %@"
    ]

    @Test func `every CarPlay string is translated in all locales`() throws {
        let catalog = try StringCatalog.localizable()
        for key in Self.newKeys + Self.reusedKeys {
            expectTranslatedEverywhere(key, in: catalog)
        }
    }

    @Test func `no CarPlay string sends the driver to the phone`() throws {
        let catalog = try StringCatalog.localizable()
        for key in Self.newKeys {
            let english = catalog.sourceValue(for: key).lowercased()
            #expect(!english.contains("iphone"), "\(key) mentions the iPhone")
            #expect(!english.contains("phone"), "\(key) mentions the phone")
            #expect(!english.contains("open lume"), "\(key) tells the driver to open the app")
        }
    }
}
