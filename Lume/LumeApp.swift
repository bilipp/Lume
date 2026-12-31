//
//  LumeApp.swift
//  Lume
//
//  Created by Philipp Bischoff on 09.04.26.
//

import OSLog
import SwiftData
import SwiftUI

@main
struct LumeApp: App {
    /// The CloudKit private-database container backing iCloud sync. Must match
    /// the id in `Lume.entitlements` and exist in the Apple Developer portal /
    /// CloudKit Console (schema deployed to Production before App Store release).
    static let cloudKitContainerIdentifier = "iCloud.bilipp.Lume"

    /// The local-only catalog store. The app's environment container — every
    /// browse `@Query` binds to it, so CloudKit's churn (which only touches the
    /// cloud store) can no longer invalidate it. This is the foreground-freeze fix.
    let catalogContainer: ModelContainer
    /// The CloudKit-mirrored user-data store. Only `CloudSyncEngine` and the
    /// profile views touch it.
    let cloudContainer: ModelContainer
    @State private var cloudSync: CloudSyncCoordinator
    @State private var backendChoiceWatcher: SyncedBackendChoiceWatcher
    @State private var profileManager: ProfileManager
    @State private var playlistSwitch = PlaylistSwitchModel()
    @State private var parentalControls: ParentalControls
    #if os(iOS)
        @UIApplicationDelegateAdaptor(LumeAppDelegate.self) private var appDelegate
    #endif

