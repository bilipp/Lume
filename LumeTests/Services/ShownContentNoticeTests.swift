import Foundation
@testable import Lume
import SwiftData
import Testing

@MainActor
struct ShownContentNoticeTests {
    private let notice = ShownContentNotice { nil }
    private let playlistID = UUID()

    @Test func `showing a skipped category marks the playlist pending`() {
        notice.noteHideChange(
            playlistID: playlistID,
            before: SyncSkipSet(categoryIDs: ["a", "b"]),
            after: SyncSkipSet(categoryIDs: ["b"])
        )
        #expect(notice.isPending(playlistID))
        #expect(notice.pending[playlistID]?.categoryIDs == ["a"])
    }

    @Test func `showing a category the sync didn't skip marks nothing`() {
        notice.noteHideChange(
            playlistID: playlistID,
            before: SyncSkipSet(categoryIDs: ["b"]),
            after: SyncSkipSet(categoryIDs: ["b"])
        )
        #expect(!notice.isPending(playlistID))
    }

    @Test func `showing a skipped tab marks the playlist pending`() {
        notice.noteHideChange(playlistID: playlistID, before: SyncSkipSet(kinds: [.vod]), after: .none)
        #expect(notice.pending[playlistID]?.kinds == [.vod])
    }

    @Test func `hiding it again clears the playlist when nothing else is pending`() {
        notice.noteHideChange(playlistID: playlistID, before: SyncSkipSet(categoryIDs: ["a"]), after: .none)
        notice.noteHideChange(playlistID: playlistID, before: SyncSkipSet(kinds: [.series]), after: .none)
        notice.noteHideChange(playlistID: playlistID, before: .none, after: SyncSkipSet(categoryIDs: ["a"]))
        #expect(notice.pending[playlistID] == SyncSkipSet(kinds: [.series]))

        notice.noteHideChange(playlistID: playlistID, before: .none, after: SyncSkipSet(kinds: [.series]))
        #expect(!notice.isPending(playlistID))
    }

    @Test func `a successful sync clears what was pending when it started`() {
        notice.noteHideChange(playlistID: playlistID, before: SyncSkipSet(categoryIDs: ["a"]), after: .none)
        let covered = notice.snapshot(playlistID)
        notice.noteHideChange(playlistID: playlistID, before: SyncSkipSet(categoryIDs: ["b"]), after: .none)

        notice.syncSucceeded(playlistID, covering: covered)
        #expect(notice.pending[playlistID]?.categoryIDs == ["b"])

        notice.syncSucceeded(playlistID, covering: notice.snapshot(playlistID))
        #expect(!notice.isPending(playlistID))
    }

    @Test func `toggling a category through the catalog compares the skip set before and after`() throws {
        let container = try makeTestContainer()
        let context = container.mainContext
        let playlist = Playlist(name: "p", serverURL: "http://p.example.com", username: "u", password: "p")
        context.insert(playlist)
        let skipped = Category(apiId: "1", name: "News", parentId: 0, type: .live, playlist: playlist)
        skipped.isHidden = true
        let visible = Category(apiId: "2", name: "Sports", parentId: 0, type: .live, playlist: playlist)
        context.insert(skipped)
        context.insert(visible)

        notice.recordHideChange(playlistID: playlist.id, context: context) { visible.isHidden = true }
        #expect(!notice.isPending(playlist.id))

        notice.recordHideChange(playlistID: playlist.id, context: context) { skipped.isHidden = false }
        #expect(notice.pending[playlist.id]?.categoryIDs == [skipped.id])
    }
}

@MainActor
struct ShownContentNoticeQueueTests {
    private struct Failure: Error {}

    private final class Outcome {
        var fails = true
    }

    @Test func `a finished sync clears its playlist, a failed one doesn't`() async throws {
        let container = try makeTestContainer()
        let context = container.mainContext
        let notice = ShownContentNotice { nil }
        let outcome = Outcome()
        let queue = AutoSyncQueue(run: { _, _, _, _ in
            if outcome.fails { throw Failure() }
            return SyncOutcome()
        }, shownContent: notice)
        let playlist = Playlist(name: "p", serverURL: "http://p.example.com", username: "u", password: "p")
        context.insert(playlist)
        notice.noteHideChange(playlistID: playlist.id, before: SyncSkipSet(kinds: [.vod]), after: .none)

        queue.sync(playlist, context: context)
        await settle { queue.recent != nil }
        #expect(queue.recent?.failed == true)
        #expect(notice.isPending(playlist.id))

        outcome.fails = false
        queue.acknowledgeRecent()
        queue.sync(playlist, context: context)
        await settle { queue.recent != nil }
        #expect(queue.recent?.failed == false)
        #expect(!notice.isPending(playlist.id))
    }

    private func settle(_ condition: () -> Bool) async {
        for _ in 0 ..< 2000 where !condition() {
            await Task.yield()
        }
    }
}
