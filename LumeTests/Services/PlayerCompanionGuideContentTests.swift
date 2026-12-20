//
//  PlayerCompanionGuideContentTests.swift
//  LumeTests
//
//  The portrait player's mini guide data: the zapping list it shows, the cap
//  around the playing channel, the programme window and the parental filter.
//

import Foundation
@testable import Lume
import SwiftData
import Testing

struct PlayerCompanionGuideContentTests {
    private struct ChannelSpec {
        var num: Int
        var name: String
        var category = "cat-news"
        var isFavorite = false
        var archiveDays = 0
    }

    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func makeWorld(_ specs: [ChannelSpec]) throws -> (ModelContainer, ModelContext, Playlist) {
        let container = try makeTestContainer()
        let context = ModelContext(container)
        let playlist = Playlist(
            name: "Test", serverURL: "http://example.com:8080", username: "user", password: "pass"
        )
        context.insert(playlist)
        for spec in specs {
            let stream = LiveStream(
                id: streamID(spec.num, playlist),
                streamId: spec.num,
                name: spec.name,
                epgChannelId: "epg-\(spec.num)",
                tvArchive: spec.archiveDays > 0 ? 1 : 0,
                tvArchiveDuration: spec.archiveDays,
                num: spec.num,
                categoryId: spec.category
            )
            stream.isFavorite = spec.isFavorite
            context.insert(stream)
        }
        try context.save()
        return (container, context, playlist)
    }

    private func streamID(_ num: Int, _ playlist: Playlist) -> String {
        "\(playlist.id.uuidString)-live-\(num)"
    }

    private func media(
        _ num: Int, _ playlist: Playlist, scope: LiveChannelScope? = nil, in context: ModelContext
    ) throws -> PlayableMedia {
        let id = streamID(num, playlist)
        var descriptor = FetchDescriptor<LiveStream>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        let stream = try #require(try context.fetch(descriptor).first)
        return try #require(PlayableMedia.from(stream: stream, playlist: playlist, scope: scope))
    }

    private func load(
        _ media: PlayableMedia,
        restriction: ContentRestriction = ContentRestriction(),
        historyHours: Int = 12,
        container: ModelContainer
    ) -> PlayerCompanionGuideContent {
        PlayerCompanionGuideLoader.content(
            for: media, sort: .playlist, restriction: restriction,
            historyHours: historyHours, now: now, container: container
        )
    }

    // MARK: - Zapping list

    @Test func `channels follow the zapping list's order`() throws {
        // Inserted out of order: the list is the navigator's, not the store's.
        let specs = [3, 1, 4, 2].map { ChannelSpec(num: $0, name: "Channel \($0)") }
        let (container, context, playlist) = try makeWorld(specs)
        let playing = try media(2, playlist, in: context)

        let content = load(playing, container: container)

        #expect(content.channels.map(\.id) == [1, 2, 3, 4].map { streamID($0, playlist) })
        #expect(content.playingChannelID == streamID(2, playlist))

        let next = LiveChannelNavigator.adjacentMedia(
            for: playing, offset: 1, sort: .playlist, restriction: ContentRestriction(), in: context
        )
        #expect(next?.contentRef == .live(content.channels[2].id))
    }

    @Test(arguments: [(150, 50, 100), (5, 0, 5), (295, 100, 195)])
    func `a long list is capped around the playing channel`(playingNum: Int, firstNum: Int, index: Int) throws {
        let specs = (0 ..< 300).map { ChannelSpec(num: $0, name: "Channel \($0)") }
        let (container, context, playlist) = try makeWorld(specs)

        let content = try load(media(playingNum, playlist, in: context), container: container)

        #expect(content.channels.count == PlayerCompanionGuideLoader.channelLimit)
        #expect(content.channels.first?.id == streamID(firstNum, playlist))
        #expect(content.channels[index].id == streamID(playingNum, playlist))
        #expect(content.playingChannelID == streamID(playingNum, playlist))
    }

