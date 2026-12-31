<div align="center">

<img src=".github/assets/readme/lume-banner.webp" alt="Lume" width="640">

### A modern, native IPTV player for Apple platforms

Browse, search, and stream your Xtream Codes or **M3U/M3U8** playlists with a clean SwiftUI interface — Live TV, Movies, and Series, enriched with metadata, EPG, and watch progress that follows you across your devices.

<br>

<a href="https://apps.apple.com/us/app/lume-iptv-player/id6779551584">
  <img src="https://toolbox.marketingtools.apple.com/api/v2/badges/download-on-the-app-store/black/en-us?releaseDate=1700000000" alt="Download Lume on the App Store" height="48">
</a>

<br><br>

<a href="https://discord.gg/DMnQfr69Ug">
  <img src="https://img.shields.io/badge/Join_the_Community-5865F2?style=for-the-badge&logo=discord&logoColor=white" alt="Join the Lume Discord" height="48">
</a>
&nbsp;&nbsp;
<a href="https://github.com/sponsors/bilipp">
  <img src="https://img.shields.io/badge/Sponsor_on_GitHub-EA4AAA?style=for-the-badge&logo=githubsponsors&logoColor=white" alt="Sponsor Lume on GitHub" height="48">
</a>

<br><br>

[![App Store](https://img.shields.io/badge/Download-App%20Store-0A84FF?logo=apple&logoColor=white&labelColor=1f1f2e)](https://apps.apple.com/us/app/lume-iptv-player/id6779551584)
[![Platforms](https://img.shields.io/badge/platforms-iOS%20·%20iPadOS%20·%20macOS%20·%20tvOS%20·%20visionOS-1f1f2e?labelColor=1f1f2e)](#supported-platforms)
[![Swift](https://img.shields.io/badge/Swift-5.x-F05138?logo=swift&logoColor=white)](https://swift.org)
[![SwiftUI](https://img.shields.io/badge/UI-SwiftUI-0A84FF)](https://developer.apple.com/xcode/swiftui/)
[![SwiftData](https://img.shields.io/badge/Persistence-SwiftData-30B0C7)](https://developer.apple.com/documentation/swiftdata)
[![Issues](https://img.shields.io/github/issues/bilipp/Lume?color=F9EE00&labelColor=1f1f2e)](https://github.com/bilipp/Lume/issues)
[![License](https://img.shields.io/badge/license-AGPL--3.0-blue?labelColor=1f1f2e)](LICENSE)

</div>

---

## Table of contents

- [Overview](#overview)
- [Screenshots](#screenshots)
- [Features](#features)
- [Supported platforms](#supported-platforms)
- [Playback engines](#playback-engines)
- [Architecture](#architecture)
- [Project structure](#project-structure)
- [Getting started](#getting-started)
- [Configuration](#configuration)
- [Testing](#testing)
- [Roadmap](#roadmap)
- [Community](#community)
- [Contributing](#contributing)
- [Anti-piracy](#anti-piracy)
- [License](#license)

---

## Overview

**Lume** is a native IPTV client for the Apple ecosystem. It connects to your own
**Xtream Codes** provider or imports **M3U/M3U8** playlists, indexes the full catalog
locally with **SwiftData** for instant, offline-capable browsing, and plays everything
through a choice of five playback engines — from VLC's universal codec support to
Apple's native AVPlayer, plus [our own FFmpeg 9 engine](https://github.com/bilipp/LumeEngine)
and [AetherEngine](https://github.com/superuser404notfound/AetherEngine).

It is built entirely in **SwiftUI** with a single, platform-adaptive codebase that
runs on iPhone, iPad, Mac, Apple TV, and Apple Vision Pro. Content is enriched with
artwork, cast, trailers, and ratings from **TMDB** and **MDBList** (IMDb, Rotten Tomatoes,
Metacritic, Trakt, Letterboxd), and your viewing activity can be scrobbled to
**Trakt**, **Simkl** and **MDBList**.

> **Note** — Lume is a player only. It ships with **no channels, streams, or content**
> of its own. You bring your own Xtream Codes credentials or M3U playlist from a
> provider you are entitled to use. We do not condone piracy — please read the
> [**Anti-Piracy Policy**](ANTI_PIRACY.md).

---

## Screenshots

<div align="center">

<img src=".github/assets/readme/tvos-home.webp" alt="Lume on Apple TV — immersive home screen with hero carousel and trending rail" width="880">

**Apple TV** — immersive full-screen home with a crossfading TMDB hero and fold-based scroll snapping

<br>

<img src=".github/assets/readme/tvos-movie-hero.webp" alt="Lume movie detail on Apple TV with logo artwork, ratings and cast" width="880">

**Apple TV** — movie detail with TMDB backdrop, logo treatment, ratings, and metadata

<br>

<img src=".github/assets/readme/macos-home.webp" alt="Lume on macOS showing the home dashboard in a window" width="880">

**Mac** — the same catalog in a resizable window, with profile switching in the toolbar

<br>

<table>
  <tr>
    <td align="center" width="33%"><img src=".github/assets/readme/ios-home.webp" alt="Home dashboard on iPhone" width="250"></td>
    <td align="center" width="33%"><img src=".github/assets/readme/ios-movies.webp" alt="Movies browsing on iPhone" width="250"></td>
    <td align="center" width="33%"><img src=".github/assets/readme/ios-live-epg.webp" alt="Live TV program guide on iPhone" width="250"></td>
  </tr>
  <tr>
    <td align="center"><sub>Home</sub></td>
    <td align="center"><sub>Movies</sub></td>
    <td align="center"><sub>Live TV guide</sub></td>
  </tr>
</table>

**iPhone & iPad** — a hero carousel, poster rails, and a scrollable EPG timeline, all
adapted per size class

<sub>More shots — including iPad, the players, and the tvOS guide — live in
[`Assets/Screenshots/`](Assets/Screenshots).</sub>

</div>

---

## Features

#### 📺 Live TV
- Browse channels by category with logos and **EPG** data (now & next)
- Full **program guide** with a scrollable timeline
- **Custom EPG sources**: add external XMLTV feeds, refresh the guide on its own schedule, and sync manually — managed separately from playlist content
- **Catchup / time-shift** on both **Xtream Codes** (`tv_archive`) and **M3U/M3U8** playlists — M3U channels are picked up from their `catchup` / `catchup-type` attributes, covering the `flussonic` (and `flussonic-hls` / `fs`), `append`, `default` / `shift` (`catchup-source` template expansion), and `xc` schemes
- **Pause Live TV** (iOS, iPadOS, macOS, tvOS): pause a live channel and pick up where you left off, rewind up to the last 15, 30, 60 or 120 minutes (off by default; pick a length in Settings › Player), or skip ahead until you're back to live — with the default player engine
- **Guide history**: choose how far back the guide reaches on channels with catch-up — 12 hours (the default), 1, 2 or 3 days — in Settings › TV Guide; the provider's archive still decides how much of it can actually be replayed
- **Multi-View**: watch up to four channels at once in a 2 / 3 / 2×2 grid, with the audio on whichever tile you pick. Each tile can come from a different playlist, which helps if your provider allows only one connection per account (two tiles on the same account still need two connections)
- Channel zapping with recently-watched history
- **In-player channel browser** on tvOS (left-press overlay with category/channel grid)
- **Redesigned Live TV on tvOS**: a now-playing hero above the Guide shows the focused channel's live programme, time left and what's up next, beside a muted live preview of the channel (Lume Pro), over a glow tinted with the channel's logo colour — Small (the default, with two more guide rows), Large, Info Only or Off (the guide takes the full height) in Settings › Live TV; a glass category sidebar sits alongside both layouts
- **Guide or List** is chosen in Settings › Live TV on every platform (Guide by default on tvOS, List elsewhere)
- **Hold a channel** in the tvOS Guide to add it to Favorites or start Multi-View with it
- **Recording server (DVR)** (Lume Pro): pair a self-hosted [LumeRecorder](https://github.com/bilipp/LumeRecorder) server on your network, or sign in to your [Dispatcharr](https://github.com/Dispatcharr/Dispatcharr) server's DVR (API key or username + password; channels from playlists that Dispatcharr serves), from Settings › Live TV, record the live channel now or schedule a programme from the Guide, and play back finished and in-progress recordings on every device — from the Live TV toolbar, Settings › Live TV, or (optionally) the tvOS Live TV sidebar
- Favorite channels and per-channel management

#### 🏅 Sports Hub
- Follow your **leagues and teams** and get a Sports tab and Home rail of their fixtures — yesterday's results, today's games, and what's upcoming
- **150+ competitions** across football (every major European, American, Asian and African league, cups and national teams), the NFL, NBA, MLB and NHL, the EuroLeague, college sports, rugby union and league, AFL, cricket (IPL, T20 World Cup, Big Bash, County Championship and more), ATP and WTA tennis, PDC darts (the TV series, plus every match of the players you follow), lacrosse, Formula 1, IndyCar, NASCAR and the UFC
- **Live scores, standings, and full game detail** — timeline, team-stat bars, lineups, and F1 sessions with driver/constructor standings — from **ESPN**, the **EuroLeague** and the **PDC** (darts: results, legs per set, player stats and the Order of Merit)
- Sports data is requested only while a sports view or the Home rail is on screen, or when you ask for it
- **EPG-based channel matching** resolves each fixture to a channel already in *your* playlists, so one tap starts playback; when several channels carry a match you get a picker, and your pick is remembered
- Clean, Apple Sports / Strand-style cards tinted with each team's colours
- Followed teams and leagues **sync across your devices** via iCloud or Lume Cloud, per profile
- A **Lume Pro** feature; available on every platform and hideable from Settings

#### 🎬 Movies & Series
- Category-based browsing with poster grids and horizontal rails
- Rich detail views: plot, rating, cast, director, genre, runtime, release date
- **Cast pages**: select an actor to see their photo, biography, age and other roles, with the titles in your library first and ready to play (on Apple TV, library titles only)
- **External ratings** from IMDb, Rotten Tomatoes (critics & audience), Metacritic, Trakt, Letterboxd, and TMDB (via MDBList)
- Season / episode navigation with **per-episode progress**
- TMDB-enriched artwork, logos, and trailers
- Quality / source picker when multiple streams are available

#### 🏠 Home
- Personalized dashboard with a hero carousel
- **Immersive full-screen tvOS home** with TMDB backdrop, crossfading hero, and fold-based scroll snapping
- Continue Watching, Favorites, Recently Watched, and Trending rails
- **For You** rail — on-device recommendations from your watch history and favorites; thumbs-up / thumbs-down a suggestion to tune what you see next, with your votes syncing across devices via iCloud or Lume Cloud (can be turned off in Settings)
- **Home Screen widgets** (iPhone/iPad) — Continue Watching, Favorites, and On Now (EPG for favorite channels), each deep-linking straight into playback
- **tvOS Top Shelf** — Continue Watching and Favorites above the app icon, as poster rows or a backdrop carousel, configurable in Settings › Home

#### 🔎 Discovery & organization
- Global search across Movies, Series, and Live channels with type filtering — ignores accents and punctuation, matches words in any order, and tolerates small typos
- **Background content indexing** — matches the whole library against TMDB and builds on-device embedding vectors (Apple NaturalLanguage) as the foundation for semantic search
- Configurable sort options per category and content type
- Hide and reorder categories to taste
- **Select categories by language** — pick the languages you watch, preview the result, and Lume shows the matching categories and hides the rest
- Favorites and watched markers across every content type
- **Long-press to favorite** — hold a movie or series card anywhere in the app (right-click on macOS, pinch-and-hold on visionOS) to add or remove a favorite without opening its detail screen
- **Deep links** — open a title straight from a URL: `lume://movie/{tmdbId}` and `lume://series/{tmdbId}`

#### ⏱️ Watch tracking
- Automatic resume playback and progress tracking
- Auto-mark-as-watched at 90% completion
- **Next Up** overlay with auto-play for series episodes
- **Skip Intro / Recap** overlay during playback, powered by IntroDB skip windows
- **OpenSubtitles** search from the player's subtitle menu — find and load an external subtitle track for any movie or episode whose stream ships without one
- **Bazarr** subtitles — connect your own Bazarr server in Settings › Player and the subtitles it has already downloaded for a movie or episode show up in the same menu, above the OpenSubtitles results
- **Subtitle styles** — size, font, colour, background box, edge and position, with a live preview in Settings › Player › Subtitle Style (KSPlayer, Lume Engine and AVPlayer; VLCKit follows the size)
- **Aspect ratio** — Original, Fill, Stretch, 16:9 or 4:3 from the full-screen player's controls on every engine, with a default for new sessions in Settings › Player (Off by default); on iPhone, iPad and Mac trackpads, pinch out to fill the screen and pinch in to see the whole picture again
- Optional **Trakt** scrobbling — plus one-tap import of your existing Trakt watched history — and **TMDB** metadata enrichment
- Optional **Simkl** scrobbling via the OAuth 2.0 device flow, with watched-history import on connect and the manual re-import for later
- Optional **MDBList** sync via the OAuth 2.0 device flow — watched movies and episodes sync to your MDBList history, your history imports on connect (or on demand), and your MDBList watchlist gets its own Home row
- **Clear watch history** from Settings to reset progress, watched markers, and last-watched dates across all content
- **Now Playing integration** — lock-screen / Control Center metadata, artwork, and remote controls on every engine; playback on Apple TV surfaces on your iPhone's Apple TV remote
- **Live Activity + Dynamic Island** (iOS) — glanceable now & next programme with live progress on the Lock Screen; tap to jump straight back into playback. **Background downloads** get one too: progress, speed and ETA for the file closest to finishing plus how many are behind it, updated while Lume is closed; tap to open the downloads list

#### 👤 Profiles
- Multiple **user profiles**, each with its own watch history, progress, and favorites
- Switch profiles from the top-left of Home (iOS / macOS), on tvOS with the Siri Remote's **Play/Pause** button, which opens a quick-switch overlay for playlists and profiles, or from Settings on visionOS — Settings stays the place to add, edit and delete them
- Profiles and their state **sync across your devices** via iCloud, or via **Lume Cloud** — our own free, end-to-end encrypted sync backend, chosen in Settings › Sync
- **Parental controls**: mark profiles as child profiles, restrict categories (hidden from browsing and search), and protect them with a PIN required to leave a child profile or open Content Management

#### ⚙️ Library management
- Manage multiple playlists — **Xtream Codes**, **M3U/M3U8**, **Stalker portals**, and **media servers** (add / edit / delete / switch)
- M3U support: URL-based playlists, local file import, URL-tvg EPG auto-detection
- Stalker portal support: MAC-address authentication (with a generated default MAC), with short-lived stream URLs resolved on demand at playback time
- Media-server support: enter one URL and Lume auto-detects the kind —
  - **Jellyfin** and **Emby**: movie and TV-show libraries with artwork, ratings and plot; username + password, session-token auth. Titles with several versions (a server's multiple files, or AIOStreams' aggregated streams) open a source picker before playback, and shows that are only listed per show (AIOStreams) load their episodes when opened
  - **Plex**: movie and TV-show sections with artwork, ratings and plot; sign in with your Plex account, paste an `X-Plex-Token`, or connect token-free to a server that allows unauthenticated local access
  - **Silo**: enter the address you open Silo at; Lume signs in, finds Silo's Jellyfin-compatible service and syncs through it like a Jellyfin server (the server's Jellyfin compatibility must be turned on)
  - **WebDAV**: recursive folder walk, filenames parsed into movies and series; Basic auth, anonymous shares welcome
  - None of them carries live TV yet, and none downloads yet
- Server info at a glance: status, active connections, expiry
- **Content sync in the background** — keep browsing and watching while a playlist syncs, with step-by-step progress one tap away; it **prunes stale titles** the provider has dropped so the local catalog stays in step
- Scheduled **auto-sync** (every 6 hours, daily, every 3 days, or weekly)

---

## Supported platforms

Lume is a single SwiftUI codebase that adapts to each platform's idioms — including a
dedicated focus-driven interface and top-shelf branding on tvOS.

| Platform | Minimum OS | Devices |
|---|---|---|
| iOS / iPadOS | 18.0 | iPhone, iPad |
| macOS | 15.0 | Apple Silicon & Intel |
| tvOS | 18.0 | Apple TV 4K |
| visionOS | 2.0 | Apple Vision Pro |

> Liquid Glass and the iOS 26 navigation refinements are used where available and fall back to standard system materials on older OS versions.

---

## Playback engines

Lume ships with five interchangeable engines, ordered into a **priority list** in
**Settings**. Playback starts with your preferred engine and **automatically falls
back** to the next one whenever an engine can't play a stream, so a codec or stream
one engine chokes on is retried with another before any error is shown. The default
order is **AetherEngine → Lume Engine → KSPlayer → VLCKit → AVPlayer** (on visionOS,
where AetherEngine isn't available, Lume Engine leads). A list you have reordered
yourself is kept as is.

| Engine | Backend | Best for | Notes |
|---|---|---|---|
| **VLCKit** | VLCKit 4 (libVLC) | Maximum compatibility | Virtually any format/codec, hardware-accelerated 4K HDR, Picture in Picture, broadest IPTV support |
| **KSPlayer** | FFmpeg (FFmpegKit) | Wide IPTV support | Handles most formats common in IPTV streams; configurable decoder (FFmpeg / VideoToolbox) |
| **AVPlayer** | AVFoundation | HLS & MP4 | Native Apple player with **custom unified overlay** matching the other engines |
| **Lume Engine** | [LumeEngine](https://github.com/bilipp/LumeEngine) (FFmpeg 9) | Long-running IPTV streams | Our own engine, built from scratch for stability on live streams: Apple-owned A/V sync, supervised pipelines, MPEG-TS wraparound handled at the demux boundary, deinterlacing that keeps hardware decoding |
| **AetherEngine** | [AetherEngine](https://github.com/superuser404notfound/AetherEngine) (FFmpeg) | HDR & multichannel audio | Hardware decoding with a software fallback, HDR, multichannel audio, deinterlacing and Picture in Picture; plays HLS through Apple's native player where it can. Tunable in its engine options in **Settings** (decode path, deinterlacing, fast zap, buffering, audio, and on Apple TV *Match Content*). Not available on visionOS |

**Lume Engine** is developed in the open in its own repository —
[**bilipp/LumeEngine**](https://github.com/bilipp/LumeEngine) — where the
[design document](https://github.com/bilipp/LumeEngine/blob/main/PLAN.md) explains the
failure modes it is built to make structurally impossible.

**AetherEngine** runs muted in Multiview tiles and guide previews and never switches
the TV's display mode there.

Prefer a third-party app? Lume can hand streams off to an **external player** —
**Infuse**, **VLC** or **VidHub** — via their deep-link APIs, selectable in **Settings**.
Because not every app handles every stream — Infuse plays movies and series but no
live channels — the hand-off covers **movies & series** by default, and can be
switched to **live TV** or to both. Downloads always play in Lume, and playback falls
back to the built-in player when the selected app is not installed.

Send playback to the TV with **AirPlay** — a route picker sits in the player overlay.
Full-screen video is delivered through Apple's AVPlayer: on iOS and iPadOS, picking a
receiver while on the KSPlayer or VLCKit engine hands the current stream to AVPlayer
for the cast and resumes where it left off (formats AVPlayer can't decode fall back to
audio-only). On macOS the picker appears on the AVPlayer engine, which routes the
picked receiver directly.

On iPhone and iPad, the same player button also casts to **Chromecast** (Lume Pro;
AirPlay stays free). Pick a Google Cast device from Lume's device sheet and the stream
plays on Google's Default Media Receiver while the phone becomes a remote — play/pause,
skip, scrubbing, volume, and previous/next item. Xtream streams are sent as HLS when
the provider allows it. Xtream, M3U and Stalker sources can be cast; local downloads,
recordings and sources that sign in with request headers (WebDAV, Jellyfin, Emby,
Plex, Silo) can't, and the sheet says why. Closing the player keeps the TV playing,
with a mini-controller above the tab bar to pause, stop or reopen the remote. If the
receiver can't play a stream, Lume ends the cast and resumes on the device.

---

## Architecture

Lume follows a clean, layered SwiftUI architecture:

```
┌─────────────────────────────────────────────────────────┐
│  Views (SwiftUI)  — platform-adaptive screens & players  │
├─────────────────────────────────────────────────────────┤
│  Services         — networking, sync, playback, images   │
│    ├─ XtreamClient        Xtream Codes API + DTOs         │
│    ├─ M3UClient/Parser    M3U/M3U8 playlist import       │
│    ├─ StalkerClient       Stalker portal (MAC auth)       │
│    ├─ WebDAVClient        WebDAV share walk (PROPFIND)    │
│    ├─ JellyfinClient      Jellyfin/Emby libraries         │
│    ├─ PlexClient          Plex sections + X-Plex-Token    │
│    ├─ SiloClient          Silo sign-in + compat discovery │
│    ├─ TMDBClient          metadata / artwork enrichment   │
│    ├─ MDBListClient       aggregator ratings (IMDb, RT, …)│
│    ├─ TraktService        OAuth device flow + scrobbling  │
│    ├─ SimklService        OAuth device flow + scrobbling  │
│    ├─ MDBListService      OAuth device flow + scrobbling  │
│    ├─ OpenSubtitlesClient external subtitle search        │
│    ├─ BazarrClient        self-hosted subtitle library    │
│    ├─ ContentSyncManager  background catalog indexing     │
│    └─ ImagePipeline        cached async image loading     │
├─────────────────────────────────────────────────────────┤
│  Models (SwiftData) — Playlist · Category · LiveStream    │
│                       Movie · Series · Episode            │
│                       CastMember · EPGListing · ExternalRating │
└─────────────────────────────────────────────────────────┘
```

**Tech stack**

- **UI** — SwiftUI, adaptive across iOS / macOS / tvOS / visionOS
- **Persistence** — SwiftData (8 model types, local catalog index)
- **Playback** — VLCKit · KSPlayer (FFmpegKit) · AVPlayer · LumeEngine (FFmpeg 9, beta) · AetherEngine (FFmpeg; iOS, macOS, tvOS)
- **Networking** — `URLSession` with typed endpoints, retry/backoff, and error classification
- **Integrations** — TMDB (metadata), MDBList (ratings), Trakt & Simkl (device OAuth + scrobbling), OpenSubtitles and Bazarr (external subtitle tracks)
- **Localization** — 14 languages via String Catalogs (English, German, French, Spanish, Italian, Portuguese, Dutch, Polish, Turkish, Russian, Japanese, Korean, Simplified Chinese, Arabic), with right-to-left layout for Arabic

**Dependencies** (Swift Package Manager)

| Package | Purpose |
|---|---|
| [KSPlayer](https://github.com/kingslay/KSPlayer) | FFmpeg-based playback engine |
| [FFmpegKit](https://github.com/kingslay/FFmpegKit.git) | Media decoding backend for KSPlayer |
| [VLCKit](https://code.videolan.org/videolan/VLCKit) | VLCKit 4 playback engine |
| [LumeEngine](https://github.com/bilipp/LumeEngine) | Lume's own FFmpeg 9 engine — referenced as a local package, see [Build & run](#build--run) |
| [AetherEngine](https://github.com/superuser404notfound/AetherEngine) | Opt-in FFmpeg playback engine (LGPL v3 + App Store exception), pinned to an exact version behind the in-repo `LumeAetherBridge` package; brings [FFmpegBuild](https://github.com/superuser404notfound/FFmpegBuild) (FFmpeg, LGPL v2.1, dynamically linked) and [libdovi](https://github.com/quietvoid/dovi_tool) (MIT). Not linked on visionOS |

---

## Project structure

```
Lume/
├── LumeApp.swift            App entry point & SwiftData container
├── ContentView.swift        Root view / login gate
├── Models/                  SwiftData models & sort options
├── Services/
│   ├── Network/             Xtream, M3U, TMDB, MDBList, Trakt, Simkl, OpenSubtitles, Bazarr clients
│   ├── Sync/                Content sync manager & progress
│   ├── Player/              Playable media, settings, history, NextUp
│   └── Images/              Image cache & pipeline
├── Views/
│   ├── Home/                Dashboard, hero carousel, rails, tvOS fold
│   ├── LiveTV/              Channels & EPG guide
│   ├── Movies/ · Series/    Browse & detail views
│   ├── Player/              AVPlayer / KSPlayer / VLC engines, overlays, channel browser
│   ├── TV/                  tvOS-specific detail screens
│   ├── Settings/            Playlists, sync, Trakt & Simkl, player engine options, content mgmt
│   └── Components/          Reusable cards, toolbars, grids, ratings chips
└── Assets.xcassets/         App icon & tvOS brand assets

LumeTests/                   Unit & integration tests (Swift Testing)
LumeUITests/                 UI automation tests (XCTest)
Scripts/                     Build helpers (env injection, frameworks)
```

---

## Getting started

The easiest way to use Lume is to [**download it from the App Store**](https://apps.apple.com/us/app/lume-iptv-player/id6779551584) — available on iPhone, iPad, Mac, Apple TV, and Apple Vision Pro. To build from source, follow the steps below.

### Requirements

- **Xcode 26.4** or later
- An **Xtream Codes** account (server URL, username, password), an **M3U/M3U8 playlist URL**, a **Stalker portal** (portal URL + MAC address), or a **media server** (a Jellyfin, Emby, Plex or Silo base URL, or a WebDAV folder URL — credentials depend on the server)
- *(Optional)* a [TMDB](https://www.themoviedb.org/settings/api) API access token for metadata enrichment
- *(Optional)* a [Trakt](https://trakt.tv/oauth/applications) application for scrobbling
- *(Optional)* a [Simkl](https://simkl.com/settings/developer/new/) application for scrobbling (OAuth V2 — "TV, devices & command line" registration needs only the client id)
- *(Optional)* an [MDBList](https://mdblist.com/preferences/) API key for IMDb / Rotten Tomatoes / Metacritic / Trakt / Letterboxd ratings
- *(Optional)* an [MDBList](https://mdblist.com/developer/) "Device Code App" OAuth application for watched sync and the watchlist row (client id only, no secret)
- *(Optional)* an [IntroDB](https://introdb.app) API key for intro / recap skip windows
- *(Optional)* an [OpenSubtitles](https://www.opensubtitles.com/consumers) consumer API key for in-player subtitle search

### Build & run

```bash
# Lume expects LumeEngine as a sibling directory — clone both:
git clone https://github.com/bilipp/Lume.git
git clone https://github.com/bilipp/LumeEngine.git

# Build LumeEngine's FFmpeg xcframework once (~10-20 min, see its README)
cd LumeEngine
curl -sLo build/ffmpeg-9.0.1.tar.xz https://ffmpeg.org/releases/ffmpeg-9.0.1.tar.xz
build/scripts/build-ffmpeg.sh macos-arm64      # + ios-arm64 / tvos-arm64 for device builds
build/scripts/make-xcframework.sh

cd ../Lume
open Lume.xcodeproj
```

Select the **Lume** scheme and a target destination (iPhone, Mac, Apple TV, or Vision
Pro), then build and run (`⌘R`). On first launch, sign in with your Xtream credentials
or import an M3U playlist, and Lume will sync your catalog.

> Remote dependencies (KSPlayer, FFmpegKit, VLCKit, AetherEngine) are resolved automatically by Swift
> Package Manager on first build.
>
> **[LumeEngine](https://github.com/bilipp/LumeEngine) is different**: the project
> references it as a *local* package at `../LumeEngine`, so it must be cloned next to
> `Lume/` and its FFmpeg xcframework must be built before the project will resolve. Build
> the slices for the platforms you target — one `macos-arm64` slice is enough for a Mac
> build, `ios-arm64` / `tvos-arm64` for device builds.

**Code signing.** The project ships with the maintainer's Development Team
(`DEVELOPMENT_TEAM`) and bundle identifier (`com.bilipp.lume`). Simulator builds run as
is. To run on a physical device, open **Signing & Capabilities** for each target and set
your own team (and, if needed, a unique bundle identifier) — or clear the team for a
simulator-only build. Don't commit these personal signing changes back to the repo.

---

## Configuration

Optional integrations (TMDB, MDBList, IntroDB, OpenSubtitles, Trakt, and Simkl) are configured through a
repo-root `.env` file. The `Scripts/inject-env.sh` build phase reads it and injects the
values into the built app's `Info.plist` — keeping secrets out of source control. `.env`
is gitignored, and if it is missing the dependent features simply degrade gracefully
(e.g. the Trending rail hides).

Copy the template and fill in the keys you have:

```bash
cp .env.example .env
```

```dotenv
# TMDB — metadata, artwork & trailers
TMDB_ACCESS_TOKEN=your_tmdb_v4_read_access_token

# MDBList — IMDb, Rotten Tomatoes, Metacritic, Trakt & Letterboxd ratings
MDBLIST_API_KEY=your_mdblist_api_key

# IntroDB — intro / recap skip windows (read access works unauthenticated)
INTRO_DB_API_KEY=your_introdb_api_key

# OpenSubtitles — in-player subtitle search
OPENSUBTITLES_API_KEY=your_opensubtitles_api_key

# Trakt — watch scrobbling (device OAuth flow)
TRAKT_CLIENT_ID=your_trakt_client_id
TRAKT_CLIENT_SECRET=your_trakt_client_secret

# Simkl — watch scrobbling (OAuth 2.0 device flow, AUTH V2)
SIMKL_CLIENT_ID=your_simkl_client_id
SIMKL_CLIENT_SECRET=

# MDBList — watched sync + watchlist (OAuth 2.0 device flow, "Device Code App")
MDBLIST_CLIENT_ID=your_mdblist_oauth_client_id
```

Every key is optional — Lume builds and runs fine with an empty `.env` or none at all.

Trakt uses the **device OAuth flow** (no embedded web view), which works on tvOS as
well as iOS/macOS. Tokens are stored securely in the Keychain.

Simkl uses the **OAuth 2.0 device flow** (AUTH V2, RFC 8628) — likewise no web view,
so it works on every platform including tvOS, and access tokens are refreshed
automatically. A "TV, devices & command line" registration has no secret; the secret
line is only for a "Server apps & services" registration. Tokens are stored in the
Keychain as well.

MDBList account sync uses the **OAuth 2.0 device flow** too (RFC 8628), so it also
works on tvOS. Register a "Device Code App" at [mdblist.com/developer](https://mdblist.com/developer/)
— it has no secret, only `MDBLIST_CLIENT_ID`. That client id is separate from
`MDBLIST_API_KEY`, which is the app's own key for the ratings lookups.

OpenSubtitles needs both halves: the API key above identifies the build, while
*downloading* a subtitle needs a free [opensubtitles.com](https://www.opensubtitles.com)
account signed in under Settings → Integrations → OpenSubtitles (the daily download
allowance is per account). Searching works signed out. That session token is stored in
the Keychain too.

---

## Testing

Lume has an extensive test suite split across unit/integration tests (**Swift Testing**)
and UI automation (**XCTest**).

| Target | Framework | Coverage |
|---|---|---|
| `LumeTests` | Swift Testing | DTO decoding, URL building, API client & retry, models, sort options, sync progress & content sync, playable media, player settings, Trakt & Simkl token stores + watched importers + Simkl client, **MDBList sync client + watched importer**, content organizing, **M3U parser/classifier/sync**, **MDBList client**, **OpenSubtitles client & subtitle-search query**, **Next Episode resolver**, **Gzip file streaming** |
| `LumeUITests` | XCTest | App launch & performance, login flow, tab navigation, playlist detail, settings, **M3U playlist import flow** |

Run the full suite:

```bash
xcodebuild test \
  -project Lume.xcodeproj \
  -scheme Lume \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
```

Run a single target:

```bash
# Unit / integration tests only
xcodebuild test -project Lume.xcodeproj -scheme Lume \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
  -only-testing:LumeTests

# UI tests only
xcodebuild test -project Lume.xcodeproj -scheme Lume \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
  -only-testing:LumeUITests
```

Decoding tests run against real, anonymized API payloads in `ExampleData/`. Shared
helpers in `LumeTests/Helpers/TestHelpers.swift` provide an in-memory `ModelContainer`
and JSON loaders so tests need no bundle-resource setup.

---

## Roadmap

Planned features and enhancements are tracked as
[**GitHub Issues**](https://github.com/bilipp/Lume/issues).

---

## Community

<div align="center">

<a href="https://discord.gg/DMnQfr69Ug">
  <img src="https://img.shields.io/badge/Join_the_Lume_Discord-5865F2?style=for-the-badge&logo=discord&logoColor=white" alt="Join the Lume Discord" height="44">
</a>

### [discord.gg/DMnQfr69Ug](https://discord.gg/DMnQfr69Ug)

</div>

The Discord is the fastest way to get help and the best place to follow where Lume is
going:

- 🛟 **Support** — playlist, EPG, and playback troubleshooting with people running the
  same providers and devices
- 🐞 **Bug reports** — quick triage before (or alongside) a [GitHub issue](https://github.com/bilipp/Lume/issues)
- 🗺️ **Feature requests** — help shape what gets built next
- 🚀 **Releases** — every new version announced as it ships, plus beta feedback
- 💬 **Just hanging out** — talk to the maintainer and other users directly

One rule: **no piracy talk** — no requests for, or sharing of, streams, playlists, or
credentials. See the [**Anti-Piracy Policy**](ANTI_PIRACY.md).

---

## Contributing

> 💬 Question or feedback? The **[Discord](https://discord.gg/DMnQfr69Ug)** is usually
> faster than an issue — see [Community](#community).

Contributions are welcome! The short version:

1. Open an [issue](https://github.com/bilipp/Lume/issues) to discuss a bug or feature.
2. Fork the repo and create a feature branch off `main`.
3. Run `./Scripts/setup.sh` once to install the git hooks and lint/format tooling —
   [Lefthook](https://lefthook.dev), SwiftFormat, and SwiftLint are all vendored as
   Swift Package plugins, so you only need Xcode's Swift toolchain (no Homebrew or Mint).
4. Make sure the test suite passes before opening a pull request.

See **[CONTRIBUTING.md](CONTRIBUTING.md)** for the full guide — dev setup, coding style,
localization, commit conventions, and the PR checklist.

---

## Anti-piracy

Lume is a **player only** — it ships with no channels, streams, playlists, or media of
any kind, and it pre-configures no providers. Every stream you watch comes solely from
the Xtream Codes credentials or M3U playlist **you** supply.

We do **not** condone or support piracy. Use Lume only with content you are legally
entitled to access — a legitimate IPTV subscription, your own playlists, or
free-to-air and openly licensed streams. Requesting, sharing, or linking to pirated
streams, playlists, or credentials is **not allowed** in this repository, issues, pull
requests, or any community space, and may result in removal and bans.

Please read the full **[Anti-Piracy Policy](ANTI_PIRACY.md)** before opening issues or
joining the community.

---

## License

Lume is free software, licensed under the **GNU Affero General Public License v3.0
(AGPL-3.0)**. See [`LICENSE`](LICENSE) for the full text.

In short — you are free to use, study, modify, and redistribute Lume, but **any
project that incorporates this code must also be released as open source under the
AGPL-3.0**. This requirement extends to software offered over a network: if you run a
modified version of Lume as a network service, you must make your modified source
available to its users.

```
Copyright (C) 2026 Philipp Bischoff

This program is free software: you can redistribute it and/or modify it under the
terms of the GNU Affero General Public License as published by the Free Software
Foundation, either version 3 of the License, or (at your option) any later version.

This program is distributed in the hope that it will be useful, but WITHOUT ANY
WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A
PARTICULAR PURPOSE. See the GNU Affero General Public License for more details.
```

<div align="center">
<br>
<sub>Built with SwiftUI for iPhone, iPad, Mac, Apple TV & Vision Pro.</sub>
<br>
<sub>Questions, ideas, or bugs? <a href="https://discord.gg/DMnQfr69Ug"><b>Join us on Discord</b></a>.</sub>
</div>
