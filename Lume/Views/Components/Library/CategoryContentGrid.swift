//
//  CategoryContentGrid.swift
//  Lume
//
//  Shared grid and preview-row components used by both Movies and Series
//  category views, minimising duplication between the two.
//

import SwiftData
import SwiftUI

// MARK: - Full Category Content Grid ("Show All")

struct CategoryContentGrid<Item: Identifiable & Hashable & CategoryGridItem, Card: View>: View {
    let title: String
    let items: [Item]
    let animationNamespace: Namespace.ID?
    let emptyTitle: LocalizedStringKey
    let emptyIcon: String
    let emptyDescription: LocalizedStringKey
    @Binding var sortRaw: String
    /// Whether to surface the content sort menu. Categories are user-sortable;
    /// the Favorites / Recently Watched collections have an intrinsic order
    /// (alphabetical / most-recent-first) and pass `false` to hide it.
    var showsSortMenu: Bool = true
    /// Called when the last item appears, so a paginating caller can fetch the
    /// next page. Nil callers load their full set up front (unchanged behavior).
    var onLoadMore: (() -> Void)?
    /// Overrides the favorite menu for grouped titles, which read as favorite
    /// when any copy is. Nil uses the row's own flag and `MediaFavorites`.
    var favoriteMenu: CategoryFavoriteMenu<Item>?
    @Environment(\.modelContext) private var modelContext
    @ViewBuilder let card: (Item) -> Card

    private let columns = [GridItem(.adaptive(minimum: PosterCardMetrics.gridMinimum), spacing: PosterCardMetrics.gridSpacing)]

    var body: some View {
        ScrollView {
            // tvOS suppresses the system navigation title (it renders centred and
            // the tab bar only shows the section, not the category), so we surface
            // the category name as a leading-aligned heading in the content itself.
            #if os(tvOS)
                Text(title)
                    .font(.largeTitle)
                    .fontWeight(.bold)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal)
                    .padding(.top, 40)
            #endif

            if items.isEmpty {
                ContentUnavailableView(
                    emptyTitle,
                    systemImage: emptyIcon,
                    description: Text(emptyDescription)
                )
                .padding(.top, 40)
            } else {
                LazyVGrid(columns: columns, spacing: PosterCardMetrics.gridSpacing) {
                    ForEach(items) { item in
                        NavigationLink(value: item) {
                            card(item)
                                .matchedTransitionSourceIfAvailable(id: item.id, in: animationNamespace)
                        }
                        .posterCardButtonStyle()
                        .onAppear {
                            if let onLoadMore, item.id == items.last?.id { onLoadMore() }
                        }
                        .mediaFavoriteMenu(
                            isFavorite: { favoriteMenu?.isFavorite(item) ?? item.isFavorite },
                            onToggleFavorite: { toggleFavorite(item) }
                        )
                    }
                }
                .padding()
            }
        }
        .browseActivity()
        // tvOS surfaces sorting through the tab bar's library controls instead of a
        // toolbar, mirroring the main browse views.
        #if !os(tvOS)
            .navigationTitle(title)
            .toolbar {
                ToolbarItem(placement: .automatic) {
                    ContentSortMenu(sortRaw: $sortRaw)
                }
            }
        #endif
    }

    private func toggleFavorite(_ item: Item) {
        if let favoriteMenu {
            favoriteMenu.toggle(item)
        } else {
            item.toggleFavorite(in: modelContext)
        }
    }
}

/// How a category surface reads and toggles a card's favorite when the card
/// stands for every copy of its title.
struct CategoryFavoriteMenu<Item> {
    let isFavorite: (Item) -> Bool
    let toggle: (Item) -> Void
}

// MARK: - Category Grid ("Show All" tiles)

/// A grid of lightweight, query-free category tiles shown beneath the inline
/// preview rows. Each tile behaves exactly like a row's "Show All" link,
/// navigating to that category's full grid via `NavigationLink(value:)`.
///
/// Only the first few categories render as inline preview rows — every preview
/// row carries its own live `@Query`, so a playlist with dozens of categories
/// would otherwise spin up dozens of concurrent fetches and stutter the browse
/// screen. Surfacing the long tail as plain name tiles keeps it fast.
struct CategoryGridSection: View {
    private let title: Text
    private let isMemberHeader: Bool
    let categories: [Category]

    private let columns = [GridItem(.adaptive(minimum: CategoryTileMetrics.minimum), spacing: CategoryTileMetrics.spacing)]

