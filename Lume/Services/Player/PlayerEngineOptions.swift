//
//  PlayerEngineOptions.swift
//  Lume
//
//  The per-engine playback option model: the pickable choices (decode threads,
//  deinterlace modes, clock tuning, buffer presets) and the two snapshot structs
//  the engines read at configure time. The settings UI writes plain values to
//  `UserDefaults` via `@AppStorage`; the engines read them back here, so neither
//  side has to thread a growing argument list through the player.
//

import Foundation

// MARK: - VLCKit choices

/// FFmpeg decode-thread count exposed by libvlc's `avcodec-threads`. `0` lets
/// FFmpeg choose based on the host's core count.
enum VLCDecodeThreads: Int, CaseIterable, Identifiable {
    case auto = 0
    case one = 1
    case two = 2
    case four = 4
    case six = 6
    case eight = 8

    var id: Int {
        rawValue
    }

    var label: String {
        self == .auto ? String(localized: "Automatic") : "\(rawValue)"
    }
}

/// libvlc deinterlace algorithms (`deinterlace-mode`). The raw values are the
/// exact filter names passed to libvlc.
enum VLCDeinterlaceMode: String, CaseIterable, Identifiable {
    case blend
    case bob
    case linear
    case algorithmX = "x"
    case yadif
    case yadif2x
    case mean
    case discard

    var id: String {
        rawValue
    }

    var label: String {
        switch self {
        case .blend: "Blend"
        case .bob: "Bob"
        case .linear: "Linear"
        case .algorithmX: "X"
        case .yadif: "Yadif"
        case .yadif2x: "Yadif (2x)"
        case .mean: "Mean"
        case .discard: "Discard"
        }
    }
}

/// libvlc `clock-jitter` tuning (input clock jitter tolerance, ms). `.auto`
/// leaves the option unset so libvlc keeps its built-in default.
enum VLCClockJitter: Int, CaseIterable, Identifiable {
    case auto = -1
    case off = 0
    case low = 200
    case medium = 500
    case high = 1000

    var id: Int {
        rawValue
    }

    /// The value to emit to libvlc, or `nil` to leave the option unset.
    var optionValue: Int? {
        self == .auto ? nil : rawValue
    }

    var label: String {
        switch self {
        case .auto: String(localized: "Default")
        case .off: "0 ms"
        default: "\(rawValue) ms"
        }
    }
}

/// libvlc `clock-synchro` (input clock synchronisation). `.automatic` leaves
/// the option unset.
enum VLCClockSynchro: Int, CaseIterable, Identifiable {
    case automatic = -1
    case disabled = 0
    case enabled = 1

    var id: Int {
        rawValue
    }

    /// The value to emit to libvlc, or `nil` to leave the option unset.
    var optionValue: Int? {
        self == .automatic ? nil : rawValue
    }

    var label: String {
        switch self {
        case .automatic: String(localized: "Automatic")
        case .disabled: String(localized: "Disabled")
        case .enabled: String(localized: "Enabled")
        }
    }
}

/// Caching presets (milliseconds) offered for VLC's live and on-demand buffers.
enum VLCCachingPreset {
    static let values = [300, 500, 1000, 1500, 2000, 3000, 5000]

    static func label(_ milliseconds: Int) -> String {
        "\(milliseconds) ms"
    }
}

// MARK: - KSPlayer choices

/// Which underlying KSPlayer engine handles playback first. KSPlayer tries this
/// engine and only falls back to the other when it fails to open a stream.
///
/// - `avPlayer`: Apple's AVFoundation player — efficient and native for HLS/MP4,
///   but it ignores most KSPlayer options (buffering, hardware decode, etc.) for
///   streams it can play itself.
/// - `ffmpeg`: KSPlayer's FFmpeg-based engine, which honours every option below
///   for all streams and supports the broadest range of formats.
enum KSPrimaryEngine: String, CaseIterable, Identifiable {
    case avPlayer
    case ffmpeg

    /// FFmpeg by default: it honours the buffering and decode options for every
    /// stream, where AVPlayer silently ignores most of them for HLS/MP4.
    static let defaultValue: KSPrimaryEngine = .ffmpeg

    var id: String {
        rawValue
    }

    var label: String {
        switch self {
        case .avPlayer: "AVPlayer"
        case .ffmpeg: "FFmpeg"
        }
    }
}

/// Forward-buffer presets (seconds) offered for KSPlayer's live and on-demand
/// streams.
enum KSBufferPreset {
    static let values = [1, 2, 4, 8, 16, 30]

