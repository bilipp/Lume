//
//  EPGSyncServiceTests.swift
//  LumeTests
//
//  A background guide refresh stays out of the way of an open player.
//
//  In `EPGSyncScheduleTests` because that suite is serialized: the service reads
//  and stamps the one global schedule its tests write.
//

import Foundation
@testable import Lume
import SwiftData
import Testing

@MainActor
extension EPGSyncScheduleTests {
    /// A library with one channel and a guide file for it, and a service whose
    /// player the test opens and closes.
    @MainActor
    private final class Library {
        let container: ModelContainer
        var isPlayerOpen: Bool
        /// Opens the player only once the refresh has begun its downloads.
        var opensDuringDownload = false
        private let guide = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).xml")
        private(set) lazy var service = EPGSyncService(
            isPlayerOpen: { [weak self] in
                guard let self else { return false }
                return isPlayerOpen && (!opensDuringDownload || isDownloading)
            },
            playerPoll: .milliseconds(10)
        )

        init(lastSyncDate: Date? = Date(timeIntervalSince1970: 1_700_000_000), isPlayerOpen: Bool) throws {
            EPGSyncSchedule.lastSyncDate = lastSyncDate
            EPGSyncSchedule.isRefreshHeldBack = false
            self.isPlayerOpen = isPlayerOpen
            container = try makeTestContainer()

            let xml = """
            <?xml version="1.0" encoding="UTF-8"?>
            <tv><programme start="20260601120000 +0000" stop="20260601130000 +0000" channel="news.1">\
            <title>News</title></programme></tv>
            """
            try Data(xml.utf8).write(to: guide)
            let context = ModelContext(container)
            context.insert(LiveStream(id: "live-1", streamId: 1, name: "News", epgChannelId: "news.1"))
            context.insert(EPGSource(name: "Guide", url: guide.absoluteString))
            try context.save()
        }

        deinit {
            try? FileManager.default.removeItem(at: guide)
        }

        func startBackgroundRefresh() {
            service.configure(container: container)
            service.syncIfDue()
        }

        var hasGuide: Bool {
            (try? ModelContext(container).fetchCount(FetchDescriptor<EPGListing>())) == 1
        }

        private var isDownloading: Bool {
            (try? ModelContext(container).fetch(FetchDescriptor<EPGSource>()))?.first?.syncStatus == .syncing
        }

        /// Whether the refresh finishes within a few seconds.
        func finishesRefresh() async -> Bool {
            for _ in 0 ..< 500 {
                if hasGuide, !service.isSyncing { return true }
                try? await Task.sleep(for: .milliseconds(10))
            }
            return false
        }

        /// Whether the refresh is still waiting after plenty of polls.
        func keepsWaiting() async -> Bool {
            try? await Task.sleep(for: .milliseconds(300))
            return !hasGuide
        }
    }

    @Test(arguments: [false, true])
    func `a background refresh waits for the player to close`(opensDuringDownload: Bool) async throws {
        let library = try Library(isPlayerOpen: true)
        library.opensDuringDownload = opensDuringDownload
        library.startBackgroundRefresh()
        #expect(await library.keepsWaiting())
        #expect(EPGSyncSchedule.isRefreshHeldBack)
        // Turning false mid-refresh would set off Home's For You recompute
        // under the player that just opened.
        #expect(library.service.isSyncing == opensDuringDownload)

        library.isPlayerOpen = false
        #expect(await library.finishesRefresh())
        #expect(!EPGSyncSchedule.isRefreshHeldBack)
    }

    @Test func `a manual sync doesn't wait for the player`() async throws {
        let library = try Library(isPlayerOpen: true)
        library.startBackgroundRefresh()
        #expect(await library.keepsWaiting())

        library.service.syncNow()
        #expect(library.service.isSyncing)
        #expect(await library.finishesRefresh())
    }

    @Test func `the first guide doesn't wait for the player`() async throws {
        let library = try Library(lastSyncDate: nil, isPlayerOpen: true)
        library.startBackgroundRefresh()
        #expect(await library.finishesRefresh())
    }

    /// Someone who opens a channel right after every launch and leaves from it
    /// would otherwise never get a new guide.
    @Test func `a refresh the last session held back doesn't wait again`() async throws {
        let library = try Library(isPlayerOpen: true)
        EPGSyncSchedule.isRefreshHeldBack = true
        library.startBackgroundRefresh()
        #expect(await library.finishesRefresh())
        #expect(!EPGSyncSchedule.isRefreshHeldBack)
    }

    /// If going ahead is what ended the app, doing so at every launch would
    /// end it every time.
    @Test func `a held back refresh goes ahead in one session only`() async throws {
        let library = try Library(isPlayerOpen: true)
        EPGSyncSchedule.isRefreshHeldBack = true
        // The session that may go ahead, over before its refresh was done.
        _ = EPGSyncService()

        library.startBackgroundRefresh()
        #expect(await library.keepsWaiting())
        library.isPlayerOpen = false
        #expect(await library.finishesRefresh())
    }

    @Test func `a playlist sync takes its turn while the refresh waits`() async throws {
        let library = try Library(isPlayerOpen: true)
        library.startBackgroundRefresh()
        #expect(await library.keepsWaiting())

        library.service.contentSyncDidStart()
        library.isPlayerOpen = false
        #expect(await library.keepsWaiting())

        library.service.contentSyncDidFinish(succeeded: true)
        #expect(await library.finishesRefresh())
    }
}
