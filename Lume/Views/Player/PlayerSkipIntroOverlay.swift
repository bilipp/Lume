import SwiftUI

/// In-player "Skip Intro" / "Skip Recap" affordance with optional automatic
/// skipping and a 7-second Undo pill that seeks straight back to the exact
/// pre-skip timestamp and suppresses re-skipping that segment.
///
/// Layered above the active engine's controls by `PlayerEpisodeOverlays`. Reads
/// the high-frequency `PlaybackClock`, so it stays a deliberately small leaf
/// that never lifts that dependency up into the engine view.
struct PlayerSkipIntroOverlay: View {
    let segments: IntroSegments
    let clock: PlaybackClock
    let controlsVisible: Bool
    let link: PlayerEpisodeOverlayLink
    let onSeek: (TimeInterval) -> Void

    @AppStorage(PlayerSettings.Playback.showSkipIntroButtonKey)
    private var showSkipIntroButton = PlayerSettings.Playback.showSkipIntroButtonDefault
    @AppStorage(SkipSegmentSettings.autoSkipIntrosKey)
    private var autoSkipIntros = SkipSegmentSettings.autoSkipIntrosDefault

    @Environment(\.playerIsCompactFrame) private var isCompactFrame
    @State private var controller = SkipSegmentController()

    #if os(tvOS)
        @FocusState private var buttonFocused: Bool
        @State private var dismissedSegment: ActiveSegment?
    #endif

    private let minimumDuration = IntroSegments.minimumUsableDuration

    private struct ActiveSegment: Equatable {
        let kind: SkipSegmentController.Kind
        let segment: IntroSegments.Segment
    }

    private var segmentsSignature: String {
        let intro = segments.intro.map { "\($0.start)-\($0.end)" } ?? ""
        let recap = segments.recap.map { "\($0.start)-\($0.end)" } ?? ""
        return "\(intro)|\(recap)"
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            if let undoNotice = controller.activeUndo {
                undoPill(for: undoNotice)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            } else if let visibleSegment {
                skipButton(for: visibleSegment)
                    .transition(.opacity.combined(with: .move(edge: .trailing)))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        .allowsHitTesting(controller.activeUndo != nil || visibleSegment != nil)
        .animation(.easeInOut(duration: 0.25), value: visibleSegment)
        .animation(.easeInOut(duration: 0.25), value: controller.activeUndo?.id)
        .onChange(of: segmentsSignature, initial: true) { _, signature in
            controller.resetIfNeeded(for: signature)
            #if os(tvOS)
                dismissedSegment = nil
            #endif
        }
        .onChange(of: autoSkipIntros ? active : nil, initial: true) { _, current in
            guard let current else { return }
            controller.evaluateAutoSkip(
                kind: current.kind,
                segment: current.segment,
                currentTime: clock.current,
                duration: clock.duration,
                autoSkipEnabled: autoSkipIntros,
                onSeek: onSeek
            )
        }
        .onDisappear {
            controller.dismissUndo()
            #if os(tvOS)
                link.claimFocus(.skipIntro, false)
            #endif
        }
        #if os(tvOS)
        .onChange(of: visibleSegment, initial: true) { _, value in
            link.claimFocus(.skipIntro, value != nil)
            if value != nil { Task { @MainActor in buttonFocused = true } }
        }
        #endif
    }

    // MARK: - Gating

    private var visibleSegment: ActiveSegment? {
        guard showSkipIntroButton, let active, showsButton(for: active) else { return nil }
        return active
    }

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
            return !controlsVisible
        #else
            return !(isCompactFrame && controlsVisible)
        #endif
    }

    private func skip(_ active: ActiveSegment) {
        controller.performSkip(
            kind: active.kind,
            segment: active.segment,
            from: clock.current,
            onSeek: onSeek
        )
    }

    // MARK: - Layout

    #if !os(tvOS)
        private var bottomInset: CGFloat {
            let resting: CGFloat = isCompactFrame ? 12 : 40
            guard controlsVisible else { return resting }
            return max(resting, link.controlsBarHeight + 12)
        }
    #endif

    // MARK: - Skip Button

    @ViewBuilder
    private func skipButton(for active: ActiveSegment) -> some View {
        #if os(tvOS)
            Button { skip(active) } label: {
                HStack(spacing: 18) {
                    Image(systemName: "forward.fill")
                        .font(.system(size: 26, weight: .semibold))
                    Text(active.kind.skipLabel)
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
            .onExitCommand { dismissedSegment = active }
        #else
            Button { skip(active) } label: {
                HStack(spacing: 8) {
                    Image(systemName: "forward.fill")
                        .font(.system(size: 14, weight: .semibold))
                    Text(active.kind.skipLabel)
                        .font(.subheadline.weight(.semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, isCompactFrame ? 14 : 18)
                .padding(.vertical, isCompactFrame ? 8 : 11)
                .contentShape(Capsule())
                .glassEffectCompat(.regularInteractive, in: Capsule())
            }
            .buttonStyle(.plain)
            .padding(.trailing, isCompactFrame ? 12 : 24)
            .padding(.bottom, bottomInset)
            .animation(.easeInOut(duration: 0.2), value: bottomInset)
        #endif
    }

    // MARK: - Undo Pill

    @ViewBuilder
    private func undoPill(for notice: SkipSegmentController.SkippedNotice) -> some View {
        #if os(tvOS)
            Button { controller.undo(onSeek: onSeek) } label: {
                HStack(spacing: 14) {
                    Image(systemName: "arrow.uturn.backward")
                        .font(.system(size: 22, weight: .semibold))
                    Text(notice.kind.skippedToastLabel)
                        .font(.system(size: 22, weight: .medium))
                    Text("·")
                        .opacity(0.5)
                    Text("Undo")
                        .font(.system(size: 22, weight: .bold))
                }
                .padding(.horizontal, 26)
            }
            .buttonStyle(TVGlassButtonStyle())
            .padding(.trailing, 80)
            .padding(.bottom, 60)
        #else
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                    Text(notice.kind.skippedToastLabel)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white.opacity(0.92))
                    Rectangle()
                        .fill(.white.opacity(0.22))
                        .frame(width: 1, height: 14)
                    Button {
                        controller.undo(onSeek: onSeek)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "arrow.uturn.backward")
                                .font(.system(size: 12, weight: .bold))
                            Text("Undo")
                                .font(.subheadline.weight(.semibold))
                        }
                        .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)

                // Subtle 7-second depleting progress strip
                TimelineView(.animation(minimumInterval: 0.1)) { timeline in
                    let elapsed = timeline.date.timeIntervalSince(notice.shownAt)
                    let fraction = max(0, min(1, 1 - elapsed / SkipSegmentController.undoDuration))
                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            Color.clear
                            Color.accentColor.opacity(0.85)
                                .frame(width: proxy.size.width * fraction)
                        }
                    }
                }
                .frame(height: 2)
            }
            .background(.black.opacity(0.76), in: Capsule())
            .clipShape(Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.16), lineWidth: 0.6))
            .shadow(color: .black.opacity(0.4), radius: 14, y: 6)
            .padding(.trailing, isCompactFrame ? 12 : 24)
            .padding(.bottom, bottomInset)
            .animation(.easeInOut(duration: 0.2), value: bottomInset)
            .id(notice.id)
        #endif
    }
}
