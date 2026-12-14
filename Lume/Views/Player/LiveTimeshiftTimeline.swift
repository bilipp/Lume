//
//  LiveTimeshiftTimeline.swift
//  Lume
//
//  The scrubber over a live session's rewind window, with how far behind
//  live the picture is and the way back to the live edge.
//

import SwiftUI

/// How far behind live the picture is, as the timeline says it.
nonisolated enum LiveTimeshiftLabel {
    /// Gaps shorter than this read as live: the engine never sits exactly on
    /// the edge, and a label flickering between "Live" and "1 sec" is noise.
    static let liveTolerance: Double = 3

    static func isLive(_ window: LiveTimeshiftWindow) -> Bool {
        window.isAtEdge || window.behindLive < liveTolerance
    }

    /// "4 min", "1 hr, 5 min", "45 sec": whole minutes once past a minute,
    /// so the label doesn't tick every second while paused.
    static func duration(
        _ seconds: Double,
        width: Duration.UnitsFormatStyle.UnitWidth = .abbreviated,
        locale: Locale = .autoupdatingCurrent
    ) -> String {
        let whole = seconds.isFinite ? max(0, Int(seconds)) : 0
        let shown = whole >= 60 ? whole / 60 * 60 : whole
        let units: Set<Duration.UnitsFormatStyle.Unit> = whole >= 60 ? [.hours, .minutes] : [.seconds]
        return Duration.seconds(shown)
            .formatted(.units(allowed: units, width: width).locale(locale))
    }

    /// "4 min behind live"; nil at the live edge.
    static func behindLive(
        _ window: LiveTimeshiftWindow,
        width: Duration.UnitsFormatStyle.UnitWidth = .abbreviated,
        locale: Locale = .autoupdatingCurrent
    ) -> String? {
        guard !isLive(window) else { return nil }
        let text = duration(window.behindLive, width: width, locale: locale)
        return String(localized: "\(text) behind live", locale: locale)
    }

    /// The scrubber's spoken value: "4 minutes behind live" or "Live".
    static func accessibilityValue(_ window: LiveTimeshiftWindow, locale: Locale = .autoupdatingCurrent) -> String {
        behindLive(window, width: .wide, locale: locale) ?? String(localized: "Live", locale: locale)
    }
}

#if !os(tvOS)

    /// The live counterpart of `PlaybackTimeline`. Reads the ~10 Hz window
    /// itself, so its ticks invalidate only this leaf, never the overlay.
    struct LiveTimeshiftTimeline: View {
        let state: LiveTimeshiftState
        /// Gets a target already clamped to the window.
        var onSeek: (Double) -> Void
        var onJumpToLive: () -> Void
        /// Brackets a drag, so the overlay can hold its hide timer.
        var onEditingChanged: (Bool) -> Void = { _ in }

        @State private var isScrubbing = false
        @State private var scrubPosition: Double = 0
        /// Shown until the window catches up with a committed seek, so the
        /// thumb doesn't jump back to the old position for a tick.
        @State private var pendingTarget: Double?

        var body: some View {
            if let window = state.window {
                content(window)
                    .timelineLayoutDirection()
                    .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            }
        }

        private func content(_ window: LiveTimeshiftWindow) -> some View {
            VStack(spacing: 4) {
                slider(window)
                HStack {
                    if let behind = LiveTimeshiftLabel.behindLive(displayWindow(window)) {
                        Text(behind)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.white.opacity(0.85))
                            .contentTransition(.numericText())
                            .lineLimit(1)
                            .accessibilityHidden(true)
                    }
                    Spacer(minLength: 8)
                    liveBadge(isLive: LiveTimeshiftLabel.isLive(window))
                }
                .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
            }
        }

        private func slider(_ window: LiveTimeshiftWindow) -> some View {
            let lower = window.range.lowerBound
            let upper = max(window.range.upperBound, lower + 1)
            return Slider(
                value: Binding(
                    get: { displayPosition(window) },
                    set: { scrubPosition = $0 }
                ),
                in: lower ... upper,
                onEditingChanged: { editing in
                    if editing {
                        scrubPosition = displayPosition(window)
                    } else {
                        commit(window.clamp(seek: scrubPosition))
                    }
                    isScrubbing = editing
                    onEditingChanged(editing)
                }
            )
            .tint(.white)
            .accessibilityLabel("Playback Position")
            .accessibilityValue(LiveTimeshiftLabel.accessibilityValue(displayWindow(window)))
            .accessibilityAdjustableAction { direction in
                let step = Double(PlayerSkipInterval.stored().seconds)
                let from = displayPosition(window)
                switch direction {
                case .increment: commit(window.clamp(seek: from + step))
                case .decrement: commit(window.clamp(seek: from - step))
                @unknown default: break
                }
            }
            .task(id: pendingTarget) {
                guard pendingTarget != nil else { return }
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { return }
                pendingTarget = nil
            }
            .onChange(of: window.position) { _, position in
                if let target = pendingTarget, abs(position - target) < 1.5 {
                    pendingTarget = nil
                }
            }
        }

        @ViewBuilder
        private func liveBadge(isLive: Bool) -> some View {
            if isLive {
                badgeLabel(isLive: true)
                    .accessibilityElement(children: .combine)
            } else {
                Button(action: onJumpToLive) {
                    badgeLabel(isLive: false)
                        // A 44 pt touch target without growing the row.
                        .contentShape(Rectangle().inset(by: -12))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Jump to Live")
            }
        }

        private func badgeLabel(isLive: Bool) -> some View {
            HStack(spacing: 6) {
                Circle()
                    .fill(isLive ? Color.red : Color.white.opacity(0.5))
                    .frame(width: 7, height: 7)
                Text("LIVE")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white.opacity(isLive ? 1 : 0.85))
                if !isLive {
                    Image(systemName: "forward.end.fill")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.white.opacity(0.85))
                }
            }
            .padding(.vertical, 4)
        }

        private func commit(_ target: Double) {
            pendingTarget = target
            onSeek(target)
        }

        private func displayPosition(_ window: LiveTimeshiftWindow) -> Double {
            if isScrubbing { return scrubPosition }
            return pendingTarget ?? window.position
        }

        /// The window as the label should describe it while a scrub or a
        /// committed seek hasn't reached the engine yet.
        private func displayWindow(_ window: LiveTimeshiftWindow) -> LiveTimeshiftWindow {
            let position = displayPosition(window)
            guard position != window.position else { return window }
            return window.displayed(at: position)
        }
    }

    #Preview("Behind live") {
        let state = LiveTimeshiftState()
        state.update(LiveTimeshiftWindow(range: 0 ... 1800, liveEdge: 1800, behindLive: 240, isAtEdge: false))
        return LiveTimeshiftTimeline(state: state, onSeek: { _ in }, onJumpToLive: {})
            .padding()
            .background(.black)
    }

    #Preview("At the live edge") {
        let state = LiveTimeshiftState()
        state.update(LiveTimeshiftWindow(range: 0 ... 1800, liveEdge: 1800, behindLive: 0, isAtEdge: true))
        return LiveTimeshiftTimeline(state: state, onSeek: { _ in }, onJumpToLive: {})
            .padding()
            .background(.black)
    }

#endif
