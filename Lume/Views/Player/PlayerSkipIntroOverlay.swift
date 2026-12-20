import SwiftUI

/// In-player "Skip Intro" / "Skip Recap" affordance, layered above the active
/// engine's own controls by each engine view (mirroring `PlayerNextUpOverlay`,
/// so it can see whether the controls are showing and keep focus sane on tvOS).
///
/// A focused button fades in whenever the playhead sits inside a known intro or
/// recap window (data from `IntroDBClient`) and seeks just past it on activation.
/// There is deliberately no "Skip Outro" button: end-credits handling stays
/// with the existing Next Episode button and auto-advance, so the two
/// affordances never overlap. IntroDB's outro window is still used — it refines
/// when `PlayerNextUpOverlay` arms, it does not add a button here.
///
/// Reads the high-frequency `PlaybackClock`, so it re-renders on each tick — a
/// deliberately small leaf (like the scrubber) that never lifts that dependency
/// up into the engine view. Only mounted by the engine view when segments exist.
struct PlayerSkipIntroOverlay: View {
    let segments: IntroSegments
    /// The shared playback clock. Read here (and only here) so ticking it
    /// invalidates just this overlay, not the engine view above it.
    let clock: PlaybackClock
    /// Whether the engine's own controls overlay is currently showing. On tvOS
    /// the button hides while the controls are up, so the two don't fight for
    /// focus. Elsewhere it stays and moves up above the controls' bottom bar:
    /// macOS raises the controls whenever the pointer moves, so a button that
    /// hid with them could never be clicked.
    let controlsVisible: Bool
    /// Carries the controls' bottom-bar height the button clears (iOS / macOS
    /// / visionOS), and tells the tvOS host the button wants focus, so hiding
    /// the controls hands it here rather than to the tap-catcher underneath.
    let link: PlayerEpisodeOverlayLink
    /// Seeks the underlying player to an absolute time, in seconds.
    let onSeek: (TimeInterval) -> Void

    /// The viewer's "Show Skip Intro Button" preference. Enforced here rather
    /// than at the fetch site: the same `IntroSegments` value also carries the
    /// outro window that `PlayerNextUpOverlay` arms on, so the host fetches it
    /// whenever *either* affordance is enabled. Gating the button on the fetch
    /// alone would resurrect it for anyone who turned it off but kept the Next
    /// Episode button on. Safe as an `@AppStorage` because this is a leaf —
    /// the player tree above it never re-renders on a toggle.
    @AppStorage(PlayerSettings.Playback.showSkipIntroButtonKey)
    private var showSkipIntroButton = PlayerSettings.Playback.showSkipIntroButtonDefault

    /// Always false off iOS. The compact frame has no room above its controls,
    /// so there the button gives way to them, as on tvOS.
    @Environment(\.playerIsCompactFrame) private var isCompactFrame

    #if os(tvOS)
        @FocusState private var buttonFocused: Bool
        /// Set when the viewer presses Menu on the button, so it stays dismissed
        /// for the current segment rather than reappearing each tick. Cleared
        /// when the segments change (a new episode swaps in).
        @State private var dismissedSegment: ActiveSegment?
    #endif

    private let minimumDuration = IntroSegments.minimumUsableDuration

    private enum Kind: Equatable { case intro, recap }

    private struct ActiveSegment: Equatable {
        let kind: Kind
        let segment: IntroSegments.Segment
    }

