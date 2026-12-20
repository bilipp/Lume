//
//  SyncActivityView+TV.swift
//  Lume
//
//  The tvOS sync activity screen: the ring and the actions on the left, the
//  steps on the right, on the flat dark fill the settings surfaces share. A
//  plain sheet renders as a clipped centred card there.
//

#if os(tvOS)

    import SwiftUI

    extension SyncActivityView {
        var content: some View {
            HStack(alignment: .center, spacing: 96) {
                VStack(spacing: 44) {
                    SyncActivityHeader(phase: phase, title: title, progress: progress, ringSize: 220, ringWidth: 16, isCompact: false)
                        .animation(.snappy, value: phase)
                    tvActions
                }
                .frame(width: TVSettingsMetrics.sideColumnWidth)

                VStack(alignment: .leading, spacing: 36) {
                    if let progress {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(progress.steps) { step in
                                TVSyncStepRow(step: step, progress: progress)
                            }
                        }
                    } else if phase == .idle, !syncTargets.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(syncTargets) { playlist in
                                TVLastSyncedRow(name: playlist.name, date: playlist.lastSyncDate)
                            }
                        }
                    }

                    if let upNext = queue?.upNext, !upNext.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            TVSettingsSectionLabel("Up Next")
                            ForEach(upNext) { job in
                                Text(verbatim: job.name)
                                    .font(.system(size: 26))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, TVSettingsMetrics.rowHPadding)
                            }
                        }
                    }
                }
                .frame(maxWidth: TVSettingsMetrics.contentMaxWidth, alignment: .leading)
            }
            .padding(.horizontal, 80)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .tvSettingsBackground()
        }

        private var tvActions: some View {
            VStack(spacing: 18) {
                // Outside the switch so starting a sync keeps focus on it: in
                // the tab, the next button down would be Stop Sync.
                if showsSyncNow {
                    Button {
                        if !isQueueBusy { syncNow() }
                    } label: {
                        if phase == .syncing {
                            Text("Syncing…")
                        } else {
                            Label("Sync Now", systemImage: "arrow.triangle.2.circlepath")
                        }
                    }
                    .buttonStyle(TVSettingsActionButtonStyle(prominent: true))
                    .focused($isSyncNowFocused)
                }
                switch phase {
                case .syncing:
                    // As a tab there is nothing to close: the sync carries
                    // on in the background wherever the viewer goes next.
                    if onClose == nil {
                        Button("Continue in Background") { close() }
                            .buttonStyle(TVSettingsActionButtonStyle(prominent: true))
                    }
                    Button("Stop Sync") { stopSync() }
                        .buttonStyle(TVSettingsActionButtonStyle())
                case let .failed(message):
                    Text(verbatim: message)
                        .font(.system(size: 22))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Button {
                        retry()
                    } label: {
                        Label("Try Again", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(TVSettingsActionButtonStyle(prominent: true))
                    Button("Close") { close() }
                        .buttonStyle(TVSettingsActionButtonStyle())
                case .finished, .idle:
                    Button("Done") { close() }
                        .buttonStyle(TVSettingsActionButtonStyle(prominent: syncTargets.isEmpty))
                }
            }
            .focusSection()
            .defaultFocus($isSyncNowFocused, true)
            .onChange(of: router?.pendingSyncNowFocus, initial: true) { _, pending in
                guard pending == true else { return }
                router?.pendingSyncNowFocus = false
                focusSyncNowAfterQuickSwitch()
            }
        }

        /// The quick switch closing hands focus back to the tab bar. Moved
        /// once the overlay has gone and the tabs are enabled again: a write
        /// while they are still disabled is dropped.
        private func focusSyncNowAfterQuickSwitch() {
            Task {
                try? await Task.sleep(for: .milliseconds(300))
                guard showsSyncNow else { return }
                isSyncNowFocused = true
            }
        }

        /// A disabled button would give up focus, so busy is checked on press.
        private var showsSyncNow: Bool {
            guard !syncTargets.isEmpty else { return false }
            switch phase {
            case .finished, .idle: return true
            case .syncing: return onClose != nil
            case .failed: return false
            }
        }
    }

    private struct TVLastSyncedRow: View {
        let name: String
        let date: Date?

        var body: some View {
            HStack(spacing: 22) {
                Image(systemName: "tv")
                    .font(.system(size: 26))
                    .frame(width: 44)

                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: name)
                        .font(.system(size: 28))
                        .lineLimit(1)

                    SyncLastSyncedText(date: date)
                        .font(.system(size: 22))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(.vertical, 12)
            .padding(.horizontal, TVSettingsMetrics.rowHPadding)
        }
    }

    private struct TVSyncStepRow: View {
        let step: SyncStep
        let progress: SyncProgress

        var body: some View {
            let state = progress.state(for: step)
            HStack(spacing: 22) {
                Image(systemName: step.systemImage)
                    .font(.system(size: 26))
                    .frame(width: 44)

                Text(step.title)
                    .font(.system(size: 28, weight: state == .active ? .semibold : .regular))

                Spacer(minLength: 16)

                Text(verbatim: progress.detail(for: step))
                    .font(.system(size: 22))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)

                status(state)
                    .frame(width: 40, height: 40)
            }
            .foregroundStyle(state.isDimmed ? .secondary : .primary)
            .padding(.vertical, 12)
            .padding(.horizontal, TVSettingsMetrics.rowHPadding)
        }

        @ViewBuilder
        private func status(_ state: SyncStepState) -> some View {
            if let symbol = state.statusSymbol {
                Image(systemName: symbol)
                    .font(.system(size: state == .completed || state == .failed ? 30 : 28))
                    .foregroundStyle(state.statusTint)
            } else {
                ProgressView()
            }
        }
    }

#endif
