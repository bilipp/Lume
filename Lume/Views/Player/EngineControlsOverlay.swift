import SwiftData
import SwiftUI

// MARK: - Controls Overlay (iOS / macOS)

// Native iOS-style controls overlay for the engines Lume renders itself
// (LumeEngine, AetherEngine).
//
// Visually identical to the VLCKit and KSPlayer overlays: a center transport
// cluster (skip · large play/pause · skip) rendered in Liquid Glass, a title
// block paired with a grouped glass pill of track controls (subtitles · audio ·
// speed · PiP · favorite), and a clean full-width scrubber. tvOS uses the shared
// `TVPlayerControlsOverlay` instead.
//
// The engine reports tracks through the neutral `PlayerTrackOption` surface, so
// the menus stay engine-agnostic. Only the `PlaybackTimeline` leaf reads the
// 10 Hz `PlaybackClock` — this body never does, so a playback tick invalidates
// that leaf alone and an open track `Menu` stays stable and tappable (see the
// note on the `clock` property).
#if !os(tvOS)
    /// The playback surface `EngineControlsOverlay` reads and commands.
    protocol EngineControlsOverlayDriving: ObservableObject, TogglePlaybackControlling, PlayerStreamSampling {
        var videoInfo: PlayerVideoInfo? { get }
        /// Selectable audio tracks (empty / single-entry hides the menu).
        var audioTrackOptions: [PlayerTrackOption] { get }
        /// Selectable subtitle tracks, excluding the implicit "Off" entry.
        var textTrackOptions: [PlayerTrackOption] { get }
        var isPipSupported: Bool { get }
        var isPipActive: Bool { get }
        var playbackRate: Float { get set }

        func skip(by seconds: Double)
        func selectAudioTrack(id: String)
        /// `nil` disables subtitles ("Off").
        func selectTextTrack(id: String?)
        func togglePictureInPicture()
        /// The live rewind window; nil for an engine that offers none. Only
        /// leaf views may read its `window`.
        var timeshiftWindow: LiveTimeshiftState? { get }
        /// Back to the live edge; a no-op without a window.
        func seekToLive()
    }

    extension EngineControlsOverlayDriving {
        var timeshiftWindow: LiveTimeshiftState? {
            nil
        }

        func seekToLive() {}
    }

    extension LumeEngineCoordinator: EngineControlsOverlayDriving {}
    #if !os(visionOS)
        extension AetherEngineCoordinator: EngineControlsOverlayDriving {}
    #endif

    struct EngineControlsOverlay<Coordinator: EngineControlsOverlayDriving>: View {
        @ObservedObject var coordinator: Coordinator
        /// The engine named in the stream-info caption.
        let engine: PlayerEngineKind
        let media: PlayableMedia
        @Binding var isSeeking: Bool
        @Binding var seekPosition: TimeInterval
        /// The 10 Hz playback clock. Deliberately the `@Observable` object, not
        /// `$clock.current` bindings: reading a tick-driven value in this body
        /// would re-render the whole overlay — and an open `Menu` whose host
        /// keeps re-rendering flickers its items and cancels in-flight taps.
        /// Only the `PlaybackTimeline` leaf reads the clock; this body must never.
        let clock: PlaybackClock
        @Binding var hideTask: Task<Void, Never>?
        var onClose: () -> Void
        var onTogglePlay: () -> Void
        var onResetHideTimer: () -> Void
        var onScheduleHide: () -> Void
        /// Raises the OpenSubtitles browser. `nil` when the search isn't
        /// available for this stream, which also drops the menu entry.
        var onSearchSubtitles: (() -> Void)?
        /// Previous/next stream for the transport pair, resolved once per stream
        /// by the player host. Never derived here — this body must not read the
        /// clock, and neither may the buttons.
        var itemNeighbours = PlayerItemNavigation.Neighbours.none
        /// Plays the neighbour on that side. Routed back through the host's
        /// swapper so two presses can't stack a second decoder teardown on the
        /// first.
        var onStepItem: ((PlayerMediaSwapper.Step) -> Void)?

        @Environment(\.modelContext) private var modelContext
        @Environment(\.playerControlsMetrics) private var metrics
        /// Mirrors the backing model's favorite flag; refreshed when the media
        /// changes and updated locally on toggle so the heart re-renders.
        @State private var isFavorite = false

        var body: some View {
            controls
                .task(id: media.id) {
                    isFavorite = PlayerFavorites.isFavorite(for: media.contentRef, in: modelContext)
                }
        }

        private var controls: some View {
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

        // MARK: - Scrim

        /// Subtle top/bottom darkening so the white glyphs and title stay legible
        /// over bright video. The glass controls carry their own legibility; this
        /// only protects the bare text.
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
            .padding(.horizontal, metrics.horizontalPadding)
            .padding(.top, metrics.topPadding)
            .macWindowButtonsInset()
        }

        @ViewBuilder
        private var pipButton: some View {
            if coordinator.isPipSupported {
                Button {
                    coordinator.togglePictureInPicture()
                    onResetHideTimer()
                } label: {
                    circleGlyph(coordinator.isPipActive ? "pip.exit" : "pip.enter", size: 16, diameter: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(coordinator.isPipActive ? "Exit Picture in Picture" : "Picture in Picture")
            }
        }

        // MARK: - Center Transport

        /// The episode pair turns this into a five-circle row, which is wider
        /// than a phone in portrait at the spacing the three-button row used.
        /// Close the gaps rather than let the outer buttons clip off-screen.
        private var centerTransport: some View {
            ViewThatFits(in: .horizontal) {
                transportRow(spacing: metrics.transportSpacing)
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

                if showsSkipButtons {
                    Button {
                        coordinator.skip(by: -PlayerSkipInterval.stored().timeInterval)
                        onResetHideTimer()
                    } label: {
                        circleGlyph(PlayerSkipInterval.stored().backwardSymbol, size: metrics.skipGlyphSize, diameter: metrics.skipDiameter)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Skip back \(PlayerSkipInterval.stored().seconds) seconds")
                }

                Button(action: onTogglePlay) {
                    circleGlyph(
                        coordinator.isPlaying ? "pause.fill" : "play.fill",
                        size: metrics.playGlyphSize,
                        diameter: metrics.playDiameter
                    )
                }
                .buttonStyle(.plain)
                .accessibilityLabel(coordinator.isPlaying ? "Pause" : "Play")

                if showsSkipButtons {
                    Button {
                        coordinator.skip(by: PlayerSkipInterval.stored().timeInterval)
                        onResetHideTimer()
                    } label: {
                        circleGlyph(PlayerSkipInterval.stored().forwardSymbol, size: metrics.skipGlyphSize, diameter: metrics.skipDiameter)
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
            VStack(spacing: metrics.bottomSpacing) {
                // Above the title row, not inside it: beside the control pill the
                // chips get only the title's column and wrap one per line.
                VStack(alignment: .leading, spacing: 2) {
                    if metrics.showsStreamInfo {
                        StreamInfoCaption(
                            media: media,
                            videoInfo: coordinator.videoInfo,
                            engine: engine,
                            sampler: coordinator
                        )
                        .shadow(color: .black.opacity(0.35), radius: 4, y: 1)
                    }
                    HStack(alignment: .bottom, spacing: 16) {
                        titleBlock
                        Spacer(minLength: 0)
                        secondaryControls
                    }
                }

                if media.isLive, let timeshift = activeTimeshift {
                    LiveTimeshiftTimeline(
                        state: timeshift,
                        onSeek: { coordinator.seek(to: $0) },
                        onJumpToLive: {
                            coordinator.seekToLive()
                            onResetHideTimer()
                        },
                        onEditingChanged: { editing in
                            if editing {
                                hideTask?.cancel()
                            } else {
                                onScheduleHide()
                            }
                        }
                    )
                } else if media.isLive {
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
            .padding(.horizontal, metrics.horizontalPadding)
            .padding(.bottom, metrics.bottomPadding)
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

        /// The rewind window's state while the session has one. Reads only
        /// `hasWindow`, never the ticking `window`: that is the timeline's.
        private var activeTimeshift: LiveTimeshiftState? {
            guard let state = coordinator.timeshiftWindow, state.hasWindow else { return nil }
            return state
        }

        private var showsSkipButtons: Bool {
            !media.isLive || activeTimeshift != nil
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
            let hasAudio = coordinator.audioTrackOptions.count > 1
            let hasText = !coordinator.textTrackOptions.isEmpty || onSearchSubtitles != nil
            let hasRate = !media.isLive

            return HStack(spacing: 4) {
                if hasText {
                    subtitleMenu
                }
                if hasAudio {
                    audioTrackMenu
                }
                if hasRate {
                    playbackRateMenu
                }
                PlayerSubtitleToolsButton(onResetHideTimer: onResetHideTimer)
                PlayerAspectMenu(onResetHideTimer: onResetHideTimer)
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
            let tracks = coordinator.textTrackOptions
            let hasSelection = tracks.contains(where: \.isSelected)
            Menu {
                Group {
                    Button {
                        coordinator.selectTextTrack(id: nil)
                        onResetHideTimer()
                    } label: {
                        playerCheckmarkLabel("Off", checked: !hasSelection)
                    }
                    ForEach(tracks) { track in
                        Button {
                            coordinator.selectTextTrack(id: track.id)
                            onResetHideTimer()
                        } label: {
                            playerCheckmarkLabel(verbatim: track.label, checked: track.isSelected)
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
            .trackMenuAccessibility("Subtitles", selected: tracks.first(where: \.isSelected)?.label, fallback: "Off")
        }

        @ViewBuilder
        private var audioTrackMenu: some View {
            let tracks = coordinator.audioTrackOptions
            Menu {
                Group {
                    ForEach(tracks) { track in
                        Button {
                            coordinator.selectAudioTrack(id: track.id)
                            onResetHideTimer()
                        } label: {
                            playerCheckmarkLabel(verbatim: track.label, checked: track.isSelected)
                        }
                    }
                }
                .holdsPlayerControls()
            } label: {
                pillGlyph("waveform")
            }
            .menuIndicator(.hidden)
            .trackMenuAccessibility("Audio Track", selected: tracks.first(where: \.isSelected)?.label, fallback: "Default")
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

        // MARK: - Scrubber

        private func onSliderEditingChanged(editing: Bool) {
            isSeeking = editing
            if editing {
                hideTask?.cancel()
            } else {
                coordinator.seek(to: seekPosition)
                clock.current = seekPosition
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
