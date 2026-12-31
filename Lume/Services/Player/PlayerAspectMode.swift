import CoreGraphics

/// How the full-screen player fits the picture into its surface.
nonisolated enum PlayerAspectMode: String, CaseIterable, Identifiable {
    case fit
    case fill
    case smartZoom
    case zoom125
    case zoom150
    case stretch
    case ratio16x9
    case ratio4x3

    var id: String {
        rawValue
    }

    /// The display aspect the picture is forced to; nil keeps the source's.
    var forcedRatio: CGFloat? {
        switch self {
        case .fit, .fill, .smartZoom, .zoom125, .zoom150, .stretch: nil
        case .ratio16x9: 16.0 / 9.0
        case .ratio4x3: 4.0 / 3.0
        }
    }

    /// Fit, fill, and zoom modes scale the picture evenly; stretch and forced
    /// ratios distort it.
    var scalesUniformly: Bool {
        switch self {
        case .fit, .fill, .smartZoom, .zoom125, .zoom150: true
        case .stretch, .ratio16x9, .ratio4x3: false
        }
    }

    /// Extra uniform zoom applied on top of the fitted surface.
    func zoomScale(smartCropScale: CGFloat = 1.0) -> CGFloat {
        switch self {
        case .smartZoom: min(max(smartCropScale, 1.0), SmartZoomScaleMath.maxSmartCropScale)
        case .zoom125: 1.25
        case .zoom150: 1.50
        case .fit, .fill, .stretch, .ratio16x9, .ratio4x3: 1.0
        }
    }

    /// The picture sits whole in its source-shaped rect inside the surface,
    /// so overlays laid out for it need neither moving nor clamping.
    var keepsFittedPicture: Bool {
        self == .fit
    }

    /// Where a `videoSize` picture lands in a `container` under this mode.
    /// The container stands in for an unknown or empty picture.
    func videoRect(videoSize: CGSize?, in container: CGSize) -> CGRect {
        let whole = CGRect(origin: .zero, size: container)
        guard container.width > 0, container.height > 0 else { return whole }
        let source: CGSize
        if let forcedRatio {
            source = CGSize(width: forcedRatio, height: 1)
        } else if let videoSize, videoSize.width > 0, videoSize.height > 0 {
            source = videoSize
        } else {
            return whole
        }
        let widthScale = container.width / source.width
        let heightScale = container.height / source.height
        let scale: CGFloat
        switch self {
        case .stretch:
            return whole
        case .fill:
            scale = max(widthScale, heightScale)
        case .fit, .smartZoom, .zoom125, .zoom150, .ratio16x9, .ratio4x3:
            scale = min(widthScale, heightScale) * zoomScale()
        }
        let size = CGSize(width: source.width * scale, height: source.height * scale)
        return CGRect(
            x: (container.width - size.width) / 2,
            y: (container.height - size.height) / 2,
            width: size.width,
            height: size.height
        )
    }

    /// Picture in Picture and embedded surfaces always fit; the session mode
    /// comes back with the full-screen surface.
    func forcingFit(_ isForced: Bool) -> PlayerAspectMode {
        isForced ? .fit : self
    }

    /// The mode a finished pinch snaps to: out fills, in fits, a small one
    /// keeps `current`.
    static func mode(afterPinch scale: CGFloat, from current: PlayerAspectMode) -> PlayerAspectMode {
        if scale > 1.15 { return .fill }
        if scale < 0.87 { return .fit }
        return current
    }
}
