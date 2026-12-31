import SwiftUI

extension EnvironmentValues {
    /// The full-screen player session's aspect mode, for the engine surfaces
    /// and the overlays' aspect control. Multiview tiles and guide previews
    /// never set it, so they keep the constant fit.
    @Entry var playerAspectMode: Binding<PlayerAspectMode> = .constant(.fit)
}

/// Hands the session mode to the engine view. The compact portrait frame
/// always reads fit; the session mode comes back in full screen.
struct PlayerAspectModeHost: ViewModifier {
    @Binding var sessionMode: PlayerAspectMode
    @Environment(\.playerIsCompactFrame) private var isCompactFrame

    func body(content: Content) -> some View {
        let activeSmartZoom = !isCompactFrame && sessionMode == .smartZoom
        content
            .environment(\.playerAspectMode, binding)
            .onAppear { SmartZoomBarDetector.shared.setActive(activeSmartZoom) }
            .onChange(of: activeSmartZoom) { _, active in SmartZoomBarDetector.shared.setActive(active) }
            .onDisappear { SmartZoomBarDetector.shared.setActive(false) }
    }

    private var binding: Binding<PlayerAspectMode> {
        let isCompactFrame = isCompactFrame
        return Binding(
            get: { isCompactFrame ? .fit : sessionMode },
            set: { sessionMode = $0 }
        )
    }
}

extension View {
    /// Applies `mode` to an engine surface on appear and on every change.
    func followsPlayerAspectMode(
        _ mode: PlayerAspectMode,
        apply: @escaping (PlayerAspectMode) -> Void
    ) -> some View {
        onAppear { apply(mode) }
            .onChange(of: mode) { _, newMode in apply(newMode) }
    }

    func playerAspectModeHost(_ sessionMode: Binding<PlayerAspectMode>) -> some View {
        modifier(PlayerAspectModeHost(sessionMode: sessionMode))
    }
}
