import Foundation
import SwiftUI

nonisolated enum PlayerEngineKind: String, CaseIterable, Identifiable {
    case vlcKit
    case ksPlayer
    case avPlayer
    /// Lume's own FFmpeg 9 engine. Declared after the original three so a
    /// stored priority list from before it existed gets it appended at the end
    /// (`PlayerEnginePriority.normalized`) rather than promoted over the user's
    /// choice; a fresh install leads with it per `PlayerEnginePriority.defaultOrder`.
    case lumeEngine
    /// AetherEngine — declared after LumeEngine so it appends last to stored
    /// priority lists. Not linked on visionOS (see `isAvailable`).
    case aetherEngine

    var id: String {
        rawValue
    }

    var displayName: String {
        switch self {
        case .vlcKit: "VLCKit"
        case .ksPlayer: "KSPlayer"
        case .avPlayer: "AVPlayer"
        case .lumeEngine: "Lume Engine"
        case .aetherEngine: "AetherEngine"
        }
    }

    var subtitle: LocalizedStringResource {
        switch self {
        case .vlcKit: "VLCKit 4 is VLC's native engine. Plays virtually any format and codec, with hardware-accelerated 4K HDR, Picture in Picture, and the broadest IPTV compatibility."
        case .ksPlayer: "KSPlayer is a powerful third-party player that supports a wide range of formats, including those commonly used in IPTV streams."
        case .avPlayer: "Native Apple player. Best for HLS and MP4. But does not support many formats used in IPTV streams."
        case .lumeEngine: "Lume's own FFmpeg 9 engine. Hardware-accelerated decoding of most formats, built for live-stream stability, with system A/V sync and Picture in Picture."
        case .aetherEngine: "FFmpeg-based engine with hardware decoding, HDR, multichannel audio, deinterlacing and Picture in Picture. Plays HLS through Apple's native player where it can."
        }
    }

    /// Engines that draw their own in-player controls overlay (close button,
    /// transport, scrubber). The host should not render its own close button
    /// for these, to avoid duplicate controls.
    var rendersOwnControls: Bool {
        switch self {
        case .vlcKit, .ksPlayer, .avPlayer, .lumeEngine, .aetherEngine: true
        }
    }

    /// Whether this engine is linked on the running platform. AetherEngine is
    /// not built for visionOS.
    var isAvailable: Bool {
        #if os(visionOS)
            self != .aetherEngine
        #else
            true
        #endif
    }

    /// The engines offered in the priority UI and used by the fallback chain,
    /// in declaration order.
    static var available: [PlayerEngineKind] {
        allCases.filter(\.isAvailable)
    }

    /// The available engines with an options screen, in settings order;
    /// AVPlayer has none.
    static var configurable: [PlayerEngineKind] {
        [.ksPlayer, .vlcKit, .lumeEngine, .aetherEngine].filter(\.isAvailable)
    }

    /// The default engine: the head of `PlayerEnginePriority.defaultOrder` on
    /// this platform (AetherEngine, or LumeEngine on visionOS).
    static var defaultValue: PlayerEngineKind {
        PlayerEnginePriority.defaultOrder.first ?? .avPlayer
    }
}

/// How much the in-player stream-information caption spells out. A two-level
/// preset rather than per-element toggles: Simple carries programme context
/// (playlist, EPG), Advanced adds the technical
/// readout as chips (quality, codec, HDR, frame rate, sound, bitrate, engine).
nonisolated enum StreamInfoDetailLevel: String, CaseIterable, Identifiable {
    case simple
    case advanced

    var id: String {
        rawValue
    }

    var title: LocalizedStringResource {
        switch self {
        case .simple: "Simple"
        case .advanced: "Advanced"
        }
    }

    var footer: LocalizedStringResource {
        switch self {
        case .simple: "Shows the playlist and what's on now."
        case .advanced: "Adds the picture quality, HDR, frame rate, sound format, bitrate, and playback engine."
        }
    }
}

/// The ordered list of engines the player tries, from most to least preferred.
/// Playback starts with the first engine and falls back to the next whenever an
/// engine can't start a stream (see `FullScreenPlayerView`). Persisted as a
/// comma-separated list of `PlayerEngineKind` raw values under
/// `PlayerSettings.enginePriorityKey`.
enum PlayerEnginePriority {
    /// The order a fresh install tries engines in, restricted to the engines
    /// available on this platform.
    nonisolated static var defaultOrder: [PlayerEngineKind] {
        [.aetherEngine, .lumeEngine, .ksPlayer, .vlcKit, .avPlayer].filter(\.isAvailable)
    }

