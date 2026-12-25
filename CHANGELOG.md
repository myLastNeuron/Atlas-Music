# Changelog

All notable changes to Atlas Music are documented here.
The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project uses [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added
- **Backup and restore**: Advanced settings now has Export data, which writes
  a `.json` into `Documents/Atlas Music`, and Import data, which restores that
  file after showing what it will replace and when it was exported. For older
  backups in Downloads, select the `.json` directly with Import data rather
  than granting access to the Downloads folder. The file carries play
  history, playlists (their songs, names, descriptions, covers and creation
  dates — never the downloaded audio), likes, the profile name, fetched songs,
  dismissed songs and settings. Downloads, the profile photo and Spotify
  credentials stay on the phone. Playlist covers are kept only on a phone that
  still has the image.
- **First-run backup detection**: the setup name screen now scans
  `Documents/Atlas Music` and Downloads for valid Atlas `.json` backups while
  it is already usable. When one is found it shows the previous username,
  export date/time, playlists, songs, likes, history and fetched-song counts,
  with **Restore Previous Backup** and **Continue as New User** choices;
  multiple backups can be selected. Restoring replaces the new profile and
  applies the backup through the same validation and rollback-safe path as a
  manual import. **Choose backup file** lets you select a `.json` even when
  other backups are found. The startup scan itself never
  asks for permission. On Android 10+ the scan uses MediaStore and needs no
  broad storage access; Android 7–9 reads the public folders only when
  storage access is already available.
- **Find backups on device**: Advanced settings now has a dedicated **Backup &
  Restore** section with the existing file import plus a new scan action that
  lists up to 20 distinct backups with their usernames, dates and library
  counts. On Android 10+ the first manual scan opens the folder picker.
  Atlas reuses folder access when available. Use **Change folder** in setup
  or Advanced settings to search elsewhere. On Android 7-9 the manual
  scan requests storage access. Onboarding never asks for file access
  automatically, and the app never asks for unrestricted file access.

### Fixed
- **A restored playlist knows which songs are still downloaded**: the file
  never carries offline state, so a same-device restore showed the audio in
  Library → Offline while the playlist counted as online-only, and deleting
  that playlist left its files behind. The offline set is now rebuilt from the
  phone's own downloads on import; on a new phone it stays empty, as before.
- **A backup with no name no longer sends you back to setup**: importing a
  file without a name cleared the profile name, and the entry screen opens on
  onboarding when the name is empty, so a restore looked like it had wiped
  everything. The name a phone already has is kept unless the file carries
  one.
- **A failed import now changes nothing**: the current library and settings
  are read before the restore and put back if any write fails, and the error
  says so instead of asking you to import the same file again.
- **Restored data obeys the app's own limits**: history is capped at 50
  entries, searches at 20 and dismissals at 400 like every other write, a
  song listed twice in the file is kept once (a duplicate like could not be
  un-liked in one tap), and a restored like clears the "not interested" mark
  the same file carried — liking is explicit taste everywhere else.
- **Import and export can no longer spin forever**: the pending picker and
  permission answers now survive an Activity recreation (Android recreates it
  under "Don't keep activities" and low memory) and are answered when the
  screen goes away, so the row cannot sit on a spinner with no way back.
- **Export says which failure it hit**: a denied storage permission on
  Android 7-9 is reported as such instead of as "could not save the backup".
- **Revert update now opens the release you pick instead of failing**: Android
  refuses to install an older versionCode over the installed one, so every
  revert attempt ended with "App not installed". Each row now opens that tag's
  release page, where its APK can be downloaded. Going back still requires
  uninstalling Atlas first, which erases playlists and settings (export a
  backup first from Advanced settings).

## [2.4.0] - 2026-11-17

### Added
- **Full-screen video controls**: the landscape video now has a tap-to-show
  overlay with a timeline, previous/next song and play/pause. Double-tapping
  the left or right half seeks 10 seconds back or forward, and the controls
  fade after three seconds while the video plays. The square video and the
  player's own controls are unchanged.

### Fixed
- **The player runs at the screen's refresh rate, and the close no longer
  stutters**: the app window sat on Android's default 60 Hz even on a 144 Hz
  panel (measured: launcher 90 Hz, Atlas 60 Hz), and the mini bar and floating
  nav kept their backdrop frosts live under every frame of the player's card
  (9.7 ms of raster per frame at 144 Hz). The window now asks for the panel's
  peak mode, capped by the user's own refresh-rate setting, and the mini bar
  skips its backdrop frost while the card covers it, without overriding the
  user's selected tint. Measured on a motorola edge 70 fusion: close raster
  9.7 → 4.3 ms with both frosts removed. The floating nav is exposed through
  almost the whole close, so it keeps its pass for the two 260 ms flights and
  skips it only while the settled player page covers the bar; the close now
  sits between those two numbers, with the mini bar's repeated pass still gone.
- **Opening and closing the player no longer visibly changes the glass frost**:
  the bars dropped their frost for the player's whole lifetime, but the
  floating nav is uncovered within the first ~30 ms of the close and stayed
  flat for the rest of the flight, then frosted again at landing. The frost now
  switches only while the card's opaque paper (mini bar) or the settled player
  page (nav) hides the bar, so the nav is already frosted when the card reveals
  it and the mini bar never shows the change either. The user's tint is
  untouched throughout.
- **Closing the player no longer stutters in Song mode**: the cover's slow
  breathing scale sat inside the page's repaint boundary, so every breath
  frame re-rasterised the whole window-sized player and the shrinking card
  dropped frames over it. The breath now repaints the cover alone. Video mode
  was already smooth because it has no breathing cover, and a paused song
  stopped the breath, which is why the stutter came and went.

### Changed
- **The player grows out of the mini bar**: tapping the bar now turns the bar
  itself into the full player. The card starts as the bar's own rectangle and
  its edges morph into the player's — the top sweeps up, the bottom down and
  the sides out to the window — while the corners unfurl from the bar's 22 px
  to square. The card's surface fades in over the first third, the page behind
  it is fully visible by four fifths, and the cover artwork flies from the
  thumbnail into the big cover on the same curve over the same 260 ms. Closing
  is that trip in reverse: the card collapses and
  lands back on the bar before the route goes. The screen below stays put the
  whole way, so the bar never dissolves under the card, and the page keeps the
  window's size while only the card's edges move — nothing is rebuilt or
  re-rasterised per frame. The rows that tick on their own (seek, transport,
  video, stats) and the blocks that change when the held updates land (heart,
  up-next) carry their own repaint boundaries, the cover art is decoded once at
  the same size the flight and the mini bar use (a layout change rescales that
  bitmap instead of decoding it again), and the held updates are applied on the
  frame after the card lands — so the frame that closes the flight does no page
  work and the card's edges meet the screen cleanly. Quicker and smoother than
  the container transform it
  replaces (and the 420 ms cross-fade before that, which read as a separate
  page fading in over the player).

## [2.3.2] - 2026-11-08

### Added
- **Revert update**: Advanced settings now has a **Revert update** row that
  lists every earlier APK release on GitHub and installs the one you pick.
  Android's installer confirms the downgrade; playlists and settings stay on
  the device.
- **Pull to refresh**: dragging down at the top of Search results, an artist
  page, or an artist's album list now shows a refresh indicator and reloads
  that page's data. Home already had it. Local lists (Library, Profile,
  History, Liked, Offline, playlist detail, Auto song fetch history) update
  live, so they deliberately have no pull gesture.

