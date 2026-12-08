import CoreGraphics
import Foundation
@testable import Lume
import Testing

struct EPGDayLabelTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }

    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0, _ second: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute, second: second))!
    }

    private var now: Date {
        date(8, 14)
    }

    @Test func `a time earlier today is today`() {
        #expect(EPGDayLabel.label(for: date(8, 0), now: now, calendar: calendar) == .today(date(8, 0)))
        #expect(EPGDayLabel.label(for: date(8, 13), now: now, calendar: calendar) == .today(date(8, 0)))
    }

    @Test func `a time later today stays today`() {
        #expect(EPGDayLabel.label(for: date(8, 23, 59), now: now, calendar: calendar) == .today(date(8, 0)))
    }

    @Test func `the next calendar day is tomorrow`() {
        #expect(EPGDayLabel.label(for: date(9, 0), now: now, calendar: calendar) == .tomorrow(date(9, 0)))
        #expect(EPGDayLabel.label(for: date(9, 10), now: now, calendar: calendar) == .tomorrow(date(9, 0)))
    }

    @Test func `days after tomorrow carry their start of day`() {
        #expect(EPGDayLabel.label(for: date(10, 3), now: now, calendar: calendar) == .later(date(10, 0)))
        #expect(EPGDayLabel.label(for: date(11, 18), now: now, calendar: calendar) == .later(date(11, 0)))
    }

    @Test func `midnight into tomorrow is the boundary`() {
        #expect(EPGDayLabel.label(for: date(8, 23, 59, 59), now: now, calendar: calendar) == .today(date(8, 0)))
        #expect(EPGDayLabel.label(for: date(9, 0), now: now, calendar: calendar) == .tomorrow(date(9, 0)))
        #expect(EPGDayLabel.label(for: date(9, 23, 59, 59), now: now, calendar: calendar) == .tomorrow(date(9, 0)))
        #expect(EPGDayLabel.label(for: date(10, 0), now: now, calendar: calendar) == .later(date(10, 0)))
    }

    @Test func `tomorrow follows a DST-shortened day`() throws {
        let springNow = try #require(calendar.date(from: DateComponents(year: 2026, month: 3, day: 28, hour: 22)))
        let sunday = try #require(calendar.date(from: DateComponents(year: 2026, month: 3, day: 29, hour: 23, minute: 30)))
        let monday = try #require(calendar.date(from: DateComponents(year: 2026, month: 3, day: 30)))
        #expect(EPGDayLabel.label(for: sunday, now: springNow, calendar: calendar) == .tomorrow(calendar.startOfDay(for: sunday)))
        #expect(EPGDayLabel.label(for: monday, now: springNow, calendar: calendar) == .later(monday))
    }

    @Test func `the previous calendar day is yesterday`() {
        #expect(EPGDayLabel.label(for: date(7, 0), now: now, calendar: calendar) == .yesterday(date(7, 0)))
        #expect(EPGDayLabel.label(for: date(7, 20), now: now, calendar: calendar) == .yesterday(date(7, 0)))
    }

    @Test func `earlier days carry their start of day`() {
        #expect(EPGDayLabel.label(for: date(6, 18), now: now, calendar: calendar) == .older(date(6, 0)))
        #expect(EPGDayLabel.label(for: date(5, 3), now: now, calendar: calendar) == .older(date(5, 0)))
    }

    @Test func `midnight is the boundary`() {
        #expect(EPGDayLabel.label(for: date(7, 23, 59, 59), now: now, calendar: calendar) == .yesterday(date(7, 0)))
        #expect(EPGDayLabel.label(for: date(8, 0), now: now, calendar: calendar) == .today(date(8, 0)))
        #expect(EPGDayLabel.label(for: date(6, 23, 59), now: now, calendar: calendar) == .older(date(6, 0)))
        #expect(EPGDayLabel.label(for: date(7, 0), now: now, calendar: calendar) == .yesterday(date(7, 0)))
    }

    @Test func `just after midnight the previous evening is yesterday`() {
        let earlyNow = date(8, 0, 1)
        #expect(EPGDayLabel.label(for: date(7, 23, 59), now: earlyNow, calendar: calendar) == .yesterday(date(7, 0)))
        #expect(EPGDayLabel.label(for: date(8, 0), now: earlyNow, calendar: calendar) == .today(date(8, 0)))
    }

    @Test func `offsets map to wall-clock time`() {
        let start = date(5, 14)
        let timeline = EPGTimeline(start: start, end: start.addingTimeInterval(96 * 3600), pointsPerMinute: 10)
        #expect(EPGDayLabel.date(atOffset: 0, in: timeline) == start)
        #expect(EPGDayLabel.date(atOffset: 300, in: timeline) == start.addingTimeInterval(30 * 60))
        #expect(EPGDayLabel.date(atOffset: 10 * 60 * 10, in: timeline) == date(6, 0))
    }

    @Test func `offset mapping round-trips the timeline`() {
        let start = date(5, 14)
        let timeline = EPGTimeline(start: start, end: start.addingTimeInterval(96 * 3600), pointsPerMinute: 4)
        let target = date(7, 21, 30)
        #expect(EPGDayLabel.date(atOffset: timeline.x(for: target), in: timeline) == target)
    }

    @Test func `offsets outside the window clamp`() {
        let start = date(5, 14)
        let timeline = EPGTimeline(start: start, end: start.addingTimeInterval(3600), pointsPerMinute: 10)
        #expect(EPGDayLabel.date(atOffset: -200, in: timeline) == start)
        #expect(EPGDayLabel.date(atOffset: 99999, in: timeline) == timeline.end)
    }

    @Test func `a 72 hour window labels each day it reaches`() {
        let timeline = EPGTimeline.live(now: now, pointsPerMinute: 10, hoursBehind: 72, calendar: calendar)
        let labelAtStart = EPGDayLabel.label(
            for: EPGDayLabel.date(atOffset: 0, in: timeline), now: now, calendar: calendar
        )
        #expect(labelAtStart == .older(date(5, 0)))
        let labelAtNow = EPGDayLabel.label(
            for: EPGDayLabel.date(atOffset: timeline.x(for: now), in: timeline), now: now, calendar: calendar
        )
        #expect(labelAtNow == .today(date(8, 0)))
    }

    @Test func `today's programmes name no day for VoiceOver`() {
        #expect(EPGDayLabel.accessibilityDay(forProgrammeStarting: date(8, 0), now: now, calendar: calendar) == nil)
        #expect(EPGDayLabel.accessibilityDay(forProgrammeStarting: date(8, 13), now: now, calendar: calendar) == nil)
        #expect(EPGDayLabel.accessibilityDay(forProgrammeStarting: date(8, 23, 59), now: now, calendar: calendar) == nil)
    }

    @Test func `later programmes name the day they start`() {
        #expect(EPGDayLabel.accessibilityDay(forProgrammeStarting: date(9, 0), now: now, calendar: calendar) == date(9, 0))
        #expect(EPGDayLabel.accessibilityDay(forProgrammeStarting: date(9, 10), now: now, calendar: calendar) == date(9, 0))
        #expect(EPGDayLabel.accessibilityDay(forProgrammeStarting: date(10, 2), now: now, calendar: calendar) == date(10, 0))
    }

    @Test func `earlier programmes name the day they started`() {
        #expect(EPGDayLabel.accessibilityDay(forProgrammeStarting: date(7, 23, 30), now: now, calendar: calendar) == date(7, 0))
        #expect(EPGDayLabel.accessibilityDay(forProgrammeStarting: date(5, 3), now: now, calendar: calendar) == date(5, 0))
    }
}
