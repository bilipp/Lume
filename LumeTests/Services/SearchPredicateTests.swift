//
//  SearchPredicateTests.swift
//  LumeTests
//
//  Search excludes hidden/restricted categories inside the fetch, so the
//  per-type result limit isn't spent on rows the viewer will never see, and
//  splits that limit between playlists when searching across them. The
//  predicates must run against an on-disk SQLite store: in-memory stores
//  evaluate predicates without SQL generation, so a form CoreData can't render
//  passes there and traps on device (see `TmdbIdPredicateTests`).
//

import Foundation
@testable import Lume
import SwiftData
import Testing

@MainActor
struct SearchPredicateTests {
    /// The container must be held for the test's duration — a
    /// `makeSQLiteContainer().mainContext` temporary deallocates the store out
    /// from under the context and traps inside SwiftData on the first save.
    private func makeSQLiteContainer() throws -> ModelContainer {
        let schema = Schema([
            Playlist.self, Lume.Category.self, LiveStream.self, Movie.self,
            Series.self, Episode.self, CastMember.self, EPGListing.self, EPGSource.self
        ])
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathComponent("catalog.store")
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        let config = ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
        return try ModelContainer(for: schema, configurations: [config])
    }

    private func scope(excluded: Set<String> = []) -> SearchScope {
        SearchScope(playlistID: "", restrictToPlaylist: false, excluded: excluded)
    }

    private func insertMovies(_ context: ModelContext) throws {
        for (id, category) in [("m1", "en"), ("m2", "nl")] {
            let movie = Movie(id: id, streamId: 1, name: "The Matrix")
            movie.categoryId = category
            context.insert(movie)
        }
        // An uncategorised title — m3u sources don't always supply a category.
        let orphan = Movie(id: "m3", streamId: 3, name: "The Matrix")
        context.insert(orphan)
        try context.save()
    }

    @Test func `movie search drops excluded categories and keeps uncategorised titles`() throws {
        let container = try makeSQLiteContainer()
        let context = container.mainContext
        try insertMovies(context)

        let fetched = try context.fetch(
            FetchDescriptor<Movie>(predicate: searchMoviePredicate(needles: ["matrix"], scope: scope(excluded: ["nl"])))
        )
        #expect(Set(fetched.map(\.id)) == ["m1", "m3"])
    }

    @Test func `movie search returns everything when nothing is excluded`() throws {
        let container = try makeSQLiteContainer()
        let context = container.mainContext
        try insertMovies(context)

        let fetched = try context.fetch(
            FetchDescriptor<Movie>(predicate: searchMoviePredicate(needles: ["matrix"], scope: scope()))
        )
        #expect(Set(fetched.map(\.id)) == ["m1", "m2", "m3"])
    }

    @Test func `series search drops excluded categories`() throws {
        let container = try makeSQLiteContainer()
        let context = container.mainContext
        let visible = Series(id: "s1", seriesId: 1, name: "Dark Matter")
        visible.categoryId = "en"
        let hidden = Series(id: "s2", seriesId: 2, name: "Dark Matter")
        hidden.categoryId = "nl"
        context.insert(visible)
        context.insert(hidden)
        try context.save()

        let fetched = try context.fetch(
            FetchDescriptor<Series>(predicate: searchSeriesPredicate(needles: ["dark"], scope: scope(excluded: ["nl"])))
        )
        #expect(fetched.map(\.id) == ["s1"])
    }

    @Test func `live search drops excluded categories and individually hidden channels`() throws {
        let container = try makeSQLiteContainer()
        let context = container.mainContext
        let visible = LiveStream(id: "l1", streamId: 1, name: "News One")
        visible.categoryId = "en"
        let inHiddenCategory = LiveStream(id: "l2", streamId: 2, name: "News Two")
        inHiddenCategory.categoryId = "nl"
        let hiddenChannel = LiveStream(id: "l3", streamId: 3, name: "News Three")
        hiddenChannel.categoryId = "en"
        hiddenChannel.isHidden = true
        for stream in [visible, inHiddenCategory, hiddenChannel] {
            context.insert(stream)
        }
        try context.save()

        let fetched = try context.fetch(
            FetchDescriptor<LiveStream>(
                predicate: searchLiveStreamPredicate(needles: ["news"], scope: scope(excluded: ["nl"]))
            )
        )
        #expect(fetched.map(\.id) == ["l1"])
    }

