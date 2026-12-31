//
//  ChatGPTService.swift
//  Lume
//
//  Shared privacy-preserving ChatGPT completion service built on `ChatGPTAuth`.
//  Sanitizes every outbound prompt to strip URLs, stream links, private hosts,
//  and credentials before transmitting to OpenAI's Responses API.
//

import Foundation

@MainActor
@Observable
final class ChatGPTService {
    static let shared = ChatGPTService()

    private static let modelCacheLifetime: TimeInterval = 30 * 60
    private nonisolated static let maxInputCharacters = 16_000
    private static let maxResponseBytes = 50_000

    private let auth = ChatGPTAuth.shared
    private let httpSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieAcceptPolicy = .never
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 120
        return URLSession(configuration: config)
    }()

    private var activeCancellations: [UUID: () -> Void] = [:]
    private var inFlightCount = 0

    var isSignedIn: Bool {
        auth.isSignedIn
    }

    var isBusy: Bool {
        inFlightCount > 0
    }

    private init() {}

    // MARK: - Public Completion API

    func complete(system: String, user: String, maxTokens: Int? = nil) async throws -> String {
        #if os(macOS)
            guard auth.isSignedIn else { throw ChatGPTError.notSignedIn }

            let sanitizedSystem = Self.sanitize(system)
            let sanitizedUser = Self.sanitize(user)
            let combinedPrompt = Self.composePrompt(system: sanitizedSystem, user: sanitizedUser, maxTokens: maxTokens)

            inFlightCount += 1
            let requestID = UUID()
            defer {
                activeCancellations[requestID] = nil
                inFlightCount = max(0, inFlightCount - 1)
            }

            let task = Task<String, Error> {
                try await self.performCompletion(prompt: combinedPrompt, allowAuthRetry: true)
            }
            activeCancellations[requestID] = { task.cancel() }

            return try await withTaskCancellationHandler {
                try await task.value
            } onCancel: {
                task.cancel()
            }
        #else
            throw ChatGPTError.unavailable(statusCode: nil)
        #endif
    }

    func completeJSON<T: Decodable>(
        system: String,
        user: String,
        as type: T.Type,
        maxTokens: Int? = nil
    ) async throws -> T {
        let jsonGuard = system.localizedCaseInsensitiveContains("json")
            ? system
            : system + "\nReturn only valid JSON with no markdown fences or extra commentary."
        let raw = try await complete(system: jsonGuard, user: user, maxTokens: maxTokens)
        guard let jsonData = Self.extractJSONData(from: raw) else {
            throw ChatGPTError.invalidJSON
        }
        do {
            return try JSONDecoder().decode(type, from: jsonData)
        } catch {
            throw ChatGPTError.invalidJSON
        }
    }

    func cancelActiveRequests() {
        let cancellations = Array(activeCancellations.values)
        activeCancellations.removeAll()
        for cancel in cancellations {
            cancel()
        }
    }

    // MARK: - Privacy Sanitizer

    /// Strips stream/web URLs, private host:port endpoints, credential query
    /// parameters, and bearer headers, and caps input length before sending.
    nonisolated static func sanitize(_ text: String) -> String {
        var result = text

        let patterns: [(String, String)] = [
            // Full URLs (http/https/rtsp/rtmp/mms/udp/file)
            (#"(?i)\b(?:https?|rtsp|rtmp|mms|udp|file)://[^\s<>"'\)\]]+"#, "[url removed]"),
            // Authorization bearer headers
            (#"(?i)\bauthorization\s*:\s*bearer\s+[A-Za-z0-9\-._~+/=]+"#, "[credential removed]"),
            // Key-value credentials (username, password, token, api_key, apikey, secret)
            (#"(?i)\b(?:username|password|passwd|pwd|api[_-]?key|access[_-]?token|refresh[_-]?token|token|secret)\s*[:=]\s*[^\s&;,"']+"#, "[credential removed]"),
            // Xtream / IPTV endpoint paths with credentials or stream IDs
            (#"(?i)\b(?:get|player_api|xmltv)\.php\?[^\s"']*"#, "[url removed]"),
            (#"(?i)/(?:live|movie|series)/[^\s/]+/[^\s/]+/[^\s"']+"#, "[url removed]"),
            // Private IPv4 or localhost with optional port
            (#"\b(?:127\.0\.0\.1|localhost|10\.\d{1,3}\.\d{1,3}\.\d{1,3}|192\.168\.\d{1,3}\.\d{1,3}|172\.(?:1[6-9]|2\d|3[01])\.\d{1,3}\.\d{1,3})(?::\d{1,5})?\b"#, "[host removed]")
        ]

        for (pattern, replacement) in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern) {
                let range = NSRange(result.startIndex ..< result.endIndex, in: result)
                result = regex.stringByReplacingMatches(in: result, options: [], range: range, withTemplate: replacement)
            }
        }

        if result.count > maxInputCharacters {
            result = String(result.prefix(maxInputCharacters))
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Internals

    private func performCompletion(prompt: String, allowAuthRetry: Bool) async throws -> String {
        try Task.checkCancellation()
        let token = try await auth.validAccessToken(forceRefresh: !allowAuthRetry)
        let modelSlug = try await resolveModelSlug(forceRefresh: false)

        var request = URLRequest(url: URL(string: ChatGPTAuth.resource + "/responses")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 120
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        // Use the minimal verified wire payload accepted by ChatGPT direct-token access.
        let payload: [String: Any] = [
            "model": modelSlug,
            "store": false,
            "stream": true,
            "input": [["role": "user", "content": prompt]]
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (bytes, response) = try await httpSession.bytes(for: request)
        if let http = response as? HTTPURLResponse {
            if http.statusCode == 401, allowAuthRetry {
                return try await performCompletion(prompt: prompt, allowAuthRetry: false)
            }
            if http.statusCode == 400 || http.statusCode == 404, auth.cachedModelSlug != nil, allowAuthRetry {
                auth.cachedModelSlug = nil
                auth.cachedModelFetchedAt = nil
                _ = try await resolveModelSlug(forceRefresh: true)
                return try await performCompletion(prompt: prompt, allowAuthRetry: false)
            }
        }
        try ChatGPTAuth.validateHTTPResponse(response)

        var collected = ""
        for try await line in bytes.lines {
            try Task.checkCancellation()
            guard line.hasPrefix("data: "), line != "data: [DONE]" else { continue }
            guard let event = try? JSONSerialization.jsonObject(with: Data(line.dropFirst(6).utf8)) as? [String: Any] else {
                continue
            }
            switch event["type"] as? String {
            case "response.output_text.delta":
                collected += event["delta"] as? String ?? ""
            case "response.completed":
                let trimmed = collected.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { throw ChatGPTError.emptyResponse }
                return trimmed
            case "response.failed", "response.incomplete", "error":
                throw ChatGPTError.interrupted
            default:
                break
            }
            if collected.utf8.count > Self.maxResponseBytes {
                throw ChatGPTError.responseTooLong
            }
        }

        let trimmed = collected.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            return trimmed
        }
        throw ChatGPTError.interrupted
    }

    private func resolveModelSlug(forceRefresh: Bool) async throws -> String {
        if
            !forceRefresh,
            let cached = auth.cachedModelSlug,
            let fetchedAt = auth.cachedModelFetchedAt,
            Date().timeIntervalSince(fetchedAt) < Self.modelCacheLifetime
        {
            return cached
        }
        let slugs = try await auth.fetchEligibleModelSlugs(forceRefreshToken: false)
        guard let slug = slugs.first else {
            throw ChatGPTError.noEligibleModel
        }
        auth.cachedModelSlug = slug
        auth.cachedModelFetchedAt = Date()
        return slug
    }

    private static func composePrompt(system: String, user: String, maxTokens: Int?) -> String {
        var sections: [String] = []
        if !system.isEmpty {
            sections.append(system)
        }
        if let maxTokens, maxTokens > 0 {
            sections.append("Keep your response concise (under roughly \(maxTokens) tokens).")
        }
        if !user.isEmpty {
            sections.append(user)
        }
        return sections.joined(separator: "\n\n")
    }

    nonisolated static func extractJSONData(from raw: String) -> Data? {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("```") {
            let lines = trimmed.components(separatedBy: .newlines)
            if lines.count >= 2 {
                var body = lines.dropFirst()
                if body.last?.trimmingCharacters(in: .whitespaces).hasPrefix("```") == true {
                    body = body.dropLast()
                }
                trimmed = body.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }

        if let direct = trimmed.data(using: .utf8),
           (try? JSONSerialization.jsonObject(with: direct)) != nil
        {
            return direct
        }

        // Fall back to the outermost JSON object or array if surrounded by prose.
        let candidates: [(Character, Character)] = [("{", "}"), ("[", "]")]
        for (open, close) in candidates {
            if let start = trimmed.firstIndex(of: open), let end = trimmed.lastIndex(of: close), start < end {
                let slice = String(trimmed[start ... end])
                if let data = slice.data(using: .utf8),
                   (try? JSONSerialization.jsonObject(with: data)) != nil
                {
                    return data
                }
            }
        }
        return nil
    }
}
