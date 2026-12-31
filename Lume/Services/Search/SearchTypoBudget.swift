//
//  SearchTypoBudget.swift
//  Lume
//

/// How many typo results a search lists, and how they are shared between
/// the movie, series and live sections.
nonisolated enum SearchTypoBudget {
    /// Typo results across every type.
    static let maxHits = 10

    /// `total` slots dealt one at a time to each list in turn, in list order.
    /// A list with fewer rows than its turns drops out of the rotation, and
    /// the others take its unused share.
    static func shares(_ available: [Int], total: Int = maxHits) -> [Int] {
        var shares = Array(repeating: 0, count: available.count)
        var left = total
        while left > 0 {
            var dealt = false
            for index in available.indices where left > 0 && shares[index] < available[index] {
                shares[index] += 1
                left -= 1
                dealt = true
            }
            guard dealt else { break }
        }
        return shares
    }
}
