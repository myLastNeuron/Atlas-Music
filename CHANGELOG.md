# Changelog

All notable changes to Atlas Music are documented here.
The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project uses [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

Release dates are in `YYYY-MM-DD` format. Entries in **Unreleased** are grouped
under the date the change first landed on `main`.

## [Unreleased] (since 2026-11-17)

### Added
- **Backup and restore** (2026-11-20): Advanced settings now has **Export
  data**, which saves a `.json` file to `Documents/Atlas Music`, and **Import
  data**, which restores a backup after showing what it will replace and when
  it was exported. For older backups in Downloads, pick the `.json` directly
  with Import data. A backup contains play history, playlists (songs, names,
  descriptions, covers and creation dates, but never the downloaded audio),
  likes, the profile name, fetched songs, dismissed songs and settings.
  Downloads, the profile photo and Spotify credentials stay on the phone.
- **First-run backup detection** (2026-12-01): the setup name screen scans
  `Documents/Atlas Music` and Downloads for valid Atlas backups while you can
  still use the screen. When a backup is found, it shows the previous
  username, export date and time, and counts for playlists, songs, likes,
  history and fetched songs. You can choose **Restore Previous Backup**,
  **Continue as New User**, or **Choose backup file** to pick another `.json`.
  Restoring uses the same validation and rollback-safe path as a manual
  import. The startup scan never asks for permission: Android 10+ uses
  MediaStore, and Android 7–9 only reads public folders when storage access is
  already granted.
- **Find backups on device** (2026-12-01): Advanced settings now has a
  **Backup & Restore** section with file import and a scan that lists up to 20
  distinct backups with their usernames, dates and library counts. On Android
  10+ the first manual scan opens the folder picker, and Atlas reuses that
  folder access. Use **Change folder** in setup or Advanced settings to search
  elsewhere. On Android 7–9 the manual scan asks for storage access. The app
  never asks for unrestricted file access during setup.
- **Automatic snapshots (opt-in, Beta)** (2026-12-27): Advanced settings can
  now save a backup automatically to
  `Documents/Atlas Music/snapshot.json`, replacing the previous snapshot.
  Choose an interval of 6 hours, 12 hours, 24 hours (default) or 7 days.
  Snapshots run only while the app is open; if a save is overdue when you
  reopen Atlas, it catches up once. If the library data cannot be read, the
  existing snapshot is preserved instead of being overwritten.

### Fixed
- **A restored playlist knows which songs are still downloaded** (2026-11-20):
  the backup file never carries offline state, so on a same-device restore,
  Library → Offline showed the audio while the playlist counted it as
  online-only, and deleting the playlist left its files behind. The offline
  set is now rebuilt from the phone's own downloads on import; on a new phone
  it stays empty.
- **A backup with no name no longer sends you back to setup** (2026-11-20):
  importing a file without a name cleared the profile name, and the entry
  screen opens onboarding when the name is empty, so a restore looked like it
  had wiped everything. The current name is kept unless the file carries one.
- **A failed import now changes nothing** (2026-11-20): the current library and
  settings are saved before a restore and put back if any write fails, and the
  error explains that instead of asking you to import the same file again.
- **Restored data obeys the app's own limits** (2026-11-20): history is capped
  at 50 entries, searches at 20 and dismissals at 400. A song listed twice in
  the file is kept once, and a restored like clears the "not interested" mark
  from the same file.
- **Import and export can no longer spin forever** (2026-11-20): pending
  picker and permission results now survive an Activity recreation (such as
  "Don't keep activities" or low memory) and are answered when the screen
  closes, so the row cannot get stuck on a spinner.
- **Export says which error happened** (2026-11-20): a denied storage
  permission on Android 7–9 is reported as a permission problem instead of
  "could not save the backup".
- **Revert update opens the release you pick** (2026-11-20): Android refuses
  to install an older version over the installed one, so every revert attempt
  ended with "App not installed". Each row now opens that tag's GitHub release
  page so you can download its APK. Rolling back still requires uninstalling
  Atlas first, which erases playlists and settings, so export a backup before
  doing it.
- **Video no longer disappears because a lookup failed** (2026-11-20): a
  video lookup now tells the difference between "this song has no official
  video" and "the lookup failed", so the Video option is not wrongly disabled.
- **Backups with decimal song durations restore correctly** (2026-11-29): a
  duration saved as `200.0` no longer drops the song during import. A backup
  save is also verified to confirm the file is visible before reporting
  success.
- **A stalled YouTube lookup gets one retry** (2026-11-18) instead of failing
  after 20 seconds, and a slow connection timeout hands over to the next
  client sooner.

## [2.4.0] - 2026-11-17

### Added
- **Full-screen video controls**: the landscape video now has a tap-to-show
  overlay with a timeline, previous/next song and play/pause. Double-tap the
  left or right half to seek 10 seconds back or forward. The controls fade
  after three seconds while the video plays. The square video and the player's
  own controls are unchanged.
- **Sleep timer**: pick a preset duration or enter a custom one (1–1440
  minutes). When the timer runs out, the current song finishes and playback
  pauses.
- **Cache controls**: Advanced settings shows how much space streamed songs
  use and has a **Clear cache** action. Downloaded songs are kept.

### Changed
- **The player grows out of the mini player**: tapping the mini bar now turns
  the bar itself into the full player over 260 ms. The card starts as the
  bar's rectangle, its edges sweep out to the full screen, the corners unfurl
  from rounded to square, and the cover artwork flies from the thumbnail into
  the big cover. Closing runs the same animation in reverse and lands back on
  the bar before the route closes. The screen behind stays still, and only the
  card's edges animate, so the transition does not rebuild the player every
  frame. This replaces the earlier container transform and 420 ms cross-fade.

### Fixed
- **The player runs at the screen's refresh rate, and closing no longer
  stutters**: the app window was stuck at Android's default 60 Hz even on
  high-refresh screens. It now requests the panel's peak refresh rate, capped
  by the user's refresh-rate setting. The mini bar and floating nav also skip
  their blurred-glass layers while the player card covers them. On a motorola
  edge 70 fusion, the measured close cost dropped from 9.7 ms to 4.3 ms with
  both frosted layers removed.
- **Opening and closing the player no longer visibly changes the glass
  frost**: the frosted blur now switches only while the mini bar or the open
  player page hides that bar, so the nav is already frosted when the card
  reveals it and the mini bar never flashes a change. Your colour tint is
  untouched.
- **Closing the player no longer stutters in Song mode**: the cover's slow
  breathing animation used to repaint the entire player window on every
  frame. It now repaints only the cover.
- **The song menu opens immediately**: liked and downloaded states now load
  after the menu appears instead of delaying the tap that opened it.
- **Lyrics translations stay aligned with the displayed lines**.
- **Video availability is checked while a song loads**: songs with no video
  are known before the player opens, and a pause pressed during loading is
  respected.

## [2.3.2] - 2026-11-08

### Added
- **Revert update**: Advanced settings now has a **Revert update** row that
  lists earlier APK releases on GitHub and installs the one you pick. (Later
  changed to open the release page, as noted under Unreleased.)
- **Pull to refresh**: drag down at the top of Search results, an artist page,
  or an artist's album list to show a refresh indicator and reload that page.
  Home already had it. Local lists (Library, Profile, History, Liked, Offline,
  playlist detail, Auto song fetch history) update live and have no pull
  gesture.

### Changed
- **Appearance slider**: the light/dark switch is now a three-stop slider:
  **Light**, **Grey** (the existing dark glass look) and **Dark+**, which keeps
  the same surfaces on a pure black backdrop for OLED screens. The choice is
  remembered, and an install from before the slider opens in Grey, or Light if
  that is what it had chosen.

### Fixed
- **Tapping the current song no longer restarts it**: tapping the song already
  playing now does nothing, keeping its position, play/pause state and
  audio/video mode. A finished track still starts over.
- **Pull to refresh shows that it happened**: the indicator stays up long
  enough to see, and rows swap to skeleton placeholders while loading instead
  of leaving stale content under a floating spinner.
- **Video opens the official video**: the Video toggle now uses one policy
  for both the catalogue and plain YouTube search: YouTube's official
  music-video classification, a label channel, or the artist's own channel.
  If no official video exists, it says so instead of playing an art track or
  reupload. A lookup that runs past its 15-second budget caches nothing, so
  Retry starts clean.
- **Repeat-one no longer swallows "Play next"**: a song queued from a row's
  menu now plays when the current track ends instead of the current track
  looping forever. Video mode behaves the same way at the video's end.
- **Repeatedly opening and closing the player can no longer black out the
  app**: the mini bar ignores taps while the full player is closing, and the
  navigation guard always stops at the first route.

## [2.3.1] - 2026-11-05

### Fixed
- **Better lyrics results**: Atlas now prefers timed (synced) lyrics over
  plain text, keeps searching when the first match has no timings, and does
  not cache a plain result as the final answer.
- **Lyrics sheet cleanup**: instrumental sections are shown with a music
  marker, filler lines such as `...` or `♪` are dropped, and unsynced lyrics
  are laid out correctly.

## [2.3.0] - 2026-11-03

### Added
- **Video, inside the player**: every song has a **Song / Video** toggle.
  Video streams the track's real video over HLS with fullscreen support, and
  the choice is remembered per track. Pick Video once and the next song stays
  in Video. The mini player shows the live video and carries the same running
  video into and out of the player, so closing the player keeps the video
  playing with sound. The timeline carries across both switches: Video opens
  at the song's position, and Song continues from there plus the time watched.
- **Real frosted glass, without the stutter**: the nav bar, mini player and
  sheets blur what is behind them. Panels inside a page keep the flat tint,
  since the page colour is all that is behind them.

### Fixed
- **Creating or renaming anything no longer crashes the app**: text
  controllers were disposed while the field was still on screen for the
  dialog's exit animation, which triggered a framework assertion and killed
  the UI. They now live as long as the dialog (playlists, renames, imports,
  Spotify keys, add song).
- **Video mode with no video still has working controls**: while the video
  resolves, or if it fails, play/pause and the slider control the song again.
- **Leaving Video before the video appears no longer leaves the song
  silent**: audio is paused only once the first video frame is ready, and a
  song paused for a video that never started is resumed when you switch back
  to Song.
- **The background video loader can't hijack a song you took back**:
  opening the player cancels the mini player's in-flight video instead of
  pausing the song seconds later and taking over the bar.
- **Repeat-one works in Video mode**.
- **Tapping the pinned *Play next* row plays it once** instead of replaying it
  when it ends.
- **Search in non-Latin languages returns the whole list**: the dedupe key
  kept only ASCII characters, so Cyrillic, Japanese, Devanagari and Arabic
  titles collapsed into one result.
- **Profile's playlist count ignores the system downloads playlist**, so the
  first download no longer reads as "1 playlist".
- **Tapping a song the content filter excludes plays the right next track**:
  it was inserted at its raw queue index, which counted dropped songs and put
  the playhead past the rows before it.
- **Listening stats credit the song you actually heard**: a skip used to be
  recorded against the incoming track, so recommendations avoided songs you
  play.
- **One player at a time**: the mini bar no longer opens a second player over
  an artist page (two videos and doubled sound); it returns to the open one.
- **The video must be the same song**: an upload that is a different song, a
  slowed/lo-fi/synthwave/remix variant, a cover or another creator's version
  is rejected instead of being shown as the official video. A found video
  must also name the song's artist or come from a label channel.
- **"1 song" instead of "1 songs"** in the playlist header, Library rows and
  the add-to-playlist sheet.
- **The cover no longer ghosts on the way to the full player**: the cover
  flight now carries the player's own artwork, pre-warmed before the route
  opens, so it is sharp and opaque from the first frame in both directions.
- **Leaving Video for Song gives the album art back**: the mini player no
  longer keeps the dead video's last frame instead of the song artwork.
- **The white/grey video box is gone**: closing and reopening the player in
  Video mode no longer throws or recreates the video controller; the same
  video survives the trip in both directions.
- **The mini player shows the live video in Video mode**, using the same
  controller so nothing restarts, pauses or doubles during the transition.
- **Switching modes never changes the play state**: a paused song opens its
  video paused, and a playing song keeps playing.
- **No artwork ghosting on the open transition**: the mini player thumbnail
  is hidden while the cover flies, so it does not show as a second image.
- **Paused stays paused across the mini player**: opening or closing the
  player does not start playback by itself.
- **The video keeps playing when you close the player**: the mini player's
  play/pause and progress bar drive the running video, and reopening the
  player picks it up where it is.
- **The Song/Video choice is remembered** through the mini player, the next
  track and an app restart; when a video ends, the queue advances into the
  next song's video.
- **Song → Video keeps the timeline** instead of restarting at 0:00.
- **Video → Song keeps the timeline**, continuing from the video position
  plus the time watched, including for separate music videos.

## [2.2.0] - 2026-10-25

### Added
- **Share a playlist as a QR code** (playlist menu → *Share Playlist*): the
  code carries the playlist name and every track, and *Share QR Code* shares
  it as an image through any app. Playlists too long for one code are split
  into numbered parts that cycle on screen and are all included in the image.
- **Import Atlas Music Playlist** (Library → Import): scan a shared playlist
  QR code with the camera or read it from a saved photo, and clone the
  playlist locally with no account, server or network. The clone is an
  ordinary editable playlist.

### Fixed
- **Playlist delete no longer lies**: a playlist that still holds downloads
  is protected, and the screen says so instead of closing as if it were gone.
- **Changing a playlist cover shows the new image immediately**, and *Remove
  cover* actually clears it.
- **Wrong lyrics**: the cache key now uses the whole title, so two songs by
  the same artist no longer share one lyrics entry.
- **UP NEXT**: tapping the pending *Play next* row plays it instead of showing
  "Could not play that song".
- **Recently Played** no longer lags one song behind, and tapping a repeated
  row starts at the row you tapped.
- **Search**: clearing the field cancels the in-flight search; playlist
  download progress can no longer exceed 100%.
- **Player slider**: the elapsed clock follows the thumb while dragging, and
  a track change clears a half-finished drag.
- **Auto finds**: deleting a find removes the entry you picked, and
  *Today*/*Yesterday* grouping survives daylight-saving changes.
- **Update check** distinguishes "could not reach GitHub" from "you're on the
  latest version"; a stalled APK download times out and leaves no partial
  file.
- **Find song**: dismissing the sheet cancels the capture, so the next attempt
  records immediately; Auto-listen can no longer start twice.
- **Auto-listen**: swiping the app away stops the microphone service instead
  of leaving a phantom "listening" notification.
- **Full player**: the cover only flies from the mini bar that opened it, and
  the player no longer morphs from a stale bar rectangle from an earlier
  screen.
- **YTMusic**: continuation pages are parsed, so search pages past the first
  no longer come back empty, and album/artist rows get their real length.
- **Playback**: a superseded load can no longer evict a healthy cached file; a
  false "completed" event reloads instead of parking the player; a superseded
  offline skip-search no longer overrides a newer tap; and resuming after
  connectivity returns plays the paused song.
- **Auto-listen / playback service**: wake and Wi-Fi locks are released on
  stop, and parked launch intents survive an Activity recreation.

## [2.1.0] - 2026-10-22

### Added
- **Up next in the full player**: the upcoming song is shown while the
  current track plays.
- **Check for updates** (Profile): reads the newest release from GitHub
  Releases, and when a newer version exists shows what changed, downloads the
  APK and hands it to the Android installer. Free and keyless — no server or
  API key. Includes release-signing setup (keystore and `release.yml`) so
  updates install over previous versions.
- The Profile version label now comes from the platform
  (`package_info_plus`) instead of a hand-typed string.
- `CHANGELOG.md`, a GitHub Actions workflow running `flutter analyze` and
  `flutter test`, README badges, a release-signing guide and per-ABI build
  instructions.

### Changed
- **The full player was remapped for a more premium feel**: cleaner layout,
  calmer spacing and a firmer visual hierarchy, with controls and artwork
  reading as one surface.
- **Smoother animations** across the full player and navigation: the
  mini-player cover flies into the full player as a shared-element (Hero)
  morph, the page eases in behind it (480 ms open / 420 ms close, emphasized
  curve), and entrance/glass surfaces no longer stutter.
- **Ambient background**: drifting washes no longer rebuild the blob stack
  every frame — each blob has its own repaint boundary and only its transform
  updates.
- **Search is no longer song-catalogue-only**: it merges YouTube Music's
  "Songs" results with plain YouTube video results, so slowed/reverb, remix,
  cover, lyric and sped-up uploads are visible. Non-music results (trailers,
  movies, TV, podcasts, interviews, long-form) are filtered out by
  `SongFilter.applySearch`.
- **RECOMMENDED FOR YOU** fills to exactly 15 songs from your taste pool: a
  strict pass, then a relaxed pass when the narrow pool falls short.
- **Release signing**: `android/app/build.gradle.kts` reads
  `android/key.properties` and uses that keystore when present, falling back
  to the debug keystore otherwise. See the README's *Signing a release*
  section.
- `flutter analyze` is clean (0 issues). The vendored `plugins/audio_service`
  copy is excluded, and hand-written code was brought to zero lints.
- `pubspec.lock` is committed so every contributor and release resolves
  identical dependency versions.

### Fixed
- The full player's artwork no longer pops into place on open: the landing
  spot stays empty while the mini-player cover morphs into it.
- The mini player and floating tab bar now follow the Transparency setting
  like every other glass surface.
- **UK playback stalled for 30 seconds then failed**: the manifest resolve
  downloaded YouTube's watch page (~1 MB) before asking the player API, all
  under one 30-second timeout. The watch page is no longer fetched, each
  YouTube client gets a 10-second budget inside a 25-second total, and errors
  name the client chain and elapsed time.
- **UK playback still failed after that**: on UK IPs YouTube answers
  anonymous VISIONOS/ANDROID_VR player calls with `LOGIN_REQUIRED` ("Sign in
  to confirm you're not a bot"), and IOS returns only ciphered URLs. The
  provider now fetches a `visitorData` token once per run and sends it with
  client payloads. IOS was dropped. First-load failures now show the real
  reason instead of only "No song playing".
- **First-run flow flashed the Home screen**: after entering a name, the
  preferences step briefly built the Home shell behind the avatar dialog.
  `_showHome` is now the single authority for the stage.
- **Entrance / onboarding jank**: `FadeSlideIn` (used by `Stagger`) and
  `fadeRiseTransition` animated `Opacity` over subtrees with no repaint
  boundary, repainting the whole child every frame. The child's raster is now
  retained so the fade composites a cached layer.
- `test/download_policy_test.dart` now returns 416 after the first short read,
  so the "truncated connection" assertion can actually fail.
- `test/resolver_strategy_test.dart` expected `bypassed` while the resolver
  emits `bypassing`; the test now matches.
- Codebase cleanup: removed dead code and unused helpers left by the player
  remap.

### Removed
- Hardcoded InnerTube API key, debug logging, dead source files, unused
  dependencies and build artifacts.

## [2.0.4] - 2026-10-16

### Changed
- F-Droid metadata added under `fastlane/`.

### Fixed
- The in-app updater is now hidden in builds installed from F-Droid, which
  handles updates itself.

## [2.0.3] - 2026-10-15

### Added
- **In-app update checker**: checks GitHub Releases for a newer version.

## [2.0.2] - 2026-10-15

### Changed
- Internal cleanup of provider cooldown machinery, Quick Picks ranking, dead
  model fields and documentation.

## [2.0.1] - 2026-10-15

### Changed
- Download cache retention extended from 7 days to 30 days.

## [2.0.0] - 2026-10-15

### Added
- **Find song**: records about 6 seconds of audio, fingerprints it and names
  the track, then resolves it to a playable YouTube song. Available from
  Profile or a Quick Settings tile.
- **Auto listen**: keeps naming songs in the background with a microphone
  foreground service, a Quick Settings tile, a launcher shortcut and a silent
  "Listening for music" notification. Recording never takes audio focus, so
  playback from Atlas or other apps continues.
- **Auto song fetch history**: a timestamped list in Profile with per-row
  removal and a delete-all action.
- "Developed by myLastNeuron" shown in the About dialog.

## [1.0.4] - 2026-10-10

### Fixed
- See-through nav bar and mini player, artist songs and test updates.

## [1.0.3] - 2026-10-07

### Changed
- Removed dead code and over-engineering across the app.

## [1.0.2] - 2026-10-03

### Added
- History page, unfiltered likes, playlist like, and general app updates.

### Fixed
- About shows a plain version number instead of the internal build stamp.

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
- **Android only.** There is no `ios/` folder and iOS builds are not
  supported.
- Release builds fall back to the debug keystore unless
  `android/key.properties` is present. See the README's *Releasing* section.

[Unreleased]: https://github.com/myLastNeuron/Atlas-Music/compare/v2.4.0...HEAD
[2.4.0]: https://github.com/myLastNeuron/Atlas-Music/compare/v2.3.2...v2.4.0
[2.3.2]: https://github.com/myLastNeuron/Atlas-Music/compare/2.3.1...v2.3.2
[2.3.1]: https://github.com/myLastNeuron/Atlas-Music/compare/v2.3.0...2.3.1
[2.3.0]: https://github.com/myLastNeuron/Atlas-Music/compare/v2.2.0...v2.3.0
[2.2.0]: https://github.com/myLastNeuron/Atlas-Music/compare/v2.1.0...v2.2.0
[2.1.0]: https://github.com/myLastNeuron/Atlas-Music/compare/v2.0.4...v2.1.0
[2.0.4]: https://github.com/myLastNeuron/Atlas-Music/compare/v2.0.3...v2.0.4
[2.0.3]: https://github.com/myLastNeuron/Atlas-Music/compare/v2.0.2...v2.0.3
[2.0.2]: https://github.com/myLastNeuron/Atlas-Music/compare/v2.0.1...v2.0.2
[2.0.1]: https://github.com/myLastNeuron/Atlas-Music/compare/v2.0.0...v2.0.1
[2.0.0]: https://github.com/myLastNeuron/Atlas-Music/compare/v1.0.4...v2.0.0
[1.0.4]: https://github.com/myLastNeuron/Atlas-Music/compare/v1.0.3...v1.0.4
[1.0.3]: https://github.com/myLastNeuron/Atlas-Music/compare/v1.0.2...v1.0.3
[1.0.2]: https://github.com/myLastNeuron/Atlas-Music/compare/v1.0.1...v1.0.2
[1.0.1+2]: https://github.com/myLastNeuron/Atlas-Music/releases/tag/v1.0.1
