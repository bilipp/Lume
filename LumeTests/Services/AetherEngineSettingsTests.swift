import Foundation
@testable import Lume
import Testing

struct AetherEngineSettingsTests {
    private typealias Keys = PlayerSettings.Aether

    private static let fullScreen = AetherLoadContext(
        isLive: false,
        isHLSSource: false,
        httpHeaders: nil,
        preferredAudioLanguages: [],
        preferredSubtitleLanguages: [],
        isEmbedded: false,
        honorsMatchContentToggle: true
    )

    @Test func `keys live under player aether and are unique`() {
        #expect(Keys.allKeys.count == 18)
        #expect(Set(Keys.allKeys).count == Keys.allKeys.count)
        #expect(Keys.allKeys.allSatisfy { $0.hasPrefix("player.aether.") })
        #expect(Keys.matchContentKey == "player.aether.matchContent")
        #expect(Keys.nativeRemoteHLSKey == "player.aether.nativeRemoteHLS")
    }

    @Test func `untouched defaults load the documented values`() {
        withIsolatedDefaults { defaults in
            let options = AetherEngineOptions.load(from: defaults)
            #expect(options.decodePath == .automatic)
            #expect(options.escalateToSoftware)
            #expect(options.deinterlaceMode == .auto)
            #expect(options.deinterlaceFieldRate == .field)
            #expect(options.liveJoinProfile == .fastZap)
            #expect(options.forwardBufferSegments == 0)
            #expect(options.probeSize == .auto)
            #expect(options.analyzeDuration == .auto)
            #expect(!options.nativeRemoteHLS)
            #expect(options.audioBridgeMode == .surroundCompat)
            #expect(options.dynamicRange == .automatic)
            #expect(!options.upscaleLowResolution)
            #expect(!options.upscaleFullHD)
            #expect(options.untaggedVideoColor == .standard)
            #expect(options.audioDelay == 0)
            #expect(!options.prepareNativeSubtitles)
            #expect(!options.bitmapSubtitleText)
            #expect(options.matchContent)
        }
    }

    @Test func `stored values load, and unknown raw values fall back`() {
        withIsolatedDefaults { defaults in
            defaults.set("software", forKey: Keys.decodePathKey)
            defaults.set(false, forKey: Keys.escalateToSoftwareKey)
            defaults.set("standard", forKey: Keys.liveJoinProfileKey)
            defaults.set(40, forKey: Keys.forwardBufferSegmentsKey)
            defaults.set(5, forKey: Keys.probeSizeKey)
            defaults.set(2, forKey: Keys.analyzeDurationKey)
            defaults.set("lossless", forKey: Keys.audioBridgeModeKey)
            defaults.set("baseLayerOnly", forKey: Keys.dynamicRangeKey)
            defaults.set(-150, forKey: Keys.audioDelayKey)
            defaults.set("bogus", forKey: Keys.deinterlaceModeKey)
            let options = AetherEngineOptions.load(from: defaults)
            #expect(options.decodePath == .software)
            #expect(!options.escalateToSoftware)
            #expect(options.liveJoinProfile == .standard)
            #expect(options.forwardBufferSegments == 40)
            #expect(options.probeSize == .fiveMB)
            #expect(options.analyzeDuration == .twoSeconds)
            #expect(options.audioBridgeMode == .lossless)
            #expect(options.dynamicRange == .baseLayerOnly)
            #expect(options.audioDelay == -150)
            #expect(options.deinterlaceMode == .auto)
        }
    }

    @Test func `reset clears every stored option`() {
        withIsolatedDefaults { defaults in
            for key in Keys.allKeys {
                defaults.set("x", forKey: key)
            }
            Keys.resetToDefaults(in: defaults)
            #expect(Keys.allKeys.allSatisfy { defaults.object(forKey: $0) == nil })
            #expect(AetherEngineOptions.load(from: defaults).matchContent)
        }
    }

