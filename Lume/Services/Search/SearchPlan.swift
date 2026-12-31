//
//  SearchPlan.swift
//  Lume
//

import Foundation

/// The fetches one typed query turns into. Each pass is a handful of needles
/// that a name must all contain (`localizedStandardContains`, in any order);
/// the caller runs the exact passes, and the typo passes only when the exact
/// ones found too little.
///
/// `localizedStandardContains` ignores case, diacritics and width but not the
/// letters and apostrophes `SearchText` spells out or drops, so the passes
/// after the first spell a word the way titles do: as it was typed, then as
/// the word list (`SearchVocabulary`) saw it in titles. Typo passes do the
/// same for a corrected word.
nonisolated struct SearchPlan: Equatable {
    nonisolated struct Pass: Hashable {
        /// 1 to `SearchPlan.maxNeedles` strings, longest query word first.
        let needles: [String]
        /// Every folded word the pass stands for, typos corrected, for
        /// `SearchText.matches(_:words:)` on the rows it found when
        /// `checksWords` is set. Empty for a query with no words.
        let words: [String]
    }

    /// A predicate takes at most this many needles: each one is a full scan
    /// of the name column, and `#Predicate` cannot loop over more.
    static let maxNeedles = 4
    static let maxExactPasses = 4
    static let maxTypoPasses = 4

    /// The query's distinct folded words, in typed order.
    let words: [String]
    let exactPasses: [Pass]
    let typoPasses: [Pass]

    /// Whether the query has more words than a pass can carry, so the rows
    /// a pass found still have to be checked against `Pass.words`.
    var checksWords: Bool {
        words.count > Self.maxNeedles
    }

    /// Without a vocabulary (not built yet, or purged) the plan has only the
    /// folded and typed passes.
    init(query: String, vocabulary: SearchVocabulary?) {
        let terms = Self.terms(in: query)
        words = terms.map(\.word)
        guard !terms.isEmpty else {
            let raw = query.trimmingCharacters(in: .whitespacesAndNewlines)
            exactPasses = raw.isEmpty ? [] : [Pass(needles: [raw], words: [])]
            typoPasses = []
            return
        }
        let selected = Self.selected(terms)
        exactPasses = Self.exactPasses(selected: selected, words: words, vocabulary: vocabulary)
        typoPasses = vocabulary.map { Self.typoPasses(terms: terms, selected: selected, vocabulary: $0) } ?? []
    }
}

