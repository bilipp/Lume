//
//  EPGListingSweepTests.swift
//  LumeTests
//
//  The end-of-refresh sweep reads the guide table a page at a time. Every row
//  has to be visited exactly once across the page boundaries, whatever its id
//  looks like.
//

import Foundation
@testable import Lume
import SwiftData
import Testing

@MainActor
struct EPGListingSweepTests {
    private static let now = Date(timeIntervalSince1970: 1_780_000_000)

    private static func makeContainer() throws -> ModelContainer {
        let schema = Schema([EPGListing.self])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        return try ModelContainer(for: schema, configurations: [configuration])
    }

    /// Ids that sort differently bytewise than under a localized comparison:
    /// mixed case, digits of different lengths, accents and non-Latin scripts.
    private static func ids(count: Int) -> [String] {
        let prefixes = ["news", "NEWS", "Ärzte", "zdf", "Zdf", "éclair", "10", "9", "日本", "sport.de", "sport-de"]
        return (0 ..< count).map { "\(prefixes[$0 % prefixes.count]).\($0)-\(1_780_000_000 + $0 * 60)" }
    }

    @Test func `a sweep over several pages deletes exactly the unseen listings`() async throws {
        let container = try Self.makeContainer()
        let context = ModelContext(container)
        let ids = Self.ids(count: EPGSyncManager.sweepPageSize * 2 + 731)
        for id in ids {
            context.insert(EPGListing(
                id: id, channelId: "c", title: "", listingDescription: "",
                start: Self.now, end: Self.now.addingTimeInterval(3600)
            ))
        }
        try context.save()
        // Every third listing is still in the feed.
        let seen = Set(ids.enumerated().filter { $0.offset % 3 == 0 }.map(\.element))

        await EPGSyncManager(modelContainer: container).deleteListings(
            notIn: Set(seen.map(\.hashValue)), on: nil, now: Self.now, historyHours: 12
        )

        let remaining = try Set(ModelContext(container).fetch(FetchDescriptor<EPGListing>()).map(\.id))
        #expect(remaining == seen)
    }

    @Test func `a sweep limited to some channels leaves the others alone`() async throws {
        let container = try Self.makeContainer()
        let context = ModelContext(container)
        let ids = Self.ids(count: EPGSyncManager.sweepPageSize + 40)
        for (index, id) in ids.enumerated() {
            context.insert(EPGListing(
                id: id, channelId: index.isMultiple(of: 2) ? "swept" : "kept", title: "", listingDescription: "",
                start: Self.now, end: Self.now.addingTimeInterval(3600)
            ))
        }
        try context.save()

        await EPGSyncManager(modelContainer: container).deleteListings(
            notIn: [], on: ["swept"], now: Self.now, historyHours: 12
        )

        let remaining = try ModelContext(container).fetch(FetchDescriptor<EPGListing>())
        #expect(remaining.count == ids.count / 2)
        #expect(remaining.allSatisfy { $0.channelId == "kept" })
    }
}
