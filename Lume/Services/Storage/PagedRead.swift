//
//  PagedRead.swift
//  Lume
//
//  Reads a table of any size without holding it in memory.
//
//  A `ModelContext` keeps every row it has handed out until the context itself
//  goes away. `enumerate(_:batchSize:)` batches the SQL but not that, and
//  `propertiesToFetch` makes each row smaller, not fewer, so walking a whole
//  table either way costs memory in proportion to its size. On an Apple TV,
//  which has no swap and is usually playing something as well, that is enough
//  for the system to end the app.
//

import Foundation
import SwiftData

nonisolated enum PagedRead {
    /// Calls `body` with every row `predicate` matches, in the order of its id.
    ///
    /// Each page seeks past the last id of the one before it and is read on a
    /// context of its own, released before the next. The order is `.lexical`
    /// because `>` compares bytes: the default comparator is Finder-style, and
    /// the two disagreeing makes every page skip rows (see
    /// `ContentSyncManager.sweepPaged`).
    ///
    /// Throws when a page can't be read, so that a caller never takes part of a
    /// table for the whole of it.
    ///
    /// - Parameters:
    ///   - id: the model's unique id.
    ///   - start: sorts before every id wanted, as a prefix does before
    ///     anything extending it.
    ///   - properties: what `body` reads besides the id.
    ///   - predicate: the rows wanted whose id is greater than the one given.
    static func forEach<Model: PersistentModel>(
        in container: ModelContainer,
        id: KeyPath<Model, String> & Sendable,
        after start: String = "",
        pageSize: Int = 5000,
        reading properties: [PartialKeyPath<Model>],
        where predicate: (_ cursor: String) -> Predicate<Model>,
        body: (Model) -> Void
    ) throws {
        var cursor = start
        var fetched = pageSize
        while fetched == pageSize {
            try autoreleasepool {
                let context = ModelContext(container)
                context.autosaveEnabled = false
                var descriptor = FetchDescriptor(
                    predicate: predicate(cursor),
                    sortBy: [SortDescriptor(id, comparator: .lexical)]
                )
                descriptor.fetchLimit = pageSize
                descriptor.propertiesToFetch = [id] + properties
                let rows = try context.fetch(descriptor)
                rows.forEach(body)
                fetched = rows.count
                if let last = rows.last { cursor = last[keyPath: id] }
            }
        }
    }
}
