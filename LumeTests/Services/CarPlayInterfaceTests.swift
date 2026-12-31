#if os(iOS)
    import Foundation
    @testable import Lume
    import os
    import SwiftData
    import Testing

    @Suite("CarPlay interface")
    struct CarPlayInterfaceTests {
        private static func media(
            _ ref: PlayableMedia.ContentRef,
            kind: PlayableMedia.Kind,
            scope: LiveChannelScope? = nil
        ) -> PlayableMedia {
            PlayableMedia(
                id: "example",
                url: URL(string: "http://example.invalid/stream")!,
                title: "Fictional Title",
                subtitle: nil,
                posterURL: nil,
                kind: kind,
                startTime: 0,
                contentRef: ref,
                channelScope: scope
            )
        }

        @Test
        @available(iOS 27.0, *)
        func `a playing channel keeps the list it was picked from`() {
            let item = CarPlayLibrary.ItemID(playing: Self.media(.live("7"), kind: .live, scope: .category("news")))
            #expect(item == .live("7", scope: .category("news")))
        }

        @Test
        @available(iOS 27.0, *)
        func `a playing channel marks the same channel in every list`() throws {
            let item = try #require(CarPlayLibrary.ItemID(playing: Self.media(.live("7"), kind: .live)))
            let row = CarPlayListContentBuilder.playableRow(
                CarPlayLibrary.Row(
                    id: .live("7", scope: .recentlyWatched),
                    title: "Example Channel",
                    subtitle: nil,
                    artworkURL: nil,
                    position: nil,
                    duration: nil
                ),
                playing: item
            )
            #expect(row.isPlaying)
        }

        @Test
        @available(iOS 27.0, *)
        func `movies and episodes map to their rows, recordings to none`() {
            #expect(CarPlayLibrary.ItemID(playing: Self.media(.movie("m1"), kind: .vod)) == .movie("m1"))
            #expect(CarPlayLibrary.ItemID(playing: Self.media(.episode("e1"), kind: .vod)) == .episode("e1"))
            #expect(CarPlayLibrary.ItemID(playing: Self.media(.recording("r1"), kind: .vod)) == nil)
        }

        /// Reads the real `didSave` payload, whose shape the filter relies on.
        @Test
        @available(iOS 27.0, *)
        func `a playlist save refreshes the lists, a guide save doesn't`() throws {
            let container = try ModelContainer(
                for: Playlist.self, EPGListing.self,
                configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
            )
            let context = ModelContext(container)
            context.autosaveEnabled = false
            let results = OSAllocatedUnfairLock(initialState: [Bool]())
            let observer = NotificationCenter.default.addObserver(
                forName: ModelContext.didSave, object: context, queue: nil
            ) { notification in
                let touches = CarPlayInterface.touchesLists(notification)
                results.withLock { $0.append(touches) }
            }
            defer { NotificationCenter.default.removeObserver(observer) }

            let playlist = Playlist(name: "Example", serverURL: "http://example.invalid", username: "", password: "")
            context.insert(playlist)
            try context.save()
            context.insert(EPGListing(
                id: "g1", channelId: "example", title: "Fictional Programme", listingDescription: "",
                start: .now, end: .now.addingTimeInterval(1800)
            ))
            try context.save()
            playlist.name = "Renamed"
            try context.save()

            #expect(results.withLock { $0 } == [true, false, true])
        }
    }
#endif
