//
//  LiveTimeshiftWindow.swift
//  Lume
//
//  The rewindable stretch of a live session, on the session's time axis. Only
//  an engine that keeps its own live recording reports one; a live session
//  without a window has nothing to seek in and keeps today's live-only UI.
//

import Foundation
#if !os(visionOS)
    import LumeAetherBridge
#endif

nonisolated struct LiveTimeshiftWindow: Equatable {
    /// The playable range: oldest point still kept through the newest one
    /// that can be played. Seeks and skips never leave it.
    let range: ClosedRange<Double>
    /// The newest moment of the broadcast received so far.
    let liveEdge: Double
    /// Where the picture is, inside `range`.
    let position: Double
    /// Seconds behind `liveEdge`; 0 at the edge.
    let behindLive: Double
    let isAtEdge: Bool

    init(range: ClosedRange<Double>, liveEdge: Double, behindLive: Double, isAtEdge: Bool) {
        let behind = max(0, behindLive.isFinite ? behindLive : 0)
        self.range = range
        self.liveEdge = liveEdge
        self.behindLive = behind
        position = min(max(liveEdge - behind, range.lowerBound), range.upperBound)
        self.isAtEdge = isAtEdge
    }

    /// `target` pulled into the playable range.
    func clamp(seek target: Double) -> Double {
        guard target.isFinite else { return position }
        return min(max(target, range.lowerBound), range.upperBound)
    }

    /// The window with the picture at `position`, for describing a scrub or a
    /// seek the engine hasn't reported yet.
    func displayed(at position: Double) -> LiveTimeshiftWindow {
        let behind = max(0, liveEdge - position)
        return LiveTimeshiftWindow(
            range: range,
            liveEdge: liveEdge,
            behindLive: behind,
            isAtEdge: behind < LiveTimeshiftLabel.liveTolerance
        )
    }
}

#if !os(visionOS)
    nonisolated extension LiveTimeshiftWindow {
        init?(_ window: LumeAetherLiveWindow) {
            guard window.lowerBound.isFinite, window.upperBound.isFinite,
                  window.lowerBound <= window.upperBound
            else { return nil }
            self.init(
                range: window.lowerBound ... window.upperBound,
                liveEdge: window.liveEdge,
                behindLive: window.behindLiveSeconds,
                isAtEdge: window.isAtLiveEdge
            )
        }
    }
#endif
