//
//  PersonDetailsCache.swift
//  Lume
//

import Foundation

/// Session cache for TMDB person pages, in memory only. actor → title →
/// actor navigation reopens the same people, and a person's details don't
/// change within a session.
actor PersonDetailsCache {
    static let shared = PersonDetailsCache()

    private struct Key: Hashable {
        let personId: Int
        let language: String
    }

    private var entries: [Key: TMDBPersonDetails] = [:]
    private var inFlight: [Key: Task<TMDBPersonDetails, Error>] = [:]

    /// The cached details, or a fetch shared by concurrent callers. Nil without
    /// a TMDB token. A failed fetch isn't cached, so a retry requests again.
    func details(for personId: Int, client: TMDBClient = .shared) async throws -> TMDBPersonDetails? {
        guard client.isConfigured else { return nil }
        let key = Key(personId: personId, language: client.language)
        if let cached = entries[key] { return cached }
        if let pending = inFlight[key] { return try await pending.value }

        let task = Task { try await client.personDetails(personId) }
        inFlight[key] = task
        defer { inFlight[key] = nil }
        let details = try await task.value
        entries[key] = details
        return details
    }
}
