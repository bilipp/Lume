//
//  ShownContentSyncNote.swift
//  Lume
//
//  Says that content shown again, which the last sync skipped, loads with the
//  next sync of its playlist, and offers to sync it now. Shown only while
//  `ShownContentNotice` holds the playlist. On iOS, macOS and visionOS it is
//  a List section, or rows of the caller's section when `isEmbedded`; on tvOS
//  a settings-pane block.
//

import SwiftData
import SwiftUI

struct ShownContentSyncNote: View {
    let playlist: Playlist?
    var isEmbedded = false

    @Environment(AutoSyncQueue.self) private var queue: AutoSyncQueue?
    @Environment(\.modelContext) private var modelContext

    private var notice: ShownContentNotice {
        .shared
    }

    var body: some View {
        if let playlist, notice.isPending(playlist.id) {
            let isSyncing = queue?.isSyncing(anyOf: [playlist.id]) ?? false
            #if os(tvOS)
                VStack(alignment: .leading, spacing: 8) {
                    message
                        .font(.system(size: 20))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, TVSettingsMetrics.rowHPadding)
                    // Stays enabled while syncing: a disabled button gives up
                    // focus, which would send it somewhere else on the pane.
                    Button {
                        syncNow(playlist, isSyncing: isSyncing)
                    } label: {
                        buttonLabel(isSyncing: isSyncing)
                    }
                    .buttonStyle(TVSettingsRowButtonStyle())
                }
                .focusSection()
            #else
                if isEmbedded {
                    rows(playlist, isSyncing: isSyncing)
                } else {
                    Section {
                        rows(playlist, isSyncing: isSyncing)
                    }
                }
            #endif
        }
    }

    #if !os(tvOS)
        @ViewBuilder
        private func rows(_ playlist: Playlist, isSyncing: Bool) -> some View {
            message
                .font(.footnote)
                .foregroundStyle(.secondary)
            Button {
                syncNow(playlist, isSyncing: isSyncing)
            } label: {
                buttonLabel(isSyncing: isSyncing)
            }
            .disabled(isSyncing || queue == nil)
        }
    #endif

    private func syncNow(_ playlist: Playlist, isSyncing: Bool) {
        guard !isSyncing else { return }
        queue?.sync(playlist, context: modelContext)
    }

    private var message: some View {
        Text("Shown content loads with the next sync.")
    }

    @ViewBuilder
    private func buttonLabel(isSyncing: Bool) -> some View {
        if isSyncing {
            Text("Syncing…")
        } else {
            Text("Sync Now")
        }
    }
}
