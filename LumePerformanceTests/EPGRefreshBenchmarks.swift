//
//  EPGRefreshBenchmarks.swift
//  LumePerformanceTests
//
//  The whole guide refresh, driven through the production `EPGSyncManager`.
//
//  Peak memory is the number that matters here. A refresh starts shortly after
//  launch, so it runs next to whatever the viewer just started watching, and an
//  Apple TV has no swap: the system ends the app instead. Two of its steps read
//  a whole table, every channel first and every stored programme last, and used
//  to hold all of it at once. They page now, so the peak must not follow the
//  size of the library or the guide.
//

import Foundation
@testable import Lume
import SwiftData
import XCTest

final class EPGRefreshBenchmarks: XCTestCase {
    /// The measured provider's live channels, as in `PersistenceBenchmarks`.
    private let channelCount = 56713
    /// 1,000 guided channels with 120 half-hour slots each: 120,000 programmes,
    /// two and a half days of guide for a mid-size line-up.
    private let guidedChannelCount = 1000
    private let slotsPerChannel = 120

    private var store: (container: ModelContainer, directory: URL)!
    private var scratch: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        store = try PerfStore.makeOnDiskContainer()
        scratch = try PerfFixtures.makeScratchDirectory()
        let guide = try PerfFixtures.writeXMLTV(
            channelCount: guidedChannelCount, programmesPerChannel: slotsPerChannel, to: scratch
        )
        try seed(guide: guide)
    }

    override func tearDownWithError() throws {
        if let store {
            PerfStore.destroy(directory: store.directory)
        }
        if let scratch {
            try? FileManager.default.removeItem(at: scratch)
        }
        store = nil
        scratch = nil
        try super.tearDownWithError()
    }

    /// Refreshing a guide that didn't change: every programme is looked up and
    /// left alone, and the cleanup walks the whole table to delete nothing.
    func testRefreshUnchangedGuide() {
        let options = XCTMeasureOptions()
        options.iterationCount = 2
        refresh()
        measure(metrics: [XCTClockMetric(), XCTMemoryMetric()], options: options) {
            refresh()
        }
        let stored = try? ModelContext(store.container).fetchCount(FetchDescriptor<EPGListing>())
        XCTAssertEqual(stored, guidedChannelCount * slotsPerChannel)
    }

    // MARK: - Helpers

    /// Detached for the reason `PersistenceBenchmarks` gives: a task inheriting
    /// this test's context couldn't start while the semaphore holds its thread.
    private func refresh() {
        let manager = EPGSyncManager(modelContainer: store.container)
        let semaphore = DispatchSemaphore(value: 0)
        Task.detached {
            await manager.syncAllSources()
            semaphore.signal()
        }
        semaphore.wait()
    }

    private func seed(guide: URL) throws {
        let playlistID = UUID().uuidString
        for start in stride(from: 0, to: channelCount, by: 5000) {
            try autoreleasepool {
                let context = ModelContext(store.container)
                context.autosaveEnabled = false
                for index in start ..< min(start + 5000, channelCount) {
                    context.insert(LiveStream(
                        id: "\(playlistID)-live-\(index)",
                        streamId: index,
                        name: "Channel \(index) HD",
                        streamIcon: "https://example.invalid/logo/w600_and_h900_bestv2/\(index).png",
                        epgChannelId: "ch\(index)",
                        num: index,
                        categoryId: "\(playlistID)-live-category-\(index / 100)"
                    ))
                }
                try context.save()
            }
        }
        let context = ModelContext(store.container)
        context.insert(EPGSource(name: "Guide", url: guide.absoluteString))
        try context.save()
    }
}
