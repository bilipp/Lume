//
//  AetherEngineOptions.swift
//  Lume
//
//  AetherEngine's curated option set: the pickable choices, the snapshot read
//  from `UserDefaults`, and the pure mapping onto the values a load hands the
//  engine. AetherEngine's own types stay behind `LumeAetherBridge`, so the
//  mapping produces `AetherLoadPlan`, whose raw values match the engine's
//  enums one-to-one. Diagnostic flags and the trait-gated options (object
//  audio rendering, dual-layer HDR) are deliberately absent.
//

import Foundation

// MARK: - Settings

extension PlayerSettings {
    /// Storage keys and defaults for AetherEngine's curated option set, read by
    /// `AetherEngineOptions.load(from:)`. Device-local, never synced. The
    /// defaults match `LoadOptions`' own, except the live join profile (fast
    /// zap) and Match Content (on; only honoured on tvOS). Native remote HLS,
    /// when turned on, only applies to live HLS sources.
    nonisolated enum Aether {
        static let decodePathKey = "player.aether.decodePath"
        static let escalateToSoftwareKey = "player.aether.escalateToSoftware"
        static let deinterlaceModeKey = "player.aether.deinterlaceMode"
        static let deinterlaceFieldRateKey = "player.aether.deinterlaceFieldRate"
        static let liveJoinProfileKey = "player.aether.liveJoinProfile"
        static let forwardBufferSegmentsKey = "player.aether.forwardBufferSegments"
        static let probeSizeKey = "player.aether.probeSize"
        static let analyzeDurationKey = "player.aether.analyzeDuration"
        static let nativeRemoteHLSKey = "player.aether.nativeRemoteHLS"
        static let audioBridgeModeKey = "player.aether.audioBridgeMode"
        static let dynamicRangeKey = "player.aether.dynamicRange"
        static let upscaleLowResolutionKey = "player.aether.upscaleLowResolution"
        static let upscaleFullHDKey = "player.aether.upscaleFullHD"
        static let untaggedVideoColorKey = "player.aether.untaggedVideoColor"
        static let bitmapSubtitleTextKey = "player.aether.bitmapSubtitleText"
        static let audioDelayKey = "player.aether.audioDelay"
        static let prepareNativeSubtitlesKey = "player.aether.prepareNativeSubtitles"
        static let matchContentKey = "player.aether.matchContent"

        static let decodePathDefault = AetherDecodePath.automatic
        static let escalateToSoftwareDefault = true
        static let deinterlaceModeDefault = AetherDeinterlaceMode.auto
        static let deinterlaceFieldRateDefault = AetherDeinterlaceFieldRate.field
        /// Fast zap, unlike the engine: IPTV origins deliver at 1x, and the
        /// standard profile's 4 s segments hold the first frame back ~18 s.
        static let liveJoinProfileDefault = AetherLiveJoinProfile.fastZap
        /// 0 keeps the engine's own window (10 segments, ~40 s).
        static let forwardBufferSegmentsDefault = 0
        static let probeSizeDefault = AetherProbeSize.auto
        static let analyzeDurationDefault = AetherAnalyzeDuration.auto
        /// Off, like the engine: AVPlayer plays some IPTV HLS channels as
        /// sound only, which Aether's own live-ingest path decodes.
        static let nativeRemoteHLSDefault = false
        static let audioBridgeModeDefault = AetherAudioBridgeMode.surroundCompat
        static let dynamicRangeDefault = AetherDynamicRangeHandling.automatic
        static let upscaleLowResolutionDefault = false
        /// Off, like the engine: it moves every 1080p title onto the
        /// software path.
        static let upscaleFullHDDefault = false
        static let untaggedVideoColorDefault = AetherUntaggedVideoColor.standard
        static let bitmapSubtitleTextDefault = false
        /// Audio presentation offset, in milliseconds; positive plays audio later.
        static let audioDelayDefault = 0
        static let prepareNativeSubtitlesDefault = false
        static let matchContentDefault = true

        /// Every persisted AetherEngine option key. Used to wipe the stored
        /// values so each `@AppStorage` binding reverts to its default.
        static var allKeys: [String] {
            [
                decodePathKey, escalateToSoftwareKey, deinterlaceModeKey,
                deinterlaceFieldRateKey, liveJoinProfileKey, forwardBufferSegmentsKey,
                probeSizeKey, analyzeDurationKey, nativeRemoteHLSKey,
                audioBridgeModeKey, dynamicRangeKey, upscaleLowResolutionKey,
                upscaleFullHDKey, untaggedVideoColorKey, bitmapSubtitleTextKey,
                audioDelayKey, prepareNativeSubtitlesKey, matchContentKey
            ]
        }

        /// Clear every stored AetherEngine option so the engine and its
        /// settings UI fall back to the built-in defaults.
        static func resetToDefaults(in defaults: UserDefaults = .standard) {
            for key in allKeys {
                defaults.removeObject(forKey: key)
            }
        }
    }
}

