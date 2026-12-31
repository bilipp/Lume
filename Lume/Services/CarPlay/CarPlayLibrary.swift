#if os(iOS)
    import Foundation
    import SwiftData

    /// The catalog reads behind the CarPlay lists, as `Sendable` rows, and the
    /// tap-time resolver that turns a row back into `PlayableMedia`. The
    /// visibility rules are the widgets' (`LibraryQueries`), plus one the car
    /// adds: a child profile never sees rows the provider flags as adult.
    @available(iOS 27.0, *)
    nonisolated enum CarPlayLibrary {
        /// The most rows any list asks for, whatever the car allows.
        static let maximumRows = 100

        /// The viewer every read is for: the raw stored playlist selection
        /// (`PlaylistSelectionStore.key`, Combined included), the profile kind
        /// and the plan.
        struct Viewer: Hashable {
            let storedPlaylistID: String
            let isChildProfile: Bool
            let isPremium: Bool
        }

        enum ItemID: Hashable {
            /// A channel and the list it was picked from, which next/previous
            /// surf.
            case live(String, scope: LiveChannelScope)
            case movie(String)
            case episode(String)
        }

        struct Row: Hashable, Identifiable {
            let id: ItemID
            let title: String
            /// The programme on air for a channel, the episode label for a
            /// series.
            let subtitle: String?
            let artworkURL: URL?
            /// Seconds; nil for live.
            let position: TimeInterval?
            let duration: TimeInterval?
        }

        struct CategoryRow: Hashable, Identifiable {
            let id: String
            let title: String
        }

        // MARK: - Lists

        /// Visible favourite channels in `favoriteOrder`.
        @concurrent
        static func favorites(
            container: ModelContainer,
            viewer: Viewer,
            limit: Int,
            now: Date = Date()
        ) async -> [Row] {
            let context = ModelContext(container)
            guard let visibility = visibility(in: context, viewer: viewer) else { return [] }
            let channels = LibraryQueries.favoriteChannels(in: context, visibility: visibility, limit: clamped(limit)) {
                allowsAdult($0.isAdult, viewer)
            }
            return liveRows(channels, scope: .favorites, container: container, now: now)
        }

        /// The channels of `recentChannelIDs` (`LiveChannelHistory`, newest
        /// first) the viewer may still see, in that order.
        @concurrent
        static func recents(
            container: ModelContainer,
            viewer: Viewer,
            recentChannelIDs: [String],
            limit: Int,
            now: Date = Date()
        ) async -> [Row] {
            let ids = Array(recentChannelIDs.prefix(clamped(limit)))
            guard !ids.isEmpty else { return [] }
            let context = ModelContext(container)
            guard let visibility = visibility(in: context, viewer: viewer) else { return [] }
            var descriptor = FetchDescriptor<LiveStream>(
                predicate: #Predicate { ids.contains($0.id) && $0.isHidden == false }
            )
            descriptor.fetchLimit = ids.count
            let byID = Dictionary(
                ((try? context.fetch(descriptor)) ?? []).map { ($0.id, $0) },
                uniquingKeysWith: { first, _ in first }
            )
            let channels = ids.compactMap { byID[$0] }.filter {
                visibility.allows($0.id, .liveTV, categoryID: $0.categoryId) && allowsAdult($0.isAdult, viewer)
            }
            return liveRows(channels, scope: .recentlyWatched, container: container, now: now)
        }

        /// The live categories in scope the viewer may see, in playlist order
        /// (Content Management's order first), member by member in Combined.
        @concurrent
        static func categories(container: ModelContainer, viewer: Viewer, limit: Int) async -> [CategoryRow] {
            let context = ModelContext(container)
            guard let visibility = visibility(in: context, viewer: viewer) else { return [] }
            let scoped = visibility.scope.scope.categoryPredicate(for: .liveTV)
            let descriptor = FetchDescriptor<Category>(
                predicate: #Predicate { $0.typeRaw == "live" && $0.isHidden == false && scoped.evaluate($0) }
            )
            return ((try? context.fetch(descriptor)) ?? [])
                .filter { !visibility.restriction.hides(categoryID: $0.id) }
                .sorted {
                    (visibility.scope.memberRank(of: $0.id), $0.customOrder ?? $0.sortOrder, $0.name)
                        < (visibility.scope.memberRank(of: $1.id), $1.customOrder ?? $1.sortOrder, $1.name)
                }
                .prefix(clamped(limit))
                .map { CategoryRow(id: $0.id, title: $0.name) }
        }

        /// A visible category's channels in the playlist order; empty when the
        /// category is out of scope, hidden or restricted for this viewer.
        @concurrent
        static func channels(
            inCategory categoryID: String,
            container: ModelContainer,
            viewer: Viewer,
            limit: Int,
            now: Date = Date()
        ) async -> [Row] {
            let context = ModelContext(container)
            guard let visibility = visibility(in: context, viewer: viewer),
                  visibility.allows(categoryID, .liveTV, categoryID: categoryID) else { return [] }
            let excludesAdult = viewer.isChildProfile
            var descriptor = FetchDescriptor<LiveStream>(
                predicate: #Predicate {
                    $0.categoryId == categoryID && $0.isHidden == false && (!excludesAdult || $0.isAdult == 0)
                },
                sortBy: ContentSortOption.playlist.liveStreamDescriptors
            )
            descriptor.fetchLimit = clamped(limit)
            let channels = (try? context.fetch(descriptor)) ?? []
            return liveRows(channels, scope: .category(categoryID), container: container, now: now)
        }

        /// Resumable movies and the in-progress episode of recently watched
        /// series, as the widgets list them. A show with no episode in
        /// progress has nothing to resume and is left out.
        @concurrent
        static func continueWatching(
            container: ModelContainer,
            viewer: Viewer,
            limit: Int,
            groupsTitles: Bool = LibrarySettings.groupDuplicateTitles()
        ) async -> [Row] {
            let context = ModelContext(container)
            guard let visibility = visibility(in: context, viewer: viewer) else { return [] }
            let limit = clamped(limit)
            let entries = LibraryQueries.continueWatching(
                in: context,
                visibility: visibility,
                groupsTitles: groupsTitles,
                candidateLimit: limit,
                limit: limit * 2
            )
            let rows = entries.compactMap { entry -> Row? in
                switch entry {
                case let .movie(movie):
                    guard allowsAdult(movie.isAdult, viewer) else { return nil }
                    return Row(
                        id: .movie(movie.id),
                        title: movie.name,
                        subtitle: nil,
                        artworkURL: url(movie.streamIcon),
                        position: movie.watchProgress,
                        duration: movie.durationSecs.map(TimeInterval.init)
                    )
                case let .episode(episode, show):
                    return Row(
                        id: .episode(episode.id),
                        title: show.name,
                        subtitle: String(
                            localized: "S\(episode.seasonNum) E\(episode.episodeNum) · \(episode.title)",
                            comment: "Episode subtitle: season, episode number and episode title."
                        ),
                        artworkURL: url(show.cover ?? episode.movieImage),
                        position: episode.watchProgress,
                        duration: episode.durationSecs.map(TimeInterval.init)
                    )
                case .series:
                    return nil
                }
            }
            return Array(rows.prefix(limit))
        }

        // MARK: - Tap

        /// The media a tapped row plays, or nil when it is gone or the viewer
        /// may no longer see it: every rule is checked again, because the list
        /// can outlive a resync, a profile switch, a category being hidden or
        /// locked, and the end of a Pro subscription. Only the resolver, which
        /// is main-actor bound, runs on the main thread.
        static func playableMedia(for id: ItemID, container: ModelContainer, viewer: Viewer) async -> PlayableMedia? {
            guard let tap = await checkedTap(for: id, container: container, viewer: viewer) else { return nil }
            return await resolve(tap, id: id, container: container, isPremium: viewer.isPremium)
        }

        /// A tapped row that passed the visibility, scope and adult checks.
        struct CheckedTap {
            let link: DeepLink
            let restriction: ContentRestriction
            let surfScope: LiveSurfScope?
        }

        @concurrent
        private static func checkedTap(for id: ItemID, container: ModelContainer, viewer: Viewer) async -> CheckedTap? {
            let context = ModelContext(container)
            guard let visibility = visibility(in: context, viewer: viewer),
                  isInScope(id, matcher: visibility.scope, in: context)
            else { return nil }
            let link: DeepLink
            var surfScope: LiveSurfScope?
            switch id {
            case let .live(channelID, scope):
                guard allowsAdult(first(LiveStream.self, #Predicate { $0.id == channelID }, in: context)?.isAdult, viewer)
                else { return nil }
                link = .playLive(id: channelID)
                surfScope = switch scope {
                case .category: nil
                case .favorites, .recentlyWatched: LiveSurfScope(visibility.scope.scope)
                }
            case let .movie(movieID):
                guard allowsAdult(first(Movie.self, #Predicate { $0.id == movieID }, in: context)?.isAdult, viewer)
                else { return nil }
                link = .playMovie(id: movieID)
            case let .episode(episodeID):
                link = .playEpisode(id: episodeID)
            }
            return CheckedTap(link: link, restriction: visibility.restriction, surfScope: surfScope)
        }

        @MainActor
        private static func resolve(
            _ tap: CheckedTap,
            id: ItemID,
            container: ModelContainer,
            isPremium: Bool
        ) -> PlayableMedia? {
            guard case let .play(media) = WidgetLinkResolver.resolve(
                tap.link, in: ModelContext(container), restriction: tap.restriction, isPremium: isPremium
            ) else { return nil }
            guard case let .live(_, scope) = id else { return media }
            return media.replacingChannelScope(scope, surfScope: tap.surfScope)
        }

        // MARK: - Helpers

        private static func visibility(in context: ModelContext, viewer: Viewer) -> LibraryQueries.Visibility? {
            LibraryQueries.visibility(
                in: context,
                storedPlaylistID: viewer.storedPlaylistID,
                isChildProfile: viewer.isChildProfile,
                isPremium: viewer.isPremium
            )
        }

        /// An episode belongs to its show's playlist.
        private static func isInScope(_ id: ItemID, matcher: CatalogScope.Matcher, in context: ModelContext) -> Bool {
            switch id {
            case let .live(channelID, _):
                return matcher.contains(channelID, .liveTV)
            case let .movie(movieID):
                return matcher.contains(movieID, .movies)
            case let .episode(episodeID):
                let seriesID = first(Episode.self, #Predicate { $0.id == episodeID }, in: context)?.series?.id
                return matcher.contains(seriesID ?? episodeID, .series)
            }
        }

        private static func clamped(_ limit: Int) -> Int {
            max(0, min(limit, maximumRows))
        }

        /// A missing row counts as allowed: the resolver reports it as gone.
        private static func allowsAdult(_ isAdult: Int?, _ viewer: Viewer) -> Bool {
            !viewer.isChildProfile || (isAdult ?? 0) == 0
        }

        private static func liveRows(
            _ channels: [LiveStream],
            scope: LiveChannelScope,
            container: ModelContainer,
            now: Date
        ) -> [Row] {
            let guide = LibraryQueries.programmes(container: container, channels: channels, now: now)
            return channels.map { channel in
                Row(
                    id: .live(channel.id, scope: scope),
                    title: channel.name,
                    subtitle: channel.epgChannelId.flatMap { guide[$0]?.current?.title },
                    artworkURL: url(channel.streamIcon),
                    position: nil,
                    duration: nil
                )
            }
        }

        private static func url(_ string: String?) -> URL? {
            guard let string, !string.isEmpty else { return nil }
            return URL(string: string)
        }

        private static func first<Model: PersistentModel>(
            _: Model.Type,
            _ predicate: Predicate<Model>,
            in context: ModelContext
        ) -> Model? {
            var descriptor = FetchDescriptor<Model>(predicate: predicate)
            descriptor.fetchLimit = 1
            return try? context.fetch(descriptor).first
        }
    }
#endif
