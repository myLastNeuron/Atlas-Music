# Podcasts Phase 0 — live metadata probe evidence

Probe date: 2026-12-28. Public YouTube Music InnerTube only (no media/download):
`POST https://music.youtube.com/youtubei/v1/{search,browse,next}?alt=json&prettyPrint=false`
with the app's `WEB_REMIX` context (`clientVersion` `1.<yyyymmdd>.01.00`, `hl=en`, `gl=US`) and headers.
Raw (unsanitized) responses were captured during the probe outside the repo; fixtures below are
trimmed from them.

## Search params (verified against ytmusicapi source)

From `ytmusicapi/parsers/search.py` `get_search_params()` / `_get_param2()`:
prefix `EgWKAQ`, suffix `AWoMEA4QChADEAQQCRAF`, filter code in the middle.

| Filter | Code | Full `params` |
|---|---|---|
| songs | `II` | `EgWKAQIIAWoMEA4QChADEAQQCRAF` (matches app) |
| videos | `IQ` | `EgWKAQIQAWoMEA4QChADEAQQCRAF` (matches app) |
| podcasts | `JQ` | `EgWKAQJQAWoMEA4QChADEAQQCRAF` |
| episodes | `JI` | `EgWKAQJIAWoMEA4QChADEAQQCRAF` |

**Important:** `podcasts` (`JQ`) is NOT an episode search. It returns shelf "Podcasts" of
**channels/creators** (`browseId: UC…`, title + creator subtitle, no videoId/overlay). The episode
search is `episodes` (`JI`): shelf "Episodes", every row `MUSIC_VIDEO_TYPE_PODCAST_EPISODE`.
`searchPodcastEpisodes` must use `EgWKAQJIAWoMEA4QChADEAQQCRAF`.

## What the live shapes actually are

### Episodes search (`params = …JI…`) — English & Hindi
- Shelf title `Episodes`, 20/20 `musicResponsiveListItemRenderer` rows, all classified
  `MUSIC_VIDEO_TYPE_PODCAST_EPISODE` (`_videoType` reads it correctly today).
- Row = 2 flex columns: title (nav `browseEndpoint.browseId = MPED<videoId>`) and subtitle
  `"Dec 20 • Lex Fridman Podcast"` (show run nav `browseEndpoint.browseId = MPSPPL…`).
  `playlistItemData.videoId` is present. Live row subtitle is only the show name
  (`"Arnab LIVE | …"`) and carries `badges[0].liveBadgeRenderer`.
- **There is no duration in episode search rows** — no clock in the subtitle, no
  `fixedColumn`/`fixedColumns`, no time-like text in any row.
- Consequences for current `_toSong` (if reused unchanged):
  - duration = 0 (not `H:MM:SS`, not fixed-column);
  - `_artistFrom` returns the date (`"Dec 20"`) because the first run before `•` is the date,
    not the show. A podcast row parser is needed in Phase 2.
- Hindi query `हिंदी पॉडकास्ट` returns the same shape with Devanagari titles; UTF-8 decodes fine.

### Show browse (`browseId = MPSP…`, from episode subtitle or channel "Podcasts" card)
- `contents.twoColumnBrowseResultsRenderer`:
  - header `tabs[0].tabRenderer.content.sectionListRenderer.contents[0].musicResponsiveHeaderRenderer`
    (`title`, `straplineTextOne` = author, `description`, `thumbnail`);
  - episodes `secondaryContents.sectionListRenderer.contents[0].musicShelfRenderer.contents`:
    `musicMultiRowListItemRenderer` (MMRIR), 20 rows + `continuations[0].nextContinuationData`.
- MMRIR row: `title.runs[0].navigationEndpoint.browseEndpoint.browseId = MPED…`,
  `onTap.watchEndpoint = {videoId, … musicVideoType: MUSIC_VIDEO_TYPE_PODCAST_EPISODE}`,
  `subtitle` = `"views • date"`, duration in
  `playbackProgress.musicPlaybackProgressRenderer.durationText.runs[1].text` as **human text**:
  `"2 hr 33 min"`, `"5 hr 15 min"`, `"20 min"`, `"10 min 4 sec"`, `"7 min 1 sec"`.
- Continuation (`browse` with continuation token in body or `ctoken` query) returns
  `continuationContents` with ~100 more MMRIR rows, still no `musicResponsiveListItemRenderer`.
  Existing `parseAlbumJson`/`_shelfSongs` read MRLIR only → returns `[]` for a show browse.

### Creator/channel browse (`browseId = UC…`, from `podcasts` filter)
- `header.musicVisualHeaderRenderer` (title/thumbnail); `contents.singleColumnBrowseResultsRenderer`
  tab sections are carousels: **"Latest episodes"** (10 MMRIR rows with `durationText`),
  **"Podcasts"** (1 `musicTwoRowItemRenderer` card with `navigationEndpoint.browseEndpoint.browseId = MPSP…`),
  plus "Videos" and "Playlists" carousels.

