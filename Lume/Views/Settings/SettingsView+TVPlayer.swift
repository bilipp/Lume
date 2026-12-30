//
//  SettingsView+TVPlayer.swift
//  Lume
//
//  The tvOS Player settings pane: the premium-gated playback toggles, audio
//  languages, subtitles, live-TV surfing, the stream caption, and under Advanced the
//  Engines drill-in (priority list with reordering, per-engine options) and the
//  external-player cycle. Split out of SettingsView to keep that file within the project's
//  line-count cap.
//

import SwiftUI

#if os(tvOS)

    extension SettingsView {
        /// The primary (most-preferred) engine — its description is shown under
        /// the priority list.
        private var primaryEngine: PlayerEngineKind {
            enginePriority.first ?? .defaultValue
        }

        /// Move the engine at `index` one slot up or down the priority list,
        /// persisting the new order and keeping the legacy single-engine key in
        /// sync with the primary so other readers (and a downgrade) still resolve it.
        private func moveEngine(at index: Int, by offset: Int) {
            var list = enginePriority
            guard list.move(at: index, by: offset) else { return }
            let normalized = PlayerEnginePriority.normalized(list)
            enginePriorityRaw = PlayerEnginePriority.encode(normalized)
            engineRaw = normalized.first?.rawValue ?? PlayerEngineKind.defaultValue.rawValue
        }

        /// A Lume Pro switch: free users see it off with a crown, and Select
        /// opens the paywall instead of changing the setting.
        private func tvPremiumToggleRow(
            _ title: LocalizedStringKey,
            isOn value: Binding<Bool>,
            feature: PremiumFeature
        ) -> some View {
            TVOptionToggleRow(
                title: title,
                isOn: Binding(
                    get: { premium.isPremium && value.wrappedValue },
                    set: { newValue in
                        if premium.isPremium {
                            value.wrappedValue = newValue
                        } else {
                            presentPaywall(feature)
                        }
                    }
                ),
                showsPremiumBadge: !premium.isPremium
            )
        }

        var tvPlayerDetail: some View {
            VStack(alignment: .leading, spacing: 28) {
                VStack(alignment: .leading, spacing: 8) {
                    TVSettingsSectionLabel("Playback")
                    tvPremiumToggleRow("Autoplay Next Episode", isOn: $autoPlayNext, feature: .playbackControls)
                    tvPremiumToggleRow("Show Next Episode Button", isOn: $showNextEpisodeButton, feature: .playbackControls)
                    tvPremiumToggleRow("Show Skip Intro Button", isOn: $showSkipIntroButton, feature: .playbackControls)
                    TVSkipIntervalRow()
                    TVAspectRatioRow()
                }

                TVSourcesSettingsSection()

                // Second in the pane, right under Playback: this is a
                // viewer-facing playback preference (and the one that otherwise
                // costs a menu trip on every zap), where everything under
                // Advanced — engine order, hand-off, per-engine options — is
                // technical setup touched once.
                VStack(alignment: .leading, spacing: 8) {
                    TVSettingsSectionLabel("Languages")
                    tvDrillInRow("Audio Languages", opens: .audioLanguages) { preferredLanguagePane = .list(.audio) }
                }

                VStack(alignment: .leading, spacing: 8) {
                    TVSettingsSectionLabel("Subtitles")
                    tvDrillInRow("Subtitle Style", opens: .subtitleStyle) { showingSubtitleStyle = true }
                    TVAutoSubtitlesRows {
                        tvDrillInRow("Subtitle Languages", opens: .subtitleLanguages) { preferredLanguagePane = .list(.subtitle) }
                    }
                    if OpenSubtitlesService.shared.isConfigured {
                        tvDrillInRow(label: Text(verbatim: "OpenSubtitles"), opens: .openSubtitles) { showingOpenSubtitles = true }
                    }
                    tvDrillInRow(label: Text(verbatim: "Bazarr"), opens: .bazarr) { showingBazarr = true }
                    Text("Turn on subtitles when a movie, episode or recording has them in one of your subtitle languages.")
                        .font(.system(size: 20))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, TVSettingsMetrics.rowHPadding)
                        .padding(.top, 6)
                }

                // Viewer-facing too, so it belongs up here with Languages
                // rather than under Advanced — and it is engine-independent:
                // all four hosts route their up/down presses through
                // LiveChannelNavigator. It is how the player reads the remote,
                // so it stays here; the Live TV tab's own layout and Guide
                // Preview live in the Live TV category (TVLiveTVSettingsPane).
                VStack(alignment: .leading, spacing: 8) {
                    TVSettingsSectionLabel("Live TV")

                    TVOptionCycleRow(
                        title: "Channel Surfing",
                        valueLabel: LiveSurfMode.resolve(liveSurfModeRaw).displayName
                    ) {
                        liveSurfModeRaw = nextLiveSurfModeRaw(after: liveSurfModeRaw)
                    }

                    Text("Up and down move to the next and previous channel, like a TV remote. List Order moves the way the channel list reads on screen instead — up goes to the row above.")
                        .font(.system(size: 20))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, TVSettingsMetrics.rowHPadding)
                        .padding(.top, 6)

                    TVLiveQualitySwitchRow()

                    TVPauseLiveTVRow()
                }

                // Its own section rather than a row under Live TV: it governs
                // every direction the player reads, VOD scrubbing included,
                // and it is about the remote rather than about channels.
                VStack(alignment: .leading, spacing: 8) {
                    TVSettingsSectionLabel("Siri Remote")

                    TVOptionToggleRow(title: "Swipe Gestures", isOn: $tvRemoteSwipes)

                    // swiftlint:disable:next line_length
                    Text("Swipes across the remote's touch surface control the player: up and down change channels, left opens the channel browser and right returns to the last channel. Turn this off to leave those to a click on the remote's direction buttons, so a brush across the surface changes nothing.")
                        .font(.system(size: 20))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, TVSettingsMetrics.rowHPadding)
                        .padding(.top, 6)

                    Text("While a live channel is paused or rewound, left and right skip back and forward instead.")
                        .font(.system(size: 20))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, TVSettingsMetrics.rowHPadding)
                }

                tvStreamInfoSection

                VStack(alignment: .leading, spacing: 8) {
                    TVSettingsSectionLabel("settings.hue.section.lights")
                    tvDrillInRow(label: Text(verbatim: "Philips Hue"), opens: .philipsHue) { showingHue = true }
                }

                VStack(alignment: .leading, spacing: 8) {
                    TVSettingsSectionLabel("Advanced")

                    tvDrillInRow("Engines", opens: .engines) { showingEngines = true }

                    TVOptionCycleRow(
                        title: "External Player",
                        valueLabel: ExternalPlayer(rawValue: externalPlayerRaw)?.displayName
                            ?? String(localized: "Off")
                    ) {
                        externalPlayerRaw = nextExternalPlayerRaw(after: externalPlayerRaw)
                    }

                    // Only meaningful once a player is selected — some players
                    // (Infuse, for one) handle VOD but not live streams.
                    if ExternalPlayer(rawValue: externalPlayerRaw) != nil {
                        TVOptionCycleRow(
                            title: "Use For",
                            valueLabel: ExternalPlayerScope(rawValue: externalPlayerScopeRaw)?.displayName
                                ?? ExternalPlayerScope.default.displayName
                        ) {
                            externalPlayerScopeRaw = nextExternalPlayerScopeRaw(after: externalPlayerScopeRaw)
                        }
                    }

                    // swiftlint:disable:next line_length
                    Text("Streams open in the selected app instead of Lume's player. Downloads always play in Lume, and the built-in player is used when the app is not installed or the stream is outside the selected content.")
                        .font(.system(size: 20))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, TVSettingsMetrics.rowHPadding)
                        .padding(.top, 6)
                }
            }
        }

        /// The drilled-in Engines pane: the priority list, then a row per engine
        /// with options. AVPlayer has none, so it gets no row.
        var tvEnginesDetail: some View {
            VStack(alignment: .leading, spacing: 28) {
                Text("Engines")
                    .font(.system(size: 34, weight: .bold))
                    .padding(.horizontal, TVSettingsMetrics.rowHPadding)

                VStack(alignment: .leading, spacing: 8) {
                    TVSettingsSectionLabel("Priority")

                    VStack(spacing: 2) {
                        ForEach(Array(enginePriority.enumerated()), id: \.element) { index, kind in
                            tvEnginePriorityRow(kind: kind, index: index)
                        }
                    }

                    Text(primaryEngine.subtitle)
                        .font(.system(size: 20))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, TVSettingsMetrics.rowHPadding)
                        .padding(.top, 6)
                }

                VStack(alignment: .leading, spacing: 8) {
                    TVSettingsSectionLabel("Options")
                    VStack(spacing: 2) {
                        ForEach(PlayerEngineKind.configurable) { engine in
                            tvDrillInRow(label: Text(verbatim: engine.displayName), opens: .engineOptions(engine)) {
                                selectedEngineOptions = engine
                            }
                        }
                    }
                    Text("AVPlayer has no configurable options.")
                        .font(.system(size: 20))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, TVSettingsMetrics.rowHPadding)
                        .padding(.top, 6)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }

        /// A row that replaces the current detail with a deeper one in place.
        /// Menu there comes back to this row (`opens`).
        private func tvDrillInRow(
            _ title: LocalizedStringKey,
            opens drillIn: TVSettingsDrillIn,
            action: @escaping () -> Void
        ) -> some View {
            tvDrillInRow(label: Text(title), opens: drillIn, action: action)
        }

        private func tvDrillInRow(label: Text, opens drillIn: TVSettingsDrillIn, action: @escaping () -> Void) -> some View {
            Button(action: action) {
                HStack(spacing: 16) {
                    label
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.forward")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
            }
            .buttonStyle(TVSettingsRowButtonStyle())
            .focused($drillInFocus, equals: drillIn)
        }

        /// One row of the tvOS engine-priority list: the engine name, a "Primary"
        /// tag on the top entry, and up / down controls that reorder the list.
        private func tvEnginePriorityRow(kind: PlayerEngineKind, index: Int) -> some View {
            TVSettingsReorderRow(
                name: kind.displayName,
                index: index,
                count: enginePriority.count,
                onMove: { moveEngine(at: index, by: $0) },
                leading: {
                    Text(kind.displayName)
                        .font(.system(size: TVSettingsMetrics.rowFontSize))

                    if index == 0 {
                        Text("Primary")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                }
            )
        }

        // MARK: - Preferred languages

        /// The drilled-in pane for a language list: the ordered list itself,
        /// or the add picker one level deeper.
        func tvPreferredLanguageDetail(_ pane: PreferredLanguagePane) -> some View {
            TVPreferredLanguagePane(
                pane: pane,
                drillInFocus: $drillInFocus,
                navigate: { preferredLanguagePane = $0 }
            )
            // Each kind reads its own stored list.
            .id(pane.kind)
        }

        /// Menu's step out of the Player pane's innermost sub-page; see
        /// `closeInnermostDrillIn`. Not `private`: SettingsView calls it.
        func closeInnermostPlayerDrillIn() -> TVSettingsDrillIn? {
            if showingHue {
                showingHue = false
                return .philipsHue
            }
            if showingOpenSubtitles {
                showingOpenSubtitles = false
                return .openSubtitles
            }
            if showingBazarr {
                showingBazarr = false
                return .bazarr
            }
            if showingSubtitleStyle {
                showingSubtitleStyle = false
                return .subtitleStyle
            }
            if let engine = selectedEngineOptions {
                selectedEngineOptions = nil
                return .engineOptions(engine)
            }
            if showingEngines {
                showingEngines = false
                return .engines
            }
            switch preferredLanguagePane {
            case let .add(kind):
                preferredLanguagePane = .list(kind)
                return kind.addDrillIn
            case let .list(kind):
                preferredLanguagePane = nil
                return kind.listDrillIn
            case nil:
                return nil
            }
        }
    }

    /// The Sources toggle, holding its own setting so `SettingsView` stays
    /// within the line-count cap.
    private struct TVSourcesSettingsSection: View {
        @AppStorage(PlayerSettings.Playback.chooseSourceBeforePlayingKey)
        private var chooseSourceBeforePlaying = PlayerSettings.Playback.chooseSourceBeforePlayingDefault

        var body: some View {
            VStack(alignment: .leading, spacing: 8) {
                TVSettingsSectionLabel("Sources")

                TVOptionToggleRow(title: "Choose Source Before Playing", isOn: $chooseSourceBeforePlaying)

                footnote("When a title has several sources, or a Jellyfin or Emby title offers several versions, pick one before it plays. Off plays the source you picked last, or the best one.")

                footnote("Press and hold Play to pick a source at any time.")
            }
        }

        private func footnote(_ text: LocalizedStringKey) -> some View {
            Text(text)
                .font(.system(size: 20))
                .foregroundStyle(.secondary)
                .padding(.horizontal, TVSettingsMetrics.rowHPadding)
                .padding(.top, 6)
        }
    }

    /// The skip back / skip forward distance, cycling through
    /// `PlayerSkipInterval.options`. Its own view for the same line-count
    /// reason as the rows below.
    private struct TVSkipIntervalRow: View {
        @AppStorage(PlayerSettings.Playback.skipIntervalKey)
        private var skipIntervalRaw = PlayerSkipInterval.platformDefault

        var body: some View {
            let current = PlayerSkipInterval(seconds: skipIntervalRaw)
            TVOptionCycleRow(title: "Skip Interval", valueLabel: current.displayName) {
                let options = PlayerSkipInterval.options
                let index = options.firstIndex(of: current.seconds) ?? 0
                skipIntervalRaw = options[(index + 1) % options.count]
            }

            Text("How far skip back and skip forward jump.")
                .font(.system(size: 20))
                .foregroundStyle(.secondary)
                .padding(.horizontal, TVSettingsMetrics.rowHPadding)
                .padding(.top, 6)
        }
    }

    /// The aspect mode a new player session starts in, cycling through
    /// `PlayerAspectMode.allCases`. Its own view like the skip interval row.
    private struct TVAspectRatioRow: View {
        @AppStorage(PlayerSettings.VideoAspect.defaultModeKey)
        private var aspectModeRaw = PlayerSettings.VideoAspect.defaultMode.rawValue

        var body: some View {
            let current = PlayerSettings.VideoAspect.mode(fromRaw: aspectModeRaw)
            TVOptionCycleRow(title: "Aspect Ratio", valueLabel: current.settingsName) {
                let options = PlayerAspectMode.allCases
                let index = options.firstIndex(of: current) ?? 0
                aspectModeRaw = options[(index + 1) % options.count].rawValue
            }

            Text("How the picture fits the screen when the player opens. Off keeps its original shape.")
                .font(.system(size: 20))
                .foregroundStyle(.secondary)
                .padding(.horizontal, TVSettingsMetrics.rowHPadding)
                .padding(.top, 6)
        }
    }

    /// The Turn On Subtitles Automatically toggle and, only while it is on, the
    /// Subtitle Languages row. Holds its own setting so `SettingsView` stays
    /// within the line-count cap.
    private struct TVAutoSubtitlesRows<LanguagesRow: View>: View {
        @AppStorage(PlayerSettings.Language.autoSelectSubtitlesKey)
        private var autoSelectSubtitles = PlayerSettings.Language.autoSelectSubtitlesDefault

        private let languagesRow: LanguagesRow

        init(@ViewBuilder languagesRow: () -> LanguagesRow) {
            self.languagesRow = languagesRow()
        }

        var body: some View {
            TVOptionToggleRow(title: "Turn On Subtitles Automatically", isOn: $autoSelectSubtitles)

            if autoSelectSubtitles {
                languagesRow
            }
        }
    }

    /// The Show Quality Switch toggle, holding its own setting so `SettingsView`
    /// stays within the line-count cap.
    private struct TVLiveQualitySwitchRow: View {
        @AppStorage(PlayerSettings.Playback.liveQualitySwitchKey)
        private var liveQualitySwitch = PlayerSettings.Playback.liveQualitySwitchDefault

        var body: some View {
            TVOptionToggleRow(title: "Show Quality Switch", isOn: $liveQualitySwitch)

            Text("While watching a live channel, switch to the same channel in another quality, such as HD, FHD or 4K, when your playlist lists it more than once.")
                .font(.system(size: 20))
                .foregroundStyle(.secondary)
                .padding(.horizontal, TVSettingsMetrics.rowHPadding)
                .padding(.top, 6)
        }
    }

    /// The Pause Live TV length, cycling through
    /// `PlayerSettings.Timeshift.windowMinutesOptions`. Holds its own setting so
    /// `SettingsView` stays within the line-count cap.
    private struct TVPauseLiveTVRow: View {
        @AppStorage(PlayerSettings.Timeshift.windowMinutesKey)
        private var windowMinutes = PlayerSettings.Timeshift.windowMinutesDefault

        var body: some View {
            let options = PlayerSettings.Timeshift.windowMinutesOptions
            let current = options.contains(windowMinutes) ? windowMinutes : PlayerSettings.Timeshift.windowMinutesDefault
            TVOptionCycleRow(
                title: "Pause Live TV",
                valueLabel: PlayerSettings.Timeshift.displayName(forMinutes: current)
            ) {
                let index = options.firstIndex(of: current) ?? 0
                windowMinutes = options[(index + 1) % options.count]
            }

            Text("Pause a live channel and rewind it up to this far. Works when the channel plays with AetherEngine, the default player engine.")
                .font(.system(size: 20))
                .foregroundStyle(.secondary)
                .padding(.horizontal, TVSettingsMetrics.rowHPadding)
                .padding(.top, 6)
        }
    }

#endif
