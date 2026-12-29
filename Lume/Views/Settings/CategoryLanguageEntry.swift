//
//  CategoryLanguageEntry.swift
//  Lume
//
//  The way into Select by Language from Categories & Channels: the push and, on iOS, macOS and visionOS, the entry and undo rows.
//

import SwiftUI

/// A push into Select by Language. Identity is the push, not the model.
struct CategoryLanguageRoute: Hashable {
    let id = UUID()
    let model: CategoryLanguageSelectionModel
    /// The model's reading, started here rather than by the picker's
    /// `.task`, which ends when the preview covers the picker and would take
    /// the suggestions with it. Ends with the last copy of the route, which
    /// also covers the whole screen going away with the push still open.
    private let load: CategoryLanguageLoad

    init(
        candidates: [CategoryLanguageCandidate],
        suggester: (any CategoryLanguageSuggesting)? = CategoryLanguageSuggestions.suggesterForThisDevice()
    ) {
        let model = CategoryLanguageSelectionModel(candidates: candidates, suggester: suggester)
        self.model = model
        load = CategoryLanguageLoad(Task { [weak model] in await model?.load() })
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

/// Cancels the model's reading when the route that owns it is released.
private final nonisolated class CategoryLanguageLoad: Sendable {
    private let task: Task<Void, Never>

    init(_ task: Task<Void, Never>) {
        self.task = task
    }

    deinit {
        task.cancel()
    }
}

/// Step one of Select by Language for the platform.
struct CategoryLanguageDestination: View {
    let route: CategoryLanguageRoute
    let onApply: (_ show: Set<String>, _ hide: Set<String>) -> Void

    var body: some View {
        #if os(tvOS)
            TVCategoryLanguagePane(model: route.model, onApply: onApply)
        #else
            CategoryLanguagePickerView(model: route.model, onApply: onApply)
        #endif
    }
}

#if os(tvOS)
    /// The Select by Language and Undo rows under Favorites.
    struct TVCategoryLanguageEntry: View {
        let canSelect: Bool
        let canUndo: Bool
        let select: () -> Void
        let undo: () -> Void

        private enum Focus: Hashable {
            case select
        }

        /// Only moves focus off the Undo row before it disappears.
        @FocusState private var focus: Focus?

        var body: some View {
            if canSelect || canUndo {
                rows
            }
        }

        private var rows: some View {
            VStack(alignment: .leading, spacing: 12) {
                if canSelect {
                    Button {
                        Task { select() }
                    } label: {
                        HStack(spacing: 14) {
                            Image(systemName: "character.bubble")
                            Text("Select by Language")
                            Spacer()
                            Image(systemName: "chevron.forward")
                        }
                    }
                    .buttonStyle(TVContentActionButtonStyle())
                    .focused($focus, equals: .select)
                    .accessibilityIdentifier("contentManagement.selectByLanguage")
                }
                if canUndo {
                    Button {
                        if canSelect { focus = .select }
                        Task { undo() }
                    } label: {
                        HStack(spacing: 14) {
                            Image(systemName: "arrow.uturn.backward")
                            Text("Undo Language Selection")
                            Spacer()
                        }
                    }
                    .buttonStyle(TVContentActionButtonStyle())
                    .accessibilityIdentifier("contentManagement.undoLanguageSelection")
                }
            }
            .focusSection()
        }
    }
#else
    struct CategoryLanguageEntrySection: View {
        let canSelect: Bool
        let canUndo: Bool
        let select: () -> Void
        let undo: () -> Void

        var body: some View {
            if canSelect || canUndo {
                rows
            }
        }

        private var rows: some View {
            Section {
                if canSelect {
                    Button(action: select) {
                        HStack(spacing: 12) {
                            Image(systemName: "character.bubble")
                                .foregroundStyle(.tint)
                            Text("Select by Language")
                                .foregroundStyle(.primary)
                            Spacer()
                            Image(systemName: "chevron.forward")
                                .font(.caption2)
                                .fontWeight(.semibold)
                                .foregroundStyle(.secondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("contentManagement.selectByLanguage")
                }
                if canUndo {
                    Button(action: undo) {
                        Label("Undo Language Selection", systemImage: "arrow.uturn.backward")
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("contentManagement.undoLanguageSelection")
                }
            } footer: {
                Text("Show the live, movie and series categories in the languages you pick and hide the rest.")
            }
        }
    }
#endif

enum CategoryLanguageEntry {
    /// Snapshots in the order Categories & Channels lists them, per type.
    static func candidates(_ categories: [Category]) -> [CategoryLanguageCandidate] {
        categories
            .sorted { lhs, rhs in
                lhs.typeRaw == rhs.typeRaw ? ContentOrganizer.listOrder(lhs, rhs) : lhs.typeRaw < rhs.typeRaw
            }
            .map { CategoryLanguageCandidate(id: $0.id, name: $0.name, type: $0.type, isHidden: $0.isHidden) }
    }

    static func announceApplied(shown: Int, hidden: Int) {
        AccessibilityNotification.Announcement(
            String(localized: "Language selection applied: \(shown) categories shown, \(hidden) hidden.")
        ).post()
    }

    static func announceUndone() {
        AccessibilityNotification.Announcement(String(localized: "Language selection undone.")).post()
    }
}
