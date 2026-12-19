//
//  BazarrClient.swift
//  Lume
//
//  Read-only client for a user's own Bazarr server: the movie and series
//  library, an episode list, and the cues of a subtitle file Bazarr already
//  has on disk. GET only, `X-API-KEY` header only (never `?apikey=`), no
//  retries. Never logs or exports the address, the key or a subtitle path —
//  the paths spell out the server's media folder layout.
//

import Foundation

nonisolated struct BazarrClient {
    static let defaultPort = 6767

    let baseURL: URL
    private let apiKey: String
    private let session: URLSession

    init(baseURL: URL, apiKey: String, session: URLSession = .bazarr) {
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.session = session
    }

    // MARK: - Address

    /// `input` as a base URL: trimmed, `http://` when no scheme is given, port
    /// 6767 for a plain http host without one, any reverse-proxy base path
    /// kept, no trailing slash.
    /// `nil` for anything that is not an http(s) address with a host.
    static func normalizedBaseURL(from input: String) -> URL? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains(where: \.isWhitespace) else { return nil }
        guard var components = URLComponents(string: UserEnteredURL.withDefaultScheme(trimmed)),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host, !host.isEmpty
        else { return nil }

        var path = components.percentEncodedPath
        while path.hasSuffix("/") {
            path.removeLast()
        }
        if let port = components.port {
            guard (1 ... 65535).contains(port) else { return nil }
        } else if scheme == "http", path.isEmpty {
            // https or a base path means a reverse proxy on its standard port.
            components.port = defaultPort
        }
        components.scheme = scheme
        components.percentEncodedPath = path
        components.query = nil
        components.fragment = nil
        return components.url
    }

    // MARK: - Endpoints

    /// The connection probe: answers 401 for a wrong key.
    func status() async throws(BazarrError) -> BazarrStatus {
        try await fetch(BazarrEnvelope<BazarrStatus>.self, request(path: "api/system/status")).data
    }

    func movies() async throws(BazarrError) -> [BazarrMovie] {
        try await fetch(
            BazarrList<BazarrMovie>.self,
            request(path: "api/movies", query: [.init(name: "start", value: "0"), .init(name: "length", value: "-1")])
        ).items
    }

    func series() async throws(BazarrError) -> [BazarrSeries] {
        try await fetch(
            BazarrList<BazarrSeries>.self,
            request(path: "api/series", query: [.init(name: "start", value: "0"), .init(name: "length", value: "-1")])
        ).items
    }

    func episodes(seriesID: Int) async throws(BazarrError) -> [BazarrEpisode] {
        try await fetch(
            BazarrList<BazarrEpisode>.self,
            request(path: "api/episodes", query: [.init(name: "seriesid[]", value: String(seriesID))])
        ).items
    }

    /// The cues of a subtitle file on the server, `.srt` and `.ass` alike
    /// (ASS styling is not carried over).
    func subtitleContents(path: String) async throws(BazarrError) -> [BazarrCue] {
        try await fetch(
            BazarrList<BazarrCue>.self,
            request(path: "api/subtitles/contents", query: [.init(name: "subtitlePath", value: path)]),
            isContents: true
        ).items
    }

    // MARK: - Transport

    func request(path: String, query: [URLQueryItem] = []) throws(BazarrError) -> URLRequest {
        guard var components = URLComponents(url: baseURL.appending(path: path), resolvingAgainstBaseURL: false)
        else { throw .invalidURL }
        if !query.isEmpty {
            // Strict encoding: Bazarr's server reads a bare `+` in a query as a space.
            components.percentEncodedQuery = query.map { item in
                "\(Self.encode(item.name))=\(Self.encode(item.value ?? ""))"
            }.joined(separator: "&")
        }
        guard let url = components.url else { throw .invalidURL }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(apiKey, forHTTPHeaderField: "X-API-KEY")
        return request
    }

    private static let queryAllowed = CharacterSet(charactersIn:
        "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    private static func encode(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: queryAllowed) ?? value
    }

    private func fetch<T: Decodable & Sendable>(
        _: T.Type,
        _ request: URLRequest,
        isContents: Bool = false
    ) async throws(BazarrError) -> T {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw .unreachable
        }
        guard let http = response as? HTTPURLResponse else { throw .unreachable }
        guard (200 ..< 300).contains(http.statusCode) else {
            throw Self.error(status: http.statusCode, isContents: isContents)
        }
        do {
            return try await Self.decode(T.self, from: data)
        } catch {
            throw .decoding
        }
    }

    static func error(status: Int, isContents: Bool = false) -> BazarrError {
        switch status {
        case 401, 403: .unauthorized
        case 404 where isContents: .unsupportedVersion
        default: .server(status: status)
        }
    }

    /// Off the awaiting actor: a whole movie library is one JSON body.
    @concurrent
    private static func decode<T: Decodable & Sendable>(_: T.Type, from data: Data) async throws -> T {
        try JSONDecoder().decode(T.self, from: data)
    }
}

