//
//  SearchVocabulary.swift
//  Lume
//

import Foundation

/// The distinct words of the catalog's titles, folded by `SearchText`, with
/// how often each occurs. Search corrects typed words against it, and looks
/// up the spellings a plain `localizedStandardContains` would not find
/// (`Søren`, `Grey’s`, `Spider-Man`, `S.W.A.T.`).
///
/// Words are kept in flat buffers (one UTF-8 blob plus offsets), sorted by
/// their UTF-8 bytes, so a quarter of a million words stay a few megabytes.
nonisolated struct SearchVocabulary: Equatable {
    nonisolated struct RowCounts: Equatable {
        var movies: Int
        var series: Int
        var liveStreams: Int
    }

    let builtAt: Date
    let rowCounts: RowCounts

    let keyBytes: [UInt8]
    /// `wordCount + 1` entries; word `i` is `keyBytes[keyOffsets[i] ..< keyOffsets[i + 1]]`.
    let keyOffsets: [UInt32]
    let occurrenceCounts: [UInt32]
    /// Unicode scalars per word, capped at 255.
    let scalarCounts: [UInt8]
    /// `wordCount + 1` entries into `spellingOffsets`.
    let spellingStarts: [UInt32]
    let spellingBytes: [UInt8]
    let spellingOffsets: [UInt32]

    var wordCount: Int {
        occurrenceCounts.count
    }

    /// How often `word` (folded, no spaces) occurs in the catalog's titles;
    /// 0 when it is not in the list.
    func occurrences(of word: String) -> Int {
        guard let index = index(of: Array(word.utf8)) else { return 0 }
        return Int(occurrenceCounts[index])
    }

    /// Whether some word of the list starts with `prefix` (folded, no
    /// spaces), so a word still being typed is not taken for a typo.
    func hasWord(startingWith prefix: String) -> Bool {
        let bytes = Array(prefix.utf8)
        guard !bytes.isEmpty else { return false }
        let index = lowerBound { compare($0, bytes, prefixOnly: false) < 0 }
        return index < wordCount && compare(index, bytes, prefixOnly: true) == 0
    }

    /// Up to `limit` known words within `SearchText.allowedEdits(for:)` of
    /// `word`, never `word` itself: fewest edits first, then words that start
    /// with the same character, then the most frequent. The wrong character
    /// can be anywhere, the first one included, so every word of the list is
    /// a candidate.
    func corrections(for word: String, limit: Int = 3) -> [String] {
        let allowed = SearchText.allowedEdits(for: word)
        let target = word.unicodeScalars.map(\.value)
        guard allowed > 0, limit > 0, let first = target.first, wordCount > 0 else { return [] }

        var best: [Correction] = []
        let distance = BoundedEditDistance(maxLength: Self.maxDecodedScalars)
        let decoded = UnsafeMutableBufferPointer<UInt32>.allocate(capacity: Self.maxDecodedScalars)
        defer {
            distance.deallocate()
            decoded.deallocate()
        }

        let completed = keyBytes.withUnsafeBufferPointer { keys in
            target.withUnsafeBufferPointer { target in
                for index in 0 ..< wordCount {
                    if index % 4096 == 0, Task.isCancelled { return false }
                    let length = Int(scalarCounts[index])
                    guard length > 0, abs(length - target.count) <= allowed else { continue }
                    let start = Int(keyOffsets[index])
                    let end = Int(keyOffsets[index + 1])
                    let worst = best.count == limit ? best[limit - 1].distance : allowed

                    let found: Int?
                    let sameFirst: Bool
                    if end - start == length {
                        // One byte per scalar: plain ASCII, compared in place.
                        let key = UnsafeBufferPointer(rebasing: keys[start ..< end])
                        found = distance.measure(target, key, limit: worst)
                        sameFirst = UInt32(key[0]) == first
                    } else {
                        guard let count = Self.decode(UnsafeBufferPointer(rebasing: keys[start ..< end]), into: decoded) else { continue }
                        let key = UnsafeBufferPointer(rebasing: decoded[0 ..< count])
                        found = distance.measure(target, key, limit: worst)
                        sameFirst = key.first == first
                    }
                    guard let found, found > 0 else { continue }

                    let candidate = Correction(distance: found, sameFirst: sameFirst, count: occurrenceCounts[index], index: index)
                    let position = best.firstIndex { candidate.precedes($0) } ?? best.endIndex
                    guard position < limit else { continue }
                    best.insert(candidate, at: position)
                    if best.count > limit { best.removeLast() }
                }
                return true
            }
        }
        guard completed else { return [] }
        return best.compactMap { key(at: $0.index) }
    }

    /// The stored spellings of `word` (a folded key of the list) that
    /// `localizedStandardContains(word)` would miss, most frequent first.
    func spellings(of word: String) -> [String] {
        guard let index = index(of: Array(word.utf8)) else { return [] }
        return spellings(at: index).filter { !$0.localizedStandardContains(word) }
    }

    /// Original spellings of words whose folded key contains `word` (a
    /// folded query word) that `localizedStandardContains(word)` would miss,
    /// most frequent word first, at most `limit`.
    func spellings(containing word: String, limit: Int = 32) -> [String] {
        let needle = Array(word.utf8)
        guard !needle.isEmpty, limit > 0 else { return [] }

        var matches: [(count: UInt32, spellings: [String])] = []
        for index in 0 ..< wordCount where spellingStarts[index] < spellingStarts[index + 1] {
            if index % 4096 == 0, Task.isCancelled { return [] }
            guard keyContains(at: index, needle) else { continue }
            let found = spellings(at: index).filter { !$0.localizedStandardContains(word) }
            if !found.isEmpty { matches.append((occurrenceCounts[index], found)) }
        }
        matches.sort { $0.count > $1.count }

        var result: [String] = []
        var seen = Set<String>()
        for match in matches {
            for spelling in match.spellings where seen.insert(spelling).inserted {
                result.append(spelling)
                if result.count == limit { return result }
            }
        }
        return result
    }
}