// MARK: - Choices

/// A pickable AetherEngine option, identified by the raw value it is stored as.
nonisolated protocol AetherChoice: CaseIterable, Identifiable, RawRepresentable where RawValue: Hashable {
    var label: String { get }
}

nonisolated extension AetherChoice {
    var id: RawValue {
        rawValue
    }
}

/// `LoadOptions.preferredDecodePath`.
nonisolated enum AetherDecodePath: String, AetherChoice {
    case automatic
    case software

    var label: String {
        switch self {
        case .automatic: String(localized: "Automatic")
        case .software: String(localized: "Software")
        }
    }
}

/// `LoadOptions.deinterlaceMode`: the GPU deinterlacer where the device has
/// one, or always the software filter.
nonisolated enum AetherDeinterlaceMode: String, AetherChoice {
    case auto
    case software

    var label: String {
        switch self {
        case .auto: String(localized: "Automatic")
        case .software: String(localized: "Software")
        }
    }
}

/// `LoadOptions.untaggedVideoColor`: what a 10-bit stream that declares no
/// primaries, transfer or matrix is shown as. The engine leaves 8-bit, tagged
/// and Dolby Vision streams alone, so a choice here is safe for every title.
nonisolated enum AetherUntaggedVideoColor: String, AetherChoice {
    case standard
    case hdr10
    case hlg

    var label: String {
        switch self {
        case .standard: String(localized: "Standard")
        case .hdr10: "HDR10"
        case .hlg: "HLG"
        }
    }
}

/// `LoadOptions.deinterlaceFieldRate`; only the hardware deinterlacer honours it.
nonisolated enum AetherDeinterlaceFieldRate: String, AetherChoice {
    /// One frame per field: 1080i50 becomes 1080p50.
    case field
    /// One frame per input frame: 1080i50 becomes 1080p25.
    case frame

    var label: String {
        switch self {
        case .field: String(localized: "Doubled")
        case .frame: String(localized: "Original")
        }
    }
}

/// `LoadOptions.liveJoinProfile`. Fast zap cuts shorter live segments so a
/// channel starts sooner, at the cost of more rebuffering on bursty origins.
nonisolated enum AetherLiveJoinProfile: String, AetherChoice {
    case standard
    case fastZap

    var label: String {
        switch self {
        case .standard: String(localized: "Standard")
        case .fastZap: String(localized: "Fast Zap")
        }
    }
}

/// `LoadOptions.audioBridgeMode`: how audio that can't be passed through as-is
/// is re-encoded for the system player.
nonisolated enum AetherAudioBridgeMode: String, AetherChoice {
    /// Lossy multichannel that every sink accepts, including legacy ARC.
    case surroundCompat
    /// Lossless multichannel PCM; needs a receiver that takes it.
    case lossless

    var label: String {
        switch self {
        case .surroundCompat: String(localized: "Surround Compatible")
        case .lossless: String(localized: "Lossless")
        }
    }
}

/// `LoadOptions.dolbyVisionHandling`. Labels stay technical: no trademarks.
nonisolated enum AetherDynamicRangeHandling: String, AetherChoice {
    case automatic
    /// Present only the HDR10/HLG base layer of a layered HDR stream.
    case baseLayerOnly

    var label: String {
        switch self {
        case .automatic: String(localized: "Automatic")
        case .baseLayerOnly: String(localized: "HDR Base Layer Only")
        }
    }
}