/// The address and the key are secrets of the user's LAN.
nonisolated extension BazarrClient: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    var description: String {
        "BazarrClient"
    }

    var debugDescription: String {
        description
    }

    var customMirror: Mirror {
        Mirror(self, children: [], displayStyle: .struct)
    }
}

nonisolated extension URLSession {
    /// Never the Xtream session: its one connection belongs to the provider.
    static let bazarr: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 60
        configuration.waitsForConnectivity = false
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        return URLSession(configuration: configuration)
    }()
}

// MARK: - Errors

nonisolated enum BazarrError: Error, Equatable {
    case invalidURL
    case unreachable
    /// 401 or 403: the API key was refused.
    case unauthorized
    /// The server has no subtitle contents endpoint (404): Bazarr predates it.
    case unsupportedVersion
    case server(status: Int)
    case decoding

    var message: LocalizedStringResource {
        switch self {
        case .invalidURL:
            "Enter the address of your Bazarr server, for example http://192.168.1.10:6767."
        case .unreachable:
            "Bazarr couldn't be reached. Check the address and that the server is running."
        case .unauthorized:
            "Bazarr didn't accept the API key. You'll find it in Bazarr under Settings › General."
        case .unsupportedVersion:
            "This Bazarr version can't send subtitles to Lume. Update Bazarr and try again."
        case let .server(status):
            "Bazarr reported an error (\(status))."
        case .decoding:
            "Bazarr sent an unexpected response."
        }
    }
}

// MARK: - DTOs

nonisolated struct BazarrEnvelope<T: Decodable & Sendable>: Decodable {
    let data: T
}

/// `{"data": [...]}`. A row that doesn't decode is skipped, so one odd item
/// can't hide the rest of the library.
nonisolated struct BazarrList<T: Decodable & Sendable>: Decodable {
    let items: [T]

    private enum CodingKeys: String, CodingKey {
        case data
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        items = try container.decode(BazarrRows<T>.self, forKey: .data).items
    }
}

nonisolated struct BazarrStatus: Decodable, Hashable {
    let bazarrVersion: String?

    private enum CodingKeys: String, CodingKey {
        case bazarrVersion = "bazarr_version"
    }
}

nonisolated struct BazarrSubtitleFile: Decodable, Hashable {
    let id: Int?
    /// English language name, e.g. "English".
    let name: String
    let code2: String?
    let code3: String?
    /// Absolute path on the Bazarr server. Never logged.
    let path: String?
    let forced: Bool
    let hearingImpaired: Bool
    let fileSize: Int?
    /// Set when the subtitle is a track inside the media file, which the IPTV
    /// stream doesn't carry.
    let embeddedTrackID: Int?

    /// A file next to the media that `subtitleContents(path:)` can read.
    var isExternalFile: Bool {
        embeddedTrackID == nil && !(path ?? "").isEmpty
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, code2, code3, path, forced
        case hearingImpaired = "hi"
        case fileSize = "file_size"
        case embeddedTrackID = "embedded_track_id"
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = container.lenientInt(forKey: .id)
        name = container.lenientString(forKey: .name) ?? ""
        code2 = container.lenientNonBlankString(forKey: .code2)
        code3 = container.lenientNonBlankString(forKey: .code3)
        path = container.lenientNonBlankString(forKey: .path)
        forced = (try? container.decodeIfPresent(Bool.self, forKey: .forced)) ?? false
        hearingImpaired = (try? container.decodeIfPresent(Bool.self, forKey: .hearingImpaired)) ?? false
        fileSize = container.lenientInt(forKey: .fileSize)
        embeddedTrackID = container.lenientInt(forKey: .embeddedTrackID)
    }
}

nonisolated struct BazarrMovie: Decodable, Hashable {
    let radarrID: Int
    let title: String
    /// Bazarr sends the year as a string.
    let year: Int?
    let imdbID: String?
    let subtitles: [BazarrSubtitleFile]

    var externalSubtitles: [BazarrSubtitleFile] {
        subtitles.filter(\.isExternalFile)
    }

    private enum CodingKeys: String, CodingKey {
        case radarrID = "radarrId"
        case title, year, subtitles
        case imdbID = "imdbId"
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        radarrID = try container.decode(Int.self, forKey: .radarrID)
        title = container.lenientString(forKey: .title) ?? ""
        year = container.lenientInt(forKey: .year)
        imdbID = container.lenientNonBlankString(forKey: .imdbID)
        subtitles = (try? container.decodeIfPresent(BazarrRows<BazarrSubtitleFile>.self, forKey: .subtitles))?
            .items ?? []
    }
}

