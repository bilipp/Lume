//
//  SearchFetching.swift
//  Lume
//
//  The off-main fetch behind `SearchView` and the predicates it runs. Split out
//  of the view file to keep it within the size limit; the predicates are also
//  `internal` so the tests can run them against a SQLite store, where their SQL
//  is actually generated.
//

import SwiftData
import SwiftUI

// MARK: - Off-main search fetch

/// The matched rows' persistent identifiers, grouped by type. Plain value type
/// so it can cross back from the background fetch context.
nonisolated struct SearchHits {
    var movies: [PersistentIdentifier] = []
    var series: [PersistentIdentifier] = []
    var streams: [PersistentIdentifier] = []
    /// Rows only a typo pass found, never one of the rows above; listed
    /// after all of them.
    var typoMovies: [PersistentIdentifier] = []
    var typoSeries: [PersistentIdentifier] = []
    var typoStreams: [PersistentIdentifier] = []

    var exactCount: Int {
        movies.count + series.count + streams.count
    }
}

/// The settled query and the per-type toggles, bundled so the off-main fetch
/// takes a single `Sendable` value.
nonisolated struct SearchRequest {
    let query: String
    /// The playlists to search, by `id.uuidString`. One id scopes the results
    /// to that playlist; several give each its own share of the budget; empty
    /// searches the store unscoped (there is no playlist yet).
    let playlistIDs: [String]
    let wantMovies: Bool
    let wantSeries: Bool
    let wantLive: Bool
    let excludedCategoryIDs: Set<String>
    /// Max rows per content type, across every playlist searched.
    let limit: Int
    /// Movies and series read `limit` times this when duplicate titles are
    /// grouped: copies collapse into one result after the fetch.
    var titleOverFetch = 1
    /// Per-type playlists replacing `playlistIDs` for that type — Combined,
    /// where each member contributes only the types switched on for it. A type
    /// mapped to no playlist searches nothing, never the whole store.
    var playlistIDsByTab: [PlaylistTab: [String]]?

    /// The fetches one type is split into: one per playlist, so a single
    /// catalog can't spend the whole budget on its own. Scoping keys off the
    /// row's playlist-prefixed `id` (see `SearchScope.playlistIDPrefix`), so a
    /// playlist's uncategorised titles are inside its own scope.
    var scopes: [SearchScope] {
        guard !playlistIDs.isEmpty else {
            return [SearchScope(playlistID: "", restrictToPlaylist: false, excluded: excludedCategoryIDs)]
        }
        return playlistIDs.map {
            SearchScope(playlistID: $0, restrictToPlaylist: true, excluded: excludedCategoryIDs)
        }
    }

    func wants(_ tab: PlaylistTab) -> Bool {
        switch tab {
        case .movies: wantMovies
        case .series: wantSeries
        case .liveTV: wantLive
        }
    }

    func scopes(for tab: PlaylistTab) -> [SearchScope] {
        guard let ids = playlistIDsByTab?[tab] else { return scopes }
        return ids.map {
            SearchScope(playlistID: $0, restrictToPlaylist: true, excluded: excludedCategoryIDs)
        }
    }
}

nonisolated extension SearchRequest {
    /// The playlists a search covers: Combined keeps its members and their
    /// types and takes the place of "Search All Playlists"; outside Combined
    /// that setting picks between every playlist, for every type, and the one
    /// shown.
    static func searchedScope(
        _ scope: CatalogScope, allPlaylistIDs: [UUID], searchAllPlaylists: Bool
    ) -> CatalogScope {
        guard !scope.isCombined, searchAllPlaylists else { return scope }
        return .combined(allPlaylistIDs.map { (id: $0, tabs: Set(PlaylistTab.allCases)) })
    }

    /// The request for a `searchedScope`: each playlist is searched only for
    /// the types it contributes, in priority order.
    init(
        query: String,
        searching scope: CatalogScope,
        wantMovies: Bool,
        wantSeries: Bool,
        wantLive: Bool,
        excludedCategoryIDs: Set<String>,
        limit: Int
    ) {
        let byTab: [PlaylistTab: [String]]? = scope.isEmpty
            ? nil
            : Dictionary(uniqueKeysWithValues: PlaylistTab.allCases.map { tab in
                (tab, scope.members(for: tab).map(\.uuidString))
            })
        self.init(
            query: query,
            playlistIDs: scope.playlistIDs.map(\.uuidString),
            wantMovies: wantMovies,
            wantSeries: wantSeries,
            wantLive: wantLive,
            excludedCategoryIDs: excludedCategoryIDs,
            limit: limit,
            playlistIDsByTab: byTab
        )
    }

    /// The playlists of a `searchedScope` whose Stalker portal search may be
    /// asked, before the source-type filter: those contributing movies or
    /// series.
    static func portalCandidateIDs(in scope: CatalogScope) -> [UUID] {
        scope.playlistIDs.filter {
            scope.contributes(.movies, from: $0) || scope.contributes(.series, from: $0)
        }
    }
}

