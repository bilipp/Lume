//
//  PlayerCompanionGuideGridModelTests.swift
//  LumeTests
//
//  The mini guide grid's model: rows in zapping order, the playing row, the
//  timeline's bounds and the replay rule its tiles use.
//

import Foundation
@testable import Lume
import Testing

struct PlayerCompanionGuideGridModelTests {
    /// On a half hour, so the timeline's half-hour floor leaves it in place.
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func channel(_ id: String, archiveDays: Int = 0) -> PlayerCompanionGuideChannel {
        PlayerCompanionGuideChannel(
            id: id, name: "Fictional \(id)", logoURL: nil, epgChannelId: "epg-\(id)",
            catchupCapable: archiveDays > 0, archiveDays: archiveDays
        )
    }

    private func listing(_ id: String, from start: TimeInterval, to end: TimeInterval) -> EPGWindowListing {
        EPGWindowListing(
            id: id, title: "Programme \(id)", detail: "",
            start: now.addingTimeInterval(start), end: now.addingTimeInterval(end)
        )
    }

    private func content(
        channels: [PlayerCompanionGuideChannel],
        playing: String?,
        historyHours: Double,
        listings: [String: [EPGWindowListing]]
    ) -> PlayerCompanionGuideContent {
        PlayerCompanionGuideContent(
            channels: channels,
            playingChannelID: playing,
            windowStart: now.addingTimeInterval(-historyHours * 3600),
            windowEnd: now.addingTimeInterval(TimeInterval(PlayerCompanionGuideLoader.hoursAhead) * 3600),
            listings: listings
        )
    }

    @Test func `rows keep zapping order and mark the playing channel`() {
        let channels = [channel("c"), channel("a"), channel("b")]
        let model = PlayerCompanionGuideGridModel.make(
            from: content(channels: channels, playing: "a", historyHours: 0, listings: ["a": [listing("1", from: -600, to: 1200)]]),
            now: now, pointsPerMinute: 2
        )
        #expect(model.rows.map(\.id) == ["c", "a", "b"])
        #expect(model.playingIndex == 1)
        #expect(model.hasGuideData)
    }

    @Test func `timeline spans the content window`() {
        let model = PlayerCompanionGuideGridModel.make(
            from: content(channels: [channel("a", archiveDays: 1)], playing: "a", historyHours: 6, listings: [:]),
            now: now, pointsPerMinute: 2
        )
        #expect(model.timeline.start == now.addingTimeInterval(-6 * 3600))
        #expect(model.timeline.end == now.addingTimeInterval(TimeInterval(PlayerCompanionGuideLoader.hoursAhead) * 3600))
        #expect(!model.hasGuideData)
    }

    @Test func `every row is tiled across the whole timeline`() {
        let model = PlayerCompanionGuideGridModel.make(
            from: content(
                channels: [channel("a"), channel("b")], playing: "b", historyHours: 0,
                listings: ["a": [listing("1", from: 0, to: 3600)]]
            ),
            now: now, pointsPerMinute: 2
        )
        for row in model.rows {
            #expect(row.cells.first?.start == model.timeline.start)
            #expect(row.cells.last?.end == model.timeline.end)
        }
        let emptyRowIsGaps = model.rows[1].cells.allSatisfy(\.isGap)
        #expect(emptyRowIsGaps)
    }

    @Test(arguments: [
        (archiveDays: 0, startOffset: -7200.0, expected: false),
        (archiveDays: 1, startOffset: -7200.0, expected: true),
        (archiveDays: 1, startOffset: -2 * 86400.0, expected: false),
        (archiveDays: 1, startOffset: 600.0, expected: false)
    ])
    func `replay follows the channel archive`(archiveDays: Int, startOffset: TimeInterval, expected: Bool) {
        let row = PlayerCompanionGuideRow(channel: channel("a", archiveDays: archiveDays), cells: [])
        let start = now.addingTimeInterval(startOffset)
        let cell = EPGProgramCell(
            id: "p", title: "Programme", detail: "", start: start, end: start.addingTimeInterval(1800),
            listingID: "p", isGap: false, width: 60
        )
        #expect(row.channel.canReplay(cell, now: now) == expected)
    }
}