nonisolated struct BazarrSeries: Decodable, Hashable {
    let sonarrSeriesID: Int
    let title: String
    /// Bazarr sends the year as a string.
    let year: Int?
    let imdbID: String?
    let tvdbID: Int?

    private enum CodingKeys: String, CodingKey {
        case sonarrSeriesID = "sonarrSeriesId"
        case title, year
        case imdbID = "imdbId"
        case tvdbID = "tvdbId"
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        sonarrSeriesID = try container.decode(Int.self, forKey: .sonarrSeriesID)
        title = container.lenientString(forKey: .title) ?? ""
        year = container.lenientInt(forKey: .year)
        imdbID = container.lenientNonBlankString(forKey: .imdbID)
        tvdbID = container.lenientInt(forKey: .tvdbID)
    }
}

nonisolated struct BazarrEpisode: Decodable, Hashable {
    let sonarrSeriesID: Int
    let sonarrEpisodeID: Int
    let season: Int
    let episode: Int
    let title: String?
    let subtitles: [BazarrSubtitleFile]

    var externalSubtitles: [BazarrSubtitleFile] {
        subtitles.filter(\.isExternalFile)
    }

    private enum CodingKeys: String, CodingKey {
        case sonarrSeriesID = "sonarrSeriesId"
        case sonarrEpisodeID = "sonarrEpisodeId"
        case season, episode, title, subtitles
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        sonarrSeriesID = try container.decode(Int.self, forKey: .sonarrSeriesID)
        sonarrEpisodeID = try container.decode(Int.self, forKey: .sonarrEpisodeID)
        season = try container.decode(Int.self, forKey: .season)
        episode = try container.decode(Int.self, forKey: .episode)
        title = container.lenientString(forKey: .title)
        subtitles = (try? container.decodeIfPresent(BazarrRows<BazarrSubtitleFile>.self, forKey: .subtitles))?
            .items ?? []
    }
}

nonisolated struct BazarrCue: Decodable, Hashable {
    let index: Int?
    /// May hold line breaks, inline tags such as `<i>` and ASS overrides such
    /// as `{\an8}`.
    let content: String
    let start: BazarrCueTime
    let end: BazarrCueTime
}

nonisolated struct BazarrCueTime: Decodable, Hashable {
    let totalSeconds: Int
    let microseconds: Int

    var seconds: TimeInterval {
        TimeInterval(totalSeconds) + TimeInterval(microseconds) / 1_000_000
    }

    private enum CodingKeys: String, CodingKey {
        case totalSeconds = "total_seconds"
        case microseconds
    }

    init(totalSeconds: Int, microseconds: Int) {
        self.totalSeconds = totalSeconds
        self.microseconds = microseconds
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        totalSeconds = try container.decode(Int.self, forKey: .totalSeconds)
        microseconds = container.lenientInt(forKey: .microseconds) ?? 0
    }
}

/// A bare array that skips rows it can't decode.
nonisolated struct BazarrRows<T: Decodable & Sendable>: Decodable {
    let items: [T]

    init(from decoder: any Decoder) throws {
        var rows = try decoder.unkeyedContainer()
        var items: [T] = []
        while !rows.isAtEnd {
            if let item = try? rows.decode(T.self) {
                items.append(item)
            } else {
                _ = try rows.decode(BazarrSkippedRow.self)
            }
        }
        self.items = items
    }
}

private nonisolated struct BazarrSkippedRow: Decodable {}

// MARK: - SRT

/// Bazarr's cues as SRT text, the format the engines' external-subtitle path
/// loads.
nonisolated enum BazarrSRTWriter {
    static func srt(from cues: [BazarrCue]) -> String {
        var output = ""
        var number = 0
        for cue in cues.sorted(by: { $0.start.seconds < $1.start.seconds }) {
            let text = cleanedText(cue.content)
            guard !text.isEmpty else { continue }
            number += 1
            output += "\(number)\n"
            output += "\(timestamp(cue.start)) --> \(timestamp(cue.end))\n"
            output += text + "\n\n"
        }
        return output
    }

    /// `HH:MM:SS,mmm`.
    static func timestamp(_ time: BazarrCueTime) -> String {
        let totalMilliseconds = max(0, time.totalSeconds * 1000 + time.microseconds / 1000)
        let hours = totalMilliseconds / 3_600_000
        let minutes = totalMilliseconds / 60000 % 60
        let seconds = totalMilliseconds / 1000 % 60
        let milliseconds = totalMilliseconds % 1000
        return String(format: "%02d:%02d:%02d,%03d", hours, minutes, seconds, milliseconds)
    }

    /// ASS override blocks dropped and ASS hard breaks made real ones; no
    /// blank line survives inside a cue, since one would end it in SRT.
    static func cleanedText(_ content: String) -> String {
        content
            .replacingOccurrences(of: #"\{\\[^}]*\}"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: "\\N", with: "\n")
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }
}
