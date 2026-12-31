//
//  PlayerSubtitleToolsHost.swift
//  Lume
//
//  Shared environment host connecting `AutoSubtitleCoordinator`,
//  `SubtitleDelayController`, and `MacSubtitleTranslator` to the engine view's
//  `.subtitleSearch(...)` hook and control overlays without duplicating state
//  across playback engines.
//

import SwiftData
import SwiftUI

@MainActor
final class PlayerSubtitleToolsSession {
    let autoSubtitles: AutoSubtitleCoordinator
    let delayController: SubtitleDelayController
    let translator: MacSubtitleTranslator
    let applySubtitle: (ExternalSubtitle) -> Void
    let openSubtitleSearch: () -> Void

    init(
        autoSubtitles: AutoSubtitleCoordinator,
        delayController: SubtitleDelayController,
        translator: MacSubtitleTranslator,
        applySubtitle: @escaping (ExternalSubtitle) -> Void,
        openSubtitleSearch: @escaping () -> Void
    ) {
        self.autoSubtitles = autoSubtitles
        self.delayController = delayController
        self.translator = translator
        self.applySubtitle = applySubtitle
        self.openSubtitleSearch = openSubtitleSearch
    }
}

extension EnvironmentValues {
    @Entry var playerSubtitleTools: PlayerSubtitleToolsSession?
}

/// Control-bar button placed beside `PlayerAspectMenu` to open Subtitle Tools
/// (±10 s live delay, on-device EN → AR Apple Translation, auto-download toggle).
struct PlayerSubtitleToolsButton: View {
    var onResetHideTimer: () -> Void

    @Environment(\.playerSubtitleTools) private var session
    @Environment(\.playerIsCompactFrame) private var isCompactFrame

    var body: some View {
        #if os(macOS) || os(iOS)
            if !isCompactFrame, let session {
                SubtitleEnhancementsButton(
                    autoSubtitles: session.autoSubtitles,
                    delayController: session.delayController,
                    translator: session.translator,
                    activeSubtitle: session.autoSubtitles.lastLoadedSubtitle,
                    onApplySubtitle: { subtitle in
                        session.applySubtitle(subtitle)
                        onResetHideTimer()
                    },
                    onOpenSubtitleSearch: {
                        session.openSubtitleSearch()
                        onResetHideTimer()
                    }
                )
            }
        #endif
    }
}

struct PlayerSubtitleToolsHostModifier: ViewModifier {
    @Binding var isSearchPresented: Bool
    let media: PlayableMedia
    let onPick: (ExternalSubtitle) -> Void

    @Environment(\.modelContext) private var modelContext
    @State private var autoSubtitles = AutoSubtitleCoordinator()
    @State private var delayController = SubtitleDelayController()
    @State private var translator = MacSubtitleTranslator()

    func body(content: Content) -> some View {
        let session = PlayerSubtitleToolsSession(
            autoSubtitles: autoSubtitles,
            delayController: delayController,
            translator: translator,
            applySubtitle: applySubtitle,
            openSubtitleSearch: { isSearchPresented = true }
        )
        content
            .environment(\.playerSubtitleTools, session)
            .sheet(isPresented: $isSearchPresented) {
                SubtitleSearchView(media: media) { picked in
                    applySubtitle(picked)
                }
                .preferredColorScheme(.dark)
                #if os(macOS)
                    .frame(minWidth: 460, idealWidth: 540, minHeight: 480, idealHeight: 600)
                #endif
            }
            .overlay(alignment: .top) {
                VStack(spacing: 8) {
                    if let banner = autoSubtitles.banner {
                        HStack(spacing: 8) {
                            Image(systemName: banner.isError ? "exclamationmark.triangle.fill" : "captions.bubble.fill")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(banner.isError ? .orange : Color.accentColor)
                            Text(verbatim: banner.message)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(.black.opacity(0.75), in: Capsule())
                        .transition(.move(edge: .top).combined(with: .opacity))
                    }
                    SubtitleDelayOSDBadge(delayController: delayController)
                }
                .padding(.top, 64)
                .allowsHitTesting(false)
            }
            .onAppear { configureDelayEngine() }
            .task(id: media.id) {
                autoSubtitles.resetForMedia(media.id)
                delayController.bind(mediaID: media.id)
                translator.reset()
                configureDelayEngine()
                await autoSubtitles.attemptIfNeeded(
                    media: media,
                    ready: true,
                    manualSheetOpen: isSearchPresented,
                    modelContext: modelContext,
                    hasActiveSubtitle: { autoSubtitles.lastLoadedSubtitle != nil },
                    load: { subtitle in applySubtitle(subtitle) }
                )
            }
    }

    private func configureDelayEngine() {
        delayController.onReloadSidecar = onPick
    }

    private func applySubtitle(_ subtitle: ExternalSubtitle) {
        autoSubtitles.registerLoadedSubtitle(subtitle)
        delayController.registerBaseSubtitle(subtitle)
        onPick(subtitle)
    }
}