/// `LoadOptions.probesize`. `.auto` keeps the engine default (50 MB), except
/// on live loads.
nonisolated enum AetherProbeSize: Int, AetherChoice {
    case auto = 0
    case oneMB = 1
    case twoMB = 2
    case fiveMB = 5
    case tenMB = 10
    case twentyMB = 20

    /// Bytes, or `nil` to keep the engine default.
    var optionValue: Int64? {
        self == .auto ? nil : Int64(rawValue) * 1_048_576
    }

    /// What `.auto` asks for on a live load. The engine's own 50 MiB lets a
    /// channel carrying data-only streams (ID3, SCTE-35), which never resolve
    /// a codec, analyse until Lume's startup watchdog gives up.
    static let liveAutoBytes: Int64 = 5 * 1_048_576

    func optionValue(isLive: Bool) -> Int64? {
        self == .auto && isLive ? Self.liveAutoBytes : optionValue
    }

    var label: String {
        self == .auto ? String(localized: "Default") : "\(rawValue) MB"
    }
}

/// `LoadOptions.maxAnalyzeDuration`. `.auto` keeps the engine default, except
/// on live loads.
nonisolated enum AetherAnalyzeDuration: Int, AetherChoice {
    case auto = 0
    case oneSecond = 1
    case twoSeconds = 2
    case fiveSeconds = 5
    case tenSeconds = 10

    /// Microseconds, or `nil` to keep the engine default.
    var optionValue: Int64? {
        self == .auto ? nil : Int64(rawValue) * 1_000_000
    }

    /// What `.auto` asks for on a live load, in place of the engine's 60 s
    /// (see `AetherProbeSize.liveAutoBytes`).
    static let liveAutoMicroseconds: Int64 = 5 * 1_000_000

    func optionValue(isLive: Bool) -> Int64? {
        self == .auto && isLive ? Self.liveAutoMicroseconds : optionValue
    }

    var label: String {
        self == .auto ? String(localized: "Default") : "\(rawValue) s"
    }
}

/// `LoadOptions.forwardBufferSegments` presets. 0 keeps the engine's window;
/// the engine clamps anything below 4.
nonisolated enum AetherForwardBufferPreset {
    static let values = [0, 6, 10, 20, 40, 75, 150]

    static func optionValue(_ segments: Int) -> Int? {
        segments > 0 ? segments : nil
    }

    static func label(_ segments: Int) -> String {
        segments > 0 ? String(localized: "\(segments) segments") : String(localized: "Default")
    }
}

/// Audio delay presets, in milliseconds. Positive plays audio later.
nonisolated enum AetherAudioDelayPreset {
    static let values = [-500, -400, -300, -200, -150, -100, -50, 0, 50, 100, 150, 200, 300, 400, 500]

    static func label(_ milliseconds: Int) -> String {
        milliseconds > 0 ? "+\(milliseconds) ms" : "\(milliseconds) ms"
    }
}

// MARK: - Snapshot

