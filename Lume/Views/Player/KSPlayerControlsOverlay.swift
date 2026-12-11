import AVFoundation
import Combine
import KSPlayer
import SwiftData
import SwiftUI

// MARK: - Controls Overlay (iOS / macOS)

// Native iOS-style controls for the KSPlayer engine on iOS / macOS, matching
// the VLCKit overlay: a center transport cluster (skip · large play/pause ·
// skip) in Liquid Glass, a title block paired with a grouped glass pill of
// track controls (subtitles · speed · aspect), and a clean full-width
// scrubber. tvOS uses the shared `TVPlayerControlsOverlay` instead (see
// `KSPlayerEngineView.tvBody`).
#if !os(tvOS)
    @available(iOS 16.0, macOS 13.0, *)
    struct KSPlayerControlsOverlay: View {
        @ObservedObject var coordinator: KSVideoPlayer.Coordinator
        let media: PlayableMedia
        @Binding var isPlaying: Bool
        @Binding var isSeeking: Bool
        @Binding var seekPosition: TimeInterval
        /// The 10 Hz playback clock. Deliberately the `@Observable` object, not
        /// `$clock.current` bindings: reading a tick-driven value in this body
        /// would re-render the whole overlay — and an open `Menu` whose host
        /// keeps re-rendering flickers its items and cancels in-flight taps
        /// (the audio/subtitle pickers were near-unusable). Only the
        /// `PlaybackTimeline` leaf reads the clock; this body must never.
        let clock: PlaybackClock
        @Binding var isPipActive: Bool
        @Binding var hideTask: Task<Void, Never>?
        var onClose: () -> Void
        var onTogglePlay: () -> Void
        var onTogglePip: () -> Void
        var onResetHideTimer: () -> Void
        var onScheduleHide: () -> Void
        /// Raises the OpenSubtitles browser. `nil` when the search isn't
        /// available for this stream, which also drops the menu entry.
        var onSearchSubtitles: (() -> Void)?
        /// Video-track snapshot for the Advanced stream-info caption. `nil`
        /// until the first frame reports usable dimensions.
        var videoInfo: PlayerVideoInfo?
        /// Previous/next stream for the transport pair, resolved once per stream
        /// by the player host. Never derived here — this body must not read the
        /// clock, and neither may the buttons.
        var itemNeighbours = PlayerItemNavigation.Neighbours.none
        /// Plays the neighbour on that side. Routed back through the host's
        /// swapper so two presses can't stack a second decoder teardown on the
        /// first.
        var onStepItem: ((PlayerMediaSwapper.Step) -> Void)?

        @Environment(\.modelContext) private var modelContext
        /// Mirrors the backing model's favorite flag; refreshed when the media
        /// changes and updated locally on toggle so the heart re-renders.
        @State private var isFavorite = false
        /// Local mirrors of `SubtitleModel`'s published track list / selection.
        /// The model can't be an `@ObservedObject` here: its `parts` (the live
        /// subtitle text) also publishes, which would re-render the overlay —
        /// and flicker an open menu — on every subtitle line. `onReceive` keeps
        /// the overlay updated exactly when the list or selection changes.
        @State private var subtitleTracks: [any SubtitleInfo] = []
        @State private var selectedSubtitle: (any SubtitleInfo)?

        var body: some View {
            PlayerControlsLayout {
                classicControls
            } compact: {
                #if os(iOS)
                    compactControls
                #endif
            }
            .task(id: media.id) {
                isFavorite = PlayerFavorites.isFavorite(for: media.contentRef, in: modelContext)
            }
            .onReceive(coordinator.subtitleModel.$subtitleInfos) { subtitleTracks = $0 }
            .onReceive(coordinator.subtitleModel.$selectedSubtitleInfo) { selectedSubtitle = $0 }
        }

        private var classicControls: some View {
            ZStack {
                scrim

                VStack(spacing: 0) {
                    topBar
                    Spacer(minLength: 0)
                    centerTransport
                    Spacer(minLength: 0)
                    bottomControls
                }
            }
        }

        #if os(iOS)
            private var compactControls: some View {
                PlayerCompactControls(
                    media: media,
                    isPlaying: isPlaying,
                    isPipSupported: true,
                    isPipActive: isPipActive,
                    clock: clock,
                    isSeeking: $isSeeking,
                    seekPosition: $seekPosition,
                    onClose: onClose,
                    onTogglePlay: onTogglePlay,
                    onTogglePip: onTogglePip,
                    onSkip: { forward in
                        let seconds = PlayerSkipInterval.stored().seconds
                        coordinator.skip(interval: forward ? seconds : -seconds)
                    },
                    onResetHideTimer: onResetHideTimer,
                    onSliderEditingChanged: onSliderEditingChanged
                )
            }
        #endif

        // MARK: - Scrim

        /// Subtle top/bottom darkening so the white glyphs and title stay
        /// legible over bright video. The glass controls carry their own
        /// legibility; this only protects the bare text.
        private var scrim: some View {
            LinearGradient(
                stops: [
                    .init(color: .black.opacity(0.45), location: 0),
                    .init(color: .clear, location: 0.28),
                    .init(color: .clear, location: 0.62),
                    .init(color: .black.opacity(0.55), location: 1)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .playerSurfaceIgnoresSafeArea()
            .allowsHitTesting(false)
        }

        // MARK: - Top Bar

        private var topBar: some View {
            HStack {
                Button(action: onClose) {
                    circleGlyph("xmark", size: 15, diameter: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close player")
                .keyboardShortcut(.escape, modifiers: [])

                pipButton

                Spacer()

                #if os(iOS)
                    PlayerFullscreenToggleButton(onResetHideTimer: onResetHideTimer)
                #endif
                PlayerCastButton()
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .macWindowButtonsInset()
        }

        private var pipButton: some View {
            Button {
                onTogglePip()
                onResetHideTimer()
            } label: {
                circleGlyph(isPipActive ? "pip.exit" : "pip.enter", size: 16, diameter: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isPipActive ? "Exit Picture in Picture" : "Picture in Picture")
        }

        // MARK: - Center Transport

        /// The episode pair turns this into a five-circle row, which is wider
        /// than a phone in portrait at the spacing the three-button row used.
        /// Close the gaps rather than let the outer buttons clip off-screen.
        private var centerTransport: some View {
            ViewThatFits(in: .horizontal) {
                transportRow(spacing: 32)
                transportRow(spacing: 12)
            }
            .timelineLayoutDirection()
        }

        private func transportRow(spacing: CGFloat) -> some View {
            HStack(spacing: spacing) {
                if itemNeighbours.axis != nil {
                    PlayerItemNavButton(
                        step: .previous,
                        neighbours: itemNeighbours,
                        onStep: { onStepItem?($0) },
                        onResetHideTimer: onResetHideTimer
                    )
                }

                if !media.isLive {
                    Button {
                        coordinator.skip(interval: -PlayerSkipInterval.stored().seconds)
                        onResetHideTimer()
                    } label: {
                        circleGlyph(PlayerSkipInterval.stored().backwardSymbol, size: 22, diameter: 60)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Skip back \(PlayerSkipInterval.stored().seconds) seconds")
                }

                Button(action: onTogglePlay) {
                    circleGlyph(
                        isPlaying ? "pause.fill" : "play.fill",
                        size: 30,
                        diameter: 76
                    )
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isPlaying ? "Pause" : "Play")

                if !media.isLive {
                    Button {
                        coordinator.skip(interval: PlayerSkipInterval.stored().seconds)
                        onResetHideTimer()
                    } label: {
                        circleGlyph(PlayerSkipInterval.stored().forwardSymbol, size: 22, diameter: 60)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Skip forward \(PlayerSkipInterval.stored().seconds) seconds")
                }

                if itemNeighbours.axis != nil {
                    PlayerItemNavButton(
                        step: .next,
                        neighbours: itemNeighbours,
                        onStep: { onStepItem?($0) },
                        onResetHideTimer: onResetHideTimer
                    )
                }
            }
        }

        // MARK: - Bottom Controls

        private var bottomControls: some View {
            VStack(spacing: 14) {
                // Above the title row, not inside it: beside the control pill the
                // chips get only the title's column and wrap one per line.
                VStack(alignment: .leading, spacing: 2) {
                    StreamInfoCaption(
                        media: media,
                        videoInfo: videoInfo,
                        engine: .ksPlayer,
                        sampler: coordinator
                    )
                    .shadow(color: .black.opacity(0.35), radius: 4, y: 1)
                    HStack(alignment: .bottom, spacing: 16) {
                        titleBlock
                        Spacer(minLength: 0)
                        secondaryControls
                    }
                }

                if media.isLive {
                    liveIndicator
                } else {
                    PlaybackTimeline(
                        clock: clock,
                        timeline: media.recordingTimeline,
                        isSeeking: $isSeeking,
                        seekPosition: $seekPosition,
                        onEditingChanged: onSliderEditingChanged
                    )
                    .timelineLayoutDirection()
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 28)
            .reportsPlayerControlsBarHeight()
        }

        private var titleBlock: some View {
            VStack(alignment: .leading, spacing: 2) {
                if let subtitle = media.subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.7))
                        .lineLimit(1)
                }
                Text(media.title)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
            }
            .shadow(color: .black.opacity(0.35), radius: 4, y: 1)
        }

        private var liveIndicator: some View {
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
        }

        // MARK: - Secondary Controls (grouped glass pill)

        private var secondaryControls: some View {
            HStack(spacing: 4) {
                if !subtitleTracks.isEmpty || onSearchSubtitles != nil {
                    subtitleMenu
                }
                if audioTracks.count > 1 {
                    audioTrackMenu
                }
                if !media.isLive {
                    playbackRateMenu
                }
                contentModeButton
                if PlayerFavorites.supportsFavorites(media.contentRef) {
                    favoriteButton
                }
                PlayerSourcesButton(onResetHideTimer: onResetHideTimer)
                PlayerQualityButton(onResetHideTimer: onResetHideTimer)
                PlayerRecordButton(media: media, onResetHideTimer: onResetHideTimer)
                PlayerVolumeControl(onResetHideTimer: onResetHideTimer)
            }
            .padding(.horizontal, 4)
            .glassEffectCompat(.regularInteractive, in: Capsule())
            .playerVolumePanelHost(onResetHideTimer: onResetHideTimer)
        }

        private var favoriteButton: some View {
            Button {
                isFavorite = PlayerFavorites.toggle(for: media.contentRef, in: modelContext)
                onResetHideTimer()
            } label: {
                pillGlyph(isFavorite ? "heart.fill" : "heart")
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isFavorite ? "In Favorites" : "Favorite")
        }

        @ViewBuilder
        private var subtitleMenu: some View {
            let hasSelection = selectedSubtitle != nil
            Menu {
                Group {
                    Button {
                        coordinator.selectSubtitle(nil)
                        onResetHideTimer()
                    } label: {
                        playerCheckmarkLabel("Off", checked: !hasSelection)
                    }
                    ForEach(subtitleTracks, id: \.subtitleID) { track in
                        Button {
                            coordinator.selectSubtitle(track)
                            onResetHideTimer()
                        } label: {
                            playerCheckmarkLabel(verbatim: track.name, checked: selectedSubtitle?.subtitleID == track.subtitleID)
                        }
                    }
                    if let onSearchSubtitles {
                        Divider()
                        Button {
                            onSearchSubtitles()
                            onResetHideTimer()
                        } label: {
                            Label("Search Online…", systemImage: "magnifyingglass")
                        }
                    }
                }
                .holdsPlayerControls()
            } label: {
                pillGlyph("captions.bubble.fill", dimmed: !hasSelection)
            }
            .menuIndicator(.hidden)
            .trackMenuAccessibility("Subtitles", selected: selectedSubtitle?.name, fallback: "Off")
        }

        /// KSPlayer exposes the demuxed audio streams on the player itself —
        /// unlike subtitles there is no observable model object. Re-read on
        /// render: demuxing completes before the first frame, and the overlay
        /// only mounts after playback starts, so the list is present whenever
        /// this evaluates.
        private var audioTracks: [MediaPlayerTrack] {
            coordinator.playerLayer?.player.tracks(mediaType: .audio) ?? []
        }

        @ViewBuilder
        private var audioTrackMenu: some View {
            let tracks = audioTracks
            Menu {
                Group {
                    ForEach(Array(tracks.enumerated()), id: \.offset) { _, track in
                        Button {
                            coordinator.selectAudioTrack(track)
                            coordinator.objectWillChange.send()
                            onResetHideTimer()
                        } label: {
                            playerCheckmarkLabel(verbatim: track.name, checked: track.isEnabled)
                        }
                    }
                }
                .holdsPlayerControls()
            } label: {
                pillGlyph("waveform")
            }
            .menuIndicator(.hidden)
            .trackMenuAccessibility("Audio Track", selected: tracks.first(where: \.isEnabled)?.name, fallback: "Default")
        }

        private var playbackRateMenu: some View {
            Menu {
                Group {
                    ForEach([0.5, 1.0, 1.25, 1.5, 2.0] as [Float], id: \.self) { rate in
                        Button {
                            coordinator.playbackRate = rate
                            onResetHideTimer()
                        } label: {
                            playerCheckmarkLabel(verbatim: rate.playbackRateLabel, checked: abs(coordinator.playbackRate - rate) < 0.01)
                        }
                    }
                }
                .holdsPlayerControls()
            } label: {
                Text(verbatim: coordinator.playbackRate.playbackRateLabel)
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.white)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .menuIndicator(.hidden)
        }

        private var contentModeButton: some View {
            Button {
                coordinator.isScaleAspectFill.toggle()
                onResetHideTimer()
            } label: {
                pillGlyph(coordinator.isScaleAspectFill ? "rectangle.fill" : "rectangle.arrowtriangle.2.inward")
            }
            .buttonStyle(.plain)
            .accessibilityLabel(coordinator.isScaleAspectFill ? "Fit video" : "Fill screen")
        }

        // MARK: - Scrubber

        private func onSliderEditingChanged(editing: Bool) {
            isSeeking = editing
            if editing {
                hideTask?.cancel()
                coordinator.playerLayer?.pause()
            } else {
                coordinator.seek(time: seekPosition)
                clock.current = seekPosition
                if isPlaying {
                    coordinator.playerLayer?.play()
                }
                onScheduleHide()
            }
        }

        // MARK: - Building Blocks

        /// A white glyph centered in an interactive Liquid Glass circle — the
        /// shared shape for every standalone control (close, PiP, transport).
        private func circleGlyph(
            _ systemName: String,
            size: CGFloat,
            diameter: CGFloat,
            dimmed: Bool = false
        ) -> some View {
            Image(systemName: systemName)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(dimmed ? .white.opacity(0.55) : .white)
                .frame(width: diameter, height: diameter)
                .contentShape(Circle())
                .glassEffectCompat(.regularInteractive, in: Circle())
        }

        /// A white glyph sized for the grouped track pill. Carries no glass of
        /// its own — the enclosing capsule is the single glass surface, so
        /// stacking per-icon glass (prohibited) is avoided.
        private func pillGlyph(_ systemName: String, dimmed: Bool = false) -> some View {
            Image(systemName: systemName)
                // Covers every toggling glyph in the bar — play/pause, mute, heart.
                .symbolReplaceTransition(value: systemName)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(dimmed ? .white.opacity(0.55) : .white)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
    }
#endif
