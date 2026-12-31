//
//  WidgetSnapshotExporter.swift
//  Lume
//
//  Builds the `WidgetSnapshot` the widgets and the tvOS Top Shelf render, and
//  writes it to the shared App Group container. Extensions never query the
//  catalog themselves — SwiftData stays app-only and the extension reads a
//  small precomputed file instead (the reliable pattern for widget data).
//
//  Runs off the main actor on its own `ModelContext`, mirroring the Home
//  screen's rails: Recently Watched (resumable movies + series), Favorites
//  (unified `favoriteOrder`), and now/next EPG for favorite channels. Applies
//  the same visibility rules Home does — categories hidden in Content
//  Management, hidden channels, and restricted categories for a child profile.
//
//  iOS and tvOS only: those are the platforms that ship an extension reading
//  the snapshot (`LumeWidgets`, `LumeTopShelf`) and carry the App Group.
//

import Foundation
import OSLog
import SwiftData
#if os(iOS)
    import WidgetKit
#elseif os(tvOS)
    import TVServices
#endif

enum WidgetSnapshotExporter {
    /// Every list holds as many items as the largest Top Shelf section can
    /// show; the widgets take fewer.
    private static let continueWatchingLimit = TopShelfConfiguration.maxItemsPerSection
    private static let favoritesLimit = TopShelfConfiguration.maxItemsPerSection
    private static let onNowLimit = TopShelfConfiguration.maxItemsPerSection

    /// Exports a fresh snapshot for the selected playlist (or the Combined
    /// members) and profile, and tells the system to re-read it: widget
    /// timelines on iOS, the Top Shelf on tvOS.
    nonisolated static func export(container: ModelContainer, isChildProfile: Bool, isPremium: Bool, now: Date = Date()) {
        let storedID = UserDefaults.standard.string(forKey: PlaylistSelectionStore.key) ?? ""
        var snapshot = makeSnapshot(
            container: container,
            storedPlaylistID: storedID,
            isChildProfile: isChildProfile,
            isPremium: isPremium,
            now: now
        )
        #if os(tvOS)
            snapshot.topShelf = TopShelfSettings.configuration()
        #endif
        do {
            try WidgetDataStore.save(snapshot)
        } catch {
            Logger.database.error("Widget snapshot export failed: \(error.localizedDescription, privacy: .public)")
            return
        }
        #if os(iOS)
            WidgetCenter.shared.reloadAllTimelines()
        #elseif os(tvOS)
            TVTopShelfContentProvider.topShelfContentDidChange()
        #endif
    }

    /// Builds the snapshot for the scope Home shows — one playlist, or the
    /// Combined members (Pro only, as in the app). Hidden categories and
    /// channels never enter it, and restricted categories stay out while a
    /// child profile is active — a widget must not leak content the app hides.
    /// Internal (not private) so tests can build snapshots without touching the
    /// App Group container.
    nonisolated static func makeSnapshot(
        container: ModelContainer,
        storedPlaylistID: String,
        isChildProfile: Bool,
        isPremium: Bool = false,
        groupsTitles: Bool = LibrarySettings.groupDuplicateTitles(),
        now: Date = Date()
    ) -> WidgetSnapshot {
        let context = ModelContext(container)
        guard let visibility = LibraryQueries.visibility(
            in: context,
            storedPlaylistID: storedPlaylistID,
            isChildProfile: isChildProfile,
            isPremium: isPremium
        ) else {
            var empty = WidgetSnapshot.empty
            empty.generatedAt = now
            return empty
        }

        return WidgetSnapshot(
            generatedAt: now,
            continueWatching: continueWatching(in: context, visibility: visibility, groupsTitles: groupsTitles),
            favorites: favorites(in: context, visibility: visibility, groupsTitles: groupsTitles),
            onNow: onNow(in: context, container: container, visibility: visibility, now: now)
        )
    }

    // MARK: - Continue Watching

