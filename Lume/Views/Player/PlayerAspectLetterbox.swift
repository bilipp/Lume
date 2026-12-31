import SwiftUI

extension View {
    /// Letterboxes an engine surface to `mode`'s forced ratio, centred on
    /// black. Other modes leave the surface at the full container. The
    /// surface keeps its identity across modes, so a switch never remounts it.
    func playerAspectLetterbox(_ mode: PlayerAspectMode) -> some View {
        modifier(PlayerAspectZoomModifier(mode: mode))
    }
}

private struct PlayerAspectZoomModifier: ViewModifier {
    let mode: PlayerAspectMode
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let detector = SmartZoomBarDetector.shared

    func body(content: Content) -> some View {
        let zoom = mode.zoomScale(smartCropScale: detector.detectedScale)
        PlayerAspectLetterboxLayout(ratio: mode.forcedRatio) {
            content
                .scaleEffect(zoom)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: zoom)
        }
        .clipped()
        .background(Color.black)
    }
}

private struct PlayerAspectLetterboxLayout: Layout {
    let ratio: CGFloat?

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
        let size = proposal.replacingUnspecifiedDimensions()
        if size.width.isFinite, size.height.isFinite { return size }
        return subviews.first?.sizeThatFits(proposal) ?? .zero
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        let rect = PlayerAspectMode.fit.videoRect(
            videoSize: ratio.map { CGSize(width: $0, height: 1) },
            in: bounds.size
        )
        for subview in subviews {
            subview.place(
                at: CGPoint(x: bounds.minX + rect.minX, y: bounds.minY + rect.minY),
                proposal: ProposedViewSize(rect.size)
            )
        }
    }
}
