//
//  BazarrService.swift
//  Lume
//
//  App-wide coordinator for the Bazarr integration: the connected server,
//  matching the playing title against its Radarr/Sonarr library, and turning
//  a subtitle file Bazarr already has on disk into a local `.srt` the engines
//  side-load. Read-only towards the server.
//
//  A shared singleton for the same reason as `OpenSubtitlesService`: four
//  engine views and the macOS player window reach it without a common
//  environment, and Settings observes the same instance.
//

import CryptoKit
import Foundation

nonisolated enum BazarrAvailability: Hashable {
    /// Radarr/Sonarr don't have the title, so Bazarr has nothing for it.
    case notInLibrary
    case subtitles([BazarrSubtitle])
}

/// A subtitle file Bazarr has next to the media on its server.
nonisolated struct BazarrSubtitle: Identifiable, Hashable {
    /// Stable across lookups for the same file and size; names the cache file.
    let id: String
    /// Bazarr's ISO 639-1 code, or its 639-2 code when it has none.
    let languageCode: String
    let languageName: String
    let isForced: Bool
    let isHearingImpaired: Bool
    /// Absolute path on the server. Never logged or exported.
    let serverPath: String

    init?(file: BazarrSubtitleFile) {
        guard file.isExternalFile, let path = file.path else { return nil }
        let code = (file.code2 ?? file.code3 ?? "und").lowercased()
        serverPath = path
        languageCode = code
        languageName = file.code2 == nil && !file.name.isEmpty
            ? file.name
            : TrackLanguageMatcher.displayName(for: code)
        isForced = file.forced
        isHearingImpaired = file.hearingImpaired
        id = Self.identifier(path: path, fileSize: file.fileSize)
    }

    static func identifier(path: String, fileSize: Int?) -> String {
        let digest = SHA256.hash(data: Data("\(path)|\(fileSize ?? -1)".utf8))
        return digest.prefix(8).map { String(format: "%02x", $0) }.joined()
    }
}

/// Paths reveal the server's media folder layout.
nonisolated extension BazarrSubtitle: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    var description: String {
        "BazarrSubtitle(\(languageCode))"
    }

    var debugDescription: String {
        description
    }

    var customMirror: Mirror {
        Mirror(self, children: [:])
    }
}

@MainActor
@Observable
final class BazarrService {
    static let shared = BazarrService()

    /// `host[:port]` of the connected server, for Settings. Never the key or
    /// the base path.
    private(set) var displayHost: String?
    private(set) var isConnecting = false
    /// The failure from the last connect attempt; cleared when a new one begins.
    private(set) var connectError: BazarrError?

    private var client: BazarrClient?

    @ObservationIgnored private let store: BazarrCredentialStore
    @ObservationIgnored private let session: URLSession
    @ObservationIgnored private let cache: BazarrSubtitleCache
    @ObservationIgnored private let resolveIMDbID: (_ tmdbID: Int, _ isMovie: Bool) async -> String?

    @ObservationIgnored private var moviesTask: Task<[BazarrMovie], any Error>?
    @ObservationIgnored private var seriesTask: Task<[BazarrSeries], any Error>?
    @ObservationIgnored private var episodeTasks: [Int: Task<[BazarrEpisode], any Error>] = [:]
    @ObservationIgnored private var resolvedIMDbIDs: [String: String?] = [:]
    /// The matched title's files per lookup; nil when it isn't in the library.
    @ObservationIgnored private var matchedFiles: [BazarrLookup: [BazarrSubtitleFile]?] = [:]

    init(
        store: BazarrCredentialStore = BazarrCredentialStore(),
        session: URLSession = .bazarr,
        cache: BazarrSubtitleCache = BazarrSubtitleCache(),
        resolveIMDbID: @escaping (_ tmdbID: Int, _ isMovie: Bool) async -> String? = { tmdbID, isMovie in
            let details = try? await isMovie
                ? TMDBClient.shared.movieDetails(tmdbID)
                : TMDBClient.shared.tvDetails(tmdbID)
            return details?.imdbId
        }
    ) {
        self.store = store
        self.session = session
        self.cache = cache
        self.resolveIMDbID = resolveIMDbID
    }