    /// A titled group is a Combined member's tiles, headed by the playlist's
    /// own name.
    init(group: LibraryCategoryLayout.Group) {
        if let name = group.title {
            title = Text(verbatim: name)
            isMemberHeader = true
        } else {
            title = Text("All Categories")
            isMemberHeader = false
        }
        categories = group.categories
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            title
                .font(.headline)
                .fontWeight(.bold)
                .foregroundStyle(.secondary)
                .padding(.horizontal)
                .accessibilityAddTraits(isMemberHeader ? .isHeader : [])

            LazyVGrid(columns: columns, spacing: CategoryTileMetrics.spacing) {
                ForEach(categories) { category in
                    NavigationLink(value: category) {
                        CategoryTile(name: category.name)
                    }
                    .posterCardButtonStyle()
                }
            }
            .padding(.horizontal)
        }
    }
}

/// A lightweight, query-free name tile. Shared by `CategoryGridSection` and the
/// genre browse grid — both surface a flat list of names that navigate onward.
struct CategoryTile: View {
    let name: String

    // On the 10-foot UI the focus engine owns selection feedback: the focused
    // tile brightens to a solid plate with dark text (the standard tvOS card
    // affordance), while the rest sit on a quiet material. `isFocused` is set
    // for the focused button's label subtree, which is where this tile renders.
    #if os(tvOS)
        @Environment(\.isFocused) private var isFocused
    #endif

    var body: some View {
        Text(name)
            .font(CategoryTileMetrics.font)
            .fontWeight(.semibold)
            .lineLimit(2)
            .minimumScaleFactor(0.7)
            .multilineTextAlignment(.center)
            .foregroundStyle(foreground)
            .frame(maxWidth: .infinity)
            .frame(height: CategoryTileMetrics.height)
            .padding(.horizontal)
            .background(background)
            .clipShape(RoundedRectangle(cornerRadius: CategoryTileMetrics.cornerRadius, style: .continuous))
        #if os(tvOS)
            // Animate the brighten in lockstep with the focus scale supplied
            // by TVCardButtonStyle so the plate and text don't pop.
            .animation(.easeOut(duration: 0.18), value: isFocused)
        #endif
    }

    private var foreground: Color {
        #if os(tvOS)
            isFocused ? .black : .primary
        #else
            .primary
        #endif
    }

    @ViewBuilder
    private var background: some View {
        #if os(tvOS)
            // A solid white layer crossfaded over the resting material — keeping
            // both layers present (rather than swapping view identity) lets the
            // focus transition interpolate cleanly.
            Rectangle()
                .fill(.ultraThinMaterial)
                .overlay(Color.white.opacity(isFocused ? 1 : 0))
        #else
            Rectangle().fill(.ultraThinMaterial)
        #endif
    }
}

enum CategoryTileMetrics {
    #if os(tvOS)
        static let minimum: CGFloat = 320
        static let spacing: CGFloat = 36
        static let height: CGFloat = 100
        static let cornerRadius: CGFloat = 12
        /// `.title3` (~38pt on tvOS) overwhelms a name tile; a tighter fixed size
        /// reads cleanly beside the poster cards and matches their title weight.
        static let font: Font = .system(size: 26, weight: .semibold)
    #else
        static let minimum: CGFloat = 160
        static let spacing: CGFloat = 16
        static let height: CGFloat = 72
        static let cornerRadius: CGFloat = 10
        static let font: Font = .subheadline
    #endif
}

// MARK: - Category Preview Row

struct CategoryPreviewRow<Item: Identifiable & Hashable & CategoryGridItem, Card: View>: View {
    let category: Category
    let items: [Item]
    /// Whether the category holds more items than this preview shows. When false,
    /// the "Show All" link is hidden — there's nothing more to see, unless
    /// opening the category is what loads it.
    let hasMore: Bool
    let animationNamespace: Namespace.ID?
    let emptyMessage: LocalizedStringKey
    /// See `CategoryContentGrid.favoriteMenu`.
    var favoriteMenu: CategoryFavoriteMenu<Item>?
    @Environment(\.modelContext) private var modelContext
    @ViewBuilder let card: (Item) -> Card

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(category.name)
                    .font(.headline)
                    .fontWeight(.bold)
                    .foregroundStyle(.secondary)

                Spacer()

