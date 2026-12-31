import SwiftUI

/// The end-of-episode "Next Up" affordances, layered above the active engine's
/// own controls by `PlayerEpisodeOverlays`.
///
/// - On iOS / macOS / visionOS: presents the sleek 10-second
///   `NextEpisodeCountdownCard` starting at the credits marker (when available)
///   or the final ~35 seconds of the episode, with thumbnail, S/E label, title,
///   smooth 10→0 progress ring/bar, Play Now, and Cancel.
/// - On tvOS: keeps the focused `TVGlassButtonStyle` Next Episode button and
///   end-of-stream auto-advance.
///
/// Reads the high-frequency `PlaybackClock`, so it remains a small leaf view.
struct PlayerNextUpOverlay: View {
    let nextMedia: PlayableMedia
    let clock: PlaybackClock
    let controlsVisible: Bool
    let outro: IntroSegments.Segment?
    let link: PlayerEpisodeOverlayLink
    let onPlayNext: (PlayableMedia) -> Void
    var onCompleteCurrentItem: (() -> Void)?

    @AppStorage(PlayerSettings.Playback.autoPlayNextKey)
    private var autoPlayNext = PlayerSettings.Playback.autoPlayNextDefault
    @AppStorage(PlayerSettings.Playback.showNextEpisodeButtonKey)
    private var showNextButton = PlayerSettings.Playback.showNextEpisodeButtonDefault

    @State private var didAutoAdvance = false
    @State private var cancelled = false
    @State private var premium = PremiumManager.shared

    #if os(tvOS)
        @FocusState private var buttonFocused: Bool
        @State private var dismissed = false
    #endif

    @Environment(\.playerIsCompactFrame) private var isCompactFrame

    var body: some View {
        Group {
            if showsCardOrButton {
                overlayContent
                    .transition(.opacity.combined(with: .move(edge: .trailing)))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        .allowsHitTesting(showsCardOrButton)
        .animation(.easeInOut(duration: 0.25), value: showsCardOrButton)
        .onChange(of: shouldAutoAdvance) { _, advance in
            guard advance, !didAutoAdvance else { return }
            advanceToNext()
        }
        .onChange(of: nextMedia.id) { _, _ in
            didAutoAdvance = false
            cancelled = false
            #if os(tvOS)
                dismissed = false
            #endif
        }
        #if os(tvOS)
        .onChange(of: showsCardOrButton, initial: true) { _, shows in
            link.claimFocus(.nextEpisode, shows)
            if shows { Task { @MainActor in buttonFocused = true } }
        }
        .onDisappear { link.claimFocus(.nextEpisode, false) }
        #endif
    }

    // MARK: - Gating

    private var countdownWindow: (start: TimeInterval, advanceAt: TimeInterval)? {
        NextEpisodeTiming.window(outro: outro, duration: clock.duration)
    }

    private var remainingCountdown: TimeInterval {
        guard let window = countdownWindow else { return 0 }
        return min(NextEpisodeTiming.countdownDuration, max(0, window.advanceAt - clock.current))
    }

    #if os(tvOS)
        private var fraction: Double {
            guard clock.duration > 0 else { return 0 }
            return min(max(clock.current / clock.duration, 0), 1)
        }

        private var isArmed: Bool {
            guard let armTime = OutroTrigger.armTime(outro: outro, duration: clock.duration) else {
                return false
            }
            return clock.current >= armTime
        }
    #endif

    private var showsCardOrButton: Bool {
        #if os(tvOS)
            guard premium.isPremium, showNextButton, !controlsVisible, clock.current > 0, isArmed else {
                return false
            }
            return !dismissed
        #else
            guard premium.isPremium, autoPlayNext, !cancelled, !didAutoAdvance,
                  clock.current > 0, let window = countdownWindow
            else { return false }
            return clock.current >= window.start && clock.current < window.advanceAt
        #endif
    }

    private var shouldAutoAdvance: Bool {
        guard premium.isPremium, autoPlayNext, !cancelled, !didAutoAdvance,
              clock.duration > 1, clock.current > 0
        else { return false }
        #if os(tvOS)
            let remaining = clock.duration - clock.current
            return remaining <= 3 || fraction >= 0.995
        #else
            guard let window = countdownWindow else { return false }
            return clock.current >= window.advanceAt
        #endif
    }

    private func advanceToNext() {
        guard !didAutoAdvance else { return }
        didAutoAdvance = true
        onCompleteCurrentItem?()
        onPlayNext(nextMedia)
    }

    // MARK: - Content

    #if !os(tvOS)
        private var bottomInset: CGFloat {
            let resting: CGFloat = isCompactFrame ? 12 : 32
            guard controlsVisible else { return resting }
            return max(resting, link.controlsBarHeight + 16)
        }
    #endif

    @ViewBuilder
    private var overlayContent: some View {
        #if os(tvOS)
            Button { advanceToNext() } label: {
                HStack(spacing: 18) {
                    Image(systemName: "play.fill")
                        .font(.system(size: 26, weight: .semibold))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Next Episode")
                            .font(.system(size: 24, weight: .semibold))
                        if let subtitle = nextMedia.subtitle, !subtitle.isEmpty {
                            Text(subtitle)
                                .font(.system(size: 19))
                                .opacity(0.7)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 26)
            }
            .buttonStyle(TVGlassButtonStyle())
            .focused($buttonFocused)
            .frame(width: 460)
            .padding(.trailing, 80)
            .padding(.bottom, 60)
            .onExitCommand { dismissed = true }
        #else
            NextEpisodeCountdownCard(
                nextMedia: nextMedia,
                remaining: remainingCountdown,
                onPlayNow: { advanceToNext() },
                onCancel: { cancelled = true }
            )
            .padding(.trailing, isCompactFrame ? 12 : 24)
            .padding(.bottom, bottomInset)
            .animation(.easeInOut(duration: 0.2), value: bottomInset)
        #endif
    }
}
