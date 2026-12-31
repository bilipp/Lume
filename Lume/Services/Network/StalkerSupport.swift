//
//  StalkerSupport.swift
//  Lume
//
//  Shared types for the Stalker (Ministra) portal client: the MAG-style
//  User-Agent, MAC-address handling, the play-command helpers used to defer
//  stream resolution to playback time, the error model, and the in-memory token
//  cache shared across sync and playback.
//

import Foundation

// MARK: - User-Agent

/// The MAG set-top-box User-Agent Stalker portals expect. Portals gate the
/// middleware (`portal.php` / `server/load.php`) behind this UA the same way
/// Xtream panels gate `player_api.php` (see `lumeCatalogUserAgent`): a generic
/// UA gets an HTML error page instead of the `{"js":…}` JSON. This is the widely
/// used MAG250 string.
nonisolated let stalkerUserAgent =
    "Mozilla/5.0 (QtEmbedded; U; Linux; C) AppleWebKit/533.3 (KHTML, like Gecko) " +
    "MAG200 stbapp ver: 2 rev: 250 Std Beta. Lib: 2.6.16-15"

// MARK: - MAC address

/// Helpers for the MAC address a Stalker portal authenticates against.
nonisolated enum StalkerMAC {
    /// The MAG vendor OUI prefix portals expect. The trailing three octets
    /// identify the (virtual) device and are what the provider binds the
    /// subscription to.
    static let prefix = "00:1A:79"

    /// Generates a random MAG-style MAC, e.g. `00:1A:79:3F:A2:0B`. Offered as the
    /// add-playlist default so a user without a provider-issued MAC still gets a
    /// well-formed one.
    static func generate() -> String {
        let octets = (0 ..< 3).map { _ in String(format: "%02X", UInt8.random(in: 0 ... 255)) }
        return "\(prefix):\(octets.joined(separator: ":"))"
    }

    static func normalize(_ mac: String) -> String {
        mac.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    /// Whether a string is a syntactically valid `XX:XX:XX:XX:XX:XX` MAC. Accepts
    /// upper- or lower-case hex; the portal is case-insensitive.
    static func isValid(_ mac: String) -> Bool {
        let pattern = "^([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}$"
        return mac.range(of: pattern, options: .regularExpression) != nil
    }
}

// MARK: - Play command

/// Encodes and decodes the deferred Stalker play command.
///
/// Stalker hands out short-lived stream URLs from `create_link`, so caching them
/// at sync time would leave stale URLs. Instead the catalog stores the channel /
/// VOD **`cmd`** string, and `PlayableMedia` wraps it in a `lumestalker://`
/// placeholder URL. The player resolves the real URL at playback time (see
/// `StalkerStreamResolver`), keeping every `PlayableMedia.from(...)` call site
/// synchronous.
nonisolated enum StalkerLink {
    /// Custom scheme marking a `PlayableMedia.url` that still needs `create_link`
    /// resolution before it can reach a playback engine.
    static let scheme = "lumestalker"

    /// The Stalker content type a command resolves against — `create_link`'s
    /// `type` parameter.
    enum LinkType: String {
        case itv
        case vod
    }

    /// Wraps a Stalker `cmd` in a placeholder URL the resolver can later unpack.
    /// `series` is the episode number, for a `cmd` that a whole season shares.
    static func placeholder(type: LinkType, cmd: String, series: Int? = nil) -> URL? {
        var components = URLComponents()
        components.scheme = scheme
        components.host = "resolve"
        components.queryItems = [
            URLQueryItem(name: "type", value: type.rawValue),
            URLQueryItem(name: "cmd", value: cmd)
        ]
        if let series {
            components.queryItems?.append(URLQueryItem(name: "series", value: String(series)))
        }
        return components.url
    }

    /// Whether a URL is a deferred Stalker placeholder (vs. an already-playable
    /// URL).
    static func isPlaceholder(_ url: URL) -> Bool {
        url.scheme == scheme
    }

    /// Unpacks a placeholder URL into its `create_link` type, command and
    /// episode number.
    static func decode(_ url: URL) -> (type: LinkType, cmd: String, series: Int?)? {
        guard url.scheme == scheme,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let items = components.queryItems,
              let cmd = items.first(where: { $0.name == "cmd" })?.value,
              let typeRaw = items.first(where: { $0.name == "type" })?.value,
              let type = LinkType(rawValue: typeRaw)
        else { return nil }
        let series = items.first { $0.name == "series" }?.value.flatMap { Int($0) }
        return (type, cmd, series)
    }

    /// Query parameters embedded in a direct-URL `cmd`, re-exposed as top-level
    /// `create_link` parameters. Xtream-UI-style Stalker emulations hand out
    /// channel cmds that are full stream URLs
    /// (`ffmpeg http://host/play/live.php?mac=…&stream=933136&extension=ts&play_token=…`)
    /// and their `create_link` never parses the percent-encoded `cmd` it
    /// receives — it reads `stream` / `extension` from the request's own query
    /// string and answers with an empty `stream=` (an unplayable URL) when
    /// they're missing. Forwarding the embedded parameters satisfies those
    /// portals, while genuine Ministra portals resolve the full `cmd` and
    /// ignore the extras. `mac` and `play_token` stay out — the portal derives
    /// the MAC from the session and mints a fresh token; the stored one is
    /// stale by playback time.
    static func forwardedQueryItems(from cmd: String) -> [URLQueryItem] {
        guard let url = resolvedURL(from: cmd),
              url.scheme == "http" || url.scheme == "https",
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
        else { return [] }
        let excluded: Set = ["mac", "play_token", "token", "type", "action", "cmd", "JsHttpRequest"]
        return items.filter { !excluded.contains($0.name) }
    }

    /// Extracts a playable URL from a `create_link` `cmd` response. Portals
    /// commonly prefix the URL with an engine token (`ffmpeg `, `auto `) and may
    /// append params, so we take the first `http(s)` token rather than trusting
    /// the whole string.
    static func resolvedURL(from raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let range = trimmed.range(of: "https?://", options: .regularExpression) else {
            return URL(string: trimmed)
        }
        let urlPart = String(trimmed[range.lowerBound...])
        // The URL runs to the next whitespace (params after a space aren't part
        // of the URL).
        let urlString = urlPart.split(whereSeparator: { $0 == " " }).first.map(String.init) ?? urlPart
        return URL(string: urlString)
    }
}

// MARK: - Errors

/// Safe classification of a portal's `get_profile` refusal without storing or
/// echoing raw provider text.
nonisolated enum StalkerBlockReason: Equatable {
    case serialMismatch
    case deviceMismatch
    case macRejected
    case accountRestricted
    case unspecified

    static func classify(_ message: String?) -> StalkerBlockReason {
        guard let message else { return .unspecified }
        let lower = message.lowercased()
        if lower.contains("serial") || lower.range(of: #"\bsn(?:\d+)?\b"#, options: .regularExpression) != nil {
            return .serialMismatch
        }
        if lower.contains("device_id")
            || lower.contains("device id")
            || lower.contains("device conflict")
            || lower.contains("another device")
        {
            return .deviceMismatch
        }
        if lower.contains("mac") || lower.contains("unregistered") || lower.contains("not registered") {
            return .macRejected
        }
        if lower.contains("expired") || lower.contains("disabled") || lower.contains("suspended") {
            return .accountRestricted
        }
        return .unspecified
    }

    var logLabel: String {
        switch self {
        case .serialMismatch:
            "serial mismatch"
        case .deviceMismatch:
            "device mismatch"
        case .macRejected:
            "MAC rejected"
        case .accountRestricted:
            "account restricted"
        case .unspecified:
            "get_profile refusal"
        }
    }
}

nonisolated enum StalkerError: LocalizedError {
    case invalidURL
    case handshakeFailed
    case authenticationFailed
    /// The portal refused the checked profile. Never carries provider text.
    case deviceBlocked(StalkerBlockReason)
    case noStreamURL
    case networkError(Error)
    case decodingError(Error)
    case invalidResponse
    case serverError(Int)

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            "The portal URL is invalid."
        case .handshakeFailed:
            "Couldn't connect to the Stalker portal. Check the portal URL and MAC address."
        case .authenticationFailed:
            "The portal rejected this MAC address. It may not be authorized, or its subscription has expired."
        case let .deviceBlocked(reason):
            switch reason {
            case .serialMismatch:
                String(localized: "The portal blocked this device (serial number mismatch). Check the existing registered identity or contact your provider.")
            case .deviceMismatch:
                String(localized: "The portal blocked this device (device ID mismatch). Check the existing registered identity or contact your provider.")
            case .macRejected:
                String(localized: "The portal blocked this device (MAC address not registered). Check your MAC address or contact your provider.")
            case .accountRestricted:
                String(localized: "The portal blocked this device (account expired or disabled). Contact your provider.")
            case .unspecified:
                String(localized: "The portal blocked this device profile. Check the existing registered identity or contact your provider.")
            }
        case .noStreamURL:
            "The portal didn't return a playable stream for this item."
        case .networkError:
            String(localized: "Stalker transport failed. Check the connection and portal address.")
        case .decodingError:
            String(localized: "Failed to read the portal response.")
        case .invalidResponse:
            "Received an invalid response from the portal."
        case let .serverError(code):
            "Portal error (HTTP \(code))."
        }
    }

    /// Credential-free summary for diagnostic logs. Interpolated with
    /// `privacy: .public` so user-exported logs stay actionable — which means
    /// it must never contain a URL: Stalker portal links carry the MAC
    /// address and short-lived tokens, and underlying `NSError` descriptions
    /// can embed the failing URL.
    var logDescription: String {
        switch self {
        case .invalidURL:
            return "invalid portal URL"
        case .handshakeFailed:
            return "portal handshake failed"
        case .authenticationFailed:
            return "portal rejected the MAC address"
        case let .deviceBlocked(reason):
            // The portal's own text stays out: it's provider-authored and
            // could carry anything.
            return "portal blocked the device (\(reason.logLabel))"
        case .noStreamURL:
            return "no playable stream in portal response"
        case let .networkError(error):
            let nsError = error as NSError
            return "network error (\(nsError.domain) \(nsError.code))"
        case let .decodingError(error):
            let nsError = error as NSError
            return "undecodable portal response (\(nsError.domain) \(nsError.code))"
        case .invalidResponse:
            return "non-HTTP response"
        case let .serverError(code):
            return "HTTP \(code)"
        }
    }

    /// Whether the failure is likely transient and worth retrying.
    var isRetriable: Bool {
        switch self {
        case .networkError:
            true
        case let .serverError(code):
            code >= 500
        case .invalidURL, .handshakeFailed, .authenticationFailed, .deviceBlocked, .noStreamURL,
             .decodingError, .invalidResponse:
            false
        }
    }

    var isAuthFailure: Bool {
        switch self {
        case .authenticationFailed, .handshakeFailed: true
        default: false
        }
    }
}

