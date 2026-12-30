//
//  CategoryLanguagePreviewView.swift
//  Lume
//
//  Step two of "Select by Language" (iOS, macOS, visionOS): what applying the
//  picked languages shows and hides, grouped by matching, no language found
//  and other languages, with single-category changes before applying. Writes
//  nothing itself; Apply hands the plan to the caller.
//

#if !os(tvOS)
    import SwiftUI

    struct CategoryLanguagePreviewView: View {
        let model: CategoryLanguageSelectionModel
        let onApply: (_ show: Set<String>, _ hide: Set<String>) -> Void

        var body: some View {
            let matching = model.candidates(in: .matching)
            let unrecognized = model.candidates(in: .unrecognized)
            let others = model.candidates(in: .otherLanguages)
            List {
                Section {
                    CategoryLanguageSummary(model: model)
                    // Settings on Mac does not display primary-action toolbar
                    // items, so Apply stays in the list on every platform.
                    Button {
                        let plan = model.visibilityPlan()
                        onApply(plan.show, plan.hide)
                    } label: {
                        Text("Apply")
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("categoryLanguage.apply")
                } footer: {
                    Text("Covers the live, movie and series categories of this playlist for the current profile. Parental locks stay as they are.")
                }

                if model.isSuggesting {
                    Section {
                        CategoryLanguageSuggestingRow()
                    }
                }

                if !matching.isEmpty {
                    Section {
                        rows(matching)
                    } header: {
                        Text("Selected Languages (\(matching.count))")
                    } footer: {
                        Text("Shown after applying, including categories you hid before.")
                    }
                }

                if !unrecognized.isEmpty {
                    Section {
                        UnrecognizedGroupToggle(model: model)
                        rows(unrecognized)
                    } header: {
                        Text("No Language Found (\(unrecognized.count))")
                    } footer: {
                        Text("Lume couldn't tell the language of these categories. They stay as they are unless you change them.")
                    }
                }

                if !others.isEmpty {
                    Section {
                        rows(others)
                    } header: {
                        Text("Other Languages (\(others.count))")
                    } footer: {
                        Text("Hidden after applying. Languages marked as suggested were guessed on this device and may be wrong.")
                    }
                }
            }
            #if os(macOS)
            .listStyle(.inset(alternatesRowBackgrounds: true))
            #endif
            .platformNavigationTitle("Preview Changes")
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
        }

        private func rows(_ candidates: [CategoryLanguageCandidate]) -> some View {
            ForEach(candidates) { candidate in
                CategoryLanguagePreviewRow(model: model, candidate: candidate)
            }
        }
    }

    private struct CategoryLanguageSummary: View {
        let model: CategoryLanguageSelectionModel

        var body: some View {
            LabeledContent {
                Text(model.shownCount, format: .number)
            } label: {
                Label("Will Be Shown", systemImage: "eye")
            }
            .accessibilityIdentifier("categoryLanguage.shownCount")
            LabeledContent {
                Text(model.hiddenCount, format: .number)
            } label: {
                Label("Will Be Hidden", systemImage: "eye.slash")
            }
            .accessibilityIdentifier("categoryLanguage.hiddenCount")
        }
    }

    /// Hides or shows every category without a language at once.
    private struct UnrecognizedGroupToggle: View {
        let model: CategoryLanguageSelectionModel

        var body: some View {
            let anyVisible = model.isAnyUnrecognizedVisible
            Button {
                model.setUnrecognizedVisible(!anyVisible)
            } label: {
                Label(
                    anyVisible ? "Hide All" : "Show All",
                    systemImage: anyVisible ? "eye.slash" : "eye"
                )
            }
            .buttonStyle(.borderless)
            .accessibilityIdentifier("categoryLanguage.unrecognizedToggle")
        }
    }

    /// A category with its type and language, and a show/hide control styled
    /// like the one in `ContentManagementView`.
    private struct CategoryLanguagePreviewRow: View {
        let model: CategoryLanguageSelectionModel
        let candidate: CategoryLanguageCandidate

        var body: some View {
            let isVisible = model.isVisible(candidate.id)
            let title = candidate.name
            HStack(spacing: 12) {
                Button {
                    model.setVisible(!isVisible, for: candidate.id)
                } label: {
                    Image(systemName: isVisible ? "eye" : "eye.slash")
                        .foregroundStyle(isVisible ? Color.accentColor : Color.secondary)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(isVisible ? "Hide \(title)" : "Show \(title)")
                .accessibilityIdentifier("categoryLanguage.toggle.\(candidate.id)")

                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: title)
                        .foregroundStyle(isVisible ? .primary : .secondary)
                    details
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)

                Spacer(minLength: 0)
            }
        }

        @ViewBuilder
        private var details: some View {
            let languages = model.languageNames(of: candidate.id)
            let type = Text(candidate.type.localizedLabel)
            if languages.isEmpty {
                type
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(type) · \(languages.formatted(.list(type: .and)))")
                    if model.isSuggested(candidate.id) {
                        Label("Suggested Language", systemImage: "sparkles")
                            .font(.caption)
                            .foregroundStyle(.tint)
                    }
                }
            }
        }
    }
#endif
