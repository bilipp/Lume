# Bazarr fixtures

Canned Bazarr **1.6.3** responses for the `BazarrClient` tests. Shapes were
observed against a local Bazarr 1.6.3 Docker container with Radarr and Sonarr
behind it; titles, ids, paths, cue text and the API key are fabricated.

## Loading fixtures in tests

`LumeTests` is a synchronized folder, so these files also land in the test
bundle (hence the unique `bazarr-` prefix: bundle resources are flattened).
Read them from disk with `bazarrFixture(_:)` in
`LumeTests/Helpers/TestHelpers.swift`, not through `Bundle`.

## Files

| File | Endpoint |
|---|---|
| `bazarr-status.json` | `GET /api/system/status` |
| `bazarr-error-401.json` | any endpoint with a wrong `X-API-KEY` (401) |
| `bazarr-movies.json` | `GET /api/movies?start=0&length=-1` |
| `bazarr-series.json` | `GET /api/series?start=0&length=-1` |
| `bazarr-episodes.json` | `GET /api/episodes?seriesid[]=7` |
| `bazarr-subtitle-contents-srt.json` | `GET /api/subtitles/contents?subtitlePath=…en.srt` |
| `bazarr-subtitle-contents-ass.json` | `GET /api/subtitles/contents?subtitlePath=…de.ass` |
| `bazarr-error-400-not-subtitle.json` | contents for a path that is not a subtitle (400) |

## Behaviour worth knowing

- Auth is the `X-API-KEY` header. Lume never sends `?apikey=`.
- `year` is a **string**; `imdbId` can be `""`. Neither list carries a TMDB id.
- A subtitle entry with a non-null `embedded_track_id` is a track inside the
  media file, and one with a null `path` has no file: neither is loadable, so
  both are dropped (`BazarrSubtitleFile.isExternalFile`).
- `subtitles/contents` returns parsed cues for `.srt` and `.ass` alike. Text can
  hold `\n`, `<i>` tags and ASS overrides such as `{\an8}`; timestamps come as
  `total_seconds` + `microseconds`. An older Bazarr without the endpoint
  answers 404, which maps to `BazarrError.unsupportedVersion`.
- The query is encoded strictly: Bazarr reads a bare `+` as a space, and file
  names can contain one.