// MARK: - Session cache

/// In-memory cache of checked sessions, keyed by the opaque full configuration.
///
/// A handshake yields a bearer token and pins the working middleware endpoint
/// (`portal.php` vs `server/load.php`). Both are reused across catalog sync and
/// stream resolution so the app handshakes once per portal rather than per
/// request. Tokens are session-scoped and intentionally **not** persisted — they
/// expire, and re-handshaking is cheap.
actor StalkerSessionStore {
    static let shared = StalkerSessionStore()

    struct Session {
        let id = UUID()
        let token: String
        let endpoint: URL
        var profile: StalkerProfile?
    }

    private var sessions: [String: Session] = [:]
    private struct Flight {
        let id: UUID
        let task: Task<Session, Error>
        var waiters: Set<UUID>
    }

    private var pending: [String: Flight] = [:]

    private enum FlightOutcome {
        case success(Session)
        case retry
        case failure(Error)
    }

    func authorize(_ key: String, create: @escaping @Sendable () async throws -> Session) async throws -> Session {
        for _ in 0 ..< 5 {
            try Task.checkCancellation()
            if let session = sessions[key] { return session }
            let flight = ensureFlight(for: key, create: create)
            let waiter = UUID()
            pending[key]?.waiters.insert(waiter)
            switch await runWaiter(key: key, flight: flight, waiter: waiter) {
            case let .success(session):
                return session
            case .retry:
                continue
            case let .failure(error):
                throw error
            }
        }
        throw StalkerError.handshakeFailed
    }

    private func ensureFlight(for key: String, create: @escaping @Sendable () async throws -> Session) -> Flight {
        if let existing = pending[key] { return existing }
        let task = Task {
            let session = try await create()
            try Task.checkCancellation()
            return session
        }
        let flight = Flight(id: UUID(), task: task, waiters: [])
        pending[key] = flight
        return flight
    }

    private func runWaiter(key: String, flight: Flight, waiter: UUID) async -> FlightOutcome {
        await withTaskCancellationHandler {
            do {
                let session = try await flight.task.value
                try Task.checkCancellation()
                if pending[key]?.id == flight.id {
                    sessions[key] = session
                    pending[key] = nil
                    return .success(session)
                }
                if sessions[key]?.id == session.id {
                    return .success(session)
                }
                return .retry
            } catch {
                removeWaiter(key, flight: flight.id, waiter: waiter)
                if error is CancellationError, !Task.isCancelled {
                    return .retry
                }
                return .failure(error)
            }
        } onCancel: {
            Task { await self.removeWaiter(key, flight: flight.id, waiter: waiter) }
        }
    }

    private func removeWaiter(_ key: String, flight: UUID, waiter: UUID) {
        guard pending[key]?.id == flight else { return }
        pending[key]?.waiters.remove(waiter)
        if pending[key]?.waiters.isEmpty == true {
            pending[key]?.task.cancel()
            pending[key] = nil
        }
    }

    #if DEBUG
        func waiterCount(for key: String) -> Int {
            pending[key]?.waiters.count ?? 0
        }
    #endif

    /// Test seam used by `StalkerSupportTests` / `StalkerIdentityNetworkTests`.
    func session(for key: String) -> Session? {
        sessions[key]
    }

    /// Test seam used by `StalkerSupportTests` / `StalkerIdentityNetworkTests`.
    func store(_ session: Session, for key: String) {
        sessions[key] = session
    }

    func clear(_ key: String) {
        sessions[key] = nil
        pending[key]?.task.cancel()
        pending[key] = nil
    }

    /// Concurrent requests using an expired session must not cancel another
    /// caller's refresh or evict a newly authenticated session.
    func invalidate(_ key: String, matching id: UUID) {
        guard sessions[key]?.id == id else { return }
        sessions[key] = nil
    }
}

