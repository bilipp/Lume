import CoreGraphics
import Foundation
@testable import Lume
import Testing
import UIKit

/// Guards the per-cue rendering decision behind the KSPlayer subtitle fix
/// (issue #92): the engine decodes subtitle parts, and this choice decides what
/// each part draws. The regression was text cues producing no on-screen view,
/// so the key case is that a text-only cue maps to `.text`, never `.empty`.
struct KSSubtitleOverlayTests {
    @Test func `text-only cue renders as text`() {
        #expect(KSSubtitleCue(hasImage: false, hasText: true) == .text)
    }

    @Test func `bitmap cue renders as image`() {
        #expect(KSSubtitleCue(hasImage: true, hasText: false) == .image)
    }

    @Test func `image takes precedence over text`() {
        #expect(KSSubtitleCue(hasImage: true, hasText: true) == .image)
    }

    @Test func `cue with no content renders nothing`() {
        #expect(KSSubtitleCue(hasImage: false, hasText: false) == .empty)
    }

    // MARK: Bitmap cue placement

    private let screen = CGSize(width: 1920, height: 1080)
    private let cue = CGSize(width: 800, height: 120)

    @Test func `fit places a bitmap cue the way KSPlayer's fitRect does`() {
        let frame = KSSubtitleCue.imageFrame(imageSize: cue, in: screen, mode: .fit)
        #expect(frame == CGRect(x: 560, y: 960, width: 800, height: 120))
    }

    @Test func `fit never scales a cue up and shrinks one wider than the overlay`() {
        let wideCue = CGSize(width: 3840, height: 240)
        let frame = KSSubtitleCue.imageFrame(imageSize: wideCue, in: screen, mode: .fit)
        #expect(frame == CGRect(x: 0, y: 960, width: 1920, height: 120))
    }

    @Test func `fill and stretch keep the cue at the bottom of the screen`() {
        for mode in [PlayerAspectMode.fill, .stretch] {
            let frame = KSSubtitleCue.imageFrame(imageSize: cue, in: screen, mode: mode)
            #expect(frame == CGRect(x: 560, y: 960, width: 800, height: 120))
        }
    }

    @Test func `a forced 4-3 picture keeps a wide cue inside its pillarbox`() {
        let wideCue = CGSize(width: 1800, height: 150)
        let frame = KSSubtitleCue.imageFrame(imageSize: wideCue, in: screen, mode: .ratio4x3)
        #expect(frame == CGRect(x: 240, y: 960, width: 1440, height: 120))
    }

    @Test func `a forced 16-9 picture lifts the cue to its letterbox edge`() {
        let tablet = CGSize(width: 1440, height: 1080)
        let frame = KSSubtitleCue.imageFrame(imageSize: cue, in: tablet, mode: .ratio16x9)
        #expect(frame == CGRect(x: 320, y: 825, width: 800, height: 120))
    }

    @Test func `the content mode maps every aspect mode`() {
        #expect(PlayerAspectMode.fit.contentMode == .scaleAspectFit)
        #expect(PlayerAspectMode.fill.contentMode == .scaleAspectFill)
        #expect(PlayerAspectMode.stretch.contentMode == .scaleToFill)
        #expect(PlayerAspectMode.ratio16x9.contentMode == .scaleToFill)
        #expect(PlayerAspectMode.ratio4x3.contentMode == .scaleToFill)
    }
}
