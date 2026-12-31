//
//  ChatGPTAuth.swift
//  Lume
//
//  Manages ChatGPT OAuth sign-in using PKCE over a local loopback listener,
//  RS256 ID-token verification against OpenAI's JWKS, bundle-scoped Keychain
//  storage, coalesced token refresh, connection checks, and sign-out.
//

import Foundation

#if os(macOS)
    import AppKit
    import CryptoKit
    import Network
    import Security
#endif

// MARK: - Errors

enum ChatGPTError: LocalizedError, Equatable, Sendable {
    case notSignedIn
    case alreadySigningIn
    case cancelled
    case timedOut
    case accessDenied
    case missingScope
    case invalidCallback
    case invalidIdentity
    case localListenerFailed
    case keychainFailed
    case rateLimited
    case unauthorized
    case forbidden
    case noEligibleModel
    case emptyResponse
    case responseTooLong
    case interrupted
    case invalidJSON
    case unavailable(statusCode: Int?)

    var errorDescription: String? {
        switch self {
        case .notSignedIn:
            String(localized: "Sign in with ChatGPT in Settings first.")
        case .alreadySigningIn:
            String(localized: "ChatGPT sign-in is already in progress.")
        case .cancelled:
            String(localized: "ChatGPT request was cancelled.")
        case .timedOut:
            String(localized: "Sign-in timed out. Please try again.")
        case .accessDenied:
            String(localized: "ChatGPT access wasn't granted.")
        case .missingScope:
            String(localized: "Enable ChatGPT plan usage during sign-in to continue.")
        case .invalidCallback:
            String(localized: "Couldn't verify the ChatGPT sign-in callback. Please try again.")
        case .invalidIdentity:
            String(localized: "Couldn't verify your ChatGPT account identity. Please try again.")
        case .localListenerFailed:
            String(localized: "Couldn't start the local sign-in callback. Please try again.")
        case .keychainFailed:
            String(localized: "Couldn't save your ChatGPT session in Keychain.")
        case .rateLimited:
            String(localized: "ChatGPT usage limit reached. Try again later or check Manage usage.")
        case .unauthorized:
            String(localized: "ChatGPT rejected this session. Please sign in again.")
        case .forbidden:
            String(localized: "Check that your ChatGPT plan supports access and permission was granted.")
        case .noEligibleModel:
            String(localized: "No eligible ChatGPT models were found for this account.")
        case .emptyResponse:
            String(localized: "ChatGPT returned an empty response.")
        case .responseTooLong:
            String(localized: "The response was too long. Try a narrower request.")
        case .interrupted:
            String(localized: "The ChatGPT response was interrupted. Please try again.")
        case .invalidJSON:
            String(localized: "ChatGPT returned an unexpected format. Please try again.")
        case .unavailable:
            String(localized: "ChatGPT is currently unavailable. Please try again later.")
        }
    }
}

// MARK: - Auth Manager

@MainActor
@Observable
final class ChatGPTAuth {
    static let shared = ChatGPTAuth()

    static let issuer = "https://auth.openai.com"
    static let resource = "https://api.openai.com/v1"
    static let scopes = "openid profile email offline_access resource.invoke chatgpt.tokens.use.direct"
    static let manageUsageURL = URL(string: "https://chatgpt.com/settings/usage")!

    enum ConnectionStatus: Equatable, Sendable {
        case signedOut
        case signingIn
        case connected
        case needsAttention(String)
    }

    private struct Session: Codable {
        var clientID: String
        var subject: String?
        var accessToken: String?
        var refreshToken: String?
        var idToken: String?
        var scope: String?
        var expiresAt: Date?
        var email: String?
        var displayName: String?
    }

    private struct TokenResponse: Decodable {
        let accessToken: String
        let refreshToken: String?
        let idToken: String?
        let expiresIn: Double
        let scope: String?

        enum CodingKeys: String, CodingKey {
            case accessToken = "access_token"
            case refreshToken = "refresh_token"
            case idToken = "id_token"
            case expiresIn = "expires_in"
            case scope
        }
    }

