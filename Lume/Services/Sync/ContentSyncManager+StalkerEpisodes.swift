//
//  ContentSyncManager+StalkerEpisodes.swift
//  Lume
//
//  A Stalker series' episodes, fetched when its detail screen opens.
//

import Foundation

extension ContentSyncManager {
    /// Fetches a Stalker series' episodes on demand (the series detail screen
    /// calls this through `fetchEpisodes`). Portals that don't expose episodes
    /// this way yield an empty list, leaving the series browsable with no
    /// episodes rather than failing.
    func fetchStalkerEpisodes(seriesId: Int, seriesElementId: String, playlist: Playlist) async throws -> [ParsedEpisode] {
        let client = StalkerClient(configuration: StalkerClient.Configuration(playlist: playlist))
        let isVODSeries = seriesElementId.hasPrefix(StalkerVODSeries.idPrefix(playlistId: playlist.id))
        let items = try await client.getAllOrderedItems(
            type: isVODSeries ? "vod" : "series",
            categoryId: "*",
            movieId: String(seriesId),
            maxItems: 2000
        ).items
        return Self.stalkerEpisodes(from: items, seriesElementId: seriesElementId)
    }

    /// Season rows give their own season number and one episode per entry of
    /// `series`. Other rows are a flat list, grouped under season 1 in the
    /// provider's order. The `cmd` goes into `directSource` for `create_link`
    /// at playback time, with the episode number when several episodes share it.
    static func stalkerEpisodes(from items: [StalkerVODItem], seriesElementId: String) -> [ParsedEpisode] {
        var result: [ParsedEpisode] = []
        for (index, item) in items.enumerated() {
            guard let cmd = item.cmd else { continue }
            let isNumbered = !item.seriesNumbers.isEmpty
            if item.isSeason, !isNumbered { continue }
            for episodeNum in isNumbered ? item.seriesNumbers : [index + 1] {
                let episodeKey = "\(item.id ?? "\(index)")-\(episodeNum)"
                let source = isNumbered
                    ? StalkerLink.placeholder(type: .vod, cmd: cmd, series: episodeNum)?.absoluteString
                    : cmd
                result.append(ParsedEpisode(
                    id: "\(seriesElementId)-episode-\(episodeKey)",
                    episodeId: episodeKey,
                    title: item.isSeason ? "" : item.name ?? "",
                    containerExtension: "mpegts",
                    seasonNum: item.isSeason ? item.seasonNumber ?? index + 1 : 1,
                    episodeNum: episodeNum,
                    added: nil,
                    directSource: source,
                    durationSecs: nil,
                    movieImage: item.screenshot,
                    rating: nil,
                    airDate: item.year,
                    plot: item.isSeason ? nil : item.description
                ))
            }
        }
        return result
    }
}