private nonisolated extension SearchPlan {
    /// A folded query word and, when `SearchText` changed more than case and
    /// diacritics in it, the whitespace-separated piece it was typed in.
    struct Term {
        let word: String
        let typed: String?
    }

    /// A correction as a pass searches for it: `needle` is the folded key or
    /// a spelling of it from titles, `word` always the folded key.
    struct TypoOption {
        let needle: String
        let word: String
    }

    /// Ordered, capped passes, each needle list kept once.
    struct PassList {
        let limit: Int
        private(set) var passes: [Pass] = []
        private var seen = Set<[String]>()

        init(limit: Int) {
            self.limit = limit
        }

        var isFull: Bool {
            passes.count >= limit
        }

        mutating func add(needles: [String], words: [String]) {
            guard !isFull else { return }
            var unique = Set<String>()
            let needles = needles.filter { !$0.isEmpty && unique.insert($0).inserted }
            guard !needles.isEmpty, seen.insert(needles).inserted else { return }
            passes.append(Pass(needles: needles, words: words))
        }
    }

    static func terms(in query: String) -> [Term] {
        var seen = Set<String>()
        var terms: [Term] = []
        for token in query.split(whereSeparator: \.isWhitespace) {
            let token = String(token)
            let words = SearchText.queryWords(token)
            let isDottedAcronym = words.count == 1 && SearchText.fold(token).contains(" ")
            let spelling = token.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
            let typed = (isDottedAcronym || SearchText.hasSpelledOutCharacters(token)) && !spelling.isEmpty ? spelling : nil
            for word in words where seen.insert(word).inserted {
                terms.append(Term(word: word, typed: typed))
            }
        }
        return terms
    }

    /// The longest words, longest first: the longer a needle, the fewer rows
    /// it lets through.
    static func selected(_ terms: [Term]) -> [Term] {
        terms.enumerated()
            .sorted { $0.element.word.count != $1.element.word.count
                ? $0.element.word.count > $1.element.word.count
                : $0.offset < $1.offset
            }
            .prefix(maxNeedles)
            .map(\.element)
    }

    /// Folded words; then as typed; then, from the word list, every word
    /// spelled as in titles when two or more have such spellings; then one
    /// word at a time, its most frequent spellings first.
    static func exactPasses(selected: [Term], words: [String], vocabulary: SearchVocabulary?) -> [Pass] {
        var list = PassList(limit: maxExactPasses)
        let folded = selected.map(\.word)
        list.add(needles: folded, words: words)
        list.add(needles: selected.map { $0.typed ?? $0.word }, words: words)
        guard let vocabulary, !list.isFull else { return list.passes }

        let spellings = selected.map { term in
            vocabulary.spellings(containing: term.word, limit: maxExactPasses).filter { $0 != term.typed }
        }
        if spellings.count(where: { !$0.isEmpty }) > 1 {
            list.add(needles: zip(folded, spellings).map { $1.first ?? $0 }, words: words)
        }
        for rank in 0 ..< maxExactPasses {
            for (index, alternatives) in spellings.enumerated() where rank < alternatives.count {
                var needles = folded
                needles[index] = alternatives[rank]
                list.add(needles: needles, words: words)
            }
        }
        return list.passes
    }

    /// Words the list has neither as a word nor as the start of one are
    /// corrected; the rest stay as typed. A correction is tried as its folded
    /// key, then as the top spelling the list saw for it in titles when the
    /// key alone would miss that spelling (`spiderman` for `Spider-Man`,
    /// `soren` for `Søren`). First every such word at its best correction;
    /// then, when two or more have one, every word at that correction's
    /// spelling; then one word at a time at its next option.
    static func typoPasses(terms: [Term], selected: [Term], vocabulary: SearchVocabulary) -> [Pass] {
        let options: [String: [TypoOption]] = Dictionary(uniqueKeysWithValues: terms.map { term in
            let word = term.word
            let isKnown = vocabulary.occurrences(of: word) > 0 || vocabulary.hasWord(startingWith: word)
            guard !isKnown else { return (word, []) }
            let options = vocabulary.corrections(for: word).flatMap { correction in
                [TypoOption(needle: correction, word: correction)]
                    + vocabulary.spellings(of: correction).prefix(1).map { TypoOption(needle: $0, word: correction) }
            }
            return (word, options)
        })
        let correctable = terms.map(\.word).filter { options[$0]?.isEmpty == false }
        guard !correctable.isEmpty else { return [] }

        func option(_ word: String, at rank: Int) -> TypoOption? {
            let wordOptions = options[word] ?? []
            return rank < wordOptions.count ? wordOptions[rank] : nil
        }
        var list = PassList(limit: maxTypoPasses)
        func add(rank: (String) -> Int) {
            list.add(
                needles: selected.map { option($0.word, at: rank($0.word))?.needle ?? $0.word },
                words: terms.map { option($0.word, at: rank($0.word))?.word ?? $0.word }
            )
        }
        add { _ in 0 }
        let spelled = correctable.filter { word in
            guard let options = options[word], options.count > 1 else { return false }
            return options[1].word == options[0].word
        }
        if spelled.count > 1 {
            add { spelled.contains($0) ? 1 : 0 }
        }
        let depth = correctable.map { options[$0]?.count ?? 0 }.max() ?? 1
        for rank in 1 ..< depth {
            for word in correctable where rank < options[word]?.count ?? 0 {
                add { $0 == word ? rank : 0 }
            }
        }
        return list.passes
    }
}
