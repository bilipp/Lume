//
//  CategoryLanguagePickerView.swift
//  Lume
//
//  Step one of "Select by Language" (iOS, macOS, visionOS): the languages
//  found in the playlist's category names, picked by multi-select, then a
//  push to `CategoryLanguagePreviewView`. The presenter starts the model's
//  loading and ends it when the viewer leaves the flow; `.task` here only
//  covers a presenter that did not.
//

#if !os(tvOS)
    import SwiftUI

    struct CategoryLanguagePickerView: View {
        let model: CategoryLanguageSelectionModel
        /// Receives the ids to show and to hide; the caller writes them.
        let onApply: (_ show: Set<String>, _ hide: Set<String>) -> Void

        @State private var isShowingPreview = false

        var body: some View {
            List {
                if model.isClassifying {
                    Section {
                        HStack(spacing: 12) {
                            ProgressView()
                            Text("Reading category names…")
                                .foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("categoryLanguage.classifying")
                    }
                } else if model.languages.isEmpty, model.isSuggesting {
                    Section {
                        CategoryLanguageSuggestingRow()
                    }
                } else if model.languages.isEmpty {
                    ContentUnavailableView(
                        "No Languages Found",
                        systemImage: "character.bubble",
                        description: Text("Lume couldn't tell the language of any category in this playlist.")
                    )
                    .accessibilityIdentifier("categoryLanguage.empty")
                } else {
                    // Above the list, so it is in view however many languages
                    // the playlist has.
                    Section {
                        ContinueButton(model: model) { isShowingPreview = true }
                    }

                    Section {
                        ForEach(model.languages) { language in
                            CategoryLanguageRow(model: model, language: language)
                        }
                    } header: {
                        Text("Languages in This Playlist")
                    } footer: {
                        Text("Pick the languages you watch. The next step shows which categories will be shown and which hidden before anything changes.")
                    }

                    if model.isSuggesting {
                        Section {
                            CategoryLanguageSuggestingRow()
                        }
                    }
                }
            }
            #if os(macOS)
            .listStyle(.inset(alternatesRowBackgrounds: true))
            #endif
            .platformNavigationTitle("Select by Language")
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
                .navigationDestination(isPresented: $isShowingPreview) {
                    CategoryLanguagePreviewView(model: model, onApply: onApply)
                }
                .task { await model.load() }
        }
    }

    /// Shown while the on-device model reads the names the parser could not;
    /// more languages may still appear.
    struct CategoryLanguageSuggestingRow: View {
        var body: some View {
            HStack(spacing: 12) {
                ProgressView()
                Text("Suggesting languages for the remaining categories…")
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("categoryLanguage.suggesting")
        }
    }

    /// One language with its category count; tapping toggles the selection.
    private struct CategoryLanguageRow: View {
        let model: CategoryLanguageSelectionModel
        let language: CategoryLanguageCount

        var body: some View {
            let isSelected = model.selectedLanguages.contains(language.code)
            Button {
                model.toggleLanguage(language.code)
            } label: {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(TrackLanguageMatcher.displayName(for: language.code))
                            .foregroundStyle(.primary)
                        Text("\(language.count) categories")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "checkmark")
                        .fontWeight(.semibold)
                        .foregroundStyle(Color.accentColor)
                        .opacity(isSelected ? 1 : 0)
                        .accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .accessibilityIdentifier("categoryLanguage.language.\(language.code)")
        }
    }

    /// Reads the selection in its own body, so a tap re-renders this button
    /// rather than the whole list.
    private struct ContinueButton: View {
        let model: CategoryLanguageSelectionModel
        let action: () -> Void

        var body: some View {
            Button(action: action) {
                Text("Preview Changes")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.borderless)
            .disabled(model.selectedLanguages.isEmpty)
            .accessibilityIdentifier("categoryLanguage.continue")
        }
    }

    #Preview("Select by Language") {
        NavigationStack {
            CategoryLanguagePickerView(
                model: CategoryLanguageSelectionModel(
                    candidates: CategoryLanguageCandidate.previewSamples,
                    suggester: nil
                ),
                onApply: { _, _ in }
            )
        }
    }
#endif
