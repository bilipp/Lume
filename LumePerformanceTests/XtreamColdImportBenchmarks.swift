//
//  XtreamColdImportBenchmarks.swift
//  LumePerformanceTests
//
//  The Xtream counterpart of `M3UColdImportBenchmarks`: drives the production
//  `ContentSyncManager.syncPlaylist` end to end (auth, the three category
//  lists, live, movies and series with the real phase spacing) into an on-disk
//  store, over a file-backed stub transport.
//
//  The stub serves every `player_api.php` action from a file `PerfFixtures`
//  wrote in `setUp`, memory-mapped per request, so the payloads never sit in
//  the process's dirty memory and the peak-memory figure is the sync's own.
//  It answers instantly: the download time a real provider costs is not in
//  these numbers, the 2 s phase spacing is.
//
//  Five passes: a cold import into an empty store, an unchanged refresh (the
//  same payloads again, so every phase's digest matches the last import), cold
//  imports with 80% and with half of every kind's categories hidden (the lists
//  are still fetched whole; rows in hidden categories are never written), and a
//  cold import with the Movies and Series tabs hidden (neither list is
//  requested).
//

// MARK: - Measured baseline

//  See `LumePerformanceTests/README.md`, "Xtream end to end", for the numbers
//  and the scale they were taken at. Record new runs there.
//

import Foundation
@testable import Lume
import SwiftData
import XCTest

final class XtreamColdImportBenchmarks: XCTestCase {
    /// Provider shape: ~178k movies, ~47k series, ~57k live channels.
    private static let liveCount = 58000
    private static let movieCount = 180_000
    private static let seriesCount = 50000

    private static let host = "xtream-perf.invalid"

    private var scratch: URL?

    override func setUpWithError() throws {
        try super.setUpWithError()
        let directory = try PerfFixtures.makeScratchDirectory()
        scratch = directory
        XtreamFileStubURLProtocol.files = try Self.writePayloads(to: directory)
    }

    override func tearDownWithError() throws {
        XtreamFileStubURLProtocol.files = [:]
        if let scratch {
            try? FileManager.default.removeItem(at: scratch)
        }
        scratch = nil
        try super.tearDownWithError()
    }

    // MARK: - Benchmarks

    /// A first import of a provider-shaped catalog into an empty store.
    func testColdImportProviderShapedCatalog() {
        measureSync(.cold)
    }

    /// A second sync of the same, unchanged payloads: what a scheduled sync
    /// costs when the provider changed nothing.
    func testUnchangedRefreshProviderShapedCatalog() {
        measureSync(.unchangedRefresh)
    }

    /// 80% of every kind's categories hidden, in the only profile.
    func testColdImportHiddenCategories80Percent() {
        measureSync(.hiddenCategories(keepingOneIn: 5))
    }

    /// Half of every kind's categories hidden, in the only profile.
    func testColdImportHiddenCategories50Percent() {
        measureSync(.hiddenCategories(keepingOneIn: 2))
    }

    /// Movies and Series tabs hidden: only live is imported.
    func testColdImportLiveOnly() {
        measureSync(.liveOnly)
    }

    // MARK: - Harness

    private enum Scenario: Equatable {
        case cold
        case unchangedRefresh
        /// Every category but one in `keepingOneIn`, by position in its range.
        case hiddenCategories(keepingOneIn: Int)
        case liveOnly
    }