/// A point-in-time read of every AetherEngine option, taken when a stream is
/// loaded.
nonisolated struct AetherEngineOptions: Equatable {
    var decodePath: AetherDecodePath
    var escalateToSoftware: Bool
    var deinterlaceMode: AetherDeinterlaceMode
    var deinterlaceFieldRate: AetherDeinterlaceFieldRate
    var liveJoinProfile: AetherLiveJoinProfile
    /// Segments; 0 keeps the engine default.
    var forwardBufferSegments: Int
    var probeSize: AetherProbeSize
    var analyzeDuration: AetherAnalyzeDuration
    var nativeRemoteHLS: Bool
    var audioBridgeMode: AetherAudioBridgeMode
    var dynamicRange: AetherDynamicRangeHandling
    var upscaleLowResolution: Bool
    var upscaleFullHD: Bool
    var untaggedVideoColor: AetherUntaggedVideoColor
    /// Milliseconds.
    var audioDelay: Int
    var prepareNativeSubtitles: Bool
    var bitmapSubtitleText: Bool
    /// The tvOS-only Match Content toggle: whether the engine writes the
    /// display criteria at all.
    var matchContent: Bool
    /// Pause Live TV (`PlayerSettings.Timeshift`); nil while Off.
    var timeshiftWindowSeconds: Double?

    static func load(from defaults: UserDefaults = .standard) -> AetherEngineOptions {
        typealias Keys = PlayerSettings.Aether
        return AetherEngineOptions(
            decodePath: AetherDecodePath(rawValue: defaults.string(forKey: Keys.decodePathKey) ?? "") ?? Keys.decodePathDefault,
            escalateToSoftware: defaults.bool(Keys.escalateToSoftwareKey, default: Keys.escalateToSoftwareDefault),
            deinterlaceMode: AetherDeinterlaceMode(rawValue: defaults.string(forKey: Keys.deinterlaceModeKey) ?? "") ?? Keys.deinterlaceModeDefault,
            deinterlaceFieldRate: AetherDeinterlaceFieldRate(rawValue: defaults.string(forKey: Keys.deinterlaceFieldRateKey) ?? "") ?? Keys.deinterlaceFieldRateDefault,
            liveJoinProfile: AetherLiveJoinProfile(rawValue: defaults.string(forKey: Keys.liveJoinProfileKey) ?? "") ?? Keys.liveJoinProfileDefault,
            forwardBufferSegments: max(0, defaults.integer(Keys.forwardBufferSegmentsKey, default: Keys.forwardBufferSegmentsDefault)),
            probeSize: AetherProbeSize(rawValue: defaults.integer(Keys.probeSizeKey, default: Keys.probeSizeDefault.rawValue)) ?? Keys.probeSizeDefault,
            analyzeDuration: AetherAnalyzeDuration(rawValue: defaults.integer(Keys.analyzeDurationKey, default: Keys.analyzeDurationDefault.rawValue)) ?? Keys.analyzeDurationDefault,
            nativeRemoteHLS: defaults.bool(Keys.nativeRemoteHLSKey, default: Keys.nativeRemoteHLSDefault),
            audioBridgeMode: AetherAudioBridgeMode(rawValue: defaults.string(forKey: Keys.audioBridgeModeKey) ?? "") ?? Keys.audioBridgeModeDefault,
            dynamicRange: AetherDynamicRangeHandling(rawValue: defaults.string(forKey: Keys.dynamicRangeKey) ?? "") ?? Keys.dynamicRangeDefault,
            upscaleLowResolution: defaults.bool(Keys.upscaleLowResolutionKey, default: Keys.upscaleLowResolutionDefault),
            upscaleFullHD: defaults.bool(Keys.upscaleFullHDKey, default: Keys.upscaleFullHDDefault),
            untaggedVideoColor: AetherUntaggedVideoColor(rawValue: defaults.string(forKey: Keys.untaggedVideoColorKey) ?? "") ?? Keys.untaggedVideoColorDefault,
            audioDelay: defaults.integer(Keys.audioDelayKey, default: Keys.audioDelayDefault),
            prepareNativeSubtitles: defaults.bool(Keys.prepareNativeSubtitlesKey, default: Keys.prepareNativeSubtitlesDefault),
            bitmapSubtitleText: defaults.bool(Keys.bitmapSubtitleTextKey, default: Keys.bitmapSubtitleTextDefault),
            matchContent: defaults.bool(Keys.matchContentKey, default: Keys.matchContentDefault),
            timeshiftWindowSeconds: PlayerSettings.Timeshift.windowSeconds(in: defaults)
        )
    }
}

// MARK: - Load mapping

