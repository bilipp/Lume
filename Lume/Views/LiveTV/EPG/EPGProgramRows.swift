//
//  EPGProgramRows.swift
//  Lume
//
//  The programme rows inside the guide's scrollable surface: windowed
//  absolute placement of rows and cells, plus the "now" line. On tvOS cells
//  are plain views highlighted by the scroller's virtual focus; on touch and
//  pointer platforms they are buttons whose hold (right-click on macOS) offers
//  the programme's actions, Record among them.
//

import SwiftUI

/// The programme rows plus the now line. Rows realize only inside the shared
/// vertical row window and sit at their exact offsets; realization changes on
/// block crossings, not per scrolled frame.
///
/// `Equatable` (wrapped in `.equatable()` by the grid) so parent updates skip
/// this subtree unless the data or the virtual focus changed; Observation
/// still re-runs the body directly on row-window block crossings.
struct EPGRows: View, Equatable {
    let rows: [EPGChannelRow]
    let timeline: EPGTimeline
    let metrics: EPGMetrics
    let now: Date
    /// Observed for `rowWindow` only (per-property tracking).
    let sync: EPGScrollSync
    let dataVersion: Int
    let virtualFocus: EPGVirtualFocus?
    let onPlay: (EPGChannelRow, EPGProgramCell) -> Void
    let onWatchFromStart: (EPGChannelRow, EPGProgramCell) -> Void
    let onShowDetails: (EPGChannelRow, EPGProgramCell) -> Void

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.dataVersion == rhs.dataVersion
            && lhs.rows.count == rhs.rows.count
            && lhs.virtualFocus == rhs.virtualFocus
            && lhs.timeline == rhs.timeline
    }

    private struct IndexedRow: Identifiable {
        let index: Int
        let row: EPGChannelRow
        var id: String {
            row.id
        }
    }

    private var contentHeight: CGFloat {
        metrics.contentHeight(rowCount: rows.count)
    }

    private var realizedRows: [IndexedRow] {
        let window = sync.rowWindow
        guard !rows.isEmpty else { return [] }
        let first = max(0, metrics.rowIndex(atY: window.start, .down))
        let last = min(rows.count - 1, metrics.rowIndex(atY: window.end, .up))
        guard first <= last else { return [] }
        return (first ... last).map { IndexedRow(index: $0, row: rows[$0]) }
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(realizedRows) { entry in
                EPGProgramStrip(
                    row: entry.row,
                    timeline: timeline,
                    metrics: metrics,
                    now: now,
                    sync: sync,
                    onPlay: { cell in onPlay(entry.row, cell) },
                    onWatchFromStart: { cell in onWatchFromStart(entry.row, cell) },
                    onShowDetails: { cell in onShowDetails(entry.row, cell) }
                )
                .equatable()
                .offset(y: metrics.rowOriginY(entry.index))
            }
        }
        .frame(width: timeline.totalWidth, height: contentHeight, alignment: .topLeading)
        .overlay(alignment: .topLeading) {
            TimelineView(.everyMinute) { context in
                EPGNowIndicator(height: contentHeight)
                    .offset(x: timeline.x(for: context.date) - EPGNowIndicator.width / 2)
                    .allowsHitTesting(false)
            }
        }
        #if os(tvOS)
        // Above the now line and every row, so the card's overflow and
        // shadow cover its neighbours; the strips themselves never re-render
        // for a focus move.
        .overlay(alignment: .topLeading) { focusedCard }
        #endif
    }

    #if os(tvOS)
        @ViewBuilder
        private var focusedCard: some View {
            if case let .cell(rowIndex, cellID, cellStart) = virtualFocus, rows.indices.contains(rowIndex),
               let cellIndex = EPGProgramStrip.cellIndex(cells: rows[rowIndex].cells, id: cellID, start: cellStart)
            {
                let cell = rows[rowIndex].cells[cellIndex]
                EPGProgramBlock(
                    cell: cell,
                    metrics: metrics,
                    now: now,
                    isFocused: true,
                    canReplay: EPGProgramStrip.canReplay(cell, in: rows[rowIndex], now: now)
                )
                .offset(x: timeline.x(for: cell.start), y: metrics.rowOriginY(rowIndex) - metrics.focusOverflow)
                .allowsHitTesting(false)
            }
        }
    #endif
}

