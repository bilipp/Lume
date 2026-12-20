//
//  SubtitleAutoSelect.swift
//  Lume
//
//  Which subtitle track to turn on from the viewer's Subtitle Languages, shared
//  by every engine. Foundation only, for the same reason as
//  `TrackLanguageMatcher`: the test target links no engine.
//
//  A hand pick or a carried pick / carried Off outranks this; callers apply
//  the carry first and only ask here when nothing was carried.
//
//  AetherEngine is the exception: it takes `preferredLanguages` as a load
//  option and ranks the tracks itself, so `index` never runs there.
//

import Foundation

nonisolated enum SubtitleAutoSelect {
    /// One subtitle track. The disposition flags are `false` where an engine
    /// does not expose them, which leaves a plain language match.
    nonisolated struct Candidate: Equatable {
        let track: TrackLanguageMatcher.Track
        let isForced: Bool
        let isHearingImpaired: Bool
        let isCommentary: Bool

        init(
            track: TrackLanguageMatcher.Track,
            isForced: Bool = false,
            isHearingImpaired: Bool = false,
            isCommentary: Bool = false
        ) {
            self.track = track
            self.isForced = isForced
            self.isHearingImpaired = isHearingImpaired
            self.isCommentary = isCommentary
        }
    }

    /// The preference list this stream may act on: empty for live channels,
    /// embedded loads (Multiview tiles, guide previews) and with the toggle off.
    static func preferredLanguages(
        for options: PlayerLanguageOptions,
        isEmbedded: Bool,
        isLive: Bool
    ) -> [String] {
        guard !isEmbedded, !isLive else { return [] }
        return options.preferredSubtitleLanguages
    }

    /// Index into `candidates` to turn on, or `nil` to leave the engine's own
    /// choice. `nil` must never become index 0.
    static func index(
        in candidates: [Candidate],
        options: PlayerLanguageOptions,
        isEmbedded: Bool,
        isLive: Bool
    ) -> Int? {
        index(in: candidates, languages: preferredLanguages(for: options, isEmbedded: isEmbedded, isLive: isLive))
    }

    /// `index(in:options:isEmbedded:isLive:)` for a list already taken from
    /// `preferredLanguages(for:isEmbedded:isLive:)`.
    static func index(in candidates: [Candidate], languages: [String]) -> Int? {
        guard !languages.isEmpty else { return nil }
        let eligible = candidates.indices.filter { !candidates[$0].isForced }

        for language in languages {
            let matching = eligible.filter {
                TrackLanguageMatcher.bestMatchIndex(in: [candidates[$0].track], preferring: [language]) != nil
            }
            guard let bestKind = matching.map({ kindRank(candidates[$0]) }).min() else { continue }
            let group = matching.filter { kindRank(candidates[$0]) == bestKind }
            if let pick = TrackLanguageMatcher.bestMatchIndex(
                in: group.map { candidates[$0].track },
                preferring: [language]
            ) {
                return group[pick]
            }
        }
        return nil
    }

    /// Full subtitles, then SDH, then commentary.
    private static func kindRank(_ candidate: Candidate) -> Int {
        if candidate.isCommentary { return 2 }
        if candidate.isHearingImpaired { return 1 }
        return 0
    }
}

nonisolated extension SubtitleAutoSelect {
    /// For engines that carry picks with `TrackCarryOver`: a carried pick or
    /// carried Off stands, and only `.keep` falls through to the preference.
    static func resolution(
        after carried: TrackCarryOver.SubtitleResolution,
        in candidates: @autoclosure () -> [Candidate],
        options: PlayerLanguageOptions,
        isEmbedded: Bool,
        isLive: Bool
    ) -> TrackCarryOver.SubtitleResolution {
        guard carried == .keep else { return carried }
        return index(in: candidates(), options: options, isEmbedded: isEmbedded, isLive: isLive)
            .map(TrackCarryOver.SubtitleResolution.select) ?? .keep
    }
}
