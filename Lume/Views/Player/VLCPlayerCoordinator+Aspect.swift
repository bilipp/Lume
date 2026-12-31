//
//  VLCPlayerCoordinator+Aspect.swift
//  Lume
//
//  Applies the session's aspect mode to libVLC, never through a reload. Fit and
//  fill are libVLC's own on every platform. The modes that distort the picture
//  take two paths: macOS draws through OpenGL and follows `videoAspectRatio`
//  live. On iOS, tvOS and visionOS the sample-buffer output fixes the pixel
//  shape of its frames when it is created and ignores a later ratio, so there
//  libVLC keeps fitting the picture and its layer is scaled to the mode's rect.
//  libVLC's subtitles sit in a sibling view, which that scale doesn't touch.
//

import AVFoundation
import VLCKit

/// What libVLC is told for a mode: fit or fill against the surface, and the
/// display ratio the picture is forced to (nil keeps the source's).
nonisolated struct VLCAspectParameters: Equatable {
    let fit: VLCMediaPlayer.VideoFitMode
    let aspectRatio: String?

    init(mode: PlayerAspectMode, containerSize: CGSize) {
        switch mode {
        case .fit, .smartZoom, .zoom125, .zoom150:
            (fit, aspectRatio) = (.smaller, nil)
        case .fill:
            (fit, aspectRatio) = (.larger, nil)
        case .stretch:
            (fit, aspectRatio) = (.smaller, Self.ratio(of: containerSize))
        case .ratio16x9:
            (fit, aspectRatio) = (.smaller, "16:9")
        case .ratio4x3:
            (fit, aspectRatio) = (.smaller, "4:3")
        }
    }

    /// libVLC takes an integer `num:den`; an empty surface keeps the source's.
    private static func ratio(of size: CGSize) -> String? {
        let width = Int(size.width.rounded())
        let height = Int(size.height.rounded())
        guard width > 0, height > 0 else { return nil }
        return "\(width):\(height)"
    }

    /// How far a picture libVLC fitted to `fitted` is scaled to reach the
    /// mode's rect. Fit and fill are libVLC's own, so they stay unscaled.
    static func pictureScale(mode: PlayerAspectMode, fitted: CGSize, containerSize: CGSize) -> CGSize {
        let identity = CGSize(width: 1, height: 1)
        guard !mode.scalesUniformly, fitted.width > 0, fitted.height > 0,
              containerSize.width > 0, containerSize.height > 0
        else { return identity }
        let target = mode.videoRect(videoSize: fitted, in: containerSize).size
        return CGSize(width: target.width / fitted.width, height: target.height / fitted.height)
    }
}

extension VLCPlayerCoordinator {
    /// Also called after every media install, so a new `VLCMedia` never
    /// starts on libVLC's default fit.
    func applyAspect() {
        let parameters = VLCAspectParameters(mode: aspectMode, containerSize: aspectContainerSize)
        if mediaPlayer.videoFitMode != parameters.fit { mediaPlayer.videoFitMode = parameters.fit }
        #if os(macOS)
            if mediaPlayer.videoAspectRatio != parameters.aspectRatio {
                mediaPlayer.videoAspectRatio = parameters.aspectRatio
            }
        #else
            scalePicture()
        #endif
    }

    #if !os(macOS)
        /// libVLC creates its output some time after the media starts, and a
        /// new one for some streams, so the playback clock calls this too. It
        /// returns at once while the picture isn't distorted.
        func scalePicture() {
            if pictureLayer?.superlayer == nil {
                guard !aspectMode.scalesUniformly else { return }
                observePictureLayer()
            }
            guard let pictureLayer else { return }
            let scale = VLCAspectParameters.pictureScale(
                mode: aspectMode,
                fitted: pictureLayer.bounds.size,
                containerSize: aspectContainerSize
            )
            let transform = CATransform3DMakeScale(scale.width, scale.height, 1)
            if !CATransform3DEqualToTransform(pictureLayer.sublayerTransform, transform) {
                pictureLayer.sublayerTransform = transform
            }
        }

        /// Finds the layer libVLC draws into and follows its size, which
        /// libVLC sets to the fitted picture on every layout.
        private func observePictureLayer() {
            pictureLayer = hostView.flatMap(Self.pictureLayer)
            pictureLayerObservation = pictureLayer?.observe(\.bounds) { [weak self] _, _ in
                DispatchQueue.main.async { self?.scalePicture() }
            }
        }

        private static func pictureLayer(in view: VLCHostView) -> CALayer? {
            if view.layer is AVSampleBufferDisplayLayer { return view.layer }
            return view.subviews.lazy.compactMap(pictureLayer).first
        }
    #endif
}
