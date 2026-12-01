//
//  SettingsView+Language.swift
//  Lume
//
//  The preferred audio and subtitle language lists (iOS, macOS, visionOS),
//  behind Player › Audio Languages and Player › Subtitle Languages.
//
//  The list ships EMPTY, which means "no preference" and behaves exactly as
//  Lume did before the setting existed.
//

import SwiftUI

/// The ordered language list a preferred-language page edits.
enum PreferredLanguageKind: Hashable {
    case audio, subtitle

    var storageKey: String {
        switch self {
        case .audio: PlayerSettings.Language.preferredAudioLanguagesKey
        case .subtitle: PlayerSettings.Language.preferredSubtitleLanguagesKey
        }
    }

    var defaultValue: String {
        switch self {
        case .audio: PlayerSettings.Language.preferredAudioLanguagesDefault
        case .subtitle: PlayerSettings.Language.preferredSubtitleLanguagesDefault
        }
    }

    var title: LocalizedStringKey {
        switch self {
        case .audio: "Audio Languages"
        case .subtitle: "Subtitle Languages"
        }
    }

    /// tvOS reorders with buttons, so its wording says where the most
    /// preferred language sits instead of "Drag to reorder".
    var footer: LocalizedStringKey {
        #if os(tvOS)
            switch self {
            case .audio:
                // swiftlint:disable:next line_length
                "Lume selects the first of these languages the stream offers as an audio track, most preferred at the top. When the audio that plays is in none of them and the stream carries a forced subtitle track, that track is turned on. Applied the next time playback starts."
            case .subtitle:
                "Lume turns on subtitles in the first of these languages the stream offers, for movies, episodes and recordings, most preferred at the top. Applied the next time playback starts."
            }
        #else
            switch self {
            case .audio:
                // swiftlint:disable:next line_length
                "Lume selects the first of these languages the stream offers as an audio track. Drag to reorder. When the audio that plays is in none of them and the stream carries a forced subtitle track, that track is turned on. Applied the next time playback starts."
            case .subtitle:
                "Lume turns on subtitles in the first of these languages the stream offers, for movies, episodes and recordings. Drag to reorder. Applied the next time playback starts."
            }
        #endif
    }
}

