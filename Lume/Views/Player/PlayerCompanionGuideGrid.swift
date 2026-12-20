//
//  PlayerCompanionGuideGrid.swift
//  Lume
//
//  The mini guide's grid under the portrait player, drawn from the Live TV
//  guide's building blocks at compact density: the ruler and day corner over
//  a frozen channel column beside one 2D-scrollable programme surface. Rows
//  and cells realize inside the shared `EPGScrollSync` windows, as in the
//  full guide.
//

#if os(iOS)
    import SwiftUI

    struct PlayerCompanionGuideGrid: View {
        let model: PlayerCompanionGuideGridModel
        let metrics: EPGMetrics
        let onSelectProgramme: ((PlayerCompanionGuideChannel, EPGProgramCell) -> Void)?
        let onSelectChannel: ((PlayerCompanionGuideChannel) -> Void)?

        @State private var sync = EPGScrollSync()
        @State private var position = ScrollPosition()
        @State private var viewportHeight: CGFloat = 0
        /// The scroll to now and the playing channel, issued when the grid
        /// first has a size and again whenever the playing row moves.
        @State private var pendingScroll = EPGPendingScroll()
        @State private var didStartInitialScroll = false

        var body: some View {
            VStack(spacing: 0) {
                HStack(spacing: metrics.channelColumnGap) {
                    EPGRulerCorner(metrics: metrics, sync: sync)
                        .frame(width: metrics.channelColumnWidth, height: metrics.headerHeight)
                    EPGRulerStrip(timeline: model.timeline, metrics: metrics, sync: sync)
                }
                .frame(height: metrics.headerHeight)
                .accessibilityHidden(true)

                HStack(spacing: metrics.channelColumnGap) {
                    PlayerCompanionGuideColumn(model: model, metrics: metrics, sync: sync, onSelectChannel: onSelectChannel)
                    grid
                }
            }
            .padding(.horizontal, metrics.channelColumnGap)
        }

        private var grid: some View {
            ScrollView([.horizontal, .vertical]) {
                PlayerCompanionGuideRows(model: model, metrics: metrics, sync: sync, onSelectProgramme: onSelectProgramme)
                    .frame(minHeight: viewportHeight, alignment: .topLeading)
            }
            .scrollIndicators(.hidden)
            .scrollPosition($position)
            .onScrollGeometryChange(for: CGRect.self) { CGRect(origin: $0.contentOffset, size: $0.containerSize) } action: { _, new in
                handleGeometry(new)
            }
            .onChange(of: PlayingAnchor(index: model.playingIndex, firstRowID: model.rows.first?.id)) {
                guard didStartInitialScroll, sync.viewport.width > 0, sync.viewport.height > 0 else { return }
                issueScroll(to: initialTarget(viewport: sync.viewport, now: Date()))
            }
        }

        private struct PlayingAnchor: Equatable {
            let index: Int?
            let firstRowID: String?
        }

        private func handleGeometry(_ geometry: CGRect) {
            if viewportHeight != geometry.height {
                viewportHeight = geometry.height
            }
            let now = Date()
            let clamped = CGPoint(x: max(0, geometry.origin.x), y: max(0, geometry.origin.y))
            sync.offset = clamped
            sync.viewport = geometry.size
            sync.setMirror(clamped, timeline: model.timeline, metrics: metrics, now: now)
            sync.updateRealizeWindows(offset: clamped, viewport: geometry.size, metrics: metrics)
            scrollToPlayingIfNeeded(geometry, now: now)
        }

        /// Scrolls to now and the playing channel when the grid first has a
        /// size, re-issued while the OS drops it (see `EPGPendingScroll`).
        private func scrollToPlayingIfNeeded(_ geometry: CGRect, now: Date) {
            guard geometry.width > 0, geometry.height > 0 else { return }
            if !didStartInitialScroll {
                didStartInitialScroll = true
                issueScroll(to: initialTarget(viewport: geometry.size, now: now))
            } else if let target = pendingScroll.replayTarget(at: geometry) {
                EPGPendingScroll.issue(target, on: $position) { pendingScroll.target == target }
            }
        }

        private func issueScroll(to target: CGPoint) {
            pendingScroll = EPGPendingScroll(target)
            EPGPendingScroll.issue(target, on: $position) { pendingScroll.target == target }
        }

        private func initialTarget(viewport: CGSize, now: Date) -> CGPoint {
            let timeline = model.timeline
            let leadIn = now.addingTimeInterval(-Double(metrics.nowLeadInMinutes) * 60)
            let maxX = max(0, timeline.totalWidth - viewport.width)
            let targetX = min(max(0, timeline.x(for: leadIn)), maxX)
            guard let playing = model.playingIndex else { return CGPoint(x: targetX, y: 0) }
            let maxY = max(0, metrics.contentHeight(rowCount: model.rows.count) - viewport.height)
            let centred = metrics.rowOriginY(playing) + metrics.rowHeight / 2 - viewport.height / 2
            return CGPoint(x: targetX, y: min(max(0, centred), maxY))
        }
    }

    // MARK: - Channel column

    /// The frozen channel column, shifted to mirror the grid's vertical
    /// position. The offset lives here, on the parent that observes the
    /// mirror, so a scrolled frame shifts the cells without rebuilding them.
    private struct PlayerCompanionGuideColumn: View {
        let model: PlayerCompanionGuideGridModel
        let metrics: EPGMetrics
        let sync: EPGScrollSync
        let onSelectChannel: ((PlayerCompanionGuideChannel) -> Void)?

        var body: some View {
            Color.clear
                .frame(width: metrics.channelColumnWidth)
                .frame(maxHeight: .infinity)
                .overlay(alignment: .top) {
                    PlayerCompanionGuideColumnCells(
                        model: model, metrics: metrics, sync: sync, onSelectChannel: onSelectChannel
                    )
                    .equatable()
                    .offset(y: -sync.mirror.y)
                }
                .clipped()
                // `clipped()` leaves hit testing alone: without this, a realized
                // cell scrolled past the column's top would take taps meant for
                // the player above it.
                .contentShape(Rectangle())
        }
    }

    /// The column's channel cells, realized inside the shared row window.
    private struct PlayerCompanionGuideColumnCells: View, Equatable {
        let model: PlayerCompanionGuideGridModel
        let metrics: EPGMetrics
        /// Observed for `rowWindow` only.
        let sync: EPGScrollSync
        /// Not compared: what it reads of the pane, the list's scope, only
        /// changes along with the rows.
        let onSelectChannel: ((PlayerCompanionGuideChannel) -> Void)?

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.model.rows.count == rhs.model.rows.count
                && lhs.model.rows.first?.id == rhs.model.rows.first?.id
                && lhs.model.rows.last?.id == rhs.model.rows.last?.id
                && lhs.model.playingIndex == rhs.model.playingIndex
        }

        var body: some View {
            let realized = PlayerCompanionGuideRows.realizedIndices(
                rowCount: model.rows.count, window: sync.rowWindow, metrics: metrics
            )
            ZStack(alignment: .topLeading) {
                ForEach(realized, id: \.self) { index in
                    cell(model.rows[index].channel, isPlaying: index == model.playingIndex)
                        .offset(y: metrics.rowOriginY(index))
                }
            }
            .frame(
                width: metrics.channelColumnWidth,
                height: metrics.contentHeight(rowCount: model.rows.count),
                alignment: .topLeading
            )
        }

        @ViewBuilder
        private func cell(_ channel: PlayerCompanionGuideChannel, isPlaying: Bool) -> some View {
            if let onSelectChannel {
                Button {
                    onSelectChannel(channel)
                } label: {
                    Color.clear.frame(width: metrics.channelColumnWidth, height: metrics.rowHeight)
                }
                .buttonStyle(ChannelButtonStyle(channel: channel, metrics: metrics, isPlaying: isPlaying))
                .accessibilityLabel(Text(channel.name))
                .accessibilityAddTraits(isPlaying ? .isSelected : [])
            } else {
                ChannelCell(channel: channel, metrics: metrics, isPlaying: isPlaying, isPressed: false)
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(isPlaying ? .isSelected : [])
            }
        }
    }

    /// Draws a channel button as its cell: the hub card while pressed.
    private struct ChannelButtonStyle: ButtonStyle {
        let channel: PlayerCompanionGuideChannel
        let metrics: EPGMetrics
        let isPlaying: Bool

        func makeBody(configuration: Configuration) -> some View {
            ChannelCell(channel: channel, metrics: metrics, isPlaying: isPlaying, isPressed: configuration.isPressed)
                .contentShape(Rectangle())
                .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
        }
    }

    /// A channel cell, ringed in the accent colour while it is the one playing.
    private struct ChannelCell: View {
        let channel: PlayerCompanionGuideChannel
        let metrics: EPGMetrics
        let isPlaying: Bool
        let isPressed: Bool

        private var highlight: EPGChannelCellHighlight {
            if isPressed { return .hub }
            return isPlaying ? .row : .none
        }

        var body: some View {
            EPGChannelCell(
                name: channel.name,
                logoURL: channel.logoURL,
                catchupCapable: channel.catchupCapable,
                metrics: metrics,
                highlight: highlight
            )
            .overlay {
                if isPlaying {
                    RoundedRectangle(cornerRadius: metrics.channelCornerRadius, style: .continuous)
                        .strokeBorder(LiveTVPalette.accent, lineWidth: 2)
                }
            }
        }
    }

    // MARK: - Programme rows

    /// The programme rows, the playing row's band and the now line. Rows
    /// realize inside the shared row window and cells inside the time window;
    /// the live tint and the now line follow the clock once a minute.
    private struct PlayerCompanionGuideRows: View {
        let model: PlayerCompanionGuideGridModel
        let metrics: EPGMetrics
        /// Observed for `window` and `rowWindow` only.
        let sync: EPGScrollSync
        let onSelectProgramme: ((PlayerCompanionGuideChannel, EPGProgramCell) -> Void)?

        private static let hintTimeFormat = Date.FormatStyle.dateTime.hour().minute()

        static func realizedIndices(rowCount: Int, window: EPGRealizeWindow, metrics: EPGMetrics) -> [Int] {
            guard rowCount > 0 else { return [] }
            let first = max(0, metrics.rowIndex(atY: window.start, .down))
            let last = min(rowCount - 1, metrics.rowIndex(atY: window.end, .up))
            guard first <= last else { return [] }
            return Array(first ... last)
        }

        private var contentHeight: CGFloat {
            metrics.contentHeight(rowCount: model.rows.count)
        }

        var body: some View {
            let realized = Self.realizedIndices(rowCount: model.rows.count, window: sync.rowWindow, metrics: metrics)
            let timeWindow = sync.window
            TimelineView(.everyMinute) { context in
                ZStack(alignment: .topLeading) {
                    if let playing = model.playingIndex {
                        RoundedRectangle(cornerRadius: metrics.blockCornerRadius, style: .continuous)
                            .fill(LiveTVPalette.accent.opacity(0.12))
                            .frame(width: model.timeline.totalWidth, height: metrics.rowHeight)
                            .offset(y: metrics.rowOriginY(playing))
                    }
                    ForEach(realized, id: \.self) { index in
                        strip(model.rows[index], timeWindow: timeWindow, now: context.date)
                            .offset(y: metrics.rowOriginY(index))
                    }
                    EPGNowIndicator(height: contentHeight)
                        .offset(x: model.timeline.x(for: context.date) - EPGNowIndicator.width / 2)
                        .allowsHitTesting(false)
                }
                .frame(width: model.timeline.totalWidth, height: contentHeight, alignment: .topLeading)
            }
        }

        private func strip(_ row: PlayerCompanionGuideRow, timeWindow: EPGRealizeWindow, now: Date) -> some View {
            let range = EPGProgramStrip.realizedRange(cells: row.cells, timeline: model.timeline, window: timeWindow)
            return ZStack(alignment: .topLeading) {
                ForEach(row.cells[range]) { cell in
                    cellView(cell, in: row, now: now)
                        .offset(x: model.timeline.x(for: cell.start))
                }
            }
            .frame(width: model.timeline.totalWidth, height: metrics.rowHeight, alignment: .topLeading)
        }

        @ViewBuilder
        private func cellView(_ cell: EPGProgramCell, in row: PlayerCompanionGuideRow, now: Date) -> some View {
            let canReplay = row.channel.canReplay(cell, now: now)
            if let onSelectProgramme {
                Button {
                    onSelectProgramme(row.channel, cell)
                } label: {
                    Color.clear.frame(width: cell.width, height: metrics.rowHeight)
                }
                .buttonStyle(EPGProgramButtonStyle(cell: cell, metrics: metrics, now: now, canReplay: canReplay))
                .modifier(CellAccessibility(cell: cell, channelName: row.channel.name))
            } else {
                EPGProgramBlock(cell: cell, metrics: metrics, now: now, canReplay: canReplay)
                    .accessibilityElement(children: .ignore)
                    .modifier(CellAccessibility(cell: cell, channelName: row.channel.name))
            }
        }

        /// One element per cell: the programme's title, its times and channel
        /// as the hint; a gap reads as its channel.
        private struct CellAccessibility: ViewModifier {
            let cell: EPGProgramCell
            let channelName: String

            func body(content: Content) -> some View {
                if cell.isGap {
                    content
                        .accessibilityLabel(Text(channelName))
                        .accessibilityHint(Text("No programme information"))
                } else {
                    let time = PlayerCompanionGuideRows.hintTimeFormat
                    content
                        .accessibilityLabel(Text(cell.title))
                        .accessibilityHint(Text("\(cell.start, format: time) to \(cell.end, format: time) on \(channelName)"))
                }
            }
        }
    }
#endif
