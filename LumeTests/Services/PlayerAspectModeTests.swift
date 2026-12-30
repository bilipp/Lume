import CoreGraphics
import Foundation
@testable import Lume
import Testing

struct PlayerAspectModeTests {
    private let wide = CGSize(width: 1920, height: 1080)
    private let standard = CGSize(width: 1440, height: 1080)
    private let scope = CGSize(width: 2520, height: 1080)
    private let wideScreen = CGSize(width: 1920, height: 1080)
    private let standardScreen = CGSize(width: 1440, height: 1080)
    private let portraitScreen = CGSize(width: 669, height: 951)

    private func expectClose(_ rect: CGRect, _ expected: CGRect, sourceLocation: SourceLocation = #_sourceLocation) {
        let close = abs(rect.minX - expected.minX) < 0.01 && abs(rect.minY - expected.minY) < 0.01
            && abs(rect.width - expected.width) < 0.01 && abs(rect.height - expected.height) < 0.01
        #expect(close, "\(rect) != \(expected)", sourceLocation: sourceLocation)
    }

    // MARK: Fit

    @Test func `fit letterboxes or pillarboxes every source`() {
        expectClose(PlayerAspectMode.fit.videoRect(videoSize: wide, in: wideScreen), CGRect(x: 0, y: 0, width: 1920, height: 1080))
        expectClose(PlayerAspectMode.fit.videoRect(videoSize: standard, in: wideScreen), CGRect(x: 240, y: 0, width: 1440, height: 1080))
        expectClose(PlayerAspectMode.fit.videoRect(videoSize: scope, in: wideScreen), CGRect(x: 0, y: 128.571, width: 1920, height: 822.857))
        expectClose(PlayerAspectMode.fit.videoRect(videoSize: wide, in: standardScreen), CGRect(x: 0, y: 135, width: 1440, height: 810))
        expectClose(PlayerAspectMode.fit.videoRect(videoSize: standard, in: standardScreen), CGRect(x: 0, y: 0, width: 1440, height: 1080))
        expectClose(PlayerAspectMode.fit.videoRect(videoSize: scope, in: standardScreen), CGRect(x: 0, y: 231.429, width: 1440, height: 617.143))
        expectClose(PlayerAspectMode.fit.videoRect(videoSize: wide, in: portraitScreen), CGRect(x: 0, y: 287.344, width: 669, height: 376.313))
        expectClose(PlayerAspectMode.fit.videoRect(videoSize: standard, in: portraitScreen), CGRect(x: 0, y: 224.625, width: 669, height: 501.75))
        expectClose(PlayerAspectMode.fit.videoRect(videoSize: scope, in: portraitScreen), CGRect(x: 0, y: 332.143, width: 669, height: 286.714))
    }

    // MARK: Fill

    @Test func `fill covers the container and crops the overflow evenly`() {
        expectClose(PlayerAspectMode.fill.videoRect(videoSize: wide, in: wideScreen), CGRect(x: 0, y: 0, width: 1920, height: 1080))
        expectClose(PlayerAspectMode.fill.videoRect(videoSize: standard, in: wideScreen), CGRect(x: 0, y: -180, width: 1920, height: 1440))
        expectClose(PlayerAspectMode.fill.videoRect(videoSize: scope, in: wideScreen), CGRect(x: -300, y: 0, width: 2520, height: 1080))
        expectClose(PlayerAspectMode.fill.videoRect(videoSize: wide, in: standardScreen), CGRect(x: -240, y: 0, width: 1920, height: 1080))
        expectClose(PlayerAspectMode.fill.videoRect(videoSize: standard, in: standardScreen), CGRect(x: 0, y: 0, width: 1440, height: 1080))
        expectClose(PlayerAspectMode.fill.videoRect(videoSize: scope, in: standardScreen), CGRect(x: -540, y: 0, width: 2520, height: 1080))
        expectClose(PlayerAspectMode.fill.videoRect(videoSize: wide, in: portraitScreen), CGRect(x: -510.833, y: 0, width: 1690.667, height: 951))
        expectClose(PlayerAspectMode.fill.videoRect(videoSize: standard, in: portraitScreen), CGRect(x: -299.5, y: 0, width: 1268, height: 951))
        expectClose(PlayerAspectMode.fill.videoRect(videoSize: scope, in: portraitScreen), CGRect(x: -775, y: 0, width: 2219, height: 951))
    }

    // MARK: Stretch

