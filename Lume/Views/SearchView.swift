//
//  SearchView.swift
//  Lume
//
//  Global search across all content
//

import SwiftData
import SwiftUI

struct SearchView: View {
    @Namespace private var animationNamespace
    @Environment(\.modelContext) private var modelContext
    @Environment(\.contentRestriction) private var restriction
    /// The playlists searched: one playlist, or the Combined members, which
    /// replace "Search All Playlists" while Combined is selected.
    @Environment(\.catalogScope) private var catalogScope
    #if os(macOS)
        @Environment(\.openWindow) private var openWindow
    #endif
    @Query private var allPlaylists: [Playlist]

    /// The playlists search may reach. Without Pro that is the free one only,
    /// so "Search All Playlists" never surfaces a locked playlist's catalog.
    private var playlists: [Playlist] {
        allPlaylists.unlocked()
    }

    @AppStorage(SearchSettings.searchAllPlaylistsKey)
    private var searchAllPlaylists = SearchSettings.searchAllPlaylistsDefault
    @State private var searchText = ""
    @State private var debouncedSearchText = ""
    @State private var selectedFilter: ContentFilter = .all
    @AppStorage(LibrarySettings.groupDuplicateTitlesKey)
    private var groupDuplicateTitles = LibrarySettings.groupDuplicateTitlesDefault
    @State private var results: [SearchResult] = []
    /// Aggregated user state of the grouped results, loaded once per result set.
    @State private var groupStates = TitleGroupStates.empty
    @State private var playingMedia: PlayableMedia?
    @State private var activeNaturalQuery: ParsedNaturalQuery?
    @State private var forceNameSearch = false
    #if os(macOS)
        @State private var aiQueryUsed: String?
        @State private var aiHeadline: String?
        @State private var aiIsLoading = false
        @State private var aiError: String?
        @State private var aiTask: Task<Void, Never>?
    #endif

    /// Max matches fetched per content type. Keeps the result set bounded so the
    /// list stays responsive even when a playlist holds tens of thousands of items.
    private let resultLimit = 50

    // How long typing has to pause before a query runs. Longer on tvOS: a
    // remote enters a letter every second or so, which a short debounce turns
    // into a full search and list rebuild per letter while the keyboard is
    // still being driven.
    #if os(tvOS)
        private static let debounce: Duration = .milliseconds(700)
    #else
        private static let debounce: Duration = .milliseconds(300)
    #endif

    /// Whether the content filter is on screen. tvOS keeps it up while the
    /// query is empty too, so the first letter doesn't restructure the list
    /// under the keyboard.
    private var showsFilter: Bool {
        #if os(tvOS)
            true
        #else
            !trimmedQuery.isEmpty
        #endif
    }

