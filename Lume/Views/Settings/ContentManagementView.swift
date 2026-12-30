//
//  ContentManagementView.swift
//  Lume
//
//  Lets the user hide and reorder the categories of the active playlist, and
//  drill into a live category to manage its individual channels. Preferences
//  live on the `Category` / `LiveStream` models (`isHidden`, `customOrder`), so
//  they're inherently per-playlist and survive re-syncs.
//
//  This view never wraps itself in a NavigationStack — it is always presented
//  inside an existing one (pushed from Settings on iOS/macOS, shown in the
//  Settings detail pane on tvOS), and relies on that ambient stack for the
//  drill-down into channel management.
//

import SwiftData
import SwiftUI

struct ContentManagementView: View {
    @Query private var playlists: [Playlist]
    @Environment(\.catalogScope) private var catalogScope
    @Environment(\.modelContext) private var modelContext
    @Environment(ProfileManager.self) private var profileManager: ProfileManager?

    @State private var selectedType: CategoryType = .live

    /// The Combined member being managed. Unset, or naming a playlist that has
    /// left the scope, it resolves to the priority-1 member.
    @State private var pickedMemberID: UUID?

    /// True while a category is lifted for placement on tvOS — used to disable
    /// the type picker and the bulk actions so they can't steal focus mid-move.
    @State private var isReordering = false

    @State private var showHideAllConfirmation = false

    /// Every category across all playlists; scoped and sorted in-memory because
    /// SwiftData can't parameterise a `@Query` on view state (the picker's type,
    /// the active playlist). That pass is anything but small — a real provider
    /// ships 1,700+ categories in a single playlist, 916 of them live — so it is
    /// resolved once per input change into `categories` below.
    @Query private var allCategories: [Category]

    /// Categories of the selected type for the active playlist, in effective
    /// order (user order if set, else the synced playlist order). Cached rather
    /// than computed: `body` reads the group three or four times per evaluation
    /// (the emptiness checks, the bulk actions, `listedCategories`), so the
    /// filter plus the tuple sort ran that many times over ~1,900 rows on every
    /// render — including on a plain hide toggle, which changes neither the
    /// membership nor the order.
    @State private var categories: [Category] = []

    /// What the screen is actually showing, and therefore what the bulk hide /
    /// show actions apply to. Identical to `categories` unless a search narrows
    /// it, which is what makes "hide all, search, show all matches" work.
    @State private var listedCategories: [Category] = []

    /// Drives the push into Select by Language. State rather than a value link
    /// so Apply can end the push, the preview above it included, in one step.
    @State private var languageRoute: CategoryLanguageRoute?
    /// In memory only, until used or the playlist or profile changes.
    /// Previous `isHidden` of the categories the last language selection changed.
    @State private var languageUndo: [String: Bool]?
    /// The active playlist's categories of every type, rebuilt with `categories`.
    @State private var playlistCategories: [Category] = []

    #if !os(tvOS)
        /// Drives the drill-in to channel management. Owned here (not by a List
        /// row's NavigationLink) so the push survives the List reloading its rows.
        @State private var selectedCategory: Category?
        /// Drives the drill-in to favorites reordering, same rationale as above.
        @State private var favoritesRoute: FavoritesRoute?
        @State private var searchText = ""
    #endif