    static func label(_ seconds: Int) -> String {
        "\(seconds) s"
    }
}

/// Maximum-buffer presets (seconds) for KSPlayer.
enum KSMaxBufferPreset {
    static let values = [10, 20, 30, 60, 120]

    static func label(_ seconds: Int) -> String {
        "\(seconds) s"
    }
}

// MARK: - Lume Engine choices

/// When the Lume Engine runs its deinterlacer. Unlike VLCKit's toggle, leaving
/// this on costs nothing for progressive streams and does not give up hardware
/// decoding for interlaced ones — the engine downloads VideoToolbox frames and
/// filters them, rather than falling back to a software decoder.
enum LumeDeinterlaceMode: String, CaseIterable, Identifiable {
    /// Show fields woven, as the stream carries them.
    case off
    /// Filter once the decoder reports interlaced frames.
    case auto
    /// Filter regardless of what the stream claims — for IPTV transcoders that
    /// ship interlaced content without flagging it.
    case always

    static let defaultValue: LumeDeinterlaceMode = .auto

    var id: String {
        rawValue
    }

    var label: String {
        switch self {
        case .off: String(localized: "Off")
        case .auto: String(localized: "Automatic")
        case .always: String(localized: "Always")
        }
    }
}

/// How many frames the Lume Engine's deinterlacer emits per interlaced frame.
enum LumeDeinterlaceRate: String, CaseIterable, Identifiable {
    /// One frame per field: 1080i50 becomes 1080p50.
    case field
    /// One frame per input frame: 1080i50 becomes 1080p25.
    case frame

    static let defaultValue: LumeDeinterlaceRate = .field

    var id: String {
        rawValue
    }

    var label: String {
        switch self {
        case .field: String(localized: "Doubled")
        case .frame: String(localized: "Original")
        }
    }
}

/// Buffer-target presets (milliseconds of decoded media held before playback
/// starts or resumes) offered for the Lume Engine's live and on-demand streams.
enum LumeBufferPreset {
    static let values = [500, 1000, 2000, 3000, 5000, 8000]

    static func label(_ milliseconds: Int) -> String {
        "\(milliseconds) ms"
    }
}

/// Decoded-video channel capacities, in frames. Each slot retains a full
/// decoded pixel buffer (a 4K frame is ~12 MB), so the presets stay small.
enum LumeVideoQueuePreset {
    static let values = [4, 8, 12, 16, 24]

    static func label(_ frames: Int) -> String {
        String(localized: "\(frames) frames")
    }
}

/// Decoded-audio channel capacities, in frames. Audio frames are tiny compared
/// to video, so deeper queues are cheap and smooth out bursty demux timing on
/// high-channel-count (e.g. Atmos) streams.
enum LumeAudioQueuePreset {
    static let values = [24, 48, 96, 192]

    static func label(_ frames: Int) -> String {
        String(localized: "\(frames) frames")
    }
}

/// Stall-watchdog thresholds (seconds without playhead progress before the
/// engine reports a stall and Lume's retry controller reconnects).
enum LumeStallThresholdPreset {
    static let values = [4, 8, 15, 30]

    static func label(_ seconds: Int) -> String {
        "\(seconds) s"
    }
}

/// Blocking network-I/O timeout applied to reads mid-stream. `.off` leaves the
/// engine's interrupt-based open timeout as the only bound.
enum LumeIOTimeout: Int, CaseIterable, Identifiable {
    case off = 0
    case fiveSeconds = 5
    case tenSeconds = 10
    case fifteenSeconds = 15
    case thirtySeconds = 30
    case sixtySeconds = 60

    static let defaultValue: LumeIOTimeout = .fifteenSeconds

    var id: Int {
        rawValue
    }

    /// The value handed to `DemuxerOptions.ioTimeout` (microseconds), or `nil`
    /// to disable the read timeout.
    var optionValue: Int64? {
        self == .off ? nil : Int64(rawValue) * 1_000_000
    }

    var label: String {
        self == .off ? String(localized: "Off") : "\(rawValue) s"
    }
}

/// How many bytes FFmpeg reads to identify streams before playback (`probesize`).
/// `.auto` keeps FFmpeg's default; larger values find late-appearing tracks in
/// messy muxes at the cost of a slower start.
enum LumeProbeSize: Int, CaseIterable, Identifiable {
    case auto = 0
    case oneMB = 1
    case twoMB = 2
    case fiveMB = 5
    case tenMB = 10
    case twentyMB = 20

