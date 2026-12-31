# Lume — AI Agent Guide

Lume is a native, multi-platform IPTV player (iOS 18+, macOS 15+, tvOS 18+, visionOS 2+) built with SwiftUI + SwiftData. Single Swift codebase with five interchangeable playback engines, default priority AetherEngine (remote SPM, not on visionOS) → LumeEngine (sibling repo `../LumeEngine`) → KSPlayer → VLCKit → AVPlayer. It is built with the iOS 26 SDK and uses Liquid Glass / iOS 26 navigation APIs where available, falling back to system materials on older OS versions.

---

## Build & run

```bash
# Open in Xcode
open Lume.xcodeproj   # pick scheme "Lume", any destination

# CLI build (iOS Simulator)
xcodebuild build \
  -project Lume.xcodeproj -scheme Lume \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
  -clonedSourcePackagesDirPath ~/Library/Developer/Lume-SharedSPM
```

The project injects API secrets from a repo-root `.env` file via `Scripts/inject-env.sh`. The file is gitignored; features degrade gracefully when it's absent.

### Private DerivedData needs a shared package clone

Parallel builds (per platform, per worker, per worktree) each need their own
`-derivedDataPath /tmp/lume-dd-<label>` — the project has several DerivedData
dirs and a bare `xcodebuild` can install a stale app. **Always pair that with
`-clonedSourcePackagesDirPath ~/Library/Developer/Lume-SharedSPM`.** Without it
each private DerivedData re-clones the whole package graph — KSPlayer's FFmpeg
xcframeworks plus VLCKit's 865 MB xcframework, **6.4 GB per build dir**; eight
of them once filled `/tmp` with 65 GB. Sharing one clone dir also builds faster
and dodges the botched-checkout race that breaks multi-platform archiving.

Delete your `-derivedDataPath` dir when the task is done, or run
`Scripts/clean-build-cache.sh` (report only; `--apply` to reclaim, `--deep` to
also drop DeviceSupport, the SwiftPM download cache and idle simulators). It
deliberately keeps the two live package checkouts and the main checkout's
`.build/tools` + `.build/lefthook`, which every worktree's pre-commit hook runs
from (`Scripts/lint-tool.sh`). New worktrees: `Scripts/worktree.sh` from inside
the worktree (`--build` to also warm `/tmp/lume-dd-<worktree>`).

---

## Testing

Tests deploy to **iOS 26.4+ Simulator only** — never tvOS. Use an iPhone 17 Pro or newer sim; iOS 26.2 sims fail with a deployment-target mismatch (exit 65).

```bash
# Every invocation below takes the shared package clone — see "Private
# DerivedData needs a shared package clone" above.
SPM=(-clonedSourcePackagesDirPath ~/Library/Developer/Lume-SharedSPM)

# Full suite
xcodebuild test -project Lume.xcodeproj -scheme Lume "${SPM[@]}" \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro'

# Unit tests only
xcodebuild test -project Lume.xcodeproj -scheme Lume "${SPM[@]}" \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
  -only-testing:LumeTests

# UI tests only
xcodebuild test -project Lume.xcodeproj -scheme Lume "${SPM[@]}" \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
  -only-testing:LumeUITests
```

Every test `ModelConfiguration` must set `cloudKitDatabase: .none` — `@Attribute(.unique)` models + the default `.automatic` crashes on entitled simulator hosts.

---

## Performance testing

Benchmarks live in their own target (`LumePerformanceTests`), scheme
(`LumePerformance`), test plan (`Performance.xctestplan`) and build configuration
(**Benchmark** = Release + `ENABLE_TESTABILITY`). They are *not* in the `Lume`
scheme, so a normal `xcodebuild test` never runs them.

```bash
Scripts/run-performance-tests.sh                    # whole suite + measurements
Scripts/run-performance-tests.sh ParsingBenchmarks  # one suite
```

- Never benchmark in Debug — `-Onone` makes parser/import numbers fiction. That's
  what the Benchmark configuration exists for.
- Store benchmarks use **on-disk** containers (`PerfStore`); in-memory skips
  SQLite, the very cost being measured.
- **`context.save()` is ~90% of the *Xtream* import.** That figure is from a
  282,288-row Xtream catalog of series shells; it does not describe the m3u cold
  path, where 86% of the entries are episodes. There the biggest single item was
  wiring `Episode.series` through the initializer instead of assigning it after
  `context.insert` — 64% of the whole import.
- **Four knobs were measured at under 6%** — `batchSize` (500/2k/10k/50k all
  within noise), the 11 `#Index` groups on `Movie`, `@Attribute(.unique)`, and
  the per-batch existing-row lookup. On a 178k-row harness that no longer
  exists; only the existing-row lookup has been re-verified at 1.5M rows. Don't
  re-derive them; `LumePerformanceTests/README.md` carries the numbers.
- **`M3UColdImportBenchmarks` is the end-to-end one** — it drives the real
  `ContentSyncManager.syncPlaylist` over a provider-shaped `file://` playlist,
  with clock, peak RSS and every m3u signpost in one pass.
- Fixtures are generated per run from a fixed seed (`PerfFixtures`), never
  committed.
- App-defined phases are named once in `Services/Diagnostics/PerformanceSignposts.swift`
  (`Perf.begin`/`Perf.end`). Those names are a contract with `SignpostBenchmarks`
  and feed Instruments' Points of Interest lane — rename one and update both.
- Field layer, in the shipping app: `AppPerformanceMetrics` (MetricKit; compiled
  out on tvOS) and `PlaybackQoE` (join time, rebuffer ratio, exits before video
  start, engine fallbacks). Both surface in the exported diagnostic report.
