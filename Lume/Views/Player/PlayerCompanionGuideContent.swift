//
//  PlayerCompanionGuideContent.swift
//  Lume
//
//  The data behind the portrait player's mini guide: the channels the player
//  zaps through, in zapping order, and their programmes over a bounded window.
//  Resolved off the main actor into plain values once per stream, while the
//  engine is opening it.
//

import Foundation
import SwiftData

/// One row of the mini guide, snapshotted so the grid never touches a managed
/// `LiveStream` while it renders.
nonisolated struct PlayerCompanionGuideChannel: Identifiable, Equatable {
    let id: String
    let name: String
    let logoURL: URL?
    let epgChannelId: String?
    /// `PlayableMedia.isCatchupCapable`, the one shared capability rule.
    let catchupCapable: Bool
    /// `PlayableMedia.guideArchiveWindowDays`; meaningful only when
    /// `catchupCapable`.
    let archiveDays: Int
}

nonisolated extension PlayerCompanionGuideChannel {
    init(_ stream: LiveStream) {
        self.init(
            id: stream.id,
            name: stream.name,
            logoURL: stream.streamIcon.flatMap(URL.init(string:)),
            epgChannelId: stream.epgChannelId,
            catchupCapable: PlayableMedia.isCatchupCapable(stream: stream),
            archiveDays: PlayableMedia.guideArchiveWindowDays(for: stream)
        )
    }
}

/// The mini guide's channels and programmes.
nonisolated struct PlayerCompanionGuideContent: Equatable {
    /// The zapping list, in zapping order.
    let channels: [PlayerCompanionGuideChannel]
    let playingChannelID: String?
    /// The span every row's programmes fall in: as far back as the deepest
    /// row may reach, to `PlayerCompanionGuideLoader.hoursAhead` past now.
    let windowStart: Date
    let windowEnd: Date
    /// Each channel's programmes by `PlayerCompanionGuideChannel.id`, sorted by
    /// start and trimmed to that channel's own reach into the past.
    let listings: [String: [EPGWindowListing]]

    static func empty(now: Date) -> PlayerCompanionGuideContent {
        PlayerCompanionGuideContent(channels: [], playingChannelID: nil, windowStart: now, windowEnd: now, listings: [:])
    }

    var hasGuideData: Bool {
        listings.values.contains { !$0.isEmpty }
    }
}

nonisolated enum PlayerCompanionGuideLoader {
    /// Rows the mini guide holds at most. Its rows are realized lazily, but
    /// their programmes are fetched up front, and the guide-table fetch scales
    /// with the channel count.
    static let channelLimit = 200

    static let hoursAhead = 12

    /// The columns a mini guide row is built from, plus the ones
    /// `isCatchupCapable` and `guideArchiveWindowDays` read.
    private static let channelProperties: [PartialKeyPath<LiveStream>] = [
        \.id, \.name, \.streamIcon, \.epgChannelId,
        \.tvArchive, \.tvArchiveDuration, \.catchupTypeRaw, \.directURL
    ]

    /// `content(for:…)` on a context of its own, off the main actor.
    @concurrent
    static func load(
        for media: PlayableMedia,
        sort: ContentSortOption,
        restriction: ContentRestriction,
        historyHours: Int = LiveTVGuideSettings.historyHours(),
        now: Date = Date(),
        container: ModelContainer
    ) async -> PlayerCompanionGuideContent {
        content(
            for: media, sort: sort, restriction: restriction,
            historyHours: historyHours, now: now, container: container
        )
    }

    /// The zapping list around `media` — `LiveChannelNavigator.surfWindow`,
    /// the list next/previous channel walks — and its programmes from
    /// `historyHours` back (no further than each channel's archive reaches;
    /// not at all for a channel without one) to `hoursAhead` ahead.
    static func content( // swiftlint:disable:this function_parameter_count
        for media: PlayableMedia,
        sort: ContentSortOption,
        restriction: ContentRestriction,
        historyHours: Int,
        now: Date,
        container: ModelContainer
    ) -> PlayerCompanionGuideContent {
        let context = ModelContext(container)
        guard let window = LiveChannelNavigator.surfWindow(
            for: media, limit: channelLimit, sort: sort, restriction: restriction,
            properties: channelProperties, in: context
        ) else { return .empty(now: now) }

        let channels = window.channels.map(PlayerCompanionGuideChannel.init)
        let reaches = channels.map { reach(for: $0, historyHours: historyHours) }
        let windowStart = now.addingTimeInterval(-(reaches.max() ?? 0))
        let windowEnd = now.addingTimeInterval(TimeInterval(hoursAhead) * 3600)

        // Each guide channel is fetched from as far back as the deepest row on
        // it reaches, so a channel without an archive fetches nothing past.
        var reachByEPGID: [String: TimeInterval] = [:]
        for (channel, reach) in zip(channels, reaches) {
            guard let epgID = channel.epgChannelId, !epgID.isEmpty else { continue }
            reachByEPGID[epgID] = max(reachByEPGID[epgID] ?? 0, reach)
        }
        var byEPGChannel: [String: [EPGWindowListing]] = [:]
        for (reach, group) in Dictionary(grouping: reachByEPGID.keys, by: { reachByEPGID[$0] ?? 0 }) {
            byEPGChannel.merge(EPGGuideLoader.load(
                container: container, channelIds: group,
                windowStart: now.addingTimeInterval(-reach), windowEnd: windowEnd
            )) { first, _ in first }
        }

        var listings: [String: [EPGWindowListing]] = [:]
        for (channel, reach) in zip(channels, reaches) {
            guard let epgID = channel.epgChannelId, let programmes = byEPGChannel[epgID] else { continue }
            let earliest = now.addingTimeInterval(-reach)
            listings[channel.id] = programmes.filter { $0.end > earliest }
        }

        return PlayerCompanionGuideContent(
            channels: channels,
            playingChannelID: channels[window.playingIndex].id,
            windowStart: windowStart,
            windowEnd: windowEnd,
            listings: listings
        )
    }

    /// How far into the past `channel`'s row reaches, in seconds: the guide's
    /// history setting, cut short by the channel's archive, since an aired
    /// programme the channel cannot replay is nothing the pane can act on.
    static func reach(for channel: PlayerCompanionGuideChannel, historyHours: Int) -> TimeInterval {
        guard channel.catchupCapable else { return 0 }
        return TimeInterval(min(historyHours, channel.archiveDays * 24)) * 3600
    }
}
