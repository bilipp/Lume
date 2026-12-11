//
//  PlayerFullscreenToggleButton.swift
//  Lume
//
//  The top-bar button that takes the video out of the small frame above the
//  portrait companion pane and back.
//

import SwiftUI

#if os(iOS)

    /// Expands the video out of the compact frame (iPhone: turns to landscape;
    /// iPad: fills the window) and, on iPad, collapses it back. Outside the
    /// compact frame it shows only while the viewer's own expansion is in
    /// effect, so the classic layout never offers a button it didn't need.
    struct PlayerFullscreenToggleButton: View {
        var onResetHideTimer: () -> Void

        @Environment(\.playerFullscreenToggle) private var toggle
        @Environment(\.playerIsCompactFrame) private var isCompactFrame

        var body: some View {
            if let toggle, isCompactFrame || toggle.isExpanded {
                Button {
                    toggle.toggle()
                    onResetHideTimer()
                } label: {
                    PlayerFullscreenGlyph(
                        systemName: toggle.isExpanded
                            ? "arrow.down.right.and.arrow.up.left"
                            : "arrow.up.left.and.arrow.down.right",
                        diameter: 44
                    )
                }
                .buttonStyle(.plain)
                .accessibilityLabel(toggle.isExpanded ? "Exit Full Screen" : "Full Screen")
            }
        }
    }

    /// A white glyph in an interactive Liquid Glass circle, matching the
    /// overlays' standalone controls.
    private struct PlayerFullscreenGlyph: View {
        let systemName: String
        let diameter: CGFloat
        var font: Font = .body

        var body: some View {
            Image(systemName: systemName)
                .symbolReplaceTransition(value: systemName)
                .font(font.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: diameter, height: diameter)
                .contentShape(Circle())
                .glassEffectCompat(.regularInteractive, in: Circle())
        }
    }

#endif