- `PlaybackQoE` flushes to `UserDefaults` at session boundaries only — never
  periodically, which is what used to hitch KSPlayer.

See `LumePerformanceTests/README.md` for baselines and why there is no CI gate.

---

## Architecture

```
Lume/
├── LumeApp.swift            App entry + SwiftData containers
├── Models/                  SwiftData @Model types (Playlist, LiveStream, Movie, Series, …)
├── Services/
│   ├── Network/             XtreamClient, M3UClient, TMDBClient, MDBListClient, TraktService
│   ├── Sync/                ContentSyncManager (background catalog indexing + enrichment)
│   ├── Player/              PlayerSettings, PlayerHistory, NextUp resolver
│   ├── Diagnostics/         Perf signposts, PlaybackQoE, MetricKit subscriber
│   └── Images/              ImageCache, ImagePipeline (CachedAsyncImage is a view: Views/Components/Images)
└── Views/                   SwiftUI, platform-adaptive
    ├── Home/                Hero carousel, rails, tvOS fold
    ├── Player/              Engine wrappers + unified overlay
    ├── Components/          Shared building blocks, grouped: Cards, Cast, Compat, Detail, Images, Library, Playlists, Status
    └── …
```

### Where a view goes
- A view lives in its feature folder until a **second** feature uses it, then it
  moves to `Views/Components/<group>/`. A component only one feature uses moves
  back into that feature.
- Screens don't count: one feature opening another's screen
  (`FullScreenPlayerView`, `MovieDetailView`) is navigation, not reuse.
- A doc comment that only *mentions* a type ("matches `HomeRow`'s heading") is
  not a use.
- A shared component gets its own file, not a slot in a feature's grab-bag file.
- The app is one module, so nothing flags a cross-feature reference. Placement
  is a review concern. Moves are free: no imports to fix, and `Lume/` is a
  synchronized folder, so the pbxproj doesn't change.

Three separate `ModelContainer`s:
- **Catalog** (`default.store`) — local-only, what all `@Query` bindings target
- **CloudKit mirror** (`CloudUserData.store`) — user state (profiles, watch progress, favorites); never bind `@Query` against this container
- **Lume Cloud mirror** (`LumeCloudUserData.store`) — the same mirror models (minus `SyncedBackendChoice`) plus the transport's bookkeeping (`LumeCloudRecordState`, `LumeCloudSyncMeta`); local-only (`cloudKitDatabase: .none`, outside the app group), never bind `@Query` against it either

---

## Key patterns & gotchas

### Swift concurrency
`SWIFT_DEFAULT_ACTOR_ISOLATION=MainActor` is set project-wide. Value types and DTOs used by `nonisolated` callers must be explicitly marked `nonisolated` (type + every extension).

### SwiftData
- Enrichment saves run on a **background** `ModelContext` (`ContentSyncManager.enrich*`) — not the view context.
- Main-thread saves during playback stall KSPlayer every ~5 s. Buffer to `UserDefaults`; flush at playback boundaries.
- Never read a whole catalog or guide table through one `ModelContext`. It keeps every row it handed out, and neither `enumerate(_:batchSize:)` nor `propertiesToFetch` changes that: 56k channels cost 232 MB, and an Apple TV ends the app instead of swapping. Use `PagedRead`.
- A background guide refresh waits while a player covers the app (`EPGSyncService.mustWaitForPlayer`). Sync Now doesn't. A Mac player in its own window and the tvOS guide preview don't count; the preview pauses for the refresh.
- `PlaylistDeletion` helper must be used for any playlist removal (UI **and** iCloud reconcile) — `Movie`/`Series`/`LiveStream` have no cascade relationship to `Playlist`.
- The reconciler after `switchProfile` rebuilds the dropped content shadow — don't remove that pass; optimize the fetch predicate instead.

### Search
- `SearchText` (`Lume/Services/Search/`) is the one normaliser for name filters: fold, word split and per-word match. Every name filter uses it (main Search, Multi-View picker, Content/Channel Management, category, language and team pickers); a new filter over typed text uses it too, not `localizedCaseInsensitiveContains` or a `.current`-locale fold. Fold the query once per filter pass, not per row.
- The word list (`SearchVocabulary`, `SearchVocabulary/words.bin` in `AppDataDirectory`) is a rebuildable file, never SwiftData and never `UserDefaults`. `SearchVocabularyService` builds it off-main through `PagedRead`; a missing, old or corrupt file means "no list", and search still works without it.
- Search fetches never `sortBy`: SQLite would scan the whole table. Fetch ids with a `fetchLimit` and rank the hydrated rows in memory (`SearchRank`).
- Typo tolerance is the main search only, and only when the exact passes find fewer than 10 results: with duplicate titles grouped, a title counts once however many copies matched (`SearchFetcher.resultCount`). At most 10 typo results in total, dealt to movies, series and live in turn (`SearchTypoBudget.shares`) so one type can't hide another. The fetch reads up to the cap per type and `SearchResultMerge` shares it out after ranking; grouped, the cap counts titles, after dedupe. The Multi-View picker and the in-memory filters stay exact (accents and punctuation still ignored).

### iCloud sync
- Guard reconcile against `LocalCatalogReadiness`; an empty `default.store` would push mass deletions to CloudKit.
- `UserProfile` must be deduped on every reconcile (not just launch) — fixed-id default profiles multiply per device in CloudKit.

