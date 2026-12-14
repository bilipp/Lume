import Foundation
@testable import Lume
import Testing

struct TimeshiftRemoteActionTests {
    private typealias Direction = RemoteDirectionGate.Direction
    private static let all: [Direction] = [.up, .down, .left, .right]
    private static let skip: Double = 10

    private static func action(
        _ direction: Direction,
        isLive: Bool = true,
        window: TimeshiftRemoteAction.Window?
    ) -> TimeshiftRemoteAction {
        TimeshiftRemoteAction.action(for: direction, isLive: isLive, window: window, skipSeconds: skip)
    }

    private static func window(paused: Bool, atEdge: Bool, behind: Double) -> TimeshiftRemoteAction.Window {
        .init(isPaused: paused, isAtEdge: atEdge, behindLive: behind)
    }

    @Test func `not live every move shows the controls`() {
        let windows: [TimeshiftRemoteAction.Window?] = [
            nil,
            Self.window(paused: false, atEdge: true, behind: 0),
            Self.window(paused: true, atEdge: false, behind: 300)
        ]
        for window in windows {
            for direction in Self.all {
                #expect(Self.action(direction, isLive: false, window: window) == .showControls)
            }
        }
    }

    @Test func `live without a window keeps today's map`() {
        #expect(Self.action(.left, window: nil) == .openChannelBrowser)
        #expect(Self.action(.right, window: nil) == .switchChannel)
        #expect(Self.action(.up, window: nil) == .switchChannel)
        #expect(Self.action(.down, window: nil) == .switchChannel)
    }

    @Test(arguments: [0.0, 10.0])
    func `without a window the skip interval never matters`(skipSeconds: Double) {
        let expected: [Direction: TimeshiftRemoteAction] = [
            .left: .openChannelBrowser, .right: .switchChannel, .up: .switchChannel, .down: .switchChannel
        ]
        for direction in Self.all {
            #expect(
                TimeshiftRemoteAction.action(for: direction, isLive: true, window: nil, skipSeconds: skipSeconds)
                    == expected[direction]
            )
            #expect(
                TimeshiftRemoteAction.action(for: direction, isLive: false, window: nil, skipSeconds: skipSeconds)
                    == .showControls
            )
        }
    }

    @Test func `playing at the live edge keeps today's map`() {
        let window = Self.window(paused: false, atEdge: true, behind: 0)
        #expect(Self.action(.left, window: window) == .openChannelBrowser)
        #expect(Self.action(.right, window: window) == .switchChannel)
        #expect(Self.action(.up, window: window) == .switchChannel)
        #expect(Self.action(.down, window: window) == .switchChannel)
    }

    @Test(arguments: [true, false])
    func `behind live left skips back and up down still surf`(paused: Bool) {
        let window = Self.window(paused: paused, atEdge: false, behind: 300)
        #expect(Self.action(.left, window: window) == .skipBack)
        #expect(Self.action(.right, window: window) == .skipForward)
        #expect(Self.action(.up, window: window) == .switchChannel)
        #expect(Self.action(.down, window: window) == .switchChannel)
    }

    @Test func `paused at the edge left skips back and right returns to live`() {
        let window = Self.window(paused: true, atEdge: true, behind: 0)
        #expect(Self.action(.left, window: window) == .skipBack)
        #expect(Self.action(.right, window: window) == .jumpToLive)
        #expect(Self.action(.up, window: window) == .switchChannel)
        #expect(Self.action(.down, window: window) == .switchChannel)
    }

    @Test(arguments: [0.5, 9.0, 10.0])
    func `a forward skip that reaches the edge stops at live`(behind: Double) {
        let window = Self.window(paused: false, atEdge: false, behind: behind)
        #expect(Self.action(.right, window: window) == .jumpToLive)
    }

    @Test func `a forward skip short of the edge skips forward`() {
        let window = Self.window(paused: false, atEdge: false, behind: 10.5)
        #expect(Self.action(.right, window: window) == .skipForward)
    }

    // MARK: Controls shown

    private static func surfs(
        _ direction: Direction,
        hasWindow: Bool = true,
        onScrubber: Bool,
        justMoved: Bool = false
    ) -> Bool {
        TimeshiftRemoteAction.controlsShownSurfs(
            direction, hasWindow: hasWindow, focusOnScrubber: onScrubber, focusJustMoved: justMoved
        )
    }

    @Test func `controls shown without a window every vertical move surfs`() {
        for onScrubber in [false, true] {
            for justMoved in [false, true] {
                #expect(Self.surfs(.up, hasWindow: false, onScrubber: onScrubber, justMoved: justMoved))
                #expect(Self.surfs(.down, hasWindow: false, onScrubber: onScrubber, justMoved: justMoved))
                #expect(!Self.surfs(.left, hasWindow: false, onScrubber: onScrubber, justMoved: justMoved))
                #expect(!Self.surfs(.right, hasWindow: false, onScrubber: onScrubber, justMoved: justMoved))
            }
        }
    }

    @Test func `controls shown with a window up surfs only from the bar`() {
        #expect(Self.surfs(.up, onScrubber: true))
        #expect(!Self.surfs(.up, onScrubber: false))
    }

    @Test func `controls shown with a window down surfs only from the row`() {
        #expect(Self.surfs(.down, onScrubber: false))
        #expect(!Self.surfs(.down, onScrubber: true))
    }

    @Test func `controls shown with a window a move right after a focus change never surfs`() {
        for direction in Self.all {
            for onScrubber in [false, true] {
                #expect(!Self.surfs(direction, onScrubber: onScrubber, justMoved: true))
            }
        }
    }
}