                if hasMore || category.awaitsStalkerImport {
                    NavigationLink(value: category) {
                        Text("Show All")
                            .font(.subheadline)
                    }
                }
            }
            .padding(.horizontal)

            if items.isEmpty {
                Text(emptyMessage)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: PosterCardMetrics.railSpacing) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                            NavigationLink(value: item) {
                                card(item)
                                    .matchedTransitionSourceIfAvailable(id: item.id, in: animationNamespace)
                            }
                            .posterCardButtonStyle()
                            .mediaFavoriteMenu(
                                isFavorite: { favoriteMenu?.isFavorite(item) ?? item.isFavorite },
                                onToggleFavorite: { toggleFavorite(item) }
                            )
                            .onAppear { prefetchUpcoming(from: index) }
                        }
                    }
                    .padding(.horizontal)
                    .padding(.vertical, PosterCardMetrics.railVerticalPadding)
                }
                .scrollClipDisabled()
                .frame(height: PosterCardMetrics.rowHeight)
                .onAppear { prefetchUpcoming(from: -1) }
            }
        }
    }

    private func prefetchUpcoming(from index: Int) {
        let urls = items.dropFirst(index + 1).prefix(6).compactMap { item -> URL? in
            if let movie = item as? Movie {
                return TMDBClient.upgradedPosterURL(URL(string: movie.streamIcon ?? ""))
            }
            if let series = item as? Series {
                return TMDBClient.upgradedPosterURL(URL(string: series.cover ?? ""))
            }
            if let title = item as? CategoryTitle {
                switch title {
                case let .movie(movie): return TMDBClient.upgradedPosterURL(URL(string: movie.streamIcon ?? ""))
                case let .series(series): return TMDBClient.upgradedPosterURL(URL(string: series.cover ?? ""))
                }
            }
            return nil
        }
        guard !urls.isEmpty else { return }
        let targetSize = PosterCardMetrics.posterHeight
        Task { await ImagePipeline.shared.prefetch(urls, maxPixelSize: targetSize) }
    }

    private func toggleFavorite(_ item: Item) {
        if let favoriteMenu {
            favoriteMenu.toggle(item)
        } else {
            item.toggleFavorite(in: modelContext)
        }
    }
}

// MARK: - Movie Category View

struct MovieCategoryView: View {
    let category: Category
    var animationNamespace: Namespace.ID?
    @Environment(\.modelContext) private var modelContext
    @Environment(\.contentRestriction) private var restriction

    @AppStorage(SortStorageKey.movieContent) private var contentSortRaw: String = ContentSortOption.playlist.rawValue
    @AppStorage(LibrarySettings.groupDuplicateTitlesKey)
    private var groupDuplicateTitles = LibrarySettings.groupDuplicateTitlesDefault

    /// The category's movies, and the series a Stalker portal lists with them.
    @State private var titles: [CategoryTitle] = []
    /// Favorite and watched state of the loaded titles' other copies, looked
    /// up once per page.
    @State private var groupStates = TitleGroupStates()
    @State private var canLoadMore = true
    @State private var isLoadingPage = false
    /// True while a Stalker category's content is being fetched from the portal
    /// on first open — drives the loading overlay.
    @State private var isImporting = false
    /// The sort the current pages were loaded for. Pushing a detail cancels and
    /// (on pop) re-runs `.task`; reloading page one there would discard the
    /// loaded pages and reset the scroll position. Reload only when this differs.
    @State private var loadedSort: String?

    /// A category in a large IPTV playlist can hold thousands of titles; fetch a
    /// page at a time and load the next as the grid nears the end, rather than
    /// hydrating the whole category into memory at once.
    private let pageSize = 100

    private var contentSort: ContentSortOption {
        ContentSortOption(rawValue: contentSortRaw) ?? .playlist
    }

    /// The sort and grouping the loaded pages were fetched for.
    private var loadKey: String {
        "\(contentSortRaw)|\(groupDuplicateTitles)"
    }

    /// The playlist when it's a Stalker portal, whose categories are imported
    /// on demand rather than synced whole.
    private var stalkerPlaylist: Playlist? {
        guard let playlist = category.playlist, playlist.sourceType == .stalker else { return nil }
        return playlist
    }

    var body: some View {
        grid
            .overlay {
                if isImporting, titles.isEmpty {
                    ProgressView("Loading…")
                }
            }
            .task(id: loadKey) {
                // Back from a detail screen, which may have changed a copy's
                // state, so only the group states are re-read.
                guard loadedSort != loadKey else {
                    refreshGroupStates()
                    return
                }
                loadedSort = loadKey
                titles = []
                groupStates = .empty
                canLoadMore = true
                await importStalkerContentIfNeeded()
                loadNextPage()
                await revalidateStalkerContentIfStale()
            }
    }

