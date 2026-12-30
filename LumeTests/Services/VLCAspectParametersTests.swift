import CoreGraphics
@testable import Lume
import Testing
import VLCKit

struct VLCAspectParametersTests {
    private let screen = CGSize(width: 1920, height: 1080)

    @Test func `fit and fill keep the source ratio`() {
        let fit = VLCAspectParameters(mode: .fit, containerSize: screen)
        #expect(fit.fit == .smaller)
        #expect(fit.aspectRatio == nil)
        let fill = VLCAspectParameters(mode: .fill, containerSize: screen)
        #expect(fill.fit == .larger)
        #expect(fill.aspectRatio == nil)
    }

    @Test func `stretch forces the surface's own ratio`() {
        let wide = VLCAspectParameters(mode: .stretch, containerSize: screen)
        #expect(wide.fit == .smaller)
        #expect(wide.aspectRatio == "1920:1080")
        let portrait = VLCAspectParameters(mode: .stretch, containerSize: CGSize(width: 668.6, height: 951.2))
        #expect(portrait.aspectRatio == "669:951")
    }

    @Test func `stretch on an empty surface keeps the source ratio`() {
        let parameters = VLCAspectParameters(mode: .stretch, containerSize: .zero)
        #expect(parameters.fit == .smaller)
        #expect(parameters.aspectRatio == nil)
    }

    @Test func `forced ratios fit the forced picture`() {
        let wide = VLCAspectParameters(mode: .ratio16x9, containerSize: screen)
        #expect(wide.fit == .smaller)
        #expect(wide.aspectRatio == "16:9")
        let standard = VLCAspectParameters(mode: .ratio4x3, containerSize: .zero)
        #expect(standard.fit == .smaller)
        #expect(standard.aspectRatio == "4:3")
    }

    // MARK: - Picture scale

    /// A 4:3 picture libVLC fitted into a 16:9 screen.
    private let fitted = CGSize(width: 1440, height: 1080)

    @Test(arguments: [PlayerAspectMode.fit, .fill])
    func `fit and fill leave libVLC's picture unscaled`(mode: PlayerAspectMode) {
        let scale = VLCAspectParameters.pictureScale(mode: mode, fitted: fitted, containerSize: screen)
        #expect(scale == CGSize(width: 1, height: 1))
    }

    @Test func `stretch scales the fitted picture to the whole surface`() {
        let phone = CGSize(width: 874, height: 402)
        let scale = VLCAspectParameters.pictureScale(mode: .stretch, fitted: CGSize(width: 536, height: 402), containerSize: phone)
        #expect(abs(536 * scale.width - 874) < 0.001)
        #expect(abs(402 * scale.height - 402) < 0.001)
    }

    @Test func `forced ratios scale the fitted picture to the forced rect`() {
        let wide = VLCAspectParameters.pictureScale(mode: .ratio16x9, fitted: fitted, containerSize: screen)
        #expect(abs(wide.width - 4.0 / 3.0) < 0.001)
        #expect(abs(wide.height - 1) < 0.001)
        let scope = CGSize(width: 1920, height: 817)
        let standard = VLCAspectParameters.pictureScale(mode: .ratio4x3, fitted: scope, containerSize: screen)
        #expect(abs(1920 * standard.width - 1440) < 0.001)
        #expect(abs(817 * standard.height - 1080) < 0.001)
    }

    @Test func `an unknown picture or surface size stays unscaled`() {
        let identity = CGSize(width: 1, height: 1)
        #expect(VLCAspectParameters.pictureScale(mode: .stretch, fitted: .zero, containerSize: screen) == identity)
        #expect(VLCAspectParameters.pictureScale(mode: .ratio16x9, fitted: fitted, containerSize: .zero) == identity)
    }
}
