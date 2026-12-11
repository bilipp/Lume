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

/// The overlays' compact controls inside the portrait frame, their classic
/// controls everywhere else.
struct PlayerControlsLayout<Classic: View, Compact: View>: View {
    @ViewBuilder let classic: Classic
    @ViewBuilder let compact: Compact

    @Environment(\.playerIsCompactFrame) private var isCompactFrame

    var body: some View {
        if isCompactFrame {
            compact
        } else {
            classic
        }
    }
}

extension View {
    func playerSurfaceIgnoresSafeArea() -> some View {
        modifier(PlayerSurfaceSafeAreaModifier())
    }
}
