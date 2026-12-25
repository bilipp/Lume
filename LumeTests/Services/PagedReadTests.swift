//
//  PagedReadTests.swift
//  LumeTests
//
//  `PagedRead` hands over every row exactly once, wherever its pages end. On a
//  real store file, because the paging relies on how SQLite compares strings.
//

import Foundation
@testable import Lume
import SwiftData
import Testing

struct PagedReadTests {
    private static func withChannels<T>(_ ids: [String], _ body: (ModelContainer) throws -> T) throws -> T {
        try OnDiskCatalogStore.withContext { context in
            for (index, id) in ids.enumerated() {
                context.insert(LiveStream(id: id, streamId: index, name: "Channel \(index)"))
            }
            try context.save()
            return try body(context.container)
        }
    }

    /// Finder order, SwiftData's default for a string, puts "ch-9" before
    /// "ch-10" and "CH-2" beside "ch-2". Bytes put both the other way round, and
    /// a page that ends between two such ids is where rows get lost. 50 also
    /// divides the 100 ids evenly, so the last full page is followed by none.
    @Test(arguments: [1, 7, 50, 1000])
    func `every row is read once, wherever a page ends`(pageSize: Int) throws {
        let ids = (0 ..< 25).flatMap { ["ch-\($0)", "CH-\($0)", "ch.\($0)", "é-\($0)"] }
        let read = try Self.withChannels(ids) { container in
            var read: [String] = []
            try PagedRead.forEach(
                in: container,
                id: \LiveStream.id,
                pageSize: pageSize,
                reading: [\.streamId],
                where: { cursor in #Predicate { $0.id > cursor } },
                body: { read.append($0.id) }
            )
            return read
        }
        #expect(read.count == ids.count)
        #expect(Set(read) == Set(ids))
    }

    @Test func `a prefix limits the read to the rows under it`() throws {
        let ids = (0 ..< 12).flatMap { ["a-live-\($0)", "a-movie-\($0)", "b-live-\($0)"] }
        let prefix = "a-live-"
        let read = try Self.withChannels(ids) { container in
            var read: [String] = []
            try PagedRead.forEach(
                in: container,
                id: \LiveStream.id,
                after: prefix,
                pageSize: 5,
                reading: [],
                where: { cursor in #Predicate { $0.id > cursor && $0.id.starts(with: prefix) } },
                body: { read.append($0.id) }
            )
            return read
        }
        #expect(read.count == 12)
        #expect(Set(read) == Set(ids.filter { $0.hasPrefix(prefix) }))
    }
}
