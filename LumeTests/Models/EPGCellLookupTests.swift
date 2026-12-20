import CoreGraphics
import Foundation
@testable import Lume
import Testing

struct EPGCellLookupTests {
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

    /// The linear lookup `cellIndex(cells:timeline:atX:)` replaced.
    private static func referenceIndex(_ cells: [EPGProgramCell], atX offset: CGFloat) -> Int? {
        cells.lastIndex { timeline.x(for: $0.start) <= offset } ?? (cells.isEmpty ? nil : 0)
    }

    private static func offsets(for cells: [EPGProgramCell]) -> [CGFloat] {
        var offsets: [CGFloat] = [-500, -1, 0, timeline.totalWidth, timeline.totalWidth + 1, timeline.totalWidth + 5000]
        for cell in cells {
            let origin = timeline.x(for: cell.start)
            offsets += [origin - 0.5, origin, origin + 0.5, origin + cell.width - 0.5, origin + cell.width]
        }
        return offsets
    }

    private static func expectLookupsMatchReference(
        _ cells: [EPGProgramCell],
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        for offset in offsets(for: cells) {
            #expect(
                EPGProgramStrip.cellIndex(cells: cells, timeline: timeline, atX: offset) == referenceIndex(cells, atX: offset),
                "x \(offset)",
                sourceLocation: sourceLocation
            )
        }
        for cell in cells {
            #expect(
                EPGProgramStrip.cellIndex(cells: cells, id: cell.id, start: cell.start) == cells.firstIndex { $0.id == cell.id },
                "id \(cell.id)",
                sourceLocation: sourceLocation
            )
        }
    }

    private static func randomCells(seed: UInt64) -> [EPGProgramCell] {
        var generator = SeededGenerator(seed: seed)
        var listings: [EPGWindowListing] = []
        var minute = Double(Int.random(in: -60 ... 120, using: &generator))
        var index = 0
        while minute < 96 * 60 + 60 {
            let length = Double(Int.random(in: 1 ... 240, using: &generator))
            if Int.random(in: 0 ..< 4, using: &generator) != 0 {
                listings.append(listing("r\(index)", startMinutes: minute, endMinutes: minute + length))
                index += 1
            }
            minute += length + Double(Int.random(in: -10 ... 20, using: &generator))
        }
        return EPGGridBuilder.cells(for: listings, timeline: timeline)
    }

    @Test func `no cells find nothing`() {
        #expect(EPGProgramStrip.cellIndex(cells: [], timeline: Self.timeline, atX: 100) == nil)
        #expect(EPGProgramStrip.cellIndex(cells: [], id: "a", start: Self.windowStart) == nil)
    }

    @Test func `an empty row finds its single gap cell everywhere`() {
        let cells = EPGGridBuilder.cells(for: [], timeline: Self.timeline)
        #expect(cells.count == 1)
        Self.expectLookupsMatchReference(cells)
    }

    @Test func `fixed row with gaps and long programmes matches the linear lookup`() {
        let cells = EPGGridBuilder.cells(for: [
            Self.listing("a", startMinutes: 30, endMinutes: 60),
            Self.listing("b", startMinutes: 90, endMinutes: 600),
            Self.listing("c", startMinutes: 600, endMinutes: 630),
            Self.listing("d", startMinutes: 700, endMinutes: 3000),
            Self.listing("e", startMinutes: 3000, endMinutes: 3030),
            Self.listing("f", startMinutes: 5700, endMinutes: 5800)
        ], timeline: Self.timeline)
        Self.expectLookupsMatchReference(cells)
    }

    @Test func `an x before the first cell lands on the first cell`() {
        let cells = EPGGridBuilder.cells(for: [Self.listing("a", startMinutes: 0, endMinutes: 30)], timeline: Self.timeline)
        #expect(EPGProgramStrip.cellIndex(cells: cells, timeline: Self.timeline, atX: -100) == 0)
    }

    @Test func `an x on a boundary lands on the cell starting there`() {
        let cells = EPGGridBuilder.cells(for: [
            Self.listing("a", startMinutes: 0, endMinutes: 30),
            Self.listing("b", startMinutes: 30, endMinutes: 60)
        ], timeline: Self.timeline)
        #expect(EPGProgramStrip.cellIndex(cells: cells, timeline: Self.timeline, atX: 30 * 6) == 1)
        #expect(EPGProgramStrip.cellIndex(cells: cells, timeline: Self.timeline, atX: Self.timeline.totalWidth + 1) == cells.count - 1)
    }

    @Test func `an id whose start moved falls back to the scan`() {
        let cells = EPGGridBuilder.cells(for: [
            Self.listing("a", startMinutes: 0, endMinutes: 30),
            Self.listing("b", startMinutes: 30, endMinutes: 60)
        ], timeline: Self.timeline)
        #expect(EPGProgramStrip.cellIndex(cells: cells, id: "b", start: Self.windowStart.addingTimeInterval(-600)) == 1)
        #expect(EPGProgramStrip.cellIndex(cells: cells, id: "missing", start: cells[1].start) == nil)
    }

    @Test(arguments: [1, 7, 42, 1337, 9001])
    func `seeded random rows match the linear lookup`(seed: UInt64) {
        let cells = Self.randomCells(seed: seed)
        Self.expectLookupsMatchReference(cells)

        var generator = SeededGenerator(seed: seed &+ 1)
        for _ in 0 ..< 300 {
            let offset = CGFloat.random(in: -200 ... Self.timeline.totalWidth + 500, using: &generator)
            #expect(EPGProgramStrip.cellIndex(cells: cells, timeline: Self.timeline, atX: offset) == Self.referenceIndex(cells, atX: offset))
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