    /// Decode the stored priority into a complete, de-duplicated engine list.
    /// A stored list is kept as the user ordered it. Without one, the legacy
    /// single-engine key (from before priority lists) stays the primary and the
    /// rest follow `defaultOrder`; with neither, it is `defaultOrder` itself.
    static func resolve(priorityRaw: String, legacyEngineRaw: String) -> [PlayerEngineKind] {
        let stored = decode(priorityRaw)
        if !stored.isEmpty {
            return normalized(stored)
        }
        let primary = PlayerEngineKind(rawValue: legacyEngineRaw) ?? .defaultValue
        return normalized([primary] + defaultOrder)
    }

    /// Parse the comma-separated raw value into engines, dropping any token that
    /// doesn't name a known engine.
    static func decode(_ raw: String) -> [PlayerEngineKind] {
        raw.split(separator: ",").compactMap { PlayerEngineKind(rawValue: String($0)) }
    }

    static func encode(_ list: [PlayerEngineKind]) -> String {
        list.map(\.rawValue).joined(separator: ",")
    }

    /// Keep the given order but ensure every engine appears exactly once: drop
    /// duplicates, then append any engine missing from the list in declaration
    /// order. Guarantees the priority list is always complete even if a new
    /// engine is added to `PlayerEngineKind` after the user stored their order.
    /// Engines not available on this platform are dropped.
    static func normalized(_ order: [PlayerEngineKind]) -> [PlayerEngineKind] {
        var seen = Set<PlayerEngineKind>()
        var result: [PlayerEngineKind] = []
        for kind in order where kind.isAvailable && seen.insert(kind).inserted {
            result.append(kind)
        }
        for kind in PlayerEngineKind.available where seen.insert(kind).inserted {
            result.append(kind)
        }
        return result
    }
}

/// The ordered list of language codes a viewer prefers for a track kind, most
/// preferred first. Persisted as a comma-separated raw string under
/// `PlayerSettings.Language`'s keys, because `@AppStorage` cannot bind
/// `[String]`. An empty list means no preference at all: track selection is
/// left exactly as the container asks for it.
nonisolated enum PreferredLanguageList {
    /// Parse the comma-separated raw value into language codes.
    static func decode(_ raw: String) -> [String] {
        normalized(raw.split(separator: ",").map(String.init))
    }

    static func encode(_ list: [String]) -> String {
        normalized(list).joined(separator: ",")
    }

    /// Keep the given order, trimmed of whitespace, without empty tokens or
    /// case-insensitive duplicates.
    static func normalized(_ codes: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for code in codes {
            let trimmed = code.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, seen.insert(trimmed.lowercased()).inserted else { continue }
            result.append(trimmed)
        }
        return result
    }
}

enum PlayerSettings {
    static let engineKey = "player.engine"

    /// Ordered engine fallback list — see `PlayerEnginePriority`. Stored as a
    /// comma-separated list of `PlayerEngineKind` raw values.
    static let enginePriorityKey = "player.enginePriority"

    /// Raw value of the `ExternalPlayer` streams are handed off to; any value
    /// that doesn't name a player (including the empty default) keeps playback
    /// in the built-in player.
    static let externalPlayerKey = "player.externalPlayer"

    /// Raw value of the `ExternalPlayerScope` the hand-off is limited to —
    /// VOD, live TV, or both. Unset (or unrecognised) means VOD only; see
    /// `ExternalPlayerScope.default`.
    static let externalPlayerScopeKey = "player.externalPlayerScope"

    /// Raw value of the `LiveSurfMode` up and down on the remote follow while a
    /// live channel is playing. Unset (or unrecognised) means the channel
    /// rocker; see `LiveSurfMode.default`.
    static let liveSurfModeKey = "player.liveSurfMode"

    /// Whether swipes across the Siri Remote's touch surface drive the player's
    /// directional actions — channel surfing, the channel browser, the last
    /// channel, and summoning the controls. On by default, which is how the
    /// player has always behaved and how tvOS reads everywhere else; off leaves
    /// those actions to a click on the remote's direction buttons, for viewers
    /// who change channel by brushing the surface. tvOS only — see
    /// `RemoteDirectionGate` for how the two are told apart.
    static let tvRemoteSwipesKey = "player.tvRemoteSwipes"