    var id: Int {
        rawValue
    }

    /// The value handed to `DemuxerOptions.probeSize` (bytes), or `nil` to keep
    /// FFmpeg's default.
    var optionValue: Int64? {
        self == .auto ? nil : Int64(rawValue) * 1_048_576
    }

    var label: String {
        self == .auto ? String(localized: "Default") : "\(rawValue) MB"
    }
}

/// How long FFmpeg analyses the stream to determine formats (`analyzeduration`).
/// `.auto` keeps FFmpeg's default.
enum LumeAnalyzeDuration: Int, CaseIterable, Identifiable {
    case auto = 0
    case oneSecond = 1
    case twoSeconds = 2
    case fiveSeconds = 5
    case tenSeconds = 10

    var id: Int {
        rawValue
    }

    /// The value handed to `DemuxerOptions.maxAnalyzeDuration` (microseconds),
    /// or `nil` to keep FFmpeg's default.
    var optionValue: Int64? {
        self == .auto ? nil : Int64(rawValue) * 1_000_000
    }

    var label: String {
        self == .auto ? String(localized: "Default") : "\(rawValue) s"
    }
}

// MARK: - Snapshots

/// A point-in-time read of every VLCKit option, taken when the coordinator
/// starts (or reloads) a stream.
struct VLCPlayerOptions {
    var hardwareDecode: Bool
    var decodeThreads: Int
    var skipFrames: Bool
    var dropLateFrames: Bool
    var httpReconnect: Bool
    var deinterlace: Bool
    var deinterlaceMode: String
    var liveBuffer: Int
    var vodBuffer: Int
    /// `nil` when the user left the clock options on their automatic default,
    /// in which case the option is not emitted to libvlc at all.
    var clockJitter: Int?
    var clockSynchro: Int?

    static func load(from defaults: UserDefaults = .standard) -> VLCPlayerOptions {
        let jitter = VLCClockJitter(rawValue: defaults.integer(PlayerSettings.VLC.clockJitterKey, default: VLCClockJitter.auto.rawValue)) ?? .auto
        let synchro = VLCClockSynchro(rawValue: defaults.integer(PlayerSettings.VLC.clockSynchroKey, default: VLCClockSynchro.automatic.rawValue)) ?? .automatic
        return VLCPlayerOptions(
            hardwareDecode: defaults.bool(PlayerSettings.VLC.hardwareDecodeKey, default: PlayerSettings.VLC.hardwareDecodeDefault),
            decodeThreads: defaults.integer(PlayerSettings.VLC.decodeThreadsKey, default: PlayerSettings.VLC.decodeThreadsDefault),
            skipFrames: defaults.bool(PlayerSettings.VLC.skipFramesKey, default: PlayerSettings.VLC.skipFramesDefault),
            dropLateFrames: defaults.bool(PlayerSettings.VLC.dropLateFramesKey, default: PlayerSettings.VLC.dropLateFramesDefault),
            httpReconnect: defaults.bool(PlayerSettings.VLC.httpReconnectKey, default: PlayerSettings.VLC.httpReconnectDefault),
            deinterlace: defaults.bool(PlayerSettings.deinterlaceKey, default: PlayerSettings.deinterlaceDefault),
            deinterlaceMode: defaults.string(forKey: PlayerSettings.VLC.deinterlaceModeKey) ?? VLCDeinterlaceMode.blend.rawValue,
            liveBuffer: defaults.integer(PlayerSettings.VLC.liveBufferKey, default: PlayerSettings.VLC.liveBufferDefault),
            vodBuffer: defaults.integer(PlayerSettings.VLC.vodBufferKey, default: PlayerSettings.VLC.vodBufferDefault),
            clockJitter: jitter.optionValue,
            clockSynchro: synchro.optionValue
        )
    }
}

/// A point-in-time read of every KSPlayer option, taken when the engine view
/// builds its `KSOptions`.
struct KSPlayerOptions {
    var hardwareDecode: Bool
    var asyncDecompression: Bool
    var secondOpen: Bool
    var accurateSeek: Bool
    var loopPlay: Bool
    var systemProxy: Bool
    var autoDeinterlace: Bool
    var autoRotate: Bool
    var adaptive: Bool
    var noBuffer: Bool
    var codecLowDelay: Bool
    var autoPip: Bool
    var primaryEngine: KSPrimaryEngine
    /// Forward-buffer durations, in seconds.
    var liveBuffer: Int
    var vodBuffer: Int
    var maxBuffer: Int

