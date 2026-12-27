//
//  AppDataDirectory.swift
//  Lume
//
//  Where Lume keeps small files of its own: the sync baseline, the diagnostic
//  journal and the watched episodes an import has yet to apply.
//

import Foundation

nonisolated enum AppDataDirectory {
    /// Application Support, or `Library/Caches` on tvOS.
    ///
    /// An Apple TV lets an app write only to Caches; anything saved to
    /// Application Support there is lost without a trace, and the simulator
    /// doesn't enforce it. tvOS may clear Caches while the app isn't running,
    /// so only files Lume can do without or rebuild belong here.
    static var url: URL? {
        #if os(tvOS)
            let directory = FileManager.SearchPathDirectory.cachesDirectory
        #else
            let directory = FileManager.SearchPathDirectory.applicationSupportDirectory
        #endif
        return FileManager.default.urls(for: directory, in: .userDomainMask).first
    }
}
