//
//  PlayerCompactControls.swift
//  Lume
//
//  The controls the KSPlayer and engine overlays show while the video sits in
//  the small frame above the portrait companion pane. Track, aspect, quality,
//  source and record controls stay in the full-screen layout.
//

import SwiftUI

#if os(iOS)

    /// Close, PiP, cast and full screen on top; play/pause with the skip pair
    /// for VOD in the middle; the scrubber (or the live badge) at the bottom.
    struct PlayerCompactControls<Timeline: View>: View {
        let media: PlayableMedia
        let isPlaying: Bool
        let isPipSupported: Bool
        let isPipActive: Bool
        var onClose: () -> Void
        var onTogglePlay: () -> Void
        var onTogglePip: () -> Void
        var onSkip: (_ forward: Bool) -> Void
        var onResetHideTimer: () -> Void
        /// The engine's own scrubber and time labels, shown for VOD only.
        @ViewBuilder var timeline: Timeline

        var body: some View {
            ZStack {
                scrim

                VStack(spacing: 0) {
                    topBar
                    Spacer(minLength: 0)
                    transport
                    Spacer(minLength: 0)
                    bottomBar
                }
            }
        }

        private var scrim: some View {
            LinearGradient(
                stops: [
                    .init(color: .black.opacity(0.45), location: 0),
                    .init(color: .clear, location: 0.35),
                    .init(color: .clear, location: 0.6),
                    .init(color: .black.opacity(0.55), location: 1)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .allowsHitTesting(false)
        }

        private var topBar: some View {
            HStack(spacing: 8) {
                Button(action: onClose) {
                    PlayerCompactGlyph(systemName: "xmark", diameter: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close player")
                .keyboardShortcut(.escape, modifiers: [])

                if isPipSupported {
                    Button {
                        onTogglePip()
                        onResetHideTimer()
                    } label: {
                        PlayerCompactGlyph(systemName: isPipActive ? "pip.exit" : "pip.enter", diameter: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(isPipActive ? "Exit Picture in Picture" : "Picture in Picture")
                }

                Spacer(minLength: 0)

                PlayerCastButton()
                PlayerFullscreenToggleButton(onResetHideTimer: onResetHideTimer)
            }
            .padding(.horizontal, 12)
            .padding(.top, 8)
        }

        private var transport: some View {
            let interval = PlayerSkipInterval.stored()
            return HStack(spacing: 28) {
                if !media.isLive {
                    skipButton(forward: false, interval: interval)
                }

                Button(action: onTogglePlay) {
                    PlayerCompactGlyph(systemName: isPlaying ? "pause.fill" : "play.fill", diameter: 56, font: .title2)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isPlaying ? "Pause" : "Play")

                if !media.isLive {
                    skipButton(forward: true, interval: interval)
                }
            }
            .timelineLayoutDirection()
        }

        private func skipButton(forward: Bool, interval: PlayerSkipInterval) -> some View {
            Button {
                onSkip(forward)
                onResetHideTimer()
            } label: {
                PlayerCompactGlyph(
                    systemName: forward ? interval.forwardSymbol : interval.backwardSymbol,
                    diameter: 44
                )
            }
            .buttonStyle(.plain)
            .accessibilityLabel(
                forward ? Text("Skip forward \(interval.seconds) seconds") : Text("Skip back \(interval.seconds) seconds")
            )
        }

        private var bottomBar: some View {
            VStack(spacing: 0) {
                if media.isLive {
                    HStack(spacing: 7) {
                        Circle()
                            .fill(.red)
                            .frame(width: 7, height: 7)
                        Text("LIVE")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                        Spacer()
                    }
                    .shadow(color: .black.opacity(0.35), radius: 4, y: 1)
                } else {
                    timeline
                        .timelineLayoutDirection()
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
            .reportsPlayerControlsBarHeight()
        }
    }

    extension PlayerCompactControls where Timeline == PlaybackTimeline {
        /// The clock-driven timeline of the KSPlayer and engine overlays; the
        /// clock is read only by that leaf, never by this body.
        init(
            media: PlayableMedia,
            isPlaying: Bool,
            isPipSupported: Bool,
            isPipActive: Bool,
            clock: PlaybackClock,
            isSeeking: Binding<Bool>,
            seekPosition: Binding<TimeInterval>,
            onClose: @escaping () -> Void,
            onTogglePlay: @escaping () -> Void,
            onTogglePip: @escaping () -> Void,
            onSkip: @escaping (_ forward: Bool) -> Void,
            onResetHideTimer: @escaping () -> Void,
            onSliderEditingChanged: @escaping (Bool) -> Void
        ) {
            self.init(
                media: media,
                isPlaying: isPlaying,
                isPipSupported: isPipSupported,
                isPipActive: isPipActive,
                onClose: onClose,
                onTogglePlay: onTogglePlay,
                onTogglePip: onTogglePip,
                onSkip: onSkip,
                onResetHideTimer: onResetHideTimer
            ) {
                PlaybackTimeline(
                    clock: clock,
                    timeline: media.recordingTimeline,
                    isSeeking: isSeeking,
                    seekPosition: seekPosition,
                    onEditingChanged: onSliderEditingChanged
                )
            }
        }
    }

    /// Expands the video out of the compact frame (iPhone: turns to landscape;
    /// iPad: fills the window) and, on iPad, collapses it back. Outside the
    /// compact frame it shows only while the viewer's own expansion is in
    /// effect, so the classic layout never offers a button it didn't need.
    struct PlayerFullscreenToggleButton: View {
        var onResetHideTimer: () -> Void

        @Environment(\.playerFullscreenToggle) private var toggle
        @Environment(\.playerIsCompactFrame) private var isCompactFrame

        var body: some View {
            if let toggle, isCompactFrame || toggle.isExpanded {
                Button {
                    toggle.toggle()
                    onResetHideTimer()
                } label: {
                    PlayerCompactGlyph(
                        systemName: toggle.isExpanded
                            ? "arrow.down.right.and.arrow.up.left"
                            : "arrow.up.left.and.arrow.down.right",
                        diameter: 44
                    )
                }
                .buttonStyle(.plain)
                .accessibilityLabel(toggle.isExpanded ? "Exit Full Screen" : "Full Screen")
            }
        }
    }

    /// A white glyph in an interactive Liquid Glass circle, matching the
    /// overlays' standalone controls.
    private struct PlayerCompactGlyph: View {
        let systemName: String
        let diameter: CGFloat
        var font: Font = .body

        var body: some View {
            Image(systemName: systemName)
                .symbolReplaceTransition(value: systemName)
                .font(font.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: diameter, height: diameter)
                .contentShape(Circle())
                .glassEffectCompat(.regularInteractive, in: Circle())
        }
    }

#endif