    var isConfigured: Bool {
        client != nil
    }

    // MARK: - Connection

    /// A keychain read, no network.
    func restore() {
        guard let credentials = store.load(), let url = URL(string: credentials.baseURL) else {
            adopt(nil)
            return
        }
        adopt(BazarrClient(baseURL: url, apiKey: credentials.apiKey, session: session))
    }

    /// Whether the Connect action has anything to send.
    static func canConnect(address: String, apiKey: String) -> Bool {
        !address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Probes the server and keeps the address and key only when it answers.
    @discardableResult
    func connect(urlString: String, apiKey: String) async -> Bool {
        guard !isConnecting else { return false }
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        connectError = nil
        guard let baseURL = BazarrClient.normalizedBaseURL(from: urlString) else {
            connectError = .invalidURL
            return false
        }
        guard !key.isEmpty else {
            connectError = .unauthorized
            return false
        }

        isConnecting = true
        defer { isConnecting = false }

        let candidate = BazarrClient(baseURL: baseURL, apiKey: key, session: session)
        do {
            _ = try await candidate.status()
        } catch {
            connectError = error
            return false
        }
        guard store.save(BazarrCredentials(baseURL: baseURL.absoluteString, apiKey: key)) else {
            connectError = .unreachable
            return false
        }
        cache.clear()
        adopt(candidate)
        return true
    }

    func disconnect() {
        store.clear()
        cache.clear()
        connectError = nil
        adopt(nil)
    }

    private func adopt(_ newClient: BazarrClient?) {
        client = newClient
        displayHost = newClient.map { Self.displayHost(for: $0.baseURL) }
        beginSearchSession()
    }

    static func displayHost(for url: URL) -> String {
        let host = url.host(percentEncoded: false) ?? ""
        return url.port.map { "\(host):\($0)" } ?? host
    }

    // MARK: - Library

    /// Drops the library fetched for the previous sheet, so a title Bazarr
    /// picked up since then shows. Call when the subtitle sheet opens.
    func beginSearchSession() {
        moviesTask = nil
        seriesTask = nil
        episodeTasks = [:]
        resolvedIMDbIDs = [:]
        matchedFiles = [:]
    }

    /// The external subtitle files Bazarr has for `lookup`, filtered to
    /// `languages` (OpenSubtitles-style codes; empty keeps every language).
    func availableSubtitles(
        for lookup: BazarrLookup,
        languages: [String]
    ) async throws(BazarrError) -> BazarrAvailability {
        if let cached = cachedSubtitles(for: lookup, languages: languages) {
            return cached
        }
        guard let client else { return .notInLibrary }
        let files = try await libraryFiles(for: lookup, client: client)
        matchedFiles[lookup] = files
        return Self.availability(files, languages: languages)
    }

    /// The answer for a title already matched this session, without a request.
    func cachedSubtitles(for lookup: BazarrLookup, languages: [String]) -> BazarrAvailability? {
        guard client != nil, let files = matchedFiles[lookup] else { return nil }
        return Self.availability(files, languages: languages)
    }

    private static func availability(_ files: [BazarrSubtitleFile]?, languages: [String]) -> BazarrAvailability {
        guard let files else { return .notInLibrary }
        return .subtitles(BazarrMatcher.subtitles(in: files, languages: languages))
    }

    private func libraryFiles(
        for lookup: BazarrLookup,
        client: BazarrClient
    ) async throws(BazarrError) -> [BazarrSubtitleFile]? {
        // The library fetch doesn't depend on the TMDB lookup, so both run at once.
        switch lookup.kind {
        case .movie: _ = moviesTask(client)
        case .episode: _ = seriesTask(client)
        }
        let imdbID = await imdbID(for: lookup)

        switch lookup.kind {
        case .movie:
            let movies = try await value(of: moviesTask(client), in: \.moviesTask)
            return await Self.match(lookup, imdbID: imdbID, in: movies)?.subtitles

        case let .episode(season, number):
            let series = try await value(of: seriesTask(client), in: \.seriesTask)
            guard let show = await Self.match(lookup, imdbID: imdbID, in: series) else { return nil }
            let episodes = try await value(of: episodesTask(client, seriesID: show.sonarrSeriesID), in: \.episodeTasks[show.sonarrSeriesID])
            return BazarrMatcher.episode(season: season, episode: number, in: episodes)?.subtitles ?? []
        }
    }

    @concurrent
    private static func match<Item: BazarrLibraryItem & Sendable>(
        _ lookup: BazarrLookup,
        imdbID: String?,
        in items: [Item]
    ) async -> Item? {
        BazarrMatcher.match(lookup, imdbID: imdbID, in: items)
    }

    private func imdbID(for lookup: BazarrLookup) async -> String? {
        await BazarrMatcher.imdbID(for: lookup) { tmdbID, isMovie in
            let key = "\(isMovie ? "movie" : "tv")-\(tmdbID)"
            if let cached = resolvedIMDbIDs[key] {
                return cached
            }
            let resolved = await resolveIMDbID(tmdbID, isMovie)
            resolvedIMDbIDs[key] = resolved
            return resolved
        }
    }

    private func moviesTask(_ client: BazarrClient) -> Task<[BazarrMovie], any Error> {
        task(in: \.moviesTask) { try await client.movies() }
    }

    private func seriesTask(_ client: BazarrClient) -> Task<[BazarrSeries], any Error> {
        task(in: \.seriesTask) { try await client.series() }
    }

    private func episodesTask(_ client: BazarrClient, seriesID: Int) -> Task<[BazarrEpisode], any Error> {
        task(in: \.episodeTasks[seriesID]) { try await client.episodes(seriesID: seriesID) }
    }

    /// One fetch per session for each slot.
    private func task<T>(
        in slot: ReferenceWritableKeyPath<BazarrService, Task<T, any Error>?>,
        fetch: @escaping @Sendable () async throws -> T
    ) -> Task<T, any Error> {
        if let task = self[keyPath: slot] {
            return task
        }
        let task = Task { try await fetch() }
        self[keyPath: slot] = task
        return task
    }

    /// A failed fetch is forgotten, so the next lookup asks again.
    private func value<T>(
        of task: Task<T, any Error>,
        in slot: ReferenceWritableKeyPath<BazarrService, Task<T, any Error>?>
    ) async throws(BazarrError) -> T {
        do {
            return try await task.value
        } catch let error as BazarrError {
            self[keyPath: slot] = nil
            throw error
        } catch {
            self[keyPath: slot] = nil
            throw .unreachable
        }
    }

    // MARK: - Download

    /// The subtitle as a local `.srt`, cached for the rest of the cache's life.
    func download(_ subtitle: BazarrSubtitle) async throws -> URL {
        if let cached = cache.cachedFile(for: subtitle) {
            return cached
        }
        guard let client else { throw BazarrError.unauthorized }
        let cues = try await client.subtitleContents(path: subtitle.serverPath)
        let text = await Self.srt(from: cues)
        guard !text.isEmpty else { throw BazarrError.decoding }
        return try await cache.store(Data(text.utf8), for: subtitle)
    }

    @concurrent
    private static func srt(from cues: [BazarrCue]) async -> String {
        BazarrSRTWriter.srt(from: cues)
    }
}

// MARK: - On-disk cache

/// `Caches/Bazarr/`, apart from OpenSubtitles' folder so neither integration's
/// sign-out or disconnect clears the other's files.
nonisolated struct BazarrSubtitleCache {
    var root: URL

    init(root: URL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]) {
        self.root = root
    }

    var directory: URL {
        root.appendingPathComponent("Bazarr", isDirectory: true)
    }

    func fileURL(for subtitle: BazarrSubtitle) -> URL {
        // The engines pick their parser from the extension; the content is
        // always rebuilt as SRT, whatever format Bazarr stored.
        directory.appendingPathComponent("bazarr-\(subtitle.id).\(subtitle.languageCode).srt")
    }

    func cachedFile(for subtitle: BazarrSubtitle) -> URL? {
        let url = fileURL(for: subtitle)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    @concurrent
    func store(_ data: Data, for subtitle: BazarrSubtitle) async throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = fileURL(for: subtitle)
        try data.write(to: url, options: .atomic)
        return url
    }

    func clear() {
        try? FileManager.default.removeItem(at: directory)
    }
}