    @Test func `playlist scoping still applies alongside the exclusion`() throws {
        let container = try makeSQLiteContainer()
        let context = container.mainContext
        // The scope matches the row's own playlist-prefixed id
        // (`"<playlist uuid>-<kind>-<provider id>"`), which is indexed, rather
        // than substring-searching `categoryId` for the playlist's uuid.
        let mine = Movie(id: "PL-A-movie-1", streamId: 1, name: "The Matrix")
        mine.categoryId = "PL-A-vod-1"
        let other = Movie(id: "PL-B-movie-2", streamId: 2, name: "The Matrix")
        other.categoryId = "PL-B-vod-1"
        // A playlist whose id merely starts with the scoped one must not leak
        // in — the separator is part of the prefix.
        let lookalike = Movie(id: "PL-AB-movie-3", streamId: 3, name: "The Matrix")
        lookalike.categoryId = "PL-AB-vod-1"
        for movie in [mine, other, lookalike] {
            context.insert(movie)
        }
        try context.save()

        let fetched = try context.fetch(
            FetchDescriptor<Movie>(predicate: searchMoviePredicate(needles: ["matrix"], scope: SearchScope(
                playlistID: "PL-A", restrictToPlaylist: true, excluded: ["nl"]
            )))
        )
        #expect(fetched.map(\.id) == ["PL-A-movie-1"])
    }

    @Test func `playlist scoping keeps the playlist's uncategorised titles`() throws {
        let container = try makeSQLiteContainer()
        let context = container.mainContext
        // m3u sources don't always supply a group, so a title can carry no
        // category at all. Scoping on the row's id rather than on its
        // `categoryId` is what makes those titles findable while the search is
        // restricted to one playlist; the old `categoryId` substring test
        // dropped every one of them.
        let orphan = Movie(id: "PL-A-movie-1", streamId: 1, name: "The Matrix")
        let other = Movie(id: "PL-B-movie-2", streamId: 2, name: "The Matrix")
        other.categoryId = "PL-B-vod-1"
        context.insert(orphan)
        context.insert(other)
        try context.save()

        let fetched = try context.fetch(
            FetchDescriptor<Movie>(predicate: searchMoviePredicate(needles: ["matrix"], scope: SearchScope(
                playlistID: "PL-A", restrictToPlaylist: true, excluded: []
            )))
        )
        #expect(fetched.map(\.id) == ["PL-A-movie-1"])
    }

    // MARK: - Cross-playlist budget

    /// Two playlists, one of which alone can fill the whole budget. The other
    /// must still be represented — a single catalog crowding the rest out is
    /// indistinguishable, on screen, from the setting not working at all.
    private func insertTwoCatalogs(_ context: ModelContext, limit: Int) throws -> (String, String) {
        let big = UUID().uuidString
        let small = UUID().uuidString
        for index in 0 ..< (limit + 10) {
            let movie = Movie(id: "\(big)-movie-\(index)", streamId: index, name: "Aaa Matrix \(index)")
            movie.categoryId = "\(big)-vod-1"
            context.insert(movie)
        }
        for index in 0 ..< 2 {
            let movie = Movie(id: "\(small)-movie-\(index)", streamId: index, name: "Zzz Matrix \(index)")
            movie.categoryId = "\(small)-vod-1"
            context.insert(movie)
        }
        try context.save()
        return (big, small)
    }

    private func names(_ ids: [PersistentIdentifier], in context: ModelContext) -> [String] {
        ids.compactMap { (context.model(for: $0) as? Movie)?.name }
    }

    private func movieRequest(_ playlistIDs: [String], limit: Int) -> SearchRequest {
        SearchRequest(
            query: "matrix", playlistIDs: playlistIDs,
            wantMovies: true, wantSeries: false, wantLive: false,
            excludedCategoryIDs: [], limit: limit
        )
    }

    @Test func `each playlist gets a share of the result budget`() throws {
        let container = try makeSQLiteContainer()
        let context = container.mainContext
        let limit = 20
        let (big, small) = try insertTwoCatalogs(context, limit: limit)

        let hits = SearchFetcher.fetch(container: container, request: movieRequest([big, small], limit: limit))

        #expect(hits.movies.count == limit)
        let matched = names(hits.movies, in: context)
        #expect(matched.count(where: { $0.hasPrefix("Zzz") }) == 2)
        #expect(matched.count(where: { $0.hasPrefix("Aaa") }) == limit - 2)
    }