    init() {
        // Before anything adds a key to `UserDefaults`, the session marker
        // included: on tvOS an oversized domain ends the app at the first one
        // that does. It logs nothing itself.
        if !Self.isTestOrPreviewHost {
            SettingsFootprint.reclaimAtLaunch()
        }
        // First to log, so the launch marker precedes anything the setup below logs.
        DiagnosticSession.start()
        SettingsFootprint.logLaunchState()
        if CommandLine.arguments.contains("-ui-testing") {
            UITestLaunchReset.resetDeviceTabLayout()
        }
        let (catalog, cloud) = Self.makeModelContainers()
        catalogContainer = catalog
        cloudContainer = cloud
        #if os(iOS) && canImport(GoogleCast)
            // Here rather than in the launch task: the app delegate's launch hook
            // can resume a Cast session, which may end before that task runs.
            CastService.shared.progressCommitter = CastProgressCommitter(container: catalog)
        #endif
        let coordinator = CloudSyncCoordinator(
            catalogContainer: catalog,
            cloudContainer: cloud,
            cloudKitContainerIdentifier: Self.cloudKitContainerIdentifier,
            cloudKitEnabled: Self.isCloudKitEnvironment,
            backendChoice: Self.backendChoiceOffer
        )
        _cloudSync = State(initialValue: coordinator)
        AutoSync.profileMirror = { [weak coordinator] in coordinator?.mirrorContainer }
        _backendChoiceWatcher = State(initialValue: SyncedBackendChoiceWatcher(
            coordinator: coordinator,
            container: cloud,
            isEnabled: Self.isCloudKitEnvironment
        ))
        let profiles = ProfileManager(catalogContainer: catalog, cloudContainer: coordinator.mirrorContainer, coordinator: coordinator)
        _profileManager = State(initialValue: profiles)
        #if os(iOS)
            if #available(iOS 27.0, *), !Self.isTestOrPreviewHost {
                CarPlayEnvironment.shared.configure(container: catalog, profileManager: profiles)
            }
        #endif
        _parentalControls = State(initialValue: ParentalControls(profileManager: profiles))
    }

    /// Builds **two separate containers** (the foreground-freeze fix):
    ///
    /// 1. `catalog` — a local-only store for the catalog (`Playlist`, `Movie`, …).
    ///    It is large, re-derivable from the provider, and uses `@Attribute(.unique)`
    ///    which CloudKit forbids — so it must NOT sync. Left unnamed to preserve the
    ///    existing on-disk `default.store`, so the upgrade doesn't strand users' data.
    /// 2. `cloud` — a CloudKit-synced store holding only the lightweight user-data
    ///    mirrors (`SyncedPlaylist`, `UserContentState`, `UserProfile`), reconciled
    ///    against the catalog by `CloudSyncEngine`.
    ///
    /// These were previously two *configurations* of one container. Splitting them
    /// into two containers gives the catalog its own `ModelContext` /
    /// `NSPersistentStoreCoordinator`, so `NSPersistentCloudKitContainer`'s
    /// continuous foreground import/export handshake (on the cloud store) no longer
    /// churns the catalog's `mainContext` — which is what re-evaluated every browse
    /// `@Query` dozens of times per foreground and pinned the main thread on tvOS.
    /// Both stores keep their existing files and schemas, so there is no migration.
    private static func makeModelContainers() -> (catalog: ModelContainer, cloud: ModelContainer) {
        let cloud = makeCloudContainer()
        let catalogSchema = Schema([
            Playlist.self, Category.self, LiveStream.self, Movie.self,
            Series.self, Episode.self, CastMember.self, EPGListing.self, EPGSource.self
        ])
        // Unnamed → keeps the historical `default.store` path (preserves data).
        // `cloudKitDatabase: .none` is REQUIRED: the default is `.automatic`, which
        // mirrors the store to CloudKit whenever the binary is CloudKit-entitled. On
        // a properly-signed build that would force the catalog (with `@Attribute(.unique)`,
        // non-optional attributes and required relationships) into CloudKit and crash
        // at load (NSCocoaErrorDomain 134060). Tests/previews are un-entitled so
        // `.automatic` silently resolves to no-sync there — which is why this only
        // bites real builds. The catalog must stay strictly local.
        // `groupContainer: .none` keeps the store in the app's own container.
        // The default resolves into the app group once the app is entitled for
        // one, and iOS kills a suspended app that holds a SQLite lock there
        // (0xdead10cc) — see `StoreRelocation`, which moves an existing store.
        let catalogConfiguration = ModelConfiguration(
            schema: catalogSchema,
            isStoredInMemoryOnly: false,
            groupContainer: .none,
            cloudKitDatabase: .none
        )
        StoreRelocation.moveOutOfAppGroup(
            from: ModelConfiguration(schema: catalogSchema, isStoredInMemoryOnly: false, cloudKitDatabase: .none).url,
            to: catalogConfiguration.url
        )
        // Create any index the models declare that this store predates. SwiftData
        // applies `#Index` only when it creates the file, and no version bump or
        // migration stage makes it revisit that — see `CatalogIndexBackfill`,
        // which was written after both were measured against a real store. Runs
        // before the container opens the file, on its own connection.
        CatalogIndexBackfill.run(storeURL: catalogConfiguration.url)
        func buildCatalog() throws -> ModelContainer {
            try ModelContainer(for: catalogSchema, configurations: catalogConfiguration)
        }
        do {
            let catalog = try buildCatalog()
            // A `.syncing` status in the freshly opened store is stale by
            // definition — its owning task died with the previous process. Reset
            // it now, before MainTabView's auto-sync gate reads playlist status,
            // or the playlist stays wedged out of all future syncs.
            ContentSyncManager.recoverInterruptedSyncs(in: ModelContext(catalog))
            EPGSyncManager.recoverInterruptedSyncs(in: ModelContext(catalog))
            return (catalog, cloud)
        } catch {
            #if DEBUG
                // Init-time migration failure: wipe the local catalog store and
                // retry once. The cloud store is CloudKit-backed and re-hydrates,
                // and the reconcile engine's empty-store recovery (CloudSyncEngine's
                // `LocalCatalogReadiness`) pulls the catalog back rather than
                // pushing the now-empty store's "deletions" to iCloud. Logged
                // loudly so a destructive local wipe is never silent.
                Logger.sync.error("Local catalog store load failed (\(error.localizedDescription, privacy: .public)) — DEBUG: wiping default.store and retrying once")
                destroyStore(at: catalogConfiguration.url)
                if let catalog = try? buildCatalog() {
                    return (catalog, cloud)
                }
            #endif
            fatalError("Could not create catalog ModelContainer: \(error)")
        }
    }

    /// The user-data mirror models, shared by both mirrors: the iCloud
    /// `CloudUserData` store and the Lume Cloud `LumeCloudUserData` store.
    /// Each mirror adds its own models on top (`makeCloudContainer`,
    /// `makeLumeCloudContainer`).
    static let cloudMirrorModels: [any PersistentModel.Type] = [
        SyncedPlaylist.self, UserContentState.self, UserProfile.self, SyncedEPGSource.self,
        // Parental controls. Not profile-scoped, unlike `UserContentState` —
        // see `CloudSyncEngine+Parental` for why that distinction matters.
        SyncedParentalPIN.self, SyncedCategoryRestriction.self,
        // Followed sports leagues/teams — per-profile, ordered, no local
        // counterpart (read through `SportsFollowService`).
        SyncedSportsFollow.self,
        // Paired recording servers — account-wide, no local counterpart,
        // never bound to a `@Query`.
        SyncedRecordingServer.self,
        // Account-wide Live TV rail switches — reconciled into UserDefaults.
        SyncedLiveTVPreferences.self
    ]

    /// The Lume Cloud transport's per-record and per-account bookkeeping.
    /// Local-only, and only ever in the Lume Cloud store.
    static let lumeCloudBookkeepingModels: [any PersistentModel.Type] = [
        LumeCloudRecordState.self, LumeCloudSyncMeta.self
    ]

    /// The CloudKit-mirrored user-data container (`SyncedPlaylist`,
    /// `UserContentState`, `UserProfile`, parental controls). Small and
    /// CloudKit-backed; a load failure is unexpected, so fail loudly rather than
    /// risk a silent empty store.
    private static func makeCloudContainer() -> ModelContainer {
        // `SyncedBackendChoice` hands the backend choice between Apple devices
        // through CloudKit, so it belongs to this store only.
        let cloudSchema = Schema(cloudMirrorModels + [SyncedBackendChoice.self])
        // Out of the app group for the same reason as the catalog store.
        let cloudConfiguration = ModelConfiguration(
            ContentSyncManager.cloudMirrorConfigurationName,
            schema: cloudSchema,
            groupContainer: .none,
            cloudKitDatabase: cloudKitDatabase
        )
        StoreRelocation.moveOutOfAppGroup(
            from: ModelConfiguration(
                ContentSyncManager.cloudMirrorConfigurationName,
                schema: cloudSchema,
                cloudKitDatabase: cloudKitDatabase
            ).url,
            to: cloudConfiguration.url
        )
        do {
            return try ModelContainer(for: cloudSchema, configurations: cloudConfiguration)
        } catch {
            fatalError("Could not create cloud ModelContainer: \(error)")
        }
    }

    /// The Lume Cloud mirror: the same user-data models as the iCloud mirror,
    /// minus `SyncedBackendChoice`, plus the transport's bookkeeping, in one
    /// local-only file (`LumeCloudUserData.store`). Never CloudKit-backed —
    /// the transport syncs it with the Lume Cloud server.
    ///
    /// Built only when a device uses Lume Cloud, so an iCloud device never
    /// creates the file. Throws rather than trapping: the caller can stay on
    /// its current backend when the store can't open.
    static func makeLumeCloudContainer(isStoredInMemoryOnly: Bool = false) throws -> ModelContainer {
        let schema = Schema(cloudMirrorModels + lumeCloudBookkeepingModels)
        let configuration = ModelConfiguration(
            ContentSyncManager.lumeCloudMirrorConfigurationName,
            schema: schema,
            isStoredInMemoryOnly: isStoredInMemoryOnly,
            groupContainer: .none,
            cloudKitDatabase: .none
        )
        if !isStoredInMemoryOnly {
            StoreRelocation.moveOutOfAppGroup(
                from: ModelConfiguration(
                    ContentSyncManager.lumeCloudMirrorConfigurationName,
                    schema: schema,
                    cloudKitDatabase: .none
                ).url,
                to: configuration.url
            )
        }
        return try ModelContainer(for: schema, configurations: configuration)
    }

    /// Whether the running binary can use CloudKit at all.
    ///
    /// `NSPersistentCloudKitContainer` hard-crashes on a background queue (an
    /// un-catchable `_os_crash` in `containerWithIdentifier:`) when the binary
    /// isn't entitled for the container — which is the case under SwiftUI
    /// previews and `xcodebuild test`/UI-test runs (ad-hoc "Sign to Run Locally",
    /// no CloudKit provisioning). Likewise `CKContainer(identifier:)` raises on an
    /// un-entitled id. In those contexts we skip CloudKit entirely: the user-data
    /// store stays local and the reconcile engine still runs (just no sync).
    /// Real, properly-signed builds get full CloudKit sync.
    static let isCloudKitEnvironment: Bool = {
        #if SIDE_LOAD
            // Sideloaded / self-compiled builds are re-signed with an identity that
            // doesn't own the `iCloud.bilipp.Lume` container, so the CloudKit
            // entitlement is stripped at install time. Touching CloudKit then hard-
            // crashes at launch — the un-catchable `_os_crash` in
            // `containerWithIdentifier:` documented above. Keep all user data
            // local-only: both stores resolve to `cloudKitDatabase: .none` and the
            // sync coordinator skips every `CKContainer`/`accountStatus` call.
            return false
        #else
            return !isTestOrPreviewHost
        #endif
    }()

    /// Whether this process is a SwiftUI preview, a unit-test host or a UI-test
    /// run — contexts that are unsigned for CloudKit and must not reach out to
    /// real devices.
    static let isTestOrPreviewHost: Bool = {
        let environment = ProcessInfo.processInfo.environment
        let isUnitTest = environment["XCTestConfigurationFilePath"] != nil
        return isAutomatedRun || isUnitTest
    }()

    /// A UI-test run (`-ui-testing`) or a SwiftUI preview.
    nonisolated static var isAutomatedRun: Bool {
        CommandLine.arguments.contains("-ui-testing")
            || ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] == "1"
    }

    /// A fresh install asks how to sync before anything else. Automated runs
    /// skip the question unless a UI test asks for it with `-sync-setup`.
    private static var backendChoiceOffer: CloudSyncCoordinator.BackendChoiceOffer {
        if CommandLine.arguments.contains("-sync-setup") { return .always }
        return isTestOrPreviewHost ? .never : .freshInstall
    }

    private static var cloudKitDatabase: ModelConfiguration.CloudKitDatabase {
        isCloudKitEnvironment ? .private(cloudKitContainerIdentifier) : .none
    }

    #if DEBUG
        /// Deletes the SwiftData store and its WAL/SHM sidecar files so the next
        /// `ModelContainer` init starts from a clean schema. Debug-only.
        private static func destroyStore(at url: URL) {
            let fileManager = FileManager.default
            for path in [url.path, url.path + "-shm", url.path + "-wal"] where fileManager.fileExists(atPath: path) {
                try? fileManager.removeItem(atPath: path)
            }
        }
    #endif

    @Environment(\.scenePhase) private var scenePhase

    /// The user's appearance override (issue #135), applied at the scene root
    /// as a window-level style override so every screen (and sheets presented
    /// from it) restyles immediately — see `AppearanceSettings.swift` for why
    /// `.preferredColorScheme` can't do this. The players stay unaffected —
    /// they force dark themselves.
    @AppStorage(AppAppearance.storageKey) private var appearanceRaw = AppAppearance.defaultValue.rawValue

    /// Rebuilds the shared widget / Top Shelf snapshot off the main actor. Cheap
    /// enough to run on every launch and backgrounding: a handful of bounded
    /// fetches. Held under a background-task assertion so a backgrounding
    /// export finishes instead of being suspended mid-write. A no-op on macOS
    /// and visionOS, which ship no extension to read it.
    ///
    /// The export reads the store through its own context, so the main
    /// context's pending edits are saved first: the favorites manager removes
    /// and reorders without saving, and autosave may not have run by the time
    /// the app backgrounds — the shelf would keep an unfavorited title.
    private func exportWidgetSnapshot() {
        #if os(iOS) || os(tvOS)
            let container = catalogContainer
            if container.mainContext.hasChanges {
                try? container.mainContext.save()
            }
            let isChild = profileManager.activeProfileIsChild
            let isPremium = PremiumManager.shared.isPremium
            Task {
                await BackgroundActivity.perform("Widget snapshot") {
                    await Task.detached(priority: .utility) {
                        WidgetSnapshotExporter.export(container: container, isChildProfile: isChild, isPremium: isPremium)
                    }.value
                }
            }
        #endif
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(TraktService.shared)
                .environment(PremiumManager.shared)
                .environment(cloudSync)
                .environment(profileManager)
                .environment(playlistSwitch)
                .environment(parentalControls)
                .task {
                    // Subscribe to MetricKit before anything else: payloads for a
                    // previous run are delivered shortly after launch, and one
                    // missed registration loses a day of field data. Compiles out
                    // on tvOS, where MetricKit doesn't exist.
                    #if canImport(MetricKit) && !os(tvOS)
                        AppPerformanceMetrics.shared.start()
                    #endif

                    // Count this launch for the review policy's second route
                    // (launches + days since install) — the only route a Live TV
                    // only user can ever satisfy, since the >=90% completion
                    // crossing is VOD-only. A cheap synchronous `UserDefaults`
                    // write, and idempotent per process on the callee's side.
                    AppStoreReviewPrompt.shared.noteAppLaunched()

                    // Give DownloadManager access to the model container so it
                    // can persist download state from its delegate callbacks.
                    #if !os(tvOS)
                        DownloadManager.shared.configure(container: catalogContainer)
                        // Re-adopt transfers the background session kept running
                        // while the app was away, and settle any the system
                        // dropped, before the Downloads UI reads their status.
                        await DownloadManager.shared.restoreBackgroundSession()
                    #endif

                    // Commit any watch progress that a previous session buffered
                    // but never flushed to SwiftData (e.g. it was killed mid-
                    // playback). Runs off the main thread before playback starts.
                    await WatchProgressWriter.reconcilePending(container: catalogContainer)

                    // If the preferred language changed since last launch (e.g.
                    // via the per-app language override in iOS Settings), drop
                    // cached TMDB enrichment so detail views re-fetch text,
                    // videos and artwork in the new language.
                    TMDBLanguageWatcher.invalidateEnrichmentIfLanguageChanged(
                        in: catalogContainer.mainContext
                    )

                    // Resolve the active profile and claim any pre-profiles
                    // content state before the first sync, so the catalog the
                    // reconciler reads is already scoped to a profile.
                    await profileManager.bootstrap()

                    // Wire the Sports Hub as soon as the profile is known, ahead
                    // of the tracker restores and iCloud below: those are network
                    // calls that can take a stalled minute apiece, and everything
                    // after them waits. Sports is the one launch step whose delay
                    // is visible as an empty Home row, and none of this blocks —
                    // `configure` only warms the store from disk. No request is
                    // sent here: the sports surfaces ask when they appear, and
                    // `HomeView.warmSports` fills a Home row with no fixtures yet.
                    SportsFollowService.shared.configure(container: cloudSync.mirrorContainer, profileManager: profileManager)
                    SportsSyncService.shared.configure(
                        followSource: SportsFollowService.shared,
                        isEntitled: { SportsEntitlement.allowsRequests }
                    )
                    RecordingServerConfigService.shared.configure(container: cloudSync.mirrorContainer)
                    cloudSync.addMirrorConsumer(SportsFollowService.shared)
                    cloudSync.addMirrorConsumer(RecordingServerConfigService.shared)

                    // Restore a previously connected Trakt session (refreshing
                    // the token if stale) so watched-sync and the watchlist work
                    // from launch. Fired rather than awaited, like Simkl below:
                    // each is up to two network round trips with no timeout of
                    // its own, and nothing further down this chain depends on
                    // either, so awaiting them held back iCloud, indexing and
                    // the guide refresh behind the network.
                    Task { await TraktService.shared.restore() }

                    // Same for Simkl and MDBList (the other tracker
                    // integrations, both device-flow OAuth): refresh stale
                    // tokens, restore the username.
                    Task { await SimklService.shared.restore() }
                    Task { await MDBListService.shared.restore() }

                    // Restore the OpenSubtitles session (a keychain read, no
                    // network) so the in-player subtitle search can download
                    // without sending the viewer to Settings first.
                    OpenSubtitlesService.shared.restore()
                    BazarrService.shared.restore()

                    // Lamps a crash left in Hue stream colours. Never under tests
                    // or previews, which must not reach a real bridge.
                    #if os(tvOS)
                        if !Self.isTestOrPreviewHost {
                            HueSyncController.shared.restoreLeftoverSnapshot()
                        }
                    #endif

                    // A Mac rarely reaches `.background`, so also trim at launch.
                    ImageDiskCache.shared.trimInBackground()

                    // Playlist and guide downloads a sync left in `tmp/` when
                    // the process died under it.
                    Task { await SyncTempFiles.removeAbandoned() }

                    // Segment caches a killed process left in `tmp/`, up to
                    // 2 GiB each on builds before the budget in `AetherLoadPlan`.
                    #if !os(visionOS)
                        Task { await AetherAbandonedCaches.remove() }
                    #endif

                    // Kick off iCloud sync: check account reachability, then run
                    // a first reconcile between the local catalog and the cloud
                    // mirrors. Runs after progress reconciliation so a fresh
                    // device's user state lands on a settled local store.
                    await cloudSync.start()
                    // Follow another Apple device's move to or from Lume Cloud.
                    // Not awaited: a join waits on the network.
                    Task { await backendChoiceWatcher.start() }

                    // Resume background content indexing for anything still
                    // unindexed (the pass waits on its own while a playlist
                    // sync is running).
                    ContentIndexingService.shared.configure(container: catalogContainer)
                    ContentIndexingService.shared.kick()

                    // One-time rewrite of "added" stamps stored before every
                    // importer wrote Unix seconds. After `cloudSync.start()` and
                    // on its own background context; it waits out playback,
                    // syncs, iCloud imports and browsing like the indexer.
                    AddedDateNormalization.runIfNeeded(container: catalogContainer)

                    // Title group keys and category primaries for rows stored
                    // before those columns existed, and Search's word list. Not
                    // on a store that is unreadable or came up emptied.
                    if case .ready = cloudSync.engine.localCatalogReadiness() {
                        TitleGroupKeyBackfill.run(container: catalogContainer)
                        SearchVocabularyService.shared.rebuildIfNeeded(container: catalogContainer)
                    }

                    // Refresh the TV guide on its own schedule. No-ops when no
                    // guide is due yet, and stands aside while a playlist sync
                    // is queued or running — the deferred refresh runs once
                    // nothing is pending (see `EPGRefreshGate`).
                    EPGSyncService.shared.configure(container: catalogContainer)
                    EPGSyncService.shared.syncIfDue()

                    // Seed the widget / Top Shelf snapshot once services are up
                    // (after profile bootstrap, so the catalog is profile-scoped).
                    exportWidgetSnapshot()
                }
                .onChange(of: cloudSync.status.lastReconcile) {
                    // A reconcile may have pulled a PIN this device didn't have
                    // (or cleared one turned off elsewhere). `ParentalControls`
                    // caches that as `isPINSet`, so it has to be told to re-read
                    // or the gates stay wrong until the next launch.
                    parentalControls.refreshFromStore()
                    // A reconcile may have pulled or deduped this profile's sports
                    // follows; re-read them so the hub reflects the merged set.
                    SportsFollowService.shared.reload()
                    // Or pulled/deduped the paired recording server.
                    RecordingServerConfigService.shared.reload()
                    // Or merged favorites and watch state from another device —
                    // the background flush's pass lands after that phase's own
                    // export, so the widgets and Top Shelf need another one.
                    exportWidgetSnapshot()
                }
                .onChange(of: cloudSync.status.isAwaitingBackendChoice) { _, awaiting in
                    // Held back while the first-run choice was up: a device
                    // that chose iCloud now follows its Apple ID's choice.
                    guard !awaiting else { return }
                    Task { await backendChoiceWatcher.refresh() }
                }
                .onChange(of: scenePhase) { _, phase in
                    DiagnosticSession.scenePhaseChanged(to: phase)
                    cloudSync.handleScenePhaseChange(to: phase)
                    if phase == .active {
                        Task { await backendChoiceWatcher.refresh() }
                    }
                    // Keep the image disk cache inside its size limit. Rate-limited
                    // and run at background priority by the cache itself.
                    if phase == .background { ImageDiskCache.shared.trimInBackground() }
                    #if !os(macOS)
                        // Shrink the resident footprint before the system suspends
                        // the app: a 256 MB decoded-image cache makes it a prime
                        // jetsam target after a long background (the symptom that
                        // reads as "slow after a while in the background"). The disk
                        // cache keeps the bytes, so re-decoding on return is cheap.
                        // macOS has ample RAM and no jetsam, so it keeps its cache.
                        if phase == .background {
                            ImageMemoryCache.shared.purge(reason: "app backgrounded")
                        }
                    #endif
                    // Leaving the foreground is the natural refresh point for
                    // widgets: progress/favorites changed while the app was open.
                    if phase == .background {
                        exportWidgetSnapshot()
                    }
                    #if os(tvOS)
                        if phase == .background { HueSyncController.shared.suspend() }
                    #endif
                }
                .appAppearance(AppAppearance.resolve(appearanceRaw))
        }
        .modelContainer(catalogContainer)

        #if os(macOS)
            WindowGroup(id: "player", for: PlayableMedia.self) { $media in
                if let media {
                    // The player is its own window on macOS, so it does not
                    // inherit the main scene's environment — without the
                    // provider it resolves the permissive `@Entry` default and
                    // a child profile surfs straight through locked categories.
                    ContentRestrictionProvider {
                        FullScreenPlayerView(media: media)
                            .frame(minWidth: 800, minHeight: 450)
                    }
                }
            }
            .modelContainer(catalogContainer)
            .environment(TraktService.shared)
            .environment(PremiumManager.shared)
            // Also what the review prompt reads to tell a child session apart.
            .environment(profileManager)
            // Opened by playing something, never from File > New.
            .commandsRemoved()
            .windowStyle(.hiddenTitleBar)
            .windowResizability(.contentMinSize)
            // First-ever size only: after that SwiftUI's frame autosave reopens
            // the window wherever the viewer last left it.
            .defaultSize(width: 1280, height: 720)

            // A single window rather than a `WindowGroup` per grid: Multi-View
            // owns its own channel picker, so there is nothing to open it "for",
            // and a second grid would just contend for the same decoders.
            Window("Multi-View", id: "multiview") {
                MultiViewScreen()
                    .frame(minWidth: 900, minHeight: 520)
            }
            .modelContainer(catalogContainer)
            .environment(TraktService.shared)
            .environment(PremiumManager.shared)
            .windowStyle(.hiddenTitleBar)
            .windowResizability(.contentMinSize)
        #endif
    }
}
