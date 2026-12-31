//
//  PlaybackProgressPolicy.swift
//  Lume
//
//  What a player's progress flush or sample writes, shared by the full-screen
//  player and the CarPlay player: a live channel writes its recently-watched
//  touch, a movie or episode its position.
//

import Foundation

nonisolated enum PlaybackProgressPolicy {
    /// Seconds between buffered samples. They only write `UserDefaults`, so the
    /// cadence trades crash-recovery granularity against nothing meaningful.
    static let sampleInterval: TimeInterval = 30

    /// The write a flush at a boundary (pause, swap, close, backgrounding)
    /// makes. Nil for live without `force`, and for the episode an explicit
    /// "next" already marked watched: recording the position it was skipped
    /// from would walk that back to unwatched.
    static func flush(
        _ media: PlayableMedia,
        position: TimeInterval,
        duration: TimeInterval,
        force: Bool = true,
        holdingLive: Bool,
        completedRef: PlayableMedia.ContentRef?
    ) -> WatchProgressWriter.Write? {
        if media.isLive, !force { return nil }
        let ref = media.historyRef
        guard ref != completedRef else { return nil }
        return WatchProgressWriter.Write(
            ref: ref, progress: position, duration: duration, force: force, holdLive: holdingLive
        )
    }

    /// The periodic sample buffered while playing; live carries none.
    static func sample(_ media: PlayableMedia, position: TimeInterval, duration: TimeInterval)
        -> WatchProgressWriter.Write?
    {
        guard !media.isLive else { return nil }
        return WatchProgressWriter.Write(ref: media.contentRef, progress: position, duration: duration, force: false)
    }
}
