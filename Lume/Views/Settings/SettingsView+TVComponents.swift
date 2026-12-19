//
//  SettingsView+TVComponents.swift
//  Lume
//
//  The tvOS About and Help & Feedback detail panes, the Sports pane, the
//  panes' drill-in and focus hand-off targets, and the SwiftUI previews,
//  split out of SettingsView to keep that file within the project's size
//  limit. The categories themselves are `SettingsCategory`.
//

import SwiftData
import SwiftUI

#if os(tvOS)

    extension SettingsView {
        /// The drilled-in options pane for a single engine.
        func tvEngineOptionsDetail(for engine: PlayerEngineKind) -> some View {
            VStack(alignment: .leading, spacing: 28) {
                Text("\(engine.displayName) Options")
                    .font(.system(size: 34, weight: .bold))
                    .padding(.horizontal, TVSettingsMetrics.rowHPadding)

                switch engine {
                case .vlcKit:
                    VLCEngineSettingsTVDetail()
                case .ksPlayer:
                    KSEngineSettingsTVDetail()
                case .lumeEngine:
                    LumeEngineSettingsTVDetail()
                case .avPlayer:
                    Text("AVPlayer has no configurable options.")
                        .font(.system(size: 20))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, TVSettingsMetrics.rowHPadding)
                case .aetherEngine:
                    AetherEngineSettingsTVDetail()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }

        /// Advances Off → Infuse → VLC → Off; the cycle-row pattern used for
        /// every multi-choice option on tvOS.
        func nextExternalPlayerRaw(after raw: String) -> String {
            let cycle = [""] + ExternalPlayer.allCases.map(\.rawValue)
            guard let index = cycle.firstIndex(of: raw) else { return "" }
            return cycle[(index + 1) % cycle.count]
        }

        /// Advances the hand-off scope through both → VOD → live TV → both.
        func nextExternalPlayerScopeRaw(after raw: String) -> String {
            let cycle = ExternalPlayerScope.allCases.map(\.rawValue)
            guard let index = cycle.firstIndex(of: raw) else { return ExternalPlayerScope.default.rawValue }
            return cycle[(index + 1) % cycle.count]
        }

        /// Advances the surf mapping between the two `LiveSurfMode` cases.
        func nextLiveSurfModeRaw(after raw: String) -> String {
            let cycle = LiveSurfMode.allCases.map(\.rawValue)
            guard let index = cycle.firstIndex(of: raw) else { return LiveSurfMode.default.rawValue }
            return cycle[(index + 1) % cycle.count]
        }

        var tvAboutDetail: some View {
            VStack(alignment: .leading, spacing: 36) {
                VStack(alignment: .leading, spacing: 8) {
                    TVSettingsSectionLabel("About")

                    HStack(spacing: 18) {
                        Image(systemName: "play.tv.fill")
                            .font(.system(size: 28))
                            .foregroundStyle(.tint)
                            .frame(width: 60, height: 60)
                            .background(.tint.opacity(0.12), in: .rect(cornerRadius: 14, style: .continuous))

                        VStack(alignment: .leading, spacing: 2) {
                            Text("Lume")
                                .font(.system(size: 26, weight: .semibold))
                            Text("Version \(SupportInfo.appVersion)")
                                .font(.system(size: 20))
                                .foregroundStyle(.secondary)
                        }

                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, TVSettingsMetrics.rowHPadding)
                    .padding(.vertical, 8)
                }

                TVWhatsNewSettingsSection()

                tvCreditsSection
            }
        }

        var tvHelpDetail: some View {
            VStack(alignment: .leading, spacing: 36) {
                tvSupportSection

                TVDiagnosticsSection()
            }
        }

        /// Read-only acknowledgements for the tvOS About pane. Apple TV can't open
        /// a URL, so the licences and source address are shown as plain text;
        /// names / licences / URLs come from `CreditsInfo` to match the iOS list.
        private var tvCreditsSection: some View {
            VStack(alignment: .leading, spacing: 16) {
                TVSettingsSectionLabel("Acknowledgements")

                Text("Lume is free, open-source software, licensed under the GNU Affero General Public License v3.")
                    .font(.system(size: 22))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, TVSettingsMetrics.rowHPadding)

                VStack(spacing: 2) {
                    ForEach(CreditsInfo.libraries) { library in
                        tvCreditRow(name: library.name, license: library.license)
                    }
                }

                // swiftlint:disable:next line_length
                Text("Artwork, ratings and details are provided by TMDB, MDBList, and Trakt, and intro/recap skip data by IntroDB. This product uses the TMDB API but is not endorsed or certified by TMDB.")
                    .font(.system(size: 22))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, TVSettingsMetrics.rowHPadding)

                tvCreditRow(name: CreditsInfo.sampleFootage.name, license: CreditsInfo.sampleFootage.license)

                Text("The subtitle preview shows a still from Big Buck Bunny, © Blender Foundation.")
                    .font(.system(size: 22))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, TVSettingsMetrics.rowHPadding)

                TVSettingsValueRow("Source", value: CreditsInfo.sourceCode)
            }
        }

        /// A read-only name / licence row styled like `TVSettingsValueRow`, but
        /// with verbatim text on both sides (the library name is a proper noun and
        /// the licence label isn't translated).
        private func tvCreditRow(name: String, license: String) -> some View {
            HStack(spacing: 16) {
                Text(verbatim: name)
                Spacer(minLength: 16)
                Text(verbatim: license)
                    .foregroundStyle(.secondary)
            }
            .font(.system(size: TVSettingsMetrics.rowFontSize))
            .padding(.horizontal, TVSettingsMetrics.rowHPadding)
            .padding(.vertical, TVSettingsMetrics.rowVPadding + 2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: TVSettingsMetrics.rowCornerRadius, style: .continuous)
                    .fill(Color.white.opacity(0.05))
            )
        }
    }

    // MARK: - Sports pane

    /// The Sports settings pane: a Manage Teams shortcut, Hide Scores, a manual
    /// refresh bound to `SportsSyncService`, and the last-refresh stamp. The tab
    /// switch lives in Library. Standalone
    /// so it owns its own presentation and refresh state; only the paywall is
    /// the settings root's. Without Lume Pro both buttons open it.
    struct TVSportsSettingsPane: View {
        let presentPaywall: (PremiumFeature) -> Void

        @AppStorage(SportsSyncService.hideScoresKey) private var hideScores = false
        @State private var sync = SportsSyncService.shared
        @State private var showManageTeams = false

        private var isUnlocked: Bool {
            SportsEntitlement.allowsRequests
        }

        var body: some View {
            VStack(alignment: .leading, spacing: 36) {
                VStack(alignment: .leading, spacing: 8) {
                    TVSettingsSectionLabel("Sports")

                    Button {
                        guard isUnlocked else { return presentPaywall(.sportsHub) }
                        showManageTeams = true
                    } label: {
                        HStack(spacing: 16) {
                            Label("Manage Teams", systemImage: "person.2.badge.plus")
                            if !isUnlocked {
                                PremiumBadge()
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.forward")
                                .font(.system(size: 22, weight: .semibold))
                        }
                    }
                    .buttonStyle(TVSettingsRowButtonStyle())

                    TVOptionToggleRow(title: "Hide Scores", isOn: $hideScores)
                }

                VStack(alignment: .leading, spacing: 8) {
                    TVSettingsSectionLabel("Sports Data")

                    Button {
                        guard isUnlocked else { return presentPaywall(.sportsHub) }
                        sync.syncNow()
                    } label: {
                        HStack(spacing: 16) {
                            Text(sync.isSyncing ? "Refreshing…" : "Refresh Now")
                            if !isUnlocked {
                                PremiumBadge()
                            }
                            Spacer(minLength: 0)
                            if sync.isSyncing {
                                ProgressView()
                            }
                        }
                    }
                    .buttonStyle(TVSettingsRowButtonStyle())
                    .disabled(sync.isSyncing)

                    TVSettingsValueRow("Last Refreshed", value: lastRefreshText)
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("Follow leagues and teams to build your Sports Hub. Each game links to a channel in your playlists.")
                    Text("Scores and schedules provided by \(SportsSource.creditList)")
                }
                .font(.system(size: 20))
                .foregroundStyle(.secondary)
                .padding(.horizontal, TVSettingsMetrics.rowHPadding)
            }
            .fullScreenCover(isPresented: $showManageTeams) {
                TVManageTeamsPane()
            }
        }

        /// A relative "last refreshed" line, or "Never" before the first refresh.
        private var lastRefreshText: String {
            if let last = sync.lastRefresh {
                return last.formatted(.relative(presentation: .named))
            }
            return String(localized: "Never")
        }
    }

    extension PreferredLanguageKind {
        /// The row in the Player pane that opens the list.
        var listDrillIn: TVSettingsDrillIn {
            switch self {
            case .audio: .audioLanguages
            case .subtitle: .subtitleLanguages
            }
        }

        /// The list's Add Language row.
        var addDrillIn: TVSettingsDrillIn {
            switch self {
            case .audio: .addLanguage
            case .subtitle: .addSubtitleLanguage
            }
        }
    }

    extension SettingsView {
        /// Which preferred-language pane is drilled into: a kind's ordered
        /// list, or its add picker one level deeper.
        enum PreferredLanguagePane: Hashable {
            case list(PreferredLanguageKind)
            case add(PreferredLanguageKind)

            var kind: PreferredLanguageKind {
                switch self {
                case let .list(kind), let .add(kind): kind
                }
            }
        }
    }

    /// Where focus goes once Content Management has swapped the whole pane in
    /// or out.
    enum TVSettingsPaneHandoff {
        case contentManagement
        case drillIn(TVSettingsDrillIn)
    }

    /// A row that opens a sub-page in the Settings pane, focused again when
    /// Menu backs out of it.
    enum TVSettingsDrillIn: Hashable {
        case playlist(UUID)
        case combinedView
        case contentManagement
        case recordingServer
        case audioLanguages, addLanguage
        case subtitleLanguages, addSubtitleLanguage
        case subtitleStyle, openSubtitles, bazarr, philipsHue
        case engines
        case engineOptions(PlayerEngineKind)
        case syncBackend(SyncBackendSelection)
        case lumeCloudDeviceName, lumeCloudAddDevice, lumeCloudDevices, lumeCloudRecoveryKey
    }
#endif

#Preview("Empty") {
    SettingsView()
}

#Preview("With Playlists") {
    SettingsView()
        .modelContainer(for: Playlist.self, inMemory: true) { result in
            if case let .success(container) = result {
                let playlist = Playlist(name: "My IPTV", serverURL: "http://example.com:8080", username: "user", password: "pass")
                let backup = Playlist(name: "Backup", serverURL: "http://backup.com:8080", username: "user2", password: "pass2")
                container.mainContext.insert(playlist)
                container.mainContext.insert(backup)
            }
        }
}
