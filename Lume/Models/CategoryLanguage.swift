//
//  CategoryLanguage.swift
//  Lume
//
//  The languages a provider's category name stands for ("DE • Sport",
//  "CH • SRF • RSI", "Filme Deutsch", "🇦🇹 Kids"), as bare ISO 639-1 codes.
//  Deterministic, so every device reads a catalogue the same way.
//

import Foundation

nonisolated enum CategoryLanguage {
    /// Bare ISO 639-1 codes (`de`) for a category name, empty when none is
    /// recognisable. The first rule that yields a language decides: flag
    /// emoji, then tags leading the name, then tags elsewhere, then spelled-out
    /// languages, then spelled-out countries.
    static func codes(in name: String) -> Set<String> {
        let text = name.precomposedStringWithCompatibilityMapping

        let flagged = flagLanguages(in: text)
        if !flagged.isEmpty { return flagged }

        let parts = segments(of: text)
        let groups = parts.map(tagGroup(in:))
        let leading = groups.prefix { $0 != nil }.compactMap(\.self)
        let leadingCodes = languages(forTagGroups: leading)
        if !leadingCodes.isEmpty { return leadingCodes }

        let tagged = languages(forTagGroups: groups.dropFirst(leading.count).compactMap(\.self))
        if !tagged.isEmpty { return tagged }

        let partWords = parts.map(words(of:))
        let named = Set(partWords.joined().filter { $0.count >= 4 }.compactMap(TrackLanguageMatcher.normalize))
            .intersection(providerLanguages)
        if !named.isEmpty { return named }

        return countryLanguages(in: partWords)
    }

    /// Languages providers really ship. A code outside this list is a
    /// broadcaster or league abbreviation that happens to be an ISO code
    /// ("BT", "SRF"), never a reason to hide a category.
    static let providerLanguages: Set<String> = Set(PreferredLanguageCatalog.shortlistCodes).union([
        "ku", "az", "hy", "ka", "mk", "bs", "sl", "lt", "lv", "mt", "ne", "si", "so", "ps", "lb", "gl", "cy", "mn"
    ])
}

