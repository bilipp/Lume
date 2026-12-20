//
//  TVPlaybackEngine.swift
//  Lume
//
//  Engine-agnostic surface the tvOS player overlay (`TVPlayerControlsOverlay`)
//  drives. Both the VLCKit and KSPlayer coordinators conform, so the rich
//  Apple-TV-style overlay — transport, scrubber, episodes / info panels,
//  audio / subtitle menus — is shared verbatim between the two engines and
//  can't drift apart.
//

#if os(tvOS)

    import Combine
    import Foundation
    import VLCKit

    /// The playback surface the tvOS overlay reads and commands. Marked
    /// `@MainActor` because the overlay (a SwiftUI `View`) only ever touches it
    /// from the main actor — this lets a main-actor adapter (KSPlayer) and a
    /// nonisolated coordinator (VLCKit) both satisfy it.
    ///
    /// Refines `ExternalSubtitleLoading` so the overlay's subtitle menu can
    /// offer the OpenSubtitles search against any engine that can side-load a
    /// file (all of them but AVPlayer, which declares itself unsupported).
    @MainActor
    protocol TVPlaybackEngine: ObservableObject, ExternalSubtitleLoading, PlayerStreamSampling {
        /// Drives the central play / pause glyph; must be published so the
        /// overlay re-renders when playback state flips.
        var isPlaying: Bool { get }

        /// The engine the Advanced stream-info chips name.
        static var engineKind: PlayerEngineKind { get }

        /// Live technical characteristics of the current video track, shown in
        /// the overlay's right-hand caption and info badges. `nil` until known.
        var videoInfo: PlayerVideoInfo? { get }

        /// Selectable audio tracks (empty / single-entry hides the menu).
        var audioTrackOptions: [PlayerTrackOption] { get }
        /// Selectable subtitle tracks, excluding the implicit "Off" entry the
        /// overlay adds itself.
        var textTrackOptions: [PlayerTrackOption] { get }

        func skip(by seconds: Double)
        func seek(to seconds: TimeInterval)

        func selectAudioTrack(id: String)
        /// `nil` disables subtitles ("Off").
        func selectTextTrack(id: String?)

        /// The live rewind window; nil for an engine that offers none. Only
        /// leaf views may read its `window`.
        var timeshiftWindow: LiveTimeshiftState? { get }
        /// Back to the live edge; a no-op without a window.
        func seekToLive()
    }

    extension TVPlaybackEngine {
        var timeshiftWindow: LiveTimeshiftState? {
            nil
        }

        func seekToLive() {}
    }

    // MARK: - AVPlayer conformance

    /// `AVPlayerCoordinator` already exposes every member the overlay needs
    /// (`isPlaying`, `videoInfo`, the neutral track surface, `skip(by:)`,
    /// `seek(to:)` and the `select…Track(id:)` pair) with matching signatures,
    /// so the conformance is an empty declaration.
    extension AVPlayerCoordinator: TVPlaybackEngine {
        static var engineKind: PlayerEngineKind {
            .avPlayer
        }
    }

    // MARK: - VLCKit conformance

    /// `VLCPlayerCoordinator` already exposes `isPlaying`, `videoInfo`,
    /// `skip(by:)` and `seek(to:)`; only the neutral track surface is added
    /// here. The existing `VLCMediaPlayer.Track`-typed members it keeps are
    /// still used by the iOS / macOS overlay, so nothing there changes.
    extension VLCPlayerCoordinator: TVPlaybackEngine {
        static var engineKind: PlayerEngineKind {
            .vlcKit
        }

        var audioTrackOptions: [PlayerTrackOption] {
            mediaPlayer.audioTracks.enumerated().map { index, track in
                PlayerTrackOption(
                    id: String(index),
                    label: track.trackName,
                    isSelected: track.isSelectedExclusively
                )
            }
        }

        var textTrackOptions: [PlayerTrackOption] {
            mediaPlayer.textTracks.enumerated().map { index, track in
                PlayerTrackOption(
                    id: String(index),
                    label: track.trackName,
                    isSelected: track.isSelectedExclusively
                )
            }
        }

        /// Manual picks route through the coordinator's `select…Track(_:)`
        /// entry points, which are what tell the preferred-language pass to
        /// stand down for the rest of this stream.
        func selectAudioTrack(id: String) {
            guard let index = Int(id), mediaPlayer.audioTracks.indices.contains(index) else { return }
            selectAudioTrack(mediaPlayer.audioTracks[index])
        }

        func selectTextTrack(id: String?) {
            guard let id else {
                selectTextTrack(nil)
                return
            }
            guard let index = Int(id), mediaPlayer.textTracks.indices.contains(index) else { return }
            selectTextTrack(mediaPlayer.textTracks[index])
        }
    }

#endif