    private struct VerifiedIdentity: Sendable {
        let subject: String
        let email: String?
        let displayName: String?
    }

    private static var bundleScope: String {
        Bundle.main.bundleIdentifier ?? "local.qamar.gravity"
    }

    private static var hostDefaultsKey: String {
        "\(bundleScope).chatgpt.hostID"
    }

    private let storage = KeychainCodableItem<Session>(
        service: "\(bundleScope).chatgpt",
        account: "primary"
    )

    private let httpSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieAcceptPolicy = .never
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.timeoutIntervalForRequest = 30
        return URLSession(configuration: config)
    }()

    private var session: Session?
    private var hasLoaded = false
    #if os(macOS)
        private var activeFlow: ChatGPTLoopbackFlow?
    #endif
    private var refreshTask: Task<String, Error>?

    private(set) var status: ConnectionStatus = .signedOut
    private(set) var isBusy = false
    private(set) var isTestingConnection = false
    private(set) var accountEmail: String?
    private(set) var accountDisplayName: String?
    private(set) var tokenExpiresAt: Date?
    private(set) var lastError: String?
    private(set) var lastTestMessage: String?
    private(set) var lastTestSucceeded: Bool?

    var isSignedIn: Bool {
        session?.accessToken != nil
    }

    /// Cached model slug metadata refreshed by `ChatGPTService` or `testConnection()`.
    var cachedModelSlug: String?
    var cachedModelFetchedAt: Date?

    private init() {
        loadFromKeychain()
    }

    // MARK: - Persistence

    func loadFromKeychain() {
        hasLoaded = true
        do {
            session = try storage.load()
            syncPublishedFields()
        } catch {
            session = nil
            status = .needsAttention(ChatGPTError.keychainFailed.errorDescription ?? "")
            lastError = ChatGPTError.keychainFailed.errorDescription
        }
    }

    private func ensureLoaded() {
        if !hasLoaded {
            loadFromKeychain()
        }
    }

    private func save(_ value: Session) throws {
        guard storage.save(value) else {
            throw ChatGPTError.keychainFailed
        }
        session = value
        syncPublishedFields()
    }

    private func syncPublishedFields(preserveAttention: Bool = false) {
        accountEmail = session?.email
        accountDisplayName = session?.displayName
        tokenExpiresAt = session?.expiresAt
        if preserveAttention, case .needsAttention = status {
            return
        }
        if isBusy {
            status = .signingIn
        } else if session?.accessToken != nil {
            status = .connected
        } else {
            status = .signedOut
        }
    }

    // MARK: - Sign In / Out

    func signIn() async throws {
        #if os(macOS)
            ensureLoaded()
            guard !isBusy else { throw ChatGPTError.alreadySigningIn }
            isBusy = true
            status = .signingIn
            lastError = nil
            lastTestMessage = nil
            lastTestSucceeded = nil

            var preserveAttention = false
            defer {
                activeFlow = nil
                isBusy = false
                syncPublishedFields(preserveAttention: preserveAttention)
            }

            let hostID = Self.loadOrCreateHostID()
            do {
                let flow = try ChatGPTLoopbackFlow()
                activeFlow = flow
                let fields = try await flow.authorize(
                    clientID: session?.clientID,
                    hostID: hostID
                )
                try Task.checkCancellation()

                guard fields["error"] == nil else {
                    throw ChatGPTError.accessDenied
                }
                let callbackClientID = fields["client_id"].flatMap { $0.isEmpty ? nil : $0 }
                guard
                    let code = fields["code"], !code.isEmpty,
                    let returnedClientID = callbackClientID ?? session?.clientID,
                    !returnedClientID.isEmpty,
                    returnedClientID != "dynamic_agent_client"
                else {
                    throw ChatGPTError.invalidCallback
                }

                // Preserve existing client registration when signing back in with the same client ID.
                if session == nil || session?.clientID != returnedClientID {
                    try save(Session(clientID: returnedClientID))
                }

                try await exchangeTokens(
                    fields: [
                        "grant_type": "authorization_code",
                        "code": code,
                        "code_verifier": flow.verifier,
                        "redirect_uri": flow.redirectURI
                    ],
                    expectedNonce: flow.nonce
                )
                cachedModelSlug = nil
                cachedModelFetchedAt = nil
            } catch is CancellationError {
                lastError = ChatGPTError.cancelled.errorDescription
                throw ChatGPTError.cancelled
            } catch let error as ChatGPTError {
                lastError = error.errorDescription
                status = .needsAttention(error.errorDescription ?? "")
                preserveAttention = true
                throw error
            } catch {
                let wrapped = ChatGPTError.unavailable(statusCode: nil)
                lastError = wrapped.errorDescription
                status = .needsAttention(wrapped.errorDescription ?? "")
                preserveAttention = true
                throw wrapped
            }
        #else
            throw ChatGPTError.unavailable(statusCode: nil)
        #endif
    }

    func cancelSignIn() {
        #if os(macOS)
            activeFlow?.cancel()
            activeFlow = nil
        #endif
    }

    func signOut() async throws {
        ensureLoaded()
        guard let current = session else {
            syncPublishedFields()
            return
        }
        guard !isBusy else { throw ChatGPTError.alreadySigningIn }
        isBusy = true
        lastError = nil
        lastTestMessage = nil
        lastTestSucceeded = nil
        cachedModelSlug = nil
        cachedModelFetchedAt = nil
        refreshTask?.cancel()
        refreshTask = nil
        defer {
            isBusy = false
            syncPublishedFields()
        }

        var revokedRemotely = true
        if let refreshToken = current.refreshToken {
            revokedRemotely = false
            let fields = [
                "client_id": current.clientID,
                "token": refreshToken,
                "token_type_hint": "refresh_token"
            ]
            for attempt in 0 ... 1 {
                if attempt > 0 { try? await Task.sleep(for: .seconds(1)) }
                if (try? await postForm(endpoint: "revoke", fields: fields)) != nil {
                    revokedRemotely = true
                    break
                }
            }
        }

        // Retain only clientID so re-signing in reuses the dynamic registration,
        // while clearing subject/tokens/profile so switching accounts works cleanly.
        try save(Session(clientID: current.clientID))
        if !revokedRemotely {
            let notice = String(localized: "Signed out locally. Confirm disconnection in ChatGPT Settings.")
            lastError = notice
        }
    }

    // MARK: - Access Token & Refresh

    func validAccessToken(forceRefresh: Bool = false) async throws -> String {
        ensureLoaded()
        guard let current = session, let accessToken = current.accessToken else {
            throw ChatGPTError.notSignedIn
        }

        let needsRefresh = forceRefresh || (current.expiresAt.map { $0.timeIntervalSinceNow < 90 } ?? false)
        guard needsRefresh else {
            return accessToken
        }

        if let existing = refreshTask {
            return try await existing.value
        }

        guard current.refreshToken != nil else {
            lastError = ChatGPTError.unauthorized.errorDescription
            status = .needsAttention(ChatGPTError.unauthorized.errorDescription ?? "")
            throw ChatGPTError.unauthorized
        }

        let task = Task<String, Error> { [weak self] in
            guard let self else { throw ChatGPTError.cancelled }
            defer { self.refreshTask = nil }
            guard let refreshToken = self.session?.refreshToken else {
                throw ChatGPTError.unauthorized
            }
            try await self.exchangeTokens(
                fields: [
                    "grant_type": "refresh_token",
                    "refresh_token": refreshToken
                ],
                expectedNonce: nil
            )
            guard let updated = self.session?.accessToken else {
                throw ChatGPTError.unauthorized
            }
            return updated
        }
        refreshTask = task
        return try await task.value
    }

    // MARK: - Connection Test

    @discardableResult
    func testConnection() async -> Bool {
        ensureLoaded()
        guard isSignedIn else {
            lastTestSucceeded = false
            lastTestMessage = ChatGPTError.notSignedIn.errorDescription
            return false
        }
        guard !isTestingConnection else { return false }

        isTestingConnection = true
        lastError = nil
        lastTestMessage = nil
        lastTestSucceeded = nil
        defer { isTestingConnection = false }

        let start = ContinuousClock.now
        do {
            let models = try await fetchEligibleModelSlugs(forceRefreshToken: false)
            guard let primary = models.first else {
                throw ChatGPTError.noEligibleModel
            }
            cachedModelSlug = primary
            cachedModelFetchedAt = Date()
            let elapsed = start.duration(to: ContinuousClock.now)
            let ms = Int(elapsed.components.seconds * 1000 + elapsed.components.attoseconds / 1_000_000_000_000_000)
            lastTestSucceeded = true
            lastTestMessage = String(localized: "Connected (\(ms) ms) · \(models.count) models available")
            status = .connected
            return true
        } catch let error as ChatGPTError {
            lastTestSucceeded = false
            lastTestMessage = error.errorDescription
            if error == .unauthorized || error == .forbidden {
                status = .needsAttention(error.errorDescription ?? "")
            }
            return false
        } catch {
            let message = ChatGPTError.unavailable(statusCode: nil).errorDescription
            lastTestSucceeded = false
            lastTestMessage = message
            return false
        }
    }

    func fetchEligibleModelSlugs(forceRefreshToken: Bool) async throws -> [String] {
        let token = try await validAccessToken(forceRefresh: forceRefreshToken)
        var request = URLRequest(url: URL(string: Self.resource + "/models")!)
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")

        let (data, response) = try await httpSession.data(for: request)
        if (response as? HTTPURLResponse)?.statusCode == 401, !forceRefreshToken {
            return try await fetchEligibleModelSlugs(forceRefreshToken: true)
        }
        try Self.validateHTTPResponse(response)

        struct Catalog: Decodable {
            struct Model: Decodable {
                let slug: String
                let visibility: String?
            }
            let models: [Model]
        }

        let catalog = try JSONDecoder().decode(Catalog.self, from: data)
        return catalog.models
            .filter { $0.visibility == "list" }
            .map(\.slug)
    }

    // MARK: - Helpers

    private func exchangeTokens(fields: [String: String], expectedNonce: String?) async throws {
        guard var current = session else { throw ChatGPTError.invalidCallback }
        var body = fields
        body["client_id"] = current.clientID
        body["resource"] = Self.resource

        let data = try await postForm(endpoint: "token", fields: body)
        let tokens = try JSONDecoder().decode(TokenResponse.self, from: data)

        #if os(macOS)
            if let expectedNonce {
                guard let idToken = tokens.idToken else { throw ChatGPTError.invalidIdentity }
                let verified = try await ChatGPTLoopbackFlow.verifyIdentity(
                    idToken: idToken,
                    clientID: current.clientID,
                    nonce: expectedNonce,
                    session: httpSession
                )
                current.subject = verified.subject
                current.idToken = idToken
                current.email = verified.email
                current.displayName = verified.displayName
                current.refreshToken = nil
                current.scope = nil
            }
        #endif

        let scope = tokens.scope ?? current.scope ?? ""
        guard scope.split(separator: " ").contains("chatgpt.tokens.use.direct") else {
            throw ChatGPTError.missingScope
        }

        current.accessToken = tokens.accessToken
        current.scope = scope
        current.refreshToken = tokens.refreshToken ?? current.refreshToken
        current.expiresAt = Date().addingTimeInterval(tokens.expiresIn)
        try save(current)
    }

    private func postForm(endpoint: String, fields: [String: String]) async throws -> Data {
        var request = URLRequest(url: URL(string: Self.issuer + "/api/accounts/oauth/" + endpoint)!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(Self.formEncode(fields).utf8)
        let (data, response) = try await httpSession.data(for: request)
        try Self.validateHTTPResponse(response)
        return data
    }

    static func validateHTTPResponse(_ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse else {
            throw ChatGPTError.unavailable(statusCode: nil)
        }
        switch http.statusCode {
        case 200 ... 299:
            return
        case 429:
            throw ChatGPTError.rateLimited
        case 401:
            throw ChatGPTError.unauthorized
        case 400:
            throw ChatGPTError.unavailable(statusCode: 400)
        case 403:
            throw ChatGPTError.forbidden
        default:
            throw ChatGPTError.unavailable(statusCode: http.statusCode)
        }
    }

    static func formEncode(_ fields: [String: String]) -> String {
        let allowed = CharacterSet(
            charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~"
        )
        return fields
            .sorted { $0.key < $1.key }
            .map { key, value in
                let k = key.addingPercentEncoding(withAllowedCharacters: allowed) ?? key
                let v = value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
                return "\(k)=\(v)"
            }
            .joined(separator: "&")
    }

    private static func loadOrCreateHostID() -> String {
        if let existing = UserDefaults.standard.string(forKey: hostDefaultsKey), !existing.isEmpty {
            return existing
        }
        let generated = "urn:uuid:" + UUID().uuidString.lowercased()
        UserDefaults.standard.set(generated, forKey: hostDefaultsKey)
        return generated
    }
}