    private var trimmedQuery: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        let scope = catalogScope
        let searched = searchedScope
        NavigationStack {
            List {
                if showsFilter {
                    Picker("Filter", selection: $selectedFilter) {
                        ForEach(ContentFilter.allCases) { filter in
                            Text(filter.label).tag(filter)
                        }
                    }
                    .pickerStyle(.segmented)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                }

                if trimmedQuery.isEmpty {
                    ContentUnavailableView(
                        "Search",
                        systemImage: "magnifyingglass",
                        description: Text("Search for movies, series, or live TV channels")
                    )
                } else {
                    if let natural = activeNaturalQuery, !forceNameSearch {
                        HStack(spacing: 8) {
                            Label("Instant filter", systemImage: "line.3.horizontal.decrease.circle.fill")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Color.accentColor)
                            ForEach(natural.matchedSummaryTokens.prefix(4), id: \.self) { token in
                                Text(verbatim: token)
                                    .font(.caption)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(.quaternary, in: Capsule())
                            }
                            Spacer()
                            Button("Match by name") {
                                forceNameSearch = true
                                Task { await updateResults() }
                            }
                            .font(.caption)
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }

                    #if os(macOS)
                        askChatGPTBar(in: searched)
                    #endif

                    // Results — only show "No Results" once a query has actually
                    // been run, so it doesn't flash while the input is debouncing.
                    if results.isEmpty {
                        if !debouncedSearchText.isEmpty {
                            ContentUnavailableView.search
                        }
                    } else {
                        Section {
                            ForEach(results) { result in
                                switch result {
                                case let .movie(movie):
                                    NavigationLink(value: movie) {
                                        SearchResultRow(result: result, playlistName: playlistName(for: result, in: searched))
                                            .matchedTransitionSourceIfAvailable(id: movie.id, in: animationNamespace)
                                    }
                                    .mediaFavoriteMenu(
                                        isFavorite: { showsFavorite(movie) },
                                        onToggleFavorite: { toggleFavorite(movie) }
                                    )
                                case let .series(series):
                                    NavigationLink(value: series) {
                                        SearchResultRow(result: result, playlistName: playlistName(for: result, in: searched))
                                            .matchedTransitionSourceIfAvailable(id: series.id, in: animationNamespace)
                                    }
                                    .mediaFavoriteMenu(
                                        isFavorite: { showsFavorite(series) },
                                        onToggleFavorite: { toggleFavorite(series) }
                                    )
                                case let .liveStream(stream):
                                    Button {
                                        playChannel(stream)
                                    } label: {
                                        SearchResultRow(result: result, playlistName: playlistName(for: result, in: searched))
                                    }
                                    .buttonStyle(.plain)
                                    .liveChannelMenu(
                                        stream: stream,
                                        isFavorite: stream.isFavorite,
                                        onToggleFavorite: { LiveChannelFavorites.toggle(stream, in: modelContext) }
                                    )
                                }
                            }
                        } header: {
                            Text("\(results.count) Results")
                        }
                    }
                }
            }
            .searchField(text: $searchText)
            .navigationDestination(for: Movie.self) { movie in
                MovieDetailView(movie: movie, animationNamespace: animationNamespace)
                #if os(iOS)
                    .navigationTransition(.zoom(sourceID: movie.id, in: animationNamespace))
                #endif
            }
            .navigationDestination(for: Series.self) { series in
                SeriesDetailView(series: series, animationNamespace: animationNamespace)
                #if os(iOS)
                    .navigationTransition(.zoom(sourceID: series.id, in: animationNamespace))
                #endif
            }
            .personDestination()
            .task { _ = await SearchVocabularyService.shared.load() }
            .task(id: searchText) {
                // Debounce raw keystrokes. .task(id:) cancels the in-flight task
                // (including this sleep) the instant searchText changes, so the
                // fetch below only fires once typing actually pauses.
                forceNameSearch = false
                #if os(macOS)
                    if aiQueryUsed != trimmedQuery {
                        aiTask?.cancel()
                        aiIsLoading = false
                        aiError = nil
                        aiQueryUsed = nil
                        aiHeadline = nil
                    }
                #endif
                let trimmed = trimmedQuery
                guard !trimmed.isEmpty else {
                    debouncedSearchText = ""
                    activeNaturalQuery = nil
                    return
                }
                try? await Task.sleep(for: Self.debounce)
                guard !Task.isCancelled else { return }
                debouncedSearchText = trimmed
            }
            .task(id: SearchKey(
                text: debouncedSearchText,
                filter: selectedFilter,
                allPlaylists: searchAllPlaylists,
                scopeToken: scope.token,
                grouped: groupDuplicateTitles
            )) {
                // Re-run whenever the settled query or the filter changes.
                // Filter changes are instant (no debounce on the segmented control).
                await updateResults()
            }
        }
        #if os(iOS) || os(tvOS)
        .fullScreenCover(item: $playingMedia) { media in
            FullScreenPlayerView(media: media)
        }
        #endif
        .recordActionFlow(observesWhileVisible: false)
    }

    // MARK: - Playback

    /// The playlists this search covers (see `SearchRequest.searchedScope`).
    private var searchedScope: CatalogScope {
        SearchRequest.searchedScope(
            catalogScope, allPlaylistIDs: playlists.map(\.id), searchAllPlaylists: searchAllPlaylists
        )
    }

    /// The owning playlist's name, only while several playlists contribute the
    /// row's type: with one in play it's the same badge on every row, and the
    /// point of it is telling identically-named rows from different providers
    /// apart.
    private func playlistName(for result: SearchResult, in searched: CatalogScope) -> String? {
        guard searched.namesMembers(for: result.tab) else { return nil }
        return playlists.owner(ofContentID: result.contentID)?.name
    }

    private func playChannel(_ stream: LiveStream) {
        // Cross-playlist search surfaces channels the active playlist can't
        // stream: a live URL is built from its playlist's server, credentials
        // and portal, so playing a foreign channel with the active playlist
        // asks the wrong provider for it. Stream ids are per-provider integers,
        // so that doesn't reliably fail — it can quietly play whichever channel
        // holds the same id over there.
        guard let media = PlayableMedia.from(stream: stream, ownedByOneOf: playlists) else { return }
        if ExternalPlayback.open(media) { return }
        #if os(macOS)
            MacPlayerWindowRouter.shared.play(media, using: openWindow)
        #else
            playingMedia = media
        #endif
    }

    // MARK: - Searching

    /// Runs the search. Locally synced content (all Xtream/m3u content and
    /// Stalker live channels) is matched with bounded, predicate-based fetches
    /// on a background context — even a bounded `LIKE '%q%'` scan can't use an
    /// index, so the fetch returns only `Sendable` identifiers that the view
    /// context hydrates by id, and the debounce keeps typing off the main
    /// thread. A Stalker portal's movies/series aren't synced, so they come
    /// from the portal's dedicated search API instead (see `searchStalker`).
    private func updateResults() async {
        let query = debouncedSearchText
        guard !query.isEmpty else {
            results = []
            groupStates = .empty
            activeNaturalQuery = nil
            return
        }

        let scope = catalogScope
        // Outside Combined the scope is the one playlist shown.
        let playlist = scope.isCombined ? nil : playlists.primaryMember(of: scope)
        let filter = selectedFilter
        let wantMovies = filter == .all || filter == .movies
        let wantSeries = filter == .all || filter == .series
        let wantLive = filter == .all || filter == .liveTV
        let searched = searchedScope

        // Instant zero-AI natural query path (e.g. "action movies", "unwatched sci-fi over 8").
        if !forceNameSearch,
           let natural = NaturalSearchParser.parse(query),
           (wantMovies || wantSeries) {
            activeNaturalQuery = natural
            let container = modelContext.container
            let excluded = restriction.excludedCategoryIDs
            let limit = resultLimit
            let hits = await Task.detached(priority: .userInitiated) {
                NaturalSearchExecutor.execute(
                    container: container,
                    parsed: natural,
                    scope: searched,
                    excludedCategoryIDs: excluded,
                    limit: limit
                )
            }.value
            guard !Task.isCancelled else { return }
            let filtered = hydrateAIHits(hits, wantMovies: wantMovies, wantSeries: wantSeries)
            groupStates = groupDuplicateTitles ? TitleGroupStates(results: filtered, in: modelContext) : .empty
            results = filtered
            return
        }
        activeNaturalQuery = nil

        // A Stalker portal's movies/series aren't synced locally, so they can
        // only be found through the portal's own search API — asked of every
        // Stalker playlist in scope, not just the active one. Live TV (which
        // *is* synced) and every other source type use the local predicate
        // search. Cross-playlist search still runs the local pass too, so other
        // playlists' synced content is included.
        let usePortalForVODSeries = playlist?.sourceType == .stalker && !searchAllPlaylists
        let portal = await portalSearch(query: query, scope: searched, wantMovies: wantMovies, wantSeries: wantSeries)
        guard !Task.isCancelled else { return }

        let localHits = await localSearch(
            query: query, scope: searched,
            wantMovies: wantMovies && !usePortalForVODSeries,
            wantSeries: wantSeries && !usePortalForVODSeries,
            wantLive: wantLive
        )
        guard !Task.isCancelled else { return }

        let assembled = assembleResults(query: query, portal: portal, localHits: localHits, scope: searched)
        groupStates = groupDuplicateTitles ? TitleGroupStates(results: assembled, in: modelContext) : .empty
        results = assembled
    }

    // MARK: - Grouped favorites

    #if os(macOS)
        @ViewBuilder
        private func askChatGPTBar(in searched: CatalogScope) -> some View {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    Image(systemName: "sparkles")
                        .foregroundStyle(Color.accentColor)
                    if aiIsLoading {
                        ProgressView().controlSize(.small)
                        Text("Asking ChatGPT…")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else if let headline = aiHeadline, aiQueryUsed == trimmedQuery {
                        Text(headline)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Describe a plot, mood, or memory in any language")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    Button {
                        runAskChatGPT(in: searched)
                    } label: {
                        Label("Ask ChatGPT", systemImage: "sparkles")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(aiIsLoading || trimmedQuery.count < 3)
                }
                if let aiError {
                    Text(aiError)
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
        }

        private func runAskChatGPT(in searched: CatalogScope) {
            let prompt = trimmedQuery
            guard prompt.count >= 3 else { return }
            aiTask?.cancel()
            aiIsLoading = true
            aiError = nil
            aiTask = Task {
                do {
                    let response = try await AskChatGPTSearch.search(
                        description: prompt,
                        scope: searched,
                        excludedCategoryIDs: restriction.excludedCategoryIDs,
                        container: modelContext.container
                    )
                    guard !Task.isCancelled else { return }
                    let hits = SearchHits(movies: response.movieIDs, series: response.seriesIDs)
                    let mapped = hydrateAIHits(hits, wantMovies: true, wantSeries: true)
                    groupStates = groupDuplicateTitles ? TitleGroupStates(results: mapped, in: modelContext) : .empty
                    results = mapped
                    aiQueryUsed = prompt
                    aiHeadline = response.collectionName
                    aiIsLoading = false
                } catch {
                    guard !Task.isCancelled else { return }
                    aiError = error.localizedDescription
                    aiIsLoading = false
                }
            }
        }
    #endif

    private func hydrateAIHits(_ hits: SearchHits, wantMovies: Bool, wantSeries: Bool) -> [SearchResult] {
        var combined: [SearchResult] = []
        if wantMovies {
            for id in hits.movies {
                if let movie = modelContext.model(for: id) as? Movie {
                    combined.append(.movie(movie))
                }
            }
        }
        if wantSeries {
            for id in hits.series {
                if let series = modelContext.model(for: id) as? Series {
                    combined.append(.series(series))
                }
            }
        }
        return combined
    }

    private func showsFavorite(_ movie: Movie) -> Bool {
        groupDuplicateTitles ? groupStates.state(of: movie).isFavorite : movie.isFavorite
    }

    private func showsFavorite(_ series: Series) -> Bool {
        groupDuplicateTitles ? groupStates.state(of: series).isFavorite : series.isFavorite
    }

    private func toggleFavorite(_ movie: Movie) {
        guard groupDuplicateTitles else {
            _ = MediaFavorites.toggle(movie, in: modelContext)
            return
        }
        groupStates.toggleFavorite(.movie(movie), in: modelContext)
        groupStates.reload(.movie(movie), in: modelContext)
    }

    private func toggleFavorite(_ series: Series) {
        guard groupDuplicateTitles else {
            _ = MediaFavorites.toggle(series, in: modelContext)
            return
        }
        groupStates.toggleFavorite(.series(series), in: modelContext)
        groupStates.reload(.series(series), in: modelContext)
    }

    /// Portal search hits (element ids) from every Stalker playlist in scope.
    /// A Stalker catalog's movies and series are never synced into the store,
    /// so the portal's own search API is the only way to reach them — which
    /// left a non-active Stalker playlist invisible to search whatever
    /// "Search All Playlists" was set to, since the local pass has nothing of
    /// its VOD to find.
    private func portalSearch(
        query: String, scope: CatalogScope, wantMovies: Bool, wantSeries: Bool
    ) async -> (movies: [String], series: [String]) {
        let targets = portalPlaylists(in: scope)
        guard !targets.isEmpty, wantMovies || wantSeries else { return ([], []) }
        let manager = ContentSyncManager(modelContainer: modelContext.container)
        var movies: [[String]] = []
        var series: [[String]] = []
        // One portal at a time: these are separate providers, each with its own
        // connection allowance, and a Stalker middleware is quick to refuse a
        // second session. The debounce means only a settled query gets here,
        // and cancellation stops the walk before the next portal is asked.
        for playlist in targets {
            guard !Task.isCancelled else { break }
            let hits = await manager.searchStalker(
                query: query, playlist: playlist,
                includeMovies: wantMovies && scope.contributes(.movies, from: playlist.id),
                includeSeries: wantSeries && scope.contributes(.series, from: playlist.id),
                limit: resultLimit
            )
            movies.append(hits.movies)
            series.append(hits.series)
        }
        // Each portal ranks its own hits, so rotate rather than concatenate.
        return (interleaved(movies, limit: resultLimit), interleaved(series, limit: resultLimit))
    }

    /// The Stalker playlists this search asks directly (see
    /// `SearchRequest.portalCandidateIDs`).
    private func portalPlaylists(in scope: CatalogScope) -> [Playlist] {
        SearchRequest.portalCandidateIDs(in: scope)
            .compactMap { id in playlists.first { $0.id == id } }
            .filter { $0.sourceType == .stalker }
    }

    /// Bounded local predicate search, run off the main thread.
    private func localSearch(
        query: String, scope: CatalogScope, wantMovies: Bool, wantSeries: Bool, wantLive: Bool
    ) async -> SearchHits {
        // Scope to the active playlist unless cross-playlist search is on, in
        // which case every playlist is named and each gets its own share of the
        // budget — one catalog would otherwise fill all `resultLimit` rows and
        // the others would look unsearched. Every catalog row's id carries its
        // playlist's UUID as a prefix (see `SearchScope.playlistIDPrefix`), so a
        // prefix test on the indexed `id` limits results to that playlist.
        // Hidden/restricted categories are excluded in the fetch rather than
        // afterwards, so `resultLimit` isn't spent on rows the viewer will
        // never see. In Combined each member is searched only for the types
        // it contributes.
        var request = SearchRequest(
            query: query,
            searching: scope,
            wantMovies: wantMovies,
            wantSeries: wantSeries,
            wantLive: wantLive,
            excludedCategoryIDs: restriction.excludedCategoryIDs,
            limit: resultLimit
        )
        if groupDuplicateTitles { request.titleOverFetch = TitleGrouping.overFetch }
        let container = modelContext.container
        // Warmed when the screen appears; nil until the first build, which
        // only costs the spelling and typo passes.
        let vocabulary = await SearchVocabularyService.shared.load()
        // `Task.detached` starts an unstructured task, which does not inherit
        // this one's cancellation: every keystroke that settled into a query
        // used to leave its scans running to the end, so on a large catalog the
        // superseded work piled up behind the query the viewer is waiting for.
        // Forwarding the cancellation lets `SearchFetcher` bail between its
        // scans; the partial hits it returns are dropped by
        // `updateResults`, which is the task being cancelled.
        let fetch = Task.detached(priority: .userInitiated) {
            SearchFetcher.fetch(container: container, request: request, vocabulary: vocabulary)
        }
        return await withTaskCancellationHandler {
            await fetch.value
        } onCancel: {
            fetch.cancel()
        }
    }

    /// Hydrates the hits in the view context and lists them in
    /// `SearchResultMerge` order. The local fetches deliberately run without
    /// an ORDER BY so SQLite can stop at the per-type limit instead of sorting
    /// every match first (see `SearchFetcher.fetch`); the ranking is applied
    /// here, over at most `resultLimit` hydrated rows per type.
    private func assembleResults(
        query: String, portal: (movies: [String], series: [String]), localHits: SearchHits, scope: CatalogScope
    ) -> [SearchResult] {
        let restriction = restriction
        let merge = SearchResultMerge(
            words: SearchText.queryWords(query),
            limit: resultLimit,
            hides: { restriction.hides(categoryID: $0) },
            grouping: groupDuplicateTitles ? TitleGrouping.Ranking(scope: scope) : nil
        )
        return merge.merge(
            movies: SearchSectionRows(
                portal: hydrateMovies(ids: portal.movies),
                exact: hydrateSearchHits(localHits.movies, in: modelContext),
                typo: hydrateSearchHits(localHits.typoMovies, in: modelContext)
            ),
            series: SearchSectionRows(
                portal: hydrateSeries(ids: portal.series),
                exact: hydrateSearchHits(localHits.series, in: modelContext),
                typo: hydrateSearchHits(localHits.typoSeries, in: modelContext)
            ),
            streams: SearchSectionRows(
                exact: hydrateSearchHits(localHits.streams, in: modelContext),
                typo: hydrateSearchHits(localHits.typoStreams, in: modelContext)
            )
        )
    }

    /// Fetches `Movie` rows for the given ids in one query, returned in id order.
    private func hydrateMovies(ids: [String]) -> [Movie] {
        guard !ids.isEmpty else { return [] }
        let fetched = (try? modelContext.fetch(
            FetchDescriptor<Movie>(predicate: #Predicate { ids.contains($0.id) })
        )) ?? []
        let byId = Dictionary(fetched.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return ids.compactMap { byId[$0] }
    }

    /// Fetches `Series` rows for the given ids in one query, returned in id order.
    private func hydrateSeries(ids: [String]) -> [Series] {
        guard !ids.isEmpty else { return [] }
        let fetched = (try? modelContext.fetch(
            FetchDescriptor<Series>(predicate: #Predicate { ids.contains($0.id) })
        )) ?? []
        let byId = Dictionary(fetched.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return ids.compactMap { byId[$0] }
    }
}

// MARK: - Search field

private extension View {
    /// The search field, pinned at the top wherever it lands in the
    /// navigation bar — iPad, the More list, and some iPhones — where it would
    /// otherwise stay hidden until the list is pulled down (iPadOS 26 even
    /// parks it as a collapsed magnifier button). Where the search tab puts
    /// the field in the tab bar instead, that placement still wins.
    func searchField(text: Binding<String>) -> some View {
        modifier(SearchFieldModifier(text: text))
    }
}

private struct SearchFieldModifier: ViewModifier {
    @Binding var text: String
    #if os(tvOS)
        @State private var fieldText = FieldText()
    #endif

    func body(content: Content) -> some View {
        #if os(tvOS)
            content.searchable(text: fieldBinding, prompt: "Movies, Series, Live TV...")
        #else
            content.searchable(text: $text, placement: placement, prompt: "Movies, Series, Live TV...")
        #endif
    }

    #if os(tvOS)
        /// Text typed on the iPhone Remote keyboard appears in the field and is
        /// then deleted again, from the second letter on — the known tvOS
        /// `.searchable` fight between the remote session and SwiftUI writing
        /// its binding back into the field. The getter here answers with the
        /// text the field itself last reported, read from a plain reference
        /// rather than view state, so a write-back can never carry an older
        /// value than the one on screen.
        private var fieldBinding: Binding<String> {
            let fieldText = fieldText
            return Binding(
                get: { fieldText.value },
                set: { newValue in
                    fieldText.value = newValue
                    text = newValue
                }
            )
        }
    #endif

    private var placement: SearchFieldPlacement {
        #if os(iOS)
            .navigationBarDrawer(displayMode: .always)
        #else
            .automatic
        #endif
    }
}

#if os(tvOS)
    /// The search field's latest text. A class, and deliberately not
    /// observable: writing it must not schedule a view update of its own.
    private final class FieldText {
        var value = ""
    }
#endif

// MARK: - Search Key

/// Identity for the fetch task: re-run when the settled query text, the active
/// content filter, the cross-playlist search preference or the playlists in
/// scope change.
private struct SearchKey: Equatable {
    let text: String
    let filter: ContentFilter
    let allPlaylists: Bool
    let scopeToken: String
    let grouped: Bool
}

/// The aggregated favorite state behind grouped search results, read in one
/// lookup per type rather than per row.
private extension TitleGroupStates {
    init(results: [SearchResult], in context: ModelContext) {
        var movieKeys: [String] = []
        var seriesKeys: [String] = []
        for result in results {
            switch result {
            case let .movie(movie): if let key = movie.titleGroupKey { movieKeys.append(key) }
            case let .series(series): if let key = series.titleGroupKey { seriesKeys.append(key) }
            case .liveStream: break
            }
        }
        self.init(
            movies: TitleGroupStateLookup.movies(keys: movieKeys, in: context),
            series: TitleGroupStateLookup.series(keys: seriesKeys, in: context)
        )
    }
}
