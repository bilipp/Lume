import CoreGraphics
import Foundation
@testable import Lume
import Testing

struct EPGRealizedRangeTests {
    private static let windowStart = Date(timeIntervalSince1970: 1_700_000_000)

    /// 72 h of history plus 24 h ahead, the widest guide window.
    private static let timeline = EPGTimeline(
        start: windowStart,
        end: windowStart.addingTimeInterval(96 * 3600),
        pointsPerMinute: 6
    )

    private static func listing(_ id: String, startMinutes: Double, endMinutes: Double) -> EPGWindowListing {
        EPGWindowListing(
            id: id,
            title: id,
            detail: "",
            start: windowStart.addingTimeInterval(startMinutes * 60),
            end: windowStart.addingTimeInterval(endMinutes * 60)
        )
    }

    /// The linear scan `realizedRange` replaced, kept as the reference.
    private static func referenceIDs(_ cells: [EPGProgramCell], window: EPGRealizeWindow) -> [String] {
        var result: [EPGProgramCell] = []
        var leading: EPGProgramCell?
        for cell in cells {
            let start = timeline.x(for: cell.start)
            let end = start + cell.width
            if start < window.end, end > window.start {
                result.append(cell)
            } else if end <= window.start {
                leading = cell
            } else {
                result.append(cell)
                break
            }
        }
        if let leading {
            result.insert(leading, at: 0)
        }
        return result.map(\.id)
    }

    private static func realizedIDs(_ cells: [EPGProgramCell], window: EPGRealizeWindow) -> [String] {
        cells[EPGProgramStrip.realizedRange(cells: cells, timeline: timeline, window: window)].map(\.id)
    }

    private static func windows(for cells: [EPGProgramCell]) -> [EPGRealizeWindow] {
        let total = timeline.totalWidth
        var windows = [
            EPGRealizeWindow(start: 0, end: 0),
            EPGRealizeWindow(start: 0, end: 1200),
            EPGRealizeWindow(start: total - 1200, end: total),
            EPGRealizeWindow(start: total, end: total),
            EPGRealizeWindow(start: total + 100, end: total + 2000),
            EPGRealizeWindow(start: 0, end: total + 2000),
            EPGRealizeWindow(start: 3000, end: 3000)
        ]
        for cell in cells.prefix(40) {
            let origin = timeline.x(for: cell.start)
            let end = origin + cell.width
            windows.append(EPGRealizeWindow(start: origin, end: origin))
            windows.append(EPGRealizeWindow(start: end, end: end + 900))
            windows.append(EPGRealizeWindow(start: max(0, origin - 450), end: origin))
            windows.append(EPGRealizeWindow(start: origin + 1, end: end - 1))
        }
        for offset in stride(from: CGFloat(0), through: total + 1800, by: 1700) {
            windows.append(EPGRealizeWindow.around(offset: offset, viewport: 1100, blockLength: 900))
        }
        return windows
    }

    private static func expectMatchesReference(
        _ cells: [EPGProgramCell],
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        for window in windows(for: cells) {
            #expect(
                realizedIDs(cells, window: window) == referenceIDs(cells, window: window),
                "window \(window.start)..<\(window.end)",
                sourceLocation: sourceLocation
            )
        }
    }

    @Test func `empty row realizes its single gap cell`() {
        let cells = EPGGridBuilder.cells(for: [], timeline: Self.timeline)
        #expect(cells.count == 1)
        Self.expectMatchesReference(cells)
    }

    @Test func `no cells realize nothing`() {
        let range = EPGProgramStrip.realizedRange(
            cells: [],
            timeline: Self.timeline,
            window: EPGRealizeWindow(start: 0, end: 1200)
        )
        #expect(range.isEmpty)
    }

    @Test func `gaps and long programmes crossing the window match the linear scan`() {
        let cells = EPGGridBuilder.cells(for: [
            Self.listing("a", startMinutes: 30, endMinutes: 60),
            Self.listing("b", startMinutes: 90, endMinutes: 600),
            Self.listing("c", startMinutes: 600, endMinutes: 630),
            Self.listing("d", startMinutes: 700, endMinutes: 3000),
            Self.listing("e", startMinutes: 3000, endMinutes: 3030),
            Self.listing("f", startMinutes: 5700, endMinutes: 5800)
        ], timeline: Self.timeline)
        Self.expectMatchesReference(cells)
    }

    @Test func `back-to-back half-hour programmes match the linear scan`() {
        let listings = (0 ..< 192).map {
            Self.listing("p\($0)", startMinutes: Double($0) * 30, endMinutes: Double($0 + 1) * 30)
        }
        Self.expectMatchesReference(EPGGridBuilder.cells(for: listings, timeline: Self.timeline))
    }

    @Test func `programmes overrunning the timeline edges match the linear scan`() {
        let cells = EPGGridBuilder.cells(for: [
            Self.listing("before", startMinutes: -120, endMinutes: 45),
            Self.listing("after", startMinutes: 5730, endMinutes: 6000)
        ], timeline: Self.timeline)
        Self.expectMatchesReference(cells)
    }

    @Test(arguments: [1, 7, 42, 1337, 9001])
    func `seeded random rows match the linear scan`(seed: UInt64) {
        var generator = SeededGenerator(seed: seed)
        var listings: [EPGWindowListing] = []
        var minute = Double(Int.random(in: -60 ... 120, using: &generator))
        var index = 0
        while minute < 96 * 60 + 60 {
            let length = Double(Int.random(in: 1 ... 240, using: &generator))
            if Int.random(in: 0 ..< 4, using: &generator) != 0 {
                listings.append(Self.listing("r\(index)", startMinutes: minute, endMinutes: minute + length))
                index += 1
            }
            minute += length + Double(Int.random(in: -10 ... 20, using: &generator))
        }
        let cells = EPGGridBuilder.cells(for: listings, timeline: Self.timeline)
        Self.expectMatchesReference(cells)

        for _ in 0 ..< 200 {
            let start = CGFloat.random(in: 0 ... Self.timeline.totalWidth + 500, using: &generator)
            let length = CGFloat.random(in: 0 ... 4000, using: &generator)
            let window = EPGRealizeWindow(start: start, end: start + length)
            #expect(Self.realizedIDs(cells, window: window) == Self.referenceIDs(cells, window: window))
        }
    }
}

/// SplitMix64, so the random rows are the same on every run.
private struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixed = state
        mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
        return mixed ^ (mixed >> 31)
    }
}