    /// Resumable titles, most recently watched first: partially-watched movies
    /// plus the series of the Home rail's Recently Watched, each resuming its
    /// in-progress episode when it has one (see `HomeMediaItem.progress`).
    private nonisolated static func continueWatching(
        in context: ModelContext,
        visibility: LibraryQueries.Visibility,
        groupsTitles: Bool
    ) -> [WidgetMediaItem] {
        LibraryQueries.continueWatching(
            in: context,
            visibility: visibility,
            groupsTitles: groupsTitles,
            limit: continueWatchingLimit
        ).compactMap { entry in
            switch entry {
            case let .movie(movie):
                movieItem(for: movie)
            case let .episode(episode, show):
                resumeItem(for: episode, of: show) ?? seriesItem(for: show)
            case let .series(show):
                seriesItem(for: show)
            }
        }
    }

    private nonisolated static func movieItem(for movie: Movie) -> WidgetMediaItem? {
        guard let deepLink = WidgetDeepLink.play(kind: .movie, id: movie.id) else { return nil }
        var progress: Double?
        if let duration = movie.durationSecs, duration > 0 {
            progress = min(movie.watchProgress / Double(duration), 1)
        }
        return WidgetMediaItem(
            id: "movie-\(movie.id)",
            kind: .movie,
            title: movie.name,
            subtitle: movie.releaseDate,
            imageURL: URL(string: movie.streamIcon ?? ""),
            backdropURL: TMDBClient.backdropURL(movie.backdropPath),
            progress: progress,
            deepLink: deepLink,
            detailLink: WidgetDeepLink.openMovie(id: movie.id)
        )
    }

    private nonisolated static func seriesItem(for show: Series) -> WidgetMediaItem? {
        guard let link = WidgetDeepLink.openSeries(id: show.id) else { return nil }
        return WidgetMediaItem(
            id: "series-\(show.id)",
            kind: .series,
            title: show.name,
            subtitle: nil,
            imageURL: URL(string: show.cover ?? ""),
            backdropURL: TMDBClient.backdropURL(show.backdropPath),
            progress: nil,
            deepLink: link,
            detailLink: link
        )
    }

    private nonisolated static func resumeItem(for episode: Episode, of show: Series) -> WidgetMediaItem? {
        guard let deepLink = WidgetDeepLink.play(kind: .episode, id: episode.id) else { return nil }
        var progress: Double?
        if let duration = episode.durationSecs, duration > 0 {
            progress = min(episode.watchProgress / Double(duration), 1)
        }
        return WidgetMediaItem(
            id: "episode-\(episode.id)",
            kind: .episode,
            title: show.name,
            subtitle: "S\(episode.seasonNum) E\(episode.episodeNum) · \(episode.title)",
            imageURL: URL(string: show.cover ?? episode.movieImage ?? ""),
            backdropURL: TMDBClient.backdropURL(show.backdropPath),
            progress: progress,
            deepLink: deepLink,
            detailLink: WidgetDeepLink.openSeries(id: show.id)
        )
    }

    // MARK: - Favorites

