//
//  SkipAndNextEpisodeTests.swift
//  LumeTests
//

import Foundation
import Testing
@testable import Lume

struct SkipAndNextEpisodeTests {
    @Test @MainActor func autoSkipRecordsUndoAndPreventsReSkippingAfterUndo() {
        let controller = SkipSegmentController()
        let intro = IntroSegments.Segment(start: 30, end: 90)
        var soughtTo: [TimeInterval] = []

        controller.evaluateAutoSkip(
            kind: .intro,
            segment: intro,
            currentTime: 32,
            duration: 1800,
            autoSkipEnabled: true,
            onSeek: { soughtTo.append($0) }
        )

        #expect(soughtTo == [90])
        #expect(controller.activeUndo?.previousTime == 32)

        // Undo seeks back to exact pre-skip timestamp and suppresses re-skipping this segment
        controller.undo(onSeek: { soughtTo.append($0) })
        #expect(soughtTo == [90, 32])
        #expect(controller.activeUndo == nil)

        controller.evaluateAutoSkip(
            kind: .intro,
            segment: intro,
            currentTime: 33,
            duration: 1800,
            autoSkipEnabled: true,
            onSeek: { soughtTo.append($0) }
        )
        #expect(soughtTo == [90, 32])
    }

    @Test func nextEpisodeTimingArmsAtCreditsOrFinalThirtyFiveSeconds() {
        let credits = IntroSegments.Segment(start: 1700, end: 1800)
        let withCredits = NextEpisodeTiming.window(outro: credits, duration: 1800)
        #expect(withCredits != nil)
        #expect(withCredits!.start >= 1620)
        #expect(abs((withCredits!.advanceAt - withCredits!.start) - NextEpisodeTiming.countdownDuration) < 0.01)

        let fallback = NextEpisodeTiming.window(outro: nil, duration: 1800)
        #expect(fallback != nil)
        #expect(fallback!.start == 1765)
        #expect(fallback!.advanceAt == 1775)
    }
}
