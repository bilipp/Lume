//
//  TVLiveTimeshiftScrubber.swift
//  Lume
//
//  The tvOS player's leaves over a live rewind window: the focusable bar with
//  how far behind live the picture is, and the Jump to Live transport button.
//  Both read the ~10 Hz window themselves, so its ticks invalidate only them,
//  never `TVPlayerControlsOverlay`.
//

#if os(tvOS)

    import SwiftUI

    /// The live counterpart of the VOD scrub bar. Select enters scrub mode,
    /// left/right then step by the skip interval, a second select commits; the
    /// overlay owns that state and passes the target in.
    struct TVLiveTimeshiftScrubber: View {
        let state: LiveTimeshiftState
        let isScrubbing: Bool
        let scrubTarget: Double
        var focus: FocusState<TVPlayerFocus?>.Binding
        let onToggleScrub: () -> Void

        var body: some View {
            if let window = state.window {
                let shown = displayWindow(window)
                VStack(spacing: 6) {
                    Button { onToggleScrub() } label: { Color.clear }
                        .buttonStyle(TVScrubBarStyle(
                            fraction: Self.fraction(of: shown.position, in: window),
                            isScrubbing: isScrubbing,
                            liveEdgeFraction: Self.fraction(of: window.liveEdge, in: window)
                        ))
                        .focused(focus, equals: .scrubber)
                        .accessibilityLabel("Playback Position")
                        .accessibilityValue(LiveTimeshiftLabel.accessibilityValue(shown))

                    HStack {
                        if let behind = LiveTimeshiftLabel.behindLive(shown) {
                            Text(behind)
                                .foregroundStyle(.white)
                                .contentTransition(.numericText())
                                .accessibilityHidden(true)
                        }
                        Spacer()
                        liveBadge(isLive: LiveTimeshiftLabel.isLive(shown))
                    }
                    .font(.system(size: 22, weight: .medium).monospacedDigit())
                    .lineLimit(1)
                }
            }
        }

        private func liveBadge(isLive: Bool) -> some View {
            HStack(spacing: 8) {
                Circle()
                    .fill(isLive ? Color.red : Color.white.opacity(0.5))
                    .frame(width: 10, height: 10)
                Text("LIVE")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(.white.opacity(isLive ? 1 : 0.7))
            }
            .accessibilityElement(children: .combine)
        }

        /// While scrubbing, the label describes the target, not the picture.
        private func displayWindow(_ window: LiveTimeshiftWindow) -> LiveTimeshiftWindow {
            guard isScrubbing else { return window }
            return window.displayed(at: window.clamp(seek: scrubTarget))
        }

        /// The bar spans the oldest kept point through the live edge.
        private static func fraction(of time: Double, in window: LiveTimeshiftWindow) -> Double {
            let lower = window.range.lowerBound
            let span = max(window.range.upperBound, window.liveEdge) - lower
            guard span > 0, time.isFinite else { return 1 }
            return min(max((time - lower) / span, 0), 1)
        }
    }

    /// Shown in the transport row only while the picture is behind live.
    struct TVJumpToLiveButton: View {
        let state: LiveTimeshiftState
        var focus: FocusState<TVPlayerFocus?>.Binding
        let action: () -> Void

        private var isBehind: Bool {
            state.window.map { !LiveTimeshiftLabel.isLive($0) } ?? false
        }

        var body: some View {
            if isBehind {
                Button(action: action) {
                    Image(systemName: "forward.end.fill")
                }
                .buttonStyle(TVPlayerCircleButtonStyle())
                .focused(focus, equals: .jumpToLive)
                .accessibilityLabel("Jump to Live")
            }
        }
    }

#endif