    @Test func `stretch is always the whole container`() {
        for source in [wide, standard, scope] {
            for screen in [wideScreen, standardScreen, portraitScreen] {
                expectClose(PlayerAspectMode.stretch.videoRect(videoSize: source, in: screen), CGRect(origin: .zero, size: screen))
            }
        }
    }

    // MARK: Forced ratios

    @Test func `a forced ratio ignores the source and fits that ratio`() {
        for source in [wide, standard, scope] {
            expectClose(PlayerAspectMode.ratio16x9.videoRect(videoSize: source, in: wideScreen), CGRect(x: 0, y: 0, width: 1920, height: 1080))
            expectClose(PlayerAspectMode.ratio16x9.videoRect(videoSize: source, in: standardScreen), CGRect(x: 0, y: 135, width: 1440, height: 810))
            expectClose(PlayerAspectMode.ratio16x9.videoRect(videoSize: source, in: portraitScreen), CGRect(x: 0, y: 287.344, width: 669, height: 376.313))
            expectClose(PlayerAspectMode.ratio4x3.videoRect(videoSize: source, in: wideScreen), CGRect(x: 240, y: 0, width: 1440, height: 1080))
            expectClose(PlayerAspectMode.ratio4x3.videoRect(videoSize: source, in: standardScreen), CGRect(x: 0, y: 0, width: 1440, height: 1080))
            expectClose(PlayerAspectMode.ratio4x3.videoRect(videoSize: source, in: portraitScreen), CGRect(x: 0, y: 224.625, width: 669, height: 501.75))
        }
        #expect(abs((PlayerAspectMode.ratio16x9.forcedRatio ?? 0) - CGFloat(16) / 9) < 0.000_001)
        #expect(abs((PlayerAspectMode.ratio4x3.forcedRatio ?? 0) - CGFloat(4) / 3) < 0.000_001)
        #expect(PlayerAspectMode.fit.forcedRatio == nil)
        #expect(PlayerAspectMode.fill.forcedRatio == nil)
        #expect(PlayerAspectMode.stretch.forcedRatio == nil)
    }

    @Test func `an unknown or empty picture fills the container in the source-relative modes`() {
        for mode in [PlayerAspectMode.fit, .fill, .stretch] {
            #expect(mode.videoRect(videoSize: nil, in: wideScreen) == CGRect(origin: .zero, size: wideScreen))
            #expect(mode.videoRect(videoSize: .zero, in: wideScreen) == CGRect(origin: .zero, size: wideScreen))
            #expect(mode.videoRect(videoSize: CGSize(width: 1920, height: 0), in: wideScreen) == CGRect(origin: .zero, size: wideScreen))
        }
        #expect(PlayerAspectMode.fill.videoRect(videoSize: wide, in: .zero) == .zero)
    }

    // MARK: Pinch

    @Test func `a pinch snaps to fill or fit past its thresholds`() {
        for current in PlayerAspectMode.allCases {
            #expect(PlayerAspectMode.mode(afterPinch: 1.5, from: current) == .fill)
            #expect(PlayerAspectMode.mode(afterPinch: 1.16, from: current) == .fill)
            #expect(PlayerAspectMode.mode(afterPinch: 1.15, from: current) == current)
            #expect(PlayerAspectMode.mode(afterPinch: 1, from: current) == current)
            #expect(PlayerAspectMode.mode(afterPinch: 0.87, from: current) == current)
            #expect(PlayerAspectMode.mode(afterPinch: 0.86, from: current) == .fit)
            #expect(PlayerAspectMode.mode(afterPinch: 0.5, from: current) == .fit)
        }
    }

    // MARK: Setting

    @Test func `the stored default is fit until something valid is stored`() throws {
        let suiteName = "player.aspect.test.\(UUID().uuidString)"
        let suite = try #require(UserDefaults(suiteName: suiteName))
        defer { suite.removePersistentDomain(forName: suiteName) }

        #expect(PlayerSettings.VideoAspect.defaultModeKey == "player.aspect.defaultMode")
        #expect(PlayerSettings.VideoAspect.read(in: suite) == .fit)

        suite.set("ratio4x3", forKey: PlayerSettings.VideoAspect.defaultModeKey)
        #expect(PlayerSettings.VideoAspect.read(in: suite) == .ratio4x3)

        suite.set("zoom21x9", forKey: PlayerSettings.VideoAspect.defaultModeKey)
        #expect(PlayerSettings.VideoAspect.read(in: suite) == .fit)

        suite.set(3, forKey: PlayerSettings.VideoAspect.defaultModeKey)
        #expect(PlayerSettings.VideoAspect.read(in: suite) == .fit)
    }
}
