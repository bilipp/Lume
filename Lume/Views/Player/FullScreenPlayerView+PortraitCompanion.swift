//
//  FullScreenPlayerView+PortraitCompanion.swift
//  Lume
//
//  The iOS player's layout container: the video on top and, in portrait, the
//  companion pane below it (see `PlayerPortraitLayout`).
//

import SwiftUI

/// The video frame's fullscreen button. On iPhone it turns the player to
/// landscape; on iPad, which can't be turned on request, it expands the video
/// from the split layout to the whole window for this player session and
/// collapses it back. Nil wherever the button has nothing to do.
struct PlayerFullscreenToggle: Equatable {
    /// The viewer expanded the video with the button; the window would
    /// otherwise show the split layout. On iPhone, true in the landscape the
    /// button turned the player to.
    let isExpanded: Bool
    let toggle: () -> Void

    /// `toggle` is rebuilt on every layout pass but always does the same
    /// thing, so it doesn't count; the controls redraw only when the state does.
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.isExpanded == rhs.isExpanded
    }
}

/// Tells this player's layout container that the player is closing, before
/// the orientation lock turns the phone back to portrait.
struct PlayerWillDismissAction: Equatable {
    let action: () -> Void

    func callAsFunction() {
        action()
    }

    /// Always sets the same flag, so the closure doesn't count.
    static func == (_: Self, _: Self) -> Bool {
        true
    }
}

extension EnvironmentValues {
    @Entry var playerFullscreenToggle: PlayerFullscreenToggle?
    @Entry var playerWillDismiss: PlayerWillDismissAction?
}

#if os(iOS)
    import UIKit

    /// Holds the player's video in one place for the life of the player. The
    /// video is always the container's first child and only its frame changes
    /// between the split and classic layouts, so rotating never rebuilds the
    /// engine view (a rebuild restarts the stream; see issue #364).
    struct PlayerPortraitContainer<Video: View>: View {
        let media: PlayableMedia
        let onSelect: (PlayableMedia) -> Void
        let isDismissing: Bool
        @ViewBuilder let video: Video

        @Environment(\.scenePhase) private var scenePhase
        @State private var isEnabled = PlayerSettings.Playback.portraitCompanion
        @State private var fillsScreen = WindowFillsScreenProbe.keyWindowFillsScreen
        @State private var isExpanded = false

        private var isPad: Bool {
            UIDevice.current.userInterfaceIdiom == .pad
        }

        var body: some View {
            GeometryReader { proxy in
                let available = companion(for: proxy.size)
                let isPortrait = proxy.size.height > proxy.size.width
                let companion = isExpanded ? .none : available
                let isSplit = companion != .none
                VStack(spacing: 0) {
                    video
                        .frame(
                            width: proxy.size.width,
                            height: isSplit ? proxy.size.width * 9 / 16 : proxy.size.height
                        )
                        .environment(\.playerIsCompactFrame, isSplit)
                        .environment(
                            \.playerControlsMetrics,
                            isSplit ? .fitting(height: proxy.size.width * 9 / 16) : .regular
                        )
                        .environment(\.playerFullscreenToggle, fullscreenToggle(available: available, isPortrait: isPortrait))
                    if isSplit {
                        pane(for: companion)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background {
                                Color(uiColor: .systemBackground)
                                    .ignoresSafeArea(edges: .bottom)
                            }
                    }
                }
                .frame(width: proxy.size.width, height: proxy.size.height, alignment: .top)
                .statusBarHidden(!isSplit)
                .persistentSystemOverlays(isSplit ? .automatic : .hidden)
                .onChange(of: isPortrait, initial: true) { _, isPortrait in
                    if isPortrait { PlayerOrientationLock.noteIsPortrait() }
                }
            }
            .background {
                WindowFillsScreenProbe { fills in
                    if fillsScreen != fills { fillsScreen = fills }
                }
            }
            .onAppear { isEnabled = PlayerSettings.Playback.portraitCompanion }
            .onChange(of: scenePhase) { _, phase in
                guard phase == .active else { return }
                isEnabled = PlayerSettings.Playback.portraitCompanion
            }
        }

        /// The companion the split layout would show without the expansion.
        private func companion(for size: CGSize) -> PlayerCompanionContent {
            PlayerPortraitLayout.resolve(
                size: size,
                fillsScreen: fillsScreen,
                isPad: isPad,
                isEnabled: isEnabled,
                contentRef: media.contentRef,
                isDismissing: isDismissing,
                isExpanded: false
            )
        }

        /// Offered while the split layout would apply without the expansion,
        /// and on an iPhone the button turned to landscape, to turn it back.
        private func fullscreenToggle(available: PlayerCompanionContent, isPortrait: Bool) -> PlayerFullscreenToggle? {
            let isPad = isPad
            if !isPad, !isPortrait, isEnabled, PlayerOrientationLock.didRequestLandscape {
                return PlayerFullscreenToggle(isExpanded: true) { PlayerOrientationLock.requestPortrait() }
            }
            guard available != .none else { return nil }
            return PlayerFullscreenToggle(isExpanded: isPad && isExpanded) {
                if isPad { isExpanded.toggle() } else { PlayerOrientationLock.requestLandscape() }
            }
        }

        @ViewBuilder
        private func pane(for companion: PlayerCompanionContent) -> some View {
            switch companion {
            case .guide: PlayerCompanionGuidePane(media: media, onSelect: onSelect)
            case .episodes: PlayerCompanionEpisodesPane(media: media, onSelect: onSelect)
            case .details: PlayerCompanionDetailsPane(media: media)
            case .none: EmptyView()
            }
        }
    }

    /// Reports whether the hosting window covers its whole screen. iPad Split
    /// View, Slide Over and Stage Manager windows don't.
    private struct WindowFillsScreenProbe: UIViewRepresentable {
        let onChange: (Bool) -> Void

        /// A first answer before the probe joins a window, so a full-screen
        /// iPad opens straight into the split layout.
        static var keyWindowFillsScreen: Bool {
            let window = UIApplication.shared.connectedScenes
                .compactMap { ($0 as? UIWindowScene)?.keyWindow }
                .first
            guard let window else { return true }
            return fills(window)
        }

        static func fills(_ window: UIWindow) -> Bool {
            let screen = window.windowScene?.screen.bounds.size ?? window.bounds.size
            return window.bounds.size == screen
        }

        func makeUIView(context _: Context) -> ProbeView {
            let view = ProbeView()
            view.isUserInteractionEnabled = false
            view.isAccessibilityElement = false
            view.onChange = onChange
            return view
        }

        func updateUIView(_ view: ProbeView, context _: Context) {
            view.onChange = onChange
        }

        final class ProbeView: UIView {
            var onChange: ((Bool) -> Void)?
            private var lastReported: Bool?

            override func didMoveToWindow() {
                super.didMoveToWindow()
                report()
            }

            override func layoutSubviews() {
                super.layoutSubviews()
                report()
            }

            /// Deferred out of the layout pass, which SwiftUI may be driving.
            private func report() {
                guard let window else { return }
                let fills = WindowFillsScreenProbe.fills(window)
                guard fills != lastReported else { return }
                lastReported = fills
                Task { @MainActor [weak self] in
                    self?.onChange?(fills)
                }
            }
        }
    }
#endif
