//
//  CategoryLanguageLocalizationTests.swift
//  LumeTests
//
//  Every user-facing string "Select by Language" added, asserted present and
//  translated in all shipping locales, with the plural forms each language's
//  grammar asks for. Some of them only compile on tvOS, so the catalog is read
//  directly rather than resolved.
//

import Foundation
@testable import Lume
import Testing

@Suite("Select by Language localization")
struct CategoryLanguageLocalizationTests {
    static let newKeys = [
        "%@ · %@",
        "%lld categories",
        "Apply",
        "Covers the live, movie and series categories of this playlist for the current profile. Parental locks stay as they are.",
        "Hidden after applying.",
        "Hidden after applying. Languages marked as suggested were guessed on this device and may be wrong.",
        "Language selection applied: %lld categories shown, %lld hidden.",
        "Language selection undone.",
        "Languages in This Playlist",
        "Lume couldn't tell the language of any category in this playlist.",
        "Lume couldn't tell the language of these categories. They stay as they are unless you change them.",
        "No Language Found (%lld)",
        "Other Languages (%lld)",
        "Pick the languages you watch. The next step shows which categories will be shown and which hidden before anything changes.",
        "Preview Changes",
        "Reading category names…",
        "Select by Language",
        "Selected Languages (%lld)",
        "Show the live, movie and series categories in the languages you pick and hide the rest.",
        "Shown after applying, including categories you hid before.",
        "Suggested Language",
        "Suggesting languages for the remaining categories…",
        "Undo Language Selection",
        "Will Be Hidden",
        "Will Be Shown"
    ]

    /// Keys whose value carries counts, with how many `%lld` each must keep.
    static let countKeys: [(key: String, count: Int)] = [
        ("Language selection applied: %lld categories shown, %lld hidden.", 2),
        ("No Language Found (%lld)", 1),
        ("Other Languages (%lld)", 1),
        ("Selected Languages (%lld)", 1)
    ]

    /// The CLDR plural categories each shipping language distinguishes for
    /// whole numbers.
    static let pluralCategories: [String: Set<String>] = [
        "ar": ["zero", "one", "two", "few", "many", "other"],
        "de": ["one", "other"],
        "en": ["one", "other"],
        "es": ["one", "many", "other"],
        "fr": ["one", "many", "other"],
        "it": ["one", "many", "other"],
        "ja": ["other"],
        "ko": ["other"],
        "nl": ["one", "other"],
        "pl": ["one", "few", "many", "other"],
        "pt": ["one", "many", "other"],
        "ru": ["one", "few", "many", "other"],
        "tr": ["one", "other"],
        "zh-Hans": ["other"]
    ]

    /// Forms that cover exactly one number, so a translation may spell it out
    /// instead of formatting it.
    static let singleNumberForms: Set<String> = ["zero", "one", "two"]

    @Test func `every Select by Language string is translated in all shipping locales`() throws {
        let catalog = try StringCatalog.localizable()
        for key in Self.newKeys {
            expectTranslatedEverywhere(key, in: catalog)
        }
    }

    @Test func `the plural plan covers every shipping locale`() {
        #expect(Set(Self.pluralCategories.keys) == shippingLocales)
    }

    @Test(arguments: pluralCategories.keys.sorted())
    func `the category count has every plural form the language needs`(language: String) throws {
        let catalog = try StringCatalog.localizable()
        let forms = try #require(
            catalog.pluralForms(for: "%lld categories", in: language),
            "%lld categories has no plural variations in \(language)"
        )
        let required = Self.pluralCategories[language] ?? []
        #expect(Set(forms.keys) == required, "\(language) plural forms \(forms.keys.sorted()) are not \(required.sorted())")
        for (form, value) in forms {
            #expect(!value.isEmpty, "\(language) \(form) is empty")
            if language == "ru" || !Self.singleNumberForms.contains(form) {
                #expect(value.components(separatedBy: "%lld").count == 2, "\(language) \(form) is not one %lld")
            }
        }
    }

    @Test(arguments: countKeys.map(\.key))
    func `every count translation keeps its numbers`(key: String) throws {
        let catalog = try StringCatalog.localizable()
        let expected = try #require(Self.countKeys.first { $0.key == key }).count
        let translations = try #require(catalog.localizations(for: key))
        #expect(Set(translations.keys).isSuperset(of: shippingLocales.subtracting(["en"])))
        for (language, value) in translations {
            #expect(
                value.components(separatedBy: "%lld").count == expected + 1,
                "\(key) does not keep \(expected) %lld in \(language)"
            )
        }
    }
}
