//
//  SmartZoomTests.swift
//  LumeTests
//

import CoreGraphics
import Testing
@testable import Lume

struct SmartZoomTests {
    @Test func explicitZoomMultipliers() {
        #expect(PlayerAspectMode.fit.zoomScale() == 1.0)
        #expect(PlayerAspectMode.zoom125.zoomScale() == 1.25)
        #expect(PlayerAspectMode.zoom150.zoomScale() == 1.50)
        #expect(PlayerAspectMode.smartZoom.zoomScale(smartCropScale: 1.33) == 1.33)
        #expect(PlayerAspectMode.smartZoom.zoomScale(smartCropScale: 2.5) == SmartZoomScaleMath.maxSmartCropScale)
    }

    @Test func detectsLetterboxBarsAndIgnoresDarkOrFullFrames() {
        let width = 32
        let height = 18

        // 1. Full bright frame -> no crop (1.0)
        let bright = HueFrameGrid(width: width, height: height, rgb: [UInt8](repeating: 200, count: width * height * 3))!
        #expect(SmartZoomScaleMath.cropScale(for: bright) == 1.0)

        // 2. All-dark frame -> stays 1.0 (never over-crops dark scenes)
        let dark = HueFrameGrid(width: width, height: height, rgb: [UInt8](repeating: 4, count: width * height * 3))!
        #expect(SmartZoomScaleMath.cropScale(for: dark) == 1.0)

        // 3. Symmetrical 2.39:1 letterbox (3 black rows top + 3 black rows bottom out of 18) -> 18/12 = 1.5x
        var letterbox = [UInt8](repeating: 0, count: width * height * 3)
        for row in 3 ..< 15 {
            for col in 0 ..< width {
                let idx = (row * width + col) * 3
                letterbox[idx] = 180
                letterbox[idx + 1] = 160
                letterbox[idx + 2] = 140
            }
        }
        let letterboxGrid = HueFrameGrid(width: width, height: height, rgb: letterbox)!
        #expect(abs(SmartZoomScaleMath.cropScale(for: letterboxGrid) - 1.5) < 0.01)
    }

    @Test func vlcUsesSmallerFitForZoomModes() {
        for mode in [PlayerAspectMode.smartZoom, .zoom125, .zoom150] {
            let params = VLCAspectParameters(mode: mode, containerSize: CGSize(width: 1920, height: 1080))
            #expect(params.fit == .smaller)
            #expect(params.aspectRatio == nil)
        }
    }
}
