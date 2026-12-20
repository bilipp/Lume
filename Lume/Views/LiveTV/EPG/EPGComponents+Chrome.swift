//
//  EPGComponents+Chrome.swift
//  Lume
//
//  The guide's chrome around the programme blocks: the channel cell, the time
//  ruler with its now pill, the date over the channel column, and (tvOS) the
//  hint under the guide.
//

import SwiftUI

// MARK: - Channel cell

/// How focus touches a channel's row.
enum EPGChannelCellHighlight {
    case none
    /// A programme in the row is focused.
    case row
    /// The channel itself — the hub — is focused or pressed.
    case hub
}

/// The channel column entry: logo tile, name and the catch-up glyph. The hub
/// is the same card as a focused programme; while one of the row's
/// programmes is focused the cell lifts to mark the row.
struct EPGChannelCell: View {
    let name: String
    let logoURL: URL?
    let catchupCapable: Bool
    let metrics: EPGMetrics
    var highlight = EPGChannelCellHighlight.none

    init(name: String, logoURL: URL?, catchupCapable: Bool, metrics: EPGMetrics, highlight: EPGChannelCellHighlight = .none) {
        self.name = name
        self.logoURL = logoURL
        self.catchupCapable = catchupCapable
        self.metrics = metrics
        self.highlight = highlight
    }

    init(row: EPGChannelRow, metrics: EPGMetrics, highlight: EPGChannelCellHighlight = .none) {
        self.init(name: row.name, logoURL: row.logoURL, catchupCapable: row.catchupCapable, metrics: metrics, highlight: highlight)
    }

    private var isHub: Bool {
        highlight == .hub
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: metrics.channelCornerRadius, style: .continuous)
        HStack(spacing: metrics.channelCellSpacing) {
            logo
            Text(name)
                .font(metrics.channelNameFont)
                .foregroundStyle(isHub ? EPGColors.cardText : .primary)
                .lineLimit(metrics.channelNameLineLimit)
                .frame(maxWidth: .infinity, alignment: .leading)
            if catchupCapable {
                CatchupBadge(days: nil)
                    .font(metrics.catchupGlyphFont)
                    .foregroundStyle(isHub ? EPGColors.cardText : LiveTVPalette.accent)
            }
        }
        .padding(.horizontal, metrics.channelCellPadding)
        .frame(width: metrics.channelColumnWidth, height: metrics.rowHeight, alignment: .leading)
        .background(fill, in: shape)
        .overlay {
            shape.strokeBorder(border, lineWidth: 1)
        }
    }

    private var fill: Color {
        switch highlight {
        case .hub: EPGColors.cardFill
        case .row: .primary.opacity(0.15)
        case .none: .primary.opacity(0.05)
        }
    }

    private var border: Color {
        switch highlight {
        case .hub: EPGColors.cardBorder
        case .row: .primary.opacity(0.24)
        case .none: .primary.opacity(0.08)
        }
    }

    /// A dark tile in every state, so a white logo stays visible on the
    /// hub's white card.
    private var logo: some View {
        let side = metrics.logoSide
        return EPGLogoTile(url: logoURL, side: side, cornerRadius: side * 0.26, padding: side * 0.11, glyphSize: side * 0.39)
    }
}

#if !os(tvOS)
    /// Draws a channel button as its cell: the hub card while pressed or under
    /// keyboard focus.
    struct EPGChannelButtonStyle: ButtonStyle {
        let row: EPGChannelRow
        let metrics: EPGMetrics

        func makeBody(configuration: Configuration) -> some View {
            StyleBody(row: row, metrics: metrics, isPressed: configuration.isPressed)
        }

        private struct StyleBody: View {
            let row: EPGChannelRow
            let metrics: EPGMetrics
            let isPressed: Bool
            @Environment(\.isFocused) private var isFocused

            var body: some View {
                let highlighted = isFocused || isPressed
                EPGChannelCell(row: row, metrics: metrics, highlight: highlighted ? .hub : .none)
                    .contentShape(Rectangle())
                    .animation(.easeOut(duration: 0.15), value: highlighted)
            }
        }
    }
#endif

/// A dark logo tile, so a white logo stays visible. Never an `EmptyView`
/// in any phase: the image loads from a `.task` on its content.
struct EPGLogoTile: View {
    let url: URL?
    let side: CGFloat
    let cornerRadius: CGFloat
    let padding: CGFloat
    let glyphSize: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        CachedAsyncImage(url: url, maxPixelSize: LiveTVLogo.pixelSize) { phase in
            switch phase {
            case let .success(image):
                image.resizable().scaledToFit().padding(padding)
            case .failure:
                Image(systemName: "antenna.radiowaves.left.and.right")
                    .font(.system(size: glyphSize))
                    .foregroundStyle(.white.opacity(0.6))
            default:
                Color.clear
            }
        }
        .frame(width: side, height: side)
        .background(Color(white: 0.16), in: shape)
        .clipShape(shape)
    }
}

// MARK: - Time ruler

/// The time ruler, shifted to mirror the grid's horizontal position.
struct EPGRulerStrip: View {
    let timeline: EPGTimeline
    let metrics: EPGMetrics
    let sync: EPGScrollSync

    var body: some View {
        EPGTimeRuler(timeline: timeline, metrics: metrics, sync: sync)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: metrics.headerHeight)
            .clipped()
    }
}