### tvOS-specific
- `Color.accentColor` resolves to white on tvOS — never use it for fills/tints.
- `.onMoveCommand` runs inside the focus engine's animated context; defer layout mutations with `Task { }`.
- Full-width focus targets needed for vertical navigation — a narrow target won't catch "down" from a full-width section.
- `@FocusState` must not drive layout sizing in the hero fold — use `TVHomeScreen`'s `ScrollTargetBehavior`.
- An Apple TV lets the app write only to `Library/Caches` and `tmp`. Files saved to Application Support are silently lost, and the simulator doesn't enforce it. Keep small files of our own in `AppDataDirectory`.

### KSPlayer
- Hardware decode requires **both** `asynchronousDecompression = true` **and** `hardwareDecode = true`; `async` defaults to `false` → silent software decode → frame drops on tvOS.
- Never call `layer.prepareToPlay()` on a running session — use `player.replace()` (`rebuildStream(on:)`) to avoid a UAF crash.
- Frozen image + healthy audio on live TV = MPEG-TS 2³³ clock wrap; fixed by the `noteClockDrift()` watchdog.

### LumeEngine (4th engine)
- Our own FFmpeg 9 engine, developed in the sibling repo [`bilipp/LumeEngine`](https://github.com/bilipp/LumeEngine) and referenced as a **local** SPM package at `../LumeEngine` — a clone without that sibling (and its FFmpeg xcframework built once) will not resolve. It has its own `AGENTS.md` and a `PLAN.md` that is authoritative for engine design.
- App-side wiring only lives here (`Lume/Views/Player/LumeEngine*.swift`); demux/decode/render/sync bugs are engine-side. Decide which side a bug belongs to *before* editing.
- Second in `PlayerEnginePriority.defaultOrder` (first on visionOS). Declared after the original three in `PlayerEngineKind`, so a stored priority list that predates it gets it appended at the end — a list the user saved is never reordered.
- The engine never retries on its own schedule: reconnect/backoff, engine fallback, and overlays stay Lume's job. If a fix would add retry policy to the engine, it belongs here instead.

### AetherEngine (5th engine)
- Third-party FFmpeg engine ([superuser404notfound/AetherEngine](https://github.com/superuser404notfound/AetherEngine)), remote SPM pinned to an **exact** version in `LumeAetherBridge/Package.swift`, the only place that names it. Lume never imports it directly: the in-repo local package `LumeAetherBridge/` (dynamic library, library evolution) is the only importer (`internal import AetherEngine`) and exposes a small Lume-facing API (`LumeAetherLoadRequest`, `LumeAetherSession`). That keeps Aether's FFmpeg modules and symbols out of Lume's image, apart from KSPlayer's FFmpegKit `Libav*`.
- Linked to the **Lume app target only**, `platformFilters = (ios, macos, tvos)` — never LumeTopShelf/LumeWidgets, never `AetherEngineSMB`. **visionOS is excluded**: every Aether file is `#if !os(visionOS)`, and `PlayerEngineKind.isAvailable` / `.available` is the one helper both the priority UI and the fallback chain use to drop `.aetherEngine` there.
- First in `PlayerEnginePriority.defaultOrder`, so `PlayerEngineKind.defaultValue` is Aether everywhere but visionOS. Declared after `lumeEngine` in `PlayerEngineKind`, so `normalized` appends it last to a stored list that predates it.
- **Package traits stay off** (`TrueHDObjectAudio`, `DTSXObjectAudio`, `DualLayerDolbyVision`, `DolbyVisionStillReshaping`) — the licence/App Store review covered the default build only. The options they gate (object audio rendering, dual-layer DV) are never set or shown, nor are the diagnostic flags (DV on non-DV displays, panel HDR assertions, held source connection). The one exception is `maxConcurrentSourceRequests = 1` for **live HLS** (`AetherLoadPlan`): the ingest otherwise fetches four whole segments in parallel before the demuxer sees a byte, which cost ~0.5 s per zap on Apple TV. The engine keeps that ceiling per origin for the rest of the process, so VOD from the same provider also runs on one request (measured: no slower). Live HLS also sets `liveStartupGraceSeconds = 1`: 7.71.0 dropped the fastZap startup grace, and on a just-started (cold) origin the earlier first frame rebuffered ~2 s on every loopback run; not yet measured on an Apple TV.
- Options are device-local `UserDefaults` under `player.aether.*` (`PlayerSettings.Aether`), never synced. *Upscale 1080p Video* (`upscalesFullHDVideo`) is off by default because it moves every SDR 1080p title onto the software path (on tvOS, Atmos then plays as its decoded bed); *Untagged 10-bit Video* (`untaggedVideoColor`) only touches 10-bit streams that declare no colour at all. `AetherEngineOptions` maps them plus the media into a load request; embedded use (Multiview tiles, guide previews) is a secondary output, muted, quick startup timeout and **no display criteria** — same HDMI re-sync trap as KSPlayer's embedded tiles. The tvOS *Match Content* toggle is Aether's own (default on) and maps to `LoadOptions.displayCriteriaOwner` (`.engine` on, `.host` off, so the TV stays in the output format set in tvOS Settings); the engine's `matchContentEnabled` only mirrors the system flag and is never the switch. No preview→full-screen handoff (`GuidePreviewPolicy.supportsHandoff` is false).
- Lume keeps retry, reconnect, engine fallback, overlays and Now Playing; Aether only decodes and renders. Engine text goes through `LogRedaction`; never log URLs, headers or tokens.
- **Pause Live TV** (live timeshift) is Aether-only and uses the engine's own live DVR (`LoadOptions.dvrWindowSeconds`, `liveDVRByteBudget`), reached only through `LumeAetherLoadRequest`; KSPlayer, VLC, AVPlayer and LumeEngine stay live-only. `AetherLoadPlan` sets the window for full-screen primary live only: never embedded loads (Multiview tiles, guide previews), secondary outputs, VOD/catch-up, or the `nativeRemoteHLS` bypass. Its length is device-local `player.timeshift.windowMinutes` (`PlayerSettings.Timeshift`, never synced; 0/15/30/60/120, default 0 = Off = live-only, so a fresh install records no window until the viewer picks a length). The byte budget is 1 GiB on tvOS, 2 GiB elsewhere, and the engine applies `LoadOptions.liveDVRByteBudget` to the **software** route only (its packet ring, still capped at a quarter of free space). The native loopback route keeps to it only under a capacity lease: after every live load with a window, `TimeshiftDiskLeaseRenewer` (`AetherEngineCoordinator+Timeshift`, an app-owned `Task`) samples free space on the temporary volume (`volumeAvailableCapacityForImportantUsage`; plain `volumeAvailableCapacity` on tvOS, which has no other) and calls `LumeAetherSession.renewLiveDVRLimits` (budget, 256 MiB free-space floor, 60 s lease): every second until the session takes it (`.notReady`: the engine refuses a lease before the session is ready; at most 30 tries), then every 20 s. Every zap, reload, fallback and teardown cancels it; the in-place live-source retry keeps it. The software route takes no lease (Lume never sets `softwareDVRRetention`; `renewLiveDVRLimits` returns `.routeDoesNotLease` there), so its ring is capped only by `liveDVRByteBudget` from the load (engine-clamped to a quarter of free space), and the renewer drops to the 20 s cadence on that result rather than retrying every second, which still picks up a later switch to the native route. Not enforced: until the first lease is taken the native route runs on the engine's default (min(2 GiB, a quarter of free space)); the ceiling counts segment payload only, not init/subtitle data, muxer staging or AVPlayer's buffers, and the pinned playback payload may exceed it; a lease that lapses withdraws the rewind history rather than trimming it. The engine checks the lease every second on the `systemUptime` clock, which keeps counting while the app is suspended, so the renewer cannot wait for the return: when the player's background pause sends the app towards suspension (iOS without PiP, tvOS), it renews at once from the last free-space sample with a lease that outlasts the rest of the window plus 60 s (`TimeshiftDiskLease.leaseDuration`), and goes back to the 60 s lease with a fresh sample as soon as the scene returns; PiP keeps the 60 s lease. So a lease lapses only when no sample or renewal is possible. On iOS a windowed live load also sets the engine's `retainsVideoPipelineWhenBackgrounded` (in the bridge), since the engine otherwise releases a paused pipeline, DVR included, 15 s into the background; tvOS keeps the engine's release at background entry, so the history does not survive Home there. When the scene turns active again and the engine reports `needsForegroundVideoRestore` for such an iOS windowed live session, the coordinator rebuilds it through `LumeAetherSession.restoreVideoAfterForeground(paused:)` (the engine's `reloadAtCurrentPosition`, keeping `isPauseRequested`, never a stall, QoE event or zap); the pinned engine rejoins at the live edge with a new window, so a viewer who was paused or behind live gets "Playback returned to live", and a forward-only source the engine cannot rebuild in place is retuned. The bridge never schedules renewals; Lume does. The spool lives under `tmp/aether-segments/` (engine-owned, swept at launch by `removeAbandonedCaches()`); add no cache directory of your own and never log its paths.
- Every user pause path (`togglePlay`, Now Playing/remote commands, background pause) sets `isPauseRequested`, and every resume clears it. A requested pause is not a stall: live recovery never re-plays or reconnects it, and it is exempt from the `LiveSourceRecovery` frozen-playhead verdict; user pauses and in-window seeks never count in `PlaybackQoE`. Only the in-place `retryLiveSourceRecovery()` keeps the window and the viewer's position; a zap, retune, engine fallback or quality/source switch drops it, and if the viewer was behind live, shows a short "Playback returned to live" notice. A pause that outlives the window resumes at the oldest point (`onLiveResumeClamped`, "Skipped N min").
- Timeshift UI is gated on a non-nil `timeshiftWindow` (`LiveTimeshiftState`, on `EngineControlsOverlayDriving` / `TVPlaybackEngine`), never on engine kind or `media.isLive`; `PlayableMedia.kind` stays `.live`. The state updates at ~10 Hz, so only leaf views (timeline, scrub bar) read its values; overlay bodies only check it for nil. Live skips/seeks clamp to the window (`LiveTimeshiftWindow`). Now Playing gets play/pause + skip but no seekable position, PiP stays live-style, and a cast always starts at the live edge.
- The engine keeps a movie's or episode's segments in `tmp/aether-segments/` and deletes them on `stop()`; iOS and tvOS count them as the app's data. Its default is 2 GiB per session, so `AetherLoadPlan.sessionCacheByteBudget` asks for 512 MiB (nil for a Forward Buffer above 40 segments, which the budget would cut short; ignored for live). A process killed with a session open leaves the directory behind, and the engine only sweeps it at its next load, once it is an hour old. `LumeAetherBridge.removeAbandonedCaches()` deletes every `aether-*` entry in `tmp/` at launch; those names are engine internals, so re-check them on a pin bump.
- A zap or reload replaces the running session in place (`LumeAetherSession.prepareForReplacement()`, then `load`), never `stop()` + `load`: a stop returns the TV to the menu's display mode, so every channel change re-synced HDMI twice, and a same-format zap now skips the criteria write. `stop()` is for leaving playback.
- A live source that goes quiet longer than the buffer lasts runs AVPlayer dry; AVPlayer pauses itself and the engine reports that as `.paused`, like an AVKit command. The coordinator treats a live pause the viewer didn't ask for as a stall (`AetherEngineCoordinator+LiveRecovery`: buffering UI, play re-asserted, reconnect after 20 s). Track user pause intent in `togglePlay`; a PiP window's own controls are exempt.
- A live source that stays down past the engine's own bounded reopen publishes `liveSourceReset`. Lume first retries it **in place** (`AetherEngineCoordinator+LiveSourceRecovery`: backoff 1/2/4 s, at most 3 within 60 s, `retryLiveSourceRecovery()`), which keeps the cache and the picture; it retunes only when the engine declines, the budget is spent, or the playhead hasn't moved 2 s within 20 s of an accepted retry (one 10 s extension while the engine still reports rebuffering, loading or seeking: it reconnected and is refilling). The engine never schedules that retry itself.
- Bitmap subtitles (PGS, DVB, DVD) come through `LumeAetherSession.onSubtitleImages` into `SubtitleCueModel.bitmaps`, which `EngineSubtitleCueOverlay` places on the video rect (`SubtitleBitmap.frame`: canvas width-aligned and centred, so cues under a cropped scope picture stay in the bar). The engine's own compositor draws them only in sample-buffer PiP. With *Bitmap Subtitles as Text* on (`player.aether.bitmapSubtitleText`, off by default, never on embedded loads) the engine republishes each cue with what Vision read in it, and `SubtitleCueModel` shows the cues as one text caption in the viewer's subtitle style instead of pictures. That happens only when every cue on screen was read at `SubtitleBitmap.minimumTextConfidence` or better; otherwise all of them stay pictures.
- The engine scrubs the credential shapes it knows; per load, Lume registers the rest with `EngineLog.registerSecret` (`AetherLogSecrets`: URL userinfo, the short Xtream `/{user}/{password}/{id}` layout, the user name of the long `/live|movie|series|timeshift/{user}/{password}/…` layout, every header value and its token) and releases them at the next load or teardown. A rejected TLS certificate (`sourceCertificateRejected`) maps to `.unsupported`, so it falls back instead of reconnecting to the same refusal.
- Licences: AetherEngine LGPL-3 + App Store exception; FFmpegBuild LGPL 2.1 (no `--enable-gpl`/`--enable-nonfree`, dynamically linked); libdovi MIT. Notices live in `CreditsInfo.swift`. macOS needs `com.apple.security.network.server` for Aether's loopback HLS server; iOS/tvOS reuse the existing `NSLocalNetworkUsageDescription`.
- LibDovi's static `Dovi.xcframework` ships `Headers/module.modulemap` at the slice root, as does LumeEngine's `FFmpeg.xcframework`; Xcode copies both into `Products/<config>/include/`, which fails with "Multiple commands produce …/include/module.modulemap". One of them has to nest its module map in a subdirectory.

### Recording servers (DVR): LumeRecorder + Dispatcharr
- Recording-server support talks to our own self-hosted server, developed in the sibling repo [`bilipp/LumeRecorder`](https://github.com/bilipp/LumeRecorder). Its zero-dependency client is referenced as a **local** SPM package at `../LumeRecorder/Kit` (product `LumeRecorderKit`, static, link-only) — a clone without that sibling will not resolve.
- Never edit the Kit from this repo. If its API is insufficient, change it in LumeRecorder and pair the commits.
- App code talks to the `RecordingServerBackend` protocol (`Lume/Services/Recording/`) in app-side types (`ServerRecording`, `RecordingID`, `RecordingPlayback`, `RecordingServerCapabilities`); Kit DTOs stop at `LumeRecorderBackend` (mappers in `RecordingServerTypes+LumeRecorder.swift`). Two implementations, `LumeRecorderBackend` and `DispatcharrBackend`, picked by `RecordingServerKind` in `RecordingServerEndpoint.makeBackend()`; each owns its own `URLSession`. Clients never retry — don't wrap POST/DELETE in retry helpers. UI hides rows per `capabilities` (disk status, active limit, code pairing, device revoke, read-only), never per kind.
- **One server at a time**: `RecordingServerConfigService.savePairing` forgets every other server, whatever its kind. LumeRecorder unpair still revokes; removing Dispatcharr only forgets the config.
- `RecordingID` for LumeRecorder is `uuid.uuidString`, so `recordingProgress.<uuid>` keys stay byte-identical — never change that mapping.
- The paired server is `SyncedRecordingServer` in the **CloudKit** schema (token is `.allowsCloudEncryption`); recordings themselves are never stored in SwiftData. `CD_SyncedRecordingServer` must be deployed to CloudKit **Production** before release.
- Stream URLs, playback grant URLs and tokens never go into logs or diagnostic exports.

#### Dispatcharr
- Second backend: `DispatcharrBackend` over `Lume/Services/Network/DispatcharrClient.swift` (own ephemeral session, 15 s/30 s). `LumeTests/Fixtures/Dispatcharr/README.md` records the verified API behaviour (padding, statuses, playback auth) — read it before touching either.
- **No schema change**: a Dispatcharr row reuses `SyncedRecordingServer.token` for a JSON-encoded `DispatcharrCredential` (`apiKey` or `login(username:password:)`). LumeRecorder rows keep `token` byte-identical; `kindRaw`/`token`/`serverID`/`deviceID` are never renamed.
- Auth is `X-API-Key`, or a Bearer JWT minted from the stored login and cached **in memory only** (`DispatcharrTokenCache` actor, refresh before re-login; the login endpoint is throttled to 3/min — never log in per request). A 401 may refresh the token but never replays a POST/DELETE. Lume never generates or revokes API keys.
- `serverID` is derived (`RecordingServerIdentity.uuid(kind:host:port:user:)`, SHA-256 of kind + host:port + user or key hash) so CloudKit dedupe converges across devices; `deviceID` is nil. Default port 9191.
- Record is offered only for channels of playlists served by the paired host:port (`DispatcharrChannelLocator`): Xtream `streamId` and XC-style `/live/…/<id>` are the channel id; `/proxy/ts/stream/<uuid>` resolves through one unpaginated channel list per refresh (`DispatcharrChannelDirectory`, memory only). Anything else hides Record — no per-row network.
- Dispatcharr owns padding: Lume sends exact programme times plus `custom_properties.program` and `lume_source_ref` (a fixed-duration record-now sends no `program`, so it isn't padded); the server stores padded times, so match pending/active recordings on `program` times (`ServerRecording.programmeEnd`), never equal top-level times. Cancel scheduled = DELETE, stop running = POST `/stop/` (keeps a partial file), delete finished = DELETE.
- View-only accounts (from `users/me` `user_level`/`dvr_access`) are read-only: library + playback, no write actions. Unattributed recordings (no `lume_source_ref`) show in the library but are hidden from restricted profiles.
- Engine policy (`PlayableMedia.unsupportedEngines`): Dispatcharr recordings skip AVPlayer (finished files are MKV), and skip VLC unless the playback carries a Bearer JWT that `DispatcharrPlaybackAuth` folds into `?token=` (password sign-in only — the endpoints never take an API key in the query). Excluded engines are filtered before playback, not counted as QoE fallbacks. Progress keys are `dispatcharr-<serverID>-<id>`.
- `users/me` returns the user's API key in plain text — never log or export that body, nor keys, JWTs, passwords or playback URLs.

### Philips Hue light sync (tvOS only)
- Lume Pro feature (`PremiumFeature.hueSync`), compiled for tvOS only. `HueSyncController.shared` drives one Hue Entertainment area. It pairs over CLIP v2 HTTPS (`hue-application-key`, the bridge's self-signed cert trusted through `HueTrustDelegate`) and streams HueStream v2 over DTLS 1.2 PSK (Network.framework, UDP 2100, suites 0x00A8 + 0x00A9) at ~50 Hz from a 20 ms tick.
- Frames come from the engine through `HueFrameSource`: KSPlayer (KSMEPlayer pixel buffer, `HuePlayerItemTap` for KSAVPlayer), AetherEngine (the same `HuePlayerItemTap` on the bridge's `LumeAetherSession.nativePlayer`; its software path, which every interlaced live channel takes, through `displayedSoftwareFrame()` off the sample-buffer layer) and LumeEngine (`PlayerSession.videoSamples` / `VideoSampleTap`, engine-side). AVPlayer and VLC report `UnsupportedHueFrameSource`. Sources detach their tap and re-attach lazily on the next `latestFrame()`. Multiview routes the tile with the sound (`HueSourceRouter`).
- **The bridge does not restore the lamps when a stream ends**; they keep the last streamed colour. Before `start`, Lume snapshots the area's lights and persists the snapshot (`hue.restoreSnapshot`). It restores and clears the snapshot on stop, and at launch if a crash left one behind. Streamed colours never reach the CLIP `light` resources (they keep reporting the pre-stream state), so restore always sends each light's whole captured state; never diff against what the bridge reports. A start the bridge refuses (area in use by another app) leaves the lamps and any leftover snapshot untouched. No retries.
- `stop()` is for leaving the player (it drops the source). Backgrounding and intensity Off use `suspend()`, which keeps the source so the session can resume.
- The application key and clientkey live in the Keychain (`HueCredentialStore`), device-local and never synced. The bridge host, bridge id and area id live in `hue.*` `UserDefaults`, which `DebugLogExporter` excludes. Keys, the bridge id/IP and area ids never go into logs or exports.

### Chromecast (Google Cast)
- iOS/iPadOS only. `GoogleCastDynamic` (google-cast-ios-sdk, exact version) is linked into the Lume app target with `platformFilter = ios` — never into LumeTopShelf/LumeWidgets. macOS/tvOS/visionOS must still build without it.
- `GoogleCastProvider.swift` is the only file that imports GoogleCast, wrapped in `#if os(iOS) && canImport(GoogleCast)` (never `canImport(UIKit)` — true on visionOS); `LumeAppDelegate` registers it under the same guard. Everything else talks to the `CastProvider` seam in `CastService.swift`, so cast logic stays pure and testable (`StubCastProvider`).
- Not a `PlayerEngineKind`: casting is a host state of `FullScreenPlayerView` (`+Cast.swift`, `PlayerCastSession`). The local engine is torn down at cast start and rebuilt via `resumeActiveMedia(at:)` when the cast ends or the receiver fails. Closing the player keeps the receiver playing; `CastProgressCommitter` commits progress headlessly when no host is attached.
- Header-auth sources (`PlayableMedia.httpHeaders != nil`), local files and recordings are never cast — `CastStreamResolver` rejects them; never move a token into a URL to make one castable.
- Receiver/content URLs, tokens and device names are never logged public; SDK text goes through `LogRedaction` (`CastStatusMapping.redactedErrorDetail`).
- The SDK is not configured under unit/UI tests or previews (`LumeApp.isTestOrPreviewHost`), and discovery starts only when the device sheet opens — no Local Network prompt at launch.

### CarPlay (iPhone only)
- Lume is a CarPlay **video** app (`com.apple.developer.carplay-video`, iOS 27+). Never `carplay-audio`: categories can't be combined and audio apps must be primarily audio. It only appears in cars that support video; the car decides when the picture may show, and while driving the same playback goes on as sound under the Now Playing template. Lume never detects "parked" itself.
- Video apps may use only the tab bar, list, grid, alert, action sheet and Now Playing templates, at most 5 deep including the root; anything else throws at runtime. Some cars show only 12 rows, so lists are capped at `min(CPListTemplate.maximumItemCount, 100)`: Recent and Continue Watching through `fetchLimit`, favourites and categories in memory after the playlist scope filter, which no predicate can express.
- All CarPlay code is `#if os(iOS)` (never `canImport(UIKit)`) and `@available(iOS 27.0, *)`; the deployment target stays iOS 18. Free, no Pro gate. Strings use `String(localized:comment:)` with comments starting `CarPlay:`; a key the rest of the app also uses keeps a comment that covers every use (`CarPlayLocalizationTests`).
- **Entitlement:** Apple grants it per app and it is not in Lume's provisioning profiles yet. `Lume/Lume-iOS-CarPlay.entitlements` is `Lume-iOS.entitlements` plus the key, used only by the Lume target's Debug `CODE_SIGN_ENTITLEMENTS[sdk=iphonesimulator*]`. Once Apple grants it (and the profiles carry it), point the Lume target's Debug and Release `CODE_SIGN_ENTITLEMENTS[sdk=iphoneos*]` and Release `CODE_SIGN_ENTITLEMENTS[sdk=iphonesimulator*]` at `Lume/Lume-iOS-CarPlay.entitlements` too; Sideload, Benchmark, tvOS, macOS and the widget/Top Shelf targets stay as they are. That switch is all that is left to do: the scene entry follows the entitlement by itself, and `Lume/Info.plist` stays as it is.
- **Scene routing:** `Scripts/add-carplay-scene.sh` (build phase *Add CarPlay scene*, after *Inject .env secrets*) declares `CPTemplateApplicationSceneSessionRoleApplication` → `CPTemplateApplicationScene` + `$(PRODUCT_MODULE_NAME).CarPlaySceneDelegate` in the **built** Info.plist's `UIApplicationSceneManifest`, for iOS only and only when the target's `CODE_SIGN_ENTITLEMENTS` carries `com.apple.developer.carplay-video`; every other plist is unchanged. The app delegate cannot route it: SwiftUI installs its own scene delegate and ignores the class `application(_:configurationForConnecting:options:)` returns, so the car crashed with "does not implement CarPlay template application lifecycle methods". No window role is declared, so SwiftUI keeps its windows, iPad multi-window, deep links and widgets (`CarPlaySceneRoleTests` reads the raw built plist). `CarPlayEnvironment` (set up in `LumeApp.init`, skipped under `isTestOrPreviewHost`) hands the scene the catalog container, the profile (unknown = child until loaded) and the premium state; the scene refreshes when they arrive, so a cold launch from the car works.
- **Content:** four tabs (Favorites, Recent, Categories, Continue Watching) from `CarPlayLibrary`, which reads on its own background context through the queries shared with the widgets (`LibraryQueries`): same playlist selection (Combined too), profile, `ContentRestriction` and free-plan locked playlists. `CarPlayTemplateBuilder` maps rows to plain content (unit-tested) before any `CP*` object exists; `CarPlayInterface` skips the update when a list's content is unchanged, so its scroll position survives. A tap re-checks every rule (`CarPlayLibrary` resolver); a failure shows a `CPAlertTemplate`. CarPlay never starts a sync, a reconcile or the sync setup.
- **Headless player:** `CarPlayPlaybackController` plays with no SwiftUI view: AetherEngine through the existing `AetherEngineCoordinator` (`isHeadless`: no PiP, no timeshift window), then once AVPlayer for HLS or a progressive file (`CarPlayEnginePolicy`, honouring `unsupportedEngines`). KSPlayer, VLC and LumeEngine never play in the car. External playback stays allowed — that is how the picture reaches the car. Stalker placeholders resolve first; Now Playing, audio session, progress (`WatchProgressWriter`, buffered, flushed at pause/stop/disconnect), live history and EPG-wait use the same helpers as `FullScreenPlayerView`. Nothing pauses car playback for a locked phone or a backgrounded app.
- **Ownership:** one stream at a time, last one wins (`PlaybackOwnership` + `PlaybackOwnershipCoordinator`). Car start closes an open phone player (progress persisted), its PiP and an active Chromecast session including the receiver; opening the phone player or Multiview with sound stops the car. Neither side clears the other's Now Playing, remote commands or audio session on teardown: `NowPlayingService.endSession(ownedBy:)` checks the owner, and `NowPlayingService` stays the only writer of `MPNowPlayingInfoCenter`. Disconnecting CarPlay stops car playback, flushes progress and releases the audio session.
- **Wording:** never tell the driver to pick up or use the iPhone ("Open Lume on your iPhone"); state the condition only ("No Channels"). Every flow must work with the phone locked, and the audio session is activated only when something is about to play.
- Never log stream URLs, tokens, or channel, category or title names (`Logger.carPlay`).

### LumeCloud (sync backend)
- Lume Cloud is the optional, end-to-end encrypted alternative to iCloud, developed in the sibling repo [`bilipp/LumeCloud`](https://github.com/bilipp/LumeCloud). Its client is referenced as a **local** SPM package at `../LumeCloud/LumeCloudKit` (product `LumeCloudKit`) — a clone without that sibling will not resolve. `../LumeCloud/spec/PROTOCOL.md` is normative for the wire format, logical keys and payload fields.
- Never edit the Kit from this repo. If its API is insufficient, change it in LumeCloud and pair the app↔Kit commits. The only files written there from here are the generated `spec/vectors/` (`LumeCloudVectorExportTests`, `LUME_EXPORT_VECTORS=1`).
- The client never retries — backoff (429 `retryAfter`), reconnect and resync stay in `LumeCloudTransport`/`LumeCloudBackend` (`Lume/Services/Sync/LumeCloud/`). Don't wrap Kit calls in retry helpers.
- The server URL comes only from build config: `LUME_CLOUD_URL` in `.env` → `LumeCloudServerURL` in Info.plist (`Scripts/inject-env.sh`), read by `LumeCloudConfig`. Unset, every configuration (Debug included) talks to production (`cloud.getlume.org`). There is no UI for it.
- The `accountId` is **derived from the root key** (`LumeCloudKeys.accountId`): create with `createAccount(keys:)` (409 → `.accountExists`) and authenticate with `Credentials(keys:deviceID:)`. A recovery-key restore derives it, registers a **fresh** device UUID and wipes the Lume Cloud mirror + bookkeeping so the next pull runs from `since=0`.
- iCloud stays the default; switching (iCloud / Lume Cloud / Off) only goes through `CloudSyncCoordinator.switchBackend`, which also covers auto-join, Leave, Delete and revoke. Its mirror is the `LumeCloudUserData` container above.
- A fresh install (no stored `sync.backend`, empty catalog) runs **Off** behind the first-run sync choice (`SyncSetupView`, `status.isAwaitingBackendChoice`), with the launch gate closed; the Apple-wide record is only offered there, never followed. Automated runs skip it unless a UI test passes `-sync-setup`.
- Off writes to no mirror: a playlist deleted while Off leaves the catalog only, so it can come back from the mirror when the device rejoins iCloud or Lume Cloud (the first reconcile after a switch is a union merge).
- The `CloudSyncShadow` is **per backend** and lives in a file, never in `UserDefaults` (tvOS aborts the app at 1 MB of defaults, which the content baseline outgrew): in `AppDataDirectory` (Application Support, on tvOS `Library/Caches`), `CloudSyncShadow/cloudsync.shadow.v1.json` is iCloud, `cloudsync.lumecloud.shadow.v1.json` is Lume Cloud. The old `cloudsync.shadow.*` / `cloudsync.lumecloud.shadow.*` defaults keys are only read to migrate, and `SettingsFootprint.reclaimAtLaunch()` migrates **both** namespaces before anything else writes: the 1 MB is on the whole domain, and once it is over, tvOS ends the app at the next write that *adds* a key (the 30 s watch-progress sample, during playback). Nothing that grows with the library or the watch history goes into `UserDefaults`. The switch procedure calls `resetAll()` on the **target** namespace before the first reconcile against the target mirror — skip it and the stale baseline mass-deletes the user's data.
- **Push change detection is history-based.** Every transport `ModelContext` writes as `LumeCloudTransport.contextAuthor`; a push diffs only mirror rows other authors changed since `LumeCloudSyncMeta.historyToken`, plus dirty/pending-deletion states. A nil or expired token (first pass, `resetBookkeeping`, resync, backend switch, mirror wipe) falls back to a full diff. The token is stored only after the push succeeds. Bookkeeping writes are if-different, so an unchanged push saves nothing. The transport owns this store's history; `purgeCatalogHistory` never touches it.
- **Empty Lume Cloud mirror ≠ always store loss.** An empty mirror with synced records behind it resets the bookkeeping and pulls from 0, and pushes no tombstones for it. The exception is a mirror the user's own recorded deletions emptied (`isDeletionPending`): its tombstones push normally. A store-loss reset keeps unpushed recorded deletions, so the pull can't bring them back.
- **Undecodable records are held, never lost.** A pulled record that doesn't open (unknown type, unsupported envelope version, undecodable payload, rid mismatch) is kept on its `LumeCloudRecordState` (`isUndecodable` + raw ciphertext, version, seq) while the cursor advances; every pull retries them first, so they apply after an app update. Pushes never overwrite or delete a held rid.
- The Apple-wide handoff record is `SyncedBackendChoice` in the **CloudKit** schema (`rootKey` is `.allowsCloudEncryption`). `CD_SyncedBackendChoice` must be deployed to CloudKit **Production** before release. `SIDE_LOAD` builds never touch it (or CloudKit at all).
- No account IDs, device IDs, keys, recovery keys, pairing codes, payloads or `Bearer` credentials in logs or diagnostic exports — `LogRedaction` scrubs `Bearer`, and `DebugLogExporter` reports only backend, state, last sync/error and server type.

### Localization
String Catalogs (14 languages: ar, en, de, es, fr, it, ja, ko, nl, pl, pt, ru, tr, zh-Hans; the App Store listing mirrors them — see `ship-release`'s `references/store-metadata.json`). Run `xcstringstool sync` and include the tvOS stringsdata. Normalize `.xcstrings` with `Scripts/normalize-xcstrings.swift` (pre-commit hook) to avoid format churn.

### Pre-commit hooks (lefthook)
SwiftFormat + SwiftLint run as errors. Notable: `String(decoding:)` is banned; `redundantStaticSelf` crashes on `for x in (try? …) ?? []` — avoid that pattern.

---

## External integrations

| Service | Auth | Notes |
|---------|------|-------|
| TMDB | Bearer token (`.env`) | Metadata, artwork, trailers |
| MDBList | API key (`.env`) | IMDb / RT / Metacritic / Trakt / Letterboxd ratings |
| Trakt | Device OAuth (Keychain) | Scrobbling; no web view — works on tvOS |

---

## GitHub
Issues & roadmap: <https://github.com/bilipp/Lume/issues>