    var body: some View {
        Group {
            if activePlaylist != nil {
                content
            } else {
                ContentUnavailableView(
                    "No Playlist",
                    systemImage: "square.stack.3d.up.slash",
                    description: Text("Add a playlist to manage its content.")
                )
            }
        }
        .onChange(of: scopeKey, initial: true) { _, _ in
            refreshCategories()
        }
        .onChange(of: searchKey) { _, _ in
            refreshListedCategories()
        }
        .hideAllConfirmation("Hide All Categories?", isPresented: $showHideAllConfirmation) {
            changeHidden { ContentOrganizer.hideAll(listedCategories) }
        }
        .navigationDestination(item: $languageRoute) { route in
            CategoryLanguageDestination(route: route, onApply: applyLanguageSelection)
        }
        .onChange(of: undoScopeKey) { _, _ in
            languageUndo = nil
        }
        #if os(tvOS)
        // tvOS pushes via NavigationLink(value:) from TVReorderableContentList.
        .navigationDestination(for: Category.self) { category in
            ChannelManagementView(category: category)
        }
        .navigationDestination(for: FavoritesRoute.self) { _ in
            FavoriteManagementView()
        }
        #else
                // iOS/macOS drives the drill-in from view-owned @State rather than a
                // value-based NavigationLink inside the List row. A row link's push is
                // cleared when the List reloads its ForEach — and it reloads on the
                // SwiftData change notification fired by ChannelManagementView's first
                // @Query fetch — so the channel list would flash up and pop straight
                // back. An item-binding push survives that reload.
        .navigationDestination(item: $selectedCategory) { category in
                    ChannelManagementView(category: category)
                }
                .navigationDestination(item: $favoritesRoute) { _ in
                    FavoriteManagementView()
                }
        #endif
    }

    // MARK: - Scoping

    private var combinedMembers: [Playlist] {
        playlists.combinedMembers(of: catalogScope)
    }

    /// Hidden and reordered categories are per playlist, so in Combined this
    /// manages the member the picker names rather than the merged scope.
    private var activePlaylist: Playlist? {
        playlists.pickedMember(pickedMemberID, in: catalogScope) ?? playlists.primaryMember(of: catalogScope)
    }

    private var memberSelection: Binding<UUID?> {
        Binding(get: { activePlaylist?.id }, set: { pickedMemberID = $0 })
    }

    /// The id prefix every Category of the active playlist shares. Empty only
    /// when there is no playlist at all, and then there is nothing to scope.
    private var playlistPrefix: String {
        activePlaylist.map { "\($0.id.uuidString)-" } ?? ""
    }

    /// Whether the active playlist has categories of any type.
    private var hasAnyCategories: Bool {
        !playlistCategories.isEmpty
    }

    /// Everything the scoped group depends on, folded into one comparable value.
    /// `allCategories.count` is what keeps the group in step with a sync adding
    /// or removing categories; the actions that rewrite `customOrder` (reorder,
    /// reset) leave the count alone and so refresh the group themselves.
    private var scopeKey: String {
        "\(playlistPrefix)|\(selectedType.rawValue)|\(allCategories.count)"
    }

    /// The undo snapshot belongs to one playlist and one profile.
    private var undoScopeKey: String {
        "\(playlistPrefix)|\(profileManager?.activeProfileID.uuidString ?? "")"
    }

    /// The live search term — always empty on tvOS, which has no search field.
    /// Folded into one property so `body`'s modifier chain needs no second `#if`
    /// (SwiftFormat reindents adjacent ones in a chain).
    private var searchKey: String {
        #if os(tvOS)
            ""
        #else
            searchText
        #endif
    }

    /// Rebuilds the scoped group, and the listed subset with it. Called from the
    /// `.onChange` hooks in `body` and from the actions that rewrite the order —
    /// never from `body` itself, which is the whole point of caching it.
    private func refreshCategories() {
        let prefix = playlistPrefix
        // A category that holds only series is listed through its stand-in.
        let scoped = prefix.isEmpty ? [] : allCategories.filter { $0.id.hasPrefix(prefix) && $0.holdsOnlySeries != true }
        playlistCategories = scoped
        categories = scoped
            .filter { $0.typeRaw == selectedType.rawValue }
            .sorted(by: ContentOrganizer.listOrder)
        refreshListedCategories()
    }

    /// Narrows the scoped group by the search field. Split out of
    /// `refreshCategories` so a keystroke re-filters without re-sorting.
    private func refreshListedCategories() {
        let search = searchKey
        guard !search.isEmpty else {
            listedCategories = categories
            return
        }
        listedCategories = categories.filter { $0.name.localizedCaseInsensitiveContains(search) }
    }