/// What a load knows about the stream and where it plays.
nonisolated struct AetherLoadContext {
    /// Whether `url` names an HLS playlist, by its path extension.
    static func isHLS(_ url: URL) -> Bool {
        ["m3u8", "m3u"].contains(url.pathExtension.lowercased())
    }

    var isLive: Bool
    /// The stream URL is an HLS playlist. `nativeRemoteHLS` hands the URL to
    /// AVPlayer untouched, which can't play a raw MPEG-TS or MKV stream, so
    /// only an HLS source may take that route.
    var isHLSSource: Bool
    var httpHeaders: [String: String]?
    /// The playlist's custom User-Agent. Kept apart from `httpHeaders`, which
    /// carry credentials (`AetherLogSecrets`); it only joins them in the plan.
    var userAgent: String?
    /// Normalized preferred audio languages (`PlayerLanguageOptions`).
    var preferredAudioLanguages: [String]
    /// Normalized Subtitle Languages, already empty with the toggle off, for
    /// live and embedded loads, and after a carried subtitle pick (the carry
    /// outranks the preference).
    var preferredSubtitleLanguages: [String] = []
    /// A Multiview tile or guide preview: secondary output, no display
    /// criteria.
    var isEmbedded: Bool
    /// No view hosts the load (CarPlay): no rewind window.
    var isHeadless = false
    /// Whether the user's Match Content toggle applies on this platform.
    var honorsMatchContentToggle: Bool = {
        #if os(tvOS)
            true
        #else
            false
        #endif
    }()
}