/// Runs the bounded `localizedStandardContains` fetches on a background
/// `ModelContext` and returns only identifiers — never managed objects, which
/// can't cross actor boundaries.
nonisolated enum SearchFetcher {
    /// Typo passes run only when the exact passes found fewer results than
    /// this, across every wanted type. A result is what the viewer sees: with
    /// duplicate titles grouped, one title however many copies matched.
    static let typoThreshold = 10
    /// A query with more words than a predicate takes fetches this many times
    /// its limit: the rows are checked against every word afterwards.
    static let wordCheckOverFetch = 4

    /// `vocabulary` adds the spelling and typo passes of `SearchPlan`;
    /// without it a search still folds, splits and reorders words.
    static func fetch(container: ModelContainer, request: SearchRequest, vocabulary: SearchVocabulary? = nil) -> SearchHits {
        let plan = SearchPlan(query: request.query, vocabulary: vocabulary)
        let limit = request.limit
        let titleLimit = limit * max(request.titleOverFetch, 1)
        let context = ModelContext(container)
        var hits = SearchHits()

        // None of the descriptors sorts. A `sortBy:` defeats `fetchLimit`:
        // with an ORDER BY, SQLite has to find *and sort* every match before it
        // can apply the LIMIT, so a bounded fetch still scanned the whole table
        // (263 ms for movies alone on a 179k-title catalog, 479 ms for the three
        // together) to show 50 rows. Without it the scan stops at the 50th hit.
        // The per-type ranking is applied over the hydrated rows instead —
        // see `SearchResultMerge`.
        //
        // Searching several playlists runs one bounded fetch per playlist and
        // spends the budget by rotating between them (`interleaved`): one
        // catalog that happens to come first could otherwise fill every row and
        // leave the others looking unsearched, while a playlist with only a
        // couple of matches hands its unused share straight back.
        //
        // Each fetch is its own scan, so a superseded query burned the full
        // cost for a result nobody would read. `SearchView.localSearch`
        // forwards its cancellation into this task (`Task.detached` does not
        // inherit it), and `ids` checks it between scans. The partial hits
        // returned are discarded by the caller, which is cancelled too.
        let exact = PassRun(context: context, passes: plan.exactPasses, checksWords: plan.checksWords)
        hits.movies = exact.ids(.movies, of: request, limit: titleLimit, scan: .movies)
        hits.series = exact.ids(.series, of: request, limit: titleLimit, scan: .series)
        hits.streams = exact.ids(.liveTV, of: request, limit: limit, scan: .liveStreams)

        guard !plan.typoPasses.isEmpty, !Task.isCancelled,
              resultCount(of: hits, titleOverFetch: request.titleOverFetch, in: context) < typoThreshold
        else { return hits }
        let typo = PassRun(context: context, passes: plan.typoPasses, checksWords: plan.checksWords)
        addTypoHits(to: &hits, run: typo, request: request)
        return hits
    }

    /// Up to `SearchTypoBudget.maxHits` per wanted type, so each section
    /// can take its share; grouped, movies and series read `titleOverFetch`
    /// times that. `SearchResultMerge` shares the cap out.
    private static func addTypoHits(to hits: inout SearchHits, run: PassRun, request: SearchRequest) {
        let cap = SearchTypoBudget.maxHits
        let titleCap = cap * max(request.titleOverFetch, 1)
        hits.typoMovies = run.ids(.movies, of: request, limit: titleCap, excluding: hits.movies, scan: .movies)
        hits.typoSeries = run.ids(.series, of: request, limit: titleCap, excluding: hits.series, scan: .series)
        hits.typoStreams = run.ids(.liveTV, of: request, limit: cap, excluding: hits.streams, scan: .liveStreams)
    }

    /// The exact hits as results, counted only as far as the threshold.
    /// Grouped, a movie or series title counts once however many copies
    /// matched; that reads the rows' group keys, so only when the raw count
    /// doesn't already fall below the threshold.
    private static func resultCount(of hits: SearchHits, titleOverFetch: Int, in context: ModelContext) -> Int {
        let raw = hits.exactCount
        guard titleOverFetch > 1, raw >= typoThreshold else { return raw }
        let movieTitles = hits.streams.count + titleCount(hits.movies, key: \Movie.titleGroupKey, in: context)
        guard movieTitles < typoThreshold else { return movieTitles }
        return movieTitles + titleCount(hits.series, key: \Series.titleGroupKey, in: context)
    }

    /// Distinct group keys among `ids`; a row without a key is a title of
    /// its own.
    private static func titleCount<Model: PersistentModel>(
        _ ids: [PersistentIdentifier], key: KeyPath<Model, String?>, in context: ModelContext
    ) -> Int {
        guard ids.count > 1 else { return ids.count }
        var descriptor = FetchDescriptor<Model>(predicate: #Predicate { ids.contains($0.persistentModelID) })
        descriptor.propertiesToFetch = [key]
        guard let rows = try? context.fetch(descriptor) else { return ids.count }
        var keys = Set<String>()
        var unkeyed = 0
        for row in rows {
            if let groupKey = row[keyPath: key] {
                keys.insert(groupKey)
            } else {
                unkeyed += 1
            }
        }
        return keys.count + unkeyed
    }
}

nonisolated extension SearchFetcher {
    /// One content type's predicate and name column.
    struct TypeScan<Model: PersistentModel> {
        let predicate: ([String], SearchScope) -> Predicate<Model>
        let name: KeyPath<Model, String>
    }

    /// A plan's exact or typo passes, run scope by scope.
    struct PassRun {
        let context: ModelContext
        let passes: [SearchPlan.Pass]
        let checksWords: Bool

        /// `tab`'s ids, or none when `request` doesn't want that type.
        func ids(
            _ tab: PlaylistTab,
            of request: SearchRequest,
            limit: Int,
            excluding: [PersistentIdentifier] = [],
            scan: TypeScan<some PersistentModel>
        ) -> [PersistentIdentifier] {
            guard request.wants(tab) else { return [] }
            return ids(scopes: request.scopes(for: tab), limit: limit, excluding: Set(excluding), scan: scan)
        }

        /// Per scope, the passes in order until the scope has `limit` new
        /// rows, then rotated into one list of at most `limit` ids.
        func ids(
            scopes: [SearchScope], limit: Int, excluding: Set<PersistentIdentifier> = [], scan: TypeScan<some PersistentModel>
        ) -> [PersistentIdentifier] {
            var lists: [[PersistentIdentifier]] = []
            for scope in scopes {
                var list: [PersistentIdentifier] = []
                var seen = excluding
                for pass in passes where list.count < limit {
                    guard !Task.isCancelled else { break }
                    // Rows an earlier pass or `excluding` already holds can
                    // come back, so the fetch reads past them.
                    let fetched = ids(pass: pass, scope: scope, limit: limit + excluding.count, scan: scan)
                    for id in fetched where list.count < limit && seen.insert(id).inserted {
                        list.append(id)
                    }
                }
                lists.append(list)
                guard !Task.isCancelled else { break }
            }
            return interleaved(lists, limit: limit)
        }

        private func ids<Model: PersistentModel>(
            pass: SearchPlan.Pass, scope: SearchScope, limit: Int, scan: TypeScan<Model>
        ) -> [PersistentIdentifier] {
            var descriptor = FetchDescriptor<Model>(predicate: scan.predicate(pass.needles, scope))
            guard checksWords else {
                descriptor.fetchLimit = limit
                // Identifiers only: `fetch` realises every matched row, and a
                // realised row loads each to-many relationship with a query of
                // its own — ~300 extra statements per settled query for the
                // rows the view context is about to load again anyway.
                return (try? context.fetchIdentifiers(descriptor)) ?? []
            }
            descriptor.fetchLimit = limit * SearchFetcher.wordCheckOverFetch
            descriptor.propertiesToFetch = [scan.name]
            let rows = (try? context.fetch(descriptor)) ?? []
            return rows
                .filter { SearchText.matches($0[keyPath: scan.name], words: pass.words) }
                .prefix(limit)
                .map(\.persistentModelID)
        }
    }
}

private nonisolated extension SearchFetcher.TypeScan where Model == Movie {
    static var movies: Self {
        Self(predicate: searchMoviePredicate(needles:scope:), name: \.name)
    }
}

private nonisolated extension SearchFetcher.TypeScan where Model == Series {
    static var series: Self {
        Self(predicate: searchSeriesPredicate(needles:scope:), name: \.name)
    }
}

private nonisolated extension SearchFetcher.TypeScan where Model == LiveStream {
    static var liveStreams: Self {
        Self(predicate: searchLiveStreamPredicate(needles:scope:), name: \.name)
    }
}

/// Loads the rows a `SearchFetcher` pass matched, in one query per type. A
/// `model(for:)` per identifier faults each row in with a query of its own —
/// on the main thread, once per settled keystroke. Unordered: the caller sorts.
func hydrateSearchHits<Model: PersistentModel>(_ ids: [PersistentIdentifier], in context: ModelContext) -> [Model] {
    guard !ids.isEmpty else { return [] }
    let descriptor = FetchDescriptor<Model>(predicate: #Predicate { ids.contains($0.persistentModelID) })
    return (try? context.fetch(descriptor)) ?? []
}

// MARK: - Search predicates

/// What a search fetch is scoped to: the optional single-playlist
/// restriction and the categories hidden from the current viewer.
nonisolated struct SearchScope {
    let playlistID: String
    let restrictToPlaylist: Bool
    let excluded: Set<String>

    /// The excluded ids as optionals, so a predicate can test the optional
    /// `categoryId` against them directly. Neither `?? ""` (a ternary) nor a
    /// nil-check plus force-unwrap survives SwiftData's SQL generation; matching
    /// a `Set<String?>` builds a plain `IN` clause — see `movieTmdbIdPredicate`.
    var excludedOptional: Set<String?> {
        Set(excluded.map(String?.some))
    }

    /// The playlist restriction as an id prefix. Every catalog row's id is
    /// `"<playlist uuid>-<kind>-<provider id>"` (see `ContentSyncManager`), so a
    /// prefix test on the row's own `id` scopes a fetch to one playlist — and
    /// `id` is `@Attribute(.unique)`, i.e. indexed, the same range seek
    /// `PlaylistDeletion` scopes with. The separator is part of the prefix so
    /// the match can't run past the uuid into a longer id.
    var playlistIDPrefix: String {
        "\(playlistID)-"
    }
}

// MARK: - Interleaving

/// Spends `limit` by taking one element from each list in turn, preserving each
/// list's own order and dropping repeats. Used for hits from several Stalker
/// portals, where each returns its own relevance ranking and concatenating them
/// would bury a second portal's best match under everything the first had to
/// say, and for the local pass's per-playlist fetches, where one catalog would
/// otherwise fill the whole budget. Lists shorter than the rest simply drop out
/// of the rotation.
nonisolated func interleaved<Element: Hashable>(_ lists: [[Element]], limit: Int) -> [Element] {
    guard lists.count > 1 else { return Array((lists.first ?? []).prefix(limit)) }
    var merged: [Element] = []
    var seen = Set<Element>()
    var index = 0
    while merged.count < limit {
        var advanced = false
        for list in lists where index < list.count {
            advanced = true
            guard seen.insert(list[index]).inserted else { continue }
            merged.append(list[index])
            if merged.count == limit { break }
        }
        guard advanced, merged.count < limit else { break }
        index += 1
    }
    return merged
}
