import Foundation
@testable import Lume
import Testing

struct LiveTimeshiftWindowTests {
    /// 30 minutes kept, 4 minutes behind live.
    private static let window = LiveTimeshiftWindow(
        range: 1000 ... 2800,
        liveEdge: 2800,
        behindLive: 240,
        isAtEdge: false
    )

    @Test func `position is the live edge minus the time behind`() {
        #expect(Self.window.position == 2560)
        #expect(Self.window.behindLive == 240)
        #expect(!Self.window.isAtEdge)
    }

    @Test func `at the edge the position is the live edge`() {
        let window = LiveTimeshiftWindow(range: 1000 ... 2800, liveEdge: 2800, behindLive: 0, isAtEdge: true)
        #expect(window.position == 2800)
        #expect(window.isAtEdge)
    }

    @Test func `negative or non-finite behind live reads as zero`() {
        let negative = LiveTimeshiftWindow(range: 0 ... 600, liveEdge: 600, behindLive: -5, isAtEdge: true)
        #expect(negative.behindLive == 0)
        #expect(negative.position == 600)
        let nan = LiveTimeshiftWindow(range: 0 ... 600, liveEdge: 600, behindLive: .nan, isAtEdge: true)
        #expect(nan.behindLive == 0)
    }

    @Test func `position stays inside the range when behind live exceeds it`() {
        let window = LiveTimeshiftWindow(range: 1000 ... 2800, liveEdge: 2800, behindLive: 5000, isAtEdge: false)
        #expect(window.position == 1000)
    }

    @Test func `seek targets are clamped to the range`() {
        #expect(Self.window.clamp(seek: 1500) == 1500)
        #expect(Self.window.clamp(seek: 10) == 1000)
        #expect(Self.window.clamp(seek: 9000) == 2800)
        #expect(Self.window.clamp(seek: .infinity) == Self.window.position)
        #expect(Self.window.clamp(seek: .nan) == Self.window.position)
    }

    @Test func `skip back stops at the oldest kept point`() {
        #expect(Self.window.clamp(seek: 2560 - 15) == 2545)
        #expect(Self.window.clamp(seek: 1010 - 30) == 1000)
    }

    @Test func `skip forward stops at the live edge`() {
        #expect(Self.window.clamp(seek: 2560 + 30) == 2590)
        #expect(Self.window.clamp(seek: 2790 + 30) == 2800)
    }
}