    static func load(from defaults: UserDefaults = .standard) -> KSPlayerOptions {
        KSPlayerOptions(
            hardwareDecode: defaults.bool(PlayerSettings.KSPlayer.hardwareDecodeKey, default: PlayerSettings.KSPlayer.hardwareDecodeDefault),
            asyncDecompression: defaults.bool(PlayerSettings.KSPlayer.asyncDecompressionKey, default: PlayerSettings.KSPlayer.asyncDecompressionDefault),
            secondOpen: defaults.bool(PlayerSettings.KSPlayer.secondOpenKey, default: PlayerSettings.KSPlayer.secondOpenDefault),
            accurateSeek: defaults.bool(PlayerSettings.KSPlayer.accurateSeekKey, default: PlayerSettings.KSPlayer.accurateSeekDefault),
            loopPlay: defaults.bool(PlayerSettings.KSPlayer.loopPlayKey, default: PlayerSettings.KSPlayer.loopPlayDefault),
            systemProxy: defaults.bool(PlayerSettings.KSPlayer.systemProxyKey, default: PlayerSettings.KSPlayer.systemProxyDefault),
            autoDeinterlace: defaults.bool(PlayerSettings.KSPlayer.autoDeinterlaceKey, default: PlayerSettings.KSPlayer.autoDeinterlaceDefault),
            autoRotate: defaults.bool(PlayerSettings.KSPlayer.autoRotateKey, default: PlayerSettings.KSPlayer.autoRotateDefault),
            adaptive: defaults.bool(PlayerSettings.KSPlayer.adaptiveKey, default: PlayerSettings.KSPlayer.adaptiveDefault),
            noBuffer: defaults.bool(PlayerSettings.KSPlayer.noBufferKey, default: PlayerSettings.KSPlayer.noBufferDefault),
            codecLowDelay: defaults.bool(PlayerSettings.KSPlayer.codecLowDelayKey, default: PlayerSettings.KSPlayer.codecLowDelayDefault),
            autoPip: defaults.bool(PlayerSettings.KSPlayer.autoPipKey, default: PlayerSettings.KSPlayer.autoPipDefault),
            primaryEngine: KSPrimaryEngine(rawValue: defaults.string(forKey: PlayerSettings.KSPlayer.primaryEngineKey) ?? "") ?? .defaultValue,
            liveBuffer: defaults.integer(PlayerSettings.KSPlayer.liveBufferKey, default: PlayerSettings.KSPlayer.liveBufferDefault),
            vodBuffer: defaults.integer(PlayerSettings.KSPlayer.vodBufferKey, default: PlayerSettings.KSPlayer.vodBufferDefault),
            maxBuffer: defaults.integer(PlayerSettings.KSPlayer.maxBufferKey, default: PlayerSettings.KSPlayer.maxBufferDefault)
        )
    }
}

/// A point-in-time read of every Lume Engine option, taken when the coordinator
/// builds its `PlayerConfiguration`.
struct LumeEngineOptions {
    var hardwareDecode: Bool
    var deinterlaceMode: LumeDeinterlaceMode
    var deinterlaceRate: LumeDeinterlaceRate
    var httpReconnect: Bool
    /// Buffer targets before starting/resuming playback, in milliseconds.
    var liveBuffer: Int
    var vodBuffer: Int
    /// Decoded frame-channel capacities, in frames.
    var videoQueueDepth: Int
    var audioQueueDepth: Int
    /// Stall-watchdog threshold, in seconds.
    var stallThreshold: Int
    /// `nil` when the user chose the automatic/off choice, in which case the
    /// engine keeps its own default (or, for the timeout, no read timeout).
    var ioTimeout: Int64?
    var probeSize: Int64?
    var analyzeDuration: Int64?

