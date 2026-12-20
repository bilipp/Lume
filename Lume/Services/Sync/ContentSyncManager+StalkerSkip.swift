//
//  ContentSyncManager+StalkerSkip.swift
//  Lume
//
//  What the Stalker full-catalog walk leaves out for a skip set: the hidden
//  categories it does not request, and the items in them it does not write.
//

import Foundation

extension ContentSyncManager {
    /// The categories a per-category walk requests: skipped ones are left
    /// out, so they cost no request. The `*` category is the single-pass walk
    /// of the whole catalog and always stays; its skipped rows are dropped as
    /// they arrive (`stalkerItemsOutsideSkipped`).
    static func stalkerCategoriesToWalk(
        _ categories: [StalkerCategory],
        playlistPrefix: String,
        skip: SyncSkipSet
    ) -> [StalkerCategory] {
        guard !skip.categoryIDs.isEmpty else { return categories }
        return categories.filter { $0.id == "*" || !skip.skipsCategory(playlistPrefix + $0.id) }
    }

    /// The walked items outside skipped categories. The skipped ones still
    /// count as seen, so the sweep keeps their rows.
    static func stalkerItemsOutsideSkipped(
        _ items: [(item: StalkerVODItem, categoryId: String)],
        playlistPrefix: String,
        idPrefix: String,
        skip: SyncSkipSet,
        seenIds: inout Set<String>
    ) -> [(item: StalkerVODItem, categoryId: String)] {
        guard !skip.categoryIDs.isEmpty else { return items }
        var kept: [(item: StalkerVODItem, categoryId: String)] = []
        kept.reserveCapacity(items.count)
        for entry in items {
            guard skip.skipsCategory(playlistPrefix + entry.categoryId) else {
                kept.append(entry)
                continue
            }
            if let stalkerId = entry.item.id {
                seenIds.insert(idPrefix + String(streamId(for: stalkerId)))
            }
        }
        return kept
    }
}
