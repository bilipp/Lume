//
//  EPGGuideHistoryRetentionTests.swift
//  LumeTests
//
//  A Guide History above 12 hours keeps aired programmes the latest feed
//  dropped, back to the window's start. At the default nothing changes.
//

import Foundation
@testable import Lume
import SwiftData
import Testing

@MainActor
struct EPGGuideHistoryRetentionTests {
    private static let now = Date(timeIntervalSince1970: 1_780_000_000)

    private static func makeContainer() throws -> ModelContainer {
        let schema = Schema([EPGListing.self])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        return try ModelContainer(for: schema, configurations: [configuration])
    }

    /// An hour-long programme ending `hoursFromNow` hours from `now`.
    private static func listing(endingIn hoursFromNow: Double) -> EPGListing {
        let end = now.addingTimeInterval(hoursFromNow * 3600)
        let start = end.addingTimeInterval(-3600)
        return EPGListing(
            id: "news.1-\(Int(start.timeIntervalSince1970))",
            channelId: "news.1",
            title: "Ends \(hoursFromNow)",
            listingDescription: "",
            start: start,
            end: end
        )
    }

    /// Stores one programme per offset, keeps the feed-carried one, and returns
    /// the titles left after the delete.
    private static func remainingTitles(historyHours: Int, endingIn offsets: [Double]) async throws -> Set<String> {
        let container = try makeContainer()
        let context = ModelContext(container)
        let carried = listing(endingIn: 5)
        context.insert(carried)
        for offset in offsets {
            context.insert(listing(endingIn: offset))
        }
        try context.save()

        await EPGSyncManager(modelContainer: container).deleteListings(
            notIn: [carried.id.hashValue],
            on: nil,
            now: now,
            historyHours: historyHours
        )
        return try Set(ModelContext(container).fetch(FetchDescriptor<EPGListing>()).map(\.title))
    }

    @Test func `at 12 hours missing aired programmes are dropped as before`() async throws {
        let titles = try await Self.remainingTitles(historyHours: 12, endingIn: [-1, -6])
        #expect(titles == ["Ends 5.0"])
    }

    @Test func `at 72 hours aired programmes within the window are kept`() async throws {
        let titles = try await Self.remainingTitles(historyHours: 72, endingIn: [0, -1, -30, -71])
        #expect(titles == ["Ends 5.0", "Ends 0.0", "Ends -1.0", "Ends -30.0", "Ends -71.0"])
    }

    @Test func `at 72 hours programmes older than the window are dropped`() async throws {
        let titles = try await Self.remainingTitles(historyHours: 72, endingIn: [-72, -80])
        #expect(titles == ["Ends 5.0"])
    }

    @Test func `at 72 hours missing future programmes are still dropped`() async throws {
        let titles = try await Self.remainingTitles(historyHours: 72, endingIn: [0.5, 10])
        #expect(titles == ["Ends 5.0"])
    }
}
