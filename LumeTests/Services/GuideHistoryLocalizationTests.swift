//
//  GuideHistoryLocalizationTests.swift
//  LumeTests
//
//  The Settings › TV Guide › Guide History picker, its choices and footer,
//  plus the guide's day label and the VoiceOver strings for programmes that
//  did not start today, asserted present and translated in every shipping
//  locale. The catalog is
//  read directly: an English key resolves to itself whether or not it is
//  catalogued.
//

import Foundation
@testable import Lume
import Testing

@Suite("Guide history localization")
struct GuideHistoryLocalizationTests {
    static let settingsKeys = [
        "Guide History",
        "12 Hours",
        "1 Day",
        "2 Days",
        "3 Days",
        "How far back the TV guide shows programmes on channels with catch-up. Your provider decides how much can actually be replayed."
    ]

    static let guideDayKeys = [
        "Today · %@",
        "Tomorrow · %@",
        "Yesterday · %@",
        "%@ to %@ on %@, %@",
        "%@, %@, %@"
    ]

    @Test func `every guide history setting string is translated in every shipping locale`() throws {
        let catalog = try StringCatalog.localizable()
        for key in Self.settingsKeys {
            expectTranslatedEverywhere(key, in: catalog)
        }
    }

    @Test func `every guide day and past programme string is translated in every shipping locale`() throws {
        let catalog = try StringCatalog.localizable()
        for key in Self.guideDayKeys {
            expectTranslatedEverywhere(key, in: catalog)
        }
    }

    @Test func `every guide day label carries its date in every shipping locale`() throws {
        let catalog = try StringCatalog.localizable()
        for key in ["Today · %@", "Tomorrow · %@", "Yesterday · %@"] {
            var values = catalog.localizations(for: key) ?? [:]
            values[catalog.sourceLanguage] = catalog.sourceValue(for: key)
            for locale in shippingLocales {
                #expect(values[locale]?.contains("%@") == true, "\(key) in \(locale) lost its date placeholder")
            }
        }
    }

    @Test func `every guide history choice has a catalogued title`() {
        let keys = GuideHistoryWindow.allCases.map(\.displayName.key)
        #expect(Set(keys).isSubset(of: Set(Self.settingsKeys)))
    }
}