    @Test func `full-screen mapping carries the options and the media`() {
        withIsolatedDefaults { defaults in
            defaults.set(20, forKey: Keys.forwardBufferSegmentsKey)
            defaults.set(10, forKey: Keys.probeSizeKey)
            defaults.set(5, forKey: Keys.analyzeDurationKey)
            defaults.set(250, forKey: Keys.audioDelayKey)
            defaults.set(true, forKey: Keys.upscaleLowResolutionKey)
            defaults.set(true, forKey: Keys.upscaleFullHDKey)
            defaults.set("hdr10", forKey: Keys.untaggedVideoColorKey)
            defaults.set(true, forKey: Keys.bitmapSubtitleTextKey)
            defaults.set(true, forKey: Keys.prepareNativeSubtitlesKey)
            defaults.set(true, forKey: Keys.nativeRemoteHLSKey)
            var context = Self.fullScreen
            context.isLive = true
            context.isHLSSource = true
            context.httpHeaders = ["X-Test": "1"]
            context.preferredAudioLanguages = ["de", "en"]
            let plan = AetherLoadPlan.make(options: .load(from: defaults), context: context)
            #expect(plan.isLive)
            #expect(plan.httpHeaders == ["X-Test": "1"])
            #expect(plan.preferredAudioLanguages == ["de", "en"])
            #expect(plan.preferredSubtitleLanguages.isEmpty)
            #expect(plan.forwardBufferSegments == 20)
            #expect(plan.probesize == Int64(10 * 1_048_576))
            #expect(plan.maxAnalyzeDuration == Int64(5_000_000))
            #expect(plan.audioDelaySeconds == 0.25)
            #expect(plan.upscalesLowResolutionVideo)
            #expect(plan.upscalesFullHDVideo)
            #expect(plan.untaggedVideoColor == .hdr10)
            #expect(plan.recognizesBitmapSubtitleText)
            #expect(plan.prepareNativeSubtitles)
            #expect(plan.nativeRemoteHLS)
            #expect(plan.writesDisplayCriteria)
            #expect(plan.sharedOutputRole == .primary)
        }
    }

    @Test func `native remote HLS only applies to live HLS sources`() {
        withIsolatedDefaults { defaults in
            defaults.set(true, forKey: Keys.nativeRemoteHLSKey)
            let options = AetherEngineOptions.load(from: defaults)
            #expect(options.nativeRemoteHLS)

            var liveTS = Self.fullScreen
            liveTS.isLive = true
            liveTS.isHLSSource = AetherLoadContext.isHLS(URL(string: "https://example.com/live/u/p/1.ts")!)
            #expect(!AetherLoadPlan.make(options: options, context: liveTS).nativeRemoteHLS)

            var liveHLS = liveTS
            liveHLS.isHLSSource = AetherLoadContext.isHLS(URL(string: "https://example.com/live/u/p/1.M3U8?token=x")!)
            #expect(AetherLoadPlan.make(options: options, context: liveHLS).nativeRemoteHLS)

            var vodHLS = liveHLS
            vodHLS.isLive = false
            #expect(!AetherLoadPlan.make(options: options, context: vodHLS).nativeRemoteHLS)

            #expect(!AetherLoadContext.isHLS(URL(string: "https://example.com/live/u/p/1")!))
            #expect(!AetherLoadContext.isHLS(URL(string: "https://example.com/movie/u/p/2.mkv")!))
        }
    }

    @Test func `engine defaults map to nil`() {
        withIsolatedDefaults { defaults in
            let plan = AetherLoadPlan.make(options: .load(from: defaults), context: Self.fullScreen)
            #expect(plan.httpHeaders.isEmpty)
            #expect(plan.forwardBufferSegments == nil)
            #expect(plan.probesize == nil)
            #expect(plan.maxAnalyzeDuration == nil)
            #expect(plan.audioDelaySeconds == 0)
        }
    }

    @Test func `session cache is budgeted unless a large forward buffer was chosen`() {
        withIsolatedDefaults { defaults in
            let standard = AetherLoadPlan.make(options: .load(from: defaults), context: Self.fullScreen)
            #expect(standard.sessionCacheByteBudget == 512 << 20)

            defaults.set(40, forKey: Keys.forwardBufferSegmentsKey)
            let held = AetherLoadPlan.make(options: .load(from: defaults), context: Self.fullScreen)
            #expect(held.sessionCacheByteBudget == 512 << 20)

            defaults.set(75, forKey: Keys.forwardBufferSegmentsKey)
            let large = AetherLoadPlan.make(options: .load(from: defaults), context: Self.fullScreen)
            #expect(large.sessionCacheByteBudget == nil)
        }
    }

