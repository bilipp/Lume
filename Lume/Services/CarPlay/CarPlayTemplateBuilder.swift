#if os(iOS)
    import CarPlay
    import CoreMedia

    /// The four tabs of the CarPlay root, in display order.
    @available(iOS 27.0, *)
    nonisolated enum CarPlayTab: CaseIterable, Hashable {
        case favorites
        case recent
        case categories
        case continueWatching

        var title: String {
            switch self {
            case .favorites:
                String(localized: "Favorites", comment: "Favourite channels: list, tab or section title (app and CarPlay).")
            case .recent:
                String(localized: "Recent", comment: "Recently watched live channels: rail or tab title (app and CarPlay).")
            case .categories:
                String(localized: "Categories", comment: "Live channel categories: section or tab title (app and CarPlay).")
            case .continueWatching:
                String(
                    localized: "Continue Watching",
                    comment: "Movies and episodes to resume: rail, shelf or tab title (app and CarPlay)."
                )
            }
        }

        var systemImage: String {
            switch self {
            case .favorites: "star.fill"
            case .recent: "clock.fill"
            case .categories: "square.grid.2x2.fill"
            case .continueWatching: "play.circle.fill"
            }
        }

        /// The most rows the tab lists, before the car's own limit.
        var rowCap: Int {
            switch self {
            case .recent: 12
            case .favorites, .categories, .continueWatching: CarPlayLibrary.maximumRows
            }
        }

        /// Never tells the driver to act on the phone: only the condition.
        var emptyState: CarPlayListContent.EmptyState {
            switch self {
            case .favorites:
                CarPlayListContent.EmptyState(
                    title: String(localized: "No Favorites", comment: "CarPlay: empty Favorites tab, title."),
                    subtitle: String(
                        localized: "Favorite channels appear here.",
                        comment: "CarPlay: empty Favorites tab, subtitle."
                    )
                )
            case .recent:
                CarPlayListContent.EmptyState(
                    title: String(localized: "No Recent Channels", comment: "CarPlay: empty Recent tab, title."),
                    subtitle: String(
                        localized: "Channels you watch appear here.",
                        comment: "CarPlay: empty Recent tab, subtitle."
                    )
                )
            case .categories:
                CarPlayListContent.EmptyState(
                    title: String(localized: "No Categories", comment: "CarPlay: empty Categories tab, title."),
                    subtitle: String(
                        localized: "Live channel categories appear here.",
                        comment: "CarPlay: empty Categories tab, subtitle."
                    )
                )
            case .continueWatching:
                CarPlayListContent.EmptyState(
                    title: String(
                        localized: "Nothing to Continue",
                        comment: "CarPlay: empty Continue Watching tab, title."
                    ),
                    subtitle: String(
                        localized: "Movies and episodes you start appear here.",
                        comment: "CarPlay: empty Continue Watching tab, subtitle."
                    )
                )
            }
        }
    }

    /// What one CarPlay list shows, free of `CP*` objects so it can be built
    /// and checked off the car.
    @available(iOS 27.0, *)
    nonisolated struct CarPlayListContent: Hashable {
        struct EmptyState: Hashable {
            let title: String
            let subtitle: String
        }

        struct Section: Hashable {
            let rows: [CarPlayRowContent]
        }

        let title: String
        let sections: [Section]
        let emptyState: EmptyState

        var rows: [CarPlayRowContent] {
            sections.flatMap(\.rows)
        }
    }

    @available(iOS 27.0, *)
    nonisolated struct CarPlayRowContent: Hashable {
        enum Target: Hashable {
            case play(CarPlayLibrary.ItemID)
            /// Pushes the category's channels.
            case category(id: String, title: String)
        }

        /// Seconds, as `CPPlaybackConfiguration` takes them; 0/0 for live.
        struct Playback: Hashable {
            let elapsed: TimeInterval
            let duration: TimeInterval
        }

        let target: Target
        let text: String
        let detailText: String?
        let artworkURL: URL?
        let placeholderSymbol: String
        /// Nil for a row that only navigates.
        let playback: Playback?
        let isPlaying: Bool

        /// Whether this row shows `playing`. A channel is the same item from
        /// whichever list it was picked, so it is marked in every tab.
        func shows(_ playing: CarPlayLibrary.ItemID?) -> Bool {
            guard case let .play(id) = target, let playing else { return false }
            switch (id, playing) {
            case let (.live(channel, _), .live(other, _)): return channel == other
            default: return id == playing
            }
        }
    }

    /// Pure mapping from `CarPlayLibrary` rows to list content.
    @available(iOS 27.0, *)
    nonisolated enum CarPlayListContentBuilder {
        /// How many rows to ask the library for: the car's limit, never above
        /// the library's own.
        static func rowLimit(maximumItemCount: Int, tab: CarPlayTab? = nil) -> Int {
            max(0, min(maximumItemCount, tab?.rowCap ?? CarPlayLibrary.maximumRows))
        }

        static func content(
            for tab: CarPlayTab,
            rows: [CarPlayLibrary.Row],
            playing: CarPlayLibrary.ItemID?,
            maximumItemCount: Int,
            maximumSectionCount: Int
        ) -> CarPlayListContent {
            let limit = rowLimit(maximumItemCount: maximumItemCount, tab: tab)
            return list(
                title: tab.title,
                rows: rows.prefix(limit).map { playableRow($0, playing: playing) },
                emptyState: tab.emptyState,
                maximumSectionCount: maximumSectionCount
            )
        }

        static func categories(
            _ categories: [CarPlayLibrary.CategoryRow],
            maximumItemCount: Int,
            maximumSectionCount: Int
        ) -> CarPlayListContent {
            let limit = rowLimit(maximumItemCount: maximumItemCount, tab: .categories)
            let rows = categories.prefix(limit).map { category in
                CarPlayRowContent(
                    target: .category(id: category.id, title: category.title),
                    text: category.title,
                    detailText: nil,
                    artworkURL: nil,
                    placeholderSymbol: "square.grid.2x2",
                    playback: nil,
                    isPlaying: false
                )
            }
            return list(
                title: CarPlayTab.categories.title,
                rows: rows,
                emptyState: CarPlayTab.categories.emptyState,
                maximumSectionCount: maximumSectionCount
            )
        }

        static func channels(
            inCategoryTitled title: String,
            rows: [CarPlayLibrary.Row],
            playing: CarPlayLibrary.ItemID?,
            maximumItemCount: Int,
            maximumSectionCount: Int
        ) -> CarPlayListContent {
            let limit = rowLimit(maximumItemCount: maximumItemCount)
            return list(
                title: title,
                rows: rows.prefix(limit).map { playableRow($0, playing: playing) },
                emptyState: CarPlayListContent.EmptyState(
                    title: String(localized: "No Channels", comment: "Empty state title when there are no channels to show (app and CarPlay)."),
                    subtitle: String(
                        localized: "This category has no channels to show.",
                        comment: "CarPlay: empty category, subtitle."
                    )
                ),
                maximumSectionCount: maximumSectionCount
            )
        }

        static func playableRow(_ row: CarPlayLibrary.Row, playing: CarPlayLibrary.ItemID?) -> CarPlayRowContent {
            let duration = max(0, row.duration ?? 0)
            let elapsed = max(0, row.position ?? 0)
            let symbol = switch row.id {
            case .live: "tv"
            case .movie: "film"
            case .episode: "play.rectangle"
            }
            let content = CarPlayRowContent(
                target: .play(row.id),
                text: row.title,
                detailText: row.subtitle,
                artworkURL: row.artworkURL,
                placeholderSymbol: symbol,
                playback: CarPlayRowContent.Playback(
                    elapsed: duration > 0 ? min(elapsed, duration) : 0,
                    duration: duration
                ),
                isPlaying: false
            )
            return content.shows(playing) ? content.playing(true) : content
        }

        private static func list(
            title: String,
            rows: [CarPlayRowContent],
            emptyState: CarPlayListContent.EmptyState,
            maximumSectionCount: Int
        ) -> CarPlayListContent {
            let sections = rows.isEmpty || maximumSectionCount < 1 ? [] : [CarPlayListContent.Section(rows: rows)]
            return CarPlayListContent(title: title, sections: sections, emptyState: emptyState)
        }
    }

    @available(iOS 27.0, *)
    nonisolated extension CarPlayRowContent {
        func playing(_ isPlaying: Bool) -> CarPlayRowContent {
            CarPlayRowContent(
                target: target,
                text: text,
                detailText: detailText,
                artworkURL: artworkURL,
                placeholderSymbol: placeholderSymbol,
                playback: playback,
                isPlaying: isPlaying
            )
        }
    }

    /// Turns list content into CarPlay templates. Video apps may use only the
    /// tab bar, list, grid, alert, action sheet and Now Playing templates.
    @available(iOS 27.0, *)
    enum CarPlayTemplateBuilder {
        typealias SelectionHandler = (CarPlayRowContent.Target, @escaping () -> Void) -> Void

        static var maximumItemCount: Int {
            Int(CPListTemplate.maximumItemCount)
        }

        static var maximumSectionCount: Int {
            Int(CPListTemplate.maximumSectionCount)
        }

        static func makeRootTemplate(tabs: [CPListTemplate]) -> CPTabBarTemplate {
            CPTabBarTemplate(templates: tabs)
        }

        /// An empty tab, filled once its rows have loaded.
        static func makeTab(_ tab: CarPlayTab, onSelect: @escaping SelectionHandler) -> CPListTemplate {
            let template = makeListTemplate(
                CarPlayListContent(title: tab.title, sections: [], emptyState: tab.emptyState),
                onSelect: onSelect
            )
            template.tabTitle = tab.title
            template.tabImage = UIImage(systemName: tab.systemImage)
            return template
        }

        static func makeListTemplate(
            _ content: CarPlayListContent,
            onSelect: @escaping SelectionHandler
        ) -> CPListTemplate {
            let template = CPListTemplate(title: content.title, sections: [])
            update(template, with: content, onSelect: onSelect)
            return template
        }

        static func update(
            _ template: CPListTemplate,
            with content: CarPlayListContent,
            onSelect: @escaping SelectionHandler
        ) {
            template.emptyViewTitleVariants = [content.emptyState.title]
            template.emptyViewSubtitleVariants = [content.emptyState.subtitle]
            template.updateSections(content.sections.map { section in
                CPListSection(items: section.rows.map { makeItem($0, onSelect: onSelect) })
            })
        }

        /// Moves the playing indicator without rebuilding the list.
        static func markPlaying(_ playing: CarPlayLibrary.ItemID?, in template: CPListTemplate) {
            for case let item as CPListItem in template.sections.flatMap(\.items) {
                guard let row = item.userInfo as? CarPlayRowContent else { continue }
                let isPlaying = row.shows(playing)
                if item.isPlaying != isPlaying {
                    item.isPlaying = isPlaying
                }
            }
        }

        static func makeItem(_ row: CarPlayRowContent, onSelect: @escaping SelectionHandler) -> CPListItem {
            let item = CPListItem(
                text: row.text,
                detailText: row.detailText,
                image: UIImage(systemName: row.placeholderSymbol)
            )
            item.userInfo = row
            if let playback = row.playback {
                item.playbackConfiguration = CPPlaybackConfiguration(
                    preferredPresentation: .video,
                    playbackAction: .play,
                    elapsedTime: CMTime(seconds: playback.elapsed, preferredTimescale: 600),
                    duration: CMTime(seconds: playback.duration, preferredTimescale: 600)
                )
                item.isPlaying = row.isPlaying
                item.playingIndicatorLocation = .trailing
            } else {
                item.accessoryType = .disclosureIndicator
            }
            let target = row.target
            item.handler = { _, completion in
                onSelect(target, completion)
            }
            return item
        }
    }
#endif