/// The time axis: a label every half hour; a new day adds its short date
/// so a 24-hour window stays unambiguous. Only the labels near the visible
/// window, each placed relative to the mirror: offsetting a ruler as wide as
/// the whole day (tens of thousands of points) — or a container holding
/// labels that far out — left tvOS's animated moves uncommitted, so it
/// trailed the grid.
struct EPGTimeRuler: View {
    let timeline: EPGTimeline
    let metrics: EPGMetrics
    /// Observed for `mirror` (moves) and `window` (block crossings).
    let sync: EPGScrollSync

    var body: some View {
        let mirrorX = sync.mirror.x
        let ticks = timeline.halfHourTicks(from: sync.window.start - metrics.pointsPerMinute * 30, to: sync.window.end)
        // Moves with the now line, which ticks every minute; the labels the
        // pill would cover step aside with it.
        TimelineView(.everyMinute) { context in
            ZStack(alignment: .leading) {
                ForEach(ticks, id: \.self) { tick in
                    label(tick)
                        .opacity(EPGTimeline.tickIsCoveredByNowPill(tick, now: context.date) || isCoveredByDayLabel(tick) ? 0 : 1)
                        .accessibilityHidden(isCoveredByDayLabel(tick))
                        .offset(x: timeline.x(for: tick) - mirrorX)
                }
                EPGNowPill(date: context.date, metrics: metrics)
                    .offset(x: timeline.x(for: context.date) - mirrorX)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }

    /// Half an hour of track narrower than this can't hold midnight's time
    /// and day side by side.
    private static let dayLabelWidth: CGFloat = 150

    /// The 00:30 tick, where midnight's day label runs into it.
    private func isCoveredByDayLabel(_ date: Date) -> Bool {
        guard metrics.pointsPerMinute * 30 < Self.dayLabelWidth else { return false }
        let calendar = Calendar.current
        return calendar.component(.hour, from: date) == 0 && calendar.component(.minute, from: date) == 30
    }

    private func label(_ date: Date) -> some View {
        let calendar = Calendar.current
        let isMidnight = calendar.component(.hour, from: date) == 0 && calendar.component(.minute, from: date) == 0
        return HStack(spacing: 8) {
            Text(date, format: .dateTime.hour().minute())
            if isMidnight {
                Text(date, format: EPGDayLabel.shortDayFormat)
                    .foregroundStyle(.primary.opacity(0.45))
            }
        }
        .font(metrics.rulerFont)
        .foregroundStyle(.primary.opacity(0.62))
        .lineLimit(1)
    }
}

/// The current time in the accent, centred over the now line.
struct EPGNowPill: View {
    let date: Date
    let metrics: EPGMetrics

    var body: some View {
        Text(date, format: .dateTime.hour().minute())
            .font(metrics.nowPillFont)
            .foregroundStyle(EPGColors.onAccent)
            .padding(.horizontal, metrics.headerHeight * 0.28)
            .padding(.vertical, metrics.headerHeight * 0.11)
            .background(Capsule().fill(LiveTVPalette.accent))
            .fixedSize()
            .frame(height: metrics.headerHeight)
            // Zero-width and centred on its point: an alignment guide
            // would widen the ruler's stack leftwards by half the pill
            // and push every label off its tick.
            .frame(width: 0)
    }
}

/// The day scrolled into view over the channel column: "Today · Fri 2 Oct",
/// "Tomorrow · Sat 3 Oct", "Yesterday · Thu 1 Oct", or just the date further
/// away.
struct EPGRulerCorner: View {
    let metrics: EPGMetrics
    let sync: EPGScrollSync

    var body: some View {
        ViewThatFits(in: .horizontal) {
            label(dayFormat: EPGDayLabel.shortDayFormat)
            label(dayFormat: Self.dateOnlyFormat)
        }
        .font(metrics.cornerFont)
        .foregroundStyle(.primary.opacity(0.7))
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .padding(.leading, metrics.channelCellPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    /// Drops the weekday where the full label doesn't fit, as in the compact
    /// iPhone channel column in longer locales.
    private static let dateOnlyFormat = Date.FormatStyle.dateTime.day().month(.abbreviated)

    private func label(dayFormat: Date.FormatStyle) -> Text {
        let dayLabel = sync.dayLabel
        let day = dayLabel.day
        return switch dayLabel {
        case .today: Text("Today · \(day, format: dayFormat)")
        case .tomorrow: Text("Tomorrow · \(day, format: dayFormat)")
        case .yesterday: Text("Yesterday · \(day, format: dayFormat)")
        case .older, .later: Text(day, format: dayFormat)
        }
    }
}

// MARK: - Hint

#if os(tvOS)
    /// What the channel hub's long press offers, which nothing on screen
    /// would otherwise reveal. Never focusable.
    struct EPGGuideHint: View {
        let playlistIDs: [UUID]
        @Environment(\.recordChannel) private var recordChannel

        /// The long press offers Record where the paired server records one of
        /// the guide's playlists, behind the crown if Lume Pro has lapsed, so
        /// Pro doesn't change the hint.
        private var offersRecording: Bool {
            guard let recordChannel else { return false }
            return playlistIDs.contains { recordChannel.offersRecording(inPlaylist: $0) }
        }

        var body: some View {
            HStack(spacing: 8) {
                Image(systemName: "smallcircle.filled.circle")
                    .font(.system(size: 16))
                    .accessibilityHidden(true)
                if offersRecording {
                    Text("Hold a channel to add it to Favorites or Multi-View, or to record it")
                } else {
                    Text("Hold a channel to add it to Favorites or Multi-View")
                }
            }
            .font(.system(size: 17))
            .foregroundStyle(.white.opacity(0.5))
            .lineLimit(1)
            .padding(.leading, 16)
            .padding(.top, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
#endif