    @Test func `live loads bound the probe on auto, explicit choices win`() {
        withIsolatedDefaults { defaults in
            var live = Self.fullScreen
            live.isLive = true
            let auto = AetherLoadPlan.make(options: .load(from: defaults), context: live)
            #expect(auto.probesize == AetherProbeSize.liveAutoBytes)
            #expect(auto.maxAnalyzeDuration == AetherAnalyzeDuration.liveAutoMicroseconds)

            defaults.set(20, forKey: Keys.probeSizeKey)
            defaults.set(10, forKey: Keys.analyzeDurationKey)
            let chosen = AetherLoadPlan.make(options: .load(from: defaults), context: live)
            #expect(chosen.probesize == Int64(20 * 1_048_576))
            #expect(chosen.maxAnalyzeDuration == Int64(10_000_000))
        }
    }

    @Test func `an unknown untagged colour falls back to standard`() {
        withIsolatedDefaults { defaults in
            defaults.set("dolbyVision", forKey: Keys.untaggedVideoColorKey)
            #expect(AetherEngineOptions.load(from: defaults).untaggedVideoColor == .standard)
            defaults.set("hlg", forKey: Keys.untaggedVideoColorKey)
            #expect(AetherEngineOptions.load(from: defaults).untaggedVideoColor == .hlg)
        }
    }

    @Test func `a movie or episode carries the preferred subtitle languages`() {
        withIsolatedDefaults { defaults in
            var context = Self.fullScreen
            context.preferredSubtitleLanguages = ["de", "en"]
            let plan = AetherLoadPlan.make(options: .load(from: defaults), context: context)
            #expect(plan.preferredSubtitleLanguages == ["de", "en"])
        }
    }

    @Test func `embedded loads never read bitmap subtitles as text`() {
        withIsolatedDefaults { defaults in
            defaults.set(true, forKey: Keys.bitmapSubtitleTextKey)
            var context = Self.fullScreen
            context.isEmbedded = true
            #expect(!AetherLoadPlan.make(options: .load(from: defaults), context: context).recognizesBitmapSubtitleText)
        }
    }

    @Test func `embedded loads are secondary and never match content`() {
        withIsolatedDefaults { defaults in
            var context = Self.fullScreen
            context.isEmbedded = true
            let plan = AetherLoadPlan.make(options: .load(from: defaults), context: context)
            #expect(!plan.writesDisplayCriteria)
            #expect(plan.sharedOutputRole == .secondary)
        }
    }

    @Test func `match content off disables display criteria where the toggle applies`() {
        withIsolatedDefaults { defaults in
            defaults.set(false, forKey: Keys.matchContentKey)
            let options = AetherEngineOptions.load(from: defaults)
            #expect(!AetherLoadPlan.make(options: options, context: Self.fullScreen).writesDisplayCriteria)

            var elsewhere = Self.fullScreen
            elsewhere.honorsMatchContentToggle = false
            #expect(AetherLoadPlan.make(options: options, context: elsewhere).writesDisplayCriteria)
        }
    }

    @Test func `only live HLS limits the origin to one request at a time`() {
        withIsolatedDefaults { defaults in
            let options = AetherEngineOptions.load(from: defaults)
            #expect(AetherLoadPlan.make(options: options, context: Self.fullScreen).maxConcurrentSourceRequests == nil)

            var liveTS = Self.fullScreen
            liveTS.isLive = true
            #expect(AetherLoadPlan.make(options: options, context: liveTS).maxConcurrentSourceRequests == nil)

            var liveHLS = liveTS
            liveHLS.isHLSSource = true
            #expect(AetherLoadPlan.make(options: options, context: liveHLS).maxConcurrentSourceRequests == 1)

            var hlsMovie = Self.fullScreen
            hlsMovie.isHLSSource = true
            #expect(AetherLoadPlan.make(options: options, context: hlsMovie).maxConcurrentSourceRequests == nil)
        }
    }

    @Test func `only live HLS waits a startup grace`() {
        withIsolatedDefaults { defaults in
            let options = AetherEngineOptions.load(from: defaults)
            #expect(AetherLoadPlan.make(options: options, context: Self.fullScreen).liveStartupGraceSeconds == nil)

            var liveTS = Self.fullScreen
            liveTS.isLive = true
            #expect(AetherLoadPlan.make(options: options, context: liveTS).liveStartupGraceSeconds == nil)

            var liveHLS = liveTS
            liveHLS.isHLSSource = true
            #expect(AetherLoadPlan.make(options: options, context: liveHLS).liveStartupGraceSeconds == 1)

            var hlsMovie = Self.fullScreen
            hlsMovie.isHLSSource = true
            #expect(AetherLoadPlan.make(options: options, context: hlsMovie).liveStartupGraceSeconds == nil)
        }
    }