    static let tvRemoteSwipesDefault = true

    /// Whether swipe input is honoured, read off `UserDefaults` directly (so the
    /// player host needn't hold an `@AppStorage` that would re-render the whole
    /// player tree when toggled).
    static var tvRemoteSwipesEnabled: Bool {
        UserDefaults.standard.bool(tvRemoteSwipesKey, default: tvRemoteSwipesDefault)
    }

    /// How the tvOS Guide shows its now-playing hero — a `GuidePreviewMode`
    /// raw value. Device-wide, `small` by default; a playing preview holds a
    /// provider connection while the Guide is browsed, and the video is also
    /// gated by Lume Pro (`PremiumFeature.guidePreview`).
    static let tvGuidePreviewModeKey = "player.tvGuidePreviewMode"

    static let tvGuidePreviewModeDefault = GuidePreviewMode.small

    /// Whether the tvOS Guide's playing preview (`small`/`large`) has sound.
    /// Device-wide, off by default. Audible, it takes a `.playback` session
    /// and interrupts other apps' audio; muted, it mixes with it.
    static let tvGuidePreviewSoundKey = "player.tvGuidePreviewSound"

    static let tvGuidePreviewSoundDefault = false

    /// The macOS player's app-level volume, a `Float` in `0...1`. Device-local
    /// and shared by every player window; mute is deliberately not stored, so
    /// each new player opens unmuted at this level.
    nonisolated static let volumeKey = "player.volume"

    nonisolated static let volumeDefault: Float = 1.0

    nonisolated static func volume(in defaults: UserDefaults = .standard) -> Float {
        PlayerVolumeMath.clamped(defaults.float(volumeKey, default: volumeDefault))
    }

    /// Where a stream opens on macOS: a player window of its own (the
    /// default) or the library window it was started from. Device-local. See
    /// `MacPlayerPresentation`.
    nonisolated static let macPlayerPresentationKey = "player.macPresentation"

    // MARK: - Playback behaviour

    /// Engine-independent playback preferences for episodic content. Both default
    /// on, matching the behaviour viewers expect from a binge-friendly player.
    enum Playback {
        /// Automatically start the next episode once the current one finishes.
        static let autoPlayNextKey = "player.autoPlayNext"
        /// Surface a focused "Next Episode" button once the current episode is
        /// near its end — IntroDB's outro window when one is known and plausible,
        /// otherwise the ≥90% "watched" line, and never before it.
        static let showNextEpisodeButtonKey = "player.showNextEpisodeButton"
        /// Surface a "Skip Intro" / "Skip Recap" button while the playhead sits
        /// inside an intro or recap window known to IntroDB (TV episodes only).
        /// The IntroDB fetch this gates is shared with `showNextEpisodeButton`:
        /// the same response also carries the outro window that sets when the
        /// Next Episode button arms, so either toggle being on triggers it.
        static let showSkipIntroButtonKey = "player.showSkipIntroButton"
        /// Ask which version to play when a Jellyfin/Emby title offers several.
        /// Off plays the server's first (top-ranked) one without asking.
        static let chooseSourceBeforePlayingKey = "player.chooseSourceBeforePlaying"
        /// Turn an iPhone to landscape, and hold it there, while the player is
        /// open; portrait again once it closes. iPhone only — see
        /// `PlayerOrientationLock`. Unrelated to `KSPlayer.autoRotateKey`, which
        /// rotates the picture by the stream's rotation metadata.
        static let rotateToLandscapeKey = "player.rotateToLandscape"
        /// In portrait, pin the video to the top of an iPhone or full-screen
        /// iPad and fill the space below with the guide, episodes or details.
        /// Device-local, never synced.
        static let portraitCompanionKey = "player.portraitCompanion"
        /// Offer the same live channel in its other qualities (HD, FHD, 4K …)
        /// from the player when the playlist lists several. Device-local.
        static let liveQualitySwitchKey = "player.liveQualitySwitch"
        /// Seconds skip back / skip forward jump, one of
        /// `PlayerSkipInterval.options`. Device-local; unset means the
        /// platform default (`PlayerSkipInterval.platformDefault`).
        nonisolated static let skipIntervalKey = "player.skipInterval"

        static let autoPlayNextDefault = true
        static let showNextEpisodeButtonDefault = true
        static let showSkipIntroButtonDefault = true
        static let chooseSourceBeforePlayingDefault = true
        static let rotateToLandscapeDefault = false
        static let portraitCompanionDefault = true
        static let liveQualitySwitchDefault = false

