import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/song.dart';
import '../screens/player_screen.dart';
import '../services/audio_service.dart';
import '../theme/app_theme.dart';
import 'app_transitions.dart';
import 'friendly_error.dart';

/// `ScaffoldMessenger` lookups that capture the *current* `BuildContext` at
/// the moment of the call.
///
/// Dart's `BuildContext` was made non-nullable, which makes `context.mounted`
/// statically false in a `Future` body (a known analyzer limitation). This
/// wrapper keeps the capture explicit and readable while still resolving the
/// correct context after an `await`.
ScaffoldMessengerState messengerOf(BuildContext context) =>
    ScaffoldMessenger.of(context);

/// Plays a song and shows a snackbar instead of failing silently.
/// Push-first: player opens instantly, load happens behind it. Old
/// push-after-load made a delayed push land right after a skip tap,
/// looking like skip itself navigated.
Future<void> playSongs(
  BuildContext context, {
  required Song song,
  required List<Song> queue,
  required int index,
  bool autoplayOnEnd = true,
  String? queueOrigin,
}) async {
  final podcast = song.isPodcast || queueOrigin == 'podcast';
  void retry() {
    if (!context.mounted) return;
    playSongs(context,
        song: song,
        queue: queue,
        index: index,
        autoplayOnEnd: autoplayOnEnd,
        queueOrigin: queueOrigin);
  }

  try {
    final audio = context.read<AudioPlayerService>();
    // Tapping the song that is already loaded is a no-op: do not restart it,
    // do not resume a paused song, and do not let a reload flip its
    // audio/video state (the mini player could show audio while the saved
    // preference still opened the full player as video).
    if (audio.isCurrent(song)) return;
    // A new manual pick means the sleep timer already did its job.
    audio.clearSleepStop();
    final ok = await audio.playSong(
      song,
      queue: queue,
      index: index,
      autoplayOnEnd: autoplayOnEnd,
      queueOrigin: queueOrigin,
    );
    // Silent FAIL (no exception): toast only if this tap still owns
    // playback AND it sits silent — a same-song double-tap's first load
    // returns false while the second load flies (or already plays), and
    // must not cry wolf over audible music. A newer attempt reports
    // for itself.
    if (!ok &&
        context.mounted &&
        !audio.isPlaying &&
        !audio.isLoading &&
        // A first-load failure reverts currentSong to null, which used to
        // hide the only explanation the user gets ("No song playing"). A
        // failed podcast can revert to the previous track and still needs
        // Retry, so podcasts skip the currentSong check.
        (audio.currentSong?.id == song.id ||
            audio.currentSong == null ||
            podcast)) {
      final messenger = messengerOf(context);
      messenger.clearSnackBars();
      messenger.showSnackBar(
        SnackBar(
          persist: false,
          content: Semantics(
            liveRegion: true,
            child: Text(playbackErrorMessage(audio.lastFailure,
                podcast: podcast)),
          ),
          duration: const Duration(seconds: 8),
          action: SnackBarAction(label: 'Retry', onPressed: retry),
        ),
      );
    }
  } catch (e) {
    if (context.mounted) {
      showFriendlyError(
        context,
        title: podcast ? 'Couldn\'t play this episode' : 'Couldn\'t play this song',
        error: e,
        onRetry: retry,
      );
    }
  }
}

/// Loads [song] and opens the full player with it loaded but paused — the
/// "Find song" match lands ready to play, never blasting audio at the user.
Future<void> openSongPaused(BuildContext context, Song song) async {
  final audio = context.read<AudioPlayerService>();
  await playSongs(context,
      song: song, queue: [song], index: 0, queueOrigin: 'FindSong');
  // A genuine failure reverts currentSong; don't open the player on the wrong
  // track (playSongs already surfaced the reason).
  if (!context.mounted || audio.currentSong?.id != song.id) return;
  await audio.pause();
  if (!context.mounted) return;
  // Not opened from a mini bar: use a tag no bar shares, so the cover has no
  // flight source and the player simply fades in. No bar rect either, or the
  // card would grow out of a stale bar left by an earlier tap.
  playerHeroTag = 'player_cover';
  playerCardFrom = null;
  pushAppPage(context, const PlayerScreen(),
      routeName: PlayerScreen.routeName, slideUp: true);
}
