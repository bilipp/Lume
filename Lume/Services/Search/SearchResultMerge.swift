//
//  SearchResultMerge.swift
//  Lume
//
//  The order `SearchView` lists hydrated hits in, kept apart from the view so
//  it can be tested without one.
//

import Foundation

/// One type's hydrated rows, by where they came from.
struct SearchSectionRows<Row> {
    /// A Stalker portal's hits, in the portal's own order.
    var portal: [Row] = []
    var exact: [Row] = []
    /// Rows only a typo pass found.
    var typo: [Row] = []
}

/// Portal hits first, in portal order; then the local exact hits as movies,
/// series and live, each ranked (`SearchRank`); then the typo hits in the
/// same section order, at most `typoLimit` of them, shared between the
/// sections by `SearchTypoBudget.shares`. Rows the profile hides are
/// dropped, a row is listed once, and with duplicate titles grouped each
/// title is listed once, as its best exact copy: a typo copy of a title the
/// exact hits already list is dropped rather than chosen, and the typo limit
/// counts titles, not copies.
struct SearchResultMerge {
    /// `SearchText.queryWords` of the query.
    let words: [String]
    /// Local exact titles per type, after grouping. Portal hits come on top.
    let limit: Int
    let hides: (String?) -> Bool
    /// Nil leaves copies of a title ungrouped.
    let grouping: TitleGrouping.Ranking?
    var typoLimit = SearchTypoBudget.maxHits

    func merge(
        movies: SearchSectionRows<Movie>,
        series: SearchSectionRows<Series>,
        streams: SearchSectionRows<LiveStream>
    ) -> [SearchResult] {
        var seen = Set<String>()
        let movieRows = titles(movies, seen: &seen)
        let seriesRows = titles(series, seen: &seen)
        let streamRows = (
            exact: ranked(visible(streams.exact, seen: &seen)),
            typo: ranked(visible(streams.typo, seen: &seen))
        )

        let shares = SearchTypoBudget.shares(
            [movieRows.typo.count, seriesRows.typo.count, streamRows.typo.count], total: typoLimit
        )

        var matches: [SearchResult] = []
        matches += movieRows.portal.map { .movie($0) }
        matches += seriesRows.portal.map { .series($0) }
        matches += movieRows.exact.map { .movie($0) }
        matches += seriesRows.exact.map { .series($0) }
        matches += streamRows.exact.map { .liveStream($0) }
        matches += movieRows.typo.prefix(shares[0]).map { .movie($0) }
        matches += seriesRows.typo.prefix(shares[1]).map { .series($0) }
        matches += streamRows.typo.prefix(shares[2]).map { .liveStream($0) }
        return matches
    }

    private func titles<Row: TitleGroupedRow & CatalogNamedRow>(
        _ rows: SearchSectionRows<Row>, seen: inout Set<String>
    ) -> SearchSectionRows<Row> {
        let portal = visible(rows.portal, seen: &seen)
        let exact = ranked(visible(rows.exact, seen: &seen))
        let typo = ranked(visible(rows.typo, seen: &seen))
        guard let grouping else { return SearchSectionRows(portal: portal, exact: exact, typo: typo) }

        let listed = Array(TitleGrouping.dedupe(portal + exact, ranking: grouping, grouped: true)
            .prefix(portal.count + limit))
        let exactKeys = Set((portal + exact).compactMap(\.titleGroupKey))
        let typoTitles = TitleGrouping.dedupe(
            typo.filter { $0.titleGroupKey.map { !exactKeys.contains($0) } ?? true },
            ranking: grouping,
            grouped: true
        )
        return SearchSectionRows(
            portal: Array(listed.prefix(portal.count)),
            exact: Array(listed.dropFirst(portal.count)),
            typo: typoTitles
        )
    }

    private func visible<Row: CatalogNamedRow>(_ rows: [Row], seen: inout Set<String>) -> [Row] {
        rows.filter { !hides($0.categoryId) && seen.insert($0.id).inserted }
    }

    private func ranked<Row: CatalogNamedRow>(_ rows: [Row]) -> [Row] {
        SearchRank.ordered(rows, words: words) { $0.name }
    }
}

/// What the merge reads of a movie, series or channel row.
nonisolated protocol CatalogNamedRow {
    var id: String { get }
    var name: String { get }
    var categoryId: String? { get }
}

nonisolated extension Movie: CatalogNamedRow {}
nonisolated extension Series: CatalogNamedRow {}
nonisolated extension LiveStream: CatalogNamedRow {}
