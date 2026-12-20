//
//  PlaylistDetailView+UserAgentField.swift
//  Lume
//
//  The custom User-Agent field of an Xtream or m3u playlist in the playlist
//  detail screen's edit mode.
//

import SwiftUI

#if os(tvOS)
    struct TVUserAgentField: View {
        @Binding var text: String

        var body: some View {
            // A key with no catalog entry renders as itself: the default UA, verbatim.
            TVSettingsField(
                title: "User-Agent",
                placeholder: LocalizedStringKey(lumeCatalogUserAgent),
                text: $text,
                contentType: nil
            )
        }
    }
#else
    struct UserAgentField: View {
        @Binding var text: String

        var body: some View {
            TextField("User-Agent", text: $text, prompt: Text(verbatim: lumeCatalogUserAgent))
            #if os(iOS)
                .textInputAutocapitalization(.never)
            #endif
                .autocorrectionDisabled()
        }
    }
#endif

extension PlaylistDetailView {
    var userAgentFooter: LocalizedStringKey {
        #if os(iOS)
            """
            The name your provider sees when Lume connects. Leave empty to use the default. \
            Chromecast and external players use their own User-Agent.
            """
        #else
            """
            The name your provider sees when Lume connects. Leave empty to use the default. \
            External players use their own User-Agent.
            """
        #endif
    }

    #if !os(tvOS)
        var userAgentSection: some View {
            Section {
                if isEditing {
                    UserAgentField(text: $editUserAgent)
                    if !editUserAgent.isEmpty {
                        Button("Reset") { editUserAgent = "" }
                    }
                } else {
                    LabeledContent("User-Agent") {
                        if let userAgent = playlist.userAgent {
                            Text(verbatim: userAgent)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .foregroundStyle(.secondary)
                        } else {
                            Text("Default")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            } header: {
                // Read mode's row already carries the label.
                if isEditing {
                    Text("User-Agent")
                }
            } footer: {
                Text(userAgentFooter)
            }
        }
    #endif
}
