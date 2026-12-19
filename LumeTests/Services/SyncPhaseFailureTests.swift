//
//  SyncPhaseFailureTests.swift
//  LumeTests
//
//  A content phase that fails keeps the phases that worked and makes the
//  playlist due again within the hour rather than at every launch, even when
//  every phase failed; an account error still fails the whole sync.
//

import Foundation
@testable import Lume
import SwiftData
import Testing

struct SyncPhaseFailureTests {
    private func makeManager(_ container: ModelContainer) -> ContentSyncManager {
        ContentSyncManager(
            modelContainer: container,
            xtreamClient: XtreamClient(
                configuration: XtreamClient.Configuration(serverURL: "", username: "", password: ""),
                urlSession: StubURLProtocol.makeSession()
            )
        )
    }

    /// Registers a provider whose bulk lists answer `failing` with `status`.
    private func registerProvider(failing: Set<String>, status: Int) -> String {
        let host = "xtream-phase-\(UUID().uuidString.lowercased()).test"
        StubURLProtocol.register(host: host) { request in
            let query = request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems } ?? []
            let action = query.first { $0.name == "action" }?.value
            if let action, failing.contains(action) { return .init(status: status) }
            switch action {
            case nil:
                return .init(body: #"{"user_info":{"username":"u","status":"Active"},"server_info":{}}"#)
            case "get_live_categories", "get_vod_categories", "get_series_categories":
                return .init(body: #"[{"category_id":"1","category_name":"Group","parent_id":0}]"#)
            case "get_live_streams":
                return .init(body: #"[{"stream_id":1,"name":"Channel One","category_id":"1"}]"#)
            case "get_vod_streams":
                return .init(body: #"[{"stream_id":2,"name":"Movie One","category_id":"1","container_extension":"mkv"}]"#)
            case "get_series":
                return .init(body: #"[{"series_id":3,"name":"Show One","category_id":"1"}]"#)
            default:
                return .init(body: "[]")
            }
        }
        return host
    }

    private func makePlaylist(host: String, hiddenTabs: String = "", in container: ModelContainer) throws -> Playlist {
        let context = ModelContext(container)
        let playlist = Playlist(name: "Phases", serverURL: "http://\(host)", username: "u", password: "p")
        playlist.hiddenTabsRaw = hiddenTabs
        context.insert(playlist)
        try context.save()
        return playlist
    }

    private func stored(_ playlistId: UUID, in container: ModelContainer) throws -> Playlist? {
        try ModelContext(container).fetch(FetchDescriptor<Playlist>()).first { $0.id == playlistId }
    }

    private func cleanUp(_ playlistId: UUID) {
        XtreamDigestStore.removeAll(playlistId: playlistId)
        SyncPartialFailureStore.clear(playlistId: playlistId)
        SweepSkipDefaults.removeAll(playlistId: playlistId)
    }

    @Test func `a failed series phase keeps live and movies and retries within the hour`() async throws {
        let container = try makeTestContainer()
        let host = registerProvider(failing: ["get_series"], status: 502)
        let playlist = try makePlaylist(host: host, in: container)
        let playlistId = playlist.id
        defer { cleanUp(playlistId) }

        let progress = await SyncProgress()
        let outcome = try await makeManager(container).syncPlaylist(playlist, progress: progress)

        let context = ModelContext(container)
        #expect(try context.fetch(FetchDescriptor<LiveStream>()).map(\.name) == ["Channel One"])
        #expect(try context.fetch(FetchDescriptor<Movie>()).map(\.name) == ["Movie One"])
        #expect(try context.fetchCount(FetchDescriptor<Series>()) == 0)
        #expect(XtreamDigestStore.entry(playlistId: playlistId, endpoint: .live) != nil)
        #expect(XtreamDigestStore.entry(playlistId: playlistId, endpoint: .movies) != nil)
        #expect(XtreamDigestStore.entry(playlistId: playlistId, endpoint: .series) == nil)
        #expect(await progress.state(for: .series) == .failed)
        #expect(await progress.state(for: .movies) == .completed)
        #expect(outcome.failedSteps == [.series])

        let synced = try #require(try stored(playlistId, in: container))
        let lastSyncDate = try #require(synced.lastSyncDate)
        #expect(synced.syncStatus == .idle)
        let failedAt = try #require(SyncPartialFailureStore.date(playlistId: playlistId))

        func candidate() -> AutoSync.Candidate {
            AutoSync.Candidate(
                syncEnabled: true,
                status: .idle,
                lastSyncDate: lastSyncDate,
                isActive: true,
                wasAddedThisSession: false,
                lastPartialFailureDate: failedAt
            )
        }
        let nextLaunch = failedAt.addingTimeInterval(5 * 60)
        #expect(!AutoSync.shouldSync(candidate(), frequency: .everyThreeDays, alreadyStarted: false, now: nextLaunch))
        let anHourOn = failedAt.addingTimeInterval(60 * 60)
        #expect(AutoSync.shouldSync(candidate(), frequency: .everyThreeDays, alreadyStarted: false, now: anHourOn))
        #expect(!AutoSync.shouldSync(candidate(), frequency: .manual, alreadyStarted: false, now: anHourOn))
    }

    @Test func `a full success clears the partial failure`() async throws {
        let container = try makeTestContainer()
        let host = registerProvider(failing: [], status: 200)
        let playlist = try makePlaylist(host: host, in: container)
        let playlistId = playlist.id
        defer { cleanUp(playlistId) }
        SyncPartialFailureStore.record(Date(), playlistId: playlistId)

        try await makeManager(container).syncPlaylist(playlist)

        #expect(SyncPartialFailureStore.date(playlistId: playlistId) == nil)
        #expect(try ModelContext(container).fetchCount(FetchDescriptor<Series>()) == 1)
    }

    @Test func `an account error in a content phase still fails the sync`() async throws {
        let container = try makeTestContainer()
        let host = registerProvider(failing: ["get_series"], status: 401)
        let playlist = try makePlaylist(host: host, in: container)
        let playlistId = playlist.id
        defer { cleanUp(playlistId) }

        await #expect(throws: XtreamError.self) { try await makeManager(container).syncPlaylist(playlist) }

        let failed = try #require(try stored(playlistId, in: container))
        #expect(failed.syncStatus == .error)
        #expect(failed.lastSyncDate == nil)
        #expect(SyncPartialFailureStore.date(playlistId: playlistId) == nil)
    }

    @Test func `a live-only playlist whose live phase fails retries within the hour`() async throws {
        let container = try makeTestContainer()
        let host = registerProvider(failing: ["get_live_streams"], status: 500)
        let playlist = try makePlaylist(host: host, hiddenTabs: "movies,series", in: container)
        let playlistId = playlist.id
        defer { cleanUp(playlistId) }

        let progress = await SyncProgress()
        let outcome = try await makeManager(container).syncPlaylist(playlist, progress: progress)

        #expect(await progress.state(for: .liveStreams) == .failed)
        #expect(await progress.state(for: .movies) == .skipped)
        #expect(outcome.failedSteps == [.liveStreams])
        #expect(try ModelContext(container).fetchCount(FetchDescriptor<Lume.Category>()) == 3)

        let synced = try #require(try stored(playlistId, in: container))
        let lastSyncDate = try #require(synced.lastSyncDate)
        #expect(synced.syncStatus == .idle)
        let failedAt = try #require(SyncPartialFailureStore.date(playlistId: playlistId))

        let candidate = AutoSync.Candidate(
            syncEnabled: true,
            status: .idle,
            lastSyncDate: lastSyncDate,
            isActive: true,
            wasAddedThisSession: false,
            lastPartialFailureDate: failedAt
        )
        let nextLaunch = failedAt.addingTimeInterval(5 * 60)
        #expect(!AutoSync.shouldSync(candidate, frequency: .daily, alreadyStarted: false, now: nextLaunch))
        let anHourOn = failedAt.addingTimeInterval(60 * 60)
        #expect(AutoSync.shouldSync(candidate, frequency: .daily, alreadyStarted: false, now: anHourOn))
        #expect(!AutoSync.shouldSync(candidate, frequency: .manual, alreadyStarted: false, now: anHourOn))
    }

    @Test func `every phase failing is a partial failure, not a failed sync`() async throws {
        let container = try makeTestContainer()
        let host = registerProvider(failing: ["get_live_streams", "get_vod_streams", "get_series"], status: 500)
        let playlist = try makePlaylist(host: host, in: container)
        let playlistId = playlist.id
        defer { cleanUp(playlistId) }

        try await makeManager(container).syncPlaylist(playlist)

        let synced = try #require(try stored(playlistId, in: container))
        #expect(synced.syncStatus == .idle)
        #expect(synced.lastSyncDate != nil)
        #expect(SyncPartialFailureStore.date(playlistId: playlistId) != nil)
    }

    @Test func `an account error in the only phase still fails the sync`() async throws {
        let container = try makeTestContainer()
        let host = registerProvider(failing: ["get_live_streams"], status: 401)
        let playlist = try makePlaylist(host: host, hiddenTabs: "movies,series", in: container)
        let playlistId = playlist.id
        defer { cleanUp(playlistId) }

        await #expect(throws: XtreamError.self) { try await makeManager(container).syncPlaylist(playlist) }

        let failed = try #require(try stored(playlistId, in: container))
        #expect(failed.syncStatus == .error)
        #expect(failed.lastSyncDate == nil)
        #expect(SyncPartialFailureStore.date(playlistId: playlistId) == nil)
    }

    @Test func `the portal refusing the device ends a Stalker sync`() {
        #expect(ContentSyncManager.endsStalkerSync(CancellationError()))
        #expect(ContentSyncManager.endsStalkerSync(StalkerError.authenticationFailed))
        #expect(ContentSyncManager.endsStalkerSync(StalkerError.deviceBlocked("blocked")))
        #expect(!ContentSyncManager.endsStalkerSync(StalkerError.serverError(502)))
        #expect(!ContentSyncManager.endsStalkerSync(StalkerError.invalidResponse))
    }
}
