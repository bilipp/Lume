//
//  SyncActivityView.swift
//  Lume
//
//  The playlist sync as a sheet: where the running one has got to, how the
//  last one ended, and what is waiting behind it, with Sync Now while nothing
//  runs. The sync belongs to `AutoSyncQueue` and keeps running when this is
//  closed.
//
//  iOS, macOS and visionOS use the grouped form below; tvOS has its own
//  full-screen layout in `SyncActivityView+TV`.
//

import SwiftData
import SwiftUI

struct SyncActivityView: View {
    @Environment(AutoSyncQueue.self) var queue: AutoSyncQueue?
    @Environment(\.modelContext) var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(\.catalogScope) var catalogScope
    @AppStorage(SyncFrequency.storageKey) var syncFrequencyRaw: String = SyncFrequency.defaultValue.rawValue
    @Query var playlists: [Playlist]
    #if os(tvOS)
        @Environment(DeepLinkRouter.self) var router: DeepLinkRouter?
        @FocusState var isSyncNowFocused: Bool
    #endif

    /// Set from a playlist's settings: Sync Now syncs that playlist rather
    /// than what the library has on screen.
    let playlist: Playlist?

    /// Set where this is a tab rather than a presentation (tvOS): there is
    /// nothing to dismiss, so closing means leaving the tab.
    let onClose: (() -> Void)?

    init(playlist: Playlist? = nil, onClose: (() -> Void)? = nil) {
        self.playlist = playlist
        self.onClose = onClose
        if let playlistID = playlist?.id {
            _playlists = Query(filter: #Predicate { $0.id == playlistID })
        }
    }

    /// What the sheet is showing. The running sync wins over the last result.
    enum Phase: Equatable {
        case syncing
        case finished
        case failed(String)
        case idle
    }

    var phase: Phase {
        if queue?.running != nil { return .syncing }
        guard let recent = queue?.recent else { return .idle }
        return recent.errorMessage.map(Phase.failed) ?? .finished
    }

    var job: SyncJob? {
        queue?.running?.job ?? queue?.recent?.job
    }

    /// The header's title: the playlist being synced, or with nothing
    /// running, what Sync Now covers.
    var title: String? {
        if let job { return job.name }
        if let playlist { return playlist.name }
        guard !syncTargets.isEmpty else { return nil }
        return catalogScope.isCombined ? PlaylistSelectionStore.combinedTitle : syncTargets.first?.name
    }

    var progress: SyncProgress? {
        queue?.running?.progress ?? queue?.recent?.progress
    }

    var body: some View {
        content
            .onDisappear { queue?.acknowledgeRecent() }
    }

    func close() {
        if let onClose { onClose() } else { dismiss() }
    }

    func stopSync() {
        queue?.stopRunning()
        close()
    }

    func retry() {
        queue?.retryRecent(context: modelContext)
    }

    /// The playlists Sync Now covers: the one from its settings, or the
    /// library's scope (every Combined member).
    var syncTargets: [Playlist] {
        if let playlist { return [playlist] }
        return playlists.members(of: catalogScope)
    }

    var isQueueBusy: Bool {
        queue?.isBusy ?? true
    }

    /// Forced, unlike the toolbar tap that opened this: due or not.
    func syncNow() {
        guard let queue else { return }
        if let playlist {
            queue.sync(playlist, context: modelContext)
        } else {
            queue.syncOnScreenNow(
                scope: catalogScope,
                playlists: playlists,
                frequency: SyncFrequency.resolve(syncFrequencyRaw),
                context: modelContext
            )
        }
    }
}

/// When a playlist last finished a sync, relative to now.
struct SyncLastSyncedText: View {
    let date: Date?

    var body: some View {
        if let date {
            Text("Last synced \(Text(date, format: .relative(presentation: .named)))")
        } else {
            Text("Never synced")
        }
    }
}

// MARK: - Header

/// The ring, the playlist and one line on what is happening. Its own view so
/// the per-batch progress writes re-render it alone.
struct SyncActivityHeader: View {
    let phase: SyncActivityView.Phase
    let title: String?
    let progress: SyncProgress?
    var ringSize: CGFloat = 64
    var ringWidth: CGFloat = 6
    /// Ring beside the text, for a sheet; stacked and centred on tvOS.
    var isCompact = true

