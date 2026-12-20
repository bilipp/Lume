//
//  PlayerLoadingIndicator.swift
//  Lume
//
//  Centered spinner shown over the video host while the engine is preparing or
//  (re)buffering. KSPlayer sits in `.preparing` / `.buffering` for ~10–20s
//  before the first frame, so the host suppresses its controls and shows this
//  instead — otherwise the idle Play button reads as "paused, press me".
//

import SwiftUI

/// Centered spinner shown while the engine is preparing or (re)buffering. The
/// optional `title` is supplied only on the first open — where the dimmed
/// backdrop reads as "Loading <title>…" — and dropped for mid-stream stalls so
/// the spinner sits unobtrusively over the paused frame.
///
/// On the first open the engines hold their controls back until the first
/// frame, so outside tvOS (where Menu still leaves the player) `onClose` adds a
/// close button — otherwise a slow or dead stream traps the viewer until the
/// startup watchdog gives up.
@available(iOS 16.0, macOS 13.0, tvOS 16.0, *)
struct PlayerLoadingIndicator: View {
    let title: String?
    var onClose: (() -> Void)?

    /// Always false off iOS.
    @Environment(\.playerIsCompactFrame) private var isCompactFrame

    var body: some View {
        ZStack(alignment: .topLeading) {
            spinner
                .allowsHitTesting(false)

            #if !os(tvOS)
                if let onClose, let title, !title.isEmpty {
                    closeButton(action: onClose)
                }
            #endif
        }
    }

    private var spinner: some View {
        ZStack {
            // A light dim keeps the spinner legible over a bright first frame
            // without fully hiding the video once it starts to come through.
            Color.black.opacity(0.4)
                .playerSurfaceIgnoresSafeArea()

            VStack(spacing: spacing) {
                ProgressView()
                    .progressViewStyle(.circular)
                    .controlSize(.large)
                    .tint(.white)
                    .scaleEffect(spinnerScale)

                if let title, !title.isEmpty {
                    Text(title)
                        .font(titleFont)
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                        .lineLimit(isCompactFrame ? 1 : 2)
                        .padding(.horizontal, isCompactFrame ? 56 : 40)
                        .shadow(radius: 8)
                }
            }
        }
    }

    #if !os(tvOS)
        private func closeButton(action: @escaping () -> Void) -> some View {
            Button(action: action) {
                Image(systemName: "xmark")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
                    .glassEffectCompat(.regularInteractive, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close player")
            .keyboardShortcut(.escape, modifiers: [])
            .padding(.horizontal, isCompactFrame ? 12 : 20)
            .padding(.top, isCompactFrame ? 8 : 12)
            .macWindowButtonsInset()
        }
    #endif

    #if os(tvOS)
        private var spacing: CGFloat {
            36
        }

        private var spinnerScale: CGFloat {
            2.2
        }

        private var titleFont: Font {
            .system(size: 40, weight: .semibold)
        }
    #else
        private var spacing: CGFloat {
            isCompactFrame ? 10 : 20
        }

        private var spinnerScale: CGFloat {
            isCompactFrame ? 1 : 1.3
        }

        private var titleFont: Font {
            isCompactFrame ? .headline : .title3.weight(.semibold)
        }
    #endif
}