    static func load(from defaults: UserDefaults = .standard) -> LumeEngineOptions {
        let ioTimeout = LumeIOTimeout(rawValue: defaults.integer(PlayerSettings.Lume.ioTimeoutKey, default: LumeIOTimeout.defaultValue.rawValue)) ?? .defaultValue
        let probeSize = LumeProbeSize(rawValue: defaults.integer(PlayerSettings.Lume.probeSizeKey, default: LumeProbeSize.auto.rawValue)) ?? .auto
        let analyzeDuration = LumeAnalyzeDuration(rawValue: defaults.integer(PlayerSettings.Lume.analyzeDurationKey, default: LumeAnalyzeDuration.auto.rawValue)) ?? .auto
        let deinterlaceMode = LumeDeinterlaceMode(rawValue: defaults.string(forKey: PlayerSettings.Lume.deinterlaceModeKey) ?? "") ?? .defaultValue
        let deinterlaceRate = LumeDeinterlaceRate(rawValue: defaults.string(forKey: PlayerSettings.Lume.deinterlaceRateKey) ?? "") ?? .defaultValue
        return LumeEngineOptions(
            hardwareDecode: defaults.bool(PlayerSettings.Lume.hardwareDecodeKey, default: PlayerSettings.Lume.hardwareDecodeDefault),
            deinterlaceMode: deinterlaceMode,
            deinterlaceRate: deinterlaceRate,
            httpReconnect: defaults.bool(PlayerSettings.Lume.httpReconnectKey, default: PlayerSettings.Lume.httpReconnectDefault),
            liveBuffer: defaults.integer(PlayerSettings.Lume.liveBufferKey, default: PlayerSettings.Lume.liveBufferDefault),
            vodBuffer: defaults.integer(PlayerSettings.Lume.vodBufferKey, default: PlayerSettings.Lume.vodBufferDefault),
            videoQueueDepth: defaults.integer(PlayerSettings.Lume.videoQueueDepthKey, default: PlayerSettings.Lume.videoQueueDepthDefault),
            audioQueueDepth: defaults.integer(PlayerSettings.Lume.audioQueueDepthKey, default: PlayerSettings.Lume.audioQueueDepthDefault),
            stallThreshold: defaults.integer(PlayerSettings.Lume.stallThresholdKey, default: PlayerSettings.Lume.stallThresholdDefault),
            ioTimeout: ioTimeout.optionValue,
            probeSize: probeSize.optionValue,
            analyzeDuration: analyzeDuration.optionValue
        )
    }
}

// MARK: - Preferred track languages

/// A point-in-time read of the engine-independent preferred track languages,
/// taken when a stream is configured (the preference is deliberately not
/// re-read mid-session). An empty list means no preference, and every engine
/// then leaves track selection exactly as the container asks for it.
nonisolated struct PlayerLanguageOptions {
    /// Bare `de`-style codes, normalized on load: `AVMediaSelectionGroup`'s
    /// preferred-language filter and LumeEngine's `PlayerConfiguration` both
    /// need real language identifiers rather than something to match on, and
    /// `TrackLanguageMatcher` normalizes its own input anyway. Entries that
    /// name no single language are dropped.
    var preferredAudioLanguages: [String]

    /// Normalized like `preferredAudioLanguages`; always empty while the
    /// Subtitle Languages toggle is off.
    var preferredSubtitleLanguages: [String] = []

    static func load(from defaults: UserDefaults = .standard) -> PlayerLanguageOptions {
        let enabled = defaults.bool(
            PlayerSettings.Language.autoSelectSubtitlesKey,
            default: PlayerSettings.Language.autoSelectSubtitlesDefault
        )
        let subtitleCodes = enabled ? codes(
            defaults, PlayerSettings.Language.preferredSubtitleLanguagesKey,
            PlayerSettings.Language.preferredSubtitleLanguagesDefault
        ) : []
        return PlayerLanguageOptions(
            preferredAudioLanguages: codes(
                defaults, PlayerSettings.Language.preferredAudioLanguagesKey,
                PlayerSettings.Language.preferredAudioLanguagesDefault
            ),
            preferredSubtitleLanguages: subtitleCodes
        )
    }

    private static func codes(_ defaults: UserDefaults, _ key: String, _ fallback: String) -> [String] {
        let stored = PreferredLanguageList.decode(defaults.string(forKey: key) ?? fallback)
        return PreferredLanguageList.normalized(stored.compactMap(TrackLanguageMatcher.normalize))
    }
}

// MARK: - UserDefaults default-aware reads

/// `@AppStorage` writes nothing until the user first changes a control, so a
/// plain `bool(forKey:)`/`integer(forKey:)` would read `false`/`0` for an
/// untouched setting rather than the intended default. These helpers fall back
/// to the supplied default when the key is absent, matching `@AppStorage`'s own
/// behaviour.
extension UserDefaults {
    nonisolated func bool(_ key: String, default def: Bool) -> Bool {
        object(forKey: key) == nil ? def : bool(forKey: key)
    }

    nonisolated func integer(_ key: String, default def: Int) -> Int {
        object(forKey: key) == nil ? def : integer(forKey: key)
    }

    nonisolated func float(_ key: String, default def: Float) -> Float {
        object(forKey: key) == nil ? def : float(forKey: key)
    }
}