        /// Whether the player turns the iPhone to landscape, read off
        /// `UserDefaults` directly for the same reason as `showSkipIntroButton`.
        static var rotateToLandscape: Bool {
            UserDefaults.standard.bool(rotateToLandscapeKey, default: rotateToLandscapeDefault)
        }

        /// Whether the portrait player shows its pane below the video, read off
        /// `UserDefaults` directly for the same reason as `showSkipIntroButton`.
        static var portraitCompanion: Bool {
            UserDefaults.standard.bool(portraitCompanionKey, default: portraitCompanionDefault)
        }

        /// Whether the skip-intro affordance is enabled, read off `UserDefaults`
        /// directly (so the player host needn't hold an `@AppStorage` that would
        /// re-render the whole player tree when toggled).
        static var showSkipIntroButton: Bool {
            UserDefaults.standard.bool(showSkipIntroButtonKey, default: showSkipIntroButtonDefault)
        }

        /// Whether the next-episode affordance is enabled, read off `UserDefaults`
        /// directly for the same reason as `showSkipIntroButton`.
        static var showNextEpisodeButton: Bool {
            UserDefaults.standard.bool(showNextEpisodeButtonKey, default: showNextEpisodeButtonDefault)
        }

        static var chooseSourceBeforePlaying: Bool {
            UserDefaults.standard.bool(chooseSourceBeforePlayingKey, default: chooseSourceBeforePlayingDefault)
        }
    }

    // MARK: - Stream information

    /// The in-player stream-information caption. On by default off tvOS, where
    /// it rides the controls overlay and so is only visible while they are; on
    /// tvOS the caption is part of the always-on player chrome and `enabled` is
    /// never consulted.
    enum StreamInfo {
        static let enabledKey = "player.streamInfo.enabled"
        static let detailLevelKey = "player.streamInfo.detailLevel"

        /// On: the caption only appears with the controls, which are already a
        /// deliberate tap away, so it costs nothing to a viewer who never wants
        /// it and needs no discovery from one who does. tvOS ignores this.
        static let enabledDefault = true

        /// Advanced on tvOS, which already showed a technical caption
        /// (`4K · H264 · 24 fps`) before the chips; Simple elsewhere,
        /// where the caption is new and shares space with the transport controls.
        static var detailLevelDefault: StreamInfoDetailLevel {
            #if os(tvOS)
                .advanced
            #else
                .simple
            #endif
        }

        /// Whether the caption is shown, read off `UserDefaults` directly (so the
        /// player host needn't hold an `@AppStorage` that would re-render the
        /// whole player tree when toggled).
        static var isEnabled: Bool {
            UserDefaults.standard.bool(enabledKey, default: enabledDefault)
        }

        /// How much the caption spells out, read off `UserDefaults` directly for
        /// the same reason as `isEnabled`.
        static var detailLevel: StreamInfoDetailLevel {
            guard let raw = UserDefaults.standard.string(forKey: detailLevelKey) else {
                return detailLevelDefault
            }
            return StreamInfoDetailLevel(rawValue: raw) ?? detailLevelDefault
        }
    }

    // MARK: - Preferred track languages

    /// Engine-independent preferred audio track languages: an ordered list of
    /// bare language codes (`de` matches a `de-AT` track), stored
    /// comma-separated — see `PreferredLanguageList`.
    ///
    /// Defaults to EMPTY, which means no preference and behaviour identical
    /// to before the setting existed. Nothing is seeded from
    /// `Locale.preferredLanguages`.
    nonisolated enum Language {
        /// Ordered preferred audio languages.
        static let preferredAudioLanguagesKey = "player.preferredAudioLanguages"

        /// Empty: no preferred language.
        static let preferredAudioLanguagesDefault = ""

        /// Turns on a subtitle track in one of the preferred subtitle
        /// languages for movies, episodes and recordings. Off: every engine
        /// keeps its own subtitle choice.
        static let autoSelectSubtitlesKey = "player.autoSelectSubtitles"

        static let autoSelectSubtitlesDefault = false

        /// Ordered preferred subtitle languages, encoded like the audio list.
        static let preferredSubtitleLanguagesKey = "player.preferredSubtitleLanguages"

        /// Empty: no preferred language.
        static let preferredSubtitleLanguagesDefault = ""
    }