// MARK: - Response validation

extension StalkerClient {
    /// Ordered middleware candidates; an explicitly pasted endpoint keeps its path.
    nonisolated static func candidateEndpoints(for portalURL: String) -> [URL] {
        let raw = portalURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var components = URLComponents(string: raw), components.host != nil,
              ["http", "https"].contains(components.scheme?.lowercased() ?? "")
        else { return [] }
        let pastedPath = components.path.lowercased()
        components.query = nil
        components.fragment = nil
        var paths: [String] = if pastedPath.contains("stalker_portal") {
            ["/stalker_portal/server/load.php", "/portal.php", "/server/load.php"]
        } else {
            ["/portal.php", "/server/load.php", "/stalker_portal/server/load.php"]
        }
        if pastedPath.hasSuffix("/server/load.php") || pastedPath.hasSuffix("/portal.php") {
            paths.removeAll { $0 == components.path }
            paths.insert(components.path, at: 0)
        }
        return paths.compactMap { path in
            var copy = components
            copy.path = path
            return copy.url
        }
    }

    nonisolated static func isAuthorizationFailure(_ data: Data) -> Bool {
        guard data.count < 256, let body = String(data: data, encoding: .utf8) else { return false }
        return body.trimmingCharacters(in: .whitespacesAndNewlines)
            .localizedCaseInsensitiveContains("authorization failed")
    }