private nonisolated extension SearchVocabulary {
    func keyRange(at index: Int) -> Range<Int> {
        Int(keyOffsets[index]) ..< Int(keyOffsets[index + 1])
    }

    func key(at index: Int) -> String? {
        String(bytes: keyBytes[keyRange(at: index)], encoding: .utf8)
    }

    func spellings(at index: Int) -> [String] {
        (Int(spellingStarts[index]) ..< Int(spellingStarts[index + 1])).compactMap { spelling in
            let range = Int(spellingOffsets[spelling]) ..< Int(spellingOffsets[spelling + 1])
            return String(bytes: spellingBytes[range], encoding: .utf8)
        }
    }

    /// Longest word, in scalars, a correction considers; `scalarCounts`
    /// stops at 255.
    static let maxDecodedScalars = Int(UInt8.max)

    struct Correction {
        let distance: Int
        let sameFirst: Bool
        let count: UInt32
        let index: Int

        func precedes(_ other: Correction) -> Bool {
            if distance != other.distance { return distance < other.distance }
            if sameFirst != other.sameFirst { return sameFirst }
            return count > other.count
        }
    }

    /// The scalars of UTF-8 `bytes`, or nil when there are more than
    /// `buffer` holds.
    static func decode(_ bytes: UnsafeBufferPointer<UInt8>, into buffer: UnsafeMutableBufferPointer<UInt32>) -> Int? {
        var iterator = bytes.makeIterator()
        var decoder = UTF8()
        var count = 0
        while true {
            let value: UInt32
            switch decoder.decode(&iterator) {
            case let .scalarValue(scalar): value = scalar.value
            case .emptyInput: return count
            case .error: value = 0xFFFD
            }
            guard count < buffer.count else { return nil }
            buffer[count] = value
            count += 1
        }
    }

    /// Lexicographic byte order of word `index` against `target`. With
    /// `prefixOnly`, a word that starts with `target` compares equal.
    func compare(_ index: Int, _ target: [UInt8], prefixOnly: Bool) -> Int {
        let range = keyRange(at: index)
        for offset in 0 ..< min(range.count, target.count) {
            let byte = keyBytes[range.lowerBound + offset]
            if byte != target[offset] { return byte < target[offset] ? -1 : 1 }
        }
        if range.count == target.count || (prefixOnly && range.count > target.count) { return 0 }
        return range.count < target.count ? -1 : 1
    }

    /// The first word index for which `isBefore` is false.
    func lowerBound(_ isBefore: (Int) -> Bool) -> Int {
        var low = 0
        var high = wordCount
        while low < high {
            let middle = (low + high) / 2
            if isBefore(middle) { low = middle + 1 } else { high = middle }
        }
        return low
    }

    func index(of key: [UInt8]) -> Int? {
        let index = lowerBound { compare($0, key, prefixOnly: false) < 0 }
        return index < wordCount && compare(index, key, prefixOnly: false) == 0 ? index : nil
    }

    func keyContains(at index: Int, _ needle: [UInt8]) -> Bool {
        let range = keyRange(at: index)
        guard range.count >= needle.count else { return false }
        for start in range.lowerBound ... (range.upperBound - needle.count) {
            var offset = 0
            while offset < needle.count, keyBytes[start + offset] == needle[offset] {
                offset += 1
            }
            if offset == needle.count { return true }
        }
        return false
    }
}