### Changed
- **Appearance slider**: the light/dark switch is now a three-stop slider —
  **Light**, **Grey** (the existing dark glass look) and **Dark+**, which keeps
  the same surfaces on a pure black backdrop for OLED screens. The choice is
  remembered, and an install from before the slider opens in Grey (or Light if
  that is what it had chosen).

### Fixed
- **Tapping the current song no longer restarts it**: playing or pausing a
  track happened through the same tile, so it reloaded as audio and the full
  player then switched it back to video. A tap on the song already committed
  to the player is now a no-op — its position, paused/playing state and
  audio/video mode stay as they are. A finished track still starts over.
- **Pull to refresh shows it happened**: a remote reload could resolve within
  a frame, so the indicator flashed and the pull looked like a no-op. The
  indicator now stays up long enough to register and the rows swap for the
  same skeleton placeholders Home shows while it loads, instead of stale
  content sitting under a floating spinner.
- **Video opens the official video, every time**: the Video toggle used to
  rank leftover search rows heuristically, so a label with a name outside a
  short list (YRF), a fan channel carrying a label word, or an artist credit
  written with "-" instead of "and" could lose to a plausible-looking upload.
  One policy now decides for both the catalogue and plain YouTube search:
  YouTube's official-music-video classification, a label channel, or the
  artist's own channel; a missing official video says so instead of playing an
  art track or a reupload. A lookup that outlives its 15 s budget caches
  nothing, so Retry starts clean instead of replaying the old fallback.
