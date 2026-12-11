import Foundation
import OSLog

/// The "last-synced agreed value" baseline that powers the three-way merge in
/// `CloudSyncMerge`. For each playlist and each content item it remembers the
/// value local and cloud last converged on, so the next reconcile can tell an
/// *edit* from a *delete* on either side.
///
/// Persisted as one JSON file per backend. It is metadata, not user content — if
/// it is ever lost the reconciler degrades gracefully to a one-time union merge
/// (briefly treating both sides as "changed"), never data loss.
///
/// It used to live in `UserDefaults`, which tvOS caps at 1 MB: the content
/// baseline holds one entry per watched, favourited or hidden item, and once it
/// outgrew the cap the system aborted the app inside `persist()` on every
/// reconcile. The file has no such limit. A baseline still stored under the old
/// keys is moved into the file the first time it is loaded.
///
/// Namespaced per backend: a baseline describes what local and *one* mirror
/// agreed on, so reusing it against another backend's mirror reads every item
/// missing there as a deletion. `.icloud` is `cloudsync.shadow.v1.json` (legacy
/// keys `cloudsync.shadow.*.v1`); `.lumecloud` is
/// `cloudsync.lumecloud.shadow.v1.json` (legacy `cloudsync.lumecloud.shadow.*.v1`).
///
/// Owned exclusively by `CloudSyncEngine` (an actor), so it needs no internal
/// locking; `nonisolated` only frees it from the project's default main-actor
/// isolation so the engine can hold and mutate it off the main thread.
final nonisolated class CloudSyncShadow {
    let namespace: SyncBackendKind
    private let defaults: UserDefaults
    private let fileURL: URL
    private let legacyKeys: LegacyKeys

    private var playlists: [String: PlaylistConfigValues]
    private var content: [String: ContentStateValues]
    private var epgSources: [String: EPGSourceValues]
    /// Single-valued (the PIN is a singleton), so it is stored bare rather than
    /// in a dictionary. `nil` means "no PIN last time we looked".
    private var parentalPIN: ParentalPINValues?
    private var categoryRestrictions: [String: CategoryRestrictionValues]
    /// Single-valued, like the PIN. `nil` means the switches were never synced.
    private var liveTVPreferences: LiveTVPreferenceValues?

    /// Set whenever a setter actually changes the baseline; cleared on `persist()`.
    /// A steady-state reconcile (every verdict `.noChange`) mutates nothing, so
    /// `persist()` then skips re-encoding the entire baseline to JSON for no gain.
    private var isDirty = false

    /// - Parameter directory: where the baseline file lives. `nil` picks the
    ///   directory that belongs to `defaults` (`directory(for:)`).
    init(defaults: UserDefaults = .standard, namespace: SyncBackendKind = .icloud, directory: URL? = nil) {
        self.namespace = namespace
        self.defaults = defaults
        let prefix = Self.keyPrefix(for: namespace)
        legacyKeys = LegacyKeys(prefix: prefix)
        fileURL = (directory ?? Self.directory(for: defaults)).appendingPathComponent("\(prefix).v1.json")

        if let snapshot: Snapshot = Self.decode(try? Data(contentsOf: fileURL)) {
            playlists = snapshot.playlists
            content = snapshot.content
            epgSources = snapshot.epgSources
            parentalPIN = snapshot.parentalPIN
            categoryRestrictions = snapshot.categoryRestrictions
            liveTVPreferences = snapshot.liveTVPreferences
            // A process killed between writing the file and dropping the old
            // keys leaves both; the file is the newer one.
            removeLegacyKeys()
        } else {
            playlists = Self.decode(defaults.data(forKey: legacyKeys.playlists)) ?? [:]
            content = Self.decode(defaults.data(forKey: legacyKeys.content)) ?? [:]
            epgSources = Self.decode(defaults.data(forKey: legacyKeys.epgSources)) ?? [:]
            parentalPIN = Self.decode(defaults.data(forKey: legacyKeys.parentalPIN))
            categoryRestrictions = Self.decode(defaults.data(forKey: legacyKeys.categoryRestrictions)) ?? [:]
            liveTVPreferences = Self.decode(defaults.data(forKey: legacyKeys.liveTVPreferences))
            // Move it out of `UserDefaults` now rather than at the next dirty
            // `persist()`, so the space is given back on the first launch.
            if hasLegacyKeys, write() {
                removeLegacyKeys()
            }
        }
    }

    // MARK: Playlists (keyed by UUID string)

    func playlistShadow(_ id: String) -> PlaylistConfigValues? {
        playlists[id]
    }

    func setPlaylistShadow(_ id: String, _ value: PlaylistConfigValues?) {
        guard playlists[id] != value else { return }
        playlists[id] = value
        isDirty = true
    }

    func playlistShadowIDs() -> Set<String> {
        Set(playlists.keys)
    }

    // MARK: Content (keyed by content id)

    func contentShadow(_ id: String) -> ContentStateValues? {
        content[id]
    }

    func setContentShadow(_ id: String, _ value: ContentStateValues?) {
        guard content[id] != value else { return }
        content[id] = value
        isDirty = true
    }

    func contentShadowIDs() -> Set<String> {
        Set(content.keys)
    }

    // MARK: Manual EPG sources (keyed by UUID string)

    func epgSourceShadow(_ id: String) -> EPGSourceValues? {
        epgSources[id]
    }

    func setEPGSourceShadow(_ id: String, _ value: EPGSourceValues?) {
        guard epgSources[id] != value else { return }
        epgSources[id] = value
        isDirty = true
    }

    func epgSourceShadowIDs() -> Set<String> {
        Set(epgSources.keys)
    }

    // MARK: Parental controls

    func parentalPINShadow() -> ParentalPINValues? {
        parentalPIN
    }

    func setParentalPINShadow(_ value: ParentalPINValues?) {
        guard parentalPIN != value else { return }
        parentalPIN = value
        isDirty = true
    }

    // MARK: Category restrictions (keyed by `Category.id`)

    func categoryRestrictionShadow(_ id: String) -> CategoryRestrictionValues? {
        categoryRestrictions[id]
    }

    func setCategoryRestrictionShadow(_ id: String, _ value: CategoryRestrictionValues?) {
        guard categoryRestrictions[id] != value else { return }
        categoryRestrictions[id] = value
        isDirty = true
    }

    func categoryRestrictionShadowIDs() -> Set<String> {
        Set(categoryRestrictions.keys)
    }

    // MARK: Live TV preferences

    func liveTVPreferencesShadow() -> LiveTVPreferenceValues? {
        liveTVPreferences
    }

    func setLiveTVPreferencesShadow(_ value: LiveTVPreferenceValues?) {
        guard liveTVPreferences != value else { return }
        liveTVPreferences = value
        isDirty = true
    }

    /// Drop the entire content baseline. Called on a profile switch: the catalog
    /// has been re-projected to a different profile, so the previous baseline no
    /// longer describes it. The next reconcile rebuilds it (a one-time union
    /// merge — never data loss, per this type's contract).
    ///
    /// Deliberately leaves the parental baselines alone: neither the PIN nor
    /// category restrictions are profile-scoped, so a profile switch doesn't
    /// change what they describe.
    func resetContent() {
        guard !content.isEmpty else { return }
        content.removeAll()
        isDirty = true
    }

    /// Drop the entire baseline — both playlists and content. Called when the
    /// local catalog store has come up empty after previously holding data (a
    /// lost or recreated `default.store`): with no baseline, the next reconcile
    /// reads the surviving cloud records as values to *pull back*, never as local
    /// deletions to push — so a vanished store recovers from the cloud instead of
    /// wiping it. Safe by this type's contract (degrades to a one-time union
    /// merge, never data loss).
    func reset() {
        guard !playlists.isEmpty || !content.isEmpty || !epgSources.isEmpty
            || !categoryRestrictions.isEmpty else { return }
        playlists.removeAll()
        content.removeAll()
        epgSources.removeAll()
        // Category restrictions are catalog-derived (their local side is
        // `Category.isRestricted`), so a vanished catalog makes their baseline as
        // stale as the content one.
        categoryRestrictions.removeAll()
        // The PIN baseline is deliberately *kept*. Its local side is the
        // keychain, which a lost `default.store` doesn't touch, so the baseline
        // still describes reality. Dropping it would turn "the parent removed the
        // PIN on another device" (local hash, cloud empty, no baseline) into a
        // local edit to push — re-arming the very PIN the shadow exists to let
        // us delete. The Live TV preferences baseline is kept for the same
        // reason: its local side is UserDefaults, not the catalog.
        isDirty = true
    }

    /// Drop every baseline, the parental PIN and Live TV preferences included,
    /// and remove them from disk. Run on the *target* backend's namespace before
    /// the first reconcile after a backend switch: against a mirror that may be
    /// empty, any surviving baseline turns a local value into a pulled deletion,
    /// while with none at all every local value is pushed.
    ///
    /// Removed from disk at once rather than on the next `persist()`, so a
    /// process killed before that reconcile completes can't reload the stale
    /// baseline.
    func resetAll() {
        playlists.removeAll()
        content.removeAll()
        epgSources.removeAll()
        categoryRestrictions.removeAll()
        parentalPIN = nil
        liveTVPreferences = nil
        try? FileManager.default.removeItem(at: fileURL)
        if FileManager.default.fileExists(atPath: fileURL.path) {
            // Couldn't be removed: overwrite it, so the stale baseline is gone
            // either way.
            _ = write()
        }
        removeLegacyKeys()
        isDirty = false
    }

    // MARK: Persistence

    /// Flush the in-memory baseline to disk. Called once at the end of a
    /// reconcile pass; a no-op when nothing changed since the last flush, so a
    /// steady-state pass doesn't re-encode the whole baseline to JSON.
    ///
    /// A failed write leaves the baseline dirty, so the next pass tries again.
    /// Until one succeeds the file on disk is the older baseline, which the
    /// 3-way merge tolerates (it re-derives the same verdicts).
    func persist() {
        guard isDirty, write() else { return }
        removeLegacyKeys()
        isDirty = false
    }

    private func write() -> Bool {
        let snapshot = Snapshot(
            playlists: playlists,
            content: content,
            epgSources: epgSources,
            parentalPIN: parentalPIN,
            categoryRestrictions: categoryRestrictions,
            liveTVPreferences: liveTVPreferences
        )
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try JSONEncoder().encode(snapshot).write(to: fileURL, options: .atomic)
            return true
        } catch {
            Logger.sync.error("Sync baseline not saved: \(error.localizedDescription)")
            return false
        }
    }

    private var hasLegacyKeys: Bool {
        legacyKeys.all.contains { defaults.object(forKey: $0) != nil }
    }

    private func removeLegacyKeys() {
        for key in legacyKeys.all where defaults.object(forKey: key) != nil {
            defaults.removeObject(forKey: key)
        }
    }

    /// Move every backend's baseline that is still in `UserDefaults` into its
    /// file, not just the one a `CloudSyncEngine` is about to load.
    ///
    /// The engine only ever loads the active backend's baseline, so a device
    /// that had synced with the other backend before kept that one in its
    /// defaults for good. On tvOS a defaults domain over 1 MB ends the app at
    /// the next key it adds (see `SettingsFootprint`), whichever key that is.
    static func migrateLegacyBaselines(defaults: UserDefaults = .standard) {
        for namespace in SyncBackendKind.allCases {
            let keys = LegacyKeys(prefix: keyPrefix(for: namespace))
            guard keys.all.contains(where: { defaults.object(forKey: $0) != nil }) else { continue }
            // Loading it is what moves it.
            _ = CloudSyncShadow(defaults: defaults, namespace: namespace)
        }
    }

    /// Drop whatever baseline is still in `UserDefaults` without moving it.
    /// Only for a defaults domain that is too large after
    /// `migrateLegacyBaselines`, which means a file couldn't be written: the
    /// baseline is then lost, and the next reconcile is a one-time union merge.
    static func discardLegacyBaselines(defaults: UserDefaults = .standard) {
        for namespace in SyncBackendKind.allCases {
            for key in LegacyKeys(prefix: keyPrefix(for: namespace)).all where defaults.object(forKey: key) != nil {
                defaults.removeObject(forKey: key)
            }
        }
    }

    /// The directory holding the baseline files that go with `defaults`.
    ///
    /// The app's own defaults map to `Application Support/CloudSyncShadow`. Any
    /// other suite is a test's: it gets a directory of its own under `tmp`,
    /// named by a token kept in that suite, so two suites stay as isolated in
    /// their files as they are in their defaults.
    static func directory(for defaults: UserDefaults) -> URL {
        let fileManager = FileManager.default
        guard defaults !== UserDefaults.standard else {
            let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? fileManager.temporaryDirectory
            return base.appendingPathComponent("CloudSyncShadow", isDirectory: true)
        }
        let tokenKey = "cloudsync.shadow.directoryToken"
        let token: String
        if let stored = defaults.string(forKey: tokenKey) {
            token = stored
        } else {
            token = UUID().uuidString
            defaults.set(token, forKey: tokenKey)
        }
        return fileManager.temporaryDirectory
            .appendingPathComponent("CloudSyncShadow", isDirectory: true)
            .appendingPathComponent(token, isDirectory: true)
    }

    /// The file's contents: every baseline of one backend.
    private nonisolated struct Snapshot: Codable {
        var playlists: [String: PlaylistConfigValues]
        var content: [String: ContentStateValues]
        var epgSources: [String: EPGSourceValues]
        var parentalPIN: ParentalPINValues?
        var categoryRestrictions: [String: CategoryRestrictionValues]
        var liveTVPreferences: LiveTVPreferenceValues?
    }

    /// The `UserDefaults` keys the baseline was stored under before it moved to
    /// a file. Only read to migrate, then removed.
    private nonisolated struct LegacyKeys {
        let playlists: String
        let content: String
        let epgSources: String
        let parentalPIN: String
        let categoryRestrictions: String
        let liveTVPreferences: String

        init(prefix: String) {
            playlists = "\(prefix).playlists.v1"
            content = "\(prefix).content.v1"
            epgSources = "\(prefix).epgsources.v1"
            parentalPIN = "\(prefix).parentalpin.v1"
            categoryRestrictions = "\(prefix).categoryrestrictions.v1"
            liveTVPreferences = "\(prefix).livetvpreferences.v1"
        }

        var all: [String] {
            [playlists, content, epgSources, parentalPIN, categoryRestrictions, liveTVPreferences]
        }
    }

    private static func keyPrefix(for namespace: SyncBackendKind) -> String {
        switch namespace {
        case .icloud: "cloudsync.shadow"
        case .lumecloud: "cloudsync.lumecloud.shadow"
        }
    }

    private static func decode<T: Decodable>(_ data: Data?) -> T? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }
}
