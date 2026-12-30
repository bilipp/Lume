//
//  TVCategoryLanguagePreviewPane.swift
//  Lume
//
//  Step two of "Select by Language" on tvOS: what applying the picked
//  languages shows and hides, grouped by matching, no language found and
//  other languages, with single-category changes before applying. Writes
//  nothing itself; Apply hands the plan to the caller.
//

#if os(tvOS)

    import SwiftUI

    struct TVCategoryLanguagePreviewPane: View {
        let model: CategoryLanguageSelectionModel
        let onApply: (_ show: Set<String>, _ hide: Set<String>) -> Void

        private enum Focus: Hashable {
            case apply
        }

        @FocusState private var focus: Focus?

        var body: some View {
            let matching = model.candidates(in: .matching)
            let unrecognized = model.candidates(in: .unrecognized)
            let others = model.candidates(in: .otherLanguages)
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    Text("Preview Changes")
                        .font(.system(size: 34, weight: .bold))
                        .padding(.horizontal, TVSettingsMetrics.rowHPadding)

                    VStack(alignment: .leading, spacing: 8) {
                        TVCategoryLanguageSummary(model: model)

                        // Above the list, so it is reachable without scrolling
                        // past every category.
                        Button {
                            Task {
                                let plan = model.visibilityPlan()
                                onApply(plan.show, plan.hide)
                            }
                        } label: {
                            HStack(spacing: 16) {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 22, weight: .semibold))
                                Text("Apply")
                                Spacer(minLength: 0)
                            }
                        }
                        .buttonStyle(TVSettingsRowButtonStyle())
                        .focused($focus, equals: .apply)
                        .accessibilityIdentifier("categoryLanguage.apply")

                        Text("Covers the live, movie and series categories of this playlist for the current profile. Parental locks stay as they are.")
                            .font(.system(size: TVSettingsMetrics.secondaryFontSize))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, TVSettingsMetrics.rowHPadding)
                            .padding(.top, 6)
                    }

                    // One lazy stack for every group: a playlist can carry
                    // thousands of categories.
                    LazyVStack(alignment: .leading, spacing: 2) {
                        if !matching.isEmpty {
                            groupHeader(
                                "Selected Languages (\(matching.count))",
                                footer: "Shown after applying, including categories you hid before."
                            )
                            rows(matching)
                        }

                        if !unrecognized.isEmpty {
                            groupHeader(
                                "No Language Found (\(unrecognized.count))",
                                footer: "Lume couldn't tell the language of these categories. They stay as they are unless you change them."
                            )
                            TVCategoryLanguageUnrecognizedToggle(model: model)
                            rows(unrecognized)
                        }

                        if !others.isEmpty {
                            groupHeader("Other Languages (\(others.count))", footer: "Hidden after applying.")
                            rows(others)
                        }
                    }
                    .focusSection()
                }
                .frame(maxWidth: TVSettingsMetrics.contentMaxWidth, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 48)
                .padding(.vertical, 72)
            }
            .tvSettingsBackground()
            .defaultFocus($focus, .apply, priority: .userInitiated)
        }

        private func groupHeader(_ title: LocalizedStringKey, footer: LocalizedStringKey) -> some View {
            VStack(alignment: .leading, spacing: 4) {
                TVSettingsSectionLabel(title)
                Text(footer)
                    .font(.system(size: TVSettingsMetrics.secondaryFontSize))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, TVSettingsMetrics.rowHPadding)
            }
            .padding(.top, 24)
            .padding(.bottom, 8)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
        }

        private func rows(_ candidates: [CategoryLanguageCandidate]) -> some View {
            ForEach(candidates) { candidate in
                TVCategoryLanguagePreviewRow(model: model, candidate: candidate)
            }
        }
    }

    /// Reads the counts in its own body, so a single toggle re-renders this
    /// and the row rather than the whole page.
    private struct TVCategoryLanguageSummary: View {
        let model: CategoryLanguageSelectionModel

        var body: some View {
            HStack(spacing: 2) {
                TVSettingsValueRow("Will Be Shown") {
                    Text(model.shownCount, format: .number)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("categoryLanguage.shownCount")
                TVSettingsValueRow("Will Be Hidden") {
                    Text(model.hiddenCount, format: .number)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("categoryLanguage.hiddenCount")
            }
        }
    }

    /// Hides or shows every category without a language at once.
    private struct TVCategoryLanguageUnrecognizedToggle: View {
        let model: CategoryLanguageSelectionModel

        var body: some View {
            let anyVisible = model.isAnyUnrecognizedVisible
            Button {
                Task { model.setUnrecognizedVisible(!model.isAnyUnrecognizedVisible) }
            } label: {
                HStack(spacing: 16) {
                    Image(systemName: anyVisible ? "eye.slash" : "eye")
                        .font(.system(size: 22, weight: .medium))
                    Text(anyVisible ? "Hide All" : "Show All")
                    Spacer(minLength: 0)
                }
            }
            .buttonStyle(TVSettingsRowButtonStyle())
            .padding(.bottom, 6)
            .accessibilityIdentifier("categoryLanguage.unrecognizedToggle")
        }
    }

    /// A category with its type and language. The whole row is the show/hide
    /// control, so it is a full-width focus target.
    private struct TVCategoryLanguagePreviewRow: View {
        let model: CategoryLanguageSelectionModel
        let candidate: CategoryLanguageCandidate

        var body: some View {
            let isVisible = model.isVisible(candidate.id)
            let id = candidate.id
            let title = candidate.name
            Button {
                Task { model.setVisible(!model.isVisible(id), for: id) }
            } label: {
                HStack(spacing: 16) {
                    Image(systemName: isVisible ? "eye" : "eye.slash")
                        .font(.system(size: 22, weight: .semibold))
                        .frame(width: 32)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: title)
                            .font(.system(size: TVSettingsMetrics.rowFontSize))
                            .lineLimit(1)
                        details
                            .font(.system(size: TVSettingsMetrics.secondaryFontSize))
                            .opacity(0.7)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .buttonStyle(TVReorderRowButtonStyle(isLifted: false, dimmed: !isVisible))
            .accessibilityLabel(isVisible ? "Hide \(title)" : "Show \(title)")
            .accessibilityValue(details)
            .accessibilityIdentifier("categoryLanguage.toggle.\(id)")
        }

        private var details: Text {
            let languages = model.languageNames(of: candidate.id)
            let type = Text(candidate.type.localizedLabel)
            if languages.isEmpty { return type }
            return Text("\(type) · \(languages.formatted(.list(type: .and)))")
        }
    }

    #Preview("Preview Changes") {
        let model = CategoryLanguageSelectionModel(candidates: CategoryLanguageCandidate.previewSamples, suggester: nil)
        model.selectedLanguages = ["de"]
        return NavigationStack {
            TVCategoryLanguagePreviewPane(model: model, onApply: { _, _ in })
        }
        .task { await model.load() }
    }

#endif
