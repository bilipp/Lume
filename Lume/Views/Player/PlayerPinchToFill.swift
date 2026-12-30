import SwiftUI

#if os(iOS) || os(macOS)
    /// Pinch on the player surface snaps the session aspect mode between fit and
    /// fill when the gesture ends. Simultaneous, so the surface's tap and the
    /// controls' own gestures keep working. The compact frame ignores it.
    private struct PlayerPinchToFill: ViewModifier {
        @Environment(\.playerAspectMode) private var aspectMode
        @Environment(\.playerIsCompactFrame) private var isCompactFrame

        func body(content: Content) -> some View {
            content.simultaneousGesture(
                MagnifyGesture().onEnded { value in
                    guard !isCompactFrame else { return }
                    aspectMode.wrappedValue = PlayerAspectMode.mode(afterPinch: value.magnification, from: aspectMode.wrappedValue)
                }
            )
        }
    }

    extension View {
        /// iOS/iPadOS touch and the macOS trackpad only; a no-op elsewhere.
        func playerPinchToFill() -> some View {
            modifier(PlayerPinchToFill())
        }
    }
#else
    extension View {
        func playerPinchToFill() -> some View {
            self
        }
    }
#endif
