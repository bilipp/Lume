//
//  PlayerSettingsView+Subtitles.swift
//  Lume
//
//  The Subtitles section of the iOS / macOS / visionOS Player page: subtitle
//  style, the automatic subtitle languages and OpenSubtitles.
//

#if !os(tvOS)

    import SwiftUI

    struct PlayerSubtitlesSection: View {
        @AppStorage(PlayerSettings.Language.autoSelectSubtitlesKey)
        private var autoSelectSubtitles = PlayerSettings.Language.autoSelectSubtitlesDefault
        @State private var openSubtitles = OpenSubtitlesService.shared

        var body: some View {
            Section {
                NavigationLink("Subtitle Style") { SubtitleStyleSettingsView() }

                Toggle("Turn On Subtitles Automatically", isOn: $autoSelectSubtitles)

                if autoSelectSubtitles {
                    NavigationLink("Subtitle Languages") { PreferredLanguageListView(kind: .subtitle) }
                }

                if openSubtitles.isConfigured {
                    NavigationLink {
                        OpenSubtitlesIntegrationView()
                    } label: {
                        HStack {
                            Text(verbatim: "OpenSubtitles")
                            Spacer()
                            if let username = openSubtitles.username {
                                Text(verbatim: username)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            } header: {
                Text("Subtitles")
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Turn on subtitles when a movie, episode or recording has them in one of your subtitle languages.")
                    if openSubtitles.isConfigured {
                        Text("Download subtitles for anything that ships without them.")
                    }
                }
            }
        }
    }

#endif