    private func measureSync(_ scenario: Scenario) {
        let options = XCTMeasureOptions()
        options.invocationOptions = [.manuallyStart, .manuallyStop]
        options.iterationCount = 1
        measure(metrics: Self.metrics, options: options) {
            guard let store = try? PerfStore.makeOnDiskContainer() else {
                XCTFail("could not create the on-disk store")
                return
            }
            defer { PerfStore.destroy(directory: store.directory) }
            guard let playlistId = try? seedPlaylist(scenario, container: store.container) else {
                XCTFail("could not seed the playlist")
                return
            }
            clearDeviceLocalState(playlistId: playlistId)
            defer { clearDeviceLocalState(playlistId: playlistId) }

            let manager = ContentSyncManager(modelContainer: store.container, xtreamClient: Self.makeClient())
            if scenario == .unchangedRefresh {
                let cold = syncPlaylistSynchronously(manager: manager, playlistId: playlistId, container: store.container)
                if let error = cold.error {
                    XCTFail("cold Xtream sync before the refresh failed: \(error)")
                    return
                }
            }
            startMeasuring()
            let outcome = syncPlaylistSynchronously(manager: manager, playlistId: playlistId, container: store.container)
            stopMeasuring()

            if let error = outcome.error {
                XCTFail("Xtream sync failed: \(error)")
            }
            assertRowsWritten(scenario, container: store.container)
        }
    }

    private static func makeClient() -> XtreamClient {
        let configuration = XtreamClient.Configuration(serverURL: "http://\(host)", username: "u", password: "p")
        return XtreamClient(configuration: configuration, urlSession: XtreamFileStubURLProtocol.makeSession())
    }

    private func seedPlaylist(_ scenario: Scenario, container: ModelContainer) throws -> UUID {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        let playlist = Playlist(name: "Perf Xtream", serverURL: "http://\(Self.host)", username: "u", password: "p")
        context.insert(playlist)
        switch scenario {
        case .cold, .unchangedRefresh:
            break
        case .liveOnly:
            playlist.hiddenTabs = [.movies, .series]
        case let .hiddenCategories(keepingOneIn):
            for (_, type, ids) in Self.categoryIDs {
                for apiId in ids where Self.isHidden(apiId, in: ids, keepingOneIn: keepingOneIn) {
                    let category = Category(apiId: String(apiId), name: "Category \(apiId)", parentId: 0, type: type, playlist: playlist)
                    category.isHidden = true
                    context.insert(category)
                }
            }
        }
        try context.save()
        return playlist.id
    }

    private func clearDeviceLocalState(playlistId: UUID) {
        XtreamDigestStore.removeAll(playlistId: playlistId)
        SweepSkipDefaults.removeAll(playlistId: playlistId)
        TitleGroupPrimaries.Deferred.clear(playlistId: playlistId)
        SyncPartialFailureStore.clear(playlistId: playlistId)
    }

    /// A short, empty or unfiltered import would measure the wrong work.
    private func assertRowsWritten(_ scenario: Scenario, container: ModelContainer) {
        let context = ModelContext(container)
        let live = (try? context.fetchCount(FetchDescriptor<LiveStream>())) ?? 0
        let movies = (try? context.fetchCount(FetchDescriptor<Movie>())) ?? 0
        let series = (try? context.fetchCount(FetchDescriptor<Series>())) ?? 0
        let expected = switch scenario {
        case .cold, .unchangedRefresh:
            [Self.liveCount, Self.movieCount, Self.seriesCount]
        case .liveOnly:
            [Self.liveCount, 0, 0]
        case let .hiddenCategories(keepingOneIn):
            zip([Self.liveCount, Self.movieCount, Self.seriesCount], Self.categoryIDs).map { count, kind in
                Self.visibleRows(count: count, ids: kind.ids, keepingOneIn: keepingOneIn)
            }
        }
        XCTAssertEqual([live, movies, series], expected, "live, movies, series imported")
    }

    // MARK: - Fixture

    /// The category ranges `PerfFixtures`' Xtream generators file rows under,
    /// round-robin (row `i` goes to `lowerBound + i % count`), in sync order.
    private static let categoryIDs: [(action: String, type: CategoryType, ids: ClosedRange<Int>)] = [
        ("get_live_categories", .live, 2000 ... 2909),
        ("get_vod_categories", .vod, 2000 ... 2440),
        ("get_series_categories", .series, 400 ... 773)
    ]