/// Optimal string alignment distance (insert, delete, substitute and
/// swapping two adjacent characters each cost 1), or nil once it is certain
/// to exceed `limit`. Rows are allocated once for the word list's scan and
/// only the cells within `limit` of the diagonal computed, since the others
/// are already over it.
nonisolated struct BoundedEditDistance {
    private let rows: UnsafeMutableBufferPointer<Int>
    private let width: Int

    init(maxLength: Int) {
        width = maxLength + 1
        rows = .allocate(capacity: 3 * width)
    }

    func deallocate() {
        rows.deallocate()
    }

    func measure(
        _ lhs: UnsafeBufferPointer<UInt32>, _ rhs: UnsafeBufferPointer<some FixedWidthInteger>, limit: Int
    ) -> Int? {
        let lhsCount = lhs.count
        let rhsCount = rhs.count
        guard limit >= 0, abs(lhsCount - rhsCount) <= limit, rhsCount < width, let base = rows.baseAddress else { return nil }
        if lhsCount == 0 || rhsCount == 0 { return max(lhsCount, rhsCount) }

        let over = limit + 1
        var older = base
        var previous = base + width
        var current = base + 2 * width
        for column in 0 ... rhsCount {
            previous[column] = column <= limit ? column : over
        }
        for row in 1 ... lhsCount {
            let low = max(1, row - limit)
            let high = min(rhsCount, row + limit)
            current[0] = row <= limit ? row : over
            if low > 1 { current[low - 1] = over }
            var rowMinimum = current[0]
            let character = lhs[row - 1]
            for column in low ... high {
                let other = UInt32(truncatingIfNeeded: rhs[column - 1])
                var value = min(previous[column - 1] + (character == other ? 0 : 1), min(previous[column], current[column - 1]) + 1)
                if row > 1, column > 1, character == UInt32(truncatingIfNeeded: rhs[column - 2]), lhs[row - 2] == other {
                    value = min(value, older[column - 2] + 1)
                }
                current[column] = value
                rowMinimum = min(rowMinimum, value)
            }
            if high < rhsCount { current[high + 1] = over }
            if rowMinimum > limit { return nil }
            (older, previous, current) = (previous, current, older)
        }
        let distance = previous[rhsCount]
        return distance <= limit ? distance : nil
    }
}
