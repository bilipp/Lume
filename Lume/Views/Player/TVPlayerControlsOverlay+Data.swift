//
//  TVPlayerControlsOverlay+Data.swift
//  Lume
//
//  Content resolution and derived display data for `TVPlayerControlsOverlay`.
//  Split out from the view file to keep each under the SwiftLint file-length
//  threshold; the overlay's state is `internal` (not `private`) so this
//  same-module extension can read it.
//

#if os(tvOS)

    import Foundation
    import SwiftData
    import SwiftUI

    extension TVPlayerControlsOverlay {
        var isSeries: Bool {
            if case .episode = media.contentRef { true } else { false }
        }

        func resolveContent() {
            // A stream swap invalidates any in-flight scrub.
            isScrubbing = false
            scrubResetTask?.cancel()
            scrubResetTask = nil
            if focus == .jumpToLive { Task { @MainActor in focus = .transport } }
            episode = nil
            seasonEpisodes = []
            episodeNav = .none
            movie = nil
            liveStream = nil
            epgNow = nil
            epgNext = nil
            seriesPlaylist = nil
            recentChannels = []
            recentNowTitles = [:]

            switch media.contentRef {
            case .episode:
                guard let resolved = TVPlayerContent.episode(for: media.contentRef, in: modelContext) else { return }
                episode = resolved
                seasonEpisodes = TVPlayerContent.seasonEpisodes(for: resolved)
                seriesPlaylist = TVPlayerContent.playlist(for: resolved.series, in: modelContext)
                episodeNav = PlayerItemNavigation.episodeNeighbours(for: media.contentRef, in: modelContext)
            case .movie:
                movie = TVPlayerContent.movie(for: media.contentRef, in: modelContext)
            case .live:
                guard let stream = TVPlayerContent.liveStream(for: media.contentRef, in: modelContext) else { return }
                liveStream = stream
                let listings = TVPlayerContent.epgListings(channelId: stream.epgChannelId, in: modelContext)
                let now = Date()
                epgNow = listings.first { $0.start <= now && now < $0.end }
                epgNext = listings.first { $0.start > now }
                recentChannels = TVPlayerContent.recentChannels(in: modelContext, restriction: restriction)
                recentNowTitles = TVPlayerContent.nowProgrammeTitles(for: recentChannels, in: modelContext)
            case .recording:
                break
            }
        }

        /// Resolves the owning playlist off the main actor, once per stream.
        /// The player's other SwiftData reads run on the view context; this one
        /// must not, because it runs while the stream is starting. The tvOS
        /// caption names no category, and resolves its own
        /// EPG, so only the playlist is fetched here.
        func resolveStreamInfo() async {
            streamInfoPlaylistName = nil
            streamInfoPlaylistName = await PlayerStreamInfo.playlistNameDetached(
                for: media.contentRef,
                container: modelContext.container
            )
        }

        // MARK: Captions

        /// The shared, platform-neutral caption derivation, so the tvOS chrome
        /// and the iOS / macOS / visionOS caption can never drift. tvOS resolves
        /// its own `EPGListing`s, so they are mapped into the snapshot's value
        /// form here.
        var infoSnapshot: PlayerInfoSnapshot {
            PlayerInfoSnapshot(
                media: media,
                details: StreamInfoDetails(
                    playlistName: streamInfoPlaylistName,
                    epg: ChannelEPG(
                        current: epgNow.map(EPGSlot.init),
                        next: epgNext.map(EPGSlot.init)
                    )
                ),
                videoInfo: coordinator.videoInfo,
                engine: Engine.engineKind,
                detailLevel: PlayerSettings.StreamInfo.detailLevel
            )
        }

        /// tvOS keeps its own layout: the programme line above the title, and
        /// the technical chips right-aligned beside it (`StreamInfoChipRow`).
        var topCaption: String? {
            infoSnapshot.programmeCaption
        }

        // MARK: Live window

        /// The rewind window's state while the live session has one. Reads
        /// only `hasWindow`, never the ticking `window`: that is the leaves'.
        var activeTimeshift: LiveTimeshiftState? {
            guard media.isLive, let state = coordinator.timeshiftWindow, state.hasWindow else { return nil }
            return state
        }

        /// The window is only read here, in an action, so the overlay body
        /// never observes it.
        private var liveWindow: LiveTimeshiftWindow? {
            activeTimeshift?.window
        }

        func jumpToLive() {
            coordinator.seekToLive()
            if !coordinator.isPlaying { onTogglePlay() }
            Task { @MainActor in focus = .transport }
            onResetHideTimer()
        }

        /// A reload dropped the window: nothing behind live is left to scrub
        /// to, and the bar and Jump to Live button are gone.
        func timeshiftWindowDidEnd() {
            if isScrubbing {
                scrubResetTask?.cancel()
                scrubResetTask = nil
                withAnimation(.easeOut(duration: 0.15)) { isScrubbing = false }
                onPanelOpenChange(false)
                if wasPlayingBeforeScrub, !coordinator.isPlaying { onTogglePlay() }
            }
            if focus == .scrubber || focus == .jumpToLive {
                Task { @MainActor in focus = .transport }
            }
        }

        // MARK: Scrubbing

        /// Select toggles scrub mode: the first press enters (and pauses), the
        /// second commits the seek.
        func toggleScrub() {
            if isScrubbing { commitScrub() } else { beginScrub() }
        }

        /// Enter scrub mode: remember the play state, pause, and seed the
        /// target at the current position. Treated like an open panel so the
        /// controls stay up and the Menu button routes back here to cancel.
        func beginScrub() {
            let window = liveWindow
            guard !media.isLive || window != nil else { return }
            wasPlayingBeforeScrub = coordinator.isPlaying
            if coordinator.isPlaying { onTogglePlay() }
            if let window {
                scrubTarget = window.position
            } else {
                scrubTarget = clock.current.isFinite ? clock.current : 0
            }
            scrubStepLevel = 0
            scrubLastDirection = nil
            onPanelOpenChange(true)
            withAnimation(.easeOut(duration: 0.15)) { isScrubbing = true }
        }

        /// How far a scrub can reach: the engine's duration, or a growing
        /// recording's timeline while the engine reports none.
        private var scrubDuration: TimeInterval {
            clock.displayDuration(growing: media.recordingTimeline)
        }

        /// Commit the seek and leave scrub mode, resuming playback if it had
        /// been playing when scrubbing began.
        func commitScrub() {
            if media.isLive {
                if let window = liveWindow {
                    coordinator.seek(to: window.clamp(seek: scrubTarget))
                }
                finishScrub(resume: wasPlayingBeforeScrub)
                return
            }
            let target = min(max(scrubTarget, 0), max(scrubDuration, 0))
            coordinator.seek(to: target)
            clock.current = target
            finishScrub(resume: wasPlayingBeforeScrub)
        }

        /// Abort the scrub (Menu press) without seeking, restoring the prior
        /// play state.
        func cancelScrub() {
            finishScrub(resume: wasPlayingBeforeScrub)
        }

        private func finishScrub(resume: Bool) {
            scrubResetTask?.cancel()
            scrubResetTask = nil
            withAnimation(.easeOut(duration: 0.15)) { isScrubbing = false }
            onPanelOpenChange(false)
            if resume, !coordinator.isPlaying { onTogglePlay() }
            focus = .scrubber
            onResetHideTimer()
        }

        /// Step the scrub target on a left/right press. The step grows with
        /// sustained input in one direction and decays after a brief pause.
        func moveScrub(_ direction: MoveCommandDirection) {
            if media.isLive {
                moveLiveScrub(direction)
                return
            }
            let duration = scrubDuration
            guard isScrubbing, duration > 0 else { return }
            let sign: Double
            switch direction {
            case .left: sign = -1
            case .right: sign = 1
            default: return
            }
            if direction != scrubLastDirection { scrubStepLevel = 0 }
            scrubLastDirection = direction
            scrubStepLevel = min(scrubStepLevel + 1, 40)
            // A single tap nudges ~30s; a held d-pad ramps to ~20 min/press, so
            // even a long movie crosses in a second or two of sustained input.
            let step = 30.0 * Double(scrubStepLevel)
            scrubTarget = min(max(scrubTarget + sign * step, 0), duration)
            onResetHideTimer()

            scrubResetTask?.cancel()
            scrubResetTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 450_000_000)
                guard !Task.isCancelled else { return }
                scrubStepLevel = 0
                scrubLastDirection = nil
            }
        }

        /// On a live window every press steps by the stored skip interval,
        /// inside the window as it stands now.
        private func moveLiveScrub(_ direction: MoveCommandDirection) {
            guard isScrubbing, let window = liveWindow else { return }
            let step = PlayerSkipInterval.stored().timeInterval
            switch direction {
            case .left: scrubTarget = window.clamp(seek: scrubTarget - step)
            case .right: scrubTarget = window.clamp(seek: scrubTarget + step)
            default: return
            }
            onResetHideTimer()
        }

        // MARK: Actions

        func select(episode chosen: Episode) {
            guard let playlist = seriesPlaylist,
                  let newMedia = PlayableMedia.from(episode: chosen, playlist: playlist) else { return }
            select(media: newMedia)
        }

        /// Play the episode on `step`'s side. Goes through the host's shared
        /// swapper — the same path the on-screen buttons take on the other
        /// platforms — so an explicit next press marks the episode it leaves
        /// behind watched, debounces and announces itself.
        func stepItem(_ step: PlayerMediaSwapper.Step) {
            mediaSwapper.step(
                step,
                in: episodeNav,
                onCompleteCurrentItem: { onCompleteCurrentItem?() },
                select: { select(media: $0) }
            )
        }

        func select(media newMedia: PlayableMedia) {
            withAnimation(.easeInOut(duration: 0.2)) { openTab = nil }
            onPanelOpenChange(false)
            focus = .transport
            onSelectMedia(newMedia)
        }

        func select(channel stream: LiveStream) {
            guard let playlist = LiveChannelNavigator.playlist(for: stream, in: modelContext),
                  let newMedia = PlayableMedia.from(
                      stream: stream, playlist: playlist, scope: media.channelScope, surfScope: media.surfScope
                  ) else { return }
            withAnimation(.easeInOut(duration: 0.2)) { openTab = nil }
            onPanelOpenChange(false)
            focus = .transport
            onSelectMedia(newMedia)
        }

        func toggle(tab kind: TabKind) {
            withAnimation(.easeInOut(duration: 0.22)) {
                openTab = (openTab == kind) ? nil : kind
            }
            switch openTab {
            case .episodes:
                onPanelOpenChange(true)
                focus = .episode(episode?.id ?? seasonEpisodes.first?.id ?? "")
            case .recent:
                onPanelOpenChange(true)
                focus = .channel(liveStream?.id ?? recentChannels.first?.id ?? "")
            case .info:
                onPanelOpenChange(true)
                focus = infoPrimaryAction != nil ? .infoPrimary : .panelClose
            case nil:
                onPanelOpenChange(false)
                focus = .tab(tabKinds.firstIndex(of: kind) ?? 0)
            }
        }

        func closePanel() {
            let previous = openTab
            withAnimation(.easeInOut(duration: 0.22)) { openTab = nil }
            onPanelOpenChange(false)
            if let previous, let index = tabKinds.firstIndex(of: previous) {
                focus = .tab(index)
            } else {
                focus = .transport
            }
        }

        // MARK: Info panel data

        var infoTitle: String {
            if media.isLive { return epgNow?.title ?? media.title }
            if isSeries { return episodeHeading ?? media.title }
            return media.title
        }

        private var episodeHeading: String? {
            guard let episode else { return nil }
            let base = episode.title.isEmpty ? String(localized: "Episode \(episode.episodeNum)") : episode.title
            return "S\(episode.seasonNum) E\(episode.episodeNum) · \(base)"
        }

        var infoSubtitle: String? {
            (media.isLive || isSeries) ? media.title : nil
        }

        var infoSynopsis: String? {
            if media.isLive { return epgNow?.listingDescription }
            if isSeries { return episode?.plot }
            return movie?.plot
        }

        var infoMetaLine: String? {
            if media.isLive {
                guard let epgNow else { return nil }
                var line = "\(clock(epgNow.start)) – \(clock(epgNow.end))"
                if let epgNext { line += "   ·   " + String(localized: "Next: \(epgNext.title)") }
                return line
            }
            if isSeries {
                let parts = [
                    DetailFormat.date(from: episode?.airDate),
                    DetailFormat.duration(episode?.durationSecs)
                ].compactMap(\.self)
                return parts.isEmpty ? nil : parts.joined(separator: "  ·  ")
            }
            let parts = [
                shortGenre(movie?.genre),
                DetailFormat.year(from: movie?.releaseDate),
                DetailFormat.duration(movie?.durationSecs)
            ].compactMap(\.self)
            return parts.isEmpty ? nil : parts.joined(separator: "  ·  ")
        }

        var infoBadges: [String] {
            var badges: [String] = []
            if let rating = contentRatingBadge, !rating.isEmpty { badges.append(rating) }
            badges.append(contentsOf: infoSnapshot.infoBadges)
            return badges
        }

        private var contentRatingBadge: String? {
            isSeries ? episode?.series?.contentRating : movie?.contentRating
        }

        var infoPrimaryAction: TVPlayerInfoAction? {
            guard !media.isLive else { return nil }
            return TVPlayerInfoAction(title: "Restart", systemImage: "gobackward") {
                coordinator.seek(to: 0)
                clock.current = 0
                closePanel()
                onResetHideTimer()
            }
        }

        /// Icon-only heart in the track menus' glass circle; needs no tracks.
        var favoriteButton: some View {
            Button(action: toggleFavorite) {
                Image(systemName: isFavorite ? "heart.fill" : "heart")
                    .symbolReplaceTransition(value: isFavorite)
            }
            .buttonStyle(TVPlayerCircleButtonStyle())
            .focused($focus, equals: .favorite)
            .accessibilityLabel(isFavorite ? "In Favorites" : "Favorite")
        }

        /// Drives the heart control in the trailing track-menu group (see
        /// `favoriteButton`). Reads the resolved `@Observable` model so
        /// toggling re-renders the glyph.
        var isFavorite: Bool {
            if isSeries { return episode?.series?.isFavorite ?? false }
            if media.isLive { return liveStream?.isFavorite ?? false }
            return movie?.isFavorite ?? false
        }

        func toggleFavorite() {
            if isSeries, let series = episode?.series {
                MediaFavorites.toggle(series, in: modelContext)
            } else if media.isLive, let liveStream {
                LiveChannelFavorites.toggle(liveStream, in: modelContext)
            } else if let movie {
                MediaFavorites.toggle(movie, in: modelContext)
            }
            onResetHideTimer()
        }

        // MARK: Formatting

        private func shortGenre(_ genre: String?) -> String? {
            guard let genre, !genre.isEmpty else { return nil }
            return genre.split(separator: ",").prefix(2)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .joined(separator: ", ")
        }

        private func clock(_ date: Date) -> String {
            date.formatted(date: .omitted, time: .shortened)
        }
    }

#endif
