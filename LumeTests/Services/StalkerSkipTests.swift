//
//  StalkerSkipTests.swift
//  LumeTests
//
//  The Stalker full-catalog walk under a skip set. `performStalkerSync`
//  builds its own `StalkerClient`, so there is no stub seam for the walk
//  itself; these cover the two decisions it makes per category and per item.
//
//  The same missing seam leaves the live phase untested end to end. It keeps
//  no digest: every sync fetches the whole channel list and filters it by the
//  current skip set only, so a genre shown again is written by the next sync.
//

import Foundation
@testable import Lume
import Testing

struct StalkerSkipTests {
    private let playlistId = UUID()
    private var prefix: String {
        "\(playlistId.uuidString)-vod-"
    }

    private func categories(_ ids: [String]) throws -> [StalkerCategory] {
        let json = "[" + ids.map { "{\"id\": \"\($0)\", \"title\": \"Category \($0)\"}" }.joined(separator: ",") + "]"
        return try JSONDecoder().decode([StalkerCategory].self, from: Data(json.utf8))
    }

    private func item(_ id: String) throws -> StalkerVODItem {
        try JSONDecoder().decode(StalkerVODItem.self, from: Data("{\"id\": \"\(id)\", \"name\": \"Title \(id)\"}".utf8))
    }

    @Test func `a per-category walk leaves out hidden categories`() throws {
        let skip = SyncSkipSet(categoryIDs: [prefix + "2"])
        let walked = try ContentSyncManager.stalkerCategoriesToWalk(categories(["1", "2", "3"]), playlistPrefix: prefix, skip: skip)
        #expect(walked.map(\.id) == ["1", "3"])
    }

    @Test func `the whole-catalog category is always walked`() throws {
        let skip = SyncSkipSet(categoryIDs: [prefix + "*", prefix + "1"])
        let walked = try ContentSyncManager.stalkerCategoriesToWalk(categories(["*", "1"]), playlistPrefix: prefix, skip: skip)
        #expect(walked.map(\.id) == ["*"])
    }

    @Test func `nothing skipped walks every category`() throws {
        let walked = try ContentSyncManager.stalkerCategoriesToWalk(categories(["1", "2"]), playlistPrefix: prefix, skip: .none)
        #expect(walked.map(\.id) == ["1", "2"])
    }

    @Test func `items in a hidden category are not written but count as seen`() throws {
        let skip = SyncSkipSet(categoryIDs: [prefix + "2"])
        let idPrefix = "\(playlistId.uuidString)-movie-"
        var seen = Set<String>()
        let kept = try ContentSyncManager.stalkerItemsOutsideSkipped(
            [(item: item("10"), categoryId: "1"), (item: item("20"), categoryId: "2")],
            playlistPrefix: prefix, idPrefix: idPrefix, skip: skip, seenIds: &seen
        )
        #expect(kept.map(\.item.id) == ["10"])
        #expect(seen == [idPrefix + String(ContentSyncManager.streamId(for: "20"))])
    }
}
