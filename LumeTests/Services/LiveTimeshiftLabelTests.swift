import Foundation
@testable import Lume
import Testing

struct LiveTimeshiftLabelTests {
    private static let english = Locale(identifier: "en_US")

    private static func window(behind: Double, atEdge: Bool = false) -> LiveTimeshiftWindow {
        LiveTimeshiftWindow(range: 0 ... 1800, liveEdge: 1800, behindLive: behind, isAtEdge: atEdge)
    }

    @Test func `minutes behind live read as whole minutes`() {
        #expect(LiveTimeshiftLabel.behindLive(Self.window(behind: 270), locale: Self.english) == "4 min behind live")
    }

    @Test func `under a minute reads in seconds`() {
        #expect(LiveTimeshiftLabel.duration(45, locale: Self.english) == "45 sec")
    }

    @Test func `past an hour shows hours and minutes`() {
        let text = LiveTimeshiftLabel.duration(3900, locale: Self.english)
        #expect(text.contains("1 hr"))
        #expect(text.contains("5 min"))
    }

    @Test func `at the edge there is no behind-live label`() {
        #expect(LiveTimeshiftLabel.behindLive(Self.window(behind: 0, atEdge: true), locale: Self.english) == nil)
    }

    @Test func `a gap inside the tolerance reads as live`() {
        #expect(LiveTimeshiftLabel.isLive(Self.window(behind: 2)))
        #expect(!LiveTimeshiftLabel.isLive(Self.window(behind: 10)))
    }

    @Test func `accessibility value spells the duration out or says Live`() {
        #expect(LiveTimeshiftLabel.accessibilityValue(Self.window(behind: 240), locale: Self.english)
            == "4 minutes behind live")
        #expect(LiveTimeshiftLabel.accessibilityValue(Self.window(behind: 0, atEdge: true), locale: Self.english)
            == "Live")
    }

    @Test func `non-finite durations read as zero`() {
        #expect(LiveTimeshiftLabel.duration(.nan, locale: Self.english) == "0 sec")
    }
}
