//
//  PlayerCompanionGuideTapTests.swift
//  LumeTests
//
//  What a tap on a mini guide tile does: zap, replay, or the detail sheet.
//

import Foundation
@testable import Lume
import Testing

struct PlayerCompanionGuideTapTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func channel(archiveDays: Int) -> PlayerCompanionGuideChannel {
        PlayerCompanionGuideChannel(
            id: "channel", name: "Fictional One", logoURL: nil, epgChannelId: "epg-one",
            catchupCapable: archiveDays > 0, archiveDays: archiveDays
        )
    }

    private func cell(from start: TimeInterval, to end: TimeInterval, isGap: Bool = false) -> EPGProgramCell {
        EPGProgramCell(
            id: "cell-\(start)", title: isGap ? "" : "Fictional Programme", detail: "",
            start: now.addingTimeInterval(start), end: now.addingTimeInterval(end),
            listingID: isGap ? nil : "listing", isGap: isGap, width: 100
        )
    }

    private func route(
        _ cell: EPGProgramCell, archiveDays: Int = 0, isPlayingLive: Bool = false
    ) -> PlayerCompanionGuideTap {
        PlayerCompanionGuideTap.route(for: cell, on: channel(archiveDays: archiveDays), isPlayingLive: isPlayingLive, now: now)
    }

    @Test func `airing programme of another channel zaps to it`() {
        #expect(route(cell(from: -600, to: 1200)) == .watchLive)
    }

    @Test func `airing gap of another channel still zaps to it`() {
        #expect(route(cell(from: -600, to: 1200, isGap: true)) == .watchLive)
    }

    @Test func `airing programme of the playing channel shows details`() {
        #expect(route(cell(from: -600, to: 1200), isPlayingLive: true) == .showDetails)
        #expect(route(cell(from: -600, to: 1200, isGap: true), isPlayingLive: true) == .ignore)
    }

    @Test func `past programme inside the archive replays`() {
        #expect(route(cell(from: -7200, to: -3600), archiveDays: 1) == .watchCatchup)
        #expect(route(cell(from: -7200, to: -3600), archiveDays: 1, isPlayingLive: true) == .watchCatchup)
    }

    @Test func `past programme without catch-up shows details`() {
        #expect(route(cell(from: -7200, to: -3600)) == .showDetails)
    }

    @Test func `past programme older than the archive shows details`() {
        #expect(route(cell(from: -3 * 86400, to: -3 * 86400 + 3600), archiveDays: 1) == .showDetails)
    }

    @Test func `upcoming programme shows details`() {
        #expect(route(cell(from: 3600, to: 7200)) == .showDetails)
        #expect(route(cell(from: 3600, to: 7200), archiveDays: 1) == .showDetails)
    }

    @Test func `gaps outside the air time do nothing`() {
        #expect(route(cell(from: 3600, to: 7200, isGap: true)) == .ignore)
        #expect(route(cell(from: -7200, to: -3600, isGap: true), archiveDays: 1) == .ignore)
    }
}