- **Repeat-one no longer swallows "Play next"**: with repeat-one on, a song
  queued from a row's menu now plays when the current track ends instead of the
  track looping forever. The native player applies repeat-one by rewinding
  without ever reporting completion, so the pinned song is taken at the rewind
  itself; Video mode does the same at the video's end.
- **Opening and closing the player repeatedly can no longer black out the app**:
  tapping the mini bar while the full player was still closing ran "go back to
  the player" against a route that had already left the navigator, so it popped
  the home route too and left an empty screen. The mini bar now ignores a tap
  during the close, and the pop guard always stops at the first route.

## [2.3.0] - 2026-11-03

### Added
- **Video, inside the player**: every song has a **Song / Video** toggle. Video
  streams the track's real video over HLS (adaptive quality, master playlist),
  with fullscreen, and the choice is remembered per track — pick Video once and
  the next song stays in Video. The mini player's square shows the live video and
  the cover flight carries that same running video into the player and back, so
  closing the player keeps the video playing with sound. The timeline survives the
  switch in both directions (Video opens at the song's position; Song continues
  from it plus the time watched).
- **Real frosted glass, without the stutter**: the nav bar, mini player and
  sheets blur what is behind them. Panels inside the page keep the flat tint,
  because the page colour is all that is behind them — the filter there cost a
  repaint every frame and showed nothing.

### Fixed
- **Creating or renaming anything no longer crashes the app**: the text
  controllers were disposed the moment the dialog's future returned, while the
  field was still on screen for the exit animation — the framework's
  `_dependents.isEmpty` assertion killed the whole UI. They now live exactly as
  long as the dialog does (playlists, renames, imports, Spotify keys, add song).
- **Video mode with no video still has working controls**: while the video
  resolves (or when it fails) the play/pause button and the slider drive the
  song again, instead of sitting dead while the music plays on.
- **Leaving Video before the video appears no longer leaves the song silent**:
  the audio is now paused only when the first frame is ready, and a song paused
  for a video that never started is given back on the way to Song.
- **The background video loader can't hijack a song you took back**: opening
  the player cancels the mini player's in-flight video instead of pausing the
  song seconds later and taking over the bar.
- **Repeat-one works in Video mode**: the video repeats the song instead of
  advancing the queue.
- **Tapping the pinned *Play next* row plays it once**: it no longer replays
  itself when it ends.
- **Search in non-Latin languages returns the whole list**: the dedupe key kept
  only ASCII, so every Cyrillic/Japanese/Devanagari/Arabic title collapsed into
  one result.
- **Profile's playlist count ignores the system downloads playlist** (Library
  already hid it), so a first download no longer reads as "1 playlist".
