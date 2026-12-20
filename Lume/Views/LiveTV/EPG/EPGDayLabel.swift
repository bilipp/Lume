//
//  EPGDayLabel.swift
//  Lume
//
//  Which day the guide's ruler corner names for the part of the timeline
//  that is scrolled into view.
//

import CoreGraphics
import Foundation

/// `nonisolated`: pure value maths, callable from scroll-geometry closures.
/// Every case carries the start of the visible day.
nonisolated enum EPGDayLabel: Equatable {
    case today(Date)
    case tomorrow(Date)
    /// Anything after tomorrow.
    case later(Date)
    case yesterday(Date)
    /// Anything before yesterday.
    case older(Date)

    var day: Date {
        switch self {
        case let .today(day), let .tomorrow(day), let .later(day), let .yesterday(day), let .older(day): day
        }
    }

    /// Day boundaries are the calendar's start of day, so the label follows
    /// the viewer's time zone and DST-shortened days.
    static func label(for visible: Date, now: Date, calendar: Calendar = .current) -> EPGDayLabel {
        let visibleDay = calendar.startOfDay(for: visible)
        let today = calendar.startOfDay(for: now)
        let days = calendar.dateComponents([.day], from: today, to: visibleDay).day ?? 0
        switch days {
        case ..<(-1): return .older(visibleDay)
        case -1: return .yesterday(visibleDay)
        case 0: return .today(visibleDay)
        case 1: return .tomorrow(visibleDay)
        default: return .later(visibleDay)
        }
    }

    /// The day a VoiceOver description names for a programme starting at
    /// `start`: nil today only, so today's descriptions stay as they were.
    static func accessibilityDay(forProgrammeStarting start: Date, now: Date, calendar: Calendar = .current) -> Date? {
        accessibilityDay(forProgrammeStarting: start, today: today(at: now, calendar: calendar), calendar: calendar)
    }

    /// `today` from `today(at:)`, so a caller describing many programmes
    /// works out the day once.
    static func accessibilityDay(forProgrammeStarting start: Date, today: Range<Date>, calendar: Calendar = .current) -> Date? {
        today.contains(start) ? nil : calendar.startOfDay(for: start)
    }

    /// The calendar day containing `now`.
    static func today(at now: Date, calendar: Calendar = .current) -> Range<Date> {
        let todayStart = calendar.startOfDay(for: now)
        return todayStart ..< max(todayStart, calendar.date(byAdding: .day, value: 1, to: todayStart) ?? todayStart)
    }

    static let shortDayFormat = Date.FormatStyle.dateTime.weekday(.abbreviated).day().month(.abbreviated)

    static let accessibilityDayFormat = Date.FormatStyle.dateTime.weekday(.wide).day().month(.wide)

    /// A label together with the offsets and the `now` it stays valid for,
    /// so a per-frame caller can skip the calendar work inside one day.
    struct Span: Equatable {
        let label: EPGDayLabel
        let timeline: EPGTimeline
        /// Inset from the exact day boundaries by `boundaryTolerance`, so an
        /// offset rounding either way at midnight is always recomputed.
        let offsets: Range<CGFloat>
        let today: Range<Date>

        func holds(offset: CGFloat, timeline: EPGTimeline, now: Date) -> Bool {
            offsets.contains(offset) && today.contains(now) && self.timeline == timeline
        }
    }

    static let boundaryTolerance: CGFloat = 0.01

    /// `label(for: date(atOffset: offset, in: timeline), now:)` plus every
    /// offset that reads the same day. Offsets clamp to the timeline, so a
    /// day reaching past either end owns everything beyond it.
    static func span(atOffset offset: CGFloat, in timeline: EPGTimeline, now: Date, calendar: Calendar = .current) -> Span {
        let visible = date(atOffset: offset, in: timeline)
        let label = label(for: visible, now: now, calendar: calendar)
        let today = today(at: now, calendar: calendar)
        guard timeline.pointsPerMinute > 0 else {
            return Span(label: label, timeline: timeline, offsets: -CGFloat.infinity ..< .infinity, today: today)
        }
        func unclampedX(_ date: Date) -> CGFloat {
            CGFloat(date.timeIntervalSince(timeline.start) / 60) * timeline.pointsPerMinute
        }
        let dayStart = calendar.startOfDay(for: visible)
        let lower = dayStart <= timeline.start ? -CGFloat.infinity : unclampedX(dayStart) + boundaryTolerance
        let upper: CGFloat = if let nextDay = calendar.date(byAdding: .day, value: 1, to: dayStart) {
            nextDay > timeline.end ? .infinity : unclampedX(nextDay) - boundaryTolerance
        } else {
            lower
        }
        return Span(label: label, timeline: timeline, offsets: lower ..< max(lower, upper), today: today)
    }

    /// The wall-clock time at horizontal scroll offset `offset`, clamped to the window.
    static func date(atOffset offset: CGFloat, in timeline: EPGTimeline) -> Date {
        guard timeline.pointsPerMinute > 0 else { return timeline.start }
        let clamped = min(max(offset, 0), timeline.totalWidth)
        return timeline.start.addingTimeInterval(Double(clamped / timeline.pointsPerMinute) * 60)
    }
}
