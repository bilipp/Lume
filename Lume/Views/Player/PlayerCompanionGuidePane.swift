//
//  PlayerCompanionGuidePane.swift
//  Lume
//
//  The portrait player's mini guide: the channels the player zaps through as
//  rows, time as columns. Loaded off the main actor once per channel list
//  and refreshed on a slow timer while the scene is active; never a `@Query`.
//

import Foundation

/// One mini guide row: the channel snapshot and its programmes tiled across
/// the grid's timeline.
nonisolated struct PlayerCompanionGuideRow: Identifiable, Equatable {
    let channel: PlayerCompanionGuideChannel
    let cells: [EPGProgramCell]

    var id: String {
        channel.id
    }
}

nonisolated extension PlayerCompanionGuideChannel {
    /// A finished programme the channel's archive still reaches, the same
    /// rule as `EPGProgramStrip.canReplay`.
    func canReplay(_ cell: EPGProgramCell, now: Date) -> Bool {
        !cell.isGap && cell.isPast(at: now) && EPGChannelRow.isReplayable(
            start: cell.start, now: now,
            catchupCapable: catchupCapable, archiveDays: archiveDays
        )
    }
}

/// What tapping a mini guide tile does.
nonisolated enum PlayerCompanionGuideTap: Equatable {
    /// Zap to the channel, live.
    case watchLive
    /// Replay the finished programme from the channel's archive.
    case watchCatchup
    /// Open the programme's detail sheet (with Record on a paired server).
    case showDetails
    case ignore

    /// `isPlayingLive`: the player is on this channel's live stream already,
    /// so its airing tile has nothing to zap to and shows the details.
    static func route(
        for cell: EPGProgramCell,
        on channel: PlayerCompanionGuideChannel,
        isPlayingLive: Bool,
        now: Date
    ) -> PlayerCompanionGuideTap {
        if cell.isPast(at: now) {
            if channel.canReplay(cell, now: now) { return .watchCatchup }
            return cell.isGap ? .ignore : .showDetails
        }
        let isAiring = cell.start <= now
        if isAiring, !isPlayingLive { return .watchLive }
        return cell.isGap ? .ignore : .showDetails
    }
}

/// What the mini guide grid renders, built off the main actor from
/// `PlayerCompanionGuideContent`.
nonisolated struct PlayerCompanionGuideGridModel: Equatable {
    let rows: [PlayerCompanionGuideRow]
    let timeline: EPGTimeline
    var playingIndex: Int?
    let hasGuideData: Bool

    /// The timeline runs from the half hour at or before the content's window
    /// start to its end, so the ruler's labels sit on whole half hours.
    /// Nil when the grid would draw the same as `previous`, whose playing
    /// row is the pane's to set.
    @concurrent
    static func build(
        from content: PlayerCompanionGuideContent,
        now: Date,
        pointsPerMinute: CGFloat,
        replacing previous: PlayerCompanionGuideGridModel?
    ) async -> PlayerCompanionGuideGridModel? {
        let model = make(from: content, now: now, pointsPerMinute: pointsPerMinute)
        guard let previous else { return model }
        let unchanged = model.hasGuideData == previous.hasGuideData
            && model.timeline == previous.timeline
            && model.rows == previous.rows
        return unchanged ? nil : model
    }

    func playingIndex(of channelID: String?) -> Int? {
        channelID.flatMap { id in rows.firstIndex { $0.id == id } }
    }

    static func make(
        from content: PlayerCompanionGuideContent,
        now: Date,
        pointsPerMinute: CGFloat
    ) -> PlayerCompanionGuideGridModel {
        let timeline = EPGTimeline.live(
            now: now,
            pointsPerMinute: pointsPerMinute,
            hoursBehind: max(0, now.timeIntervalSince(content.windowStart)) / 3600,
            hoursAhead: Double(PlayerCompanionGuideLoader.hoursAhead)
        )
        let rows = content.channels.map { channel in
            PlayerCompanionGuideRow(
                channel: channel,
                cells: EPGGridBuilder.cells(for: content.listings[channel.id] ?? [], timeline: timeline)
            )
        }
        return PlayerCompanionGuideGridModel(
            rows: rows,
            timeline: timeline,
            playingIndex: content.playingChannelID.flatMap { id in rows.firstIndex { $0.id == id } },
            hasGuideData: content.hasGuideData
        )
    }
}

