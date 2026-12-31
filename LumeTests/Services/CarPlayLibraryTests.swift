#if os(iOS)
    import Foundation
    @testable import Lume
    import SwiftData
    import Testing

    @MainActor
    struct CarPlayLibraryTests {
        @available(iOS 27.0, *)
        @MainActor
        private struct Fixture {
            let container: ModelContainer
            let playlist: Playlist
            let prefix: String
            let newsCategory: Lume.Category

            var context: ModelContext {
                container.mainContext
            }

            func viewer(child: Bool = false, premium: Bool = true, selection: String? = nil) -> CarPlayLibrary.Viewer {
                CarPlayLibrary.Viewer(
                    storedPlaylistID: selection ?? playlist.id.uuidString,
                    isChildProfile: child,
                    isPremium: premium
                )
            }
        }

        /// One playlist with a live category of three channels (two of them
        /// favourites), a resumable movie and a show with an episode in progress.
        @available(iOS 27.0, *)
        private func seed() throws -> Fixture {
            let container = try makeTestContainer()
            let context = container.mainContext
            let playlist = Playlist(name: "Harbor", serverURL: "http://example.com", username: "u", password: "p")
            context.insert(playlist)
            let prefix = playlist.id.uuidString

            let news = Lume.Category(apiId: "1", name: "Harbor News", parentId: 0, type: .live, playlist: playlist)
            news.sortOrder = 2
            context.insert(news)
            let weather = Lume.Category(apiId: "2", name: "Lantern Weather", parentId: 0, type: .live, playlist: playlist)
            weather.sortOrder = 1
            context.insert(weather)

            let first = LiveStream(id: "\(prefix)-l1", streamId: 1, name: "Harbor One", epgChannelId: "harbor1.example", num: 1, categoryId: news.id)
            first.isFavorite = true
            first.favoriteOrder = 1
            context.insert(first)
            let second = LiveStream(id: "\(prefix)-l2", streamId: 2, name: "Harbor Two", num: 2, categoryId: news.id)
            second.isFavorite = true
            second.favoriteOrder = 0
            context.insert(second)
            context.insert(LiveStream(id: "\(prefix)-l3", streamId: 3, name: "Harbor Three", num: 3, categoryId: news.id))

            let now = Date()
            context.insert(EPGListing(
                id: "epg-1", channelId: "harbor1.example", title: "Morning Tide", listingDescription: "",
                start: now.addingTimeInterval(-600), end: now.addingTimeInterval(1200)
            ))

            let movie = Movie(id: "\(prefix)-m1", streamId: 10, name: "Quiet Bay", streamIcon: "https://img.example/m1.jpg")
            movie.durationSecs = 3600
            movie.watchProgress = 900
            movie.lastWatchedDate = now.addingTimeInterval(-3600)
            context.insert(movie)

            let show = Series(id: "\(prefix)-s1", seriesId: 20, name: "Driftwood")
            show.lastWatchedDate = now.addingTimeInterval(-60)
            context.insert(show)
            let episode = Episode(
                id: "\(prefix)-s1-1-2", episodeId: "e2", title: "Low Water", containerExtension: "mp4",
                seasonNum: 1, episodeNum: 2, series: show
            )
            episode.durationSecs = 1200
            episode.watchProgress = 600
            episode.lastWatchedDate = now.addingTimeInterval(-60)
            context.insert(episode)

            try context.save()
            return Fixture(container: container, playlist: playlist, prefix: prefix, newsCategory: news)
        }

        // MARK: - Favourites

        @Test
        @available(iOS 27.0, *)
        func `favourites follow favoriteOrder and carry the programme on air`() async throws {
            let fixture = try seed()
            let rows = await CarPlayLibrary.favorites(container: fixture.container, viewer: fixture.viewer(), limit: 12)

            #expect(rows.map(\.title) == ["Harbor Two", "Harbor One"])
            #expect(rows.map(\.subtitle) == [nil, "Morning Tide"])
            #expect(rows.first?.id == .live("\(fixture.prefix)-l2", scope: .favorites))
            #expect(rows.allSatisfy { $0.position == nil && $0.duration == nil })
        }

        @Test
        @available(iOS 27.0, *)
        func `the limit is honoured`() async throws {
            let fixture = try seed()
            let favourites = await CarPlayLibrary.favorites(container: fixture.container, viewer: fixture.viewer(), limit: 1)
            let channels = await CarPlayLibrary.channels(
                inCategory: fixture.newsCategory.id, container: fixture.container, viewer: fixture.viewer(), limit: 2
            )
            let categories = await CarPlayLibrary.categories(container: fixture.container, viewer: fixture.viewer(), limit: 1)

            #expect(favourites.map(\.title) == ["Harbor Two"])
            #expect(channels.map(\.title) == ["Harbor One", "Harbor Two"])
            #expect(categories.map(\.title) == ["Lantern Weather"])
        }

        // MARK: - Recents

        @Test
        @available(iOS 27.0, *)
        func `recents keep the history order and its cap`() async throws {
            let fixture = try seed()
            let ids = ["l3", "missing", "l1", "l2"].map { "\(fixture.prefix)-\($0)" }

            let rows = await CarPlayLibrary.recents(
                container: fixture.container, viewer: fixture.viewer(), recentChannelIDs: ids, limit: 12
            )
            #expect(rows.map(\.title) == ["Harbor Three", "Harbor One", "Harbor Two"])
            #expect(rows.first?.id == .live("\(fixture.prefix)-l3", scope: .recentlyWatched))

            let capped = await CarPlayLibrary.recents(
                container: fixture.container, viewer: fixture.viewer(), recentChannelIDs: ids, limit: 3
            )
            #expect(capped.map(\.title) == ["Harbor Three", "Harbor One"])
        }

        // MARK: - Categories

        @Test
        @available(iOS 27.0, *)
        func `categories list in playlist order and open on their channels`() async throws {
            let fixture = try seed()
            let categories = await CarPlayLibrary.categories(container: fixture.container, viewer: fixture.viewer(), limit: 100)
            #expect(categories.map(\.title) == ["Lantern Weather", "Harbor News"])

            let channels = await CarPlayLibrary.channels(
                inCategory: fixture.newsCategory.id, container: fixture.container, viewer: fixture.viewer(), limit: 100
            )
            #expect(channels.map(\.title) == ["Harbor One", "Harbor Two", "Harbor Three"])
            #expect(channels.first?.id == .live("\(fixture.prefix)-l1", scope: .category(fixture.newsCategory.id)))
        }

        @Test
        @available(iOS 27.0, *)
        func `a hidden category stays out for every profile`() async throws {
            let fixture = try seed()
            fixture.newsCategory.isHidden = true
            try fixture.context.save()
            let viewer = fixture.viewer()

            #expect(await CarPlayLibrary.categories(container: fixture.container, viewer: viewer, limit: 100).map(\.title) == ["Lantern Weather"])
            #expect(await CarPlayLibrary.channels(inCategory: fixture.newsCategory.id, container: fixture.container, viewer: viewer, limit: 100).isEmpty)
            #expect(await CarPlayLibrary.favorites(container: fixture.container, viewer: viewer, limit: 100).isEmpty)
        }

        @Test
        @available(iOS 27.0, *)
        func `a restricted category stays out for a child profile only`() async throws {
            let fixture = try seed()
            fixture.newsCategory.isRestricted = true
            try fixture.context.save()
            let ids = ["\(fixture.prefix)-l1"]

            #expect(await CarPlayLibrary.favorites(container: fixture.container, viewer: fixture.viewer(), limit: 100).count == 2)
            let child = fixture.viewer(child: true)
            #expect(await CarPlayLibrary.favorites(container: fixture.container, viewer: child, limit: 100).isEmpty)
            #expect(await CarPlayLibrary.recents(container: fixture.container, viewer: child, recentChannelIDs: ids, limit: 12).isEmpty)
            #expect(await CarPlayLibrary.categories(container: fixture.container, viewer: child, limit: 100).map(\.title) == ["Lantern Weather"])
            #expect(await CarPlayLibrary.channels(inCategory: fixture.newsCategory.id, container: fixture.container, viewer: child, limit: 100).isEmpty)
        }

        @Test
        @available(iOS 27.0, *)
        func `adult rows stay out for a child profile`() async throws {
            let fixture = try seed()
            let channel = try #require(fixture.context.fetch(FetchDescriptor<LiveStream>(
                predicate: #Predicate { $0.name == "Harbor One" }
            )).first)
            channel.isAdult = 1
            let movie = try #require(fixture.context.fetch(FetchDescriptor<Movie>()).first)
            movie.isAdult = 1
            try fixture.context.save()
            let child = fixture.viewer(child: true)

            #expect(await CarPlayLibrary.favorites(container: fixture.container, viewer: child, limit: 100).map(\.title) == ["Harbor Two"])
            #expect(await CarPlayLibrary.channels(
                inCategory: fixture.newsCategory.id, container: fixture.container, viewer: child, limit: 100
            ).map(\.title) == ["Harbor Two", "Harbor Three"])
            #expect(await CarPlayLibrary.continueWatching(
                container: fixture.container, viewer: child, limit: 100, groupsTitles: false
            ).map(\.title) == ["Driftwood"])
            #expect(await CarPlayLibrary.favorites(container: fixture.container, viewer: fixture.viewer(), limit: 100).count == 2)
        }

        // MARK: - Continue Watching

        @Test
        @available(iOS 27.0, *)
        func `continue watching resumes movies and in-progress episodes`() async throws {
            let fixture = try seed()
            let finished = Series(id: "\(fixture.prefix)-s2", seriesId: 21, name: "Finished Show")
            finished.lastWatchedDate = Date()
            fixture.context.insert(finished)
            try fixture.context.save()

            let rows = await CarPlayLibrary.continueWatching(
                container: fixture.container, viewer: fixture.viewer(), limit: 100, groupsTitles: false
            )
            #expect(rows.map(\.title) == ["Driftwood", "Quiet Bay"])
            #expect(rows.map(\.id) == [.episode("\(fixture.prefix)-s1-1-2"), .movie("\(fixture.prefix)-m1")])
            #expect(rows.first?.subtitle == "S1 E2 · Low Water")
            #expect(rows.map(\.position) == [600, 900])
            #expect(rows.map(\.duration) == [1200, 3600])
        }

        // MARK: - Scope and plan

        @Test
        @available(iOS 27.0, *)
        func `a locked playlist stays out on the free plan`() async throws {
            let fixture = try seed()
            let newer = Playlist(name: "Lantern", serverURL: "http://example.org", username: "u", password: "p")
            newer.addedAt = fixture.playlist.addedAt.addingTimeInterval(60)
            fixture.context.insert(newer)
            let lockedID = "\(newer.id.uuidString)-l9"
            let locked = LiveStream(id: lockedID, streamId: 9, name: "Lantern Nine")
            locked.isFavorite = true
            fixture.context.insert(locked)
            try fixture.context.save()

            let free = fixture.viewer(premium: false, selection: newer.id.uuidString)
            #expect(await CarPlayLibrary.favorites(container: fixture.container, viewer: free, limit: 100).map(\.title) == ["Harbor Two", "Harbor One"])
            #expect(await CarPlayLibrary.recents(container: fixture.container, viewer: free, recentChannelIDs: [lockedID], limit: 12).isEmpty)
            #expect(await CarPlayLibrary.playableMedia(for: .live(lockedID, scope: .favorites), container: fixture.container, viewer: free) == nil)

            let pro = fixture.viewer(selection: newer.id.uuidString)
            #expect(await CarPlayLibrary.favorites(container: fixture.container, viewer: pro, limit: 100).map(\.title) == ["Lantern Nine"])
        }

        @Test
        @available(iOS 27.0, *)
        func `a Combined selection spans its members' live channels`() async throws {
            let fixture = try seed()
            let other = Playlist(name: "Lantern", serverURL: "http://example.org", username: "u", password: "p")
            fixture.context.insert(other)
            let otherCategory = Lume.Category(apiId: "5", name: "Lantern Live", parentId: 0, type: .live, playlist: other)
            fixture.context.insert(otherCategory)
            let otherChannel = LiveStream(id: "\(other.id.uuidString)-l5", streamId: 5, name: "Lantern Five", categoryId: otherCategory.id)
            otherChannel.isFavorite = true
            otherChannel.favoriteOrder = 5
            fixture.context.insert(otherChannel)
            fixture.playlist.combinedTabs = Set(PlaylistTab.allCases)
            fixture.playlist.combinedPriority = 1
            other.combinedTabs = [.liveTV]
            other.combinedPriority = 2
            try fixture.context.save()

            let combined = fixture.viewer(selection: PlaylistSelectionStore.combined)
            #expect(await CarPlayLibrary.favorites(container: fixture.container, viewer: combined, limit: 100).map(\.title)
                == ["Harbor Two", "Harbor One", "Lantern Five"])
            #expect(await CarPlayLibrary.categories(container: fixture.container, viewer: combined, limit: 100).map(\.title)
                == ["Lantern Weather", "Harbor News", "Lantern Live"])

            let media = try #require(await CarPlayLibrary.playableMedia(
                for: .live(otherChannel.id, scope: .favorites), container: fixture.container, viewer: combined
            ))
            #expect(media.channelScope == .favorites)
            #expect(media.surfScope == LiveSurfScope(playlistIDs: [fixture.playlist.id, other.id]))

            let isolated = fixture.viewer()
            #expect(await CarPlayLibrary.favorites(container: fixture.container, viewer: isolated, limit: 100).map(\.title)
                == ["Harbor Two", "Harbor One"])
        }

        @Test
        @available(iOS 27.0, *)
        func `an empty catalog lists nothing`() async throws {
            let container = try makeTestContainer()
            let viewer = CarPlayLibrary.Viewer(storedPlaylistID: "", isChildProfile: false, isPremium: true)

            #expect(await CarPlayLibrary.favorites(container: container, viewer: viewer, limit: 12).isEmpty)
            #expect(await CarPlayLibrary.recents(container: container, viewer: viewer, recentChannelIDs: ["x-l1"], limit: 12).isEmpty)
            #expect(await CarPlayLibrary.categories(container: container, viewer: viewer, limit: 12).isEmpty)
            #expect(await CarPlayLibrary.channels(inCategory: "x-live-1", container: container, viewer: viewer, limit: 12).isEmpty)
            #expect(await CarPlayLibrary.continueWatching(container: container, viewer: viewer, limit: 12).isEmpty)
        }

        // MARK: - Resolver

        @Test
        @available(iOS 27.0, *)
        func `a live row resolves with the list it was picked from`() async throws {
            let fixture = try seed()
            let scope = LiveChannelScope.category(fixture.newsCategory.id)
            let media = try #require(await CarPlayLibrary.playableMedia(
                for: .live("\(fixture.prefix)-l1", scope: scope), container: fixture.container, viewer: fixture.viewer()
            ))
            #expect(media.isLive)
            #expect(media.channelScope == scope)
            #expect(media.surfScope == nil)
            #expect(media.contentRef == .live("\(fixture.prefix)-l1"))
        }

        @Test
        @available(iOS 27.0, *)
        func `movies and episodes resolve at their saved position`() async throws {
            let fixture = try seed()
            let movie = try #require(await CarPlayLibrary.playableMedia(
                for: .movie("\(fixture.prefix)-m1"), container: fixture.container, viewer: fixture.viewer()
            ))
            #expect(movie.startTime == 900)
            let episode = try #require(await CarPlayLibrary.playableMedia(
                for: .episode("\(fixture.prefix)-s1-1-2"), container: fixture.container, viewer: fixture.viewer()
            ))
            #expect(episode.startTime == 600)
        }

        @Test
        @available(iOS 27.0, *)
        func `the resolver refuses a row of a playlist outside the selection`() async throws {
            let fixture = try seed()
            let other = Playlist(name: "Lantern", serverURL: "http://example.org", username: "u", password: "p")
            fixture.context.insert(other)
            let otherPrefix = other.id.uuidString
            fixture.context.insert(LiveStream(id: "\(otherPrefix)-l7", streamId: 7, name: "Lantern Seven"))
            fixture.context.insert(Movie(id: "\(otherPrefix)-m7", streamId: 70, name: "Still Water"))
            fixture.playlist.combinedTabs = Set(PlaylistTab.allCases)
            fixture.playlist.combinedPriority = 1
            other.combinedTabs = Set(PlaylistTab.allCases)
            other.combinedPriority = 2
            try fixture.context.save()
            let live = CarPlayLibrary.ItemID.live("\(otherPrefix)-l7", scope: .favorites)
            let movie = CarPlayLibrary.ItemID.movie("\(otherPrefix)-m7")

            let single = fixture.viewer()
            #expect(await CarPlayLibrary.playableMedia(for: live, container: fixture.container, viewer: single) == nil)
            #expect(await CarPlayLibrary.playableMedia(for: movie, container: fixture.container, viewer: single) == nil)
            #expect(await CarPlayLibrary.playableMedia(
                for: .episode("\(fixture.prefix)-s1-1-2"), container: fixture.container, viewer: single
            ) != nil)

            let combined = fixture.viewer(selection: PlaylistSelectionStore.combined)
            #expect(await CarPlayLibrary.playableMedia(for: live, container: fixture.container, viewer: combined) != nil)
            #expect(await CarPlayLibrary.playableMedia(for: movie, container: fixture.container, viewer: combined) != nil)
        }

        @Test
        @available(iOS 27.0, *)
        func `the resolver refuses a row hidden or restricted since it was listed`() async throws {
            let fixture = try seed()
            let row = CarPlayLibrary.ItemID.live("\(fixture.prefix)-l1", scope: .favorites)
            #expect(await CarPlayLibrary.playableMedia(for: row, container: fixture.container, viewer: fixture.viewer()) != nil)

            fixture.newsCategory.isRestricted = true
            try fixture.context.save()
            #expect(await CarPlayLibrary.playableMedia(for: row, container: fixture.container, viewer: fixture.viewer()) != nil)
            #expect(await CarPlayLibrary.playableMedia(for: row, container: fixture.container, viewer: fixture.viewer(child: true)) == nil)

            fixture.newsCategory.isHidden = true
            try fixture.context.save()
            #expect(await CarPlayLibrary.playableMedia(for: row, container: fixture.container, viewer: fixture.viewer()) == nil)
        }

        @Test
        @available(iOS 27.0, *)
        func `the resolver refuses an adult row for a child profile`() async throws {
            let fixture = try seed()
            let movie = try #require(fixture.context.fetch(FetchDescriptor<Movie>()).first)
            movie.isAdult = 1
            try fixture.context.save()
            let row = CarPlayLibrary.ItemID.movie(movie.id)

            #expect(await CarPlayLibrary.playableMedia(for: row, container: fixture.container, viewer: fixture.viewer()) != nil)
            #expect(await CarPlayLibrary.playableMedia(for: row, container: fixture.container, viewer: fixture.viewer(child: true)) == nil)
        }

        @Test
        @available(iOS 27.0, *)
        func `the resolver refuses a hidden channel`() async throws {
            let fixture = try seed()
            let channel = try #require(fixture.context.fetch(FetchDescriptor<LiveStream>(
                predicate: #Predicate { $0.name == "Harbor Two" }
            )).first)
            channel.isHidden = true
            try fixture.context.save()

            #expect(await CarPlayLibrary.playableMedia(
                for: .live(channel.id, scope: .favorites), container: fixture.container, viewer: fixture.viewer()
            ) == nil)
        }
    }
#endif
