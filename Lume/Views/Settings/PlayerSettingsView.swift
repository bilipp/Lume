//
//  PlayerSettingsView.swift
//  Lume
//
//  The iOS / macOS / visionOS Player page — everyday playback options first,
//  then audio languages, subtitle style and OpenSubtitles, the stream-information caption, and under Advanced the
//  engine priority and the external-player hand-off — plus the Engines page
//  behind it. tvOS builds its own pane in SettingsView+TVPlayer.
//

#if !os(tvOS)

    import SwiftUI

    struct PlayerSettingsView: View {
        @AppStorage(PlayerSettings.Playback.autoPlayNextKey)
        private var autoPlayNext = PlayerSettings.Playback.autoPlayNextDefault
        @AppStorage(PlayerSettings.Playback.showSkipIntroButtonKey)
        private var showSkipIntroButton = PlayerSettings.Playback.showSkipIntroButtonDefault
        @AppStorage(SkipSegmentSettings.autoSkipIntrosKey)
        private var autoSkipIntros = SkipSegmentSettings.autoSkipIntrosDefault
        @AppStorage(PlayerSettings.Playback.chooseSourceBeforePlayingKey)
        private var chooseSourceBeforePlaying = PlayerSettings.Playback.chooseSourceBeforePlayingDefault
        @AppStorage(PlayerSettings.Playback.rotateToLandscapeKey)
        private var rotateToLandscape = PlayerSettings.Playback.rotateToLandscapeDefault
        @AppStorage(PlayerSettings.Playback.portraitCompanionKey)
        private var portraitCompanion = PlayerSettings.Playback.portraitCompanionDefault
        @AppStorage(PlayerSettings.Playback.liveQualitySwitchKey)
        private var liveQualitySwitch = PlayerSettings.Playback.liveQualitySwitchDefault
        @AppStorage(PlayerSettings.Playback.skipIntervalKey)
        private var skipIntervalRaw = PlayerSkipInterval.platformDefault
        @AppStorage(PlayerSettings.VideoAspect.defaultModeKey)
        private var aspectModeRaw = PlayerSettings.VideoAspect.defaultMode.rawValue
        @AppStorage(PlayerSettings.StreamInfo.enabledKey)
        private var streamInfoEnabled = PlayerSettings.StreamInfo.enabledDefault
        @AppStorage(PlayerSettings.StreamInfo.detailLevelKey)
        private var streamInfoDetailLevelRaw = PlayerSettings.StreamInfo.detailLevelDefault.rawValue
        @AppStorage(PlayerSettings.externalPlayerKey) private var externalPlayerRaw: String = ""
        @AppStorage(PlayerSettings.externalPlayerScopeKey)
        private var externalPlayerScopeRaw: String = ExternalPlayerScope.default.rawValue
        #if !os(visionOS)
            @AppStorage(PlayerSettings.Timeshift.windowMinutesKey)
            private var timeshiftWindowMinutes = PlayerSettings.Timeshift.windowMinutesDefault
        #endif
        #if os(macOS)
            @AppStorage(PlayerSettings.macPlayerPresentationKey)
            private var macPresentationRaw: String = MacPlayerPresentation.default.rawValue
        #endif
        @State private var premium = PremiumManager.shared
        @State private var showPaywall = false

        /// The stored detail level, resolved through the same fallback the player
        /// uses so a stale or unknown raw value reads as the platform default.
        private var streamInfoDetailLevel: StreamInfoDetailLevel {
            StreamInfoDetailLevel(rawValue: streamInfoDetailLevelRaw) ?? PlayerSettings.StreamInfo.detailLevelDefault
        }

        private static var sourcePickerHint: LocalizedStringKey {
            #if os(macOS)
                "Control-click Play to pick a source at any time."
            #elseif os(visionOS)
                "Pinch and hold Play to pick a source at any time."
            #else
                "Touch and hold Play to pick a source at any time."
            #endif
        }

        /// Snaps a stale or unknown stored value to the platform default, so
        /// the menu always shows a selection.
        private var skipIntervalSelection: Binding<Int> {
            Binding(
                get: { PlayerSkipInterval(seconds: skipIntervalRaw).seconds },
                set: { skipIntervalRaw = $0 }
            )
        }

        /// Snaps a stale or unknown stored value to Off, like the skip interval.
        private var aspectModeSelection: Binding<PlayerAspectMode> {
            Binding(
                get: { PlayerSettings.VideoAspect.mode(fromRaw: aspectModeRaw) },
                set: { aspectModeRaw = $0.rawValue }
            )
        }

        #if !os(visionOS)
            /// Snaps a stale or unknown stored value to the default, like the
            /// skip interval.
            private var timeshiftWindowSelection: Binding<Int> {
                Binding(
                    get: {
                        PlayerSettings.Timeshift.windowMinutesOptions.contains(timeshiftWindowMinutes)
                            ? timeshiftWindowMinutes
                            : PlayerSettings.Timeshift.windowMinutesDefault
                    },
                    set: { timeshiftWindowMinutes = $0 }
                )
            }
        #endif

        /// iPhone only, like the lock itself — see `PlayerOrientationLock`.
        private var showsRotateToLandscape: Bool {
            #if os(iOS)
                UIDevice.current.userInterfaceIdiom == .phone
            #else
                false
            #endif
        }

        /// iPhone and iPad, where the portrait player has room for a pane below it.
        private var showsPortraitCompanion: Bool {
            #if os(iOS)
                true
            #else
                false
            #endif
        }

        /// Split View, Slide Over and Stage Manager keep the classic player.
        private var showsPadFullScreenNote: Bool {
            #if os(iOS)
                UIDevice.current.userInterfaceIdiom == .pad
            #else
                false
            #endif
        }

        /// The lock keeps an iPhone player in landscape, so the pane would never show.
        private var portraitCompanionBlocked: Bool {
            showsRotateToLandscape && rotateToLandscape
        }

        var body: some View {
            List {
                Section {
                    if showsRotateToLandscape {
                        Toggle("Rotate to Landscape", isOn: $rotateToLandscape)
                    }
                    if showsPortraitCompanion {
                        Toggle("Guide and Episodes Below Player", isOn: $portraitCompanion)
                            .disabled(portraitCompanionBlocked)
                    }
                    premiumToggle("Autoplay Next Episode", isOn: $autoPlayNext)
                    premiumToggle("Show Skip Intro Button", isOn: $showSkipIntroButton)
                    Toggle("Auto-Skip Intros & Recaps", isOn: $autoSkipIntros)
                    Picker("Skip Interval", selection: skipIntervalSelection) {
                        ForEach(PlayerSkipInterval.options, id: \.self) { seconds in
                            Text(verbatim: PlayerSkipInterval(seconds: seconds).displayName).tag(seconds)
                        }
                    }
                    .pickerStyle(.menu)
                    Picker("Aspect Ratio", selection: aspectModeSelection) {
                        ForEach(PlayerAspectMode.allCases) { mode in
                            Text(verbatim: mode.settingsName).tag(mode)
                        }
                    }
                    .pickerStyle(.menu)
                } header: {
                    Text("Playback")
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        if showsRotateToLandscape {
                            Text("Turns your iPhone to landscape when a video starts, and back to portrait when the player closes.")
                        }
                        if showsPortraitCompanion {
                            Text("In portrait, the player stays at the top with the TV guide, episodes or details below it.")
                            if showsPadFullScreenNote {
                                Text("On iPad, only when the player fills the screen.")
                            }
                            if portraitCompanionBlocked {
                                Text("Not available while Rotate to Landscape is on.")
                            }
                        }
                        Text("Automatically start the next episode when one finishes.")
                        Text("How far skip back and skip forward jump.")
                        #if os(iOS) || os(macOS)
                            Text("How the picture fits the screen when the player opens. Off keeps its original shape. While watching, pinch out to fill the screen.")
                        #else
                            Text("How the picture fits the screen when the player opens. Off keeps its original shape.")
                        #endif
                    }
                }

                #if os(macOS)
                    Section {
                        Picker("Open Videos In", selection: $macPresentationRaw) {
                            Text("New Window").tag(MacPlayerPresentation.newWindow.rawValue)
                            Text("Current Window").tag(MacPlayerPresentation.currentWindow.rawValue)
                        }
                        .pickerStyle(.menu)
                    } header: {
                        Text("Window")
                    } footer: {
                        Text("Play in a separate player window, or in the window you started from.")
                    }
                #endif

                // Free, like the stream caption below.
                Section {
                    Toggle("Choose Source Before Playing", isOn: $chooseSourceBeforePlaying)
                } header: {
                    Text("Sources")
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("When a title has several sources, or a Jellyfin or Emby title offers several versions, pick one before it plays. Off plays the source you picked last, or the best one.")
                        Text(Self.sourcePickerHint)
                    }
                }

                Section {
                    NavigationLink("Audio Languages") { PreferredLanguageListView(kind: .audio) }
                } header: {
                    Text("Languages")
                }

                PlayerSubtitlesSection()

                Section {
                    Toggle("Show Quality Switch", isOn: $liveQualitySwitch)
                    #if !os(visionOS)
                        Picker("Pause Live TV", selection: timeshiftWindowSelection) {
                            ForEach(PlayerSettings.Timeshift.windowMinutesOptions, id: \.self) { minutes in
                                Text(verbatim: PlayerSettings.Timeshift.displayName(forMinutes: minutes)).tag(minutes)
                            }
                        }
                        .pickerStyle(.menu)
                    #endif
                } header: {
                    Text("Live TV")
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("While watching a live channel, switch to the same channel in another quality, such as HD, FHD or 4K, when your playlist lists it more than once.")
                        #if !os(visionOS)
                            Text("Pause a live channel and rewind it up to this far. Works when the channel plays with AetherEngine, the default player engine.")
                        #endif
                    }
                }

                // Free for everyone — deliberately not premium-gated like the
                // Playback toggles above.
                Section {
                    Toggle("Show Stream Information", isOn: $streamInfoEnabled)

                    if streamInfoEnabled {
                        Picker("Detail Level", selection: $streamInfoDetailLevelRaw) {
                            ForEach(StreamInfoDetailLevel.allCases) { level in
                                Text(level.title).tag(level.rawValue)
                            }
                        }
                        .pickerStyle(.menu)
                    }
                } header: {
                    Text("Stream Information")
                } footer: {
                    Text(streamInfoDetailLevel.footer)
                }

                advancedSection
            }
            .platformNavigationTitle("Player")
            .paywall(isPresented: $showPaywall, highlight: .playbackControls)
        }

        private var advancedSection: some View {
            Section {
                NavigationLink("Engines") { PlayerEnginesView() }

                Picker("External Player", selection: $externalPlayerRaw) {
                    Text("Off").tag("")
                    ForEach(ExternalPlayer.allCases) { player in
                        Text(player.displayName).tag(player.rawValue)
                    }
                }
                .pickerStyle(.menu)

                // Only meaningful once a player is selected — some players
                // (Infuse, for one) handle VOD but not live streams.
                if ExternalPlayer(rawValue: externalPlayerRaw) != nil {
                    Picker("Use For", selection: $externalPlayerScopeRaw) {
                        ForEach(ExternalPlayerScope.allCases) { scope in
                            Text(scope.displayName).tag(scope.rawValue)
                        }
                    }
                    .pickerStyle(.menu)
                }
            } header: {
                Text("Advanced")
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Lume plays each stream with your preferred engine and falls back to the next if it can't be played.")
                    // swiftlint:disable:next line_length
                    Text("Streams open in the selected external app instead of Lume's player, when it is installed. Some apps — Infuse among them — play movies and series but no live channels, so you can limit the hand-off to one or the other.")
                }
            }
        }

        /// A Lume Pro switch: free users see it off with a crown, and
        /// flipping it opens the paywall instead of changing the setting.
        private func premiumToggle(_ title: LocalizedStringKey, isOn value: Binding<Bool>) -> some View {
            Toggle(isOn: Binding(
                get: { premium.isPremium && value.wrappedValue },
                set: { newValue in
                    if premium.isPremium {
                        value.wrappedValue = newValue
                    } else {
                        showPaywall = true
                    }
                }
            )) {
                HStack(spacing: 6) {
                    Text(title)
                    if !premium.isPremium {
                        PremiumBadge()
                    }
                }
            }
        }
    }

    // MARK: - Engines

    /// The engine priority list (the first engine is the primary; Lume falls back
    /// down the list whenever an engine can't start a stream — see
    /// `PlayerEnginePriority`), and each engine's options below it.
    struct PlayerEnginesView: View {
        /// Legacy single-engine key, kept in sync with the primary engine and used
        /// as the migration seed for the priority list.
        @AppStorage(PlayerSettings.engineKey) private var engineRaw = PlayerEngineKind.defaultValue.rawValue
        @AppStorage(PlayerSettings.enginePriorityKey) private var enginePriorityRaw = ""
        @State private var optionsEngine: PlayerEngineKind?

        private var engines: [PlayerEngineKind] {
            PlayerEnginePriority.resolve(priorityRaw: enginePriorityRaw, legacyEngineRaw: engineRaw)
        }

        /// AVPlayer has no configurable options, so it gets no row.
        private let configurableEngines = PlayerEngineKind.configurable

        var body: some View {
            List {
                Section {
                    ForEach(engines) { kind in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 8) {
                                Text(kind.displayName)
                                if kind == engines.first {
                                    Text("Primary")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(.tint)
                                }
                            }
                            Text(kind.subtitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 2)
                    }
                    .onMove(perform: move)
                } header: {
                    Text("Priority")
                } footer: {
                    Text("Lume plays each stream with the first engine and automatically falls back to the next if it can't be played. Drag to reorder.")
                }

                Section {
                    ForEach(configurableEngines) { kind in
                        // A borderless button rather than a NavigationLink: the
                        // list is held in edit mode for the drag handles above,
                        // and an editing list's rows take no taps — its
                        // controls still do.
                        Button {
                            optionsEngine = kind
                        } label: {
                            HStack {
                                Text(kind.displayName)
                                Spacer()
                                Image(systemName: "chevron.forward")
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                        .tint(.primary)
                    }
                } header: {
                    Text("Options")
                } footer: {
                    Text("AVPlayer has no configurable options.")
                }
            }
            .platformNavigationTitle("Engines")
            .navigationDestination(item: $optionsEngine) { kind in
                switch kind {
                case .ksPlayer: KSEngineSettingsScreen()
                case .vlcKit: VLCEngineSettingsScreen()
                case .lumeEngine: LumeEngineSettingsScreen()
                case .aetherEngine:
                    #if os(visionOS)
                        EmptyView()
                    #else
                        AetherEngineSettingsScreen()
                    #endif
                case .avPlayer: EmptyView()
                }
            }
            .alwaysEditing()
        }

        private func move(from offsets: IndexSet, to destination: Int) {
            var list = engines
            list.move(fromOffsets: offsets, toOffset: destination)
            let normalized = PlayerEnginePriority.normalized(list)
            enginePriorityRaw = PlayerEnginePriority.encode(normalized)
            engineRaw = normalized.first?.rawValue ?? PlayerEngineKind.defaultValue.rawValue
        }
    }

    private extension View {
        /// Keeps the list permanently in edit mode so the engine rows are always
        /// draggable — no Edit button to enter reorder mode first. macOS has no
        /// `EditMode`; its lists make `onMove` rows draggable on their own.
        func alwaysEditing() -> some View {
            #if os(iOS) || os(visionOS)
                environment(\.editMode, .constant(.active))
            #else
                self
            #endif
        }
    }

    #Preview {
        NavigationStack {
            PlayerSettingsView()
        }
    }

#endif