    var body: some View {
        let layout = isCompact ? AnyLayout(HStackLayout(spacing: 16)) : AnyLayout(VStackLayout(spacing: 28))
        layout {
            ZStack {
                SyncProgressRing(fraction: ringFraction, lineWidth: ringWidth)
                    .foregroundStyle(tint)
                centre
            }
            .frame(width: ringSize, height: ringSize)

            VStack(alignment: isCompact ? .leading : .center, spacing: 4) {
                if let title {
                    Text(verbatim: title)
                        .font(.title2.weight(.bold))
                        .lineLimit(2)
                }
                statusLine
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .multilineTextAlignment(isCompact ? .leading : .center)
            .frame(maxWidth: isCompact ? .infinity : nil, alignment: .leading)
        }
        .frame(maxWidth: .infinity)
    }

    private var ringFraction: Double {
        switch phase {
        case .syncing: progress?.overallFraction ?? 0
        case .finished, .failed, .idle: 1
        }
    }

    @ViewBuilder
    private var centre: some View {
        switch phase {
        case .syncing:
            if let progress {
                progress.overallPercent
                    .font(.system(size: ringSize * 0.25, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText())
            }
        case .finished, .idle:
            Image(systemName: "checkmark")
                .font(.system(size: ringSize * 0.38, weight: .bold))
                .foregroundStyle(tint)
                .transition(.scale.combined(with: .opacity))
        case .failed:
            Image(systemName: "exclamationmark")
                .font(.system(size: ringSize * 0.38, weight: .bold))
                .foregroundStyle(tint)
        }
    }

    @ViewBuilder
    private var statusLine: some View {
        switch phase {
        case .syncing:
            if let progress {
                SyncStepLine(progress: progress)
            }
        case .finished: Text("Sync complete")
        case .failed:
            if progress?.failedSteps.isEmpty == false {
                Text("Synced with errors")
            } else {
                Text("Sync failed")
            }
        case .idle: Text("Up to date")
        }
    }

    private var tint: Color {
        switch phase {
        case .syncing:
            #if os(tvOS)
                .white
            #else
                .accentColor
            #endif
        case .finished, .idle: .green
        case .failed: .orange
        }
    }
}

// MARK: - iOS / macOS / visionOS

#if !os(tvOS)

    extension SyncActivityView {
        var content: some View {
            NavigationStack {
                Form {
                    Section {
                        SyncActivityHeader(phase: phase, title: title, progress: progress)
                            .animation(.snappy, value: phase)
                    }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())

                    if let progress {
                        Section {
                            ForEach(progress.steps) { step in
                                SyncStepRow(step: step, progress: progress)
                            }
                        }
                    } else if phase == .idle, !syncTargets.isEmpty {
                        Section {
                            ForEach(syncTargets) { playlist in
                                LabeledContent {
                                    SyncLastSyncedText(date: playlist.lastSyncDate)
                                } label: {
                                    Text(verbatim: playlist.name)
                                }
                            }
                        }
                    }

                    if let upNext = queue?.upNext, !upNext.isEmpty {
                        Section("Up Next") {
                            ForEach(upNext) { job in
                                Label {
                                    Text(verbatim: job.name)
                                } icon: {
                                    Image(systemName: "clock")
                                }
                            }
                        }
                    }

                    actions
                }
                .formStyle(.grouped)
                .navigationTitle("Sync")
                #if os(iOS)
                    .navigationBarTitleDisplayMode(.inline)
                #endif
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { dismiss() }
                        }
                    }
            }
            #if os(iOS)
            .presentationDetents([.medium, .large])
            #endif
            #if os(macOS)
            .frame(minWidth: 420, minHeight: 520)
            #endif
        }

        @ViewBuilder
        private var actions: some View {
            switch phase {
            case .syncing:
                Section {
                    Button("Stop Sync", role: .destructive) { stopSync() }
                } footer: {
                    Text("You can keep using Lume while your playlist syncs.")
                }
            case let .failed(message):
                Section {
                    Button {
                        retry()
                    } label: {
                        Label("Try Again", systemImage: "arrow.clockwise")
                    }
                } footer: {
                    Text(verbatim: message)
                }
            case .finished, .idle:
                if !syncTargets.isEmpty {
                    Section {
                        Button {
                            syncNow()
                        } label: {
                            Label("Sync Now", systemImage: "arrow.triangle.2.circlepath")
                        }
                        .disabled(isQueueBusy)
                    }
                }
            }
        }
    }

    /// One step of the pipeline: what it is, what it last reported, and
    /// whether it is waiting, running or done.
    private struct SyncStepRow: View {
        let step: SyncStep
        let progress: SyncProgress

        var body: some View {
            let state = progress.state(for: step)
            HStack(spacing: 12) {
                Label {
                    Text(step.title)
                } icon: {
                    Image(systemName: step.systemImage)
                }
                .foregroundStyle(state.isDimmed ? .secondary : .primary)

                Spacer(minLength: 8)

                Text(verbatim: progress.detail(for: step))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .contentTransition(.numericText())

                status(state)
                    .frame(width: 22)
            }
            .accessibilityElement(children: .combine)
        }

        @ViewBuilder
        private func status(_ state: SyncStepState) -> some View {
            if let symbol = state.statusSymbol {
                Image(systemName: symbol)
                    .foregroundStyle(state.statusTint)
                    .id(symbol)
                    .transition(state == .completed ? .scale.combined(with: .opacity) : .identity)
            } else {
                ProgressView()
                    .controlSize(.small)
            }
        }
    }

#endif