    @Test func `a split search keeps a playlist's uncategorised titles`() throws {
        let container = try makeSQLiteContainer()
        let context = container.mainContext
        let (big, small) = try insertTwoCatalogs(context, limit: 5)
        // m3u sources don't always supply a category; the per-playlist scope
        // keys off the row's own id, so the title still belongs to its playlist.
        context.insert(Movie(id: "\(small)-movie-99", streamId: 99, name: "Bbb Matrix"))
        try context.save()

        let hits = SearchFetcher.fetch(container: container, request: movieRequest([big, small], limit: 20))

        #expect(names(hits.movies, in: context).contains("Bbb Matrix"))
    }

    @Test func `a single playlist search is scoped to that playlist`() throws {
        let container = try makeSQLiteContainer()
        let context = container.mainContext
        let (big, _) = try insertTwoCatalogs(context, limit: 5)

        let hits = SearchFetcher.fetch(container: container, request: movieRequest([big], limit: 20))

        #expect(hits.movies.count == 15)
        #expect(names(hits.movies, in: context).allSatisfy { $0.hasPrefix("Aaa") })
    }

    @Test func `search hits hydrate in one pass on the view context`() throws {
        let container = try makeSQLiteContainer()
        let context = container.mainContext
        let (big, small) = try insertTwoCatalogs(context, limit: 5)

        let hits = SearchFetcher.fetch(container: container, request: movieRequest([big, small], limit: 20))
        let movies: [Movie] = hydrateSearchHits(hits.movies, in: context)

        #expect(hits.movies.count == 17)
        #expect(Set(movies.map(\.persistentModelID)) == Set(hits.movies))
        #expect((hydrateSearchHits([], in: context) as [Movie]).isEmpty)
    }

    // MARK: - Combined

    private func scopedRequest(
        _ scope: CatalogScope, all: [UUID], searchAll: Bool, limit: Int = 20
    ) -> SearchRequest {
        SearchRequest(
            query: "matrix",
            searching: SearchRequest.searchedScope(scope, allPlaylistIDs: all, searchAllPlaylists: searchAll),
            wantMovies: true, wantSeries: true, wantLive: true,
            excludedCategoryIDs: [], limit: limit
        )
    }

    @Test func `combined searches the members per type instead of every playlist`() {
        let (movieLive, seriesMovie, outsider) = (UUID(), UUID(), UUID())
        let scope = CatalogScope.combined([
            (id: movieLive, tabs: [.movies, .liveTV]),
            (id: seriesMovie, tabs: [.series, .movies])
        ])

        let request = scopedRequest(scope, all: [outsider, movieLive, seriesMovie], searchAll: true)

        #expect(request.playlistIDs == [movieLive, seriesMovie].map(\.uuidString))
        #expect(request.scopes(for: .movies).map(\.playlistID) == [movieLive, seriesMovie].map(\.uuidString))
        #expect(request.scopes(for: .series).map(\.playlistID) == [seriesMovie.uuidString])
        #expect(request.scopes(for: .liveTV).map(\.playlistID) == [movieLive.uuidString])
    }

    @Test func `outside combined the search-all setting still picks the playlists`() {
        let (shown, other) = (UUID(), UUID())
        let isolated = CatalogScope.isolated(shown)

        let all = scopedRequest(isolated, all: [other, shown], searchAll: true)
        let one = scopedRequest(isolated, all: [other, shown], searchAll: false)
        let none = scopedRequest(.empty, all: [], searchAll: false)

        #expect(all.playlistIDs == [other, shown].map(\.uuidString))
        for tab in PlaylistTab.allCases {
            #expect(all.scopes(for: tab).map(\.playlistID) == [other, shown].map(\.uuidString))
        }
        #expect(one.playlistIDs == [shown.uuidString])
        #expect(none.scopes(for: .movies).map(\.restrictToPlaylist) == [false])
    }

