#if os(iOS)
    import CarPlay
    import Observation
    import OSLog
    import SwiftData

    /// Which row a playing stream marks. A channel is marked in every list
    /// that shows it, so the scope only matters for surfing.
    @available(iOS 27.0, *)
    nonisolated extension CarPlayLibrary.ItemID {
        init?(playing media: PlayableMedia) {
            switch media.historyRef {
            case let .live(id): self = .live(id, scope: media.channelScope ?? .favorites)
            case let .movie(id): self = .movie(id)
            case let .episode(id): self = .episode(id)
            case .recording: return nil
            }
        }
    }

    /// The CarPlay templates for one connection: the four tabs, a category's
    /// channels, Now Playing and the alerts, kept in step with the library
    /// and the car player.
    @available(iOS 27.0, *)
    @MainActor
    final class CarPlayInterface: NSObject, CPTabBarTemplateDelegate, CPInterfaceControllerDelegate {
        private let interfaceController: CPInterfaceController
        private let environment = CarPlayEnvironment.shared
        private(set) var playback: CarPlayPlaybackController?
        private var tabs: [CarPlayTab: CPListTemplate] = [:]
        private var pushedCategory: (id: String, title: String, template: CPListTemplate)?
        private var isOpeningCategory = false
        /// What each list shows, with no row marked playing, so a reload that
        /// finds the same rows leaves the list and its scroll position alone.
        private var contents: [ObjectIdentifier: CarPlayListContent] = [:]
        private var loads: [ObjectIdentifier: Task<Void, Never>] = [:]
        private var artwork: [ObjectIdentifier: Task<Void, Never>] = [:]
        private var playing: CarPlayLibrary.ItemID?
        private var playingMedia: (id: String, isLive: Bool)?
        private var storedPlaylistID: String
        private var recentChannelIDs: [String]
        private var observers: [NSObjectProtocol] = []
        private var saveRefresh: Task<Void, Never>?
        /// The check of the row tapped last; an earlier one must not start after it.
        private var tapped: Task<Void, Never>?
        private var isActive = true

        init(interfaceController: CPInterfaceController) {
            self.interfaceController = interfaceController
            storedPlaylistID = Self.storedPlaylistID()
            recentChannelIDs = LiveChannelHistory.recentChannelIds()
            super.init()
        }

        func connect() {
            let templates = CarPlayTab.allCases.map { tab in
                let template = CarPlayTemplateBuilder.makeTab(tab, onSelect: selectionHandler)
                tabs[tab] = template
                return template
            }
            let root = CarPlayTemplateBuilder.makeRootTemplate(tabs: templates)
            root.delegate = self
            interfaceController.delegate = self
            interfaceController.setRootTemplate(root, animated: false, completion: nil)
            makePlaybackIfReady()
            observeEnvironment()
            observeStores()
            refresh(CarPlayTab.allCases)
        }

        /// The car is gone: nothing may touch its templates any more.
        func invalidate() {
            isActive = false
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
            saveRefresh?.cancel()
            tapped?.cancel()
            interfaceController.delegate = nil
            loads.values.forEach { $0.cancel() }
            artwork.values.forEach { $0.cancel() }
            loads = [:]
            artwork = [:]
            playback?.onFailure = nil
            playback = nil
        }

        // MARK: CPTabBarTemplateDelegate

        nonisolated func tabBarTemplate(_: CPTabBarTemplate, didSelect selectedTemplate: CPTemplate) {
            MainActor.assumeIsolated {
                guard let tab = tabs.first(where: { $0.value === selectedTemplate })?.key else { return }
                refresh([tab])
            }
        }

        // MARK: CPInterfaceControllerDelegate

        /// A list coming back, say after two hours under Now Playing, shows
        /// what is on now.
        nonisolated func templateWillAppear(_ template: CPTemplate, animated _: Bool) {
            MainActor.assumeIsolated {
                guard template !== CPNowPlayingTemplate.shared, !(template is CPAlertTemplate) else { return }
                refreshVisible()
            }
        }

        // MARK: Lists

        private var viewer: CarPlayLibrary.Viewer {
            CarPlayLibrary.Viewer(
                storedPlaylistID: storedPlaylistID,
                isChildProfile: environment.isChildProfile,
                isPremium: environment.isPremium
            )
        }

        private func refresh(_ tabsToLoad: [CarPlayTab]) {
            guard isActive, let container = environment.container else { return }
            let viewer = viewer
            let recents = recentChannelIDs
            for tab in tabsToLoad {
                guard let template = tabs[tab] else { continue }
                load(into: template) {
                    await Self.content(for: tab, container: container, viewer: viewer, recents: recents)
                }
            }
        }

        private static func content(
            for tab: CarPlayTab,
            container: ModelContainer,
            viewer: CarPlayLibrary.Viewer,
            recents: [String]
        ) async -> CarPlayListContent {
            let maximumItemCount = CarPlayTemplateBuilder.maximumItemCount
            let maximumSectionCount = CarPlayTemplateBuilder.maximumSectionCount
            let limit = CarPlayListContentBuilder.rowLimit(maximumItemCount: maximumItemCount, tab: tab)
            let rows: [CarPlayLibrary.Row]
            switch tab {
            case .categories:
                let categories = await CarPlayLibrary.categories(container: container, viewer: viewer, limit: limit)
                return CarPlayListContentBuilder.categories(
                    categories, maximumItemCount: maximumItemCount, maximumSectionCount: maximumSectionCount
                )
            case .favorites:
                rows = await CarPlayLibrary.favorites(container: container, viewer: viewer, limit: limit)
            case .recent:
                rows = await CarPlayLibrary.recents(
                    container: container, viewer: viewer, recentChannelIDs: recents, limit: limit
                )
            case .continueWatching:
                rows = await CarPlayLibrary.continueWatching(container: container, viewer: viewer, limit: limit)
            }
            return CarPlayListContentBuilder.content(
                for: tab, rows: rows, playing: nil,
                maximumItemCount: maximumItemCount, maximumSectionCount: maximumSectionCount
            )
        }

        private func refreshPushedCategory() {
            guard let pushed = pushedCategory else { return }
            guard interfaceController.templates.contains(where: { $0 === pushed.template }) else {
                forget(pushed.template)
                pushedCategory = nil
                return
            }
            let (id, title) = (pushed.id, pushed.title)
            load(into: pushed.template) { [weak self] in
                await self?.categoryContent(id: id, title: title)
            }
        }

        private func categoryContent(id: String, title: String) async -> CarPlayListContent? {
            guard let container = environment.container else { return nil }
            let viewer = viewer
            let maximumItemCount = CarPlayTemplateBuilder.maximumItemCount
            let maximumSectionCount = CarPlayTemplateBuilder.maximumSectionCount
            let rows = await CarPlayLibrary.channels(
                inCategory: id,
                container: container,
                viewer: viewer,
                limit: CarPlayListContentBuilder.rowLimit(maximumItemCount: maximumItemCount)
            )
            return CarPlayListContentBuilder.channels(
                inCategoryTitled: title, rows: rows, playing: nil,
                maximumItemCount: maximumItemCount, maximumSectionCount: maximumSectionCount
            )
        }

        /// Replaces a list's earlier load; only the newest one lands.
        private func load(into template: CPListTemplate, _ content: @escaping () async -> CarPlayListContent?) {
            let key = ObjectIdentifier(template)
            loads[key]?.cancel()
            loads[key] = Task { [weak self, weak template] in
                let loaded = await content()
                guard !Task.isCancelled, let loaded, let self, let template, isActive else { return }
                apply(loaded, to: template)
            }
        }

        private func apply(_ content: CarPlayListContent, to template: CPListTemplate) {
            let key = ObjectIdentifier(template)
            if contents[key] != content {
                contents[key] = content
                CarPlayTemplateBuilder.update(template, with: content, onSelect: selectionHandler)
                loadArtwork(in: template)
            }
            CarPlayTemplateBuilder.markPlaying(playing, in: template)
        }

        private func forget(_ template: CPListTemplate) {
            let key = ObjectIdentifier(template)
            loads.removeValue(forKey: key)?.cancel()
            artwork.removeValue(forKey: key)?.cancel()
            contents[key] = nil
        }

        /// Logos and posters at the car's list size; a row whose image fails
        /// keeps its symbol.
        private static let maximumArtworkLoads = 6

        private func loadArtwork(in template: CPListTemplate) {
            let key = ObjectIdentifier(template)
            artwork[key]?.cancel()
            let imageSize = CPListItem.maximumImageSize
            let pixelSize = max(imageSize.width, imageSize.height)
                * max(interfaceController.carTraitCollection.displayScale, 1)
            var pending: [(item: CPListItem, url: URL)] = []
            for case let item as CPListItem in template.sections.flatMap(\.items) {
                guard let url = (item.userInfo as? CarPlayRowContent)?.artworkURL else { continue }
                if let cached = ImagePipeline.cachedImage(for: url, maxPixelSize: pixelSize) {
                    item.setImage(cached)
                } else {
                    pending.append((item, url))
                }
            }
            guard !pending.isEmpty else { return }
            let urls = pending.map(\.url)
            let items = pending.map(\.item)
            artwork[key] = Task {
                await withTaskGroup(of: (Int, UIImage?).self) { group in
                    // In list order, a few at a time, so the rows on screen come
                    // first and a long list doesn't crowd a stream starting.
                    var next = 0
                    func addNext() {
                        guard next < urls.count else { return }
                        let index = next
                        let url = urls[index]
                        next += 1
                        group.addTask {
                            await (index, try? ImagePipeline.shared.image(for: url, maxPixelSize: pixelSize))
                        }
                    }
                    for _ in 0 ..< Self.maximumArtworkLoads {
                        addNext()
                    }
                    for await (index, image) in group {
                        guard !Task.isCancelled else { return }
                        if let image { items[index].setImage(image) }
                        addNext()
                    }
                }
            }
        }

        // MARK: Selection

        private var selectionHandler: CarPlayTemplateBuilder.SelectionHandler {
            { [weak self] target, completion in
                self?.select(target, completion: completion) ?? completion()
            }
        }

        private func select(_ target: CarPlayRowContent.Target, completion: @escaping () -> Void) {
            switch target {
            case let .category(id, title):
                openCategory(id: id, title: title, completion: completion)
            case let .play(id):
                play(id)
                completion()
            }
        }

        private func openCategory(id: String, title: String, completion: @escaping () -> Void) {
            guard !isOpeningCategory else {
                completion()
                return
            }
            isOpeningCategory = true
            let onSelect = selectionHandler
            Task {
                defer { isOpeningCategory = false }
                guard let content = await categoryContent(id: id, title: title), isActive else {
                    completion()
                    return
                }
                if let previous = pushedCategory?.template {
                    forget(previous)
                }
                let template = CarPlayTemplateBuilder.makeListTemplate(content, onSelect: onSelect)
                contents[ObjectIdentifier(template)] = content
                pushedCategory = (id, title, template)
                CarPlayTemplateBuilder.markPlaying(playing, in: template)
                loadArtwork(in: template)
                interfaceController.pushTemplate(template, animated: true) { _, _ in completion() }
            }
        }

        /// Resolves the row again, every visibility rule included, then plays
        /// it and shows Now Playing.
        private func play(_ id: CarPlayLibrary.ItemID) {
            guard let container = environment.container else {
                playUnavailable()
                return
            }
            let viewer = viewer
            tapped?.cancel()
            tapped = Task { [weak self] in
                let media = await CarPlayLibrary.playableMedia(for: id, container: container, viewer: viewer)
                guard !Task.isCancelled, let self, isActive else { return }
                guard let media else {
                    playUnavailable()
                    return
                }
                guard let playback = makePlaybackIfReady() else { return }
                showNowPlaying()
                await playback.play(media)
            }
        }

        private func playUnavailable() {
            Logger.carPlay.info("A tapped car row is no longer available")
            showAlert(Self.unavailableMessage)
            refresh(CarPlayTab.allCases)
            refreshPushedCategory()
        }

        private func showNowPlaying() {
            let nowPlaying = CPNowPlayingTemplate.shared
            guard !interfaceController.templates.contains(where: { $0 === nowPlaying }) else { return }
            interfaceController.pushTemplate(nowPlaying, animated: true, completion: nil)
        }

        private func playbackFailed() {
            guard isActive else { return }
            if interfaceController.topTemplate === CPNowPlayingTemplate.shared {
                interfaceController.popTemplate(animated: true, completion: nil)
            }
            showAlert(Self.playbackFailedMessage)
        }

        private func showAlert(_ message: String) {
            let alert = CPAlertTemplate(
                titleVariants: [message],
                actions: [
                    CPAlertAction(
                        title: String(localized: "OK", comment: "Dismisses an alert (app and CarPlay)."),
                        style: .cancel
                    ) { [weak self] _ in
                        self?.interfaceController.dismissTemplate(animated: true, completion: nil)
                    }
                ]
            )
            if interfaceController.presentedTemplate != nil {
                interfaceController.dismissTemplate(animated: false) { [weak self] _, _ in
                    self?.interfaceController.presentTemplate(alert, animated: true, completion: nil)
                }
            } else {
                interfaceController.presentTemplate(alert, animated: true, completion: nil)
            }
        }

        private static var unavailableMessage: String {
            String(
                localized: "This is no longer available.",
                comment: "CarPlay: alert when a tapped channel, movie or episode is gone or hidden."
            )
        }

        private static var playbackFailedMessage: String {
            String(
                localized: "This can't be played right now.",
                comment: "CarPlay: alert when no player could start the stream."
            )
        }

        // MARK: Playback

        /// The car's player, once the catalog is there to resolve streams.
        @discardableResult
        private func makePlaybackIfReady() -> CarPlayPlaybackController? {
            if let playback { return playback }
            guard isActive, let container = environment.container else { return nil }
            let environment = environment
            let playback = CarPlayPlaybackController(container: container) { environment.isChildProfile }
            playback.onFailure = { [weak self] in self?.playbackFailed() }
            PlaybackOwnershipCoordinator.shared.setCarStop { [weak playback] in playback?.stop() }
            self.playback = playback
            observePlayback()
            return playback
        }

        private func observePlayback() {
            guard isActive, let playback else { return }
            let current = withObservationTracking {
                Self.playingItem(playback)
            } onChange: { [weak self] in
                Task { @MainActor [weak self] in self?.observePlayback() }
            }
            playingChanged(to: current, media: playback.media)
        }

        private static func playingItem(_ playback: CarPlayPlaybackController) -> CarPlayLibrary.ItemID? {
            switch playback.phase {
            case .starting, .playing, .paused: playback.media.flatMap(CarPlayLibrary.ItemID.init(playing:))
            case .idle, .failed: nil
            }
        }

        private func playingChanged(to item: CarPlayLibrary.ItemID?, media: PlayableMedia?) {
            if item != playing {
                playing = item
                let templates = Array(tabs.values) + [pushedCategory?.template].compactMap(\.self)
                templates.forEach { CarPlayTemplateBuilder.markPlaying(item, in: $0) }
            }
            let current = media.map { (id: $0.id, isLive: $0.isLive) }
            if current?.id != playingMedia?.id {
                let kinds = [playingMedia?.isLive, current?.isLive].compactMap(\.self)
                playingMedia = current
                recentChannelIDs = LiveChannelHistory.recentChannelIds()
                refresh((kinds.contains(true) ? [.recent] : []) + (kinds.contains(false) ? [.continueWatching] : []))
            }
        }
    }

    @available(iOS 27.0, *)
    @MainActor
    extension CarPlayInterface {
        // MARK: Changes

        /// A cold launch from the car can connect before the profile has
        /// loaded; a profile switch or the plan changes what may be shown.
        private func observeEnvironment() {
            guard isActive else { return }
            let environment = environment
            withObservationTracking {
                _ = environment.container
                _ = environment.isChildProfile
                _ = environment.isPremium
            } onChange: { [weak self] in
                Task { @MainActor [weak self] in self?.environmentChanged() }
            }
        }

        private func environmentChanged() {
            guard isActive else { return }
            makePlaybackIfReady()
            recentChannelIDs = LiveChannelHistory.recentChannelIds()
            refresh(CarPlayTab.allCases)
            refreshPushedCategory()
            observeEnvironment()
        }

        /// The playlist selection and recents live in `UserDefaults`;
        /// favourites, progress and the catalog arrive as saves of the listed
        /// models (guide saves don't refresh). Saves come in bursts during a
        /// sync, so they refresh only what is on screen, at most every two
        /// seconds.
        private func observeStores() {
            let center = NotificationCenter.default
            observers.append(center.addObserver(
                forName: UserDefaults.didChangeNotification, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.defaultsChanged() }
            })
            observers.append(center.addObserver(
                forName: ModelContext.didSave, object: nil, queue: .main
            ) { [weak self] notification in
                guard Self.touchesLists(notification) else { return }
                MainActor.assumeIsolated { self?.scheduleSaveRefresh() }
            })
        }

        private func defaultsChanged() {
            guard isActive else { return }
            let playlistID = Self.storedPlaylistID()
            if playlistID != storedPlaylistID {
                storedPlaylistID = playlistID
                recentChannelIDs = LiveChannelHistory.recentChannelIds()
                // The pushed category list closes only while it is on top: under
                // Now Playing it stays, and its reload shows it empty.
                if let pushed = pushedCategory?.template, pushed === interfaceController.topTemplate {
                    interfaceController.popToRootTemplate(animated: false, completion: nil)
                    forget(pushed)
                    pushedCategory = nil
                }
                refresh(CarPlayTab.allCases)
                refreshPushedCategory()
                return
            }
            let recents = LiveChannelHistory.recentChannelIds()
            if recents != recentChannelIDs {
                recentChannelIDs = recents
                refresh([.recent])
            }
        }

        private nonisolated static let listEntities: Set<String> = [
            Schema.entityName(for: LiveStream.self),
            Schema.entityName(for: Movie.self),
            Schema.entityName(for: Episode.self),
            Schema.entityName(for: Series.self),
            Schema.entityName(for: Category.self),
            Schema.entityName(for: Playlist.self)
        ]

        nonisolated static func touchesLists(_ notification: Notification) -> Bool {
            let keys: [ModelContext.NotificationKey] = [.insertedIdentifiers, .updatedIdentifiers, .deletedIdentifiers]
            return keys.contains { key in
                (notification.userInfo?[key.rawValue] as? [PersistentIdentifier])?
                    .contains { listEntities.contains($0.entityName) } == true
            }
        }

        private func scheduleSaveRefresh() {
            guard isActive, saveRefresh == nil else { return }
            saveRefresh = Task { [weak self] in
                try? await Task.sleep(for: .seconds(2))
                guard let self else { return }
                saveRefresh = nil
                guard !Task.isCancelled else { return }
                refreshVisible()
            }
        }

        private func refreshVisible() {
            refreshPushedCategory()
            guard let root = interfaceController.rootTemplate as? CPTabBarTemplate,
                  let selected = tabs.first(where: { $0.value === root.selectedTemplate })?.key
            else {
                refresh(CarPlayTab.allCases)
                return
            }
            refresh([selected])
        }

        private static func storedPlaylistID() -> String {
            UserDefaults.standard.string(forKey: PlaylistSelectionStore.key) ?? ""
        }
    }
#endif
