//
//  SubtitleToolsTests.swift
//  LumeTests
//

import Foundation
import Testing
@testable import Lume

struct SubtitleToolsTests {
    @Test func parsesAndShiftsSRTCuesWithoutDrifting() throws {
        let srt = """
        1
        00:00:01,000 --> 00:00:03,500
        <i>Hello</i> world!

        2
        00:00:05,250 --> 00:00:07,000
        Second line
        """
        let doc = try #require(SubtitleDocument.parse(srt, url: URL(fileURLWithPath: "sample.srt")))
        #expect(doc.cues.count == 2)
        #expect(doc.cues[0].plainText == "Hello world!")
        #expect(abs(doc.cues[0].startTime - 1.0) < 0.001)
        #expect(abs(doc.cues[1].startTime - 5.25) < 0.001)

        let shifted = doc.shifted(by: -2.0)
        #expect(shifted.cues[0].startTime == 0.0)
        #expect(abs(shifted.cues[0].endTime - 1.5) < 0.001)
        #expect(abs(shifted.cues[1].startTime - 3.25) < 0.001)

        let serialized = shifted.serialize()
        let reparsed = try #require(SubtitleDocument.parse(serialized, url: URL(fileURLWithPath: "sample.srt")))
        #expect(reparsed.cues.count == 2)
        #expect(abs(reparsed.cues[1].startTime - 3.25) < 0.001)
    }

    @Test func parsesWebVTTPreservingHeaderAndCues() throws {
        let vtt = """
        WEBVTT

        00:00:02.000 --> 00:00:04.500 align:center
        Welcome to Lume
        """
        let doc = try #require(SubtitleDocument.parse(vtt, url: URL(fileURLWithPath: "sample.vtt")))
        #expect(doc.format == .vtt)
        #expect(doc.cues.count == 1)
        #expect(doc.cues[0].plainText == "Welcome to Lume")
        #expect(doc.serialize().hasPrefix("WEBVTT"))
    }
}
