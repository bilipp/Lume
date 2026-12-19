import Foundation
@testable import Lume
import SwiftData
import Testing

struct SyncSkipSetTests {
    @Test func `hidden tabs skip their kinds`() {
        let kinds = SyncSkipResolver.skippedKinds(hiddenTabsRaw: "movies,series", combinedTypesRaw: "")
        #expect(kinds == [.vod, .series])
    }

    @Test func `a kind contributed to Combined is never skipped`() {
        let kinds = SyncSkipResolver.skippedKinds(hiddenTabsRaw: "movies,series", combinedTypesRaw: "movies")
        #expect(kinds == [.series])
    }

    @Test func `a category hidden in one profile only is synced`() {
        let skipped = SyncSkipResolver.hiddenInEveryProfile(
            locallyHidden: ["a", "b"],
            otherProfilesHidden: [["a"], ["a", "b"]]
        )
        #expect(skipped == ["a"])
    }

    @Test func `a single profile skips its own hidden categories`() {
        let skipped = SyncSkipResolver.hiddenInEveryProfile(locallyHidden: ["a"], otherProfilesHidden: [])
        #expect(skipped == ["a"])
    }

    @Test func `unreadable profiles skip no category`() {
        let skipped = SyncSkipResolver.hiddenInEveryProfile(locallyHidden: ["a"], otherProfilesHidden: nil)
        #expect(skipped.isEmpty)
    }

    @Test func `fingerprint is empty when nothing is skipped`() {
        #expect(SyncSkipSet.none.fingerprint.isEmpty)
    }

    @Test func `fingerprint follows the skip set, not its order`() {
        let first = SyncSkipSet(kinds: [.vod, .series], categoryIDs: ["x", "y"])
        let second = SyncSkipSet(kinds: [.series, .vod], categoryIDs: ["y", "x"])
        let other = SyncSkipSet(kinds: [.vod], categoryIDs: ["x", "y"])
        #expect(first.fingerprint == second.fingerprint)
        #expect(first.fingerprint != other.fingerprint)
    }

    @Test func `a row without a category is never skipped`() {
        let skip = SyncSkipSet(categoryIDs: ["p-live-1"])
        #expect(skip.skipsCategory("p-live-1"))
        #expect(!skip.skipsCategory(nil))
        #expect(!skip.skipsCategory("p-live-2"))
    }

    @Test func `combined digest keeps the plain digest when nothing is skipped`() {
        #expect(SyncSkipSet.none.combinedDigest("abc") == "abc")
        #expect(SyncSkipSet(kinds: [.vod]).combinedDigest("abc") != "abc")
    }

    @Test func `payload digest reads back only under the same skip set`() {
        let skip = SyncSkipSet(kinds: [.vod])
        #expect(skip.payloadDigest(inCombined: skip.combinedDigest("abc")) == "abc")
        #expect(SyncSkipSet.none.payloadDigest(inCombined: "abc") == "abc")
        #expect(SyncSkipSet.none.payloadDigest(inCombined: skip.combinedDigest("abc")) == nil)
        #expect(skip.payloadDigest(inCombined: "abc") == nil)
    }
}

struct SyncFrequencyAdditionTests {
    @Test func `manual never comes due after a sync`() {
        let now = Date()
        #expect(SyncFrequency.manual.isDue(lastSyncDate: nil, now: now))
        #expect(!SyncFrequency.manual.isDue(lastSyncDate: now.addingTimeInterval(-365 * 24 * 3600), now: now))
    }

    @Test func `two hours interval`() {
        #expect(SyncFrequency.twoHours.interval == 2 * 60 * 60)
    }

    @Test func `the guide keeps its own intervals`() {
        #expect(EPGSyncFrequency.resolve("manual") == EPGSyncFrequency.defaultValue)
        #expect(EPGSyncFrequency.resolve("twoHours") == EPGSyncFrequency.defaultValue)
        #expect(EPGSyncFrequency.resolve("weekly") == .weekly)
    }

    @Test func `unknown raw values resolve to the default`() {
        #expect(SyncFrequency.resolve("hourly") == .everyThreeDays)
    }

    @Test func `a partial failure retries after an hour at most`() {
        let now = Date()
        let failedAt = now.addingTimeInterval(-61 * 60)
        #expect(SyncFrequency.weekly.isRetryDue(partialFailureAt: failedAt, now: now))
        #expect(!SyncFrequency.weekly.isRetryDue(partialFailureAt: now.addingTimeInterval(-30 * 60), now: now))
        #expect(!SyncFrequency.manual.isRetryDue(partialFailureAt: failedAt, now: now))
        #expect(!SyncFrequency.weekly.isRetryDue(partialFailureAt: nil, now: now))
    }

    @Test func `a partial failure makes a synced playlist due again`() {
        let now = Date()
        let candidate = AutoSync.Candidate(
            syncEnabled: true,
            status: .idle,
            lastSyncDate: now.addingTimeInterval(-2 * 3600),
            isActive: true,
            wasAddedThisSession: false,
            lastPartialFailureDate: now.addingTimeInterval(-2 * 3600)
        )
        #expect(AutoSync.shouldSync(candidate, frequency: .weekly, alreadyStarted: false, now: now))
    }
}

@MainActor
struct SyncProgressSkipTests {
    @Test func `skipped steps count as done`() {
        let progress = SyncProgress(steps: [.liveStreams, .movies, .series])
        progress.complete(.liveStreams)
        progress.skip(.movies)
        progress.fail(.series)
        #expect(progress.overallFraction == 1)
        #expect(progress.state(for: .movies) == .skipped)
        #expect(progress.state(for: .series) == .failed)
        #expect(!progress.isAwaiting(.movies))
    }

