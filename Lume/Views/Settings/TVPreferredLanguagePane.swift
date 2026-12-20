//
//  TVPreferredLanguagePane.swift
//  Lume
//
//  The tvOS Player pane's preferred-language sub-pages: a kind's ordered
//  list with reorder and remove controls, and the add picker one level
//  deeper. Its own view so each kind keeps its own stored list.
//

import SwiftUI

#if os(tvOS)

    struct TVPreferredLanguagePane: View {
        let pane: SettingsView.PreferredLanguagePane
        let drillInFocus: FocusState<TVSettingsDrillIn?>.Binding
        let navigate: (SettingsView.PreferredLanguagePane?) -> Void

        /// Comma-separated preferred languages, empty meaning no preference (see `PreferredLanguageList`).
        @AppStorage private var raw: String

        init(
            pane: SettingsView.PreferredLanguagePane,
            drillInFocus: FocusState<TVSettingsDrillIn?>.Binding,
            navigate: @escaping (SettingsView.PreferredLanguagePane?) -> Void
        ) {
            self.pane = pane
            self.drillInFocus = drillInFocus
            self.navigate = navigate
            _raw = AppStorage(wrappedValue: pane.kind.defaultValue, pane.kind.storageKey)
        }

        private var kind: PreferredLanguageKind {
            pane.kind
        }

        var body: some View {
            switch pane {
            case .list: orderDetail
            case .add: addDetail
            }
        }

        /// The stored list, most-preferred first. Empty is the shipped default
        /// and means "no preference".
        private var codes: [String] {
            PreferredLanguageList.decode(raw)
        }

        /// Deferred: the reorder and remove buttons run inside the focus
        /// engine's animated context, and rewriting the list rebuilds the
        /// `ForEach` under it. Mutating on the next turn lets the engine finish
        /// the move it is already animating and keeps focus on the row.
        private func setCodes(_ codes: [String]) {
            let encoded = PreferredLanguageList.encode(codes)
            Task { raw = encoded }
        }

        private func move(at index: Int, by offset: Int) {
            var list = codes
            guard list.move(at: index, by: offset) else { return }
            setCodes(list)
        }

        private func remove(at index: Int) {
            var list = codes
            guard list.indices.contains(index) else { return }
            list.remove(at: index)
            setCodes(list)
        }

        private var orderDetail: some View {
            let codes = codes
            return VStack(alignment: .leading, spacing: 28) {
                Text(kind.title)
                    .font(.system(size: 34, weight: .bold))
                    .padding(.horizontal, TVSettingsMetrics.rowHPadding)

                VStack(alignment: .leading, spacing: 8) {
                    TVSettingsSectionLabel("Preferred Order")

                    if codes.isEmpty {
                        Text("No Preferred Languages")
                            .tvSettingsSecondaryText()
                    } else {
                        VStack(spacing: 2) {
                            ForEach(Array(codes.enumerated()), id: \.element) { index, code in
                                orderRow(code: code, index: index, count: codes.count)
                            }
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    Button {
                        navigate(.add(kind))
                    } label: {
                        HStack(spacing: 16) {
                            Text("Add Language")
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.forward")
                                .font(.system(size: 20, weight: .semibold))
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .buttonStyle(TVSettingsRowButtonStyle())
                    .focused(drillInFocus, equals: kind.addDrillIn)

                    Text(kind.footer)
                        .font(.system(size: 20))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, TVSettingsMetrics.rowHPadding)
                        .padding(.top, 6)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }

        /// One row of the ordered list: the language's name, reorder controls
        /// and a remove button.
        private func orderRow(code: String, index: Int, count: Int) -> some View {
            let name = TrackLanguageMatcher.displayName(for: code)
            return TVSettingsReorderRow(
                name: name,
                index: index,
                count: count,
                onMove: { move(at: index, by: $0) },
                onRemove: { remove(at: index) },
                leading: {
                    Text(verbatim: name)
                        .font(.system(size: TVSettingsMetrics.rowFontSize))
                }
            )
        }

        /// The add picker: the device's own languages first, then the curated
        /// shortlist. Deliberately not the full ISO list — several hundred
        /// focusable rows is a scroll and VoiceOver hazard on tvOS, and this
        /// pane has no search field.
        private var addDetail: some View {
            let addable = PreferredLanguageCatalog.addable(excluding: codes)

            return VStack(alignment: .leading, spacing: 28) {
                Text("Add Language")
                    .font(.system(size: 34, weight: .bold))
                    .padding(.horizontal, TVSettingsMetrics.rowHPadding)

                if !addable.suggested.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        TVSettingsSectionLabel("Suggested")
                        VStack(spacing: 2) {
                            ForEach(addable.suggested) { addRow($0) }
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    TVSettingsSectionLabel("Common Languages")
                    if addable.common.isEmpty {
                        Text("No Languages Found")
                            .tvSettingsSecondaryText()
                    } else {
                        VStack(spacing: 2) {
                            ForEach(addable.common) { addRow($0) }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }

        private func addRow(_ language: PreferredLanguage) -> some View {
            Button {
                setCodes(codes + [language.code])
                navigate(.list(kind))
            } label: {
                HStack(spacing: 16) {
                    Text(verbatim: language.name)
                    Spacer(minLength: 16)
                    Text(verbatim: language.code.uppercased())
                        .font(.system(size: TVSettingsMetrics.secondaryFontSize).monospaced())
                        .opacity(0.6)
                }
            }
            .buttonStyle(TVSettingsRowButtonStyle())
        }
    }

#endif
