//
//  LibraryQueries.swift
//  Lume
//
//  The catalog reads shared by the surfaces that run without the SwiftUI
//  environment (the widget/Top Shelf snapshot, CarPlay): which playlists are in
//  scope, which categories the viewer may not see, favourite channels and the
//  Continue Watching titles. Each takes its own `ModelContext` and explicit
//  inputs, so callers resolve the selection, profile and plan themselves.
//

import Foundation
import SwiftData

nonisolated enum LibraryQueries {
    /// What the viewer may see: the playlists in scope and the categories
    /// hidden or restricted for the active profile.
    struct Visibility {
        let scope: CatalogScope.Matcher
        let restriction: ContentRestriction

        func allows(_ contentID: String, _ tab: PlaylistTab, categoryID: String?) -> Bool {
            scope.contains(contentID, tab) && !restriction.hides(categoryID: categoryID)
        }
    }

    /// The scope Home shows for the stored selection: one playlist, or the
    /// Combined members (Pro only, as in the app). Nil when no playlist is in
    /// scope. Hidden categories apply to every profile, restricted ones only
    /// while `isChildProfile`.
    static func visibility(
        in context: ModelContext,
        storedPlaylistID: String,
        isChildProfile: Bool,
        isPremium: Bool
    ) -> Visibility? {
        let playlists = (try? context.fetch(FetchDescriptor<Playlist>())) ?? []
        let catalogScope = playlists.scope(for: storedPlaylistID, isPremium: isPremium)
        guard !catalogScope.isEmpty else { return nil }
        return Visibility(
            scope: CatalogScope.Matcher(catalogScope),
            restriction: restriction(in: context, isChildProfile: isChildProfile)
        )
    }

    static func restriction(in context: ModelContext, isChildProfile: Bool) -> ContentRestriction {
        ContentRestriction(
            isActive: isChildProfile,
            restrictedCategoryIDs: isChildProfile ? categoryIDs(in: context, matching: #Predicate { $0.isRestricted }) : [],
            hiddenCategoryIDs: categoryIDs(in: context, matching: #Predicate { $0.isHidden })
        )
    }

    private static func categoryIDs(in context: ModelContext, matching predicate: Predicate<Category>) -> Set<String> {
        let categories = (try? context.fetch(FetchDescriptor<Category>(predicate: predicate))) ?? []
        return Set(categories.map(\.id))
    }

    // MARK: - Favourite channels

    /// Visible favourite channels by `favoriteOrder`, then name. The limit
    /// applies after the scope filter: the scope is an id-prefix match the
    /// predicate can't express, and the favourite set is only as large as the
    /// viewer made it.
    static func favoriteChannels(
        in context: ModelContext,
        visibility: Visibility,
        limit: Int,
        where isIncluded: (LiveStream) -> Bool = { _ in true }
    ) -> [LiveStream] {
        let descriptor = FetchDescriptor<LiveStream>(
            predicate: #Predicate { $0.isFavorite && $0.isHidden == false },
            sortBy: [SortDescriptor(\.favoriteOrder), SortDescriptor(\.name)]
        )
        return Array(
            ((try? context.fetch(descriptor)) ?? [])
                .filter { visibility.allows($0.id, .liveTV, categoryID: $0.categoryId) && isIncluded($0) }
                .prefix(limit)
        )
    }

    /// The now/next programme of each channel that has an EPG id, keyed by
    /// that id, in one indexed guide fetch.
    static func programmes(
        container: ModelContainer,
        channels: [LiveStream],
        now: Date
    ) -> [String: ChannelEPG] {
        ChannelEPGLoader.load(container: container, channelIds: channels.compactMap(\.epgChannelId), now: now)
    }

    // MARK: - Continue Watching

    /// A resumable title: a partially watched movie, the in-progress episode
    /// of a recently watched series, or the series itself when none of its
    /// episodes is in progress.
    enum ContinueWatchingEntry {
        case movie(Movie)
        case episode(Episode, series: Series)
        case series(Series)
    }

    /// Resumable movies and the series of Home's Recently Watched rail, most
    /// recently watched first. Each kind reads at most `candidateLimit` titles
    /// (over-fetched when grouping collapses copies) before they are merged.
    static func continueWatching(
        in context: ModelContext,
        visibility: Visibility,
        groupsTitles: Bool,
        candidateLimit: Int = 30,
        limit: Int
    ) -> [ContinueWatchingEntry] {
        let entries = resumableMovies(in: context, visibility: visibility, groupsTitles: groupsTitles, limit: candidateLimit)
            + recentlyWatchedSeries(in: context, visibility: visibility, groupsTitles: groupsTitles, limit: candidateLimit)
        return entries
            .sorted { $0.lastWatched > $1.lastWatched }
            .prefix(limit)
            .map(\.entry)
    }

    /// A grouped title resumes its most recently played copy.
    private static func resumableMovies(
        in context: ModelContext,
        visibility: Visibility,
        groupsTitles: Bool,
        limit: Int
    ) -> [(lastWatched: Date, entry: ContinueWatchingEntry)] {
        var descriptor = FetchDescriptor<Movie>(
            predicate: #Predicate { $0.lastWatchedDate != nil && !$0.isWatched && $0.watchProgress > 0 },
            sortBy: [SortDescriptor(\.lastWatchedDate, order: .reverse)]
        )
        descriptor.fetchLimit = TitleGrouping.fetchLimit(limit, grouped: groupsTitles)
        let movies = TitleGrouping.firstPerTitle(
            ((try? context.fetch(descriptor)) ?? [])
                .filter { visibility.allows($0.id, .movies, categoryID: $0.categoryId) },
            grouped: groupsTitles
        )
        return movies.compactMap { movie in
            movie.lastWatchedDate.map { ($0, .movie(movie)) }
        }
    }

    /// Series by their own `lastWatchedDate`, as the Home rail lists them — so a
    /// show whose last episode was finished still appears, and one removed from
    /// Recently Watched (which clears that stamp) drops out even though its
    /// episodes keep their progress.
    private static func recentlyWatchedSeries(
        in context: ModelContext,
        visibility: Visibility,
        groupsTitles: Bool,
        limit: Int
    ) -> [(lastWatched: Date, entry: ContinueWatchingEntry)] {
        var descriptor = FetchDescriptor<Series>(
            predicate: #Predicate { $0.lastWatchedDate != nil },
            sortBy: [SortDescriptor(\.lastWatchedDate, order: .reverse)]
        )
        descriptor.fetchLimit = TitleGrouping.fetchLimit(limit, grouped: groupsTitles)
        let shows = TitleGrouping.firstPerTitle(
            ((try? context.fetch(descriptor)) ?? [])
                .filter { visibility.allows($0.id, .series, categoryID: $0.categoryId) },
            grouped: groupsTitles
        )
        guard !shows.isEmpty else { return [] }

        let inProgress = inProgressEpisodes(in: context)
        return shows.compactMap { show in
            guard let lastWatched = show.lastWatchedDate else { return nil }
            if let episode = inProgress[show.id] {
                return (lastWatched, .episode(episode, series: show))
            }
            return (lastWatched, .series(show))
        }
    }

    /// The most recently watched in-progress episode of each show, keyed by
    /// series id and found the way `SeriesResumeLoader` finds it: one fetch over
    /// the indexed watch-state columns rather than faulting every recently
    /// watched show's `episodes`.
    private static func inProgressEpisodes(in context: ModelContext) -> [String: Episode] {
        var descriptor = FetchDescriptor<Episode>(
            predicate: #Predicate { $0.watchProgress > 0 && $0.isWatched == false }
        )
        descriptor.relationshipKeyPathsForPrefetching = [\.series]
        let episodes = (try? context.fetch(descriptor)) ?? []

        var newest: [String: Episode] = [:]
        for episode in episodes {
            guard let seriesID = episode.series?.id else { continue }
            let watched = episode.lastWatchedDate ?? .distantPast
            if let seen = newest[seriesID], (seen.lastWatchedDate ?? .distantPast) >= watched { continue }
            newest[seriesID] = episode
        }
        return newest
    }
}