    /// Legacy top-level key for VLC's deinterlace toggle, kept stable so the
    /// preference survives this option being moved under the VLC engine area.
    static let deinterlaceKey = "player.deinterlace"

    /// Default deinterlacing state.
    ///
    /// Off on iOS/tvOS: interlaced H.264 can't use VideoToolbox there (it aborts
    /// on interlaced content) and falls back to software decode, so the lighter
    /// default is to show frames woven rather than add a software deinterlace
    /// pass on top. Combing may be visible on motion; the software decoder is
    /// run multithreaded (see VLCPlayerCoordinator.applyMediaOptions) so either
    /// way it can keep up. On by default on macOS, where VideoToolbox handles
    /// deinterlacing in hardware.
    static var deinterlaceDefault: Bool {
        #if os(tvOS) || os(iOS)
            false
        #else
            true
        #endif
    }

    // MARK: - VLCKit options

    /// Storage keys and defaults for the VLCKit engine. Every libvlc option the
    /// player applies is surfaced as a user setting; the defaults reproduce the
    /// values the engine previously hard-coded.
    enum VLC {
        static let hardwareDecodeKey = "player.vlc.hardwareDecode"
        static let decodeThreadsKey = "player.vlc.decodeThreads"
        static let skipFramesKey = "player.vlc.skipFrames"
        static let dropLateFramesKey = "player.vlc.dropLateFrames"
        static let httpReconnectKey = "player.vlc.httpReconnect"
        static let deinterlaceModeKey = "player.vlc.deinterlaceMode"
        static let liveBufferKey = "player.vlc.liveBuffer"
        static let vodBufferKey = "player.vlc.vodBuffer"
        static let clockJitterKey = "player.vlc.clockJitter"
        static let clockSynchroKey = "player.vlc.clockSynchro"

        static let hardwareDecodeDefault = true
        /// 0 == let FFmpeg pick (`auto`).
        static let decodeThreadsDefault = 0
        static let skipFramesDefault = true
        static let dropLateFramesDefault = true
        static let httpReconnectDefault = true
        /// Network/live caching for live streams, in milliseconds.
        static let liveBufferDefault = 3000
        /// Network/file caching for on-demand streams, in milliseconds.
        static let vodBufferDefault = 1500

        /// Every persisted VLCKit option key, including the legacy top-level
        /// deinterlace toggle surfaced in the VLC options. Used to wipe the
        /// stored values so each `@AppStorage` binding reverts to its default.
        static var allKeys: [String] {
            [
                hardwareDecodeKey, decodeThreadsKey, skipFramesKey, dropLateFramesKey,
                httpReconnectKey, deinterlaceModeKey, liveBufferKey, vodBufferKey,
                clockJitterKey, clockSynchroKey, PlayerSettings.deinterlaceKey
            ]
        }

        /// Clear every stored VLCKit option so the engine and its settings UI
        /// fall back to the built-in defaults.
        static func resetToDefaults() {
            let defaults = UserDefaults.standard
            for key in allKeys {
                defaults.removeObject(forKey: key)
            }
        }
    }

    // MARK: - KSPlayer options

    /// Storage keys and defaults for the KSPlayer engine, mapped 1:1 onto
    /// `KSOptions` fields. Defaults match `KSOptions`' own defaults except where
    /// the app deliberately diverged (asynchronous decompression on, so the
    /// hardware path actually engages — see the KSPlayer hardware-decode gate;
    /// subtitle auto-select off, so playback doesn't start with subtitles
    /// showing on every open).
    enum KSPlayer {
        static let hardwareDecodeKey = "player.ks.hardwareDecode"
        static let asyncDecompressionKey = "player.ks.asyncDecompression"
        static let secondOpenKey = "player.ks.secondOpen"
        static let accurateSeekKey = "player.ks.accurateSeek"
        static let loopPlayKey = "player.ks.loopPlay"
        static let systemProxyKey = "player.ks.systemProxy"
        static let autoDeinterlaceKey = "player.ks.autoDeinterlace"
        static let autoRotateKey = "player.ks.autoRotate"
        static let adaptiveKey = "player.ks.adaptive"
        static let noBufferKey = "player.ks.noBuffer"
        static let codecLowDelayKey = "player.ks.codecLowDelay"
        static let autoPipKey = "player.ks.autoPip"
        static let liveBufferKey = "player.ks.liveBuffer"
        static let vodBufferKey = "player.ks.vodBuffer"
        static let maxBufferKey = "player.ks.maxBuffer"
        static let primaryEngineKey = "player.ks.primaryEngine"

