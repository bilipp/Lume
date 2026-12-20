import CoreGraphics
import Foundation
@testable import Lume
import Testing

struct EPGDayLabelSpanTests {
    private static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }

    private static func date(_ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute))!
    }

    /// 72 h back and 24 h ahead of `now`, floored like the live guide.
    private static func timeline(now: Date, pointsPerMinute: CGFloat = 6) -> EPGTimeline {
        EPGTimeline.live(now: now, pointsPerMinute: pointsPerMinute, hoursBehind: 72, hoursAhead: 24, calendar: calendar)
    }

    private static func expected(atOffset offset: CGFloat, in timeline: EPGTimeline, now: Date) -> EPGDayLabel {
        EPGDayLabel.label(for: EPGDayLabel.date(atOffset: offset, in: timeline), now: now, calendar: calendar)
    }

    /// Every sampled offset: the span's label is the plain label, and every
    /// other sampled offset the span holds reads that same label.
    private static func expectSpansMatchLabels(
        now: Date,
        pointsPerMinute: CGFloat = 6,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        let timeline = timeline(now: now, pointsPerMinute: pointsPerMinute)
        let step = timeline.pointsPerMinute * 7
        let offsets = Array(stride(from: -step * 3, through: timeline.totalWidth + step * 3, by: step))
        for offset in offsets {
            let span = EPGDayLabel.span(atOffset: offset, in: timeline, now: now, calendar: calendar)
            #expect(span.label == expected(atOffset: offset, in: timeline, now: now), "offset \(offset)", sourceLocation: sourceLocation)
            for other in offsets where span.holds(offset: other, timeline: timeline, now: now) {
                #expect(span.label == expected(atOffset: other, in: timeline, now: now), "offset \(other) in span of \(offset)", sourceLocation: sourceLocation)
            }
        }
    }

    @Test func `spans agree with the plain label on an ordinary day`() {
        Self.expectSpansMatchLabels(now: Self.date(12, 8, 14, 10))
    }

    @Test func `spans agree with the plain label across the autumn DST change`() {
        Self.expectSpansMatchLabels(now: Self.date(10, 26, 9, 40))
        Self.expectSpansMatchLabels(now: Self.date(10, 25, 23, 50), pointsPerMinute: 3.3)
    }

    @Test func `spans agree with the plain label across the spring DST change`() {
        Self.expectSpansMatchLabels(now: Self.date(3, 30, 1, 5))
        Self.expectSpansMatchLabels(now: Self.date(3, 29, 4, 0), pointsPerMinute: 11)
    }

    @Test func `a span covers its day minus the tolerance`() {
        let now = Self.date(12, 8, 14, 10)
        let timeline = Self.timeline(now: now)
        let span = EPGDayLabel.span(atOffset: timeline.x(for: Self.date(12, 7, 12)), in: timeline, now: now, calendar: Self.calendar)
        #expect(span.label == .yesterday(Self.date(12, 7, 0)))
        #expect(span.offsets.lowerBound == timeline.x(for: Self.date(12, 7, 0)) + EPGDayLabel.boundaryTolerance)
        #expect(span.offsets.upperBound == timeline.x(for: Self.date(12, 8, 0)) - EPGDayLabel.boundaryTolerance)
    }

    @Test func `the first and last days own every offset past the timeline`() {
        let now = Self.date(12, 8, 14, 10)
        let timeline = Self.timeline(now: now)
        let first = EPGDayLabel.span(atOffset: -1000, in: timeline, now: now, calendar: Self.calendar)
        #expect(first.label == .older(Self.date(12, 5, 0)))
        #expect(first.holds(offset: -1_000_000, timeline: timeline, now: now))
        let last = EPGDayLabel.span(atOffset: timeline.totalWidth + 1000, in: timeline, now: now, calendar: Self.calendar)
        #expect(last.label == .tomorrow(Self.date(12, 9, 0)))
        #expect(last.holds(offset: 1_000_000, timeline: timeline, now: now))
    }

    @Test func `a span stops holding once now reaches another day`() {
        let now = Self.date(12, 8, 23, 50)
        let timeline = Self.timeline(now: now)
        let span = EPGDayLabel.span(atOffset: timeline.x(for: now), in: timeline, now: now, calendar: Self.calendar)
        #expect(span.label == .today(Self.date(12, 8, 0)))
        #expect(span.holds(offset: timeline.x(for: now), timeline: timeline, now: Self.date(12, 8, 23, 59)))
        #expect(!span.holds(offset: timeline.x(for: now), timeline: timeline, now: Self.date(12, 9, 0, 0)))
    }

    @Test func `a span stops holding for another timeline`() {
        let now = Self.date(12, 8, 14, 10)
        let timeline = Self.timeline(now: now)
        let span = EPGDayLabel.span(atOffset: timeline.x(for: now), in: timeline, now: now, calendar: Self.calendar)
        #expect(!span.holds(offset: timeline.x(for: now), timeline: Self.timeline(now: now, pointsPerMinute: 7), now: now))
    }

    @Test func `a zero-scale timeline holds every offset`() {
        let now = Self.date(12, 8, 14, 10)
        let timeline = EPGTimeline(start: now, end: now.addingTimeInterval(3600), pointsPerMinute: 0)
        let span = EPGDayLabel.span(atOffset: 500, in: timeline, now: now, calendar: Self.calendar)
        #expect(span.label == .today(Self.date(12, 8, 0)))
        #expect(span.holds(offset: -5000, timeline: timeline, now: now))
    }

    @MainActor @Test func `the scroll sync reports the plain label at every offset`() {
        let now = Self.date(12, 8, 14, 10)
        let timeline = Self.timeline(now: now)
        let metrics = EPGMetrics.current
        let sync = EPGScrollSync()
        var offsets = Array(stride(from: CGFloat(0), through: timeline.totalWidth, by: 37))
        offsets += offsets.reversed()
        for offset in offsets {
            sync.setMirror(CGPoint(x: offset, y: 0), timeline: timeline, metrics: metrics, now: now)
            let readingX = offset + (metrics.nowLeadInMinutes + EPGScrollSync.parkingSlackMinutes) * timeline.pointsPerMinute
            #expect(sync.dayLabel == EPGDayLabel.label(for: EPGDayLabel.date(atOffset: readingX, in: timeline), now: now))
        }
    }
}