#if os(iOS)
    import SwiftData
    import SwiftUI

    /// The portrait companion pane for live TV and catch-up. Stream changes go
    /// through `onSelect`, which the host routes to `switchMedia(to:)`.
    struct PlayerCompanionGuidePane: View {
        let media: PlayableMedia
        let onSelect: (PlayableMedia) -> Void

        @Environment(\.modelContext) private var modelContext
        @Environment(\.contentRestriction) private var contentRestriction
        @Environment(\.scenePhase) private var scenePhase
        /// The sort next/previous channel walks in; see `FullScreenPlayerView`.
        @AppStorage(SortStorageKey.liveContent)
        private var liveContentSortRaw: String = ContentSortOption.playlist.rawValue

        @State private var loaded: LoadedGrid?
        @State private var lastLoad: Date?
        /// The playing channel, read by the refresh loop, which outlives zaps
        /// inside the loaded list.
        @State private var playingChannelID: String?
        @State private var details: Details?

        private static let refreshInterval: Duration = .seconds(300)
        @Environment(\.horizontalSizeClass) private var horizontalSizeClass

        /// The phone's full guide sizing in a regular-width window. The zoom
        /// stays the compact one: each load builds the grid model with it.
        private var metrics: EPGMetrics {
            guard horizontalSizeClass == .regular else { return .compact }
            var metrics = EPGMetrics.current
            metrics.pointsPerMinute = EPGMetrics.compact.pointsPerMinute
            return metrics
        }

        var body: some View {
            Group {
                if let model = loaded?.model {
                    if model.hasGuideData, !model.rows.isEmpty {
                        PlayerCompanionGuideGrid(
                            model: model, metrics: metrics,
                            onSelectProgramme: selectProgramme, onSelectChannel: selectChannel
                        )
                    } else {
                        ContentUnavailableView("No Guide", systemImage: "calendar")
                    }
                } else {
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .task(id: LoadKey(list: listKey, isActive: scenePhase == .active)) {
                guard scenePhase == .active else { return }
                await loadAndRefresh(listKey)
            }
            .onChange(of: media.id, initial: true) {
                notePlayingChannel()
            }
            .sheet(item: $details) { details in
                EPGProgramDetailView(
                    stream: details.stream,
                    cell: details.cell,
                    now: details.now,
                    onPlay: { watchLive(details.stream) },
                    onPlayCatchup: { watchCatchup(details.stream, details.cell) }
                )
                .recordActionFlow(toastPlacement: .sheet)
            }
        }

        /// The channel list a grid was loaded for. A zap to a channel already
        /// in the grid keeps the list, and its anchor, and only moves the
        /// playing row.
        private struct ListKey: Equatable {
            let anchorID: String
            let channelScope: LiveChannelScope?
            let surfScope: LiveSurfScope?
            let sortRaw: String
            let restriction: ContentRestriction

            func isSameList(as other: ListKey) -> Bool {
                channelScope == other.channelScope && surfScope == other.surfScope
                    && sortRaw == other.sortRaw && restriction == other.restriction
            }
        }

        private struct LoadKey: Equatable {
            let list: ListKey
            let isActive: Bool
        }

        private struct LoadedGrid {
            let list: ListKey
            /// The stream the list was loaded around.
            let anchor: PlayableMedia
            var model: PlayerCompanionGuideGridModel
        }

        private var listKey: ListKey {
            let current = ListKey(
                anchorID: media.id,
                channelScope: media.channelScope,
                surfScope: media.surfScope,
                sortRaw: liveContentSortRaw,
                restriction: contentRestriction
            )
            guard let loaded, loaded.list.isSameList(as: current),
                  loaded.model.playingIndex(of: Self.channelID(of: media)) != nil else { return current }
            return loaded.list
        }

        private static func channelID(of media: PlayableMedia) -> String? {
            guard case let .live(id) = media.historyRef else { return nil }
            return id
        }

        private func notePlayingChannel() {
            let id = Self.channelID(of: media)
            playingChannelID = id
            guard let model = loaded?.model, let index = model.playingIndex(of: id),
                  index != model.playingIndex else { return }
            loaded?.model.playingIndex = index
        }

        /// A programme sheet's subject, with the moment it opened so the sheet
        /// doesn't re-read the clock on every render.
        private struct Details: Identifiable {
            let id: String
            let stream: LiveStream
            let cell: EPGProgramCell
            let now: Date
        }

        private func selectProgramme(_ channel: PlayerCompanionGuideChannel, _ cell: EPGProgramCell) {
            let now = Date()
            let isPlayingLive = media.isLive && media.contentRef == .live(channel.id)
            let route = PlayerCompanionGuideTap.route(for: cell, on: channel, isPlayingLive: isPlayingLive, now: now)
            guard route != .ignore, let stream = PlayerContentLookup.liveStream(channel.id, in: modelContext) else { return }
            if route == .watchLive {
                watchLive(stream)
            } else if route == .showDetails || !watchCatchup(stream, cell) {
                details = Details(id: cell.id, stream: stream, cell: cell, now: now)
            }
        }

        /// The channel live. The playing live channel is a no-op: `switchMedia`
        /// ignores a stream that is already on.
        private func selectChannel(_ channel: PlayerCompanionGuideChannel) {
            guard let stream = PlayerContentLookup.liveStream(channel.id, in: modelContext) else { return }
            watchLive(stream)
        }

        /// The channel live, keeping the list the player zaps through.
        private func watchLive(_ stream: LiveStream) {
            guard let playlist = LiveChannelNavigator.playlist(for: stream, in: modelContext),
                  let target = PlayableMedia.from(
                      stream: stream, playlist: playlist, scope: media.channelScope, surfScope: media.surfScope
                  ) else { return }
            onSelect(target)
        }

        /// False when the channel's source can't build a replay URL after all.
        @discardableResult
        private func watchCatchup(_ stream: LiveStream, _ cell: EPGProgramCell) -> Bool {
            guard let playlist = LiveChannelNavigator.playlist(for: stream, in: modelContext),
                  let target = PlayableMedia.catchup(
                      stream: stream, playlist: playlist, programTitle: cell.title, start: cell.start, end: cell.end
                  ) else { return false }
            onSelect(target)
            return true
        }

        /// Reloads every `refreshInterval` while the scene is active; a
        /// restart on the same list waits out what is left of the interval.
        private func loadAndRefresh(_ list: ListKey) async {
            let anchor = loaded.flatMap { $0.list == list ? $0.anchor : nil } ?? media
            if let lastLoad, loaded?.list == list {
                let remaining = Self.refreshInterval - .seconds(Date().timeIntervalSince(lastLoad))
                if remaining > .zero {
                    try? await Task.sleep(for: remaining)
                }
            }
            let container = modelContext.container
            let sort = ContentSortOption(rawValue: list.sortRaw) ?? .playlist
            let pointsPerMinute = metrics.pointsPerMinute
            while !Task.isCancelled {
                let now = Date()
                let content = await PlayerCompanionGuideLoader.load(
                    for: anchor, sort: sort, restriction: list.restriction, now: now, container: container
                )
                let previous = loaded.flatMap { $0.list == list ? $0.model : nil }
                let built = await PlayerCompanionGuideGridModel.build(
                    from: content, now: now, pointsPerMinute: pointsPerMinute, replacing: previous
                )
                guard !Task.isCancelled else { return }
                if var model = built {
                    model.playingIndex = model.playingIndex(of: playingChannelID)
                    loaded = LoadedGrid(list: list, anchor: anchor, model: model)
                }
                lastLoad = now
                try? await Task.sleep(for: Self.refreshInterval)
            }
        }
    }
#endif