    @Test func `a failure message only when a step failed`() {
        #expect(SyncOutcome(failedSteps: [.series]).partialFailureMessage != nil)
        #expect(SyncOutcome().partialFailureMessage == nil)
    }

    @Test func `cancellation and account errors end the sync`() {
        #expect(ContentSyncManager.endsXtreamSync(CancellationError()))
        #expect(ContentSyncManager.endsXtreamSync(XtreamError.authenticationFailed))
        #expect(!ContentSyncManager.endsXtreamSync(XtreamError.serverError(502)))
        #expect(!ContentSyncManager.endsXtreamSync(XtreamError.invalidResponse))
    }
}

/// Serialized: the m3u digest and sweep counters are `UserDefaults` state.
@Suite(.serialized)
struct M3USkipSyncTests {
    private let playlistFile = """
    #EXTM3U
    #EXTINF:-1 group-title="Alpha",Alpha One
    http://example.com/live/alpha1.ts
    #EXTINF:-1 group-title="Beta",Beta One
    http://example.com/live/beta1.ts
    #EXTINF:-1 group-title="Films",Sample Film
    http://example.com/movie/u/p/1001.mp4
    #EXTINF:-1 group-title="Shows",Sample Show S01E01 Opening
    http://example.com/series/u/p/2001.mp4
    """

    @Test func `hidden categories and tabs are left exactly as stored`() async throws {
        let container = try makeTestContainer()
        let fileURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".m3u")
        try playlistFile.write(to: fileURL, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: fileURL) }

        let context = ModelContext(container)
        let playlist = Playlist(name: "Skip M3U", m3uURL: fileURL.absoluteString)
        playlist.hiddenTabs = [.movies]
        context.insert(playlist)
        let beta = Category(apiId: "Beta", name: "Beta", parentId: 0, type: .live, playlist: playlist)
        beta.isHidden = true
        context.insert(beta)
        let frozen = LiveStream(id: "\(playlist.id.uuidString)-live-frozen", streamId: 7, name: "Kept")
        frozen.categoryId = beta.id
        context.insert(frozen)
        let oldFilm = Movie(id: "\(playlist.id.uuidString)-movie-old", streamId: 8, name: "Old Film")
        context.insert(oldFilm)
        try context.save()
        let playlistId = playlist.id
        defer {
            M3UDigestStore.remove(playlistId: playlistId)
            SweepSkipDefaults.removeAll(playlistId: playlistId)
        }

        try await ContentSyncManager(modelContainer: container).syncPlaylist(playlist)

        let read = ModelContext(container)
        let live = try Set(read.fetch(FetchDescriptor<LiveStream>()).map(\.name))
        #expect(live == ["Alpha One", "Kept"])
        let movies = try read.fetch(FetchDescriptor<Movie>()).map(\.name)
        #expect(movies == ["Old Film"])
        let episodes = try read.fetch(FetchDescriptor<Episode>())
        #expect(episodes.count == 1)
        let categories = try Set(read.fetch(FetchDescriptor<Lume.Category>()).map(\.name))
        #expect(categories.isSuperset(of: ["Alpha", "Beta", "Films", "Shows"]))
    }
}

/// The resolver over real stores: catalog flags for the active profile, mirror
/// records for the others.
@MainActor
struct SyncSkipResolverStoreTests {
    private let active = UUID()
    private let other = UUID()

    private func seed(hiddenTabs: String = "", combined: String = "") throws -> (ModelContainer, Playlist) {
        let container = try makeProfileTestContainer()
        let context = container.mainContext
        let playlist = Playlist(name: "Example", serverURL: "http://localhost:8080", username: "u", password: "p")
        playlist.hiddenTabsRaw = hiddenTabs
        playlist.combinedTypesRaw = combined
        context.insert(playlist)
        for apiId in ["1", "2", "3"] {
            let category = Lume.Category(apiId: apiId, name: "Group \(apiId)", parentId: 0, type: .live, playlist: playlist)
            category.isHidden = apiId != "3"
            context.insert(category)
        }
        context.insert(UserProfile(id: active, name: "One"))
        try context.save()
        return (container, playlist)
    }

    private func liveID(_ apiId: String, _ playlist: Playlist) -> String {
        "\(playlist.id.uuidString)-live-\(apiId)"
    }

    @Test func `single profile skips the catalog's hidden categories`() throws {
        let (container, playlist) = try seed()
        let skip = SyncSkipResolver.resolve(
            playlistId: playlist.id,
            catalog: container,
            profiles: ProfileHiddenStateSource(mirrorContainer: container, activeProfileID: active)
        )
        #expect(skip.categoryIDs == [liveID("1", playlist), liveID("2", playlist)])
        #expect(skip.kinds.isEmpty)
    }

    @Test func `two profiles skip only what both hide`() throws {
        let (container, playlist) = try seed()
        let context = container.mainContext
        context.insert(UserProfile(id: other, name: "Two"))
        let state = UserContentState(contentId: liveID("2", playlist), kind: .category, profileID: other)
        state.isHidden = true
        context.insert(state)
        try context.save()

        let skip = SyncSkipResolver.resolve(
            playlistId: playlist.id,
            catalog: container,
            profiles: ProfileHiddenStateSource(mirrorContainer: container, activeProfileID: active)
        )
        #expect(skip.categoryIDs == [liveID("2", playlist)])
    }

    @Test func `hidden tabs skip kinds except Combined ones`() throws {
        let (container, playlist) = try seed(hiddenTabs: "movies,series", combined: "series")
        let skip = SyncSkipResolver.resolve(playlistId: playlist.id, catalog: container, profiles: nil)
        #expect(skip.kinds == [.vod])
    }
}