### Episode browse (`browseId = MPED<videoId>`)
- `twoColumnBrowseResultsRenderer` header `musicResponsiveHeaderRenderer` with
  `progress.musicPlaybackProgressRenderer.durationText = " • 2 hr 33 min"`, title + author.

### `next` / `radio()` for an episode
- `next` `{videoId, playlistId: "RDAMVM<videoId>", isAudioOnly: true}` → `playlistPanelRenderer`
  has 11 rows: row 0 = seed episode (`MUSIC_VIDEO_TYPE_PODCAST_EPISODE`, `lengthText "2:33:49"`),
  rows 1–10 are **unrelated `MUSIC_VIDEO_TYPE_ATV` songs** (e.g. "Dilruba Dilnasheen",
  "Rockabye Baby"). `RDAMVM` is song-radio, not podcast-related → radio is unusable for
  "More like this"; deferral in the plan is correct.
- `next` with only `{"videoId": "…"}` returns 1 row = seed episode with exact clock
  `lengthText` `"2:33:49"` (~18.5 KB), one request per episode.

### Batch queue metadata (`music/get_queue`) — verified in Phase 2
- `POST /youtubei/v1/music/get_queue` with `{"videoIds": [id, …]}` returns `queueDatas[]`
  (same order), each `content.playlistPanelVideoRenderer` with `videoId`, `title`,
  `longBylineText` (show name + run link `browseEndpoint.browseId = MPSP…`), exact clock
  `lengthText` (`"2:33:49"`, `"20:08"`, `"4:19"`), thumbnail, and `badges` when live.
- Live rows have **no `lengthText`** and `badges: [{"liveBadge": …}]`; the positive-duration
  gate drops them. One batch call hydrates a whole search page (no per-episode `next` storm).

### Videos-params fallback (`params = …IQ…`)
- Shelf "Videos", 20 rows: only 2 are `MUSIC_VIDEO_TYPE_PODCAST_EPISODE`, 18 are UGC.
- UGC rows carry duration in subtitle (`"Channel • views • 1:22:35"`, H:MM:SS parsed by
  `_durationFrom`), but **podcast rows have subtitle `"May 27, 2020 • TRANCELATION"` and no
  duration either**. Fallback gives classification with poor recall and still no durations.

## Resolution chosen in Phase 2

Episode search rows still carry no duration, so `searchPodcastEpisodes` tags/parses them
(show name as artist/channel via the `MPSP…` subtitle run, `isPodcast: true`) and hydrates one
page's episodes with a single batch `music/get_queue` call. Positive duration gate + live badge
drop live/unverifiable rows. `resolvePodcastShowId(name)` maps the show name to its `MPSP…`
browseId from episode-search rows; `browsePodcastShow` parses MMRIR rows with human durations
(`"2 hr 33 min"`, `"10 min 4 sec"`, `"20 min"`), following continuations. `podcastCreatorEpisodes`
uses the show browse and falls back to a name-filtered `searchPodcasts`. `podcasts` (`JQ`)
channels and `RDAMVM` episode radio remain unused (probe findings above).

## Fixtures

All are real responses trimmed to the listed rows and parser-relevant fields. Sanitized out:
tracking/click tokens, menus, responseContext, continuation tokens, volatile progress tokens,
and thumbnail signature query strings (`?sqp=…&rs=…`); public titles/ids/browseIds/durations kept.

| File | Real content |
|---|---|
| `episode_search_en.json` | `Lex Fridman Podcast` episodes search (`…JI…`), 2 rows, MPED/MPSP nav, PODCAST_EPISODE |
| `episode_search_hi.json` | Hindi episodes search, 2 Devanagari rows from two shows (BBC Hindi bulletin, Centurion's Podcast) |
| `episode_search_live_en.json` | Episodes search with live row (`badges[0].liveBadgeRenderer`, show-only subtitle) + regular row |
| `videos_search_fallback_en.json` | Videos params: UGC row with `1:22:35` + PODCAST_EPISODE row with date-only subtitle (no duration) |
| `songs_search_control_en.json` | Songs params control: Wonderwall row, `MUSIC_VIDEO_TYPE_ATV` |
| `show_browse_en.json` | Lex Fridman show `MPSPPL…`: header + 2 MMRIR rows, durations `2 hr 33 min`, `5 hr 15 min` |
| `show_browse_short_en.json` | NPR News Now `MPSPPL…`: 2 MMRIR rows, `10 min 4 sec`, `7 min 1 sec` |
| `show_browse_hi.json` | BBC Hindi Bulletin `MPSPPL…`: 2 MMRIR rows, duration `20 min`, Hindi titles |
| `get_queue.json` | `music/get_queue` batch for 2 EN episodes (`2:33:49`, `3:40:02`), 2 HI episodes (`20:08`, `11:35`), live row (no `lengthText` + `liveBadge`), ATV control (`4:19`) |