    @Test func `a full-screen live channel keeps the Pause Live TV window`() {
        withIsolatedDefaults { defaults in
            defaults.set(30, forKey: PlayerSettings.Timeshift.windowMinutesKey)
            var live = Self.fullScreen
            live.isLive = true
            let plan = AetherLoadPlan.make(options: .load(from: defaults), context: live)
            #expect(plan.dvrWindowSeconds == 1800)
            #expect(plan.liveDVRByteBudget == AetherLoadPlan.liveDVRByteBudget)
            #if os(tvOS)
                #expect(AetherLoadPlan.liveDVRByteBudget == 1 << 30)
            #else
                #expect(AetherLoadPlan.liveDVRByteBudget == 2 << 30)
            #endif
        }
    }

    @Test(arguments: [(15, 900.0), (60, 3600.0), (120, 7200.0)])
    func `window minutes map to seconds`(minutes: Int, seconds: Double) {
        withIsolatedDefaults { defaults in
            defaults.set(minutes, forKey: PlayerSettings.Timeshift.windowMinutesKey)
            var live = Self.fullScreen
            live.isLive = true
            let plan = AetherLoadPlan.make(options: .load(from: defaults), context: live)
            #expect(plan.dvrWindowSeconds == seconds)
            #expect(plan.liveDVRByteBudget != nil)
        }
    }

    @Test func `no window for embedded, headless, VOD, Off or the native HLS bypass`() {
        withIsolatedDefaults { defaults in
            // A stored window, so the first four cases are refused by the plan
            // and not by the Off default.
            defaults.set(30, forKey: PlayerSettings.Timeshift.windowMinutesKey)
            var live = Self.fullScreen
            live.isLive = true

            var embedded = live
            embedded.isEmbedded = true
            let secondary = AetherLoadPlan.make(options: .load(from: defaults), context: embedded)
            #expect(secondary.sharedOutputRole == .secondary)
            #expect(secondary.dvrWindowSeconds == nil)
            #expect(secondary.liveDVRByteBudget == nil)

            var headless = live
            headless.isHeadless = true
            let car = AetherLoadPlan.make(options: .load(from: defaults), context: headless)
            #expect(car.dvrWindowSeconds == nil)
            #expect(car.liveDVRByteBudget == nil)

            let vod = AetherLoadPlan.make(options: .load(from: defaults), context: Self.fullScreen)
            #expect(vod.dvrWindowSeconds == nil)
            #expect(vod.liveDVRByteBudget == nil)

            var liveHLS = live
            liveHLS.isHLSSource = true
            defaults.set(true, forKey: Keys.nativeRemoteHLSKey)
            let bypass = AetherLoadPlan.make(options: .load(from: defaults), context: liveHLS)
            #expect(bypass.nativeRemoteHLS)
            #expect(bypass.dvrWindowSeconds == nil)
            #expect(bypass.liveDVRByteBudget == nil)
            defaults.removeObject(forKey: Keys.nativeRemoteHLSKey)

            // Untouched defaults are Off.
            defaults.removeObject(forKey: PlayerSettings.Timeshift.windowMinutesKey)
            let off = AetherLoadPlan.make(options: .load(from: defaults), context: live)
            #expect(off.dvrWindowSeconds == nil)
            #expect(off.liveDVRByteBudget == nil)

            defaults.set(0, forKey: PlayerSettings.Timeshift.windowMinutesKey)
            let explicitOff = AetherLoadPlan.make(options: .load(from: defaults), context: live)
            #expect(explicitOff.dvrWindowSeconds == nil)
            #expect(explicitOff.liveDVRByteBudget == nil)
        }
    }

    @Test func `preset labels`() {
        #expect(AetherForwardBufferPreset.values.first == 0)
        #expect(AetherAudioDelayPreset.label(100) == "+100 ms")
        #expect(AetherAudioDelayPreset.label(-50) == "-50 ms")
        #expect(AetherProbeSize.twoMB.label == "2 MB")
    }
}