    /// `decodeValidated` on the global executor rather than on whichever actor
    /// awaited the request — a `get_all_channels` payload runs to megabytes.
    @concurrent
    static func decodeValidatedOffActor<T: Decodable & Sendable>(
        _ type: T.Type,
        response: URLResponse,
        data: Data
    ) async throws -> T {
        try decodeValidated(type, response: response, data: data)
    }

    /// Maps a portal response onto `StalkerError`, or decodes it. Split out of
    /// `perform` so its one catch can fingerprint every failure path.
    nonisolated static func decodeValidated<T: Decodable>(_: T.Type, response: URLResponse, data: Data) throws -> T {
        guard let httpResponse = response as? HTTPURLResponse else {
            throw StalkerError.invalidResponse
        }
        if httpResponse.statusCode == 401 || httpResponse.statusCode == 403 {
            throw StalkerError.authenticationFailed
        }
        guard (200 ... 299).contains(httpResponse.statusCode) else {
            throw StalkerError.serverError(httpResponse.statusCode)
        }
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            // Some portals print a debug line ("generated in: 0.5s") before
            // the JSON, notably on `get_epg_info`.
            if let start = data.firstIndex(of: UInt8(ascii: "{")), start > data.startIndex,
               let decoded = try? JSONDecoder().decode(T.self, from: data[start...])
            {
                return decoded
            }
            // Ministra answers a call from an unauthorized device with HTTP 200
            // and a plain-text `Authorization failed.` — not a 401, not JSON.
            if isAuthorizationFailure(data) {
                throw StalkerError.authenticationFailed
            }
            throw StalkerError.decodingError(error)
        }
    }
}

