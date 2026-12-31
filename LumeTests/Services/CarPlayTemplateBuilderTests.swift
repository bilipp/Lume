#if os(iOS)
    import CarPlay
    import Foundation
    @testable import Lume
    import Testing

    @Suite("CarPlay template content")
    struct CarPlayTemplateBuilderTests {
        @available(iOS 27.0, *)
        private func channel(_ id: String, scope: LiveChannelScope = .favorites) -> CarPlayLibrary.Row {
            CarPlayLibrary.Row(
                id: .live(id, scope: scope),
                title: "Example Channel \(id)",
                subtitle: "Morning Show",
                artworkURL: URL(string: "https://example.com/\(id).png"),
                position: nil,
                duration: nil
            )
        }

        @available(iOS 27.0, *)
        private func movie(_ id: String, position: TimeInterval?, duration: TimeInterval?) -> CarPlayLibrary.Row {
            CarPlayLibrary.Row(
                id: .movie(id),
                title: "Example Movie \(id)",
                subtitle: nil,
                artworkURL: nil,
                position: position,
                duration: duration
            )
        }

        @Test
        @available(iOS 27.0, *)
        func `tabs keep their order and existing titles`() {
            #expect(CarPlayTab.allCases == [.favorites, .recent, .categories, .continueWatching])
            #expect(CarPlayTab.allCases.map(\.title) == ["Favorites", "Recent", "Categories", "Continue Watching"])
        }

        @Test
        @available(iOS 27.0, *)
        func `rows carry title, detail and artwork`() throws {
            let content = CarPlayListContentBuilder.content(
                for: .favorites, rows: [channel("1")], playing: nil, maximumItemCount: 12, maximumSectionCount: 1
            )
            let row = try #require(content.rows.first)
            #expect(content.title == "Favorites")
            #expect(row.text == "Example Channel 1")
            #expect(row.detailText == "Morning Show")
            #expect(row.artworkURL == URL(string: "https://example.com/1.png"))
            #expect(row.target == .play(.live("1", scope: .favorites)))
            #expect(row.placeholderSymbol == "tv")
        }

        @Test
        @available(iOS 27.0, *)
        func `live rows play with zero elapsed and duration`() {
            let row = CarPlayListContentBuilder.playableRow(channel("1"), playing: nil)
            #expect(row.playback == CarPlayRowContent.Playback(elapsed: 0, duration: 0))
        }

        @Test
        @available(iOS 27.0, *)
        func `movies carry position and duration`() {
            let row = CarPlayListContentBuilder.playableRow(movie("m", position: 600, duration: 5400), playing: nil)
            #expect(row.playback == CarPlayRowContent.Playback(elapsed: 600, duration: 5400))
        }

        @Test
        @available(iOS 27.0, *)
        func `elapsed is clamped to the duration and zero without one`() {
            let past = CarPlayListContentBuilder.playableRow(movie("a", position: 9000, duration: 5400), playing: nil)
            #expect(past.playback == CarPlayRowContent.Playback(elapsed: 5400, duration: 5400))
            let unknown = CarPlayListContentBuilder.playableRow(movie("b", position: 300, duration: nil), playing: nil)
            #expect(unknown.playback == CarPlayRowContent.Playback(elapsed: 0, duration: 0))
            let negative = CarPlayListContentBuilder.playableRow(movie("c", position: -5, duration: 100), playing: nil)
            #expect(negative.playback == CarPlayRowContent.Playback(elapsed: 0, duration: 100))
        }

        @Test
        @available(iOS 27.0, *)
        func `the playing channel is marked whichever list it came from`() {
            let content = CarPlayListContentBuilder.content(
                for: .recent,
                rows: [channel("1", scope: .recentlyWatched), channel("2", scope: .recentlyWatched)],
                playing: .live("2", scope: .favorites),
                maximumItemCount: 12,
                maximumSectionCount: 1
            )
            #expect(content.rows.map(\.isPlaying) == [false, true])
        }

        @Test
        @available(iOS 27.0, *)
        func `a movie is marked only when it is the playing item`() {
            let rows = [movie("a", position: 1, duration: 2), movie("b", position: 1, duration: 2)]
            let content = CarPlayListContentBuilder.content(
                for: .continueWatching, rows: rows, playing: .movie("a"), maximumItemCount: 12, maximumSectionCount: 1
            )
            #expect(content.rows.map(\.isPlaying) == [true, false])
            let none = CarPlayListContentBuilder.content(
                for: .continueWatching, rows: rows, playing: .episode("a"), maximumItemCount: 12, maximumSectionCount: 1
            )
            #expect(none.rows.allSatisfy { !$0.isPlaying })
        }

        @Test
        @available(iOS 27.0, *)
        func `every tab has an empty state and no section when empty`() {
            for tab in CarPlayTab.allCases {
                #expect(!tab.emptyState.title.isEmpty)
                #expect(!tab.emptyState.subtitle.isEmpty)
            }
            let content = CarPlayListContentBuilder.content(
                for: .favorites, rows: [], playing: nil, maximumItemCount: 12, maximumSectionCount: 1
            )
            #expect(content.sections.isEmpty)
            #expect(content.emptyState == CarPlayTab.favorites.emptyState)
            #expect(CarPlayTab.favorites.emptyState.title == "No Favorites")
            #expect(CarPlayTab.continueWatching.emptyState.title == "Nothing to Continue")
        }

        @Test
        @available(iOS 27.0, *)
        func `empty category has its own empty state`() {
            let content = CarPlayListContentBuilder.channels(
                inCategoryTitled: "Example News", rows: [], playing: nil, maximumItemCount: 12, maximumSectionCount: 1
            )
            #expect(content.title == "Example News")
            #expect(content.sections.isEmpty)
            #expect(content.emptyState.title == "No Channels")
        }

        @Test
        @available(iOS 27.0, *)
        func `rows are capped by the car limit and the library limit`() {
            let many = (0 ..< 150).map { channel("\($0)") }
            let car = CarPlayListContentBuilder.content(
                for: .favorites, rows: many, playing: nil, maximumItemCount: 12, maximumSectionCount: 1
            )
            #expect(car.rows.count == 12)
            #expect(car.rows.first?.text == "Example Channel 0")
            let library = CarPlayListContentBuilder.content(
                for: .favorites, rows: many, playing: nil, maximumItemCount: 500, maximumSectionCount: 1
            )
            #expect(library.rows.count == CarPlayLibrary.maximumRows)
            #expect(library.sections.count == 1)
        }

        @Test
        @available(iOS 27.0, *)
        func `recent is capped at twelve`() {
            #expect(CarPlayListContentBuilder.rowLimit(maximumItemCount: 100, tab: .recent) == 12)
            #expect(CarPlayListContentBuilder.rowLimit(maximumItemCount: 8, tab: .recent) == 8)
            #expect(CarPlayListContentBuilder.rowLimit(maximumItemCount: 500) == 100)
            #expect(CarPlayListContentBuilder.rowLimit(maximumItemCount: 0) == 0)
        }

        @Test
        @available(iOS 27.0, *)
        func `no sections when the car allows none`() {
            let content = CarPlayListContentBuilder.content(
                for: .favorites, rows: [channel("1")], playing: nil, maximumItemCount: 12, maximumSectionCount: 0
            )
            #expect(content.sections.isEmpty)
        }

        @Test
        @available(iOS 27.0, *)
        func `category rows push their channels and are not playable`() {
            let content = CarPlayListContentBuilder.categories(
                [
                    CarPlayLibrary.CategoryRow(id: "c1", title: "Example News"),
                    CarPlayLibrary.CategoryRow(id: "c2", title: "Example Sports")
                ],
                maximumItemCount: 1,
                maximumSectionCount: 1
            )
            #expect(content.title == "Categories")
            #expect(content.rows.count == 1)
            #expect(content.rows.first?.target == .category(id: "c1", title: "Example News"))
            #expect(content.rows.first?.playback == nil)
        }

        @Test
        @available(iOS 27.0, *)
        @MainActor
        func `list items carry the video playback configuration`() throws {
            let row = CarPlayListContentBuilder.playableRow(movie("m", position: 600, duration: 5400), playing: .movie("m"))
            let item = CarPlayTemplateBuilder.makeItem(row) { _, completion in completion() }
            let configuration = try #require(item.playbackConfiguration)
            #expect(configuration.preferredPresentation == .video)
            #expect(configuration.playbackAction == .play)
            #expect(configuration.elapsedTime.seconds == 600)
            #expect(configuration.duration.seconds == 5400)
            #expect(item.isPlaying)
        }

        @Test
        @available(iOS 27.0, *)
        @MainActor
        func `templates show the empty state and move the playing marker`() {
            let content = CarPlayListContentBuilder.content(
                for: .favorites,
                rows: [channel("1"), channel("2")],
                playing: .live("1", scope: .favorites),
                maximumItemCount: 12,
                maximumSectionCount: 1
            )
            let template = CarPlayTemplateBuilder.makeListTemplate(content) { _, completion in completion() }
            #expect(template.emptyViewTitleVariants == ["No Favorites"])
            #expect(template.itemCount == 2)
            CarPlayTemplateBuilder.markPlaying(.live("2", scope: .category("c")), in: template)
            let flags = template.sections.flatMap(\.items).compactMap { ($0 as? CPListItem)?.isPlaying }
            #expect(flags == [false, true])
        }
    }
#endif