    private static func isHidden(_ apiId: Int, in ids: ClosedRange<Int>, keepingOneIn: Int) -> Bool {
        !(apiId - ids.lowerBound).isMultiple(of: keepingOneIn)
    }

    /// How many of `count` round-robin rows land in a category left visible.
    private static func visibleRows(count: Int, ids: ClosedRange<Int>, keepingOneIn: Int) -> Int {
        (0 ..< count).count(where: { !isHidden(ids.lowerBound + $0 % ids.count, in: ids, keepingOneIn: keepingOneIn) })
    }

    /// Writes one file per `action` (the empty key is the authentication call)
    /// and returns their URLs.
    private static func writePayloads(to directory: URL) throws -> [String: URL] {
        var payloads: [String: Data] = try [
            "": Data(#"{"user_info":{"username":"u","status":"Active","auth":1},"server_info":{}}"#.utf8),
            "get_live_streams": PerfFixtures.xtreamLiveStreamsJSON(count: liveCount),
            "get_vod_streams": PerfFixtures.xtreamVODStreamsJSON(count: movieCount),
            "get_series": PerfFixtures.xtreamSeriesJSON(count: seriesCount)
        ]
        for (action, _, ids) in categoryIDs {
            let rows = ids.map { #"{"category_id":"\#($0)","category_name":"Category \#($0)","parent_id":0}"# }
            payloads[action] = Data("[\(rows.joined(separator: ","))]".utf8)
        }
        var files: [String: URL] = [:]
        for (action, data) in payloads {
            let url = directory.appendingPathComponent("xtream-\(action.isEmpty ? "auth" : action).json")
            try data.write(to: url)
            files[action] = url
        }
        return files
    }

    // MARK: - Metrics

    private static var metrics: [XCTMetric] {
        var metrics: [XCTMetric] = [XCTClockMetric(), XCTMemoryMetric()]
        metrics.append(contentsOf: signposts.map(M3UColdImportBenchmarks.signpostMetric))
        return metrics
    }

    /// One interval each per pass, except `.syncCategories` (three, the first
    /// is reported), `.xtreamPhaseSpacing` (up to two, the first is reported)
    /// and the `.import*` ones (none for a kind whose payload came back
    /// unchanged).
    private static let signposts: [PerfSignpost] = [
        .playlistSync,
        .syncCategories,
        .syncLiveStreams,
        .importLiveStreams,
        .xtreamFetchLiveStreams,
        .xtreamDecodeLiveStreams,
        .syncMovies,
        .importMovies,
        .xtreamFetchMovies,
        .xtreamDecodeMovies,
        .syncSeries,
        .importSeries,
        .xtreamFetchSeries,
        .xtreamDecodeSeries,
        .xtreamPhaseSpacing,
        .catalogPurgeHistory
    ]
}

// MARK: - Stub transport

/// Answers every Xtream request with the file mapped for its `action`; any
/// other action gets `[]`.
private final nonisolated class XtreamFileStubURLProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    private nonisolated(unsafe) static var storage: [String: URL] = [:]

    static var files: [String: URL] {
        get { lock.withLock { storage } }
        set { lock.withLock { storage = newValue } }
    }

    static func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [XtreamFileStubURLProtocol.self]
        return URLSession(configuration: configuration)
    }

    override static func canInit(with _: URLRequest) -> Bool {
        true
    }

    override static func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        guard let url = request.url else { return }
        let action = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first { $0.name == "action" }?.value ?? ""
        let body: Data
        if let file = Self.files[action] {
            do {
                body = try Data(contentsOf: file, options: .alwaysMapped)
            } catch {
                client?.urlProtocol(self, didFailWithError: error)
                return
            }
        } else {
            body = Data("[]".utf8)
        }
        let response = HTTPURLResponse(
            url: url, statusCode: 200, httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json", "Content-Length": String(body.count)]
        )
        if let response {
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        }
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
