# LumePerformanceTests

Lume's dedicated performance suite. Separate target, separate scheme, separate
build configuration — so it never slows a normal `xcodebuild test`, and so the
numbers mean something.

```bash
Scripts/run-performance-tests.sh                                  # whole suite
Scripts/run-performance-tests.sh ParsingBenchmarks                # one suite
Scripts/run-performance-tests.sh ParsingBenchmarks/testXMLTVDateParsing
```

The script builds into its own `-derivedDataPath` (`/tmp/lume-perf-dd`, override
with `LUME_PERF_DD`) and pairs it with `-clonedSourcePackagesDirPath`
(`~/Library/Developer/Lume-SharedSPM`, override with `LUME_PERF_SPM`). The pair
is not optional: a private DerivedData without a shared package clone re-clones
the whole package graph — KSPlayer's FFmpeg xcframeworks plus VLCKit's 865 MB
one, ~6.4 GB per build dir.

## Why a separate configuration

The suite builds under **Benchmark** = Release settings + `ENABLE_TESTABILITY`
(+ explicit `-O`). This matters more than anything else here: Debug is `-Onone`,
which makes the parsers several times slower than shipped code and turns every
measurement into fiction. `ENABLE_TESTABILITY` is what still allows
`@testable import Lume` against an optimized build.

`Benchmark` was added rather than reusing Release because enabling testability on
Release would change what ships. Debug, Release and Sideload are untouched.

## The layers

| Layer | Where | What it catches |
|---|---|---|
| Microbenchmarks | `ParsingBenchmarks`, `PersistenceBenchmarks`, `M3UPersistenceBenchmarks` | Parser / import regressions |
| Browse read path | `BrowseQueryBenchmarks`, `EPGQueryBenchmarks` | A browse fetch going back to scanning |
| Sports resolve | `SportsQueryBenchmarks` | The fixture→channel resolve going back to an unbounded guide scan |
| Guide refresh | `EPGRefreshBenchmarks` | A refresh going back to holding every channel or programme in memory |
| Player navigation | `BrowseQueryBenchmarks+Navigation` | A previous/next lookup going back to reading the whole list |
| Combined browse | `CombinedBrowseQueryBenchmarks` | A multi-playlist fetch leaving SQL for a per-member fetch-and-merge |
| End-to-end import | `M3UColdImportBenchmarks` | The whole production cold import, phase by phase |
| Attribution harnesses | `M3UEpisodeRelationshipBenchmarks`, `M3UExistingRowFetchBenchmarks` | Which part of an import loop the time is actually in |
| Lume Cloud push | `LumeCloudSyncBenchmarks` | The per-pass push diff or the first push of a large library getting slower |
| Hue light sync | `HueSamplingBenchmarks` | One ~50 Hz sampling tick (downscale, region average, smoothing, encode) growing into the decoder's CPU budget |
| Signpost metrics | `SignpostBenchmarks` | A named production phase getting slower |
| Field telemetry | `AppPerformanceMetrics` (MetricKit) in the app | What users actually experience |
| Player QoE | `PlaybackQoE` in the app | Join time, rebuffering, startup failures |

The last two are not tests — they run in the shipping app and surface in the
diagnostic report the user can export (Settings → Diagnostics). They are listed
here because they are the same measurement programme: the tests tell you whether
a phase regressed on your machine, MetricKit and QoE tell you whether it matters
in the field.

## The browse path has two halves

Import is not the only thing users wait on. A 284k-row catalog made every browse
interaction expensive too — 1,904 ms of SQL on a cold launch, 739 ms on a tab
switch, 1,158 ms on a single "Add to Favorites" — and none of it was covered
here, because every other file in this target measures the sync path.

`BrowseQueryBenchmarks` covers the fetches behind the Movies/Series rails, the
Live TV section gates, a category preview row and search. What makes those
regress is unusual, and worth knowing before reading the numbers: they are
one-token changes that alter **no visible row**. A `sortBy:` added back to a
bounded fetch, a dropped `fetchLimit`, `comparator: .lexical` lost to the
`SortDescriptor` default. The app still shows exactly the right content — after
scanning the whole table — so the change passes review, the unit suite and every
screenshot.

That shape needs a second, cheaper guard, because a benchmark only catches it if
somebody runs the benchmark. `LumeTests/Services/BrowseQueryShapeTests.swift`
asserts the contracts themselves — the limit is set, the probe has no sort, the
scope is in the predicate, the comparator is lexical — and runs in the normal
suite on every commit. Both halves were mutation-tested when they were written:
removing `fetchLimit = 1` from the Live TV probe moved its benchmark
0.004 s → 0.140 s *and* failed the shape test.

Two benchmarks are deliberately a matched pair. `testSearchCommonTerm` and
`testSearchRareTerm` measure the same fetch against a dense and a sparse term:
without an ORDER BY, SQLite stops the scan at the 50th hit, so the common term is
several times *faster* than the rare one. If they ever converge, a `sortBy:` has
come back.

### Forgiving search

`BrowseQueryBenchmarks+Search.swift` measures the search that folds, splits and
corrects (`SearchPlan`, `SearchVocabulary`). Each pass of a plan is another
unindexable `localizedStandardContains` scan, so a query that finds nothing pays
for every pass it holds; the number to compare against is `testSearchRareTerm`,
one full scan. The fetch benchmarks run on the same store plus 300 seeded rows at
the end of the table (`Søren Vale …`, `Lantern Harbour …`), with a word list of
the store's words and 250k invented ones (`PerfFixtures.searchWords`, seeded,
never committed), the list's cap.

- `testSearchTwoWordsAnyOrder` — "feature the": two dense needles, one pass.
- `testSearchFourWordsNoMatch` — "feature zzqxv the show": the first needle
  matches every row, nothing matches all four, no word has a correction.
- `testSearchSpecialLetter` — "soren": the folded pass scans the table empty,
  the list's spelling `Søren` finds the seeded rows.
- `testSearchTypo` — "harbuor": an empty exact pass, then a typo pass whose only
  hits sit at the end of the table. Movies only, so it measures one type's typo
  scan; a search over every type scans each wanted type up to the typo cap, since
  the cap is shared between them (`SearchTypoBudget.shares`).
- `testSearchWordListBuild` — `SearchVocabularyBuilder.run` over the store (68k
  titles, paged reads, fold, file write), pauses between pages set to zero.
- `testSearchWordListBuildAtCap` — the pure builder over ~83k three-word names
  holding 250k distinct words.
- `testSearchCorrectionsFullList` — `corrections(for:)` on a 250k-word list for
  25 words (20 with two letters swapped, 5 near nothing). Every call scans the
  whole list, since the wrong letter may be the first.

iPhone 17 Pro simulator (iOS 27.0) on an M1 Pro, Benchmark configuration,
2026-12-30, one run of the whole suite:

| Benchmark | Clock | vs `testSearchRareTerm` |
|---|---|---|
| `testSearchCommonTerm` | 0.23 ms | |
| `testSearchRareTerm` | 14.8 ms | 1.0x |
| `testSearchScopedToPlaylist` | 0.32 ms | |
| `testSearchTwoWordsAnyOrder` | 0.76 ms | |
| `testSearchFourWordsNoMatch` | 26.5 ms | 1.8x |
| `testSearchSpecialLetter` | 31.4 ms | 2.1x |
| `testSearchTypo` | 31.8 ms | 2.1x |
| `testSearchWordListBuild` (68k titles) | 2.10 s | |
| `testSearchWordListBuildAtCap` (250k words) | 0.57 s | |
| `testSearchCorrectionsFullList` (25 words) | 253 ms | ~10 ms per word |

Every query stayed under 3x the single scan, so the pass caps
(`SearchPlan.maxExactPasses`, `.maxTypoPasses`, 4 each) were left as they are.
The two extra scans the special-letter and typo queries pay are their own: one
folded pass that finds nothing, one that finds the rows. Most of the word list's
build is the paged reads, not the fold (the pure builder over more words takes a
third of it). It runs at `.utility` between syncs; a million titles would take
~30 s at this rate, and an Apple TV a minute or more.

### The player's neighbour lookups

`BrowseQueryBenchmarks+Navigation.swift` (an extension on the same class, in a
second file only because the first is at the 600-line cap) covers the two
lookups behind the in-player previous/next buttons. They belong with the browse
path because they are the same kind of query and regress the same invisible way
— but they run *during playback*, on the main actor, at every stream change,
next to a decoder being torn down and rebuilt:

- `testChannelSurfResolution` — `LiveChannelNavigator.adjacentMedia(for:offset:…)`
  for both neighbours, inside a 4,000-channel **Favorites** list, with a second
  playlist holding 4,000 favorites of its own. Favorites is the scope where the
  playlist prefix has to be in the predicate: a category id already names its
  playlist, so a category walk cannot read the wrong playlist's rows even
  without it, while a favorites walk reads both playlists' lists the moment the
  prefix leaves SQL — wrong rows, not merely slow ones.

  Recently Watched is the one scope the ring deliberately does *not* walk. Its
  browse list caps at `LiveChannelQuery.recentLimit` (50) rows across every
  playlist and drops the other playlists' rows in Swift afterwards, so a
  predicate-scoped ring caps after filtering and composes a different set of
  channels. In-player surfing fetches that same capped page and filters it the
  same way — 50 rows is affordable precisely because of the cap, and
  `LumeTests/Services/LiveChannelRecentsRingTests.swift` walks a two-playlist
  fixture step by step against the list the rail derives, so the two cannot
  drift apart again unnoticed.
- `testSeriesEpisodeResolution` — `NextEpisodeResolver.nextMedia` /
  `.previousMedia` around the finale of a 480-episode show (20 × 24, near the
  measured p99 of 279), in an `Episode` table of ~15k rows across two playlists.
  Its `ModelContext` is rebuilt inside the loop, unlike every other benchmark
  here: a `FetchDescriptor` runs its SQL however warm the context is, but a
  relationship faults exactly **once** per context, so a reused one would
  measure a walk of an already-materialized `Series.episodes` array from the
  second iteration on — precisely the cost being watched.

iPhone 17 Pro simulator, Benchmark configuration, `probeRepeats` (25) resolutions
of *both* neighbours per iteration:

| Benchmark | Clock | Per neighbour lookup |
|---|---|---|
| `testChannelSurfResolution` (4,000-channel favorites list) | 4.28 s | ~86 ms |
| `testSeriesEpisodeResolution` (480-episode show, cold context) | 1.38 s | ~28 ms |

**Read the channel number knowing what is in it**, because it is the one thing
here that a bounded query did not make cheap. The ring reads ~14 positions to
bisect for the playing channel, and every positional read re-applies the scope's
`ORDER BY` — which for `.playlist` ends in a `name` tiebreak under the default
localized comparator (`COLLATE NSCollateFinderlike`, the collation no index can
serve). SQLite therefore sorts the scope's matching rows once per read, and the
cost still grows with the length of the list. What the rewrite took out is the
*materialization*, not the sort.

Measured on the same fixture, changing one thing at a time:

| Variant | Clock (50 lookups) |
|---|---|
| Ring walk, category scope | 3.41 s |
| Ring walk, favorites scope (what ships, and what the benchmark measures) | 4.28 s |
| Fetching the whole scope and finding the index in Swift (what it replaced) | 4.09 s |

The third row is the interesting one and it is *not* an argument for going back.
It was measured on a context that had already registered every row of the list,
which is the materializing walk at its most flattering — the faulting it pays on
a cold list is exactly what does not appear there, and neither does the resident
cost of holding thousands of channels live while a decoder starts. The ordering
itself is not this file's to change either: `ContentSortOption.liveStreamDescriptors`
is the contract the browse list sorts by, and surfing must land on the row the
viewer sees below the current one. If the sort is ever made seekable, it has to
move in `LiveTVSection` and here together.

The episode lookup has the same shape on a different axis: the bounded parts (the
episode's own id, the owning playlist via `PlaylistOwner`) are seeks, and what is
left is faulting the series' whole `episodes` inverse — ~28 ms for 480 episodes,
and linear in the show's length. A long-running show is where to look if a season
change ever feels slow.

### Combined playlists

A Combined selection (#204) scopes every browse fetch to several playlists at
once. `CatalogScope` renders one member as exactly the isolated predicate, an
`id.starts(with:)` seek, and several as a `Predicate.evaluate` OR fold of those
seeks, still inside SQL. The regression this adds is a rewrite that fetches each
member separately and merges in Swift: the rows are right, the cost is one query
per member plus a main-actor merge, and for a positional read — the surf ring —
it is not even correct.

`BrowseQueryBenchmarks+Combined.swift` holds `CombinedBrowseQueryBenchmarks`, a
class of its own with its own fixture so the isolated baselines above are not
moved by rows their fetches never read. Three playlists in priority order, A and
B contributing every type and C contributing Movies only, so the movie rail folds
three prefixes while every Live TV fetch has C's channels to exclude. 15,000
movies and 6,000 channels per playlist, `added` stamps as normalised ten-digit
Unix seconds with a jitter from a fixed `SeededGenerator` seed so the members'
newest titles interleave. Generated per run, never committed.

- `testRecentlyAddedMovieRailCombined` — the Movies "Recently Added" rail
  (`MovieCollectionQuery.rowDescriptor`) over all three members. Same index walk
  on `Movie.added` as `testRecentlyAddedMovieRail`, with the three-way fold as
  the filter; asserts the 200-row page draws from every member.
- `testLiveFavoritesProbeCombined` — the Live TV Favorites `LIMIT 1` gate over A
  and B. A has no favorites and the excluded C has the most, so the fold has to
  reach past the first member, and a probe that lost its scope answers from C —
  asserted, not just timed.
- `testChannelSurfResolutionCombinedFavorites` — both neighbours of a channel in
  A and B's merged 4,000-channel favorites list, launched from Combined
  Favorites (the `LiveSurfScope` riding on `PlayableMedia`), with C's favorites
  seeded and excluded. The same list length as `testChannelSurfResolution` in
  one playlist, so the two numbers read side by side: the difference is the
  fold's cost on the walk's ~14 positional reads.

```bash
Scripts/run-performance-tests.sh CombinedBrowseQueryBenchmarks
```

No baselines are recorded yet. Record them with the script above under the
Benchmark configuration — never Debug, whose `-Onone` makes the numbers fiction
— and accept them per machine as described in [Baselines](#baselines). The
deterministic half of the guard (each combined fetch returns only member rows,
in member order, without an in-memory fallback) is
`LumeTests/Services/CatalogScopeShapeTests.swift`, on an on-disk store.

## The Sports Hub resolve is bounded, and this is the guard

`SportsChannelResolver.resolve` answers "which channels in my playlists carry
this fixture?" — the query behind every Sports card's play glyph and channel
picker. It has the same failure mode as the browse path: an unbounded
`EPGListing` scan (the shape that once froze the Guide) or a
per-channel-per-fixture blow-up would not change a single rendered row, only the
time. `SportsQueryBenchmarks.testSportsResolveOver400Channels` is the tripwire.

It seeds a 400-channel playlist whose guide names the one fixture on **every**
channel — the pessimistic upper bound, where the matcher's full token check runs
for all 400 and all 400 come back as candidates — then measures only the resolve:
the two bounded catalog fetches (candidate `LiveStream`s across all playlists,
then one `EPGListing` fetch scoped by the kickoff window *and* the candidate
channel ids, `listingDescription` left out) plus the in-Swift match. It runs on a
detached utility task off a `PerfStore.makeOnDiskContainer()` and returns
`Sendable` snapshots, so it measures the same code path the hub runs, not an
in-memory shortcut.

iPhone 17 Pro simulator (iOS 26.4), Benchmark configuration:

| Benchmark | Clock | Peak RSS |
|---|---|---|
| `testSportsResolveOver400Channels` (400 channels, all matching) | 0.043 s | 51,737 kB |

43 ms is the *worst* case — every channel a candidate and every channel EPG-named
for the fixture. A realistic playlist matches a handful, not all 400, and resolves
in a fraction of that. What this number guards is the shape: if it jumps by an
order of magnitude, pass 2's scope has come off the `EPGListing` fetch (a
time-only scan of the whole guide) or pass 3 has started re-folding channel names
per fixture instead of once in pass 1. `LumeTests/Services/BrowseQueryShapeTests.swift`
holds the matching cheap contract — that `epgCandidateDescriptor` is bounded by
both the window and the channel ids and reads `listingDescription` (a conference
programme names its games only there), and that
`candidateStreamDescriptor` excludes hidden and restricted channels in SQL — so a
regression fails a normal-suite test even when nobody runs this benchmark.

### At provider scale

`SportsResolveScaleBenchmarks` resolves 200 fixtures spread over a week against
57,000 channels sharing 7,000 guide ids, with about 210,000 listings — a large
provider and the hub's Upcoming list for someone following four US leagues. The
fixtures sit an even 50 minutes apart, so their kickoff windows merge into one
that covers the whole week: the worst case for the guide fetch.

iPhone 17 Pro simulator (iOS 26.5), Benchmark configuration, 2026-10-01:

| Benchmark | Clock | Peak RSS |
|---|---|---|
| `testSportsResolve200FixturesOver57kChannels` (cold) | 12.5-13.6 s | 145-670 MB |
| `testSportsResolveWarmCache` (same batch, cache warm) | 0.005 s | |

The warm number is `SportsChannelResolver.ResolveCache`: a resolve reuses each
fixture's answer while the restriction, picks, playlist and guide syncs and the
hidden-channel count are unchanged, so a surface re-running its `.task(id:)`, or a
second surface asking for fixtures the first resolved, costs milliseconds.

Peak memory for the cold resolve is noisy between runs (one run held at 128 MB,
later ones ranged 145-670 MB with and without the result cache); read the clock.
Measured phase by phase, matching is 0.07 s of the cold resolve. The rest is SwiftData
materializing rows: about 7.5 s for the guide rows in the window and 2 s for the
57k channels. Before the word index narrowed each fixture to the channels that
can match it, matching scored every channel against every fixture — 11.4M pairs
here, which does not finish in a benchmark run. A jump back toward that means a
fixture is being scored against channels the index should have excluded.

## The guide refresh stays flat in memory

`EPGRefreshBenchmarks` drives the production `EPGSyncManager.syncAllSources()`
over 56,713 channels and a guide of 120,000 programmes that hasn't changed since
the last refresh. No programme is written, so what it measures is the reading: the
channels to guide, the guide file against the stored listings, and the whole
listings table again to find the outdated ones.

Read the peak. The refresh starts shortly after launch, next to whatever the
viewer just put on, and an Apple TV ends the app when the two together need too
much. Both whole-table reads used to go through a single `ModelContext`, which
keeps every row it has handed out. `propertiesToFetch` and
`enumerate(_:batchSize:)` don't change that. `PagedRead` gives every page a
context of its own.

iPhone 17 Pro simulator (iOS 27.0), Benchmark configuration, 2026-12-25, both
measured passes:

| | Clock | Peak memory |
|---|---|---|
| One context per table | 5.4 s, 4.6 s | 238 MB, 85 MB |
| `PagedRead` | 4.6 s, 4.5 s | 59 MB, 59 MB |

Compare the first pass: the second runs in the same process and read far lower
before the change.

The app itself, launched with the same number of channels and a guide two days
old (96,000 programmes to write and as many to delete), peaked at 405 MB before
the change and 72 MB after it, in three runs each.

## The Lume Cloud push at 100k content rows

Every reconcile pass on Lume Cloud ends in `LumeCloudTransport.push()`. A push
decides what to send by encoding a row's canonical payload
(`LumeCloudPayloadCodec.encoded`, merged over the last synced bytes) and comparing
it with `LumeCloudRecordState.lastSyncedPayload`. `LumeCloudSyncBenchmarks` seeds
100,000 `UserContentState` rows across three profiles (fixed seed: half episodes,
a quarter movies, the rest channels, series and categories) into an on-disk Lume
Cloud store with the app's schema, and pushes into `PerfLumeCloudFeed`, an
in-process stand-in that accepts every record. There is no network in the
number, only the diff, the sealing, the 500-record batching and the bookkeeping
writes.

Once a push has succeeded it stores a history token
(`LumeCloudSyncMeta.historyToken`). The next push reads persistent history since
that token and diffs only the rows another author (the engine's reconcile, the
services) inserted or updated, plus records still dirty from a failed send. A
missing or expired token, a reset, a resync or a mirror wipe falls back to the
full diff of every row. The unchanged and 100-row cases first run one full push,
outside the measured span, so they measure the history path; the 100 rows are
edited through a plain `ModelContext`, the way the engine writes them.

**WAL Growth** is the store's `-wal` size at the end of the measured span minus
its size at the start, with the log checkpointed and truncated just before the
span (`PerfWALGrowthMetric`). Peak RSS is the process high-water mark, so the
unchanged and 100-row figures include the seeding and the first push that ran
before them.

iPhone 17 Pro simulator (iOS 26.5), Benchmark configuration, 2026-10-21:

| Benchmark | Clock | `LumeCloudPush` signpost | Peak RSS | WAL Growth |
|---|---|---|---|---|
| `testFirstPushOf100kContentRows` (empty bookkeeping, 200 requests) | 64.2-66.8 s | 66.0 s | 1.0 GB | 0-6.8 MB |
| `testUnchangedPushOf100kContentRows` (nothing changed, 0 requests) | 0.029-0.043 s | 0.034 s | 376 MB | 0 kB (one of 5 runs: 1.2 MB) |
| `testPushOf100ChangedOf100kContentRows` (100 rows, 1 request) | 0.062-0.106 s | 0.085 s | 378 MB | 0.5-1.9 MB |

Before history-based change detection the unchanged pass read and re-encoded
every row and rewrote `isDirty` on each bookkeeping row, whether it changed or
not: **20.6-20.9 s** (signpost 21.1 s) and a WAL of about 19,400 pages
(**about 76 MB**) per pass, on the same simulator. Two changes took it to
34 ms: bookkeeping fields are only assigned when their value differs, so an
unchanged pass leaves the context clean and skips the save, and history narrows
the diff to the rows that changed. Both cases assert `encodedRows`: 0 for the
unchanged pass, exactly 100 for the 100-row one. A rise in either means the
push is diffing rows history did not name, and the clock follows within one
run.

The first push is the cost of joining with a library this size and remains a
full diff. It measured 48.2-50.9 s before this change and 64-67 s after; it
was not profiled across the two runs, so treat that gap as unexplained. A phase
split taken on a later run: about 13 s building the 100,000 upserts (encode and
seal), then the 200 requests, where each per-request save of about 0.1 s
(saved per request so a failure keeps what earlier requests applied) is spent
on a context holding 200,000 registered models, and the first save also writes
the 100,000 new bookkeeping rows. The history purge after the first push takes
about 1.8 s.

## The Hue sampling tick

While Philips Hue sync is on (tvOS), `HueFrameSampler` runs one tick about 50
times a second on its own queue, beside the decoder: a `VTPixelTransferSession`
pass from the decoded frame to a 32 × 18 BGRA grid, the channel-region
averages (with the letterbox scan), smoothing, the intensity curve and the
HueStream encode. `HueSamplingBenchmarks` drives `HueFramePipeline` directly
with fixed-seed synthetic 1080p frames from `PerfFixtures.hueFrames` (16 × 9
colour blocks, letterbox bars on every second frame, IOSurface-backed):

| Benchmark | Input |
|---|---|
| `testTick1080pBGRA` | BGRA, Rec. 709 |
| `testTick1080p420v` | 8-bit 4:2:0 video range, Rec. 709 |
| `testTick1080pX420HDR` | 10-bit 4:2:0 tagged BT.2020 / PQ, so the transfer tone-maps |
| `testTickPrescaledGrid` | LumeEngine's pre-sampled grid: no downscale |

Each measured block is 500 ticks (10 s of playback) over eight rotating
frames; divide the clock by 500 for one tick. The pipeline is built and warmed
outside the measured span, so the `HueDownscale` / `HueMap` / `HueEncode`
signpost metrics read one warm tick each. At 50 Hz the budget is 20 ms per
tick; anything above roughly 1 ms is CPU taken from the decoder. No baseline
is recorded yet: the simulator's VideoToolbox is not the Apple TV's, so the
number worth keeping is one from a device (see "Tracing a real Apple TV").

## The parser microbenchmarks, and the offset-less XMLTV win

`ParsingBenchmarks` is the cheap microbenchmark layer — no store, just the parser
and DTO code over generated input. The Sports Hub touched exactly one line of it:
XMLTV timestamps that omit a UTC offset now parse on the hand-rolled fast path
(as UTC, per the DTD) instead of falling through to the `DateFormatter`.

iPhone 17 Pro simulator (iOS 26.4), Benchmark configuration:

| Benchmark | Clock | Peak RSS | Iterations |
|---|---|---|---|
| `testXMLTVDateFastPathParsing` (offset-bearing) | 0.010 s | — | 100,000 |
| `testXMLTVDateOffsetLessFastPathParsing` (**new**) | 0.010 s | — | 100,000 |
| `testXMLTVDateFallbackParsing` (nil, ICU still runs) | 0.145 s | — | 2,000 |
| `testM3UParse120kEntries` | 0.747 s | 53,073 kB | 120k entries |
| `testM3UClassification` | 0.225 s | — | 120k entries |
| `testM3UExtInfAttributeScan` | 0.136 s | — | — |
| `testXMLTVParse120kProgrammes` | 0.464 s | 57,491 kB | 120k programmes |
| `testXtreamVODStreamDecoding` | 0.478 s | 116,594 kB | 50k movies |

The two date rows are the point. An offset-less stamp costs the same **0.010 s
over 100,000 parses** (~0.1 µs each) as a canonical one — versus the fallback's
**0.145 s over 2,000** (~73 µs each). That is the ~600–700× the offset-less path
used to pay, twice per programme, *and* it got `nil` back and dropped the
programme silently. Providers whose XMLTV omits offsets are common enough that the
Sports Hub's EPG matching depends on those programmes existing at all, which is
why the fast path was widened before any sports code shipped.

## Signposts are the load-bearing part

`Lume/Services/Diagnostics/PerformanceSignposts.swift` names every phase we have
ever had to profile by hand. One `Perf.begin`/`Perf.end` pair buys three things:

1. A Points of Interest lane in Instruments (phase boundaries, not just stacks).
2. `XCTOSSignpostMetric` measurements of *production* code, by name.
3. `os_log`-based timing in the field, via the debug log exporter.

The names in `PerfSignpost` are a contract with `SignpostBenchmarks` — rename one
and its benchmark fails with "no samples" rather than silently measuring nothing.
`testSignpostNamesAreUnique` guards against two phases colliding on one name.

## Fixtures are generated, never committed

`PerfSupport.swift` writes the m3u playlists, XMLTV guides and Xtream JSON each
run, from a fixed-seed LCG. A 600k-entry playlist is ~60 MB; the repo carries the
generator instead (same reasoning as the gitignored `ExampleData/`). Fixed seed
matters: a fixture that changed between runs would be indistinguishable from a
regression.

Sizes are a compromise between representativeness and a suite that finishes in a
few minutes. When chasing a specific regression, raise `entryCount` locally —
don't commit the raise, or every future baseline shifts.

### The m3u fixture shape changed with the catch-up feature (issue #203)

The catch-up branch moved the parser **and** the fixture in the same change, so
`testM3UParse120kEntries` numbers do not compare across it without care. The
same goes for `testM3UExtInfAttributeScan`, whose input line gained the three
catch-up attributes. The parser-microbenchmark table above predates both
changes.

When this was measured (below) the parse loop was still the synchronous one;
the branch was later rebased onto the streaming `parseStreaming` reader. That
rewrite left `parseExtInf` and the attribute scan byte-identical to commit
`76044b6`, which is the code the comparison isolates, so the verdict carries
over. The absolute times do not: they are from before the streaming reader.

What changed in the fixture: `PerfFixtures.writeM3U` now appends
`catchupAttributes(index:)` to every live entry — a `switch index % 12` whose
cases 0–5 emit an attribute block and whose default emits nothing, so roughly
half the live entries carry catch-up attributes and the other half exercise the
lookup-misses. It is keyed off `index` rather than the LCG on purpose: the draw
sequence, and therefore the live/movie/series mix, is byte-identical to before.
`reserveCapacity` went `entryCount * 180` → `* 200` to keep generation
realloc-free.

Measured at 120k entries: **20,364,387 B (169 B/entry) before,
21,557,041 B (179 B/entry) after** — 5.9% more input. `assertFixtureIsSubstantial`'s
floor moved 5 MB → 18 MB in the same change; the point of the raise is that the
old 5 MB floor was so far below the real size that a generator dropping an entire
attribute block would still have passed it. Note the old-shape fixture is
*20.4 MB*, i.e. still above the new 18 MB floor — the floor does not encode the
new shape, it just stopped being useless.

#### De-confounding the reported 25% regression

The fresh-eyes review measured m3u parse of 120k entries going 0.851 s →
1.067–1.421 s and attributed it to the extra per-`#EXTINF` dictionary lookups.
Because code and input moved together, that attribution could not stand as
measured. The experiment below moved them one at a time, in one process, in one
run, under the Benchmark configuration on an iPhone 17 Pro simulator.

Method: a throwaway `LegacyM3UParserExperiment.swift` in this target carried
verbatim copies of the pre-branch parser (commit `76044b6`), of the branch's
parser *as the review saw it* (before finding 7 added the display-name boundary
to `parseAttributes`), and of the shipping parser, plus an old-shape
`writeM3U`. Six cells, `XCTClockMetric`, five iterations each, five back-to-back
runs on an otherwise idle machine; medians below.

| Cell | Parser | Module | Fixture | Median |
|---|---|---|---|---|
| A | shipping | Lume | old shape | **0.954 s** |
| B | pre-branch (76044b6) | test | old shape | **1.466 s** |
| C | shipping | Lume | new shape | **0.883 s** |
| D | as-reviewed | test | new shape | 1.434 s |
| E | as-reviewed | test | old shape | 1.342 s |
| F | shipping (verbatim copy) | test | old shape | 1.233 s |

The *module* column is load-bearing and was the trap in the first pass. A
verbatim copy of the shipping parser compiled into the test target (F) runs
**29% slower than the identical source called across the module boundary into
Lume (A)** — 1.233 s vs 0.954 s. Every legacy/as-reviewed cell pays that
handicap and cells A and C do not, so a raw A-vs-B comparison overstates the
shipping parser by roughly that much. F is the control that makes the
same-module rows comparable to each other.

What the cells say:

- **Code, isolated (F vs B, same module, same input): the shipping parser is
  15.9% *faster* than the pre-branch one.** Finding 7's fix stops attribute
  scanning at the comma that starts the display name, so `parseAttributes` no
  longer walks the name of every line — which more than pays for the six extra
  dictionary lookups the feature added.
- **Fixture shape, isolated (A vs C): no cost.** 0.954 s on the old shape vs
  0.883 s on the new one; 5.9% more bytes did not make the parse slower, and
  the direction is inside the run-to-run spread either way.
- **Where the review's number came from (D and E):** only the as-reviewed
  parser reproduces it. D is 1.434 s in the test module; divided by the 1.29
  module handicap that is ~1.11 s in Lume-module terms, squarely inside the
  review's 1.067–1.421 s band. Its old-shape twin E is 1.342 s, so the fixture
  contributed ~7% of that and the attribute scan the rest.

Caveat, so nobody over-reads the table: the pre-branch parser could only be
measured as a test-module copy — swapping it into `Lume/` does not compile,
because `ContentSyncManager+M3U` and `ParsingBenchmarks` read the new
`M3UEntry` catch-up fields. Cross-module rows are therefore comparable to each
other, not to A and C. B is also the noisiest cell in the set (1.30–1.62 s
across runs); F and E are stable to a few percent.

Verdict: the 25% is not a real regression in the shipping parser — it was the pre-finding-7 attribute scan, which no longer exists; on identical input in identical module placement the current parser is 15.9% faster than the pre-branch one (F 1.233 s vs B 1.466 s), the new fixture shape costs nothing measurable (A 0.954 s vs C 0.883 s), and there is nothing here to optimize.

## Stores are on disk, not in memory

`PerfStore.makeOnDiskContainer()` creates a real store file per iteration. An
in-memory `ModelContainer` skips SQLite entirely, so it understates import cost
by roughly an order of magnitude — and import is the phase users wait minutes on.
(It also hides SQL-generation behaviour outright; a predicate crash we once
shipped only reproduced on-disk.)

Every configuration sets `cloudKitDatabase: .none`, without exception: the
catalog's `@Attribute(.unique)` models crash container load when CloudKit
mirroring is left at `.automatic` on an entitled host.

### One correctness suite needs the same treatment

The reasoning above is not only about cost. `LiveChannelNavigator.Ring` finds the
playing channel's position by **bisection**: it reads one row at a time out of an
ordering SQLite applies (`positionDescriptor`, `fetchOffset`/`fetchLimit = 1`) and
compares each row it reads in *Swift*, through `SortDescriptor.compare`. That is
correct only while the two orderings agree, and the axes on which they can part
company — a localized collation (`COLLATE NSCollateFinderlike`, which is what a
`String` key path's default comparator reaches SQLite as), SQLite's placement of
a NULL in an optional sort key, a run of rows tied on every key the sort has —
are exactly the ones an in-memory store cannot exhibit, because it evaluates the
sort in Swift as well.

`LumeTests/Services/LiveChannelNavigatorCollationTests.swift` is therefore an
on-disk suite living in `LumeTests`, not here: it measures nothing, it pins
agreement. It builds its container through `LumeTests/Helpers/OnDiskCatalogStore.swift`
— the equivalent of `PerfStore.makeOnDiskContainer()` for a target that cannot
import this one — and every expectation is derived by fetching the ring's own
scope descriptor *whole* from the same on-disk context and reading the next
index, never from a hand-written ordering, which would pin the test's guess about
the collation instead of SQLite's answer. The three cases are a name sort over
case-only, diacritic, punctuation- and digit-leading names; an 80-row run tied on
`customOrder`, `num` and `name`; and NULL/non-NULL mixes of `customOrder` under
`.playlist` and `favoriteOrder` under the Favorites scope.

The tied-run case found a real defect rather than confirming one: the tied run
used to be read once, 64 rows deep, and any channel further into the run than
that had no resolvable position — surfing from it did nothing at all, silently.
That 64 is now a page size and the run is read page by page, so it bounds a read
rather than the answer.

The default `LumeTests` helper, `makeTestContainer()`, is `isStoredInMemoryOnly:
true`. Any future navigator test whose subject is an ordering has to opt out of
it the same way, or it will pass no matter what the ring compares.

## What the import actually costs

The sync-performance work targeted one real provider: 56,713 live channels,
178,007 movies and 47,568 series — 282,288 rows and ~135 MB of JSON per sync,
which took ~4 minutes on an Apple TV 4K. Everything below was measured against
that shape. Absolute seconds are from an iPhone 17 Pro simulator under the
Benchmark configuration; the ratios are the portable part.

**`context.save()` is ~90% of it — on the Xtream path.** Decode, object
construction and the upsert lookup share the remaining tenth. That figure was
measured on the 282,288-row Xtream catalog described above, whose rows are
47,568 series *shells* and no episodes at all, and it was never re-attributed to
anything else. It does **not** describe the m3u cold path, where 86% of the
entries are episodes: there, the largest single item turned out to be neither a
`save()` nor a fetch but the `Episode` → `Series` relationship being wired
through the initializer — 83% of episode-insert time, and 64% of the whole
import (see *The m3u cold path, measured end to end* below). Read the 90% as
what it is: the Xtream refresh's shape.

### Levers that were measured and are dead

Each of these moved import cost by **under 6%** — under the run-to-run noise of a
warm laptop. Recorded so nobody spends another day on them:

| Lever | Result | Re-measured since |
|---|---|---|
| `batchSize` 500 / 2,000 / 10,000 / 50,000 | all within noise | no |
| Dropping all 11 `#Index` groups on `Movie` | 61.1 s → 60.9 s | no |
| Removing `@Attribute(.unique)` | 15.98 s → 15.83 s | no |
| Removing the per-batch existing-row lookup | 62.8 s → 62.6 s | **yes** — still cheap at 1.5M rows, see below |
| One shared context instead of a fresh one per batch | 19.68 s → 19.01 s | no |

**Read that table with two caveats.** It was measured on a standalone 178k-row
harness that is *not in the repo* and cannot be re-run, so the seconds are
internally comparable and line up with nothing else here. And it was measured on
a movie-shaped catalog: index maintenance on bulk insert is superlinear in table
size, so "6% at 178k rows" does not automatically transfer to the 1.5M-row
`Episode` table an m3u cold import builds. Treat every row without a *yes* in the
last column as **unverified for the episode-dominated cold path** — not wrong,
just never checked there.

The one row that was re-checked is the per-batch existing-row lookup, because
`importEpisodes` runs two `IN`-clause fetches of up to 2,000 ids each against
tables that grow to 1.5M rows. `M3UExistingRowFetchBenchmarks` times a single
such fetch on a fresh `ModelContext`, mean of 20:

| `Episode` rows in the table | 150k | 500k | 1.5M |
|---|---|---|---|
| Episodes, contiguous ids (the production shape) | 43.41 ms | 42.46 ms | 42.29 ms |
| Episodes, ids spread across the table | 51.39 ms | 60.13 ms | 70.18 ms |
| Series, deduped to ~60 ids | 3.61 ms | 3.74 ms | 3.76 ms |

A real batch is 2,000 consecutive file entries, so the contiguous row is what
production pays and it is **flat** — the unique index absorbs the extra tree
depth, and only the spread control grows (+37% over 10× the rows). What that
scan pays for is page locality, not table size. At ~46 ms per batch and 743
batches both lookups together are ~34 s of a full-file import, which keeps the
original "under 6%" verdict at provider scale — and that is an upper bound,
since a cold import's fetches match nothing and so never materialise the 2,000
rows these numbers include. **Do not remove the lookup** regardless of what it
costs: `@Attribute(.unique)` turns a duplicate insert into a full-row UPSERT
that resets `isFavorite` / `watchProgress` / enrichment (the bug fixed in
f12b4b1), and an m3u file repeats stream URLs.

`batchSize` stays at 2,000 as a **memory** contract, not a throughput one — which
is why `PersistenceBenchmarks` reproduces the per-batch context shape deliberately
rather than inserting in one pass.

`propertiesToFetch = [\.id]` is the other trap. It is used correctly elsewhere in
the repo (`PlaylistDeletion.swift`, `EPGSyncManager.swift`, `GenreBrowse.swift`),
but on the prune sweep's fetch it made **both** metrics worse: 13.5 s / 1,535 MB
peak against 10.6 s / 1,224 MB for the plain fetch. Partial materialisation costs
more than it saves when the following code faults the row in anyway.

`fetchLimit` + `fetchOffset` paging on the prune sweep is the most expensive trap
of the three, because it looks like the obvious fix and it half works. It does cut
memory — 746 MB down to 281 MB — but the store still walks every row an offset
skips, so the clock went **9.28 s to 99.11 s, 10.7x worse than the unbounded fetch
it replaced**. The sweep ships with keyset paging instead (`id > cursor`, sorted by
`id`, `fetchLimit` only, cursor carried from the last row of the previous page).
Keyset paging is also what makes deleting while paging sound: every deleted row
sorts at or before the cursor, so it can never displace a row a later page has yet
to see.

### Levers that did work

Dirty-checked field application (`ContentSyncManager+Helpers`, so an unchanged row
leaves the context clean and the per-batch `save()` is skipped) and a paged prune
sweep (`ContentSyncManager+Prune`, keyset paging instead of materialising the
whole catalog). Both columns are `PersistenceBenchmarks` on the
same machine, back to back, so they are comparable to each other and to nothing
else:

| Benchmark | Before | After |
|---|---|---|
| `testImportFullXtreamCatalog` (cold, 282,288 rows) | 64.30 s | 65.54 s |
| `testReimportFullXtreamCatalogUnchanged` | 58.03 s | **14.50 s** |
| `testReimport20kUnchangedMovies` | 4.59 s | **1.09 s** |
| `testPruneFullVODCatalogWithNoDeletions`, clock | 9.35 s | **2.13 s** |
| `testPruneFullVODCatalogWithNoDeletions`, peak RSS | 843 MB avg | **274 MB avg** |
| `testInsert20kMoviesOnDisk` | 4.73 s | 4.87 s |
| `testInsert20kSeriesOnDisk` | 4.64 s | 4.75 s |
| `testInsert20kLiveStreamsOnDisk` | 2.28 s | 2.34 s |

One caveat on the re-import rows, because it is easy to over-read them. The
`insertMovies` / `insertSeries` / `insertLiveStreams` helpers in
`PersistenceBenchmarks` are hand-written copies of the sync's upsert loop — they
cannot call `syncMovies`, which is network-driven — and they were given the same
per-field guards and `hasChanges` gate in the same change. So the table measures
the *shape* of the fix, on both sides, rather than production code directly. What
pins the production path is `ContentSyncFieldApplicationTests`: an unchanged
payload leaves `context.hasChanges` false, so the `save()` is skipped. If you
change `apply*Fields`, change these helpers to match or the benchmark stops
tracking reality.

A first-ever import is allowed to stay expensive — writing 282k rows means
writing 282k rows, and on an Apple TV that is still minutes. The **refresh** path
is the one that had to get dramatically cheaper, because it is the one users hit
on every scheduled sync.

A cold import is unchanged, and the per-kind 20k inserts are ~2-3% slower — the
dirty check costs a comparison per field on rows that are all new anyway. That is
the trade, and it is the right one: every scheduled sync after the first is the
refresh case.

The prune sweep's before-numbers are worth staring at: 9.35 s to delete
**nothing**, purely to establish that no row had gone away. Its cost was never
the deletes; it was materialising every row — which is also why its peak
footprint was unstable, swinging 334 / 981 / 1,215 MB across three iterations
depending on how much of the catalog SQLite had already cached. The paged sweep
is flat at 274 MB on all three. A rewrite that had only moved wall clock would
not have fixed the jetsam hazard on an Apple TV, which is why the benchmark
measures memory alongside clock.

### The m3u pipeline writes an order of magnitude more rows

The same account, fetched as an m3u file instead of over the Xtream API: 520 MB
and 1,719,199 entries — 56,858 live, 178,231 movies and 1,484,110 episodes across
~47.4k series — against 135 MB and 282,288 rows. The difference is not the
provider; it is the shape. Xtream sends 47,568 series *shells* and Lume fetches
episodes per series on demand, while an m3u file names every episode inline and
the import materialises all of them.

The per-series distribution is what any fixture has to reproduce: 1,544 distinct
group titles, a median show of 12 episodes, p99 279, and a largest show of 2,799.
A fixture of uniformly sized shows measures neither the tail nor the per-series
work that the tail is made of.

`M3UPersistenceBenchmarks` is the store side of that: `testImportFullM3UCatalog`,
`testReimportFullM3UCatalogUnchanged` and `testPruneFullEpisodeCatalogWithNoDeletions`,
at one tenth of the file's row counts with the kind mix (3% live / 11% movie /
86% episode) preserved. A tenth, because 1.72M rows per iteration is tens of
minutes; the mix, because episodes are the kind the sync spends its time on and
were previously not benchmarked at all. It is a separate file from
`PersistenceBenchmarks` only because that one is already at SwiftLint's file and
type-body limits.

The same caveat applies as to the Xtream re-import rows above, and harder. The
`insertLiveStreams` / `insertMovies` / `insertEpisodes` helpers in
`M3UPersistenceBenchmarks` are hand-written copies of `importLive` /
`importMovies` / `importEpisodes` — they cannot call them, since those are driven
by a streaming parse of a downloaded file — and their four field appliers are
copies of `applyM3ULiveStreamFields` / `applyM3UMovieFields` /
`applyM3USeriesFields` / `applyM3UEpisodeFields` in
`Lume/Services/Sync/ContentSyncManager+M3UFields.swift`, down to `num` being
assigned only on insert and the per-series hoist of the group title. **Edit them
in lockstep.** A field added to a production applier and not here leaves the
benchmark measuring a write the app no longer performs; a guard dropped there and
not here leaves it measuring a dirty check the app no longer has. What pins the
production path is `M3UFieldApplicationTests` and
`M3USeriesFieldApplicationTests`, not this benchmark.

That is not a hypothetical. `importEpisodes` moved its `episode.series`
assignment out of the `Episode` initializer to after `context.insert`, and until
the copy here was moved with it this benchmark was measuring an insert shape the
app no longer performs — one that costs ~5× the clock and ~7× the peak
footprint. The copies are back in lockstep as of that change; the numbers in the
table below are from after it.

`M3UColdImportBenchmarks` now covers the same store work through the *real*
`ContentSyncManager`, which raises the fair question of whether these
hand-written copies still earn their place. They do, for one reason: they are
the only isolated **re-import** measurement on the m3u path
(`testReimportFullM3UCatalogUnchanged`), and the cold suite's 600k import is ~3
minutes per pass against this file's seconds. Keep them for the re-import and
prune rows; reach for the cold suite for anything about a first import.

iPhone 17 Pro simulator, Benchmark configuration — one machine, one sitting, so
each column is comparable to itself and to nothing else. The *first* column is
the original PR #202 run; the *now* column is after the cold-import work on this
branch, which changed the model (`similarTMDBIds` optional) and this file (the
`episode.series` lockstep fix), so the movement is not attributable to any one
of them:

| Benchmark | Clock (then → now) | Peak RSS (then → now) |
|---|---|---|
| `testImportFullM3UCatalog` (cold, ~177k rows) | 27.02 s → 25.99 s | 248 MB → **67.5 MB** |
| `testReimportFullM3UCatalogUnchanged` | **5.21 s** → 5.75 s | 242 MB → **61.0 MB** |
| `testPruneFullEpisodeCatalogWithNoDeletions` | 0.75 s → 0.81 s | 243 MB → **62.7 MB** |

The clock is flat here while the cold-import suite's episode loop fell 5×, and
that is informative rather than contradictory: this fixture divides its ~148k
episodes evenly over 4,740 shows (~31 each), so no `Series.episodes` inverse
ever holds more than a few dozen members. The real file's tail runs to 2,799,
and the relationship cost scales with how big the inverse array gets — which is
why the shape of the fixture, not just its row count, is what
`M3UColdImportBenchmarks` and `M3UEpisodeRelationshipBenchmarks` were built to
get right.

The re-import is ~5x cheaper than the cold pass, which is the dirty check and the
`hasChanges` gate doing on the m3u path what they already do on the Xtream one.

The prune test drives the production `pruneStaleM3UEpisodes` directly rather than
the guarded `pruneEpisodes` wrapper, so it measures the sweep and not the
coverage gate in front of it — and does not write a skip counter into
`UserDefaults` as a side effect. Its seen-set is the `Set<UInt64>` of
`M3UIdentity.hash64` the import actually builds; the id set it replaced cost
+337 MB resident, held live across the whole import and all four sweeps.

Neither benchmark is where an episode regression gets caught in a normal test
run, though. That is `M3USyncTests`, in `LumeTests`: alongside the 100k
live-and-movie playlist it now syncs an episode-only playlist of ~3,000 shows
with uneven per-show counts end to end through the real `ContentSyncManager`,
under the same bounded-time assertion. The old scale test had zero episodes in
it, so the path that is 86% of a real file was the one path with no scale
coverage at all.

### The m3u import's other half is not SwiftData

On the Xtream side `save()` is ~90% of the import. The m3u side has a second half
that is pure CPU and resident memory, and it was bigger than anything SwiftData
was doing per row. All three numbers are against the real 520 MB / 1,719,199-entry
file:

| Cost | Before | After |
|---|---|---|
| Season/episode regex, per import | ~75 s | ~21x cheaper |
| The four seen-id registries, resident | +337 MB | ~19–33 MB |
| `M3UParser` peak RSS | 502 MB | 10 MB |

**The regex was compiled 1,719,199 times, and then again 1,484,110 times.**
`M3UClassifier.episodeInfo` declared its pattern as a literal inside the function
and matched with `name.range(of:options: .regularExpression)`, which builds an ICU
matcher per call — ~40 s over the file. Then
`ContentSyncManager.cleanEpisodeTitle` ran the *identical* pattern a second time
over every one of the ~1.48M names `classify` had just matched, only to derive the
episode title: another ~35 s. Roughly 75 s of CPU burned before a single row is
written. The fix is a hoisted `NSRegularExpression` built once, plus threading the
match range out of `episodeInfo` so the title comes from the match that already
happened. Same ICU engine, same pattern, same first-match semantics — a
differential over all 1,719,199 real names found **0** mismatches. Do not
"improve" it into a hand-rolled UTF-8 scanner: ICU's `\b` is Unicode-aware where
an ASCII scanner's is not, and provider names in this file are dense with
superscript decoration (`ᵁᴴᴰ ³⁸⁴⁰ᴾ`). `cleanEpisodeTitle` itself is unchanged —
Xtream and Stalker still call it.

**The seen-id registries were 337 MB of `String`.** The four `Set<String>` in
`M3UImportState` are built during the import and read by the sweeps, so they were
held live across the whole run *and* all four sweeps; `seenEpisodeIds` alone was
~292 MB, because a 78-character id is past Swift's 15-byte small-string form and
so is a separate heap allocation per entry. They are now `Set<UInt64>` of
`M3UIdentity.hash64` (FNV-1a 64, deterministic across launches — never `Hasher`,
whose seed changes per process), and each set is released the moment its own sweep
returns. At 1.48M keys the collision probability is ~6e-8 and the direction is
benign: a collision makes the sweep *keep* a stale row, never delete a live one.

**The parser's chunk loop had no `autoreleasepool`.** `String(bytes:encoding:)`,
`trimmingCharacters` and `Data.subdata`/`split` all autorelease per line, and
`importM3UFile` was then one uninterrupted synchronous stretch inside an actor
job with no suspension point, so the enclosing pool never drained until the whole
file was done: 502 MB peak RSS against 10 MB with a pool around the loop body.
The import has since been split into a producer task and a consumer on the actor
(`ContentSyncManager+M3UStream.swift`), which is why each side now carries its
**own** pool — one pool on one side would drain neither the other's.
`ParsingBenchmarks.testM3UParse120kEntries` cannot see this — 120k entries is only
~35 MB, well under where it hurts — which is why the number above is from the real
file and not from the suite.

Attribution for all of this comes from the sub-phase signposts added alongside it
(`M3UParse`, `M3UClassify`, `M3UUpsertLive`/`Movies`/`Episodes`, and one per
sweep), nested inside the existing `M3UImport` boundary so older traces and
baselines still resolve. Before them the m3u import was a single opaque number and
none of the above could have been ranked.

### The m3u cold path, measured end to end

`M3UColdImportBenchmarks` is the first benchmark that drives the *production*
cold import: it seeds a real `Playlist` whose `m3uURL` is a `file://` URL and
calls `ContentSyncManager.syncPlaylist`, so the number covers the download stub,
the streaming parse, classification, `ensureCategories`, `seedInsertOrder`, the
three upsert loops, all five prune sweeps and the history purge — everything a
user waits on except the network. `M3UPersistenceBenchmarks` measures the store
work through hand-written copies and skips all the rest of that.

- **Fixture.** `PerfFixtures.writeM3UProviderShape`, which bakes in the measured
  provider mix (3% live / 11% movie / 86% episode) and the per-series long tail
  (median 12, p99 279, max 2,799) with each show's episodes contiguous. The flat
  `writeM3U` would miss the tail the episode cost is made of.
- **Scale.** One constant, `entryCount`, at **600,000** — the real provider file
  is 1,729,847. Raise that constant and nothing else to measure closer to full
  scale (`showCount` is derived from it); a pass costs roughly linearly in it.
  Don't commit a raise, or every future comparison shifts.
- **Store.** `PerfStore.makeOnDiskContainer()`, destroyed per iteration. The
  fixture is written once in `setUp` — 600k entries is ~180 MB and takes real
  time — and both `M3UDigestStore` and `SweepSkipDefaults` are cleared around
  every iteration, or the second pass measures `m3uImportIsRedundant` returning
  early and reports a no-op as a win.
- **Both metrics in one pass.** `XCTClockMetric` *and* `XCTMemoryMetric`
  together: peak RSS is the Apple TV jetsam contract (no swap — a jetsammed sync
  reads as "the sync never finishes"), and it has moved independently of the
  clock more than once on this branch. Measuring them in separate passes would
  double a ~3-minute import for no extra information.
- **Every signpost in the same pass, too.** All twelve names — the eleven
  `M3U*` ones plus `CatalogPurgeHistory` — go into the same `metrics:` array. One test per signpost would mean one full 600k import
  per signpost.

**`.m3uParse` is emitted once per *gap between batches*** — the parse and the
write interleave, so it brackets the parser's turn, ~301 intervals at 600k
entries and ~860 on the real file. A check that expects a single interval finds
none. The same is true of `.m3uClassify` and the three `.m3uUpsert*`, which are
per batch. `XCTOSSignpostMetric` keeps **one value per name per iteration** and
that value is the *first* interval, not their sum, so read those five as a
first-batch sample and not as a phase total. `.m3uImport`, the five sweeps and
`.catalogPurgeHistory` are one interval each and are exact. The purge is
emitted from `performSync` for every source, so it sits beside `.m3uImport`
rather than inside it.

`SignpostBenchmarks.testM3UImportSignposts` drives the same twelve names over a
400-entry playlist. It is a tripwire, not a number: a renamed or dropped
signpost otherwise turns this suite's per-phase split into silence rather than
into a failure.

#### Baseline vs final

The m3u cold-import work, measured on this suite from end to end. iPhone 17 Pro
simulator (iOS 26.4), Benchmark configuration, 600,000 entries / 15,000 shows —
which the import resolves to 18,000 live, 66,000 movies and 516,000 episodes.
One machine, one sitting; comparable to each other and to nothing else.

| Stage | Clock | Peak RSS |
|---|---|---|
| Baseline (branch point) | 571.5 s | 1,120,276 kB |
| `similarTMDBIds` optional on `Movie`/`Series` | 553.8 s | 1,082,314 kB |
| Post-import persistent-history purge | 555.3 s | 1,140,232 kB |
| `episode.series` assigned after `context.insert` | **200.2 s** | **173,214 kB** |
| Bounded producer/consumer + classification off the writer | 188.3 s | 169,757 kB |
| Final confirmation run | 191.9 s | 154,930 kB |
| Re-run after the quality/simplify pass | 208.5 s | 194,972 kB |
| **Total** | **571.5 s → 208.5 s (−63.5%, 2.7×)** | **1,094 MB → 190 MB (−83%, 5.7×)** |

Rows four through six are, for the measured path, the same code; the spread
between them (+1.9% then +8.6% on the clock, −8.7% then +25.8% on peak) is
wider than one sitting's noise and is worth naming rather than averaging away.
Two candidate explanations, neither separated by a single iteration each: the
simplify pass did touch this path (the `similarTitleIds` accessor, the shared
`PerfSupport` sync harness, the purge moving to `performSync`), and the machine
had been building and testing continuously for ~8 hours by the last run — this
file's own rule is that "a laptop that just finished a full build is 20–30%
slower than a cold one", which covers a +8.6% clock on its own but not a +26%
peak. Treat 208.5 s / 190 MB as the honest current figure and 191.9 s / 155 MB
as the best seen; re-measure both on a cold machine with `iterationCount` > 1
before crediting or blaming the simplify pass.

Where the 191.9 s goes, from the same pass:

| Phase | Seconds | Notes |
|---|---|---|
| `M3UImport` | 194.889 | one interval, the whole import |
| ├ batch loop | ~130.0 | parse + classify + `ensureCategories` + the three upserts |
| └ sweeps + purge | 64.923 | 33% of the import |
| `M3UPruneEpisodes` | 58.301 | the single most expensive named phase now |
| `M3UPruneMovies` | 4.456 | |
| `M3UPruneSeries` | 0.730 | |
| `M3UPruneLive` | 0.542 | |
| `M3UPruneCategories` | 0.038 | |
| `CatalogPurgeHistory` | 0.856 | measured while it still ran inside `M3UImport` |
| `M3UParse` | 0.019 | **first inter-batch gap only** — ~301 of them, so ~6 s scaled |
| `M3UClassify` | 0.021 | first batch only; ~6 s scaled |
| `M3UUpsertLive` | 0.036 | first batch (2,000 live rows) |
| `M3UUpsertMovies` / `M3UUpsertEpisodes` | ~0 | this fixture emits all live entries first, so batch 1 has neither |

Splitting the three upsert loops against each other needs an Instruments Points
of Interest trace; `XCTOSSignpostMetric` cannot, by construction (see the
`.m3uParse` note above). What the batch loop is made of was answered instead by
`M3UEpisodeRelationshipBenchmarks`, and that answer is the whole table above:
104.7 s of a 126.3 s isolated episode loop was the relationship wiring alone.

**Which levers actually moved the number.** One did almost all of it — moving
`episode.series` after `context.insert`, worth −355 s and −967 MB, because
building an `Episode` with `series:` set leaves an unregistered instance holding
a relationship that `insert` then has to migrate out of the transient backing
store. Taking classification off the writer was worth −12 s. Making
`similarTMDBIds` optional was worth −18 s and −38 MB, all of it archiver
round-trips on never-enriched rows. The history purge is not a throughput lever
at all and was never expected to be: SwiftData records history unconditionally,
so the purge only gives the pages back afterwards (~34 bytes per catalog row,
~58 MB on the real file) for 0.86 s.

**The `similarTMDBIds` row is not a migration event.** Every figure above comes
from a store the suite created from scratch, so the optionality change was
checked separately against a real `default.store` written by the *pre-change*
schema (67 `Movie` and 23 `Series` rows, 58 of the movies holding the 219-byte
archived empty array). Opened under the current schema it needs no migration at
all: Core Data's `NSStoreModelVersionHashes` entry for `Movie` is byte-identical
before and after — an attribute's optionality is not part of its version hash —
and all 67 rows read back non-`nil`, i.e. legacy rows are `Optional([])` and
only freshly imported ones are `nil`. Worth re-checking the same way after any
further catalog attribute change, because the catalog container has no
`VersionedSchema`/`MigrationPlan` and a load failure is a launch-time
`fatalError` outside `DEBUG`: copy a pre-change `default.store` out of the
simulator container and open it with the current schema.

**Two things in this programme have no number, deliberately.** `ImportPacing`
adds exactly zero delay at `.nominal` with Low Power Mode off, which is the only
state a simulator ever reports, so it cannot move a benchmark and is pinned by
stubbed unit tests instead. And 5a — the bounded producer/consumer channel — was
never measured on its own; it shipped as the structural half of the pair whose
combined effect is the −12 s row.

**What is left on the table.** `M3UPruneEpisodes` is now a third of the import
and has had no attention on this branch: it walks 516k rows with keyset paging
purely to establish that nothing went away. Skipping it on a genuinely first
import is the obvious idea and it is *not* free — an empty `lastSyncDate` does
not prove an empty store, because a cancelled import commits the batches it
finished, so the cheap test for "cold" is the one thing that has to be got right
before the sweep can be skipped. Below that, the parse and classification are
~12 s combined and the writer is the critical path by ~5×, which is why fanning
classification across cores measured *slower* (see `M3UBatchClassifier`). And
the file itself is the reason any of this is minutes: 600k entries here against
1,729,847 in the real thing, so multiply by ~2.9 for the shape of a real cold
import — and by an unknown factor again for a phone's NAND and thermals, which
this suite cannot see.

### `num` is insert-only, and that is what makes the dirty check pay

Xtream's `num` is a value the provider sends. m3u has no such field, so `num` is
the entry's **position in the file** — which means the obvious implementation
(assign it every sync, like every other field) hands the dirty check nothing:
one line inserted near the top of a 1.7M-entry file shifts every position after
it, so every row downstream is genuinely modified and the whole tail is rewritten.
The lever would benchmark beautifully on a byte-identical file and deliver
approximately zero against a provider that ever reorders.

So `num` is assigned **only on insert**, and only from a counter seeded one past
the highest `num` the playlist already stores (`seedInsertOrder`, three
`fetchLimit: 1` reads per import — `num` has no `#Index`, so each is a
filter-then-sort, which is tens of milliseconds against an import measured in
minutes and not worth an index every write would pay for). Two things about that
are easy to get wrong:

- Seeding matters as much as the insert-only rule. Handing an insert the raw file
  position instead *collides* — a channel prepended to the file takes `num` 0
  while the row that already holds `num` 0 keeps it, and `SortOption.playlist`
  breaks the tie arbitrarily. Uniqueness is pinned by tests in
  `M3UFieldApplicationTests`.
- The accepted cost is that new content sorts at the **end** rather than at its
  file position, so "Playlist order" drifts from the provider's file over a
  playlist's life. That is deliberate, not a bug to fix back. On a first import
  the seed is 0 and the result is exactly the file order.

### Dead levers, m3u edition

The Xtream dead levers above all still apply — the m3u path uses the same store,
the same batch shape and the same sweep. These are the ones specific to m3u.
Recorded so nobody re-derives them:

| Lever | Result |
|---|---|
| Reorder `M3UClassifier.classify` to test URL shape before `episodeInfo` | Wrong **and** slower |
| Fetch the `type=m3u` URL variant instead of `m3u_plus` | Loses metadata the app needs |
| Anything at the HTTP layer | The server offers no hook (see below) |

The reorder is the tempting one, because `episodeInfo` runs a regex on every
entry and the URL test is a substring scan. It is wrong twice over: the
`/series/` branch returns `.movie`, so ~1.48M episodes would import as movies —
and it measured *slightly slower* anyway. Leave `classify`'s test order alone.

`M3UClient.normalizedPlaylistURL` rewrites `type=m3u` to `m3u_plus` deliberately:
the plain variant drops `tvg-logo`, `tvg-id` and `group-title`, which are
artwork, EPG matching and categories respectively. A smaller file that imports
into a worse catalog is not a saving.

### Eager `Episode` materialisation is deferred, not decided

The m3u import writes all ~1.48M `Episode` rows up front. Xtream does not: it
stores 47,568 series shells and fetches a series' episodes on demand. Converting
m3u to the same lazy shape is the single largest remaining lever and it is
**deliberately not part of this work**.

It stayed deferred, but it is no longer the open question it was. The
relationship cost that made it look like the only remaining lever has been
isolated (`M3UEpisodeRelationshipBenchmarks`) and then removed in place: wiring
`Episode.series` through the initializer was 83% of episode-insert time, and
assigning it one statement later — after `context.insert` — took the isolated
loop from 125.53 s / 557 MB to 25.10 s / 74 MB, within 3.5 s of never assigning
the relationship at all. Eager materialisation now costs roughly what writing
the rows costs. The lazy shape would still save the writes themselves, so it
remains the largest theoretical lever, but it is no longer buying back a hidden
5×.

It is also the shape behind closed issue #45's `PersistentIdentifier … remapped
to a temporary identifier` fatal error, so the question was never only "how
slow" but "how safe".

What makes it a separate decision rather than an optimisation: Continue Watching,
Up Next, `NextEpisodeResolver`, offline episode browsing, episode search,
Downloads and Trakt's `applyPending` all read local `Episode` rows, and existing
m3u users have CloudKit watch progress keyed by episode id. Going lazy is a data
migration with a user-visible blast radius, not a change to an import loop.
Measure first.

### The provider gives you nothing to cache against

nginx/1.24.0, HTTP/1.1, `max_connections: 1`:

- **No compression.** `Accept-Encoding: gzip, deflate, br` comes back `identity`;
  the full ~135 MB crosses the wire raw.
- **No `ETag`, no `Last-Modified`, no `Cache-Control`.** Conditional GET is
  unavailable, so there is no HTTP-level way to learn that a catalog is unchanged
  — the client must download it and diff. That is why the refresh path is
  optimised around cheap *writes* rather than a cheap fetch.
- One connection means the three content fetches are serialized whether or not
  the code chooses to serialize them.

The m3u endpoint on the same host is worse, and it is where the whole 520 MB
arrives in one response. Probed directly:

- **No compression**, despite `Accept-Encoding: gzip, deflate, br`.
- **No `ETag`, no `Last-Modified`.** Nothing to make a conditional GET out of.
- **No `Content-Length`** — it is `Transfer-Encoding: chunked`, so a connection
  cut mid-file is indistinguishable from a complete short playlist. That is why
  the m3u sweeps now run behind the same coverage gate as the Xtream ones: a
  truncated download used to pass the old `totalImported > 0` check and sweep
  away everything the cut had removed.
- **No `Accept-Ranges`** — a `Range` request is answered `200` with the whole
  file, so resume is not available either.
- **37 s to first byte**, then 2m04s wall for the full download on a fast Mac.

**The download is irreducible.** Every HTTP-layer idea is dead against this
server; do not spend another afternoon on one. The only lever that works is
above the protocol: hash the downloaded file (SHA-256 over 520 MB costs 0.28 s)
and skip the import and the sweeps when the digest matches the last successful
import's. The digest is device-local in `UserDefaults`, never on a `@Model` and
never mirrored to `SyncedPlaylist` — one device's successful import must not
suppress another device's first one.

That lever is only worth anything if the provider actually returns stable bytes,
so it was checked rather than assumed: two full downloads **30 minutes apart**
came back byte-identical — same 520,540,228 bytes, same SHA-256
(`75622b6b399d9268…`). That also confirms the export is not shuffled per
request, which is the premise the insert-only `num` depends on. Note the limit
of the measurement: 30 minutes is not 24 hours, so it says the response is
deterministic, **not** that this catalog is stable across a day. If the digest
never matches in the field, that is the assumption that broke.

Worth knowing when reading any m3u number here: this provider's *same account*
exposes an Xtream API that returns the equivalent catalog in ~135 MB and 282,288
rows, against 520 MB and 1,719,199. The pipelines have different content
identity — m3u hashes the stream URL, Xtream uses provider stream ids — so
switching is not a conversion anyone can do silently without orphaning every
favourite, watch position and enrichment. The app therefore only *hints*: when an
entered m3u URL is an Xtream `get.php` endpoint carrying credentials, the
add-playlist screen says so and leaves the choice to the user.

### The title-key bridge at provider scale

`M3UColdImportBenchmarks` imports an m3u-only catalog: no row carries a tmdbId,
so `hasBridgeWork` is false and `TitleGroupBridge` never runs there.
`TitleGroupBridgeBenchmarks` cold-imports the same 600,000-entry provider m3u
(unmeasured), then an Xtream playlist into the same on-disk store with one row
and one tmdb id per distinct m3u title, and measures that Xtream phase. Every
m3u row of a title adopts the Xtream row's `tmdb:` key (the test asserts it).
Movies and series are separate tests: each phase runs the bridge once.

iPhone 17 Pro simulator (iOS 26.5), Benchmark configuration, one sitting, one
iteration per test. Movies: 24,617 titles. Peak RSS is the whole process.

| Test | Stage | `TitleGroupBridge` | Phase clock | Peak RSS |
|------|-------|-------------------:|------------:|---------:|
| Movies | before | 53.7 s | 68.9 s | 101 MB |
| Movies | gather per chunk | 53.8 s | 69.1 s | 108 MB |
| Movies | match-key fetch | 50.5 s | 66.0 s | 92 MB |
| Movies | fetch before re-key | **22.3 s** | **38.1 s** | 91 MB |
| Series | before | 10.9 s | 16.1 s | 82 MB |
| Series | gather per chunk | 11.0 s | 16.2 s | 84 MB |
| Series | match-key fetch | 10.3 s | 15.6 s | 73 MB |
| Series | fetch before re-key | **4.5 s** | **9.9 s** | 72 MB |

The bridge is three-quarters of the Xtream movie phase. Peak RSS stays near
100 MB, so memory is not the problem; time is.

**Gathering per chunk bought nothing.** `matchKeys(forGroupKeys:in: container)`
now fetches each 500-key chunk on a fresh context in its own autoreleasepool.
Behaviour is unchanged, the numbers are inside noise, and the RSS difference is
run-to-run. Kept because it bounds the gather's working set at any scale.

**Where the 54 s goes** (temporary wall-clock probes on the movie pass, removed
afterwards): the gather is 1.8 s. Each of the five 5,000-key passes costs
~10.5 s: `bridgeTargets` 0.5 s, the `titleKeyedMatching` fetch of the full
tmdbId-less rows **~6.7 s**, the in-memory re-key 0.1 s, and the save
**~3.2 s**. That fetch is ~63% of the bridge and the saves ~30%.

**The planner did use the tmdbId index — and it barely mattered.** With
`com.apple.CoreData.SQLDebug` on, the old row fetch was
`WHERE t0.ZTMDBID IS NULL AND t0.ZTITLEMATCHKEY IN (…)`, and `EXPLAIN QUERY
PLAN` gives `SEARCH t0 USING INDEX Z_Movie_SwiftDataIndexOnBinarytmdbId
(ZTMDBID=?)`: every chunk walked every tmdbId-less movie (there is no
`sqlite_stat1`). The carrier query, `ZTMDBID IS NOT NULL AND
ZTITLEMATCHKEY IN`, already used the match-key index. *Match-key fetch* is one
`ZTITLEMATCHKEY IN` query per chunk that returns carriers and tmdbId-less
rows together, filtered in memory, plus `relationshipKeyPathsForPrefetching =
[\.castMembers]`: without it SwiftData fires a `castMembers` to-many fault per
row inside `fetch`. 3 s of 54.

**The fetch cost was the context's pending changes.** `ModelContext.fetch`
also evaluates the predicate in memory against the context's changed rows, and
a `keys.contains` over a 500-key list is linear. Each 5,000-key pass re-keyed a
chunk before fetching the next, so the tenth fetch scanned nine chunks of
changed rows: 32 s of fetch for 90,617 rows. *Fetch before re-key* reads every
chunk of the pass before touching a row (disjoint match keys, so the result is
identical): the fetch is **3.9 s**.

**`propertiesToFetch` makes it slower, not faster.** A partial fetch issues
one full-row `SELECT … WHERE Z_PK = ?` and a `castMembers` fault per row inside
`fetch`, and the save faults every partial row in full again before its
`UPDATE`. On a 20,000-row store, per 500-key chunk: full 0.25 s, partial
0.45 s, full + prefetch 0.09 s, `fetchIdentifiers` 0.01 s but
`model(for:)` per id 0.56 s.

**What is left is the save: 16.5 s of the 22.3 s, for 66,000 re-keyed rows
(0.25 ms each).** Index maintenance is not it: the `UPDATE` only sets
`ZTITLEGROUPKEY` and `Z_OPT`, so only the `titleGroupKey` index changes, and
saving 20,000 rows on a 60,000-row store costs the same 4.4 s whether the
changed column is `titleGroupKey`, `genre` (both indexed) or `plot` (not
indexed). Per row the save runs a full-row re-fault `SELECT`, a `castMembers`
to-many fault, the `UPDATE OR FAIL … WHERE Z_PK = ? AND Z_OPT = ?` and an
`ACHANGE` history insert, even for rows fetched in full. Every one of the
66,000 rows really changes key (rows already on their target are skipped), so
there is nothing left to drop. The remaining lever is a set-based update
(`UPDATE ZMOVIE SET ZTITLEGROUPKEY = … WHERE ZTITLEMATCHKEY IN …` through
Core Data's `NSBatchUpdateRequest` on the same store): no schema change, but
it bypasses `ModelContext`, so open contexts have to be merged from history
and the re-elect has to work from the keys rather than the saved rows.

### Xtream end to end

`XtreamColdImportBenchmarks` drives the production `ContentSyncManager.syncPlaylist`
for an Xtream playlist: auth, the three category lists, live, movies and series
with the real 2 s phase spacing, the digests and the history purge, into an
on-disk store. `XtreamClient(configuration:urlSession:)` gets a session whose
only protocol is a file-backed stub: `setUp` writes every `player_api.php`
response from `PerfFixtures.xtream*JSON` (fixed seed) to a scratch file, and the
stub maps that file per request (`Data(contentsOf:options: .alwaysMapped)`), so
~160 MB of payload never counts against the sync's peak memory.

- **Scale.** 58,000 live, 180,000 movies, 50,000 series, filed under 910 / 441 /
  374 categories: the measured provider's shape (56,858 / 178,231 / ~47.4k).
- **Network.** The stub answers instantly, so no download time is in these
  numbers. A change that only overlaps downloads with writes cannot show here;
  it needs a stub with a delay or a real provider.
- **Five passes.** A cold import into an empty store; an unchanged refresh (the
  same payloads a second time on the same store; the cold sync before it is not
  measured), so every phase's digest matches; cold imports with 80% and with
  half of every kind's categories hidden (four of every five, or every other
  one, per kind, seeded as hidden `Category` rows in the only profile; the lists
  are still fetched whole); and a cold import with the Movies and Series tabs
  hidden (`liveOnly`, neither list requested). The category passes assert the
  exact row counts the round-robin fixture leaves visible, so a filter that
  wrote too much or too little fails.

`.syncCategories` is emitted three times and `.xtreamPhaseSpacing` up to twice
per pass; `XCTOSSignpostMetric` reports the first of each. A cold pass pays no
spacing (decode and writes outlast the 2 s), so it reports none.

#### Before: `main` at f611390f

iPhone 17 Pro simulator (iOS 27.0), Benchmark configuration, 2026-12-18, one
pass each. Measured in a detached worktree of `main` with only this suite added,
before any of the sync-performance work.

| | Cold import | Unchanged refresh |
|---|---|---|
| Clock | 107.1 s | 4.9 s |
| Peak physical memory | 284,167 kB | 123,325 kB |
| PlaylistSync | 108.8 s | 4.95 s |
| SyncLiveStreams | 9.2 s | 0.14 s |
| SyncMovies | 79.6 s | 0.43 s |
| SyncSeries | 18.9 s | 0.26 s |
| XtreamDecodeMovies / Series / Live | 1.10 / 0.29 / 0.22 s | not decoded |
| XtreamPhaseSpacing | — | 1.99 s (×2) |
| CatalogPurgeHistory | 0.25 s | 0.003 s |

Movies are 73% of a cold import and the decode is ~1% of it: the cost is the
store writes, as in "What the import actually costs". An unchanged refresh is
~4 s of phase spacing and almost nothing else.

The same run on `feature/sync-performance` with the skip set, prefetch and phase
isolation in the tree (nothing hidden): cold 109.1 s / 282,660 kB, unchanged
refresh 4.2 s / 118,017 kB. Within noise of `main`, as expected with an instant
stub and nothing hidden. That branch then began `SyncMovies`/`SyncSeries`/
`SyncLiveStreams` after the digest check, so an unchanged refresh reported none
of the three; they have since gone back to `main`'s meaning (download, an
unchanged answer and the write), and the write alone is `ImportMovies`/
`ImportSeries`/`ImportLiveStreams`.

#### After: skip set, prefetch, phase isolation

`feature/sync-performance` with every task of that work in the tree, iPhone 17
Pro simulator (iOS 27.0, a fresh throwaway device), Benchmark configuration,
2026-12-18, one pass each, machine otherwise idle. Simulator only: the Apple TV
figures are pending an `xctrace` run on a device ("Tracing a real Apple TV").

| | Before: cold | After: cold | After: unchanged refresh | After: 80% hidden | After: live only |
|---|---|---|---|---|---|
| Clock | 107.1 s | 104.1 s | 4.5 s | **22.4 s** | **9.7 s** |
| Peak physical memory | 284,167 kB | 274,828 kB | 119,737 kB | 274,861 kB | **119,688 kB** |
| PlaylistSync | 108.8 s | 105.8 s | 4.6 s | 22.8 s | 9.9 s |
| SyncLiveStreams | 9.2 s | 8.8 s | — | 1.8 s | 8.8 s |
| SyncMovies | 79.6 s | 76.0 s | — | 14.9 s | not requested |
| SyncSeries | 18.9 s | 18.0 s | — | 3.7 s | not requested |
| XtreamDecodeMovies / Series / Live | 1.10 / 0.29 / 0.22 s | 1.08 / 0.28 / 0.20 s | not decoded | 1.09 / 0.28 / 0.21 s | — / — / 0.21 s |
| XtreamPhaseSpacing | — | — | 2.05 s | — | — |
| CatalogPurgeHistory | 0.25 s | 0.25 s | 0.000 s | 0.06 s | 0.04 s |

The unchanged refresh before was 4.9 s / 123,325 kB.

- **Nothing hidden is unchanged**, as it should be: cold 104.1 s against 107.1 s
  and the refresh 4.5 s against 4.9 s are within one sitting's noise. The skip
  filter (one set lookup per row) costs nothing measurable.
- **80% hidden: 4.6× faster, same peak.** The writes scale with the rows kept
  (SyncMovies 76.0 s → 14.9 s for a fifth of the movies), but every list is
  still downloaded and decoded whole, so peak memory does not move. That is the
  owner's call (whole lists, never per category) and the price of it.
- **Live only: 10.7× faster and 56% less peak.** Neither the movie nor the
  series list is requested, so their bodies and DTOs are never in memory; what
  is left is the live import, which matches its share of the cold pass.
- **Prefetch is not in these numbers.** The stub answers instantly, so there is
  no download to overlap. `canPrefetchNextPhase` reads free memory and has no
  test seam to force the sequential path, so there is no on/off pair here
  either; measure it against a real provider or a delaying stub.

The half-hidden pass was first measured at a smaller scale, in a suite of its
own since folded into this one (20,000 live, 150,000 movies, 30,000 series, cold
store, iPhone simulator on iOS 27.1, Benchmark configuration, one pass each,
2026-12-18). Not comparable with the tables above; compare its rows with each
other only.

| | Clock | Peak memory | SyncMovies | SyncSeries |
|---|---|---|---|---|
| Nothing hidden | 92.6 s | 349,212 kB | 63.1 s | 25.3 s |
| Half the categories hidden | 39.1 s | 353,193 kB | 30.4 s | 5.4 s |
| Movies + Series tabs hidden | 3.8 s | 186,895 kB | — | — |

Peak memory barely moves with hidden categories: the whole list is still
downloaded and decoded, only the writes are skipped.

#### M3U cold import on the same sitting

`M3UColdImportBenchmarks` (600,000 entries) on the same simulator, `main` at
f611390f against this branch, one pass each, nothing hidden: the m3u path gained
per-row skip checks and a skip fingerprint in its digest, and none of it shows.

| | `main` | `feature/sync-performance` |
|---|---|---|
| Clock | 136.7 s | 133.0 s |
| M3UImport | 138.3 s | 134.5 s |
| Peak physical memory | 62,622 kB | 62,295 kB |
| M3UPruneEpisodes | 9.89 s | 9.78 s |
| M3UTitleGroupPrimaries | 4.15 s | 4.06 s |
| CatalogPurgeHistory | 0.58 s | 0.56 s |

These are not comparable with "Baseline vs final" above (iOS 26.4 simulator,
another sitting, older code): compare the two columns with each other only.

## Baselines

Xcode stores accepted baselines in
`Lume.xcodeproj/xcshareddata/xcbaselines/…` keyed by **device model and
configuration**. To record them:

1. Open the `LumePerformance` scheme in Xcode and run the suite.
2. In the test report, click the grey diamond next to a measurement → *Accept*.
3. Commit the resulting `.xcbaseline`.

They can't meaningfully be hand-written — the key includes a hardware hash — so
this step is manual and per-machine by design.

### What baselines are and aren't good for

Only compare runs from the **same machine, same thermal state, nothing else
building**. A laptop that just finished a full build is 20–30% slower than a cold
one. That is why there is no CI gate wired up here: gating pull requests on
absolute wall clock from a shared runner produces noise, not signal.

Two ways to get a real gate, when it's wanted:

- Pin one physical device to a self-hosted runner and compare against a baseline
  recorded on that device.
- Compare machine-independent counters (allocation counts, object counts) rather
  than time.

Until then, treat the suite as a *tool you run when you touch a hot path* and as
the place a suspected regression gets confirmed or dismissed.

## Tracing a real Apple TV

`Scripts/run-performance-tests.sh` cannot answer device questions. It is
iOS-Simulator-only by construction — it resolves an iOS 26.4+ *iPhone* simulator
and refuses to run without one — and `LumePerformanceTests` excludes
`appletvos` from `SUPPORTED_PLATFORMS` outright. The 4-minute sync that started
the performance work only reproduces on the device, so it gets a manual
`xctrace` recipe.

### 1. Install a Benchmark build

Select the **LumePerformance** scheme in Xcode and Run against the Apple TV: its
build, run and test actions all pin the Benchmark configuration. Never trace a
Debug build — `-Onone` makes the import and parser numbers fiction, which is the
entire reason that configuration exists. From the command line:

```bash
xcrun xctrace list devices                       # find the Apple TV UDID
xcodebuild -project Lume.xcodeproj -scheme LumePerformance \
  -destination 'platform=tvOS,id=<APPLE_TV_UDID>' build
```

### 2. Record the sync phases

`Perf` posts to an `OSSignposter` whose **subsystem is the app's bundle
identifier** (`com.bilipp.lume`) and whose **category is `Performance`**. That
feeds Instruments' Points of Interest lane, so the trace shows the sync phases
as intervals rather than an undifferentiated wall of stacks — for an Xtream
playlist `SyncMovies` / `XtreamFetchMovies` / `XtreamDecodeMovies` /
`UpsertMovies` / `PruneMovies`, and for an m3u one the twelve `M3UDownload` /
`M3UImport` / `M3UParse` / `M3UClassify` / `M3UUpsertLive` / `M3UUpsertMovies` /
`M3UUpsertEpisodes` / `M3UPruneLive` / `M3UPruneMovies` / `M3UPruneEpisodes` /
`M3UPruneSeries` / `M3UPruneCategories`, plus the source-neutral
`CatalogPurgeHistory` after either. The m3u names are the same ones
`M3UColdImportBenchmarks` measures, so an Apple TV trace and a simulator run are
comparable *phase by phase* even though their absolute seconds are not — and
this recipe is the only way to see the m3u pipeline on an Apple TV at all, since
`LumePerformanceTests` excludes `appletvos`.

```bash
xcrun xctrace record \
  --device <APPLE_TV_UDID> \
  --template 'Time Profiler' \
  --instrument 'os_signpost' \
  --instrument 'Points of Interest' \
  --attach Lume \
  --time-limit 6m \
  --output ~/Desktop/lume-sync-tvos.trace
```

Start the recording, then trigger the sync on the device — add the playlist of
the kind you are measuring (an m3u URL for the `M3U*` phases, Xtream credentials
for the `Xtream*` ones); a refresh of an already-imported playlist measures a
warm path, not the cold import the complaints are about. `--attach Lume` keeps
launch out of the trace; use `--launch -- <path to Lume.app>` instead if the
question is about launch. Filter the os_signpost instrument to subsystem
`com.bilipp.lume`, category `Performance`.

To read intervals without opening Instruments:

```bash
xcrun xctrace export --input ~/Desktop/lume-sync-tvos.trace --toc
xcrun xctrace export --input ~/Desktop/lume-sync-tvos.trace \
  --xpath '/trace-toc/run[@number="1"]/data/table[@schema="os-signpost"]'
```

### 3. Record peak footprint separately

Allocations and VM Tracker distort wall clock badly enough that mixing them into
the Time Profiler run makes both answers useless. Take a second pass:

```bash
xcrun xctrace record \
  --device <APPLE_TV_UDID> \
  --template 'Allocations' \
  --instrument 'VM Tracker' \
  --attach Lume \
  --time-limit 6m \
  --output ~/Desktop/lume-sync-tvos-mem.trace
```

Peak footprint is the number that matters on an Apple TV: no swap, and a sync
that gets jetsammed reads to the user as "the sync never finishes" rather than
as a crash. MetricKit is compiled out on tvOS, so this trace and the signpost
lines in the exported debug log are the only telemetry Apple TV has.

### Baselines from a device are a *new* entry

`.xcbaseline` files are keyed by a hardware hash. An Apple TV baseline is
therefore a separate entry in `xcbaselines/…` and must never overwrite the iOS
one — accepting a device measurement over a simulator baseline silently
re-points every future comparison at different hardware. The same is true of an
iPhone baseline: a device run is an *additional* entry, never an overwrite of
the simulator one.

## Tracing a real iPhone

Everything the simulator suite reports is CPU and resident memory on a Mac. The
complaint that started the m3u work — "6–8 minutes, the phone gets hot, 10% of
the battery" — has three components the simulator physically cannot see:

- **NAND write cost.** The simulator's store is a file on an SSD backed by page
  cache and effectively unlimited write bandwidth. A phone's flash is not, and a
  1.7M-row import is the largest sustained write the app ever performs.
- **Thermal throttling.** A simulator never reports anything but
  `.nominal`, which is exactly why `ImportPacing` takes its thermal state as an
  injected closure and why its policy is pinned by stubbed unit tests rather
  than by a measurement.
- **Battery.** Not observable from a test at all; read it from the Energy Log
  instrument or Settings → Battery after a cold import.

So a device number is a different measurement, not a more accurate version of
the same one — quote it as its own row, never as a correction to a simulator
row.

### 1. Install a Benchmark build

As with the Apple TV: select the **LumePerformance** scheme and Run against the
phone, or

```bash
xcrun xctrace list devices                       # find the iPhone UDID
xcodebuild -project Lume.xcodeproj -scheme LumePerformance \
  -destination 'platform=iOS,id=<IPHONE_UDID>' build
```

Never trace a Debug build.

### 2. Record the import phases — from the GUI

**`xctrace --attach` against a physical iPhone wedges on Xcode 26**: the
recording never finalizes and the `.trace` is unreadable. Record from the
Instruments GUI instead — *Time Profiler* + *os_signpost* + *Points of
Interest*, target the device and the Lume process, start recording, add the
playlist on the phone, stop when the sync indicator disappears. Then read the
intervals from the command line:

```bash
xcrun xctrace export --input ~/Desktop/lume-m3u-iphone.trace --toc
xcrun xctrace export --input ~/Desktop/lume-m3u-iphone.trace \
  --xpath '/trace-toc/run[@number="1"]/data/table[@schema="os-signpost"]'
```

Filter os_signpost to subsystem `com.bilipp.lume`, category `Performance`. The
twelve signpost names are the same ones `M3UColdImportBenchmarks` measures, so a
device trace and a simulator run are directly comparable *phase by phase* even
though their absolute seconds are not.

### 3. Footprint is a second pass, thermals a third

Allocations and VM Tracker distort wall clock too much to share a run with the
Time Profiler, so peak footprint needs its own recording (*Allocations* + *VM
Tracker*, same target). Thermal behaviour needs a third: the phone has to be
warm before the import starts for `.serious` to appear at all, so record it
after a long playback session or a previous import rather than from cold. Three
questions, three passes — trying to answer them in one gives three bad answers.

## Deliberately not covered

- **Scroll / hitch metrics.** `XCTOSSignpostMetric.scrollDecelerationMetric`
  needs a real device to mean anything, and the worst scroll cost we have
  (the tvOS focus engine) is tvOS-only while this target excludes tvOS by
  deployment target. That stays manual — see *Tracing a real Apple TV* above.
- **Launch time.** Already covered by `LumeUITests.testLaunchPerformance`
  (`XCTApplicationLaunchMetric`), which belongs with the UI tests.
- **Network.** No benchmark touches a provider. Download time is the provider's
  variable, not ours; `M3UDownload` is a signpost so field logs still show it.