        static let hardwareDecodeDefault = true
        static let asyncDecompressionDefault = true
        static let secondOpenDefault = false
        static let accurateSeekDefault = false
        static let loopPlayDefault = false
        static let systemProxyDefault = true
        static let autoDeinterlaceDefault = false
        static let autoRotateDefault = true
        static let adaptiveDefault = true
        static let noBufferDefault = false
        static let codecLowDelayDefault = false
        static let autoPipDefault = true
        /// Minimum forward buffer for live streams, in seconds.
        static let liveBufferDefault = 4
        /// Minimum forward buffer for on-demand streams, in seconds.
        static let vodBufferDefault = 8
        /// Maximum buffer, in seconds.
        static let maxBufferDefault = 30

        /// Every persisted KSPlayer option key. Used to wipe the stored values
        /// so each `@AppStorage` binding reverts to its default.
        static var allKeys: [String] {
            [
                hardwareDecodeKey, asyncDecompressionKey, secondOpenKey, accurateSeekKey,
                loopPlayKey, systemProxyKey, autoDeinterlaceKey, autoRotateKey,
                adaptiveKey, noBufferKey, codecLowDelayKey, autoPipKey,
                liveBufferKey, vodBufferKey, maxBufferKey,
                primaryEngineKey
            ]
        }

        /// Clear every stored KSPlayer option so the engine and its settings UI
        /// fall back to the built-in defaults.
        static func resetToDefaults() {
            let defaults = UserDefaults.standard
            for key in allKeys {
                defaults.removeObject(forKey: key)
            }
        }
    }

    // MARK: - Lume Engine options

    /// Storage keys and defaults for the Lume Engine, mapped onto
    /// `PlayerConfiguration` / `DemuxerOptions` fields. The defaults reproduce
    /// the values the coordinator previously hard-coded (1 s live / 2 s VOD
    /// buffer target, 15 s network timeout) and the engine's own defaults for
    /// everything else.
    enum Lume {
        static let hardwareDecodeKey = "player.lume.hardwareDecode"
        static let deinterlaceModeKey = "player.lume.deinterlaceMode"
        static let deinterlaceRateKey = "player.lume.deinterlaceRate"
        static let httpReconnectKey = "player.lume.httpReconnect"
        static let liveBufferKey = "player.lume.liveBuffer"
        static let vodBufferKey = "player.lume.vodBuffer"
        static let videoQueueDepthKey = "player.lume.videoQueueDepth"
        static let audioQueueDepthKey = "player.lume.audioQueueDepth"
        static let stallThresholdKey = "player.lume.stallThreshold"
        static let ioTimeoutKey = "player.lume.ioTimeout"
        static let probeSizeKey = "player.lume.probeSize"
        static let analyzeDurationKey = "player.lume.analyzeDuration"

        static let hardwareDecodeDefault = true
        static let httpReconnectDefault = true
        /// Buffer target before starting/resuming a live stream, in milliseconds.
        static let liveBufferDefault = 1000
        /// Buffer target before starting/resuming an on-demand stream, in milliseconds.
        static let vodBufferDefault = 2000
        /// Decoded-video channel capacity, in frames. Each slot retains a full
        /// decoded pixel buffer, so 4K content pays ~12 MB per slot.
        static let videoQueueDepthDefault = 8
        /// Decoded-audio channel capacity, in frames.
        static let audioQueueDepthDefault = 48
        /// Seconds without playhead progress before the stall watchdog fires.
        static let stallThresholdDefault = 8

        /// Every persisted Lume Engine option key. Used to wipe the stored
        /// values so each `@AppStorage` binding reverts to its default.
        static var allKeys: [String] {
            [
                hardwareDecodeKey, deinterlaceModeKey, deinterlaceRateKey,
                httpReconnectKey, liveBufferKey, vodBufferKey,
                videoQueueDepthKey, audioQueueDepthKey, stallThresholdKey,
                ioTimeoutKey, probeSizeKey, analyzeDurationKey
            ]
        }

        /// Clear every stored Lume Engine option so the engine and its settings
        /// UI fall back to the built-in defaults.
        static func resetToDefaults() {
            let defaults = UserDefaults.standard
            for key in allKeys {
                defaults.removeObject(forKey: key)
            }
        }
    }
}
