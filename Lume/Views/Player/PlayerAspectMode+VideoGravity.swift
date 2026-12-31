import AVFoundation
import KSPlayer
import SwiftUI

nonisolated extension PlayerAspectMode {
    /// The layer gravity for an AVFoundation-backed surface. Forced ratios
    /// stretch into the surface the host letterboxed to them.
    var videoGravity: AVLayerVideoGravity {
        switch self {
        case .fit, .smartZoom, .zoom125, .zoom150: .resizeAspect
        case .fill: .resizeAspectFill
        case .stretch, .ratio16x9, .ratio4x3: .resize
        }
    }

    /// The same mapping for KSPlayer's view-based surface.
    var contentMode: UIViewContentMode {
        switch self {
        case .fit, .smartZoom, .zoom125, .zoom150: .scaleAspectFit
        case .fill: .scaleAspectFill
        case .stretch, .ratio16x9, .ratio4x3: .scaleToFill
        }
    }
}
