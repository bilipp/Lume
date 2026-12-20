//
//  SyncTempFiles.swift
//  Lume
//
//  The temp files a sync downloads to (playlists, XMLTV guides, their gunzipped
//  copies), and the launch-time removal of the ones a killed process left.
//
//  A sync deletes its own files when it returns. A process that dies mid-sync
//  does not, and iOS and tvOS count `tmp/` as the app's data: a provider
//  playlist is half a gigabyte, so every interrupted sync left that much
//  behind until the system got round to clearing `tmp/`.
//

import Foundation
import OSLog

nonisolated enum SyncTempFiles {
    /// Every temp file a sync creates carries this, so the sweep can tell them
    /// from anything else in `tmp/`.
    static let prefix = "lume-sync-"

    /// A fresh temp file URL for a sync download. `suffix` includes the dot.
    static func makeURL(
        suffix: String,
        in directory: URL = FileManager.default.temporaryDirectory
    ) -> URL {
        directory.appendingPathComponent(prefix + UUID().uuidString + suffix)
    }

    /// Whether `url` is a temp file a sync created, as opposed to a file the
    /// user imported, which must never be deleted.
    static func owns(_ url: URL) -> Bool {
        url.lastPathComponent.hasPrefix(prefix)
    }

    /// Deletes the sync temp files an earlier process left in `directory` and
    /// returns how many it removed.
    ///
    /// Only files last modified before `cutoff` go, and the default is when
    /// this process started: a file a sync of this process is working on is
    /// newer, so the sweep needs no ordering against the launch chain.
    ///
    /// Besides the prefixed files it removes what builds before the prefix
    /// wrote (`<UUID>.m3u`, `.xmltv`, `.xml`) and the partial transfers
    /// `URLSession.download` leaves when the process dies mid-download
    /// (`CFNetworkDownload_*.tmp`). The background download session keeps its
    /// files outside the app's `tmp/`, so those are not affected.
    @discardableResult
    static func removeAbandoned(
        in directory: URL = FileManager.default.temporaryDirectory,
        olderThan cutoff: Date = processStart
    ) async -> Int {
        await Task.detached(priority: .utility) {
            let manager = FileManager.default
            let keys: Set<URLResourceKey> = [.isRegularFileKey, .contentModificationDateKey, .totalFileAllocatedSizeKey]
            let urls = (try? manager.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: Array(keys)
            )) ?? []
            var removed = 0
            var bytes = 0
            for url in urls where isSyncTempName(url.lastPathComponent) {
                guard let values = try? url.resourceValues(forKeys: keys),
                      values.isRegularFile == true,
                      let modified = values.contentModificationDate, modified < cutoff,
                      (try? manager.removeItem(at: url)) != nil
                else { continue }
                removed += 1
                bytes += values.totalFileAllocatedSize ?? 0
            }
            if removed > 0 {
                Logger.database.notice(
                    "Removed \(removed, privacy: .public) abandoned sync temp file(s), \(bytes / 1_048_576, privacy: .public) MB"
                )
            }
            return removed
        }.value
    }

    static func isSyncTempName(_ name: String) -> Bool {
        if name.hasPrefix(prefix) { return true }
        if name.hasPrefix("CFNetworkDownload_"), name.hasSuffix(".tmp") { return true }
        // Builds before the prefix: a bare UUID with one of the three suffixes.
        let file = name as NSString
        return legacyExtensions.contains(file.pathExtension)
            && UUID(uuidString: file.deletingPathExtension) != nil
    }

    private static let legacyExtensions: Set<String> = ["m3u", "xmltv", "xml"]

    /// When this process started, from the kernel. Falls back to now, which
    /// only makes the sweep unsafe to run after a sync has begun.
    static let processStart: Date = {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&mib, UInt32(mib.count), &info, &size, nil, 0) == 0 else { return Date() }
        let start = info.kp_proc.p_starttime
        guard start.tv_sec > 0 else { return Date() }
        return Date(timeIntervalSince1970: Double(start.tv_sec) + Double(start.tv_usec) / 1_000_000)
    }()
}