- **Tapping a song the content filter excludes plays the right next track**: it
  was inserted at its raw queue index, which counts the dropped songs and left
  the playhead past the rows before it.
- **Listening stats credit the song you actually heard**: a skip used to be
  recorded against the incoming track, so recommendations avoided what you play.
- **One player at a time**: the mini bar no longer opens a second player over an
  artist page (two videos, doubled sound); it returns to the open one.
- **The video is the song or nothing**: a video upload that is another song, a
  slowed/lo-fi/synthwave/remix variant, a cover, or another creator's "version"
  is rejected instead of being shown for the track ("Kesariya (Synthwave)" and
  "Often (Ethan Swope Version)" were both served as official videos). A found
  video must also name the song's artist or come from a label channel.
- **"1 song" instead of "1 songs"** in the playlist header, the Library
  playlist rows and the add-to-playlist sheet.
- **The cover no longer ghosts on the way to the full player**: the flight used
  to stretch the 42 px mini thumbnail over the whole morph, so the artwork
  arrived as a blurred, washed-out copy and only sharpened on landing. It now
  carries the player's own cover bitmap, pre-warmed before the route opens, with
  no fade over a placeholder — crisp and fully opaque from the first frame, both
  directions.
- **Leaving Video for Song gives the album art back**: switching to Song
  disposed the video without telling the handoff, so the mini player kept
  painting the dead video's last frame instead of the song's artwork.
- **The white/grey video box is gone**: closing and reopening the player in
  Video mode used to throw (a notifier written while the widget tree was locked,
  and a cover flight that recreated the video widget and then disposed the
  controller the mini player was still drawing). The video now survives the
  trip in both directions — same controller, no restart, no disposed frames.
- **The mini player is the video in Video mode**: its square shows the live
  video, and the cover flight now carries that running video up into the player
  and back down on close — the same controller, so nothing restarts, pauses or
  doubles up during the transition.
- **Switching modes never changes the play state**: a paused song opens its
  video paused (first frame on screen), and a playing one keeps playing.
- **No more artwork ghosting on the open transition**: the mini player's thumb
  is hidden while the cover flies (it is still mounted, so it lands decoded),
  instead of showing as a second image behind the flying cover.
- **Paused stays paused across the mini player**: opening or closing the player
  no longer starts playback by itself — a paused video comes back paused, and a
  paused video hands back to a paused song.
- **The video keeps playing when you close the player**: going back to the
  mini player no longer hands playback back to the audio stream. The video
  keeps running (sound included), the mini player's play/pause and progress bar
  drive it, and reopening the player picks the same video up where it is.
- **The Song/Video choice is remembered**: pick Video once and it stays for the
  next track, for the trip through the mini player, and after a restart. The
  next song keeps playing in Video instead of flipping back to Song, and when a
  video ends the queue advances into the next song's video.
- **Song → Video keeps the timeline too**: the video now opens at the song's
  position instead of restarting at 0:00, so the switch no longer looks like it
  lost the position and no longer pushes the song to its end on the way back.
- **Video → Song keeps the timeline**: the song now continues from its position
  plus the time watched in the video, including songs whose video is a separate
  music video, instead of dropping that watch time.
- **Playlist delete no longer lies**: a playlist that still holds downloads is
  protected, and the screen now says so instead of closing as if it were gone.
- **Changing a playlist cover shows the new image** immediately (the decoded
  image cache is dropped), and *Remove cover* actually clears it — `copyWith`
  could never clear a nullable field.
- **Wrong lyrics**: the cache key now uses the whole title, so two songs by the
  same artist no longer share one lyrics entry.
- **UP NEXT**: tapping the pending *Play next* row plays it instead of showing
  "Could not play that song".
- **Recently Played** no longer lags one song behind, and tapping a repeated
  row starts at the row you tapped.
- **Search**: clearing the field cancels the in-flight search; playlist
  download progress can no longer exceed 100%.
