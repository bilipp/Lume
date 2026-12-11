import SwiftUI

extension EnvironmentValues {
    /// True while the player draws its video in the small frame above the
    /// portrait companion pane, where the video must stay below the status bar.
    @Entry var playerIsCompactFrame = false
}

/// Full-bleed for the player's own layers, except inside the compact portrait
/// frame. The edge set changes rather than the modifier, so toggling the
/// value never changes the structural identity of the engine view it wraps.
private struct PlayerSurfaceSafeAreaModifier: ViewModifier {
    @Environment(\.playerIsCompactFrame) private var isCompactFrame

    func body(content: Content) -> some View {
        content.ignoresSafeArea(.all, edges: isCompactFrame ? [] : .all)
    }
}

/// Sizes and gaps of the player controls. The portrait frame on an iPhone is
/// about 220 pt tall, so the same controls close their gaps there instead of
/// becoming a second, smaller set.
nonisolated struct PlayerControlsMetrics: Equatable {
    var horizontalPadding: CGFloat = 20
    var topPadding: CGFloat = 12
    var bottomPadding: CGFloat = 28
    /// Between the title row, the scrubber and the time labels.
    var bottomSpacing: CGFloat = 14
    var transportSpacing: CGFloat = 32
    var playDiameter: CGFloat = 76
    var playGlyphSize: CGFloat = 30
    var skipDiameter: CGFloat = 60
    var skipGlyphSize: CGFloat = 22
    /// The codec and resolution chips above the title.
    var showsStreamInfo = true

    static let regular = PlayerControlsMetrics()

    static let tight = PlayerControlsMetrics(
        horizontalPadding: 12,
        topPadding: 4,
        bottomPadding: 6,
        bottomSpacing: 4,
        transportSpacing: 20,
        playDiameter: 52,
        playGlyphSize: 22,
        skipDiameter: 44,
        skipGlyphSize: 17,
        showsStreamInfo: false
    )

    /// Below this height the regular layout's three rows overlap.
    static let tightHeightLimit: CGFloat = 320

    static func fitting(height: CGFloat) -> PlayerControlsMetrics {
        height < tightHeightLimit ? .tight : .regular
    }
}

extension EnvironmentValues {
    @Entry var playerControlsMetrics = PlayerControlsMetrics.regular
}

extension View {
    func playerSurfaceIgnoresSafeArea() -> some View {
        modifier(PlayerSurfaceSafeAreaModifier())
    }
}
