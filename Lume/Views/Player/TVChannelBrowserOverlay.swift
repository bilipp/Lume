//
//  TVChannelBrowserOverlay.swift
//  Lume
//
//  The in-player channel browser for live TV on tvOS, raised by a left press
//  on the Siri remote while watching with the controls hidden. Three Liquid
//  Glass columns slide in over the leading edge: the category rail (the same
//  sections the Live TV screen shows — Favorites / Recently Watched / synced
//  categories), the channels of the focused category, and the guide of the
//  focused channel. The playing channel's category and the channel itself are
//  pre-selected; moving focus across categories loads their channels in place,
//  and selecting a channel switches the stream without leaving the player.
//  Channels with an archive (`tvArchive`) are flagged, and their guide lets the
//  viewer pick an already-aired programme to replay via catch-up.
//

#if os(tvOS)

    import SwiftData
    import SwiftUI

    struct TVChannelBrowserOverlay: View {
        /// The live stream currently playing.
        let media: PlayableMedia
        /// Switch playback to the picked channel. The host closes the browser.
        let onSelect: (PlayableMedia) -> Void
        /// Close without switching (Menu press, or re-picking the current channel).
        let onClose: () -> Void

        @Environment(\.modelContext) private var modelContext
        /// Keeps the browser honest about parental restrictions. It reaches here
        /// because the player is a `fullScreenCover` presented from inside
        /// `MainTabView`'s hierarchy, which is where the value is injected.
        /// Without it a child could press left mid-playback and tune straight
        /// into a locked category.
        @Environment(\.contentRestriction) private var restriction
        /// The same sort choices the Live TV browse screen uses, so the browser
        /// mirrors the order the viewer knows from the channel list.
        @AppStorage(SortStorageKey.liveCategories)
        private var categorySortRaw: String = CategorySortOption.playlist.rawValue
        @AppStorage(SortStorageKey.liveContent)
        private var contentSortRaw: String = ContentSortOption.playlist.rawValue
        @AppStorage(LiveTVRailSettings.showsFavoritesKey)
        private var showsFavorites = LiveTVRailSettings.showsFavoritesDefault
        @AppStorage(LiveTVRailSettings.showsRecentlyWatchedKey)
        private var showsRecentlyWatched = LiveTVRailSettings.showsRecentlyWatchedDefault

        @State private var sections: [LiveTVSection] = []
        /// The section whose channels fill the middle column.
        @State private var selectedSectionID: String?
        @State private var channels: [LiveStream] = []
        /// Programme titles airing now, keyed by EPG channel id.
        @State private var nowTitles: [String: String] = [:]
        /// The playing channel's playlist. Categories list from it alone;
        /// Favorites and Recently Watched span `media.surfScope` when set.
        @State private var playlistScope = CatalogScope.empty
        /// The channel whose guide fills the trailing column.
        @State private var guideChannelID: String?
        @State private var guideEntries: [GuideEntry] = []
        /// Debounces category-focus loads so sweeping down the rail doesn't
        /// fetch every category it passes.
        @State private var loadTask: Task<Void, Never>?
        /// Debounces guide loads the same way as the channel column sweeps.
        @State private var guideLoadTask: Task<Void, Never>?

        @FocusState private var focus: FocusTarget?

        /// Doubles as the row identity for `ScrollViewProxy.scrollTo`.
        enum FocusTarget: Hashable {
            case section(String)
            case channel(String)
            case guide(String)
        }

        typealias GuideEntry = TVPlayerContent.GuideEntry

        private static let cornerRadius: CGFloat = 36

        /// The focused channel's model, resolved from the loaded column — the
        /// source of truth for catch-up availability and building playback.
        private var guideStream: LiveStream? {
            channels.first { $0.id == guideChannelID }
        }

        private var currentChannelID: String? {
            if case let .live(id) = media.contentRef { return id }
            return nil
        }

        /// The scope of the section whose channels are listed — handed to the
        /// picked channel so surfing continues inside the column it came from.
        private var selectedScope: LiveChannelScope? {
            sections.first { $0.id == selectedSectionID }?.scope
        }

        var body: some View {
            ZStack(alignment: .leading) {
                scrim

                ScrollViewReader { proxy in
                    HStack(alignment: .top, spacing: 24) {
                        column(title: "Categories", width: 400) { categoryRows }
                        column(title: "Channels", width: 520) { channelRows }
                            // Fresh scroll position whenever another category's
                            // channels replace the list.
                            .id(selectedSectionID)
                        column(title: "Guide", width: 600) { guideRows }
                            // Fresh scroll position whenever another channel's
                            // guide replaces the list.
                            .id(guideChannelID)
                    }
                    .padding(.leading, 72)
                    .padding(.vertical, 48)
                    .onAppear {
                        loadInitialContent()
                        landFocusOnCurrentChannel(proxy)
                    }
                }
            }
            .onChange(of: focus) { _, target in
                switch target {
                case let .section(id) where id != selectedSectionID:
                    scheduleChannelLoad(sectionID: id)
                case let .channel(id):
                    scheduleGuideLoad(channelID: id)
                default:
                    break
                }
            }
            .onDisappear {
                loadTask?.cancel()
                guideLoadTask?.cancel()
            }
        }

        // MARK: - Chrome

        private var scrim: some View {
            LinearGradient(
                stops: [
                    .init(color: .black.opacity(0.8), location: 0),
                    .init(color: .black.opacity(0.55), location: 0.55),
                    .init(color: .clear, location: 1)
                ],
                startPoint: .leading,
                endPoint: .trailing
            )
            .ignoresSafeArea()
            .allowsHitTesting(false)
        }

        /// One scrollable glass column. Each column is its own focus section so
        /// left/right hop between the rails rather than walking row by row.
        private func column(
            title: LocalizedStringKey,
            width: CGFloat,
            @ViewBuilder rows: () -> some View
        ) -> some View {
            VStack(alignment: .leading, spacing: 0) {
                Text(title)
                    .font(.system(size: 29, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 36)
                    .padding(.top, 30)
                    .padding(.bottom, 14)

                ScrollView {
                    LazyVStack(spacing: 6) {
                        rows()
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 4) // room for the focused row's lift
                    .padding(.bottom, 24)
                }
                // tvOS scroll views draw outside their bounds (for focus
                // effects), so a long list ran past the card's bottom and over
                // its title. Clip to the card's rounded bottom corners.
                .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: Self.cornerRadius, bottomTrailingRadius: Self.cornerRadius))
            }
            .frame(width: width)
            .frame(maxHeight: .infinity)
            .glassEffectCompat(.regular, in: RoundedRectangle(cornerRadius: Self.cornerRadius))
            .focusSection()
        }

        // MARK: - Rows

        private var categoryRows: some View {
            ForEach(sections) { section in
                Button {
                    // Select already follows focus; a click just confirms.
                    scheduleChannelLoad(sectionID: section.id)
                } label: {
                    HStack(spacing: 12) {
                        if let icon = section.icon {
                            Image(systemName: icon)
                                .font(.system(size: 20, weight: .semibold))
                        }
                        Text(section.title)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                }
                .buttonStyle(TVBrowserRowStyle(isSelected: section.id == selectedSectionID))
                .focused($focus, equals: .section(section.id))
                .id(FocusTarget.section(section.id))
            }
        }

        @ViewBuilder
        private var channelRows: some View {
            if channels.isEmpty {
                Text("No Channels")
                    .font(.system(size: 24))
                    .foregroundStyle(.white.opacity(0.55))
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 40)
            } else {
                ForEach(channels) { channel in
                    let isCurrent = channel.id == currentChannelID
                    Button {
                        select(channel: channel)
                    } label: {
                        channelLabel(channel, isCurrent: isCurrent)
                    }
                    .buttonStyle(TVBrowserRowStyle(isSelected: isCurrent))
                    .focused($focus, equals: .channel(channel.id))
                    .id(FocusTarget.channel(channel.id))
                }
            }
        }

        private func channelLabel(_ channel: LiveStream, isCurrent: Bool) -> some View {
            HStack(spacing: 16) {
                CachedAsyncImage(url: URL(string: channel.streamIcon ?? ""), maxPixelSize: 120) { phase in
                    switch phase {
                    case let .success(image):
                        image.resizable().aspectRatio(contentMode: .fit).padding(6)
                    default:
                        Image(systemName: "tv")
                            .font(.system(size: 20))
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(width: 84, height: 56)
                .background(.white.opacity(0.08), in: .rect(cornerRadius: 10))

                VStack(alignment: .leading, spacing: 3) {
                    Text(channel.name)
                        .lineLimit(1)
                    if let nowTitle = channel.epgChannelId.flatMap({ nowTitles[$0] }) {
                        Text(nowTitle)
                            .font(.system(size: 20))
                            .opacity(0.6)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 0)

                // Flag channels with an archive so the viewer knows the guide
                // column offers replays before they move into it.
                if PlayableMedia.isCatchupCapable(stream: channel) {
                    TVBrowserRowAccent { CatchupBadge(days: nil) }
                        .font(.system(size: 18, weight: .semibold))
                }

                if isCurrent {
                    Image(systemName: "play.fill")
                        .font(.system(size: 18, weight: .semibold))
                }
            }
        }

        @ViewBuilder
        private var guideRows: some View {
            if guideEntries.isEmpty {
                Text("No Guide")
                    .font(.system(size: 24))
                    .foregroundStyle(.white.opacity(0.55))
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 40)
            } else {
                let now = Date()
                let hasCatchup = guideStream.map { PlayableMedia.isCatchupCapable(stream: $0) } ?? false
                ForEach(guideEntries) { entry in
                    Button {
                        selectGuide(entry)
                    } label: {
                        guideRowLabel(entry, now: now, hasCatchup: hasCatchup)
                    }
                    .buttonStyle(TVBrowserRowStyle(isSelected: entry.isLive(at: now)))
                    .focused($focus, equals: .guide(entry.id))
                    .id(FocusTarget.guide(entry.id))
                }
            }
        }

        private func guideRowLabel(_ entry: GuideEntry, now: Date, hasCatchup: Bool) -> some View {
            let isLive = entry.isLive(at: now)
            let isPast = entry.isPast(at: now)
            // A past programme is replayable only on a catch-up channel; the live
            // one always plays; an upcoming one can't be played yet.
            let playable = isLive || (isPast && hasCatchup)
            return HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(entry.title)
                        .lineLimit(1)
                    HStack(spacing: 8) {
                        Text(entry.start, format: .dateTime.weekday(.abbreviated).hour().minute())
                        if isLive {
                            Text("Live")
                                .foregroundStyle(EPGColors.live)
                        }
                    }
                    .font(.system(size: 19))
                    .opacity(0.65)
                }

                Spacer(minLength: 0)

                if isPast, hasCatchup {
                    TVBrowserRowAccent { Image(systemName: "play.circle") }
                        .font(.system(size: 24, weight: .semibold))
                } else if isLive {
                    Image(systemName: "dot.radiowaves.left.and.right")
                        .font(.system(size: 20, weight: .semibold))
                }
            }
            .opacity(playable ? 1 : 0.5)
        }

        // MARK: - Data

        /// Resolve the playing channel's playlist, build the section rail and
        /// fill the channel column with the current category's channels.
        private func loadInitialContent() {
            guard let stream = TVPlayerContent.liveStream(for: media.contentRef, in: modelContext),
                  let playlist = LiveChannelNavigator.playlist(for: stream, in: modelContext) else { return }
            let prefix = "\(playlist.id.uuidString)-"
            let playlistScope = CatalogScope.isolated(playlist.id)
            self.playlistScope = playlistScope

            let categorySort = CategorySortOption(rawValue: categorySortRaw) ?? .playlist
            // Scoped in SQL. Unscoped this fetched every live category of every
            // playlist — 1,734 rows on the measured store — and threw all but
            // one playlist's away in Swift, from `onAppear`, with the stream
            // already decoding. `starts(with:)` on the unique (and therefore
            // indexed) `id` turns that into a range seek. `visibleCategories`
            // still runs: it is what applies the parental filter, and sharing it
            // with the Live TV rail is what keeps the two from disagreeing about
            // what a category rail contains.
            let descriptor = FetchDescriptor<Category>(
                predicate: #Predicate {
                    $0.typeRaw == "live" && $0.isHidden == false && $0.id.starts(with: prefix)
                }
            )
            let categories = categorySort.sort(
                LiveChannelQuery.visibleCategories(
                    (try? modelContext.fetch(descriptor)) ?? [],
                    catalogScope: playlistScope,
                    restriction: restriction
                )
            )

            // The two virtual collections used to be gated by
            // `!fetchChannels(scope:).isEmpty`, which materialised the entire
            // collection — 1,506 favorited channels on the measured store — to
            // decide whether one rail row should exist, from `onAppear`, with
            // the stream already decoding. `LiveChannelQuery`'s probes answer
            // the same question with a `LIMIT 1` seek, and are the same
            // descriptors the Live TV rail gates on, so the two surfaces can't
            // disagree about which collections a rail offers.
            var rail: [LiveTVSection] = []
            if showsFavorites, hasVisible(LiveChannelQuery.favoritesProbe(catalogScope: listScope(for: .favorites), restriction: restriction)) {
                rail.append(.favorites)
            }
            if showsRecentlyWatched,
               hasVisible(LiveChannelQuery.recentlyWatchedProbe(catalogScope: listScope(for: .recentlyWatched), restriction: restriction))
            {
                rail.append(.recentlyWatched)
            }
            rail.append(contentsOf: categories.map(LiveTVSection.category))
            sections = rail

            // Open on the list playback was launched from, so the browser agrees
            // with what up/down surfs. Without one, pre-select the playing
            // channel's own category rather than a virtual section it may also
            // appear in, so the rail mirrors where the channel actually lives.
            let launchedID = media.channelScope.flatMap { scope in rail.first { $0.scope == scope }?.id }
            let initialID = launchedID ?? rail.first { $0.id == stream.categoryId }?.id ?? rail.first?.id
            selectedSectionID = initialID
            if let initialID, let section = rail.first(where: { $0.id == initialID }) {
                channels = fetchChannels(scope: section.scope)
                nowTitles = TVPlayerContent.nowProgrammeTitles(for: channels, in: modelContext)
            }

            // Fill the guide column with the playing channel up front, so the
            // third column isn't blank before focus first settles on a channel.
            if let currentChannelID, channels.contains(where: { $0.id == currentChannelID }) {
                guideLoadTask?.cancel()
                guideLoadTask = Task { @MainActor in
                    await loadGuide(channelID: currentChannelID)
                }
            }
        }

        /// Runs one of `LiveChannelQuery`'s existence probes. They carry their
        /// own `fetchLimit = 1` and no `sortBy`, so this stops at the first
        /// matching row instead of building a list to ask whether it is empty.
        private func hasVisible(_ probe: FetchDescriptor<LiveStream>) -> Bool {
            !((try? modelContext.fetch(probe)) ?? []).isEmpty
        }

        private func fetchChannels(scope: LiveChannelScope) -> [LiveStream] {
            let sort = ContentSortOption(rawValue: contentSortRaw) ?? .playlist
            let descriptor = LiveChannelQuery.descriptor(for: scope, sort: sort)
            let fetched = (try? modelContext.fetch(descriptor)) ?? []
            return LiveChannelQuery.scoped(fetched, scope: scope, catalogScope: listScope(for: scope), restriction: restriction)
        }

        /// The playlists `scope` lists from — the same ones up/down surfs.
        private func listScope(for scope: LiveChannelScope) -> CatalogScope {
            guard let owner = playlistScope.primaryID else { return playlistScope }
            return LiveChannelNavigator.catalogScope(for: scope, owner: owner, surfScope: media.surfScope)
        }

        /// Swap the channel column to another section's channels. Debounced a
        /// touch so sweeping focus down the rail loads only where it rests, and
        /// deferred off the focus engine's animated context so the list swap
        /// doesn't pick up an implicit move animation.
        private func scheduleChannelLoad(sectionID: String) {
            guard sectionID != selectedSectionID else { return }
            loadTask?.cancel()
            loadTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 150_000_000)
                guard !Task.isCancelled,
                      let section = sections.first(where: { $0.id == sectionID }) else { return }
                selectedSectionID = sectionID
                channels = fetchChannels(scope: section.scope)
                nowTitles = TVPlayerContent.nowProgrammeTitles(for: channels, in: modelContext)
                // The previous channel's guide no longer belongs to this column;
                // clear it until focus lands on a channel in the new category.
                guideChannelID = nil
                guideEntries = []
            }
        }

        /// Swap the trailing column to the focused channel's guide, debounced the
        /// same way as the channel column so sweeping the list doesn't fetch a
        /// guide for every channel it passes.
        private func scheduleGuideLoad(channelID: String) {
            guard channelID != guideChannelID else { return }
            guideLoadTask?.cancel()
            guideLoadTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 150_000_000)
                guard !Task.isCancelled else { return }
                await loadGuide(channelID: channelID)
            }
        }

        /// Fetch the focused channel's guide. Catch-up channels reach back over
        /// their archive window so aired programmes are replayable; others show
        /// only what's on now and next.
        private func loadGuide(channelID: String) async {
            guideChannelID = channelID
            guard let stream = channels.first(where: { $0.id == channelID }) else {
                guideEntries = []
                return
            }
            let archiveDays = PlayableMedia.isCatchupCapable(stream: stream)
                ? PlayableMedia.guideArchiveWindowDays(for: stream)
                : 0
            let channelId = stream.epgChannelId
            let container = modelContext.container
            let entries = await Task.detached(priority: .userInitiated) {
                TVPlayerContent.guideListings(
                    channelId: channelId, archiveDays: archiveDays, container: container
                )
            }.value
            guard !Task.isCancelled else { return }
            guideEntries = entries
        }

        // MARK: - Focus

        /// Scroll both rails to the playing channel's position, then bind focus
        /// to its row. Deferred a tick so the lazy rows exist before focus asks
        /// for them; falls back to the selected category row when the channel
        /// isn't in the list (e.g. it was hidden since playback started).
        private func landFocusOnCurrentChannel(_ proxy: ScrollViewProxy) {
            Task { @MainActor in
                if let selectedSectionID {
                    proxy.scrollTo(FocusTarget.section(selectedSectionID), anchor: .center)
                }
                let channelTarget = currentChannelID.flatMap { id in
                    channels.contains { $0.id == id } ? FocusTarget.channel(id) : nil
                }
                if let channelTarget {
                    proxy.scrollTo(channelTarget, anchor: .center)
                }
                // Let the scroll realise the lazy rows before focusing one.
                try? await Task.sleep(nanoseconds: 60_000_000)
                if let channelTarget {
                    focus = channelTarget
                } else if let selectedSectionID {
                    focus = .section(selectedSectionID)
                }
            }
        }

        // MARK: - Actions

        private func select(channel stream: LiveStream) {
            guard stream.id != currentChannelID else {
                onClose()
                return
            }
            guard let playlist = LiveChannelNavigator.playlist(for: stream, in: modelContext),
                  let target = PlayableMedia.from(
                      stream: stream, playlist: playlist, scope: selectedScope, surfScope: media.surfScope
                  ) else { return }
            onSelect(target)
        }

        /// Act on a guide entry: a past programme starts catch-up playback (when
        /// the channel has an archive), the live one plays the channel, and an
        /// upcoming one isn't playable yet.
        private func selectGuide(_ entry: GuideEntry) {
            guard let stream = guideStream,
                  let playlist = LiveChannelNavigator.playlist(for: stream, in: modelContext) else { return }
            let now = Date()
            if entry.isLive(at: now) {
                select(channel: stream)
            } else if entry.isPast(at: now) {
                guard let target = PlayableMedia.catchup(
                    stream: stream,
                    playlist: playlist,
                    programTitle: entry.title,
                    start: entry.start,
                    end: entry.end
                ) else { return }
                onSelect(target)
            }
        }
    }

    // MARK: - Row style

    /// Tints the archive glyphs a browser row carries. `TVBrowserRowStyle`'s
    /// focused row is a solid-white fill with black content, which would
    /// swallow blue-on-white — the same rule `EPGChannelCell` applies to its
    /// catch-up glyph on the guide's focused hub row.
    private struct TVBrowserRowAccent<Content: View>: View {
        @ViewBuilder var content: Content
        @Environment(\.isFocused) private var isFocused

        var body: some View {
            content.foregroundStyle(isFocused ? .black : .blue)
        }
    }

    /// A full-width list row for the browser columns: white glass highlight
    /// under focus (black content), a faint persistent fill for the selected
    /// category / playing channel, clear otherwise. The scale stays subtle so
    /// the lift survives the column's clipping.
    private struct TVBrowserRowStyle: ButtonStyle {
        var isSelected: Bool

        func makeBody(configuration: Configuration) -> some View {
            StyleBody(configuration: configuration, isSelected: isSelected)
        }

        struct StyleBody: View {
            let configuration: ButtonStyleConfiguration
            let isSelected: Bool
            @Environment(\.isFocused) private var isFocused

            var body: some View {
                configuration.label
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(isFocused ? .black : .white)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(fill, in: .rect(cornerRadius: 14))
                    .scaleEffect(configuration.isPressed ? 0.99 : (isFocused ? 1.02 : 1.0))
                    .animation(.easeOut(duration: 0.16), value: isFocused)
            }

            private var fill: AnyShapeStyle {
                if isFocused { return AnyShapeStyle(.white) }
                if isSelected { return AnyShapeStyle(.white.opacity(0.16)) }
                return AnyShapeStyle(.clear)
            }
        }
    }

#endif