    // MARK: - Mutations

    private func move(from source: IndexSet, to destination: Int) {
        ContentOrganizer.reorder(categories, from: source, to: destination)
        // The stamp rewrites `customOrder` without changing how many categories
        // exist, so `scopeKey` doesn't move. Refresh by hand or the list snaps
        // straight back to the pre-move order.
        refreshCategories()
    }

    /// Persists a tvOS pick-up/place drop. Same story as `move`: the drop only
    /// stamps `customOrder`, so the cached group has to be re-sorted or the list
    /// falls back to the order it had before the lift.
    private func commitReorder(_ arranged: [Category]) {
        ContentOrganizer.commitOrder(arranged)
        refreshCategories()
    }

    #if !os(tvOS)
        /// A filtered list's offsets don't map onto the full group, so reordering
        /// is only offered when nothing is filtered out.
        private var moveHandler: ((IndexSet, Int) -> Void)? {
            guard searchText.isEmpty else { return nil }
            return move
        }
    #endif

    /// Reset deliberately spans the whole type rather than the listed subset:
    /// `customOrder` is stamped densely across a group, so clearing part of one
    /// would leave it half-ordered.
    private func resetCurrentType() {
        ContentOrganizer.resetOrder(categories)
        changeHidden { ContentOrganizer.showAll(categories) }
        // Clearing `customOrder` reverts the group to the playlist's own order,
        // which the cached list has to be rebuilt to show.
        refreshCategories()
    }

    /// Applies a change to the active playlist's hidden categories, noting
    /// what it shows again that the sync skipped.
    private func changeHidden(_ change: () -> Void) {
        guard let playlistID = activePlaylist?.id else {
            change()
            return
        }
        ShownContentNotice.shared.recordHideChange(playlistID: playlistID, context: modelContext, change)
    }

    /// Drill-in provider for the reorderable list: only live categories expose a
    /// channels link. Written as a function (not a ternary) so the closure type
    /// is unambiguous.
    private var categoryDrill: ((Category) -> Category)? {
        guard selectedType == .live else { return nil }
        return { $0 }
    }

    // MARK: - Select by Language

    private func startLanguageSelection() {
        languageRoute = CategoryLanguageRoute(candidates: CategoryLanguageEntry.candidates(playlistCategories))
    }

    private func applyLanguageSelection(show: Set<String>, hide: Set<String>) {
        let scoped = playlistCategories
        var previous: [String: Bool] = [:]
        changeHidden { previous = ContentOrganizer.applyVisibility(scoped, show: show, hide: hide) }
        refreshCategories()
        languageUndo = previous.isEmpty ? nil : previous
        languageRoute = nil
        CategoryLanguageEntry.announceApplied(shown: show.count, hidden: hide.count)
    }

    private func undoLanguageSelection() {
        guard let previous = languageUndo else { return }
        languageUndo = nil
        let scoped = playlistCategories
        changeHidden { ContentOrganizer.restoreVisibility(scoped, from: previous) }
        refreshCategories()
        CategoryLanguageEntry.announceUndone()
    }

    // MARK: - Platform bodies

    #if os(tvOS)
        private var content: some View {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 28) {
                        Text("Content")
                            .font(.system(size: 34, weight: .bold))
                            .padding(.horizontal, TVSettingsMetrics.rowHPadding)

                        if combinedMembers.isEmpty, let name = activePlaylist?.name {
                            Text(name)
                                .font(.system(size: 22))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, TVSettingsMetrics.rowHPadding)
                        }

                        if !isReordering {
                            NavigationLink(value: FavoritesRoute()) {
                                HStack(spacing: 14) {
                                    Image(systemName: "heart.fill")
                                    Text("Favorites")
                                    Spacer()
                                    Image(systemName: "chevron.forward")
                                }
                            }
                            .buttonStyle(TVContentActionButtonStyle())
                            .focusSection()

                            TVCategoryLanguageEntry(
                                canSelect: hasAnyCategories,
                                canUndo: languageUndo != nil,
                                select: startLanguageSelection,
                                undo: undoLanguageSelection
                            )
                        }

