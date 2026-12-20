//
//  ContentSyncManager+FrozenRows.swift
//  Lume
//
//  Rows filed under a skipped category are frozen: the sweeps keep them
//  whatever the payload says, and the coverage gate counts neither them nor
//  the payload rows that point at them, so a shrinking payload can never push
//  the gate's bounded tolerance into deleting them.
//

import Foundation
import SwiftData

extension ContentSyncManager {
    /// A sweep's keep test for rows in `categoryIDs`; nil when none are skipped.
    static func keepRows<Row: FrozenCategoryRow>(in categoryIDs: Set<String>) -> ((Row) -> Bool)? {
        guard !categoryIDs.isEmpty else { return nil }
        return { row in row.categoryId.map(categoryIDs.contains) ?? false }
    }

    func frozenMovieCount(_ categoryIDs: Set<String>) -> Int {
        frozenCount(categoryIDs) { categoryId in #Predicate<Movie> { $0.categoryId == categoryId } }
    }

    func frozenSeriesCount(_ categoryIDs: Set<String>) -> Int {
        frozenCount(categoryIDs) { categoryId in #Predicate<Series> { $0.categoryId == categoryId } }
    }

    func frozenLiveCount(_ categoryIDs: Set<String>) -> Int {
        frozenCount(categoryIDs) { categoryId in #Predicate<LiveStream> { $0.categoryId == categoryId } }
    }

    /// One count per category: an optional key path inside an `IN` predicate
    /// breaks SwiftData's SQL generation.
    private func frozenCount(
        _ categoryIDs: Set<String>,
        filedUnder predicate: (String) -> Predicate<some PersistentModel>
    ) -> Int {
        let context = ModelContext(modelContainer)
        return categoryIDs.reduce(0) { total, categoryId in
            total + ((try? context.fetchCount(FetchDescriptor(predicate: predicate(categoryId)))) ?? 0)
        }
    }

    /// The ids of the series filed under `categoryIDs`.
    func frozenSeriesIDs(_ categoryIDs: Set<String>) -> Set<String> {
        guard !categoryIDs.isEmpty else { return [] }
        let context = ModelContext(modelContainer)
        var ids = Set<String>()
        for categoryId in categoryIDs {
            let rows = (try? context.fetch(FetchDescriptor<Series>(predicate: #Predicate { $0.categoryId == categoryId }))) ?? []
            ids.formUnion(rows.map(\.id))
        }
        return ids
    }

    /// The episodes of the series filed under `categoryIDs`.
    func frozenEpisodeCount(_ categoryIDs: Set<String>) -> Int {
        frozenCount(categoryIDs) { categoryId in #Predicate<Episode> { $0.series?.categoryId == categoryId } }
    }
}

/// Notes which rows a bulk Xtream payload named, and which of them sit in a
/// skipped category and so are left as stored.
nonisolated struct XtreamSeenRows {
    let skip: SyncSkipSet
    private let skippedProviderIDs: Set<String>
    private(set) var ids: Set<String>
    private(set) var skippedCount = 0

    init(capacity: Int, skip: SyncSkipSet, categoryPrefix: String) {
        self.skip = skip
        skippedProviderIDs = Set(skip.categoryIDs.lazy.filter { $0.hasPrefix(categoryPrefix) }.map { String($0.dropFirst(categoryPrefix.count)) })
        ids = Set(minimumCapacity: capacity)
    }

    /// Records `id` as seen. False for a row in a skipped category: the import
    /// must not write it.
    mutating func admit(_ id: String, categoryId: String?) -> Bool {
        let isNew = ids.insert(id).inserted
        guard let categoryId, skippedProviderIDs.contains(categoryId) else { return true }
        // Providers repeat stream ids; counting a repeat would take it off the
        // gate's seen count twice.
        if isNew { skippedCount += 1 }
        return false
    }

    func frozen(_ type: CategoryType, playlistId: UUID) -> FrozenRows {
        FrozenRows(categoryIDs: skip.categoryIDs(of: type, playlistId: playlistId), seenCount: skippedCount)
    }
}

/// The rows of skipped categories a sweep must leave alone, and the payload's
/// rows that pointed at them, which the coverage gate leaves out: counted for
/// a bulk Xtream payload, hashed for an m3u file.
nonisolated struct FrozenRows {
    var categoryIDs: Set<String> = []
    var seenCount = 0
    var hashes: Set<UInt64> = []

    static let none = FrozenRows()
}

/// A catalog row filed under one category.
protocol FrozenCategoryRow {
    var categoryId: String? { get }
}

extension Movie: FrozenCategoryRow {}
extension Series: FrozenCategoryRow {}
extension LiveStream: FrozenCategoryRow {}