    @Test func `combined search returns only member rows and shares the budget`() throws {
        let container = try makeSQLiteContainer()
        let context = container.mainContext
        let limit = 10
        let (big, small) = try insertTwoCatalogs(context, limit: limit)
        let outsider = UUID().uuidString
        context.insert(Movie(id: "\(outsider)-movie-1", streamId: 1, name: "Mmm Matrix"))
        try context.save()
        let scope = try CatalogScope.combined([
            (id: #require(UUID(uuidString: big)), tabs: [.movies]),
            (id: #require(UUID(uuidString: small)), tabs: [.movies, .series])
        ])

        let hits = SearchFetcher.fetch(
            container: container,
            request: scopedRequest(scope, all: [], searchAll: false, limit: limit)
        )

        let matched = names(hits.movies, in: context)
        #expect(matched.count == limit)
        #expect(matched.count(where: { $0.hasPrefix("Zzz") }) == 2)
        #expect(!matched.contains("Mmm Matrix"))
        #expect(hits.series.isEmpty)
        #expect(hits.streams.isEmpty)
    }

    @Test func `rows name their playlist only when several contribute the type`() {
        let (first, second) = (UUID(), UUID())
        let combined = CatalogScope.combined([
            (id: first, tabs: [.movies, .liveTV]),
            (id: second, tabs: [.movies])
        ])

        func names(_ tab: PlaylistTab, _ scope: CatalogScope, searchAll: Bool) -> Bool {
            SearchRequest.searchedScope(scope, allPlaylistIDs: [first, second], searchAllPlaylists: searchAll)
                .namesMembers(for: tab)
        }

        #expect(names(.movies, combined, searchAll: false))
        #expect(!names(.liveTV, combined, searchAll: true))
        #expect(!names(.movies, .isolated(first), searchAll: false))
        #expect(names(.movies, .isolated(first), searchAll: true))
    }

    @Test func `combined asks the portals of members contributing movies or series`() {
        let (vod, liveOnly, outsider) = (UUID(), UUID(), UUID())
        let combined = CatalogScope.combined([
            (id: liveOnly, tabs: [.liveTV]),
            (id: vod, tabs: [.series])
        ])

        func candidates(_ scope: CatalogScope, all: [UUID], searchAll: Bool) -> [UUID] {
            SearchRequest.portalCandidateIDs(
                in: SearchRequest.searchedScope(scope, allPlaylistIDs: all, searchAllPlaylists: searchAll)
            )
        }

        #expect(candidates(combined, all: [outsider, liveOnly, vod], searchAll: true) == [vod])
        #expect(candidates(.isolated(vod), all: [outsider, vod], searchAll: false) == [vod])
        #expect(candidates(.isolated(vod), all: [outsider, vod], searchAll: true) == [outsider, vod])
    }
}

// MARK: - Forgiving search

extension SearchPredicateTests {
    private func search(
        _ query: String, in context: ModelContext, vocabulary: SearchVocabulary? = nil,
        playlistIDs: [String] = [], excluded: Set<String> = [], grouped: Bool = false
    ) -> SearchHits {
        var request = SearchRequest(
            query: query, playlistIDs: playlistIDs,
            wantMovies: true, wantSeries: true, wantLive: true,
            excludedCategoryIDs: excluded, limit: 50
        )
        if grouped { request.titleOverFetch = TitleGrouping.overFetch }
        return SearchFetcher.fetch(container: context.container, request: request, vocabulary: vocabulary)
    }

    private func vocabulary(_ names: [String]) -> SearchVocabulary {
        SearchVocabulary.build(
            names: names, rowCounts: .init(movies: names.count, series: 0, liveStreams: 0), builtAt: .now
        )
    }

    private func titles(_ ids: [PersistentIdentifier], in context: ModelContext) -> [String] {
        ids.compactMap { id in
            switch context.model(for: id) {
            case let movie as Movie: movie.name
            case let series as Series: series.name
            case let stream as LiveStream: stream.name
            default: nil
            }
        }
    }

    private func insertMovies(_ names: [String], in context: ModelContext, prefix: String = "pl") throws {
        for (index, name) in names.enumerated() {
            context.insert(Movie(id: "\(prefix)-movie-\(index)", streamId: index, name: name))
        }
        try context.save()
    }

    @Test(arguments: ["Dr House", "house dr", "DR. HOUSE"])
    func `words match in any order and without punctuation`(query: String) throws {
        try OnDiskCatalogStore.withContext { context in
            try insertMovies(["Dr. House", "House of Glass"], in: context)
            let hits = search(query, in: context)
            #expect(titles(hits.movies, in: context) == ["Dr. House"])
            #expect(hits.typoMovies.isEmpty)
        }
    }

    @Test func `accents are ignored`() throws {
        try OnDiskCatalogStore.withContext { context in
            try insertMovies(["Amélie Lumière", "Amsterdam"], in: context)
            #expect(titles(search("amelie", in: context).movies, in: context) == ["Amélie Lumière"])
        }
    }

    @Test func `special letters are found through the word list`() throws {
        let names = ["Søren Fjord", "Soda Fountain"]
        try OnDiskCatalogStore.withContext { context in
            try insertMovies(names, in: context)
            #expect(titles(search("soren", in: context, vocabulary: vocabulary(names)).movies, in: context) == ["Søren Fjord"])
            let withoutList = search("soren fjord", in: context)
            #expect(withoutList.typoMovies.isEmpty)
        }
    }

    @Test(arguments: ["greys", "grey's", "Grey’s clinic"])
    func `apostrophes are ignored`(query: String) throws {
        let names = ["Grey’s Clinic", "Grey Clinic Annex"]
        try OnDiskCatalogStore.withContext { context in
            try insertMovies(names, in: context)
            let hits = search(query, in: context, vocabulary: vocabulary(names))
            #expect(titles(hits.movies, in: context).contains("Grey’s Clinic"))
            #expect(!titles(hits.movies, in: context).contains("Grey Clinic Annex"))
        }
    }

    @Test func `a typo finds the title as a typo hit`() throws {
        let names = ["Dr. House", "Dr. Holmes"]
        try OnDiskCatalogStore.withContext { context in
            try insertMovies(names, in: context)
            let hits = search("dr hosue", in: context, vocabulary: vocabulary(names))
            #expect(hits.movies.isEmpty)
            #expect(titles(hits.typoMovies, in: context) == ["Dr. House"])
            #expect(search("dr hosue", in: context).typoMovies.isEmpty)
        }
    }

    @Test func `a corrected word finds the title spelled with a hyphen`() throws {
        let names = ["Spider-Man: Lantern Bay", "Lantern Bay"]
        try OnDiskCatalogStore.withContext { context in
            try insertMovies(names, in: context)
            let hits = search("spidermna", in: context, vocabulary: vocabulary(names))
            #expect(hits.movies.isEmpty)
            #expect(titles(hits.typoMovies, in: context) == ["Spider-Man: Lantern Bay"])
        }
    }

    @Test func `a corrected word finds the title spelled with a special letter`() throws {
        let names = ["Søren Vale", "Soda Vale"]
        try OnDiskCatalogStore.withContext { context in
            try insertMovies(names, in: context)
            let hits = search("søern", in: context, vocabulary: vocabulary(names))
            #expect(hits.movies.isEmpty)
            #expect(titles(hits.typoMovies, in: context) == ["Søren Vale"])
        }
    }

    /// `bighosue` holds `hosue` without being it, so the word stays a typo
    /// while the exact pass still finds those rows.
    @Test(arguments: [9, 10])
    func `typo passes run only below ten exact hits`(exactCount: Int) throws {
        let names = (0 ..< exactCount).map { "Bighosue \($0)" } + ["House of Glass"]
        try OnDiskCatalogStore.withContext { context in
            try insertMovies(names, in: context)
            let hits = search("hosue", in: context, vocabulary: vocabulary(names))
            #expect(hits.movies.count == exactCount)
            #expect(titles(hits.typoMovies, in: context) == (exactCount < 10 ? ["House of Glass"] : []))
        }
    }

    @Test func `each type reads typo hits up to the cap`() throws {
        let names = (0 ..< 8).map { "House \($0)" }
        try OnDiskCatalogStore.withContext { context in
            try insertMovies(names, in: context)
            for (index, name) in names.enumerated() {
                context.insert(Series(id: "pl-series-\(index)", seriesId: index, name: name))
            }
            try context.save()
            let hits = search("hosue", in: context, vocabulary: vocabulary(names))
            #expect(hits.exactCount == 0)
            #expect(hits.typoMovies.count == 8)
            #expect(hits.typoSeries.count == 8)
            #expect(hits.typoStreams.isEmpty)
        }
    }

    @Test func `a channel typo hit shows although more movies than the cap have one`() throws {
        let names = (0 ..< 12).map { "House \($0)" } + ["House Live"]
        try OnDiskCatalogStore.withContext { context in
            try insertMovies(Array(names.prefix(12)), in: context)
            context.insert(LiveStream(id: "pl-live-1", streamId: 1, name: "House Live"))
            try context.save()
            let hits = search("hosue", in: context, vocabulary: vocabulary(names))
            #expect(titles(hits.typoStreams, in: context) == ["House Live"])
            #expect(hits.typoMovies.count == SearchTypoBudget.maxHits)
        }
    }

    /// Four `bighosue` titles held by three playlists each: twelve rows, four
    /// results once copies are grouped.
    @Test(arguments: [true, false])
    func `grouped copies count once against the typo threshold`(grouped: Bool) throws {
        let exactNames = (0 ..< 4).map { "Bighosue \($0)" }
        try OnDiskCatalogStore.withContext { context in
            for playlist in ["pa", "pb", "pc"] {
                for (index, name) in exactNames.enumerated() {
                    let movie = Movie(id: "\(playlist)-movie-\(index)", streamId: index, name: name)
                    movie.titleGroupKey = TitleGroupKey.movie(tmdbId: 700 + index, name: name)
                    context.insert(movie)
                }
            }
            context.insert(Movie(id: "pa-movie-house", streamId: 99, name: "House of Glass"))
            try context.save()
            let hits = search("hosue", in: context, vocabulary: vocabulary(exactNames + ["House of Glass"]), grouped: grouped)
            #expect(hits.movies.count == 12)
            #expect(titles(hits.typoMovies, in: context) == (grouped ? ["House of Glass"] : []))
        }
    }

    @Test func `ten distinct grouped titles get no typo hits`() throws {
        let exactNames = (0 ..< 10).map { "Bighosue \($0)" }
        try OnDiskCatalogStore.withContext { context in
            for (index, name) in exactNames.enumerated() {
                let movie = Movie(id: "pa-movie-\(index)", streamId: index, name: name)
                movie.titleGroupKey = TitleGroupKey.movie(tmdbId: 800 + index, name: name)
                context.insert(movie)
            }
            context.insert(Movie(id: "pa-movie-house", streamId: 99, name: "House of Glass"))
            try context.save()
            let hits = search("hosue", in: context, vocabulary: vocabulary(exactNames + ["House of Glass"]), grouped: true)
            #expect(hits.movies.count == 10)
            #expect(hits.typoMovies.isEmpty)
        }
    }

    @Test func `grouped typo hits read past copies of one title`() throws {
        try OnDiskCatalogStore.withContext { context in
            for index in 0 ..< 12 {
                let movie = Movie(id: "p\(index)-movie-1", streamId: index, name: "House of Glass")
                movie.titleGroupKey = TitleGroupKey.movie(tmdbId: 900, name: "House of Glass")
                context.insert(movie)
            }
            context.insert(Movie(id: "pz-movie-2", streamId: 99, name: "House Tide"))
            try context.save()
            let names = ["House of Glass", "House Tide"]
            let hits = search("hosue", in: context, vocabulary: vocabulary(names), grouped: true)
            #expect(hits.typoMovies.count == 13)
            #expect(titles(hits.typoMovies, in: context).contains("House Tide"))
        }
    }

    @Test func `typo passes keep hidden, restricted and other playlists out`() throws {
        let (mine, other) = (UUID().uuidString, UUID().uuidString)
        try OnDiskCatalogStore.withContext { context in
            let restricted = Movie(id: "\(mine)-movie-2", streamId: 2, name: "House Kids")
            restricted.categoryId = "kids"
            let hiddenChannel = LiveStream(id: "\(mine)-live-2", streamId: 2, name: "House Hidden")
            hiddenChannel.isHidden = true
            let rows: [any PersistentModel] = [
                Movie(id: "\(mine)-movie-1", streamId: 1, name: "Dr. House"), restricted,
                Movie(id: "\(other)-movie-3", streamId: 3, name: "House Elsewhere"),
                LiveStream(id: "\(mine)-live-1", streamId: 1, name: "House Live"), hiddenChannel
            ]
            rows.forEach { context.insert($0) }
            try context.save()
            let names = ["Dr. House", "House Kids", "House Elsewhere", "House Live", "House Hidden"]

            let hits = search("hosue", in: context, vocabulary: vocabulary(names), playlistIDs: [mine], excluded: ["kids"])

            #expect(titles(hits.typoMovies, in: context) == ["Dr. House"])
            #expect(titles(hits.typoStreams, in: context) == ["House Live"])
        }
    }

    @Test func `more words than a predicate takes are all checked`() throws {
        try OnDiskCatalogStore.withContext { context in
            try insertMovies(["Night Shift on Glass Island Road", "Night Shift on Glass Island"], in: context)
            let hits = search("night shift glass island road", in: context)
            #expect(titles(hits.movies, in: context) == ["Night Shift on Glass Island Road"])
        }
    }
}
