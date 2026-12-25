//
//  AppDataDirectoryTests.swift
//  LumeTests
//

import Foundation
@testable import Lume
import Testing

struct AppDataDirectoryTests {
    /// tvOS keeps these files in Caches, the only folder an Apple TV lets an
    /// app write to. Everywhere else they stay where existing installs have
    /// them: moving one would orphan it.
    @Test func `files outside tvOS stay in Application Support`() throws {
        let support = try #require(
            FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        ).path
        #expect(CloudSyncShadow.directory(for: .standard).path == support + "/CloudSyncShadow")
        #expect(DiagnosticJournal.defaultDirectory?.path == support + "/DiagnosticJournal")
        #expect(TraktPendingWatchedStore.fileURL?.path == support + "/TraktPendingWatched.json")
        #expect(SimklPendingWatchedStore.fileURL?.path == support + "/SimklPendingWatched.json")
        #expect(MDBListPendingWatchedStore.fileURL?.path == support + "/MDBListPendingWatched.json")
    }
}
