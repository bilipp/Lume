//
//  XtreamPrefetchTests.swift
//  LumeTests
//
//  An Xtream sync downloads the next content phase while the current one is
//  still being written, but never sends two requests to the provider at once,
//  and a cancelled sync takes the download in flight down with it.
//

import Foundation
@testable import Lume
import SwiftData
import Testing

struct XtreamPrefetchTests {
    private func makeManager(_ container: ModelContainer) -> ContentSyncManager {
        ContentSyncManager(
            modelContainer: container,
            xtreamClient: XtreamClient(
                configuration: XtreamClient.Configuration(serverURL: "", username: "", password: ""),
                urlSession: InFlightStubProtocol.makeSession()
            )
        )
    }

    private func makePlaylist(host: String, in container: ModelContainer) throws -> Playlist {
        let context = ModelContext(container)
        let playlist = Playlist(name: "Prefetch", serverURL: "http://\(host)", username: "u", password: "p")
        context.insert(playlist)
        try context.save()
        return playlist
    }

    private static func body(for action: String?) -> String {
        switch action {
        case nil:
            #"{"user_info":{"username":"u","status":"Active"},"server_info":{}}"#
        case "get_live_categories", "get_vod_categories", "get_series_categories":
            #"[{"category_id":"1","category_name":"Group","parent_id":0}]"#
        case "get_live_streams":
            #"[{"stream_id":1,"name":"Channel One","category_id":"1"}]"#
        case "get_vod_streams":
            #"[{"stream_id":2,"name":"Movie One","category_id":"1","container_extension":"mkv"}]"#
        case "get_series":
            #"[{"series_id":3,"name":"Show One","category_id":"1"}]"#
        default:
            "[]"
        }
    }

    @Test func `phases download in order, one request at a time`() async throws {
        let container = try makeTestContainer()
        let host = "xtream-prefetch-\(UUID().uuidString.lowercased()).test"
        InFlightStubProtocol.register(host: host) { action in .respond(Self.body(for: action)) }
        defer { InFlightStubProtocol.unregister(host: host) }

        let playlist = try makePlaylist(host: host, in: container)
        let playlistId = playlist.id
        defer {
            XtreamDigestStore.removeAll(playlistId: playlistId)
            SyncPartialFailureStore.clear(playlistId: playlistId)
        }

        try await makeManager(container).syncPlaylist(playlist)

        let streams = InFlightStubProtocol.actions(host: host).filter { $0?.hasSuffix("_streams") == true || $0 == "get_series" }
        #expect(streams == ["get_live_streams", "get_vod_streams", "get_series"])
        #expect(InFlightStubProtocol.maxInFlight(host: host) == 1)
        #expect(try ModelContext(container).fetchCount(FetchDescriptor<Movie>()) == 1)
        #expect(try ModelContext(container).fetchCount(FetchDescriptor<Series>()) == 1)
        #expect(XtreamDigestStore.payloadBytes(playlistId: playlistId, endpoint: .movies) != nil)
    }

    @Test(.timeLimit(.minutes(1)))
    func `cancelling the sync cancels the next phase's download`() async throws {
        let container = try makeTestContainer()
        let host = "xtream-prefetch-cancel-\(UUID().uuidString.lowercased()).test"
        InFlightStubProtocol.register(host: host) { action in
            action == "get_vod_streams" ? .hang : .respond(Self.body(for: action))
        }
        defer { InFlightStubProtocol.unregister(host: host) }

        let playlist = try makePlaylist(host: host, in: container)
        let playlistId = playlist.id
        defer {
            XtreamDigestStore.removeAll(playlistId: playlistId)
            SyncPartialFailureStore.clear(playlistId: playlistId)
        }

        let manager = makeManager(container)
        let sync = Task { try await manager.syncPlaylist(playlist) }

        await InFlightStubProtocol.started("get_vod_streams", host: host)
        sync.cancel()
        await #expect(throws: (any Error).self) { try await sync.value }

        await InFlightStubProtocol.stopped("get_vod_streams", host: host)
        #expect(InFlightStubProtocol.stoppedActions(host: host) == ["get_vod_streams"])
        #expect(!InFlightStubProtocol.actions(host: host).contains("get_series"))
        #expect(XtreamDigestStore.entry(playlistId: playlistId, endpoint: .movies) == nil)
    }