/// The values a load hands AetherEngine. Field names follow `LoadOptions`;
/// enum raw values equal the engine's (`LiveJoinProfile` has none, so the
/// bridge switches on it). Fields Lume never sets keep the engine default and
/// are absent here.
nonisolated struct AetherLoadPlan: Equatable {
    nonisolated enum OutputRole: String {
        case primary
        case secondary
    }

    var httpHeaders: [String: String]
    var isLive: Bool
    var preferredAudioLanguages: [String]
    /// Empty for live channels and embedded loads.
    var preferredSubtitleLanguages: [String]
    var preferredDecodePath: AetherDecodePath
    var escalatesToSoftwarePath: Bool
    var deinterlaceMode: AetherDeinterlaceMode
    var deinterlaceFieldRate: AetherDeinterlaceFieldRate
    var liveJoinProfile: AetherLiveJoinProfile
    var forwardBufferSegments: Int?
    var probesize: Int64?
    var maxAnalyzeDuration: Int64?
    var nativeRemoteHLS: Bool
    var audioBridgeMode: AetherAudioBridgeMode
    var dolbyVisionHandling: AetherDynamicRangeHandling
    var upscalesLowResolutionVideo: Bool
    var upscalesFullHDVideo: Bool
    var untaggedVideoColor: AetherUntaggedVideoColor
    var audioDelaySeconds: Double
    var prepareNativeSubtitles: Bool
    /// Never on a Multiview tile or guide preview: the text recognition
    /// would run for cues nobody reads.
    var recognizesBitmapSubtitleText: Bool
    /// 1 for live HLS, else nil (uncapped). The engine's live HLS ingest
    /// fetches four segments in parallel and hands the demuxer a segment
    /// only once it has arrived whole, so on a join the first segment
    /// shares the link with the next three. One request at a time got
    /// the picture up about 0.5 s sooner per zap on an Apple TV (median
    /// 2.40 → 1.94 s). The engine keeps the ceiling for that origin for the
    /// rest of the process, so VOD from the same provider then runs on one
    /// request too; measured on that provider, movie starts were no
    /// slower (MKV, MP4, AVI).
    var maxConcurrentSourceRequests: Int?
    /// 1 s for live HLS, else nil (serve as soon as the minimum exists).
    /// 7.71.0 dropped the fastZap join's startup grace, so a cold origin
    /// (a channel a restreamer has just started) is served after two
    /// segments. On a loopback A/B against a just-started 1 s-GOP origin
    /// that put the first frame 1 s earlier but rebuffered ~2 s in every
    /// run; 7.59.0 waited one segment longer and never did. The engine ends
    /// the grace early once the next keyframe cannot arrive inside it, and
    /// ignores it for `.standard` joins and `nativeRemoteHLS`.
    var liveStartupGraceSeconds: Double?
    /// What a movie or episode may keep in `tmp/` beyond the playback
    /// window, so a backward seek is served from disk. The engine's own
    /// default is 2 GiB per session, which iOS and tvOS count as the app's
    /// data, and which stays behind when the system ends a suspended app
    /// mid-film. nil (the engine's sizing) for a Forward Buffer past
    /// `sessionCacheForwardBufferCeiling`: the engine stops prefetching at
    /// this budget, so it would cut the buffer the viewer asked for. The
    /// engine ignores it for live, which evicts behind its sliding window.
    var sessionCacheByteBudget: Int?
    /// The engine owns `preferredDisplayCriteria`. Off, the TV stays in the
    /// output format chosen in tvOS Settings.
    var writesDisplayCriteria: Bool
    var sharedOutputRole: OutputRole
    /// The rewindable span of a full-screen live channel (Pause Live TV);
    /// nil for VOD, embedded loads, the `nativeRemoteHLS` bypass and with
    /// the setting Off.
    var dvrWindowSeconds: Double?
    /// The disk that span may use; set exactly when `dvrWindowSeconds` is.
    var liveDVRByteBudget: Int64?

    static let sessionCacheByteBudget = 512 << 20
    /// Apple TV storage is small and purgeable, so it gets half.
    static let liveDVRByteBudget: Int64 = {
        #if os(tvOS)
            1 << 30
        #else
            2 << 30
        #endif
    }()

    /// The largest Forward Buffer preset the budget still holds: 40 segments
    /// of 4K HEVC are about 400 MB.
    static let sessionCacheForwardBufferCeiling = 40

    static func make(options: AetherEngineOptions, context: AetherLoadContext) -> AetherLoadPlan {
        // Aether's own Match Content toggle decides on tvOS (owner decision);
        // embedded tiles and previews never apply display criteria. The
        // engine's `matchContentEnabled` is not the switch: it only mirrors
        // the system flag, so the toggle hands the criteria to the host.
        let writesCriteria = !context.isEmbedded
            && (!context.honorsMatchContentToggle || options.matchContent)
        let nativeRemoteHLS = options.nativeRemoteHLS && context.isLive && context.isHLSSource
        let dvrWindowSeconds = context.isLive && !context.isEmbedded && !context.isHeadless && !nativeRemoteHLS
            ? options.timeshiftWindowSeconds : nil
        return AetherLoadPlan(
            httpHeaders: PlayableMedia.headers(context.httpHeaders, addingUserAgent: context.userAgent) ?? [:],
            isLive: context.isLive,
            preferredAudioLanguages: context.preferredAudioLanguages,
            preferredSubtitleLanguages: context.preferredSubtitleLanguages,
            preferredDecodePath: options.decodePath,
            escalatesToSoftwarePath: options.escalateToSoftware,
            deinterlaceMode: options.deinterlaceMode,
            deinterlaceFieldRate: options.deinterlaceFieldRate,
            liveJoinProfile: options.liveJoinProfile,
            forwardBufferSegments: AetherForwardBufferPreset.optionValue(options.forwardBufferSegments),
            probesize: options.probeSize.optionValue(isLive: context.isLive),
            maxAnalyzeDuration: options.analyzeDuration.optionValue(isLive: context.isLive),
            nativeRemoteHLS: nativeRemoteHLS,
            audioBridgeMode: options.audioBridgeMode,
            dolbyVisionHandling: options.dynamicRange,
            upscalesLowResolutionVideo: options.upscaleLowResolution,
            upscalesFullHDVideo: options.upscaleFullHD,
            untaggedVideoColor: options.untaggedVideoColor,
            audioDelaySeconds: Double(options.audioDelay) / 1000,
            prepareNativeSubtitles: options.prepareNativeSubtitles,
            recognizesBitmapSubtitleText: options.bitmapSubtitleText && !context.isEmbedded,
            maxConcurrentSourceRequests: context.isLive && context.isHLSSource ? 1 : nil,
            liveStartupGraceSeconds: context.isLive && context.isHLSSource ? 1 : nil,
            sessionCacheByteBudget: options.forwardBufferSegments > sessionCacheForwardBufferCeiling
                ? nil : sessionCacheByteBudget,
            writesDisplayCriteria: writesCriteria,
            sharedOutputRole: context.isEmbedded ? .secondary : .primary,
            dvrWindowSeconds: dvrWindowSeconds,
            liveDVRByteBudget: dvrWindowSeconds == nil ? nil : liveDVRByteBudget
        )
    }
}
