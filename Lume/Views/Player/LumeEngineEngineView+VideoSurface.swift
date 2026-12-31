import AVFoundation
import LumeEngine
import SwiftUI

#if canImport(UIKit)
    import UIKit
#elseif canImport(AppKit)
    import AppKit
#endif

// MARK: - Video surface

// Hosts the engine's `AVSampleBufferDisplayLayer` in the view hierarchy, kept in
// a companion file so `LumeEngineEngineView` stays under the file-length limit.
#if canImport(UIKit)
    struct LumeEngineVideoSurface: UIViewRepresentable {
        @ObservedObject var coordinator: LumeEngineCoordinator
        /// Multiview tiles keep the default fit.
        var videoGravity: AVLayerVideoGravity = .resizeAspect

        func makeUIView(context _: Context) -> LumeEngineHostView {
            LumeEngineHostView()
        }

        func updateUIView(_ view: LumeEngineHostView, context _: Context) {
            view.install(layer: coordinator.displayLayer, videoGravity: videoGravity)
        }
    }

    final class LumeEngineHostView: UIView {
        private weak var hosted: LumeDisplayLayer?

        /// The engine makes a new display layer per session, so the gravity
        /// goes onto every layer this installs.
        func install(layer: LumeDisplayLayer?, videoGravity: AVLayerVideoGravity) {
            if let layer, layer.videoGravity != videoGravity {
                layer.videoGravity = videoGravity
            }
            guard hosted !== layer else { return }
            hosted?.removeFromSuperlayer()
            hosted = nil
            if let layer {
                layer.frame = bounds
                self.layer.addSublayer(layer)
                hosted = layer
            }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            hosted?.frame = bounds
            CATransaction.commit()
        }
    }

#elseif canImport(AppKit)
    struct LumeEngineVideoSurface: NSViewRepresentable {
        @ObservedObject var coordinator: LumeEngineCoordinator
        /// Multiview tiles keep the default fit.
        var videoGravity: AVLayerVideoGravity = .resizeAspect

        func makeNSView(context _: Context) -> LumeEngineHostView {
            let view = LumeEngineHostView()
            view.wantsLayer = true
            return view
        }

        func updateNSView(_ view: LumeEngineHostView, context _: Context) {
            view.install(layer: coordinator.displayLayer, videoGravity: videoGravity)
        }
    }

    final class LumeEngineHostView: NSView {
        private weak var hosted: LumeDisplayLayer?

        /// The engine makes a new display layer per session, so the gravity
        /// goes onto every layer this installs.
        func install(layer: LumeDisplayLayer?, videoGravity: AVLayerVideoGravity) {
            if let layer, layer.videoGravity != videoGravity {
                layer.videoGravity = videoGravity
            }
            guard hosted !== layer else { return }
            hosted?.removeFromSuperlayer()
            hosted = nil
            if let layer {
                layer.frame = bounds
                self.layer?.addSublayer(layer)
                hosted = layer
            }
        }

        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            hosted?.frame = bounds
            CATransaction.commit()
        }
    }
#endif