    var body: some View {
        Group {
            if let visibleSegment {
                skipButton(for: visibleSegment)
                    .transition(.opacity.combined(with: .move(edge: .trailing)))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        .allowsHitTesting(visibleSegment != nil)
        .animation(.easeInOut(duration: 0.25), value: visibleSegment)
        #if os(tvOS)
            .onChange(of: visibleSegment, initial: true) { _, value in
                link.claimFocus(.skipIntro, value != nil)
                // Pull focus onto the button the moment it appears — including
                // when the controls hide over it — so the viewer can skip with a
                // single Select.
                if value != nil { Task { @MainActor in buttonFocused = true } }
            }
            .onDisappear { link.claimFocus(.skipIntro, false) }
            .onChange(of: segments) { _, _ in
                dismissedSegment = nil
            }
        #endif
    }

    // MARK: - Gating

    /// The segment the button is actually showing for — the one under the
    /// playhead, after the setting, dismissal and controls gates. The setting is
    /// checked before the clock is read, so a viewer with the button off records
    /// no dependency on the 10 Hz `PlaybackClock` at all.
    private var visibleSegment: ActiveSegment? {
        guard showSkipIntroButton, let active, showsButton(for: active) else { return nil }
        return active
    }

    /// The segment the playhead currently sits inside, or `nil` when between or
    /// outside segments. A recap takes precedence over an intro when both windows
    /// would match (some shows tag a "previously on" recap ahead of the titles).
    private var active: ActiveSegment? {
        let now = clock.current
        guard now > 0 else { return nil }
        if let recap = segments.recap, contains(recap, now) {
            return ActiveSegment(kind: .recap, segment: recap)
        }
        if let intro = segments.intro, contains(intro, now) {
            return ActiveSegment(kind: .intro, segment: intro)
        }
        return nil
    }

    private func contains(_ segment: IntroSegments.Segment, _ time: TimeInterval) -> Bool {
        segment.duration >= minimumDuration && time >= segment.start && time < segment.end
    }

    private func showsButton(for active: ActiveSegment) -> Bool {
        #if os(tvOS)
            if dismissedSegment == active { return false }
            // Hide while the controls own focus; they hand it back on hiding.
            return !controlsVisible
        #else
            return !(isCompactFrame && controlsVisible)
        #endif
    }

    private func label(for kind: Kind) -> LocalizedStringKey {
        kind == .recap ? "Skip Recap" : "Skip Intro"
    }

    private func skip(_ active: ActiveSegment) {
        onSeek(active.segment.end)
    }

    // MARK: - Button

    #if !os(tvOS)
        /// Clear of the controls' bottom bar while it shows, otherwise the
        /// usual inset from the bottom edge.
        private var bottomInset: CGFloat {
            let resting: CGFloat = isCompactFrame ? 12 : 40
            guard controlsVisible else { return resting }
            return max(resting, link.controlsBarHeight + 12)
        }
    #endif

    @ViewBuilder
    private func skipButton(for active: ActiveSegment) -> some View {
        #if os(tvOS)
            // Matches `PlayerNextUpOverlay`'s tvOS button verbatim (glass style,
            // 26pt leading glyph, trailing Spacer + fixed 460pt width) so the two
            // in-player affordances are visually identical.
            Button { skip(active) } label: {
                HStack(spacing: 18) {
                    Image(systemName: "forward.fill")
                        .font(.system(size: 26, weight: .semibold))
                    Text(label(for: active.kind))
                        .font(.system(size: 24, weight: .semibold))
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 26)
            }
            .buttonStyle(TVGlassButtonStyle())
            .focused($buttonFocused)
            .frame(width: 460)
            .padding(.trailing, 80)
            .padding(.bottom, 60)
            // Menu on the button dismisses it for this segment (focus falls back
            // to the player) rather than closing the player outright.
            .onExitCommand { dismissedSegment = active }
        #else
            Button { skip(active) } label: {
                HStack(spacing: 8) {
                    Image(systemName: "forward.fill")
                        .font(.system(size: 15, weight: .semibold))
                    Text(label(for: active.kind))
                        .font(.subheadline.weight(.semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, isCompactFrame ? 14 : 18)
                .padding(.vertical, isCompactFrame ? 8 : 12)
                .contentShape(Capsule())
                .glassEffectCompat(.regularInteractive, in: Capsule())
            }
            .buttonStyle(.plain)
            .padding(.trailing, isCompactFrame ? 12 : 20)
            .padding(.bottom, bottomInset)
            .animation(.easeInOut(duration: 0.2), value: bottomInset)
        #endif
    }
}
