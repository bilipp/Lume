//
//  SubtitleSources.swift
//  Lume
//
//  Whether the in-player subtitle search has any source to ask.
//

import Foundation

@MainActor
enum SubtitleSources {
    /// Live channels and recordings have neither an id nor a stable title any
    /// source could match on.
    static func supportsSearch(for media: PlayableMedia) -> Bool {
        guard !media.isLive else { return false }
        if case .recording = media.contentRef { return false }
        return OpenSubtitlesService.shared.isConfigured || BazarrService.shared.isConfigured
    }
}