// MARK: - Session

/// Split from StalkerClient.swift, which sits at SwiftLint's file-length limit.
extension StalkerClient {
    /// One session for every client with the default timeout, as in
    /// `XtreamClient`: a client is built per search, category import and stream
    /// resolve, and each used to pay its own TCP and TLS handshake — on the zap
    /// path, straight into time-to-first-frame — and bring its own connection
    /// allowance to a portal that caps them.
    static let sharedSession = makeSession(timeout: 30)

    static func session(timeout: TimeInterval) -> URLSession {
        timeout == 30 ? sharedSession : makeSession(timeout: timeout)
    }

    static func makeSession(timeout: TimeInterval) -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        // Profile query strings carry registered identities; never persist
        // request URLs, headers or profile bodies through URLCache/cookie stores.
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.httpCookieStorage = nil
        // Matches `walkConcurrency`: catalog pages are fetched in parallel
        // (portal page size is fixed at ~14 items, so a big catalog is
        // thousands of ~2s requests — serially that reads as a hung sync).
        config.httpMaximumConnectionsPerHost = Self.walkConcurrency
        config.timeoutIntervalForRequest = timeout
        // `get_all_channels` runs to megabytes; see `XtreamClient.makeSession`.
        config.timeoutIntervalForResource = 600
        config.httpShouldSetCookies = false
        return URLSession(configuration: config)
    }

    /// Ordered-list pages fetched concurrently during a catalog walk.
    /// Empirically portals serve ~8 parallel middleware requests fine and
    /// fast-reject with 503 above ~10; 6 leaves headroom, and a portal that
    /// still 503s gets the retry-with-backoff path.
    static let walkConcurrency = 6
}
