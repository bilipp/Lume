//
//  KSSubtitleOverlay.swift
//  Lume
//
//  Renders the KSPlayer engine's subtitle parts on top of the video.
//
//  Lume hosts the bare `KSVideoPlayer` representable, which draws only the video
//  surface. KSPlayer's own subtitle rendering lives in its full `KSVideoPlayerView`
//  wrapper (an internal `VideoSubtitleView`) that Lume does not use — so although
//  the coordinator decodes and time-syncs the selected track into
//  `subtitleModel.parts`, nothing ever drew them and subtitles never appeared.
//  This view draws those parts, mirroring KSPlayer's `VideoSubtitleView` layout.
//

import KSPlayer
import SwiftUI

/// Which content a subtitle cue renders as. Bitmap cues (PGS / VobSub) take
/// precedence over text, matching KSPlayer's own `SubtitlePart` layout; a cue
/// carrying neither renders nothing. Extracted from the view body so the
/// decision that fixed the subtitles-never-appear bug — a text cue must map to a
/// render path rather than be silently dropped — is unit-testable without a
/// running player.
enum KSSubtitleCue: Equatable {
    case image
    case text
    case empty

    init(hasImage: Bool, hasText: Bool) {
        if hasImage {
            self = .image
        } else if hasText {
            self = .text
        } else {
            self = .empty
        }
    }

    /// Where a bitmap cue of `imageSize` sits in `container`: bottom-centred
    /// on the mode's picture rect, never scaled up, never past the container.
    /// Fit matches KSPlayer's own `UIImage.fitRect`.
    static func imageFrame(imageSize: CGSize, in container: CGSize, mode: PlayerAspectMode) -> CGRect {
        let region = mode.videoRect(videoSize: nil, in: container)
        guard imageSize.width > 0, imageSize.height > 0 else {
            return CGRect(x: region.midX, y: region.maxY, width: 0, height: 0)
        }
        let zoom = min(region.width / imageSize.width, region.height / imageSize.height, 1)
        let size = CGSize(width: imageSize.width * zoom, height: imageSize.height * zoom)
        return CGRect(x: region.midX - size.width / 2, y: region.maxY - size.height, width: size.width, height: size.height)
    }
}

@available(iOS 16.0, macOS 13.0, tvOS 16.0, *)
struct KSSubtitleOverlay: View {
    @ObservedObject var subtitleModel: SubtitleModel
    /// The picture's aspect mode, which bitmap cues follow.
    var mode: PlayerAspectMode = .fit
    @AppStorage(SubtitleStyle.storageKey) private var style = SubtitleStyle.default
    /// Always false off iOS.
    @Environment(\.playerIsCompactFrame) private var isCompactFrame

    var body: some View {
        HStack {
            Spacer(minLength: 0)
            ZStack {
                ForEach(subtitleModel.parts) { part in
                    KSSubtitlePartView(part: part, style: style, mode: mode)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.all, isCompactFrame ? 8 : nil)
        .subtitleLift(style.position)
        // The subtitle layer must never intercept taps meant for the video /
        // controls beneath it.
        .allowsHitTesting(false)
    }
}

/// A single subtitle cue — a bitmap (PGS / VobSub) or styled text (SRT / WebVTT
/// / mov_text) — laid out at the position the cue requests, falling back to the
/// player-wide default. Mirrors KSPlayer's private `SubtitlePart.subtitleView`.
/// Text cues take the viewer's `SubtitleStyle`; bitmap cues are pictures and
/// only follow its position.
@available(iOS 16.0, macOS 13.0, tvOS 16.0, *)
private struct KSSubtitlePartView: View {
    let part: SubtitlePart
    let style: SubtitleStyle
    let mode: PlayerAspectMode

    var body: some View {
        VStack {
            switch KSSubtitleCue(hasImage: part.image != nil, hasText: part.text != nil) {
            case .image:
                if let image = part.image { imageCue(image) }
            case .text:
                if let text = part.text { textCue(text) }
            case .empty:
                EmptyView()
            }
        }
    }

    /// Fit keeps KSPlayer's layout in the lower half; other modes place the
    /// cue on the picture rect over the whole overlay, which a forced ratio
    /// can narrow or lift.
    @ViewBuilder
    private func imageCue(_ image: UIImage) -> some View {
        if mode.keepsFittedPicture {
            Spacer()
        }
        GeometryReader { geometry in
            let frame = KSSubtitleCue.imageFrame(imageSize: image.size, in: geometry.size, mode: mode)
            Image(uiImage: image)
                .resizable()
                .offset(CGSize(width: frame.origin.x, height: frame.origin.y))
                .frame(width: frame.size.width, height: frame.size.height)
        }
        .padding()
    }

    @ViewBuilder
    private func textCue(_ text: NSAttributedString) -> some View {
        let position = part.textPosition ?? SubtitleModel.textPosition
        if position.verticalAlign == .bottom || position.verticalAlign == .center {
            Spacer()
        }
        Text(AttributedString(text))
            .multilineTextAlignment(.center)
            .subtitleStyle(style)
            .alignmentGuide(position.horizontalAlign) { $0[.leading] }
            .padding(position.edgeInsets)
        if position.verticalAlign == .top || position.verticalAlign == .center {
            Spacer()
        }
    }
}
