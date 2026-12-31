//
//  SearchText.swift
//  Lume
//

import Foundation

/// The one normalisation every name filter and the search word list share.
/// LumeAndroid ports it from `SearchTextTests`, so a change here changes
/// those vectors too.
nonisolated enum SearchText {
    /// Folds case, diacritics and width with no locale (the Turkish İ folds to
    /// `i` on every device), spells out letters that have no decomposition,
    /// drops apostrophes and Arabic harakat/tatweel, and turns every other
    /// character that is not a letter, number or combining mark into a single
    /// space. The result has no leading or trailing space.
    static func fold(_ text: String) -> String {
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        var output = String.UnicodeScalarView()
        var pendingSpace = false

        for scalar in folded.unicodeScalars {
            if isDropped(scalar) { continue }
            let replacement = replacement(for: scalar)
            guard replacement != nil || isWordScalar(scalar) else {
                pendingSpace = true
                continue
            }
            if pendingSpace, !output.isEmpty { output.append(" ") }
            pendingSpace = false
            if let replacement {
                output.append(contentsOf: replacement.unicodeScalars)
            } else {
                output.append(scalar)
            }
        }
        return String(output)
    }

    /// The folded words of a typed query. A whitespace-separated token made
    /// only of single letters with punctuation between them (`S.W.A.T.`)
    /// becomes one word (`swat`), so it finds the title however it is dotted.
    static func queryWords(_ query: String) -> [String] {
        query.split(whereSeparator: \.isWhitespace).flatMap { token -> [String] in
            let words = fold(String(token)).split(separator: " ").map(String.init)
            let isDottedAcronym = words.count > 1 && words.allSatisfy { $0.count == 1 && $0.first?.isLetter == true }
            return isDottedAcronym ? [words.joined()] : words
        }
    }

    /// Whether every word of `queryWords(query)` occurs in `title`, in any
    /// order, as a substring of the folded title or of the folded title
    /// without spaces (`spiderman` finds `Spider-Man`). A query with no words
    /// (empty, or punctuation only) does not filter: it matches every title,
    /// as an empty search field does.
    static func matches(_ title: String, words: [String]) -> Bool {
        guard !words.isEmpty else { return true }
        let folded = fold(title)
        var joined: String?
        for word in words where !folded.contains(word) {
            if joined == nil { joined = folded.replacingOccurrences(of: " ", with: "") }
            guard joined?.contains(word) == true else { return false }
        }
        return true
    }

    /// The items whose `name` `matches` every word of `query`; all of them,
    /// unchanged, for a query with no words.
    static func filter<T>(_ items: [T], query: String, name: (T) -> String) -> [T] {
        let words = queryWords(query)
        guard !words.isEmpty else { return items }
        return items.filter { matches(name($0), words: words) }
    }

    /// How many edits a typo may contain and still correct to `word`: none
    /// under 4 characters, 1 for 4–7, 2 from 8. Words with Chinese, Japanese
    /// or Korean script and words made only of digits get none: one changed
    /// character there is a different word (or year, or channel number).
    static func allowedEdits(for word: String) -> Int {
        let scalars = word.unicodeScalars
        if containsCJK(word) { return 0 }
        if !scalars.isEmpty, scalars.allSatisfy({ $0.properties.numericType != nil }) { return 0 }
        switch word.count {
        case ..<4: return 0
        case 4 ... 7: return 1
        default: return 2
        }
    }

    /// Whether `fold` drops or spells out a character of `text` (an
    /// apostrophe, `ø`, `ß`, Arabic harakat) that `localizedStandardContains`
    /// still compares, so the folded word alone would miss a title spelled
    /// the same way.
    static func hasSpelledOutCharacters(_ text: String) -> Bool {
        text.lowercased()
            .folding(options: [.diacriticInsensitive, .widthInsensitive], locale: nil)
            .unicodeScalars
            .contains { isDropped($0) || replacement(for: $0) != nil }
    }

    /// Whether `word` has a Chinese, Japanese or Korean character.
    static func containsCJK(_ word: String) -> Bool {
        word.unicodeScalars.contains(where: isCJK)
    }
}

private nonisolated extension SearchText {
    static func replacement(for scalar: Unicode.Scalar) -> String? {
        switch scalar.value {
        case 0xF8: "o" // ø
        case 0x142: "l" // ł
        case 0xE6: "ae" // æ
        case 0x153: "oe" // œ
        case 0x111: "d" // đ
        case 0xDF: "ss" // ß
        default: nil
        }
    }

    static func isDropped(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x27, 0x60, 0xB4, 0x2018, 0x2019, 0x2BC: true // apostrophes
        case 0x64B ... 0x652, 0x640: true // Arabic harakat, tatweel
        default: false
        }
    }

    static func isWordScalar(_ scalar: Unicode.Scalar) -> Bool {
        if scalar.isASCII {
            switch scalar.value {
            case 0x30 ... 0x39, 0x41 ... 0x5A, 0x61 ... 0x7A: return true
            default: return false
            }
        }
        switch scalar.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
             .decimalNumber, .letterNumber, .otherNumber,
             .nonspacingMark, .spacingMark, .enclosingMark:
            return true
        default:
            return false
        }
    }

    static func isCJK(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x1100 ... 0x11FF, // Hangul Jamo
             0x2E80 ... 0x2FDF, // CJK and Kangxi radicals
             0x3040 ... 0x30FF, // Hiragana, Katakana
             0x3100 ... 0x31FF, // Bopomofo, Hangul compatibility Jamo, Kanbun, Katakana extensions
             0x3400 ... 0x4DBF, // CJK extension A
             0x4E00 ... 0x9FFF, // CJK unified ideographs
             0xA960 ... 0xA97F, // Hangul Jamo extended A
             0xAC00 ... 0xD7FF, // Hangul syllables, Jamo extended B
             0xF900 ... 0xFAFF, // CJK compatibility ideographs
             0xFF66 ... 0xFFDC, // half-width Katakana and Hangul
             0x20000 ... 0x3FFFF: // CJK extensions B and later
            true
        default:
            false
        }
    }
}