- **Player slider**: the elapsed clock follows the thumb while dragging, and a
  track change clears a half-finished drag.
- **Auto finds**: deleting a find removes the entry you picked (not a stale
  position), and *Today*/*Yesterday* grouping survives DST.
- **Update check** distinguishes "could not reach GitHub" from "you're on the
  latest version"; a stalled APK download times out and leaves no partial file.
- **Find song**: dismissing the sheet cancels the capture, so the next attempt
  records immediately; Auto-listen can no longer start twice.
- **Auto-listen**: swiping the app away stops the microphone service instead of
  leaving a phantom "listening" notification.
- **Full player**: the cover only flies from the mini bar that opened it (no
  more big-cover-into-thumb animation when opening an artist page), and the
  player no longer morphs out of a stale bar rect from an earlier screen.
- **YTMusic**: continuation pages are parsed (search pages past the first no
  longer come back empty) and album/artist rows get their real length.
- **Playback**: a superseded load can no longer evict a healthy cached file; a
  false "completed" event reloads instead of parking the player; an offline
  skip-search that a newer tap superseded no longer overrides it; resuming after
  connectivity returns plays the paused song, not whatever now sits at that
  queue index.
- **Auto-listen / playback service**: the wake + Wi-Fi locks are released on
  stop, and parked launch intents survive an activity recreate.

## [2.1.0] - 2026-10-22

### Added
- **Up next in the full player**: the upcoming song is now shown while the
  current track plays, so you can see what is coming without opening the queue.
- **Check for updates** (Profile): reads the newest release from the project's
  GitHub Releases, and when a newer version exists shows what changed, downloads
  the APK, and hands it to the Android installer. Free and keyless — no server,
  no API key. Includes the permanent release-signing setup (keystore +
  `release.yml` workflow) so updates install over previous versions.
- The Profile version label now comes from the platform (`package_info_plus`)
  instead of a hand-typed string, so it cannot drift from `pubspec.yaml`.

### Changed
- **The full player was remapped for a more premium feel**: cleaner layout,
  calmer spacing and a firmer visual hierarchy, with the controls and artwork
  reading as one surface instead of separate stacked blocks.
- **Smoother animations** across the full player and the app's navigation:
  the mini-player cover flies into the full player as a shared-element (Hero)
  morph, the page eases in behind it with a gentle rise (480 ms open / 420 ms
  close, emphasized curve), and the entrance/glass surfaces no longer stutter.
- **Full player motion** now reads as a transition, not a snap.
- **Ambient background**: the drifting washes no longer rebuild/relayout the
  blob stack every frame — each blob is prebuilt with a RepaintBoundary and
  only its transform updates, removing a constant per-frame cost on every
  screen.
- **Search is no longer song-catalogue-only**: it merges YouTube Music's
  "Songs" results with plain YouTube video results, so slowed/reverb, remix,
  cover, lyric and sped-up uploads are visible. Non-music (trailers, movies,
  TV, podcasts, interviews, long-form) is filtered out by the new
  `SongFilter.applySearch`.
- **RECOMMENDED FOR YOU** now fills to exactly 15 songs from the user's taste
  pool: a strict pass, then a relaxed pass (personal-signal gate and per-artist
  cap loosened) when the narrow pool falls short. Capped at 15.
- **Release signing**: `android/app/build.gradle.kts` now reads
  `android/key.properties` and uses that keystore when present, falling back to
  the debug keystore otherwise. See the README's *Signing a release* section.
- `flutter analyze` is now clean (0 issues). The vendored `plugins/audio_service`
  copy is excluded from analysis, and the hand-written code was brought to zero
  lints: `const` constructors, curly braces in flow control, the deprecated
  `cacheExtent` → `scrollCacheExtent` migration, and 14 `BuildContext`-across-async-gap
  sites that now capture `Navigator`/`ScaffoldMessenger` before awaiting.
- `pubspec.lock` is committed (this is an app, not a library) so every contributor
  and release resolves identical dependency versions.

### Added
- `CHANGELOG.md`.
- GitHub Actions workflow running `flutter analyze` and `flutter test`.
- README badges, release-signing guide, and per-ABI build instructions.

### Fixed
- The full player's artwork no longer pops into place on open: the landing
  spot stays empty while the mini-player cover morphs into it, so the cover
  arrives with the Hero instead of appearing instantly under the fading page.
- The mini player and the floating tab bar now follow the Transparency setting
  like every other glass surface (they were pinned to a solid tint).
- **UK playback stalled for 30s then failed with `manifest failed ...
  TimeoutException`**: the manifest resolve downloaded YouTube's watch page
  (~1 MB, UK consent path) before asking the player API, all under one 30s
  timeout. The watch page is no longer fetched, each YouTube client now gets
  a 10s budget inside a 25s total, and the failure detail names the client
  chain and elapsed time.
- **UK playback still failed after that (`No song playing` in ~1.5s)**: on UK
  IPs YouTube answers anonymous VISIONOS/ANDROID_VR player calls with
  `LOGIN_REQUIRED` ("Sign in to confirm you're not a bot"), and IOS returns
  only ciphered URLs. The provider now fetches a `visitorData` token once per
  run and injects it into the client payloads — measured: VISIONOS goes from
  `LOGIN_REQUIRED` to `OK` with direct audio URLs. IOS was dropped (no usable
  URLs). A first-load failure now also shows its real reason instead of only
  "No song playing": the player banner and the toast no longer depend on a
  song still being loaded.
- **First-run flow flashed the Home screen**: after entering a name,
  `WelcomeScreen` set `_name` while the preferences step was still unflagged,
  so `_stage()` briefly built the Home shell behind the avatar dialog before
  swapping to preferences. `_showHome` is now the single authority for the
  stage (the redundant `_showPreferences` flag is gone).
- **Entrance / onboarding jank**: `FadeSlideIn` (used by `Stagger`) and
  `fadeRiseTransition` animated `Opacity` over subtrees with no
  `RepaintBoundary`, so every frame of the entrance repainted the entire
  child. That is very expensive on the heavy first-run screens. The child's
  raster is now retained, so the fade/rise composites a cached layer instead.
- `test/download_policy_test.dart` mock server never truncated the response, so the
  "truncated connection" assertion could not fail; it now returns 416 after the
  first short read.
- `test/resolver_strategy_test.dart` asserted the string `bypassed` while the
  resolver emits `bypassing`.
- Codebase cleanup: removed dead code and unused helpers left behind by the
  player remap, and brought the touched screens back to a single, smaller shape.

### Removed
- Hardcoded InnerTube API key, all debug logging, dead source files, unused
  dependencies, and build artifacts. The repository is 1.1 MB.

## [1.0.1+2] - 2026-09-29

### Added
- Song search via YouTube Music, with a plain YouTube fallback for tracks
  that only exist as videos.
- Full-screen player: artwork, seek, shuffle, repeat, like, download.
- Background playback with notification and lock-screen controls.
- Offline downloads backed by a validated, size-capped cache.
- Synced lyrics from LRCLIB (no API key required).
- Playlists: create, import from YouTube, cover art, download whole playlist.
- Spotify playlist import using your own Client ID and secret.
- On-device recommendations (Quick Picks) with language and duration filters.
- Onboarding taste preferences and a profile screen.

### Notes
- **Android only.** There is no `ios/` folder and iOS builds are not supported.
- Release builds fall back to the debug keystore unless
  `android/key.properties` is present. See the README's *Releasing* section.

[Unreleased]: https://github.com/myLastNeuron/Atlas-Music/compare/v1.0.1...HEAD
[1.0.1+2]: https://github.com/myLastNeuron/Atlas-Music/releases/tag/v1.0.1