    @ViewBuilder
    private var grid: some View {
        let base = CategoryContentGrid(
            title: category.name,
            items: titles,
            animationNamespace: animationNamespace,
            emptyTitle: "No Movies",
            emptyIcon: "film.stack",
            emptyDescription: "This category has no movies",
            sortRaw: $contentSortRaw,
            onLoadMore: { loadNextPage() },
            favoriteMenu: CategoryFavoriteMenu(
                isFavorite: { groupStates.isFavorite(title: $0) },
                toggle: { groupStates.toggleFavorite(title: $0, in: modelContext) }
            ),
            card: { title in
                CategoryTitleCard(title: title, fillsWidth: true)
            }
        )
        .environment(\.titleGroupStates, groupStates)
        // Pull-to-refresh re-imports a Stalker category from the portal without
        // waiting out `Category.stalkerContentTTL`. Not offered for fully-synced
        // sources.
        #if !os(tvOS)
            if stalkerPlaylist != nil {
                base.refreshable { await reimportStalkerContent() }
            } else {
                base
            }
        #else
            base
        #endif
    }

    private func loadNextPage() {
        guard canLoadMore, !isLoadingPage else { return }
        isLoadingPage = true
        defer { isLoadingPage = false }
        let page = fetchTitles(after: titles, limit: pageSize)
        titles.append(contentsOf: page)
        if page.count < pageSize { canLoadMore = false }
        groupStates.add(page, in: modelContext)
    }

    private func fetchTitles(after loaded: [CategoryTitle] = [], limit: Int) -> [CategoryTitle] {
        CategoryTitleQuery(
            categoryId: category.id,
            seriesCategoryId: category.stalkerSeriesCategoryId.flatMap { restriction.hides(categoryID: $0) ? nil : $0 },
            grouped: groupDuplicateTitles,
            sort: contentSort
        )
        .fetch(after: loaded, limit: limit, in: modelContext)
    }

    private func refreshGroupStates() {
        groupStates = TitleGroupStates(of: titles, in: modelContext)
    }

    /// Imports the category from the portal the first time it's opened (Stalker
    /// only; other sources are already fully synced).
    private func importStalkerContentIfNeeded() async {
        guard let playlist = stalkerPlaylist, category.contentImportedAt == nil else { return }
        await runStalkerImport(playlist: playlist)
    }

    /// Re-imports a previously imported category once its content outlives
    /// `Category.stalkerContentTTL`, then swaps the refreshed rows in beneath
    /// the grid. Runs after the local pages are already showing, so the user
    /// browses the cached snapshot while the portal walk happens — the only
    /// refresh path on tvOS, which has no pull-to-refresh.
    private func revalidateStalkerContentIfStale() async {
        guard let playlist = stalkerPlaylist,
              category.contentImportedAt != nil, category.stalkerContentStale else { return }
        await runStalkerImport(playlist: playlist)
        reloadLoadedPages()
    }

    private func reimportStalkerContent() async {
        guard let playlist = stalkerPlaylist else { return }
        await runStalkerImport(playlist: playlist)
        titles = []
        groupStates = .empty
        canLoadMore = true
        loadNextPage()
    }

    /// Re-fetches the already-loaded window in place. Row identity is stable
    /// (persistent model ids), so unchanged items keep the scroll position;
    /// only added/removed titles shift.
    private func reloadLoadedPages() {
        let window = max(titles.count, pageSize)
        titles = fetchTitles(limit: window)
        canLoadMore = titles.count == window
        refreshGroupStates()
    }

    private func runStalkerImport(playlist: Playlist) async {
        isImporting = true
        defer { isImporting = false }
        let manager = ContentSyncManager(modelContainer: modelContext.container)
        _ = try? await manager.importStalkerCategory(apiId: category.apiId, type: .vod, playlist: playlist)
    }
}

// MARK: - Movie Category Preview

struct MovieCategoryPreview: View {
    let category: Category
    private let limit: Int
    private let sort: ContentSortOption
    @Query private var movies: [Movie]
    @Query private var series: [Series]
    var animationNamespace: Namespace.ID?
    @Environment(\.modelContext) private var modelContext
    @Environment(\.contentRestriction) private var restriction
    @State private var groupStates = TitleGroupStates()

