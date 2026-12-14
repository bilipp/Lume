//
//  UserAgentField.swift
//  Lume
//
//  The custom User-Agent field of an Xtream or m3u playlist, shared by the
//  add-playlist form and the playlist detail screen.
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
