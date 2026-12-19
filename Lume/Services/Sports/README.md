# Sports

The Sports Hub (#34): followed leagues' and teams' fixtures, live scores,
standings and game detail from ESPN and, for the EuroLeague and darts, the
EuroLeague's and the PDC's own APIs, each fixture resolved to a channel already in the viewer's own playlists via
the EPG so one tap starts playback.

Sports is a **Lume Pro** feature (`PremiumFeature.sportsHub`) and ships behind
the `sports.tabEnabled` toggle (default on). It is a browse-and-play layer on top
of the existing catalog: it never adds channels, and playback only ever targets a
`LiveStream` already imported from a playlist.

## Layout

```
Services/Sports/
├── Core/                     What every other folder builds on
│   ├── SportsModels.swift      Value types: SportsFixture / Competitor / Team /
│   │                           League / StandingRow
│   ├── SportsSessions.swift    A race weekend's sessions (F1)
│   ├── SportsEventDetail.swift Game-detail value types: key events, stats, lineups
│   ├── SportsTennis.swift      Set scores, the tour's singles draw, round labels;
│   │                           which sports are athlete sports (tennis, darts)
│   ├── SportsCatalog.swift     League lookups, browse order, per-region defaults
│   ├── SportsCatalog+Leagues.swift  The curated table itself (~170 leagues, 25 sections)
│   ├── SportsLabels.swift      Localised league, round and status labels
│   ├── SportsSpokenScore.swift VoiceOver score check and kickoff text for the cards
│   ├── SportsEntitlement.swift Whether a provider may be called: only with Lume Pro
│   ├── SportsFollowService.swift  Follows (per profile, ordered) + region pre-follows
│   └── SportsRailPlanner.swift What the Home Sports rail shows
├── Providers/                The source-agnostic seam and one folder per source
│   ├── SportsDataProvider.swift   The protocol (below)
│   ├── SportsProviderRouter.swift The default provider: picks the client by league.source
│   ├── SportsHTTP.swift        The JSON fetch every client shares: one retry, nil on failure
│   ├── SportsParsing.swift     Field parsing every client shares
│   ├── ESPN/                   v1 provider — ESPN's keyless site/web API
│   │   ├── ESPNClient.swift
│   │   ├── ESPNClient+Tennis.swift  Tennis's tournament/draw shape and the rankings
│   │   └── ESPNDTOs.swift      All-optional Codable DTOs for the ESPN JSON
│   ├── EuroLeague/
│   │   ├── EuroLeagueClient.swift     Provider and its season cache (below)
│   │   ├── EuroLeagueLiveScores.swift Live scores of games under way, one by one
│   │   └── EuroLeagueDTOs.swift       All-optional Codable DTOs for the EuroLeague JSON
│   └── PDC/
│       ├── PDCClient.swift     Darts provider, its month cache and series table (below)
│       ├── PDCClient+Detail.swift  Order of Merit, Premier League table, Tour Card holders, timeline
│       └── PDCDTOs.swift       All-optional Codable JSON:API DTOs for the PDC feeds
├── Sync/                     Refresh, cache and what the UI reads
│   ├── SportsStore.swift       @MainActor @Observable — what the UI reads
│   ├── SportsSyncService.swift Short-lived cache refresh + the live-score poll
│   ├── SportsSyncService+LivePoll.swift  Which games and days the live poll asks for
│   ├── SportsSyncService+Roster.swift    The roster a league's team list asks for when opened
│   ├── SportsCacheStore.swift  On-disk JSON snapshot per league (below)
│   ├── SportsRefreshBackoff.swift  Retry waits after empty answers, standings due dates
│   └── SportsCrestTint.swift   Fallback team colour read off the crest (below)
└── Matching/                 Fixture → channel
    ├── SportsMatcher.swift     Pure team-token matching (+ SportsTeamAliases.json)
    ├── SportsChannelResolver.swift  Fixture → channel resolve (below)
    ├── SportsChannelResolver+Index.swift  Narrows each fixture to the channels that can match it
    ├── SportsChannelResolver+Cache.swift  Resolved channels remembered per fixture
    ├── SportsChannelResolver+Racing.swift  Race sessions: series + session words
    ├── SportsChannelResolver+Competition.swift  Tour-wide blocks (tennis, darts)
    └── SportsChannelPicks.swift  Device-local remembered channel picks
```

A new source gets its own `Providers/<Source>/` folder and a case in
`SportsProviderRouter`; nothing outside `Providers/` names a client. Tests
mirror this layout under `LumeTests/Services/Sports/`. Both are synchronized
folders, so a move never touches the project file.

Data model decisions that outrank first instincts:

- **No SwiftData `@Model` for sports data.** Fixtures, standings and teams are
  derived, re-fetchable cache; they live as a JSON snapshot behind `SportsStore`,
  not in `default.store`. Nothing sports-related is ever `@Query`ed.
- **Follows are user state and DO sync** — through the `SyncedSportsFollow`
  mirror in `CloudUserData.store` (per profile, ordered), read via
  `SportsFollowService`, never `@Query`ed against the mirror.
- **Channel picks stay device-local** — a `SportsChannelPicks` `UserDefaults`
  store, because a pick is meaningful only for the playlists on this device.

## `SportsDataProvider`

The source-agnostic seam. It is `nonisolated protocol … : Sendable` with only
`async throws` requirements, so a `nonisolated` conformer runs off the main actor
under the project's default `MainActor` isolation:

```swift
func fixtures(league:month:) async throws -> [SportsFixture]   // a calendar month
func fixtures(league:day:)   async throws -> [SportsFixture]   // one provider day (live poll)
func dayTimeZone(for:)       -> TimeZone                       // where that day starts and ends
func monthFixturesIncludeLiveScores(for:) -> Bool              // false: a full refresh is followed by a day poll
func teams(league:)          async throws -> [SportsTeam]
func standings(league:)      async throws -> [SportsStandingRow]
func eventDetail(league:eventId:) async throws -> SportsEventDetail?
```

There are three conformers behind `SportsProviderRouter`, the default everywhere,
which hands each league to the client of its `SportsLeague.source`: `ESPNClient`,
`EuroLeagueClient` or `PDCClient`. The source is also the prefix of every league
and team id (`espn:basketball/nba`, `euroleague:basketball/euroleague`,
`pdc:darts/world-championship`), and follows sync those ids, so they never
change. No API needs a key or an `.env` secret.
Every request degrades to an empty result plus a `Logger.network` warning on a
non-2xx or a decode failure, so one bad league can't abort a multi-league refresh
— the resilience is the client's job, not the caller's.

`ESPNClient` fetches scoreboards with `?dates=YYYYMM` (a whole month) or
`?dates=YYYYMMDD` (a single day). ESPN date **ranges** return zero events, so they
are never used. **ESPN's day is a US Eastern day for every sport**, wherever the
game is played: an NBA game at 00:30 UTC on the 17th is filed under the 16th.
Cricket is the exception and sits under the date at the ground. So a day is always
formatted from the kickoff instant in `dayTimeZone(for:)`, never from the viewer's
local midnight and never in UTC, which would ask for the wrong date.

ESPN's `/standings` lists a group's entries in no table order for the NBA, NBL,
NFL and MLB (the NBA's worst team comes first), and those leagues send no `rank`
stat, only `playoffSeed`. A row's rank is `rank`, else `RK`, else `playoffSeed`,
else its position, and every group is sorted by it, keeping ESPN's order on ties.
For the NFL and MLB the seed puts division winners first, as the leagues do.

## EuroLeague

`EuroLeagueClient` talks to the league's public, keyless API. All paths but the
last sit under `https://api-live.euroleague.net/{version}/competitions/E/`:

| Data | Endpoint | Asked for |
|---|---|---|
| Season | `v2 seasons` | With the games; the season is never hardcoded |
| Fixtures, teams | `v2 seasons/{season}/games` | Once per 2 h |
| Standings | `v3 seasons/{season}/rounds/{round}/basicstandings` | When due, for the latest round with a game the list or a held live result calls finished |
| Team stats | `v2 seasons/{season}/games/{code}/stats` | When a started game's detail is open |
| Live score | `https://live.euroleague.net/api/Header?gamecode=…&seasoncode=…` | By the live poll, per game under way |

The games list ignores its date filters and always returns the whole season, so
`EuroLeagueSeasonCache` downloads it once and keeps it in memory for the two hours
the API itself allows. Every month, day and team request is answered from it, and
callers arriving during a download share it. A failure is never cached as an empty
season; nothing is asked again for two minutes after one. The API rate-limits, so
a 429 is never retried. Until a new season has games, the previous one is shown.

That list only knows played and unplayed games and lags by up to two hours, so its
score is used only once it calls a game `played`. Before that, a day request asks
`Header` for each game past its tip-off without a known result, at most
`overdueLookback` back. `EuroLeagueLiveScores` keeps the answers: a failed request
falls back to the last known score, a game without one shows as in progress
**without** a score, and a final result is remembered, so the game isn't asked for
again while the list lags. Four hours past tip-off, a game `Header` shows no play
for is asked for at most every five minutes. A month refresh adds held results without any request,
so the client answers `monthFixturesIncludeLiveScores(for:)` with `false` and
`pollTick` polls the day of a game under way even in the tick that just refreshed
the league; an ESPN league is never asked twice in one tick.
`Header` says `Live: false` both before and after a game, so that counts as final
only with points on the board and 40 minutes played.

A game's detail has the score and team stats only. Club names are the API's
sponsor-free `abbreviatedName`, with a few overrides in the client.

## PDC (darts)

`PDCClient` reads the undocumented, keyless JSON:API behind the PDC website. It
sends a plain `Accept: application/json`, no browser User-Agent. Every answer is
`{data: [{type, id, attributes}], meta.totalCount, links.next}`; ids arrive as
strings and scores may be `null`. Paging is `page.size` (at most 1000) plus
`page.number`; filters are `filter=field:op:value` (`eq`, `in`, `gte`, `lte`),
repeated filters AND, and `sort=` is ignored.

| Data | Endpoint | Asked for |
|---|---|---|
| Fixtures | `fixtures.darts.web.gc.pdcservices.co.uk/v2?page.size=1000&filter=startDate:gte:…&filter=startDate:lte:…` | One calendar month, paged while `meta.totalCount` says there is more |
| Match detail | `fixtures…/v2/{id}/timeline` | Only on the game page of a finished match |
| Order of Merit | `rankings.darts.web.gc.pdcservices.co.uk/v2/2YEAR?page.size=250` | PDC Players standings; the value is prize money in GBP |
| Premier League table | `rankings…/v2/PL-{year}` | Premier League standings (points only); last year's until this year's has entries |
| Players | `participants.darts.web.gc.pdcservices.co.uk/v2/?page.size=250&filter=isCurrentTourCardHolder:eq:1` | The followable players (~128 Tour Card holders) |
| Images | `images.gc.pdcservices.co.uk/fit-in/200x200/{file}` | Photos and logos, always resized: the originals run to megabytes |

**Times are UK wall clock with no zone.** `startDate` (`YYYY-MM-DD`) and
`startTime` (`HH:mm:ss`) are converted from `Europe/London`, which is also
`dayTimeZone(for:)`, so BST and GMT days both cut right. Before play the time
is an estimate that moves during a session; after play it is the actual start.
A match without a time sits at the start of its day as tentative.

One download per month serves every darts league (`PDCMonthCache`): it is held
for four minutes, under `SportsSyncService.freshness`, so each full refresh sees
new results while one refresh's leagues share a single request. Callers arriving
during a download wait for it; a failure is never cached as an empty month, and
that month is not asked again for a minute. A 429 is never retried
(`SportsHTTP`). An empty month is `[]`, so `SportsRefreshBackoff` applies.

| Feed `status` | Shown as |
|---|---|
| `Fixture` | Scheduled |
| `Live` | In progress (the feed has never been seen sending it) |
| `Result` | Final |
| `Postponed` | Postponed |
| `Abandoned` | Called off (`STATUS_ABANDONED`), not final |

**Results only.** Polled every two minutes through a World Championship session
(2026-12-18), the feed never reported `Live`: a match goes from `Fixture 0-0`
straight to `Result` when it ends, and the timeline stays empty during play. So
darts has no live poll, no live-score store and no per-match request on refresh
(`SportsSource.reportsLiveScores` is `false`).

The score is sets for a sets-format stage, else legs (`SportsFixture.scoreUnit`);
the card never shows legs per set, which only the timeline has. A draw not yet
made (`N/A vs N/A`, or either side unknown) is hidden until both players are
known. A World Cup of Darts side is a country's pair and is shown as the country.

Leagues are `pdc:darts/<slug>`, one per TV series, by `tournamentTypeID`
(`PDCSeries.slugsByType`; the slugs are synced, never rename them):

| Slug | Types |
|---|---|
| `world-championship` | 1 |
| `premier-league` | 3 (league nights), 54 (finals) |
| `world-matchplay` | 15 |
| `world-grand-prix` | 6 |
| `grand-slam` | 9 |
| `uk-open` | 4 |
| `players-championship-finals` | 30 |
| `european-championship` | 7 |
| `world-masters` | 19 |
| `world-series` | 18 (every World Series event) |
| `world-cup` | 17 |
| `players` (PDC Players) | Followed players only: all of the above plus floor events 29 (Players Championship) and 14 (European Tour) |

A player is followed as `pdc:darts/players:<participantID>` (kind `team`). Every
other type (qualifiers, Challenge and Development Tour, Women's Series, Q-School,
Youth…) is never shown.

## When requests are allowed

- **Without Lume Pro, never.** `SportsEntitlement.allowsRequests` is the one check.
  `SportsSyncService` gets it as `isEntitled` and asks before every refresh and
  poll. The league, team and game views ask the provider directly and check it
  themselves: locked, they show what is cached and send nothing, and they load
  once if the entitlement resolves while they are open (`SportsRequestKey`). In Settings › Sports, Manage Teams and Refresh Now
  carry the crown and open the paywall instead; Hide Scores sends nothing and
  stays free.
- **Automatically, only while a sports surface is on screen**: the Home row, the
  hub, a league or a game. Nothing is sent at launch, or on returning to the
  foreground with none of them visible.
- **Once, when the viewer asks for it**: opening a league or its teams, or
  Settings › Sports › Refresh Now. These need Lume Pro too.
- A game's detail is requested only once the game is live or final
  (`SportsFixtureState.hasEventDetail`), including one that starts while its sheet
  is open. League and team views read the disk cache before asking.
- **Darts is results-only.** The PDC feed never reports a match as live: it goes
  from `Fixture` to `Result` when the match ends. `SportsSource.reportsLiveScores`
  is `false` for `.pdc`, so the live poll never asks for a darts day, a refresh
  never asks for a single match, and the game page asks for the timeline only of
  a finished match (`SportsFixture.hasEventDetail`). The 5-minute `freshness` picks up
  results and moved start times; an empty month backs off like any other league.

The next section has the intervals. `SportsRequestEconomyTests` and
`SportsSyncGatingTests` count requests against a recording provider, so a change
that sends more of them fails there.

## `SportsCacheStore`

One `Codable` `SportsLeagueSnapshot` per followed league, written to
`Caches/Sports/{leagueId}.json` and replaced wholesale on every refresh. A
snapshot carries the league's `fixtures`, `standings` and `teams`, plus
`fetchedAt` and a separate `teamsFetchedAt` so the rarely-changing crest/colour
roster can be reused for a week instead of re-downloading `/teams` each pass. It
is a `nonisolated struct` so the background refresh reads and writes it without
hopping to the main actor. It lives in `Caches/` (like `ImageDiskCache`), not the
catalog store, because it is disposable.

`SportsStore` (`@MainActor @Observable`) is the in-memory front of the cache and
the single source every sports view reads. `SportsSyncService` fills it. There
is no refresh schedule: a snapshot is fresh for `freshness` (5 min), and every
surface that shows sports data (the Home rail, the hub) calls `refreshIfStale()`
as it appears, which re-fetches the months of each followed league past that age.
Standings are only re-fetched when missing, an hour old, or after one of the
league's games turned final. The app returning to the foreground, a follow change and Lume Pro
resolving after launch go through `refreshIfVisible()`, which does the same only
while a sports surface is on screen. A request arriving during a refresh waits for
it, then fetches only the leagues it did not cover that are still stale and not
backing off. There is no launch refresh: a Home rail with
no fixtures renders nothing and so never appears, and `HomeView.warmSports` asks
for it while Home is on screen. Without Lume Pro (`isEntitled` in `configure`) the
service sends nothing at all. While a sports
surface is visible a 60 s loop (paused during playback) does the same, and also
re-fetches, for each league holding a live or overdue game, only those games'
days, one request per provider day. The day poll leaves
`fetchedAt` alone, so it never postpones a league's full refresh. Neither refresh
moves a fixture backwards (final to live, live to scheduled) unless its kickoff
changed or it was postponed, so a lagging source can't undo a result. A darts
result also replaces the estimated start with the actual one, so against a held
result from a results-only source a copy with another start is no news either. A live copy
without a score keeps the cached live score, period and clock, which is what
carries a EuroLeague score over a relaunch when `Header` fails. A league that
answers empty — ESPN's shape for both a failure and an off-season league — stays
stale but is retried at most once a minute. If no fixture of the requested months
is cached either, it is probably off-season, and the wait doubles with each empty
answer up to 15 minutes. A missing table (a cup has none) backs off the same way.

## Tennis

ESPN has two tennis leagues, `tennis/atp` and `tennis/wta`, and neither looks
like a team sport. A scoreboard event is a whole tournament; its matches sit in
`groupings[]` per draw (men's singles, women's doubles…), not in `competitions`.
`ESPNClient+Tennis` makes each match its own two-sided fixture, and keeps only
the tour's own main-draw singles: the WTA feed carries a combined event's men's
draw too, and qualifying, doubles and TBD slots would add hundreds of cards a
month. `name` is the tournament and `round` its stage, which the card and the
detail sheets show as "China Open · Quarterfinal". A match not yet on an order
of play has `timeValid: false` and a placeholder start, so it shows "TBD".

A player stands in for a team: the athlete id is the team id, the country flag
is the crest (headshots exist only for the top players), and `sets` carries the
games per set while `score` is the sets won. `/teams` and `/standings` come back
empty, so the world ranking (`/rankings`, top 150) supplies both the followable
players and the table (`SportsStandingKind.player`). `/summary` is an HTTP 400
for every id, so a match has no timeline or stats. The channel matcher uses a
player's surname only, since a first name alone would match every namesake.
Tennis channels mostly air a tour-wide block for hours ("Live ATP & WTA: Die
Topspiele des Tages"), so a match with a real time slot also picks up any
programme naming its tour that is on air at its start, as the lowest tier
(`epgCompetition`), ranked by the tournament name ("Chengdu") in the headline.

## Darts follows

Darts has one league per PDC TV series plus **PDC Players** (`pdc:darts/players`),
the only league players are followed under: every darts competitor, whatever
series the match is in, is a team of that league, so a player is one synced key
(`pdc:darts/players:<participantID>`, kind `team`) everywhere. Its feed is the
followed players' matches across the TV series and the floor events (Players
Championship, European Tour), which appear nowhere else; following the league
alone, with no players, shows nothing. Because that feed changes with the
follows (`SportsLeague.listsFollowedPlayers`), `SportsSyncService` treats it as
stale whenever the followed players differ from those of its last pass, and
drops an unfollowed player's matches from the snapshot. Darts is never
pre-followed; the Darts section leads the browse order in GB, IE, NL and DE.

Darts players are matched on their surname, like tennis players, but only in a
programme or on a channel that mentions darts or the PDC. Darts guides mostly
name the session, not the match, so any programme naming darts or the PDC that
is on air at a match's start is offered as `epgCompetition`. Every darts phrase
contains "darts" or "pdc", so football's "Premier League" never matches the
darts one. `SportsFixture.scoreUnit` says whether the score counts sets or legs
(read off the stage, else the series: the World Championship and the World Grand
Prix are played in sets); the card's spoken summary says it.

A finished darts match's game page shows `DartsMatchSection` (legs per set, then
each player's 3-dart average, 180s, checkout % and highest checkout) in place of
the Timeline / Stats / Lineup tabs; with scores hidden it shows nothing. The
Order of Merit ranks on prize money (`StandingsColumn.prizeMoney`, GBP without
pence), the Premier League table on points. tvOS has no league page, so its
game page cuts a table to the top 32 plus any followed player below.

## Team colours and the crest fallback

Card washes, detail headers and stat bars tint from each team's `colorHex`,
through `TeamPalette`'s contrast floor. ESPN leaves many teams without a usable
colour — no County Championship or T20 Blast club has one, `/teams` 404s for
cricket, and plenty of clubs are `ffffff`/`000000`. For those, the refresh reads
the colour off the crest: `SportsCrestTint.dominantHex` takes the most common
saturated colour in a 96 px thumbnail that clears the same contrast floor,
skipping a colour's own dark anti-aliased edge. Monochrome or pale crests (Spurs,
Juventus, Dortmund) yield nothing and keep the neutral tint.

`SportsSyncService.publish` stamps the result into the snapshot's teams before
storing it, so views need no change. Known tints go in immediately; crests never
seen are fetched (in parallel, through `ImagePipeline`) after the snapshot is
already showing, then merged in. `SportsCrestTintCache` keeps every answer,
misses included, in `Caches/Sports/crest-tints-v1.json` — bump the version when
the extraction changes so old misses don't stick.

## `SportsChannelResolver` — fixture → channel

The resolver answers "which channels in *my* playlists carry this match?"
entirely off the main thread, on its own `ModelContext` in a detached utility
task (modelled on `EPGGuideLoader`). It returns plain `Sendable`
`ResolvedChannel` snapshots — nothing managed crosses back — and runs three
passes, each cheaper than the last only once the earlier ones have narrowed it:

1. **Candidate channels.** One scoped `LiveStream` fetch across *all* playlists,
   with hidden channels and parental-/user-restricted categories excluded in
   SQLite (not in Swift).
2. **Guide window.** One `EPGListing` fetch bounded by the union kickoff window
   *and* the candidate channel ids — never the unscoped time-only scan that once
   froze the guide. It is the one guide fetch that reads `listingDescription`:
   a conference programme ("Sonntags-Konferenz, 6. Spieltag") names its games
   only in the body, so the first 400 characters are searched too.
3. **Matching.** The pure `SportsMatcher` token logic in Swift, plus the viewer's
   remembered picks and a channel-name fallback.

### Ranking

Each candidate is tagged with the strongest signal that matched it, ordered by
`ResolvedChannelSource.rank` (lower is stronger); ties break on the weighted
match `score`, then on proximity to kickoff:

| Rank | Source | Signal |
|---|---|---|
| 0 | `userPick` | The viewer pinned this channel for this competition (`SportsChannelPicks`). |
| 1 | `epgTitleSubtitle` | The EPG programme names **both** teams together in one field (title *or* sub-title) — the fixture line itself. |
| 2 | `epgSingleField` | The EPG programme names both teams, but split across the title and sub-title. |
| 3 | `epgDescription` | Both teams appear only in the programme's description — a multi-game conference whose title says nothing about this fixture. |
| 4 | `channelName` | No EPG match; the channel's own name names both teams (`"DAZN 5 | Bayern vs Dortmund"`). |
| 5 | `epgCompetition` | A tour-wide block on air at the start that names no match (`"Live ATP & WTA: Die Topspiele des Tages"`) — tennis and darts, see `SportsChannelResolver+Competition`. Never confident: the block may not show this match. |

A team is "present" when any distinctive token from `SportsMatcher.tokens(for:)`
(aliases from the bundled `SportsTeamAliases.json`) appears as a whole word in a
`SportsMatcher.normalize`d haystack. EuroLeague clubs match on whole names
("real madrid", not "real" or "madrid") and never on their abbreviation, so
another club's football fixture isn't taken for their game.

### Race sessions

A race session (an F1 weekend card per session, see `expandedBySession`) has no
two teams, so `SportsChannelResolver+Racing` matches it on the **series**
(`SportsRaceMatcher.seriesPhrases`: "F1", "Formel 1", "Formula 1"…) and the
**session** named in the guide ("1. Freies Training", "Practice Two", "Quali",
"Das Rennen"…, in the app's languages). The same tiers apply:

| Tier | Race signal |
|---|---|
| `epgTitleSubtitle` | Series and this session together in one field — or the session on a series-named channel ("Sky Sports F1" · "1. Freies Training"). |
| `epgSingleField` | The series in the headline, the session split off or not named at all ("Formel 1 - Grand Prix von Aserbaidschan"); the kickoff window decides. |
| `epgDescription` | The series only in the description. |
| `channelName` | A series-named channel with nothing in its guide at the session's start. |

A programme naming a **different** session of the weekend, or a support series
(F2, F3, F1 Academy, Supercup), is never offered. The series phrase is cut before
session words are read, so the "1" of "Formel 1 Training" isn't practice 1.

### The `isConfident` rule

`isConfident` is set on **exactly one** channel per fixture, and only when a
single channel holds the strongest matched tier alone. If two or more channels
tie at the best rank, none is confident. This is the one case a live card offers
one-tap playback (a play glyph); otherwise the card opens a channel picker.
For a EuroLeague game, `SportsMatcher.allowsOneTap` also withholds it from a
programme that looks like football, or that names the clubs only in its
description, unless the programme or channel names basketball.
A darts match is never confident: the card always opens the picker.

## Adding another provider

1. Write a `nonisolated struct` conforming to `SportsDataProvider`, mapping the
   source's JSON to the shared value types in `SportsModels.swift` through
   all-optional DTOs (see `ESPNDTOs.swift`) — degrade to `[]`/`nil` on failure,
   never throw across a whole refresh, never retry a 429 and never cache a
   failure as empty. Check the API for live scores before building a live
   poll: the PDC's has none.
2. Encode the league id as `"{source}:{sport}/{slug}"` so snapshots, follows and
   picks stay namespaced per source. Add its leagues to `SportsCatalog`.
3. Add a `SportsSource` case (with its `reportsLiveScores` and `creditName`) and
   route it in `SportsProviderRouter`, the default provider of
   `SportsSyncService` and the detail views. `SportsEntitlement` gates it like
   the others; add the name to the Settings credit through `creditName`. Nothing in the hub, the
   store, the resolver or the views touches a client directly, so no UI changes
   are needed.
4. Team/league/venue names from any provider are shown **verbatim** and are not
   localised.