                        if !combinedMembers.isEmpty {
                            tvMemberPicker
                        }

                        tvTypePicker

                        tvCategoryList(proxy: proxy)

                        // Below the list, so appearing never moves the focused row.
                        ShownContentSyncNote(playlist: activePlaylist)
                            .disabled(isReordering)
                    }
                    .tvSettingsPaneContent()
                }
            }
        }

        private var tvMemberPicker: some View {
            VStack(alignment: .leading, spacing: 8) {
                CombinedMemberPicker(members: combinedMembers, selection: memberSelection)
                    .disabled(isReordering)
                Text("In Combined View, hidden and reordered categories still belong to each playlist. Pick the playlist to manage.")
                    .font(.system(size: 20))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, TVSettingsMetrics.rowHPadding)
            }
        }

        private var tvTypePicker: some View {
            HStack(spacing: 12) {
                ForEach(CategoryType.allCases) { type in
                    Button {
                        selectedType = type
                    } label: {
                        Text(type.label)
                    }
                    .buttonStyle(TVSettingsActionButtonStyle(prominent: selectedType == type))
                }
            }
            .focusSection()
            .padding(.bottom, 4)
            .disabled(isReordering)
        }

        @ViewBuilder
        private func tvCategoryList(proxy: ScrollViewProxy) -> some View {
            HStack {
                TVSettingsSectionLabel("Categories")
                Spacer()
                ContentBulkActionButtons(
                    showAll: { changeHidden { ContentOrganizer.showAll(listedCategories) } },
                    hideAll: { showHideAllConfirmation = true },
                    reset: resetCurrentType
                )
                .disabled(isReordering)
            }

            if isReordering {
                Text("Move up or down to position, then select to place. Press Menu to cancel.")
                    .font(.system(size: 20))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, TVSettingsMetrics.rowHPadding)
            }

            if categories.isEmpty {
                Text("Nothing to manage yet. Sync this playlist first.")
                    .font(.system(size: 22))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, TVSettingsMetrics.rowHPadding)
                    .padding(.vertical, 8)
            } else {
                TVReorderableContentList(
                    items: categories,
                    title: { $0.name },
                    isHidden: { $0.isHidden },
                    drillValue: categoryDrill,
                    onToggleHidden: { category in changeHidden { category.isHidden.toggle() } },
                    onCommitOrder: commitReorder,
                    isReordering: $isReordering,
                    scrollProxy: proxy,
                    isRestricted: { $0.isRestricted },
                    onToggleRestricted: { $0.toggleRestricted(in: modelContext) }
                )
            }
        }
    #else
        private var content: some View {
            List {
                Section {
                    Button {
                        favoritesRoute = FavoritesRoute()
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "heart.fill")
                                .foregroundStyle(.red)
                            Text("Favorites")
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
                } footer: {
                    Text("Reorder all your favorite channels, movies, and series in one list.")
                }

                if !combinedMembers.isEmpty {
                    Section {
                        CombinedMemberPicker(members: combinedMembers, selection: memberSelection)
                    } footer: {
                        Text("In Combined View, hidden and reordered categories still belong to each playlist. Pick the playlist to manage.")
                    }
                }

                Section {
                    Picker("Type", selection: $selectedType) {
                        ForEach(CategoryType.allCases) { type in
                            Text(type.label).tag(type)
                        }
                    }
                    .pickerStyle(.segmented)
                    .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                    .listRowBackground(Color.clear)
                }

                ShownContentSyncNote(playlist: activePlaylist)

                CategoryLanguageEntrySection(
                    canSelect: hasAnyCategories,
                    canUndo: languageUndo != nil,
                    select: startLanguageSelection,
                    undo: undoLanguageSelection
                )

                if !categories.isEmpty {
                    Section {
                        ContentBulkActionsRow(
                            showAll: { changeHidden { ContentOrganizer.showAll(listedCategories) } },
                            hideAll: { showHideAllConfirmation = true },
                            reset: resetCurrentType
                        )
                    }
                }

                Section {
                    if categories.isEmpty {
                        Text("Nothing to manage yet. Sync this playlist first.")
                            .foregroundStyle(.secondary)
                    } else if listedCategories.isEmpty {
                        Text("No categories match your search.")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(listedCategories) { category in
                            ContentManageRow(
                                title: category.name,
                                isHidden: category.isHidden,
                                isRestricted: category.isRestricted,
                                drillInValue: selectedType == .live ? category : nil,
                                onToggleHidden: { changeHidden { category.isHidden.toggle() } },
                                onToggleRestricted: { category.toggleRestricted(in: modelContext) },
                                onDrillIn: { selectedCategory = $0 }
                            )
                        }
                        .onMove(perform: moveHandler)
                    }
                } header: {
                    Text("Categories")
                } footer: {
                    Text(footerText)
                }
            }
            #if os(macOS)
            .listStyle(.inset(alternatesRowBackgrounds: true))
            #endif
            .searchable(text: $searchText, prompt: Text("Search Categories"))
            .platformNavigationTitle("Content")
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
                .toolbar {
                    #if os(iOS)
                        ToolbarItem(placement: .topBarTrailing) {
                            EditButton()
                        }
                    #endif
                }
        }

        private var footerText: String {
            let lead = selectedType == .live
                ? String(localized: "Hide categories to remove them from Live TV, or tap a category to manage its channels.")
                : String(localized: "Hide categories to remove them from \(selectedType.label).")
            let controls = String(localized: "Lock a category to hide it from child profiles. Drag to reorder.")
            let bulk = String(localized: "Show All and Hide All apply to whatever the list is showing, so you can search first and bulk-apply to the matches.")
            let reset = String(localized: "Reset restores the playlist's order and shows everything.")
            return [lead, controls, bulk, reset].joined(separator: " ")
        }
    #endif
}

