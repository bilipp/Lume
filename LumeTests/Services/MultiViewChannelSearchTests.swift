//
//  MultiViewChannelSearchTests.swift
//  LumeTests
//
//  The Multi-View channel picker's search runs the main search's exact
//  passes and never its typo passes. On an on-disk store: in-memory stores
//  evaluate predicates without generating SQL.
//

import Foundation
@testable import Lume
import SwiftData
import Testing

@MainActor
struct MultiViewChannelSearchTests {
    private let playlist = UUID()
    private let other = UUID()

    private func insertChannels(_ names: [String], playlist: UUID, in context: ModelContext) throws {
        for (index, name) in names.enumerated() {
            context.insert(LiveStream(id: "\(playlist.uuidString)-live-\(index)", streamId: index, name: name))
        }
        try context.save()
    }

    private func names(
        _ term: String, scope: CatalogScope, vocabulary: SearchVocabulary? = nil, in context: ModelContext
    ) -> [String] {
        MultiViewChannelSearch.hits(container: context.container, term: term, catalogScope: scope, vocabulary: vocabulary)
            .compactMap { (context.model(for: $0) as? LiveStream)?.name }
            .sorted()
    }

    private func vocabulary(_ names: [String]) -> SearchVocabulary {
        SearchVocabulary.build(
            names: names, rowCounts: .init(movies: 0, series: 0, liveStreams: names.count), builtAt: .now
        )
    }

    @Test func `words match in any order and ignore punctuation`() throws {
        try OnDiskCatalogStore.withContext { context in
            try insertChannels(["Dr. House TV", "House Music", "Dr Wren Channel"], playlist: playlist, in: context)
            #expect(names("house dr", scope: .isolated(playlist), in: context) == ["Dr. House TV"])
            #expect(names("Dr House", scope: .isolated(playlist), in: context) == ["Dr. House TV"])
        }
    }

    @Test func `a typo finds nothing even with a word list`() throws {
        try OnDiskCatalogStore.withContext { context in
            let channels = ["Dr. House TV", "Amélie Cinema"]
            try insertChannels(channels, playlist: playlist, in: context)
            #expect(names("dr hosue", scope: .isolated(playlist), vocabulary: vocabulary(channels), in: context).isEmpty)
            #expect(names("amelie", scope: .isolated(playlist), in: context) == ["Amélie Cinema"])
        }
    }

    @Test func `special letters match through the word list`() throws {
        try OnDiskCatalogStore.withContext { context in
            let channels = ["Søren Sports", "Grey’s Classics"]
            try insertChannels(channels, playlist: playlist, in: context)
            let list = vocabulary(channels)
            #expect(names("soren", scope: .isolated(playlist), vocabulary: list, in: context) == ["Søren Sports"])
            #expect(names("greys", scope: .isolated(playlist), vocabulary: list, in: context) == ["Grey’s Classics"])
            #expect(names("soren", scope: .isolated(playlist), in: context).isEmpty)
        }
    }

    @Test func `scope and hidden channels still apply`() throws {
        try OnDiskCatalogStore.withContext { context in
            try insertChannels(["House One"], playlist: playlist, in: context)
            try insertChannels(["House Two"], playlist: other, in: context)
            let hidden = LiveStream(id: "\(playlist.uuidString)-live-9", streamId: 9, name: "House Hidden")
            hidden.isHidden = true
            context.insert(hidden)
            try context.save()

            #expect(names("house", scope: .isolated(playlist), in: context) == ["House One"])
            let combined = CatalogScope.combined([
                (id: playlist, tabs: [.liveTV]), (id: other, tabs: [.liveTV])
            ])
            #expect(names("house", scope: combined, in: context) == ["House One", "House Two"])
        }
    }

    @Test func `a punctuation-only query searches the raw text`() throws {
        try OnDiskCatalogStore.withContext { context in
            try insertChannels(["News + Weather", "Sports"], playlist: playlist, in: context)
            #expect(names("+", scope: .isolated(playlist), in: context) == ["News + Weather"])
        }
    }

    @Test func `more than four words are all checked`() throws {
        try OnDiskCatalogStore.withContext { context in
            try insertChannels(
                ["Alpha Bravo Charlie Delta Echo", "Alpha Bravo Charlie Delta Foxtrot"], playlist: playlist, in: context
            )
            #expect(
                names("alpha bravo charlie delta echo", scope: .isolated(playlist), in: context)
                    == ["Alpha Bravo Charlie Delta Echo"]
            )
        }
    }
}