    /// - Parameter grouped: lists each title once (its category primary); the
    ///   caller re-keys the view when it changes, since `@Query` is fixed here.
    init(category: Category, limit: Int, sort: ContentSortOption, grouped: Bool, animationNamespace: Namespace.ID? = nil) {
        self.category = category
        self.limit = limit
        self.sort = sort
        self.animationNamespace = animationNamespace
        var descriptor = CategoryGridQuery.movies(categoryId: category.id, grouped: grouped, sortBy: sort.movieDescriptors)
        // Fetch one extra so we can tell whether a full grid would show more.
        descriptor.fetchLimit = limit + 1
        _movies = Query(descriptor)
        var seriesDescriptor = CategoryGridQuery.series(
            categoryId: category.stalkerSeriesCategoryId ?? "", grouped: grouped, sortBy: sort.seriesDescriptors
        )
        seriesDescriptor.fetchLimit = limit + 1
        _series = Query(seriesDescriptor)
    }

    var body: some View {
        let visibleSeries = restriction.hides(categoryID: category.stalkerSeriesCategoryId) ? [] : series
        let shown = Array(CategoryTitle.merge(movies: movies, series: visibleSeries, sort: sort).prefix(limit))
        CategoryPreviewRow(
            category: category,
            items: shown,
            hasMore: movies.count + visibleSeries.count > limit,
            animationNamespace: animationNamespace,
            emptyMessage: "No movies in this category",
            favoriteMenu: CategoryFavoriteMenu(
                isFavorite: { groupStates.isFavorite(title: $0) },
                toggle: { groupStates.toggleFavorite(title: $0, in: modelContext) }
            ),
            card: { title in
                CategoryTitleCard(title: title)
            }
        )
        .environment(\.titleGroupStates, groupStates)
        .task(id: shown.compactMap(\.titleGroupKey)) {
            let movieKeys = shown.compactMap { title -> String? in
                if case let .movie(movie) = title { return movie.titleGroupKey }
                return nil
            }
            let seriesKeys = shown.compactMap { title -> String? in
                if case let .series(series) = title { return series.titleGroupKey }
                return nil
            }
            guard !movieKeys.isEmpty || !seriesKeys.isEmpty else { groupStates = TitleGroupStates(); return }
            let container = modelContext.container
            let loaded = await Task.detached(priority: .utility) {
                let bg = ModelContext(container)
                let movies = movieKeys.isEmpty ? [:] : TitleGroupStateLookup.movies(keys: movieKeys, in: bg)
                let series = seriesKeys.isEmpty ? [:] : TitleGroupStateLookup.series(keys: seriesKeys, in: bg)
                return TitleGroupStates(movies: movies, series: series)
            }.value
            if !Task.isCancelled { groupStates = loaded }
        }
    }
}

/// Renders a pre-warmed Movies category preview row backed by `BrowseCategoryPrewarmer`
/// so scrolling does not execute a synchronous `@Query` on the main thread.
struct PrewarmedMovieCategoryRow: View {
    let category: Category
    let prewarmer: BrowseCategoryPrewarmer
    var animationNamespace: Namespace.ID?
    @Environment(\.modelContext) private var modelContext

    var body: some View {
        if let slice = prewarmer.movieSlices[category.id] {
            CategoryPreviewRow(
                category: category,
                items: slice.items,
                hasMore: slice.hasMore,
                animationNamespace: animationNamespace,
                emptyMessage: "No movies in this category",
                favoriteMenu: CategoryFavoriteMenu(
                    isFavorite: { prewarmer.movieGroupStates.isFavorite(title: $0) },
                    toggle: { prewarmer.toggleFavorite(title: $0, in: modelContext) }
                ),
                card: { title in
                    CategoryTitleCard(title: title)
                }
            )
            .environment(\.titleGroupStates, prewarmer.movieGroupStates)
            .environment(\.precomputedWatchedSeriesIDs, prewarmer.fullyWatchedSeriesIDs)
        } else {
            VStack(alignment: .leading, spacing: 12) {
                Text(category.name)
                    .font(.headline)
                    .fontWeight(.bold)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal)
                Color.clear
                    .frame(height: PosterCardMetrics.rowHeight)
            }
        }
    }
}

// MARK: - Previews

#Preview("Movie Category Grid") {
    let container = previewContainer()
    let categories = (try? container.mainContext.fetch(FetchDescriptor<Category>())) ?? []
    let category = categories.first { $0.typeRaw == "vod" } ?? categories[0]
    return NavigationStack {
        MovieCategoryView(category: category, animationNamespace: nil)
    }
    .modelContainer(container)
}

#Preview("Movie Category Empty") {
    let container = previewContainer()
    let emptyCategory = Category(apiId: "999", name: "Empty Category", parentId: 0, type: .vod, playlist: PreviewData.samplePlaylist)
    return NavigationStack {
        MovieCategoryView(category: emptyCategory, animationNamespace: nil)
    }
    .modelContainer(container)
}
