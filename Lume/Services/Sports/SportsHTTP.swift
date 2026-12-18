//
//  SportsHTTP.swift
//  Lume
//
//  The JSON GET the sports providers share: a failure is logged and degrades to
//  `nil`, never a thrown error.
//

import Foundation
import OSLog

nonisolated enum SportsHTTP {
    /// Fetches and decodes `T`, returning `nil` (and logging under `label`) on any
    /// failure. Retries once on a transport error or a 5xx, never on a 429.
    static func fetch<T: Decodable>(
        _ url: URL,
        session: URLSession,
        timeout: TimeInterval,
        ignoringCache: Bool = false,
        label: String
    ) async -> T? {
        var request = URLRequest(url: url)
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if ignoringCache { request.cachePolicy = .reloadIgnoringLocalCacheData }

        for attempt in 0 ..< 2 {
            do {
                let (data, response) = try await session.data(for: request)
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                guard (200 ... 299).contains(code) else {
                    if (500 ... 599).contains(code), attempt == 0 { continue }
                    Logger.network.warning("\(label, privacy: .public): HTTP \(code, privacy: .public) for \(url.absoluteString, privacy: .public)")
                    return nil
                }
                do {
                    return try JSONDecoder().decode(T.self, from: data)
                } catch {
                    let message = error.localizedDescription
                    Logger.network.warning("\(label, privacy: .public): decode failed for \(url.absoluteString, privacy: .public): \(message, privacy: .public)")
                    return nil
                }
            } catch {
                if attempt == 0, !Task.isCancelled { continue }
                let message = error.localizedDescription
                Logger.network.warning("\(label, privacy: .public): request failed for \(url.absoluteString, privacy: .public): \(message, privacy: .public)")
                return nil
            }
        }
        return nil
    }
}
