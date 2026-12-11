import SwiftData
import SwiftUI
import VLCKit

// Native iOS-style controls overlay for the VLCKit engine.
//
// Modeled on the system video player (Apple TV app): a center transport
// cluster (skip · large play/pause · skip) rendered in Liquid Glass, a
// title block paired with a grouped glass pill of track controls, and a
// clean full-width scrubber. Extracted from `VLCPlayerEngineView` to keep
// each type under the SwiftLint `type_body_length` threshold.
#if !os(tvOS)
    struct VLCPlayerControlsOverlay: View {
        @ObservedObject var coordinator: VLCPlayerCoordinator
        let media: PlayableMedia
        @Binding var isSeeking: Bool
        @Binding var seekPosition: TimeInterval
        @Binding var currentTime: TimeInterval
        @Binding var duration: TimeInterval
        @Binding var hideTask: Task<Void, Never>?
        var onClose: () -> Void
        var onTogglePlay: () -> Void
        var onResetHideTimer: () -> Void
        var onScheduleHide: () -> Void
        /// Raises the OpenSubtitles browser. `nil` when the search isn't available
        /// for this stream, which also drops the menu entry.
        var onSearchSubtitles: (() -> Void)?
        /// Previous/next stream for the transport pair, resolved once per stream
        /// by the player host. Never derived here — enablement must not depend
        /// on anything the playback clock drives.
        var itemNeighbours = PlayerItemNavigation.Neighbours.none
        /// Plays the neighbour on that side. Routed back through the host's
        /// swapper so two presses can't stack a second decoder teardown on the
        /// first.
        var onStepItem: ((PlayerMediaSwapper.Step) -> Void)?

        @Environment(\.modelContext) private var modelContext
        /// Mirrors the backing model's favorite flag; refreshed when the media
        /// changes and updated locally on toggle so the heart re-renders.
        @State private var isFavorite = false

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
            .padding(.horizontal, 20)
            .padding(.top, 12)
        }

        @ViewBuilder
        private var pipButton: some View {
            #if os(iOS) || os(macOS)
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
            #endif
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
                        coordinator.skip(by: -PlayerSkipInterval.stored().timeInterval)
                        onResetHideTimer()
                    } label: {
                        circleGlyph(PlayerSkipInterval.stored().backwardSymbol, size: 22, diameter: 60)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Skip back \(PlayerSkipInterval.stored().seconds) seconds")
                }

                Button(action: onTogglePlay) {
                    circleGlyph(
                        coordinator.isPlaying ? "pause.fill" : "play.fill",
                        size: 30,
                        diameter: 76
                    )
                }
                .buttonStyle(.plain)
                .accessibilityLabel(coordinator.isPlaying ? "Pause" : "Play")

                if !media.isLive {
                    Button {
                        coordinator.skip(by: PlayerSkipInterval.stored().timeInterval)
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
                        videoInfo: coordinator.videoInfo,
                        engine: .vlcKit,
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
                    VStack(spacing: 14) {
                        scrubber
                        timeLabels
                    }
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
            let hasAudio = coordinator.audioTracks.count > 1
            let hasText = !coordinator.textTracks.isEmpty || onSearchSubtitles != nil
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
            let tracks = coordinator.textTracks
            let hasSelection = tracks.contains(where: \.isSelectedExclusively)
            Menu {
                Group {
                    Button {
                        coordinator.selectTextTrack(nil)
                        onResetHideTimer()
                    } label: {
                        playerCheckmarkLabel("Off", checked: !hasSelection)
                    }
                    ForEach(Array(tracks.enumerated()), id: \.offset) { _, track in
                        Button {
                            coordinator.selectTextTrack(track)
                            onResetHideTimer()
                        } label: {
                            playerCheckmarkLabel(verbatim: track.trackName, checked: track.isSelectedExclusively)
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
            .trackMenuAccessibility("Subtitles", selected: tracks.first(where: \.isSelectedExclusively)?.trackName, fallback: "Off")
        }

        @ViewBuilder
        private var audioTrackMenu: some View {
            let tracks = coordinator.audioTracks
            Menu {
                Group {
                    ForEach(Array(tracks.enumerated()), id: \.offset) { _, track in
                        Button {
                            coordinator.selectAudioTrack(track)
                            onResetHideTimer()
                        } label: {
                            playerCheckmarkLabel(verbatim: track.trackName, checked: track.isSelectedExclusively)
                        }
                    }
                }
                .holdsPlayerControls()
            } label: {
                pillGlyph("waveform")
            }
            .menuIndicator(.hidden)
            .trackMenuAccessibility("Audio Track", selected: tracks.first(where: \.isSelectedExclusively)?.trackName, fallback: "Default")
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

        /// `duration`, or a growing recording's timeline while the engine
        /// reports none (see `RecordingTimeline`).
        private var displayDuration: TimeInterval {
            RecordingTimeline.displayDuration(
                engineDuration: duration, position: currentTime, timeline: media.recordingTimeline
            )
        }

        private var scrubber: some View {
            Slider(
                value: Binding<TimeInterval>(
                    get: { isSeeking ? seekPosition : (currentTime.isFinite ? currentTime : 0) },
                    set: { seekPosition = $0 }
                ),
                in: 0 ... max(displayDuration.isFinite ? displayDuration : 1, 1),
                onEditingChanged: onSliderEditingChanged
            )
            .tint(.white)
        }

        private var timeLabels: some View {
            HStack {
                Text(timeString(from: isSeeking ? seekPosition : currentTime))
                    .contentTransition(.numericText())
                    .foregroundStyle(.white)
                Spacer()
                Text(timeString(from: max(displayDuration, 0)))
                    .foregroundStyle(.white.opacity(0.7))
            }
            .font(.caption.monospacedDigit())
            .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
        }

        private func onSliderEditingChanged(editing: Bool) {
            isSeeking = editing
            if editing {
                hideTask?.cancel()
            } else {
                coordinator.seek(to: seekPosition)
                currentTime = seekPosition
                onScheduleHide()
            }
        }

        // MARK: - Building Blocks

        /// A white glyph centered in an interactive Liquid Glass circle — the
        /// shared shape for every standalone control (close, PiP, transport) and
        /// for each icon inside the grouped track pill.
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

        /// A white glyph sized for the grouped track pill. Carries no glass of its
        /// own — the enclosing capsule is the single glass surface, so stacking
        /// per-icon glass (prohibited) is avoided.
        private func pillGlyph(_ systemName: String, dimmed: Bool = false) -> some View {
            Image(systemName: systemName)
                // Covers every toggling glyph in the bar — play/pause, mute, heart.
                .symbolReplaceTransition(value: systemName)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(dimmed ? .white.opacity(0.55) : .white)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }

        private func timeString(from time: TimeInterval) -> String {
            guard time.isFinite, time >= 0 else { return "0:00" }
            let totalSeconds = Int(time)
            let hours = totalSeconds / 3600
            let minutes = (totalSeconds % 3600) / 60
            let seconds = totalSeconds % 60
            if hours > 0 {
                return String(format: "%d:%02d:%02d", hours, minutes, seconds)
            } else {
                return String(format: "%d:%02d", minutes, seconds)
            }
        }
    }

    #if os(iOS)
        extension VLCPlayerControlsOverlay {
            private var compactControls: some View {
                PlayerCompactControls(
                    media: media,
                    isPlaying: coordinator.isPlaying,
                    isPipSupported: coordinator.isPipSupported,
                    isPipActive: coordinator.isPipActive,
                    onClose: onClose,
                    onTogglePlay: onTogglePlay,
                    onTogglePip: { coordinator.togglePictureInPicture() },
                    onSkip: { forward in
                        let interval = PlayerSkipInterval.stored().timeInterval
                        coordinator.skip(by: forward ? interval : -interval)
                    },
                    onResetHideTimer: onResetHideTimer,
                    timeline: {
                        scrubber
                        timeLabels
                    }
                )
            }
        }
    #endif
#endif