// MARK: - iOS / macOS row

#if !os(tvOS)
    /// One reorderable category row: a leading hide toggle, the name, and an
    /// optional trailing link into channel management (live only). Hiding and
    /// reordering are deliberately separate modes — reorder happens in edit mode
    /// (drag handles), hiding in normal mode — which sidesteps the edit-mode /
    /// in-row-control interaction traps.
    private struct ContentManageRow: View {
        let title: String
        let isHidden: Bool
        let isRestricted: Bool
        let drillInValue: Category?
        let onToggleHidden: () -> Void
        let onToggleRestricted: () -> Void
        let onDrillIn: (Category) -> Void

        var body: some View {
            HStack(spacing: 12) {
                Button(action: onToggleHidden) {
                    Image(systemName: isHidden ? "eye.slash" : "eye")
                        .foregroundStyle(isHidden ? Color.secondary : Color.accentColor)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(isHidden ? "Show \(title)" : "Hide \(title)")

                Button(action: onToggleRestricted) {
                    Image(systemName: isRestricted ? "lock.fill" : "lock.open")
                        .foregroundStyle(isRestricted ? Color.orange : Color.secondary)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(isRestricted ? "Unrestrict \(title)" : "Restrict \(title)")

                Text(title)
                    .foregroundStyle(isHidden ? .secondary : .primary)

                Spacer()

                if let drillInValue {
                    Button {
                        onDrillIn(drillInValue)
                    } label: {
                        HStack(spacing: 4) {
                            Text("Channels")
                                .font(.callout)
                            Image(systemName: "chevron.forward")
                                .font(.caption2)
                                .fontWeight(.semibold)
                        }
                        .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                }
            }
        }
    }
#endif

#Preview("Content Management") {
    NavigationStack {
        ContentManagementView()
    }
    .modelContainer(previewContainer())
}
