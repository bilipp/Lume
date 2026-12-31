//
//  SearchVocabulary+Builder.swift
//  Lume
//

import Foundation

nonisolated extension SearchVocabulary {
    /// The most distinct words a list keeps. Past it the rarest go first:
    /// 1.5M synthetic titles gave 234k words, about 2.2 MB of keys.
    static let maxWords = 250_000
    /// Longer whitespace-separated pieces are codes, URLs or glued text.
    static let maxTokenLength = 40
    static let maxSpellingsPerWord = 4

    static func build(
        names: some Sequence<String>,
        rowCounts: RowCounts,
        builtAt: Date,
        maxWords: Int = maxWords
    ) -> SearchVocabulary {
        var builder = Builder(maxWords: maxWords)
        for name in names {
            builder.add(name)
        }
        return builder.build(rowCounts: rowCounts, builtAt: builtAt)
    }

    /// Collects words name by name, so a caller can feed it from paged reads.
    nonisolated struct Builder {
        private let maxWords: Int
        private var entries: [String: VocabularyEntry] = [:]

        init(maxWords: Int = SearchVocabulary.maxWords) {
            self.maxWords = max(1, maxWords)
        }

        /// Each whitespace-separated piece of `name` counts once as a word
        /// (folded, spaces removed: `Spider-Man` is `spiderman`), and each of
        /// its folded parts of 4 or more characters counts as a word of its
        /// own (`spider`). Pieces with no letters, longer than
        /// `maxTokenLength`, or with Chinese, Japanese or Korean characters
        /// are skipped.
        mutating func add(_ name: String) {
            for token in name.split(whereSeparator: \.isWhitespace) where token.count <= SearchVocabulary.maxTokenLength {
                let spelling = token.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
                let folded = SearchText.fold(spelling)
                guard folded.unicodeScalars.contains(where: \.properties.isAlphabetic),
                      !SearchText.containsCJK(folded)
                else { continue }

                let parts = folded.split(separator: " ")
                let key = parts.joined()
                record(key, spelling: Self.needsSpelling(spelling, key: key) ? spelling : nil)
                guard parts.count > 1 else { continue }
                for part in parts where part.count >= 4 && part.unicodeScalars.contains(where: \.properties.isAlphabetic) {
                    record(String(part), spelling: nil)
                }
            }
            if entries.count > max(maxWords * 4, 1_000_000) { prune(to: maxWords * 2) }
        }

        func build(rowCounts: RowCounts, builtAt: Date) -> SearchVocabulary {
            let kept = entries
                .sorted { $0.value.count != $1.value.count ? $0.value.count > $1.value.count : $0.key < $1.key }
                .prefix(maxWords)
                .map { (bytes: Array($0.key.utf8), key: $0.key, entry: $0.value) }
                .sorted { $0.bytes.lexicographicallyPrecedes($1.bytes) }

            var keyBytes: [UInt8] = []
            var keyOffsets: [UInt32] = [0]
            var counts: [UInt32] = []
            var scalarCounts: [UInt8] = []
            var spellingStarts: [UInt32] = [0]
            var spellingBytes: [UInt8] = []
            var spellingOffsets: [UInt32] = [0]
            keyOffsets.reserveCapacity(kept.count + 1)
            counts.reserveCapacity(kept.count)
            scalarCounts.reserveCapacity(kept.count)
            spellingStarts.reserveCapacity(kept.count + 1)

            for word in kept {
                keyBytes.append(contentsOf: word.bytes)
                keyOffsets.append(UInt32(keyBytes.count))
                counts.append(UInt32(clamping: word.entry.count))
                scalarCounts.append(UInt8(clamping: word.key.unicodeScalars.count))
                let spellings = (word.entry.spellings ?? [:])
                    .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
                    .prefix(SearchVocabulary.maxSpellingsPerWord)
                for spelling in spellings {
                    spellingBytes.append(contentsOf: spelling.key.utf8)
                    spellingOffsets.append(UInt32(spellingBytes.count))
                }
                spellingStarts.append(UInt32(spellingOffsets.count - 1))
            }

            return SearchVocabulary(
                builtAt: builtAt,
                rowCounts: rowCounts,
                keyBytes: keyBytes,
                keyOffsets: keyOffsets,
                occurrenceCounts: counts,
                scalarCounts: scalarCounts,
                spellingStarts: spellingStarts,
                spellingBytes: spellingBytes,
                spellingOffsets: spellingOffsets
            )
        }

        private mutating func record(_ key: String, spelling: String?) {
            guard !key.isEmpty else { return }
            var entry = entries.removeValue(forKey: key) ?? VocabularyEntry()
            entry.count += 1
            if let spelling {
                var spellings = entry.spellings ?? [:]
                // Case variants find the same titles, so one of them is enough.
                let known = spellings.keys.first { $0.caseInsensitiveCompare(spelling) == .orderedSame }
                spellings[known ?? spelling, default: 0] += 1
                entry.spellings = spellings
            }
            entries[key] = entry
        }

        /// Keeps the working set bounded on huge catalogs by dropping the
        /// words seen least so far, which can undercount a word that turns
        /// up again later.
        private mutating func prune(to target: Int) {
            var threshold = 1
            while entries.count > target {
                entries = entries.filter { $0.value.count > threshold }
                threshold += 1
            }
        }

        /// Whether a title holding `spelling` would be missed by a
        /// `localizedStandardContains(key)` search.
        private static func needsSpelling(_ spelling: String, key: String) -> Bool {
            let isPlainASCII = spelling.utf8.allSatisfy { byte in
                (0x30 ... 0x39).contains(byte) || (0x61 ... 0x7A).contains(byte | 0x20)
            }
            if isPlainASCII { return false }
            let plain = spelling.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            if plain == key { return false }
            return !spelling.localizedStandardContains(key)
        }
    }
}

private nonisolated struct VocabularyEntry {
    var count = 0
    var spellings: [String: Int]?
}