#if !os(tvOS)

    // MARK: - Ordered list

    /// Drag-to-reorder list of preferred languages, most-preferred first.
    /// Empty is the shipped default and means Lume leaves the stream's own
    /// track selection alone.
    struct PreferredLanguageListView: View {
        @AppStorage private var raw: String
        @State private var isAddingLanguage = false
        private let kind: PreferredLanguageKind

        init(kind: PreferredLanguageKind) {
            _raw = AppStorage(wrappedValue: kind.defaultValue, kind.storageKey)
            self.kind = kind
        }

        private var codes: [String] {
            PreferredLanguageList.decode(raw)
        }

        var body: some View {
            List {
                #if os(macOS)
                    // Settings uses an in-content navigation header on Mac,
                    // which does not display the primary-action toolbar item.
                    Section {
                        addLanguageButton
                    }
                #endif
                Section {
                    if codes.isEmpty {
                        Text("No Preferred Languages")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(codes, id: \.self) { code in
                            let language = PreferredLanguage(code: code)
                            PreferredLanguageRow(language: language)
                                .macRemoveButton(named: language.name) { remove(code) }
                                // macOS never enters edit mode (see
                                // `alwaysReorderable`), so `onDelete` alone
                                // leaves its rows unremovable.
                                .contextMenu {
                                    Button(role: .destructive) {
                                        remove(code)
                                    } label: {
                                        Label(
                                            "Remove \(language.name)",
                                            systemImage: "trash"
                                        )
                                    }
                                }
                        }
                        .onMove(perform: move)
                        .onDelete(perform: delete)
                    }
                } footer: {
                    Text(kind.footer)
                }
            }
            .platformNavigationTitle(kind.title)
            // iOS and visionOS keep rows in edit mode for reordering, so their
            // Add button must stay outside the list. Mac has no edit mode.
            .alwaysReorderable()
            .toolbar {
                #if !os(macOS)
                    ToolbarItem(placement: .primaryAction) {
                        addLanguageButton
                    }
                #endif
            }
            .navigationDestination(isPresented: $isAddingLanguage) {
                AddPreferredLanguageView(selected: codes, onAdd: add)
            }
        }

        private var addLanguageButton: some View {
            Button {
                isAddingLanguage = true
            } label: {
                Label("Add Language", systemImage: "plus")
            }
        }

        private func move(from offsets: IndexSet, to destination: Int) {
            var list = codes
            list.move(fromOffsets: offsets, toOffset: destination)
            raw = PreferredLanguageList.encode(list)
        }

        private func remove(_ code: String) {
            raw = PreferredLanguageList.encode(codes.filter { $0 != code })
        }

        private func delete(at offsets: IndexSet) {
            var list = codes
            list.remove(atOffsets: offsets)
            raw = PreferredLanguageList.encode(list)
        }

        private func add(_ code: String) {
            raw = PreferredLanguageList.encode(codes + [code])
        }
    }

    // MARK: - Add picker

    /// The curated shortlist up front, the viewer's own device languages on top
    /// of it, and every ISO language behind the search field. Sourced from
    /// `Locale` alone — see `PreferredLanguageCatalog`.
    struct AddPreferredLanguageView: View {
        let selected: [String]
        let onAdd: (String) -> Void

        @Environment(\.dismiss) private var dismiss
        @State private var searchText = ""

        private var results: [PreferredLanguage] {
            PreferredLanguageCatalog.available(PreferredLanguageCatalog.search(searchText), excluding: selected)
        }

        var body: some View {
            let matches = results
            return List {
                if searchText.isEmpty {
                    let addable = PreferredLanguageCatalog.addable(excluding: selected)
                    if !addable.suggested.isEmpty {
                        Section {
                            rows(addable.suggested)
                        } header: {
                            Text("Suggested")
                        }
                    }

                    Section {
                        rows(addable.common)
                    } header: {
                        Text("Common Languages")
                    } footer: {
                        Text("Search to find any other language.")
                    }
                } else if matches.isEmpty {
                    Text("No Languages Found")
                        .foregroundStyle(.secondary)
                } else {
                    rows(matches)
                }
            }
            .platformNavigationTitle("Add Language")
            .searchable(text: $searchText, prompt: "Search languages")
        }

        private func rows(_ languages: [PreferredLanguage]) -> some View {
            ForEach(languages) { language in
                Button {
                    onAdd(language.code)
                    dismiss()
                } label: {
                    PreferredLanguageRow(language: language)
                        // `.plain` shrinks a List button's hit area to the text
                        // itself; without this the gap between name and code
                        // takes no tap.
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - Shared row

    private struct PreferredLanguageRow: View {
        let language: PreferredLanguage

        var body: some View {
            HStack {
                Text(verbatim: language.name)
                Spacer()
                Text(verbatim: language.code.uppercased())
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Platform helpers

    private extension View {
        /// Keeps the list permanently in edit mode so rows are always
        /// draggable — no Edit button to enter reorder mode first. Written as a
        /// modifier rather than an inline `#if` in the chain: SwiftFormat
        /// reindents adjacent `#if` blocks there and has broken the build.
        ///
        /// macOS is deliberately absent: it has no `EditMode`, and an AppKit
        /// `List` makes `onMove` rows draggable on its own, so the footer's
        /// "Drag to reorder" holds there without this.
        func alwaysReorderable() -> some View {
            #if os(iOS) || os(visionOS)
                environment(\.editMode, .constant(.active))
            #else
                self
            #endif
        }

        /// macOS gets neither the edit-mode delete badge (`alwaysReorderable`
        /// excludes it) nor a swipe, so without this the context menu is the
        /// only way to remove a language and nothing on screen says so.
        func macRemoveButton(named name: String, remove: @escaping () -> Void) -> some View {
            #if os(macOS)
                HStack(spacing: 8) {
                    self
                    Button(action: remove) {
                        Image(systemName: "minus.circle.fill")
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Remove \(name)")
                }
            #else
                self
            #endif
        }
    }

    #Preview {
        NavigationStack {
            PreferredLanguageListView(kind: .audio)
        }
    }

#endif