    @Test func `the prefetch threshold grows with the last payload`() {
        let floor = ContentSyncManager.phasePrefetchMemoryFloor
        #expect(ContentSyncManager.prefetchMemoryThreshold(lastPayloadBytes: nil) == floor)
        #expect(ContentSyncManager.prefetchMemoryThreshold(lastPayloadBytes: 50 * 1024 * 1024) == floor)
        let large = 300 * 1024 * 1024
        #expect(ContentSyncManager.prefetchMemoryThreshold(lastPayloadBytes: large) == UInt64(large) * 3)
    }
}

/// Answers requests after a short delay, so overlapping requests would be
/// seen, and records the most that were ever open at once per host.
private final nonisolated class InFlightStubProtocol: URLProtocol {
    enum Reply {
        case respond(String)
        /// Never answers; only a cancellation ends the request.
        case hang
    }

    typealias Handler = @Sendable (String?) -> Reply

    private struct HostState {
        var handler: Handler
        var actions: [String?] = []
        var stopped: [String?] = []
        var inFlight = 0
        var maxInFlight = 0
        var startWaiters: [String: [CheckedContinuation<Void, Never>]] = [:]
        var stopWaiters: [String: [CheckedContinuation<Void, Never>]] = [:]
    }

    private static let lock = NSLock()
    private nonisolated(unsafe) static var hosts: [String: HostState] = [:]

    private var finished = false
    private let finishLock = NSLock()

    static func register(host: String, handler: @escaping Handler) {
        lock.withLock { hosts[host] = HostState(handler: handler) }
    }

    static func unregister(host: String) {
        lock.withLock { hosts[host] = nil }
    }

    static func actions(host: String) -> [String?] {
        lock.withLock { hosts[host]?.actions ?? [] }
    }

    static func stoppedActions(host: String) -> [String?] {
        lock.withLock { hosts[host]?.stopped ?? [] }
    }

    /// Returns once a request for `action` has reached the stub.
    static func started(_ action: String, host: String) async {
        await withCheckedContinuation { continuation in
            let resumeNow = lock.withLock {
                guard hosts[host]?.actions.contains(action) == false else { return true }
                hosts[host]?.startWaiters[action, default: []].append(continuation)
                return false
            }
            if resumeNow { continuation.resume() }
        }
    }

    /// Returns once a request for `action` has been cancelled.
    static func stopped(_ action: String, host: String) async {
        await withCheckedContinuation { continuation in
            let resumeNow = lock.withLock {
                guard hosts[host]?.stopped.contains(action) == false else { return true }
                hosts[host]?.stopWaiters[action, default: []].append(continuation)
                return false
            }
            if resumeNow { continuation.resume() }
        }
    }

    static func maxInFlight(host: String) -> Int {
        lock.withLock { hosts[host]?.maxInFlight ?? 0 }
    }

    static func makeSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [InFlightStubProtocol.self]
        return URLSession(configuration: config)
    }

    // swiftlint:disable:next static_over_final_class
    override class func canInit(with _: URLRequest) -> Bool {
        true
    }

    // swiftlint:disable:next static_over_final_class
    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    private var host: String {
        request.url?.host ?? ""
    }

    private var action: String? {
        request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems }?
            .first { $0.name == "action" }?.value
    }

    override func startLoading() {
        let host = host
        let action = action
        let (handler, waiters): (Handler?, [CheckedContinuation<Void, Never>]) = Self.lock.withLock {
            guard var state = Self.hosts[host] else { return (nil, []) }
            state.actions.append(action)
            state.inFlight += 1
            state.maxInFlight = max(state.maxInFlight, state.inFlight)
            let waiters = action.flatMap { state.startWaiters.removeValue(forKey: $0) } ?? []
            Self.hosts[host] = state
            return (state.handler, waiters)
        }
        for waiter in waiters {
            waiter.resume()
        }
        guard let handler, let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
            return
        }
        guard case let .respond(body) = handler(action) else { return }
        DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(50)) { [self] in
            guard markFinished() else { return }
            if let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil) {
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            }
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    override func stopLoading() {
        guard markFinished() else { return }
        let host = host
        let action = action
        let waiters = Self.lock.withLock {
            Self.hosts[host]?.stopped.append(action)
            return action.flatMap { Self.hosts[host]?.stopWaiters.removeValue(forKey: $0) } ?? []
        }
        for waiter in waiters {
            waiter.resume()
        }
    }

    /// Closes the request once, from whichever of the answer or a
    /// cancellation comes first.
    private func markFinished() -> Bool {
        let first = finishLock.withLock {
            defer { finished = true }
            return !finished
        }
        if first {
            let host = host
            Self.lock.withLock { Self.hosts[host]?.inFlight -= 1 }
        }
        return first
    }
}