private nonisolated extension CategoryLanguage {
    /// Regions whose flag, name or tag stands for more than the one language
    /// `Locale`'s likely subtags give them.
    static let multilingualRegions: [String: Set<String>] = [
        "CH": ["de", "fr", "it"], "BE": ["nl", "fr"], "CA": ["en", "fr"]
    ]

    /// Country tags that read differently in a category name than as a
    /// language code ("CA" is Canada, not Catalan; "AR" is Arabic, not
    /// Argentina). Tags `VariantTags.providerTags` already maps fall through
    /// to it.
    static let countryTags: [String: Set<String>] = {
        var tags = multilingualRegions
        tags.merge(["SI": ["sl"], "EE": ["et"], "BA": ["bs"], "AM": ["hy"], "GE": ["ka"], "MY": ["ms"]]) { $1 }
        for tag in ["AU", "NZ", "IE"] {
            tags[tag] = ["en"]
        }
        for tag in ["MX", "CO", "CL", "PE"] {
            tags[tag] = ["es"]
        }
        for tag in ["AR", "EG", "MA", "DZ", "TN", "SA", "AE", "QA", "KW", "IQ", "SY", "JO", "LY", "OM", "BH", "YE"] {
            tags[tag] = ["ar"]
        }
        return tags
    }()

    static let exYugoslavTag = "EX-YU"
    static let exYugoslavLanguages: Set<String> = ["sr", "hr", "bs"]

    /// Catalogue tags beyond `VariantTags.nonLanguageTags` that are no
    /// language ("MIX" is Mixtec, "EU" Basque).
    static let nonLanguageTags: Set<String> = [
        "MIX", "RAW", "PPV", "VIP", "XXX", "EU", "ALL", "INT", "OTT", "SDR", "HQ", "LQ"
    ]

    /// Country names that are also a common word, first name or language.
    static let ambiguousCountryNames: Set<String> = [
        "chad", "jordan", "georgia", "jersey", "guinea", "india", "niger", "kenya"
    ]

    /// English names providers use that `Locale` no longer gives ("Türkiye",
    /// "China mainland").
    static let commonCountryNames: [String: Set<String>] = [
        "turkey": ["tr"], "china": ["zh"]
    ]

    static let separators: Set<Character> = [
        "|", "•", ":", "/", "\\", "[", "]", "(", ")", "{", "}", "·", "¦", "‖",
        "«", "»", "【", "】", "★", "☆", "►", "▶", "◆", "♦", "●", "▪"
    ]

    // MARK: - Segments

    static func segments(of text: String) -> [String] {
        var spaced = text
        for dash in [" - ", " – ", " — "] {
            spaced = spaced.replacing(dash, with: "|")
        }
        return spaced.split(whereSeparator: isSeparator)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    static func isSeparator(_ character: Character) -> Bool {
        if separators.contains(character) { return true }
        return character.unicodeScalars.contains { scalar in
            (0x2500 ... 0x257F).contains(scalar.value) || regionLetter(scalar) != nil || scalar.value == blackFlag
        }
    }

    static func words(of segment: String) -> [String] {
        segment.lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init)
    }

    // MARK: - Tags

    /// The tags of a segment made only of all-caps 2-3 letter tags ("DE",
    /// "DE-AT-CH", "EX-YU"), or `nil` when the segment is anything else.
    static func tagGroup(in segment: String) -> [String]? {
        let tags = segment.split(whereSeparator: { $0 == " " || $0 == "-" || $0 == "+" })
        if tags.joined() == "EXYU" { return [exYugoslavTag] }
        guard !tags.isEmpty, tags.allSatisfy(isTag) else { return nil }
        return tags.map(String.init)
    }

    static func isTag(_ text: Substring) -> Bool {
        (2 ... 3).contains(text.count) && text.allSatisfy { $0.isASCII && $0.isUppercase }
    }

    static func languages(forTagGroups groups: [[String]]) -> Set<String> {
        groups.joined().reduce(into: Set<String>()) { $0.formUnion(languages(forTag: $1)) }
    }

    static func languages(forTag tag: String) -> Set<String> {
        if tag == exYugoslavTag { return exYugoslavLanguages }
        if let codes = countryTags[tag] { return codes }
        guard !nonLanguageTags.contains(tag),
              let code = VariantTags.languageCode(forTag: tag),
              providerLanguages.contains(code)
        else { return [] }
        return [code]
    }

    // MARK: - Flags and countries

    static let blackFlag: UInt32 = 0x1F3F4

    static func regionLetter(_ scalar: Unicode.Scalar) -> Character? {
        guard (0x1F1E6 ... 0x1F1FF).contains(scalar.value),
              let letter = Unicode.Scalar(scalar.value - 0x1F1E6 + 0x41)
        else { return nil }
        return Character(letter)
    }

    /// Region flags ("🇩🇪") and the England, Scotland and Wales tag flags.
    static func flagLanguages(in text: String) -> Set<String> {
        var codes = Set<String>()
        for character in text {
            let scalars = Array(character.unicodeScalars)
            let letters = scalars.compactMap(regionLetter)
            if letters.count == 2 {
                codes.formUnion(regionLanguages(String(letters)))
            } else if scalars.first?.value == blackFlag {
                let subdivision = scalars.dropFirst().compactMap { scalar in
                    (0xE0061 ... 0xE007A).contains(scalar.value) ? Unicode.Scalar(scalar.value - 0xE0000) : nil
                }
                if String(String.UnicodeScalarView(subdivision)).hasPrefix("gb") {
                    codes.insert("en")
                }
            }
        }
        return codes
    }

    static func regionLanguages(_ region: String) -> Set<String> {
        if let codes = multilingualRegions[region] { return codes }
        guard Locale.Region(region).isISORegion,
              let code = likelyLanguage(ofRegion: region),
              providerLanguages.contains(code)
        else { return [] }
        return [code]
    }

    static func likelyLanguage(ofRegion region: String) -> String? {
        let maximal = Locale.Language(identifier: "und-\(region)").maximalIdentifier
        return Locale.Language(identifier: maximal).languageCode?.identifier
    }

    static func countryLanguages(in segmentWords: [[String]]) -> Set<String> {
        var codes = Set<String>()
        for words in segmentWords {
            for start in words.indices {
                for end in start + 1 ... min(start + maxCountryNameWords, words.count) {
                    if let found = countryNames[words[start ..< end].joined(separator: " ")] {
                        codes.formUnion(found)
                    }
                }
            }
        }
        return codes
    }

    static let maxCountryNameWords = 4

    /// Lowercased country names in English, the device language and the
    /// country's own language → the languages they stand for.
    static let countryNames: [String: Set<String>] = {
        let locales = [Locale(identifier: "en"), Locale.current]
        var index: [String: Set<String>] = [:]
        for region in Locale.Region.isoRegions {
            let identifier = region.identifier
            guard identifier.count == 2, identifier.allSatisfy(\.isLetter) else { continue }
            let codes = regionLanguages(identifier)
            guard !codes.isEmpty else { continue }
            var names = locales.compactMap { $0.localizedString(forRegionCode: identifier) }
            if let own = likelyLanguage(ofRegion: identifier),
               let name = Locale(identifier: own).localizedString(forRegionCode: identifier)
            {
                names.append(name)
            }
            for name in names {
                let nameWords = words(of: name)
                guard nameWords.joined().count >= 4 else { continue }
                let key = nameWords.joined(separator: " ")
                guard !ambiguousCountryNames.contains(key) else { continue }
                index[key, default: []].formUnion(codes)
            }
        }
        for (name, codes) in commonCountryNames {
            index[name, default: []].formUnion(codes.intersection(providerLanguages))
        }
        return index
    }()
}
