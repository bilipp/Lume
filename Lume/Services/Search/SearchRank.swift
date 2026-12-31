//
//  SearchRank.swift
//  Lume
//

import Foundation

/// How well a title matches the typed words, compared on `SearchText.fold`
/// text so accents and punctuation never change a row's tier. Lower sorts
/// first.
nonisolated enum SearchRank: Int, Comparable {
    /// The whole title is the query (`dr house` for `Dr. House`).
    case exactTitle
    /// The title starts with the query.
    case titlePrefix
    /// Every query word starts a word of the title, in any order.
    case wordPrefix
    /// Anything else the search found, typo matches included.
    case substring

    static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    /// `words` are `SearchText.queryWords`. Titles that differ only in spaces
    /// (`Spider-Man`, `spiderman`) count as the same title.
    init(title: String, words: [String]) {
        guard !words.isEmpty else {
            self = .substring
            return
        }
        let folded = SearchText.fold(title)
        let query = words.joined(separator: " ")
        let compactTitle = folded.replacingOccurrences(of: " ", with: "")
        let compactQuery = words.joined()
        if folded == query || compactTitle == compactQuery {
            self = .exactTitle
        } else if folded.hasPrefix(query) || compactTitle.hasPrefix(compactQuery) {
            self = .titlePrefix
        } else {
            let titleWords = folded.split(separator: " ")
            let allStartWords = words.allSatisfy { word in titleWords.contains { $0.hasPrefix(word) } }
            self = allStartWords ? .wordPrefix : .substring
        }
    }

    /// `rows` by rank, ties by `localizedStandardCompare` of the name (what
    /// `SortDescriptor(\.name)` uses). Each row is ranked once.
    static func ordered<Row>(_ rows: [Row], words: [String], name: (Row) -> String) -> [Row] {
        rows
            .map { row in
                let title = name(row)
                return (row: row, title: title, rank: SearchRank(title: title, words: words))
            }
            .sorted { lhs, rhs in
                if lhs.rank != rhs.rank { return lhs.rank < rhs.rank }
                return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
            }
            .map(\.row)
    }
}