    private nonisolated static func liveFavorites(
        in context: ModelContext,
        visibility: LibraryQueries.Visibility
    ) -> [(order: Int, item: WidgetMediaItem)] {
        var result: [(order: Int, item: WidgetMediaItem)] = []
        let streams = (try? context.fetch(
            FetchDescriptor<LiveStream>(predicate: #Predicate { $0.isFavorite && $0.isHidden == false })
        )) ?? []
        for stream in streams where visibility.allows(stream.id, .liveTV, categoryID: stream.categoryId) {
            guard let deepLink = WidgetDeepLink.play(kind: .live, id: stream.id) else { continue }
            result.append((stream.favoriteOrder ?? Int.max, WidgetMediaItem(
                id: "live-\(stream.id)",
                kind: .live,
                title: stream.name,
                subtitle: nil,
                imageURL: URL(string: stream.streamIcon ?? ""),
                progress: nil,
                deepLink: deepLink
            )))
        }
        return result
    }

    /// Favorite movies, series and channels interleaved by the user's unified
    /// `favoriteOrder` (nil orders last, then alphabetical — same as Home).
    private nonisolated static func favorites(
        in context: ModelContext,
        visibility: LibraryQueries.Visibility,
        groupsTitles: Bool
    ) -> [WidgetMediaItem] {
        var entries: [(order: Int, item: WidgetMediaItem)] = []
        let ranking = TitleGrouping.Ranking(
            matcher: visibility.scope,
            preferredLanguages: groupsTitles ? PlayerLanguageOptions.load().preferredAudioLanguages : []
        )

        let movies = TitleGrouping.dedupe(
            ((try? context.fetch(FetchDescriptor<Movie>(predicate: #Predicate { $0.isFavorite }))) ?? [])
                .filter { visibility.allows($0.id, .movies, categoryID: $0.categoryId) },
            ranking: ranking,
            grouped: groupsTitles
        )
        for movie in movies {
            guard let deepLink = WidgetDeepLink.play(kind: .movie, id: movie.id) else { continue }
            entries.append((movie.favoriteOrder ?? Int.max, WidgetMediaItem(
                id: "movie-\(movie.id)",
                kind: .movie,
                title: movie.name,
                subtitle: nil,
                imageURL: URL(string: movie.streamIcon ?? ""),
                backdropURL: TMDBClient.backdropURL(movie.backdropPath),
                progress: nil,
                deepLink: deepLink,
                detailLink: WidgetDeepLink.openMovie(id: movie.id)
            )))
        }

        let series = TitleGrouping.dedupe(
            ((try? context.fetch(FetchDescriptor<Series>(predicate: #Predicate { $0.isFavorite }))) ?? [])
                .filter { visibility.allows($0.id, .series, categoryID: $0.categoryId) },
            ranking: ranking,
            grouped: groupsTitles
        )
        for show in series {
            guard let deepLink = WidgetDeepLink.openSeries(id: show.id) else { continue }
            entries.append((show.favoriteOrder ?? Int.max, WidgetMediaItem(
                id: "series-\(show.id)",
                kind: .series,
                title: show.name,
                subtitle: nil,
                imageURL: URL(string: show.cover ?? ""),
                backdropURL: TMDBClient.backdropURL(show.backdropPath),
                progress: nil,
                deepLink: deepLink,
                detailLink: deepLink
            )))
        }

        entries += liveFavorites(in: context, visibility: visibility)

        return entries
            .sorted { ($0.order, $0.item.title) < ($1.order, $1.item.title) }
            .prefix(favoritesLimit)
            .map(\.item)
    }

    // MARK: - On Now

    /// Now/next programmes for favorite channels, resolved through the same
    /// indexed EPG fetch the channel list uses (`ChannelEPGLoader`). Channels
    /// without guide data still appear — the widget shows them logo-only.
    private nonisolated static func onNow(
        in context: ModelContext,
        container: ModelContainer,
        visibility: LibraryQueries.Visibility,
        now: Date
    ) -> [WidgetChannelNow] {
        let streams = LibraryQueries.favoriteChannels(in: context, visibility: visibility, limit: onNowLimit)
        let guide = LibraryQueries.programmes(container: container, channels: streams, now: now)

        return streams.compactMap { stream in
            guard let deepLink = WidgetDeepLink.play(kind: .live, id: stream.id) else { return nil }
            let epg = stream.epgChannelId.flatMap { guide[$0] }
            return WidgetChannelNow(
                id: stream.id,
                channelName: stream.name,
                logoURL: URL(string: stream.streamIcon ?? ""),
                nowTitle: epg?.current?.title,
                nowStart: epg?.current?.start,
                nowEnd: epg?.current?.end,
                nextTitle: epg?.next?.title,
                nextStart: epg?.next?.start,
                deepLink: deepLink
            )
        }
    }
}
