//
//  TimeshiftRemoteAction.swift
//  Lume
//
//  What a directional move does on the tvOS player while its controls are
//  hidden. Pure and cross-platform, like `RemoteDirectionGate`, because
//  `MoveCommandDirection` doesn't exist on iOS and the tests only run there.
//
//  At the live edge (or without a window) live TV keeps its map: left opens the
//  channel browser, right recalls the last channel, up/down surf. Paused or
//  behind live, left/right skip inside the window instead; up/down still surf.
//

import Foundation

nonisolated enum TimeshiftRemoteAction: Equatable {
    case showControls
    case openChannelBrowser
    /// Up/down surf, right recalls the last channel.
    case switchChannel
    case skipBack
    case skipForward
    /// A forward skip that would reach the edge goes all the way to it.
    case jumpToLive

    /// The live window as the move handler sees it.
    nonisolated struct Window: Equatable {
        let isPaused: Bool
        let isAtEdge: Bool
        let behindLive: Double
    }

    /// `window` is nil when the session has none, which keeps today's map.
    static func action(
        for direction: RemoteDirectionGate.Direction,
        isLive: Bool,
        window: Window?,
        skipSeconds: Double
    ) -> TimeshiftRemoteAction {
        guard isLive else { return .showControls }
        if let window, window.isPaused || !window.isAtEdge {
            switch direction {
            case .left:
                return .skipBack
            case .right:
                return window.isAtEdge || window.behindLive <= skipSeconds ? .jumpToLive : .skipForward
            case .up, .down:
                return .switchChannel
            }
        }
        switch direction {
        case .left: return .openChannelBrowser
        case .right, .up, .down: return .switchChannel
        }
    }

    /// With the controls up and a window, the scrub bar sits above the control
    /// row, so an up from the row or a down from the bar is the focus engine's
    /// move and must not surf. tvOS doesn't promise whether the move command
    /// arrives before or after that focus change, so a move right after a
    /// focus change counts as the focus engine's as well. Without a window
    /// every vertical move surfs, as before.
    static func controlsShownSurfs(
        _ direction: RemoteDirectionGate.Direction,
        hasWindow: Bool,
        focusOnScrubber: Bool,
        focusJustMoved: Bool
    ) -> Bool {
        switch direction {
        case .left, .right:
            return false
        case .up, .down:
            guard hasWindow else { return true }
            guard !focusJustMoved else { return false }
            return direction == .up ? focusOnScrubber : !focusOnScrubber
        }
    }
}
