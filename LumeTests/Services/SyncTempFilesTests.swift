//
//  SyncTempFilesTests.swift
//  LumeTests
//

import Foundation
@testable import Lume
import Testing

struct SyncTempFilesTests {
    private func makeRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("sync-temp-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    @Test func `leftover sync files are removed and everything else stays`() async throws {
        let manager = FileManager.default
        let root = try makeRoot()
        defer { try? manager.removeItem(at: root) }

        let leftovers = [
            SyncTempFiles.makeURL(suffix: ".m3u", in: root).lastPathComponent,
            "\(UUID().uuidString).m3u",
            "\(UUID().uuidString).xmltv",
            "\(UUID().uuidString).xml",
            "CFNetworkDownload_a1B2c3.tmp"
        ]
        let kept = ["download.m3u", "notes.xml", "\(UUID().uuidString).srt", "aether-sidecar-1"]
        for name in leftovers + kept {
            try Data(count: 8).write(to: root.appendingPathComponent(name))
        }
        // A directory is never a sync download, whatever it is called.
        let directory = "\(SyncTempFiles.prefix)folder"
        try manager.createDirectory(at: root.appendingPathComponent(directory), withIntermediateDirectories: false)

        let removed = await SyncTempFiles.removeAbandoned(in: root, olderThan: Date().addingTimeInterval(60))

        #expect(removed == leftovers.count)
        #expect(try Set(manager.contentsOfDirectory(atPath: root.path)) == Set(kept + [directory]))
    }

    @Test func `a file this process wrote is left alone`() async throws {
        let manager = FileManager.default
        let root = try makeRoot()
        defer { try? manager.removeItem(at: root) }
        let inFlight = SyncTempFiles.makeURL(suffix: ".m3u", in: root)
        try Data(count: 8).write(to: inFlight)

        // The default cutoff is the process start, which precedes the write.
        #expect(await SyncTempFiles.removeAbandoned(in: root) == 0)
        #expect(manager.fileExists(atPath: inFlight.path))
    }

    @Test func `the process start lies in the past`() {
        #expect(SyncTempFiles.processStart < Date())
        #expect(SyncTempFiles.processStart > Date().addingTimeInterval(-24 * 60 * 60))
    }

    @Test func `only files a sync created count as owned`() {
        #expect(SyncTempFiles.owns(SyncTempFiles.makeURL(suffix: ".xml")))
        #expect(!SyncTempFiles.owns(URL(fileURLWithPath: "/imports/guide.xml")))
    }

    @Test func `a corrupt archive leaves no partial output`() throws {
        let manager = FileManager.default
        let root = try makeRoot()
        defer { try? manager.removeItem(at: root) }
        let source = root.appendingPathComponent("corrupt.gz")
        // A valid gzip header followed by bytes that are not a deflate stream.
        try (Data([0x1F, 0x8B, 0x08, 0, 0, 0, 0, 0, 0, 0x03]) + Data(repeating: 0xFF, count: 256)).write(to: source)

        #expect(throws: (any Error).self) { try GzipFile.decompress(source, into: root) }

        #expect(try manager.contentsOfDirectory(atPath: root.path) == ["corrupt.gz"])
    }
}