    @Test func `restricted channels are left out`() throws {
        let specs = [
            ChannelSpec(num: 1, name: "Morning News", category: "cat-news", isFavorite: true),
            ChannelSpec(num: 2, name: "Late Thriller", category: "cat-film", isFavorite: true),
            ChannelSpec(num: 3, name: "Evening News", category: "cat-news", isFavorite: true)
        ]
        let (container, context, playlist) = try makeWorld(specs)
        let child = ContentRestriction(isActive: true, restrictedCategoryIDs: ["cat-film"])

        let content = try load(
            media(1, playlist, scope: .favorites, in: context), restriction: child, container: container
        )

        #expect(content.channels.map(\.id) == [1, 3].map { streamID($0, playlist) })
    }

    @Test func `a channel outside the catalog loads nothing`() throws {
        let (container, _, playlist) = try makeWorld([ChannelSpec(num: 1, name: "Channel 1")])
        let stray = try PlayableMedia(
            id: "stray",
            url: #require(URL(string: "http://example.com/stray.ts")),
            title: "Stray",
            subtitle: nil,
            posterURL: nil,
            kind: .live,
            startTime: 0,
            contentRef: .live(streamID(9, playlist))
        )

        #expect(load(stray, container: container).channels.isEmpty)
    }

    // MARK: - Programme window

    private func insertListing(
        _ id: String, channel num: Int, from start: TimeInterval, hours: Double, in context: ModelContext
    ) {
        context.insert(EPGListing(
            id: id,
            channelId: "epg-\(num)",
            title: "Programme \(id)",
            listingDescription: "",
            start: now.addingTimeInterval(start * 3600),
            end: now.addingTimeInterval((start + hours) * 3600)
        ))
    }

    @Test func `programmes stay inside each channel's window`() throws {
        let specs = [
            ChannelSpec(num: 1, name: "Archive One", archiveDays: 1),
            ChannelSpec(num: 2, name: "Plain Two")
        ]
        let (container, context, playlist) = try makeWorld(specs)
        // Archive channel: one too old for the 12 h history, one inside it,
        // the current one, one inside the 12 h horizon and one past it.
        insertListing("a-old", channel: 1, from: -20, hours: 1, in: context)
        insertListing("a-past", channel: 1, from: -6, hours: 1, in: context)
        insertListing("a-now", channel: 1, from: -0.5, hours: 1, in: context)
        insertListing("a-soon", channel: 1, from: 11, hours: 1, in: context)
        insertListing("a-late", channel: 1, from: 13, hours: 1, in: context)
        // No archive: nothing that has already ended.
        insertListing("p-past", channel: 2, from: -6, hours: 1, in: context)
        insertListing("p-now", channel: 2, from: -0.5, hours: 1, in: context)
        try context.save()

        let content = try load(media(2, playlist, in: context), container: container)

        #expect(content.listings[streamID(1, playlist)]?.map(\.id) == ["a-past", "a-now", "a-soon"])
        #expect(content.listings[streamID(2, playlist)]?.map(\.id) == ["p-now"])
        #expect(content.windowStart == now.addingTimeInterval(-12 * 3600))
        #expect(content.windowEnd == now.addingTimeInterval(12 * 3600))
    }

    @Test func `the archive cuts the history setting short`() throws {
        let (container, context, playlist) = try makeWorld([
            ChannelSpec(num: 1, name: "Archive One", archiveDays: 1)
        ])
        insertListing("two-days", channel: 1, from: -40, hours: 1, in: context)
        insertListing("yesterday", channel: 1, from: -20, hours: 1, in: context)
        try context.save()

        let content = try load(media(1, playlist, in: context), historyHours: 72, container: container)

        #expect(content.listings[streamID(1, playlist)]?.map(\.id) == ["yesterday"])
        #expect(content.windowStart == now.addingTimeInterval(-24 * 3600))
    }
}
