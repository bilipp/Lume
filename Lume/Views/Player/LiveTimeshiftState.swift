import Foundation
import Observation

/// The live session's rewind window, updated about ten times a second while
/// it moves. Like `PlaybackClock`, only leaf views (the scrubber, the
/// behind-live label) may read `window`: an overlay body that reads it
/// re-renders on every tick, which flickers an open `Menu` and cancels taps.
/// Nil when the session has no window, which keeps today's live-only UI.
@Observable
final class LiveTimeshiftState {
    private(set) var window: LiveTimeshiftWindow?
    /// Whether `window` is set. Changes only when a window appears or goes,
    /// so an overlay body may read this one to pick its controls.
    private(set) var hasWindow = false
    /// A short message about the window the viewer should see once; the
    /// notice leaf clears it after showing it.
    var notice: LiveTimeshiftNotice?

    /// Assigns only on an actual change.
    func update(_ newWindow: LiveTimeshiftWindow?) {
        if newWindow != window {
            window = newWindow
        }
        if hasWindow != (newWindow != nil) {
            hasWindow = newWindow != nil
        }
    }

    /// Replaces the notice on screen; nil takes it down.
    func post(_ kind: LiveTimeshiftNotice.Kind?) {
        if let kind {
            notice = LiveTimeshiftNotice(kind: kind)
        } else if notice != nil {
            notice = nil
        }
    }
}

/// Why the picture isn't where the viewer left it.
nonisolated struct LiveTimeshiftNotice: Equatable, Identifiable {
    nonisolated enum Kind: Equatable {
        /// A reload dropped the window while the viewer was behind live.
        case returnedToLive
        /// The pause outlasted the window: playback resumed at the oldest
        /// point still kept, this many minutes later than where it paused.
        case skipped(minutes: Int)
    }

    let id = UUID()
    let kind: Kind

    var message: String {
        switch kind {
        case .returnedToLive:
            String(localized: "Playback returned to live")
        case let .skipped(minutes):
            String(localized: "Skipped \(minutes) min")
        }
    }

    var systemImage: String {
        switch kind {
        case .returnedToLive: "dot.radiowaves.left.and.right"
        case .skipped: "forward.end"
        }
    }

    /// Whole minutes for a skip of `seconds`, at least one; nil when nothing
    /// worth telling was skipped.
    static func skippedMinutes(for seconds: Double) -> Int? {
        guard seconds.isFinite, seconds >= 1 else { return nil }
        return max(1, Int((seconds / 60).rounded()))
    }
}