// MARK: - Programme strip

/// A single channel's row of programme blocks. On tvOS the blocks are plain
/// views — the guide's focusable surface interprets the remote, and `EPGRows`
/// draws the focused card over them. On touch/pointer platforms each
/// block is a button: a tap plays, a hold or right-click opens its context
/// menu — watch, watch from start, record, details.
///
/// Cells are placed at their exact timeline offset, and only the ones inside
/// the shared realization window (plus one neighbour on each side, so
/// navigation never dead-ends at a long programme crossing the window edge)
/// are built.
struct EPGProgramStrip: View, Equatable {
    let row: EPGChannelRow
    let timeline: EPGTimeline
    let metrics: EPGMetrics
    let now: Date
    /// Observed for `window` only (per-property tracking).
    let sync: EPGScrollSync
    let onPlay: (EPGProgramCell) -> Void
    let onWatchFromStart: (EPGProgramCell) -> Void
    let onShowDetails: (EPGProgramCell) -> Void

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.row.id == rhs.row.id
            && lhs.row.cells.count == rhs.row.cells.count
            && lhs.timeline == rhs.timeline
    }

    private var realizedCells: ArraySlice<EPGProgramCell> {
        row.cells[Self.realizedRange(cells: row.cells, timeline: timeline, window: sync.window)]
    }

    /// The cells inside `window`, plus the last one ending at or before its
    /// start and the first one starting at or after its end. Binary search
    /// relies on `EPGGridBuilder.cells` tiling the row sorted and edge-to-edge,
    /// so each cell's end offset grows with its index.
    nonisolated static func realizedRange(
        cells: [EPGProgramCell],
        timeline: EPGTimeline,
        window: EPGRealizeWindow
    ) -> Range<Int> {
        let low = cells.partitioningIndex { timeline.x(for: $0.start) + $0.width > window.start }
        let lower = max(0, low - 1)
        var upper = low
        while upper < cells.count {
            let start = timeline.x(for: cells[upper].start)
            upper += 1
            if start >= window.end { break }
        }
        return lower ..< upper
    }

    /// The last cell starting at or before `offset`, else the first cell. Relies
    /// on the same builder tiling as `realizedRange`.
    nonisolated static func cellIndex(cells: [EPGProgramCell], timeline: EPGTimeline, atX offset: CGFloat) -> Int? {
        guard !cells.isEmpty else { return nil }
        return max(0, cells.partitioningIndex { timeline.x(for: $0.start) > offset } - 1)
    }

    /// The cell with `id`, found by `start` in the sorted row. Cell ids are
    /// unique within a row (`EPGListing.id` is unique, gap ids encode their
    /// span); a row rebuilt since `start` was taken can have trimmed the
    /// cell, so a miss falls back to the scan.
    nonisolated static func cellIndex(cells: [EPGProgramCell], id: String, start: Date) -> Int? {
        let low = cells.partitioningIndex { $0.start >= start }
        if low < cells.count, cells[low].start == start, cells[low].id == id {
            return low
        }
        return cells.firstIndex { $0.id == id }
    }

    var body: some View {
        let today = EPGDayLabel.today(at: now)
        ZStack(alignment: .topLeading) {
            ForEach(realizedCells) { cell in
                cellView(cell, today: today)
                    .offset(x: timeline.x(for: cell.start))
            }
        }
        .frame(width: timeline.totalWidth, height: metrics.rowHeight, alignment: .topLeading)
    }

    static func canReplay(_ cell: EPGProgramCell, in row: EPGChannelRow, now: Date) -> Bool {
        // Snapshot-based: cell realization runs mid-scroll, where a SwiftData
        // model read could fault to SQLite on the main thread.
        !cell.isGap && cell.isPast(at: now) && row.isReplayable(start: cell.start, now: now)
    }

    /// The programme on air, restartable from the archive. Kept apart from
    /// `canReplay`, which marks a finished programme's tile and makes a tap
    /// replay it; a tap on the one on air still joins live.
    static func canWatchFromStart(_ cell: EPGProgramCell, in row: EPGChannelRow, now: Date) -> Bool {
        cell.isLive(at: now) && row.isReplayable(start: cell.start, now: now)
    }

    #if os(tvOS)
        private func cellView(_ cell: EPGProgramCell, today _: Range<Date>) -> some View {
            EPGProgramBlock(cell: cell, metrics: metrics, now: now, canReplay: Self.canReplay(cell, in: row, now: now))
        }
    #else
        @ViewBuilder
        private func cellView(_ cell: EPGProgramCell, today: Range<Date>) -> some View {
            let canReplay = Self.canReplay(cell, in: row, now: now)
            let button = Button {
                onPlay(cell)
            } label: {
                Color.clear.frame(width: cell.width, height: metrics.rowHeight)
            }
            .buttonStyle(EPGProgramButtonStyle(cell: cell, metrics: metrics, now: now, canReplay: canReplay))
            .contextMenu {
                menuItems(for: cell, canReplay: canReplay)
            } preview: {
                EPGProgramBlock(cell: cell.previewSized, metrics: metrics, now: now, isFocused: true, canReplay: canReplay, sticksToLeadingEdge: false)
            }

            if cell.isGap {
                // A channel with no EPG is a single full-width gap; it stays a
                // playable target so the channel can be started from the grid.
                button
                    .accessibilityLabel(Text(row.name))
                    .accessibilityHint(Text("No programme information"))
            } else {
                button
                    .accessibilityLabel(Text(cell.title))
                    .accessibilityHint(accessibilityHint(for: cell, today: today))
                    .accessibilityAction(named: Text("Show Details")) { onShowDetails(cell) }
            }
        }

        private static let hintTimeFormat = Date.FormatStyle.dateTime.hour().minute()

        private func accessibilityHint(for cell: EPGProgramCell, today: Range<Date>) -> Text {
            let time = Self.hintTimeFormat
            guard let day = EPGDayLabel.accessibilityDay(forProgrammeStarting: cell.start, today: today) else {
                return Text("\(cell.start, format: time) to \(cell.end, format: time) on \(row.name)")
            }
            return Text(
                "\(cell.start, format: time) to \(cell.end, format: time) on \(row.name), \(day, format: EPGDayLabel.accessibilityDayFormat)",
                comment: "VoiceOver hint for a Live TV guide programme that did not start today. Arguments: start, end, channel, and the programme's day (weekday, day, month)."
            )
        }

        /// Watch plays what a tap would — the replay of an archived programme,
        /// the channel live otherwise. A gap has no details to show.
        @ViewBuilder
        private func menuItems(for cell: EPGProgramCell, canReplay: Bool) -> some View {
            Button {
                onPlay(cell)
            } label: {
                if canReplay {
                    Label("Watch", systemImage: "play.fill")
                } else {
                    Label("Watch Live", systemImage: "play.fill")
                }
            }

            if Self.canWatchFromStart(cell, in: row, now: now) {
                Button {
                    onWatchFromStart(cell)
                } label: {
                    Label("Watch from Start", systemImage: "gobackward")
                }
            }

            EPGProgramRecordMenuItem(recording: EPGProgramRecording(stream: row.stream, cell: cell, now: now))

            if !cell.isGap {
                Button {
                    onShowDetails(cell)
                } label: {
                    Label("Show Details", systemImage: "info.circle")
                }
            }
        }
    #endif
}

#if !os(tvOS)
    private extension EPGProgramCell {
        /// The cell at a width that reads as a card in a context-menu preview:
        /// a short programme is widened to show its time, a long one is cut
        /// down from the hours it spans in the grid.
        var previewSized: EPGProgramCell {
            EPGProgramCell(
                id: id,
                title: title,
                detail: detail,
                start: start,
                end: end,
                listingID: listingID,
                isGap: isGap,
                width: min(max(width, 260), 360)
            )
        }
    }
#endif

nonisolated extension RandomAccessCollection {
    /// The first index whose element satisfies `belongsInSecondPartition`,
    /// or `endIndex`. The collection must already be partitioned by it.
    func partitioningIndex(where belongsInSecondPartition: (Element) -> Bool) -> Index {
        var low = startIndex
        var high = endIndex
        while low < high {
            let mid = index(low, offsetBy: distance(from: low, to: high) / 2)
            if belongsInSecondPartition(self[mid]) {
                high = mid
            } else {
                low = index(after: mid)
            }
        }
        return low
    }
}
