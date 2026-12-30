//
//  TVCategoryLanguagePane.swift
//  Lume
//
//  Step one of "Select by Language" on tvOS: the languages found in the
//  playlist's category names, picked by multi-select, then a push to
//  `TVCategoryLanguagePreviewPane`. Writes nothing; Apply hands the plan to
//  the caller.
//

#if os(tvOS)

    import SwiftUI

    struct TVCategoryLanguagePane: View {
        let model: CategoryLanguageSelectionModel
        /// Receives the ids to show and to hide; the caller writes them.
        let onApply: (_ show: Set<String>, _ hide: Set<String>) -> Void

        @State private var isShowingPreview = false
        @FocusState private var focusedCode: String?

        var body: some View {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    Text("Select by Language")
                        .font(.system(size: 34, weight: .bold))
                        .padding(.horizontal, TVSettingsMetrics.rowHPadding)

                    if model.isClassifying {
                        HStack(spacing: 16) {
                            ProgressView()
                            Text("Reading category names…")
                        }
                        .tvSettingsSecondaryText()
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("categoryLanguage.classifying")
                    } else if model.languages.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("No Languages Found")
                                .font(.system(size: TVSettingsMetrics.rowFontSize, weight: .semibold))
                                .padding(.horizontal, TVSettingsMetrics.rowHPadding)
                            Text("Lume couldn't tell the language of any category in this playlist.")
                                .tvSettingsSecondaryText()
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("categoryLanguage.empty")
                    } else {
                        // Above the list, so it is reachable without scrolling
                        // past every language.
                        TVCategoryLanguageContinueButton(model: model) { isShowingPreview = true }

                        VStack(alignment: .leading, spacing: 8) {
                            TVSettingsSectionLabel("Languages in This Playlist")
                            LazyVStack(spacing: 2) {
                                ForEach(model.languages) { language in
                                    TVCategoryLanguageRow(model: model, language: language)
                                        .focused($focusedCode, equals: language.code)
                                }
                            }
                            .focusSection()

                            Text("Pick the languages you watch. The next step shows which categories will be shown and which hidden before anything changes.")
                                .font(.system(size: TVSettingsMetrics.secondaryFontSize))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, TVSettingsMetrics.rowHPadding)
                                .padding(.top, 6)
                        }
                    }
                }
                .frame(maxWidth: TVSettingsMetrics.contentMaxWidth, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 48)
                .padding(.vertical, 72)
            }
            .tvSettingsBackground()
            .defaultFocus($focusedCode, model.languages.first?.code, priority: .userInitiated)
            // The rows appear only once the names are read, after the push has
            // already placed focus, so the first language is focused then.
            .onChange(of: model.isClassifying) { _, isClassifying in
                guard !isClassifying, let first = model.languages.first?.code else { return }
                focusedCode = first
            }
            .navigationDestination(isPresented: $isShowingPreview) {
                TVCategoryLanguagePreviewPane(model: model, onApply: onApply)
            }
            .task { await model.load() }
        }
    }

    /// One language with its category count; Select toggles it.
    private struct TVCategoryLanguageRow: View {
        let model: CategoryLanguageSelectionModel
        let language: CategoryLanguageCount

        var body: some View {
            let isSelected = model.selectedLanguages.contains(language.code)
            let code = language.code
            Button {
                Task { model.toggleLanguage(code) }
            } label: {
                HStack(spacing: 16) {
                    Image(systemName: "checkmark")
                        .font(.system(size: 22, weight: .semibold))
                        .opacity(isSelected ? 1 : 0)
                        .accessibilityHidden(true)
                    Text(verbatim: TrackLanguageMatcher.displayName(for: code))
                    Spacer(minLength: 16)
                    Text("\(language.count) categories")
                        .font(.system(size: TVSettingsMetrics.secondaryFontSize))
                        .opacity(0.6)
                }
            }
            .buttonStyle(TVSettingsRowButtonStyle())
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .accessibilityIdentifier("categoryLanguage.language.\(code)")
        }
    }

    /// Reads the selection in its own body, so a pick re-renders this button
    /// rather than the whole page.
    private struct TVCategoryLanguageContinueButton: View {
        let model: CategoryLanguageSelectionModel
        let action: () -> Void

        var body: some View {
            Button(action: action) {
                HStack(spacing: 16) {
                    Text("Preview Changes")
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.forward")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
            }
            .buttonStyle(TVSettingsRowButtonStyle())
            .disabled(model.selectedLanguages.isEmpty)
            .accessibilityIdentifier("categoryLanguage.continue")
        }
    }

    #Preview("Select by Language") {
        NavigationStack {
            TVCategoryLanguagePane(
                model: CategoryLanguageSelectionModel(
                    candidates: CategoryLanguageCandidate.previewSamples,
                    suggester: nil
                ),
                onApply: { _, _ in }
            )
        }
    }

#endif