// MARK: - macOS Loopback PKCE Flow

#if os(macOS)
    private extension Data {
        var base64URLEncoded: String {
            base64EncodedString()
                .replacingOccurrences(of: "+", with: "-")
                .replacingOccurrences(of: "/", with: "_")
                .replacingOccurrences(of: "=", with: "")
        }

        init(base64URL: String) throws {
            let base = base64URL
                .replacingOccurrences(of: "-", with: "+")
                .replacingOccurrences(of: "_", with: "/")
            let padding = String(repeating: "=", count: (4 - base.count % 4) % 4)
            guard let decoded = Data(base64Encoded: base + padding) else {
                throw ChatGPTError.invalidIdentity
            }
            self = decoded
        }
    }

    @MainActor
    private final class ChatGPTLoopbackFlow {
        private let listener: NWListener
        private let state = UUID().uuidString
        let nonce = UUID().uuidString
        let verifier: String
        private(set) var redirectURI = ""
        private var continuation: CheckedContinuation<[String: String], Error>?

        init() throws {
            let params = NWParameters.tcp
            params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
            listener = try NWListener(using: params)
            let randomBytes = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
            verifier = randomBytes.base64URLEncoded
        }

        func authorize(clientID: String?, hostID: String) async throws -> [String: String] {
            let timeoutTask = Task { [weak self] in
                try await Task.sleep(for: .seconds(240))
                self?.finish(.failure(ChatGPTError.timedOut))
            }
            defer { timeoutTask.cancel() }

            return try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { cont in
                    continuation = cont
                    listener.newConnectionHandler = { [weak self] connection in
                        Task { @MainActor [weak self] in
                            connection.start(queue: .main)
                            self?.receive(on: connection, buffer: Data())
                        }
                    }
                    listener.stateUpdateHandler = { [weak self] state in
                        Task { @MainActor [weak self] in
                            self?.handleListenerState(state, clientID: clientID, hostID: hostID)
                        }
                    }
                    listener.start(queue: .main)
                }
            } onCancel: {
                Task { @MainActor [weak self] in
                    self?.finish(.failure(CancellationError()))
                }
            }
        }

        private func handleListenerState(_ state: NWListener.State, clientID: String?, hostID: String) {
            guard continuation != nil else { return }
            switch state {
            case .ready:
                guard let port = listener.port else {
                    finish(.failure(ChatGPTError.localListenerFailed))
                    return
                }
                redirectURI = "http://127.0.0.1:\(port.rawValue)/auth/callback"
                let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64URLEncoded
                var fields: [String: String] = [
                    "client_id": clientID ?? "dynamic_agent_client",
                    "ext_agent_host_id": hostID,
                    "redirect_uri": redirectURI,
                    "response_type": "code",
                    "state": self.state,
                    "nonce": nonce,
                    "resource": ChatGPTAuth.resource,
                    "scope": ChatGPTAuth.scopes,
                    "code_challenge_method": "S256",
                    "code_challenge": challenge
                ]
                if clientID == nil {
                    fields["agent_name_hint"] = "Qamar"
                }
                let urlString = ChatGPTAuth.issuer + "/api/accounts/authorize?" + ChatGPTAuth.formEncode(fields)
                guard let url = URL(string: urlString), NSWorkspace.shared.open(url) else {
                    finish(.failure(ChatGPTError.invalidCallback))
                    return
                }
            case .failed:
                finish(.failure(ChatGPTError.localListenerFailed))
            default:
                break
            }
        }

        func cancel() {
            finish(.failure(CancellationError()))
        }

        private func finish(_ result: Result<[String: String], Error>) {
            listener.cancel()
            continuation?.resume(with: result)
            continuation = nil
        }

        private func receive(on connection: NWConnection, buffer: Data) {
            if buffer.isEmpty {
                DispatchQueue.main.asyncAfter(deadline: .now() + 8) {
                    connection.cancel()
                }
            }
            connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] chunk, _, isComplete, error in
                Task { @MainActor [weak self] in
                    guard let self, self.continuation != nil, let chunk, error == nil else {
                        connection.cancel()
                        return
                    }
                    let combined = buffer + chunk
                    let text = String(decoding: combined, as: UTF8.self)
                    guard text.contains("\r\n\r\n") else {
                        if !isComplete, combined.count < 16384 {
                            self.receive(on: connection, buffer: combined)
                        } else {
                            connection.cancel()
                        }
                        return
                    }

                    let requestLine = text.components(separatedBy: "\r\n").first ?? ""
                    let parsed = Self.parseCallback(requestLine: requestLine, expectedState: self.state)
                    let html = Self.callbackHTML(success: parsed != nil)
                    let headers = [
                        "HTTP/1.1 \(parsed != nil ? "200 OK" : "400 Bad Request")",
                        "Content-Type: text/html; charset=utf-8",
                        "Cache-Control: no-store",
                        "Referrer-Policy: no-referrer",
                        "Connection: close",
                        "",
                        html
                    ].joined(separator: "\r\n")

                    connection.send(content: Data(headers.utf8), completion: .contentProcessed { _ in
                        connection.cancel()
                    })
                    if let parsed {
                        self.finish(.success(parsed))
                    }
                }
            }
        }

        static func parseCallback(requestLine: String, expectedState: String) -> [String: String]? {
            let parts = requestLine.split(separator: " ")
            guard
                parts.count == 3,
                parts[0] == "GET",
                parts[1].hasPrefix("/auth/callback?"),
                let items = URLComponents(string: String(parts[1]))?.queryItems
            else {
                return nil
            }
            var fields: [String: String] = [:]
            for item in items {
                guard fields[item.name] == nil else { return nil }
                fields[item.name] = item.value ?? ""
            }
            guard
                fields["state"] == expectedState,
                fields["iss"] == nil || fields["iss"] == ChatGPTAuth.issuer
            else {
                return nil
            }
            return fields
        }

        private static func callbackHTML(success: Bool) -> String {
            let title = success ? "Connected to Qamar" : "Sign-In Not Verified"
            let detail = success
                ? "You can close this browser tab and return to Qamar."
                : "This callback couldn't be verified. Please return to Qamar and try again."
            return """
            <!doctype html>
            <html><head><meta charset="utf-8"><title>\(title)</title>
            <style>
            body{margin:0;height:100vh;display:flex;align-items:center;justify-content:center;
            background:#0c0d12;color:#f5f5f7;font-family:-apple-system,BlinkMacSystemFont,sans-serif}
            .card{padding:32px 36px;border-radius:20px;background:#171923;border:1px solid rgba(255,255,255,.1);
            text-align:center;max-width:420px}
            h1{font-size:20px;margin:0 0 10px}p{font-size:14px;color:rgba(245,245,247,.72);margin:0;line-height:1.5}
            </style></head><body><div class="card"><h1>\(title)</h1><p>\(detail)</p></div></body></html>
            """
        }

        static func verifyIdentity(
            idToken: String,
            clientID: String,
            nonce: String,
            session: URLSession
        ) async throws -> (subject: String, email: String?, displayName: String?) {
            let parts = idToken.components(separatedBy: ".")
            guard
                parts.count == 3,
                let header = try JSONSerialization.jsonObject(with: Data(base64URL: parts[0])) as? [String: Any],
                header["alg"] as? String == "RS256",
                let kid = header["kid"] as? String
            else {
                throw ChatGPTError.invalidIdentity
            }

            let jwksURL = URL(string: ChatGPTAuth.issuer + "/.well-known/jwks.json")!
            let (data, response) = try await session.data(from: jwksURL)
            guard
                (response as? HTTPURLResponse)?.statusCode == 200,
                response.url?.host == "auth.openai.com",
                let jwks = try JSONSerialization.jsonObject(with: data) as? [String: [[String: Any]]],
                let keyJSON = jwks["keys"]?.first(where: { $0["kid"] as? String == kid && $0["kty"] as? String == "RSA" }),
                let modulus = keyJSON["n"] as? String,
                let exponent = keyJSON["e"] as? String
            else {
                throw ChatGPTError.invalidIdentity
            }

            let derKey = try buildPKCS1RSAPublicKey(modulus: modulus, exponent: exponent)
            let attributes: CFDictionary = [
                kSecAttrKeyType: kSecAttrKeyTypeRSA,
                kSecAttrKeyClass: kSecAttrKeyClassPublic
            ] as CFDictionary
            guard
                let secKey = SecKeyCreateWithData(derKey as CFData, attributes, nil),
                SecKeyVerifySignature(
                    secKey,
                    .rsaSignatureMessagePKCS1v15SHA256,
                    Data((parts[0] + "." + parts[1]).utf8) as CFData,
                    try Data(base64URL: parts[2]) as CFData,
                    nil
                ),
                let claims = try JSONSerialization.jsonObject(with: Data(base64URL: parts[1])) as? [String: Any],
                claims["iss"] as? String == ChatGPTAuth.issuer,
                claims["nonce"] as? String == nonce,
                audienceMatches(claims["aud"], clientID: clientID),
                let exp = claims["exp"] as? Double,
                exp > Date().timeIntervalSince1970,
                let sub = claims["sub"] as? String,
                !sub.isEmpty
            else {
                throw ChatGPTError.invalidIdentity
            }

            let email = claims["email"] as? String
            let name = claims["name"] as? String
            return (subject: sub, email: email, displayName: name)
        }

        private static func audienceMatches(_ aud: Any?, clientID: String) -> Bool {
            if let single = aud as? String {
                return single == clientID
            }
            if let array = aud as? [String] {
                return array.contains(clientID)
            }
            return false
        }

        private static func buildPKCS1RSAPublicKey(modulus: String, exponent: String) throws -> Data {
            func derLength(_ count: Int) -> [UInt8] {
                if count < 128 { return [UInt8(count)] }
                if count < 256 { return [0x81, UInt8(count)] }
                return [0x82, UInt8(count >> 8), UInt8(count & 0xFF)]
            }
            func derTLV(tag: UInt8, payload: Data) -> Data {
                Data([tag] + derLength(payload.count)) + payload
            }
            func derInteger(base64URL: String) throws -> Data {
                let bytes = try Data(base64URL: base64URL)
                guard let first = bytes.first, bytes.count <= 1024 else {
                    throw ChatGPTError.invalidIdentity
                }
                let normalized = first >= 0x80 ? Data([0]) + bytes : bytes
                return derTLV(tag: 0x02, payload: normalized)
            }
            let inner = try derInteger(base64URL: modulus) + derInteger(base64URL: exponent)
            return derTLV(tag: 0x30, payload: inner)
        }
    }
#endif
