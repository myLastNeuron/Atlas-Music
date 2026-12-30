import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';
import 'package:provider/provider.dart';
import 'package:video_player/video_player.dart';
import '../models/song.dart';
import '../services/artwork_color.dart';
import '../services/audio_service.dart';
import '../services/storage_service.dart';
import '../services/user_prefs.dart';
import '../services/theme_settings.dart';
import '../services/video_handoff.dart';
import '../theme/app_theme.dart';
import '../widgets/app_transitions.dart';
import '../widgets/artwork.dart';
import '../widgets/friendly_error.dart';
import '../widgets/liquid_background.dart';
import '../widgets/lyrics_sheet.dart';
import '../widgets/play_next_badge.dart';
import '../widgets/song_actions.dart';
import '../widgets/sleep_timer_sheet.dart';
import '../widgets/video_stats_bar.dart';
import '../widgets/video_surface.dart';
import '../widgets/whats_next_sheet.dart';
import 'artist_screen.dart';

class PlayerScreen extends StatefulWidget {
  static const routeName = '/player';

  /// Players currently mounted. The mini player lives on routes that stay
  /// below the player, so it cannot tell from its own route name whether a
  /// player is already open — this is the guard that stops a second one from
  /// stacking (and playing a second video).
  static int openCount = 0;

  /// The open player's route is already popping. The widget (and
  /// [openCount]) outlives the pop by the close animation, and during that
  /// reverse transition the route ignores pointers, so the mini player below
  /// is tappable while the route is gone from the navigator.
  static bool _closing = false;

  static bool get isOpen => openCount > 0 && !_closing;

  /// The player is on its way out: a tap on the mini bar must wait for the
  /// close to finish instead of stacking a second player under it.
  static bool get isClosing => _closing;

  const PlayerScreen({super.key});

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

/// Route predicate for the mini player's "go back to the open player": stop
/// at the player, or at the first route. The player route is gone from the
/// navigator while its close animation still runs, and a [popUntil] that kept
/// looking for it would pop the first route too — leaving an empty (black)
/// navigator.
bool isPlayerRouteOrFirst(Route<dynamic> route) =>
    route.isFirst || route.settings.name == PlayerScreen.routeName;

/// Holds player-page updates that land while the open flight is running.
///
/// The like, the artwork colour and the up-next peek all arrive a few frames
/// after the page mounts — inside the 260 ms card flight. Each one rebuilds the
/// page, and the gradient / heart / peek rows change render objects inside the
/// page's RepaintBoundary, so its window-sized layer is re-rasterised for the
/// rest of the flight. Holding them and applying them together, once the route
/// settles, leaves the end state identical; only the moment changes.
///
/// Pure (no plugins), unit-tested in test/player_screen_transition_cost_test.dart.
class FlightHold {
  FlightHold(this._rebuild);

  /// Rebuilds the player with [update] applied.
  final void Function(VoidCallback update) _rebuild;
  final List<VoidCallback> _held = [];

  /// Whether updates are held. True while the route animation runs; set from
  /// the route so a page opened without a flight applies updates immediately.
  bool holding = true;

  /// Applies [update] now, or holds it until [release].
  void apply(VoidCallback update) {
    if (holding) {
      _held.add(update);
      return;
    }
    _rebuild(update);
  }

  /// Applies every held update in a single rebuild.
  void release() {
    holding = false;
    if (_held.isEmpty) return;
    final held = List<VoidCallback>.of(_held);
    _held.clear();
    _rebuild(() {
      for (final update in held) {
        update();
      }
    });
  }
}

class _PlayerScreenState extends State<PlayerScreen>
    with SingleTickerProviderStateMixin {
  final StorageService _storageService = StorageService();
  bool _isLiked = false;
  String? _likedForId;

  /// Double-tap burst generation; 0 hides the thumbs-up overlay.
  int _likeBurst = 0;
  bool _videoMode = false;

  /// The video controller while video mode is open (null otherwise). Transport
  /// and slider read it so they drive the video instead of the paused audio.
  final ValueNotifier<VideoPlayerController?> _videoController =
      ValueNotifier(null);
  AudioPlayerService? _audio;
  VoidCallback? _audioListener;

  /// Anchors the "song actions" menu under the header's overflow button.
  final GlobalKey _moreKey = GlobalKey();

  /// Identity of the two tracks the up-next peek is showing. The queue grows
  /// asynchronously (the service builds a continuation when the queue runs
  /// dry), so the peek has to notice that on its own — none of the selective
  /// subscriptions in [build] change when songs are appended.
  String _upcomingKey = '';

  /// Dominant colour of the current artwork, and the song it was read from.
  /// Null means the player keeps the app palette (option off, or not loaded).
  Color? _accent;
  String? _accentFor;

  // Slow "breathing" scale on the cover while a track is playing. Driven by
  // one controller, applied with Transform only (no layout, no repaint).
  late final AnimationController _breath = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 6),
  );
  bool _breathing = false;
  late final Animation<double> _breathScale = Tween<double>(
    begin: 1.0,
    end: 1.02,
  ).animate(CurvedAnimation(parent: _breath, curve: Curves.easeInOut));

  /// The route whose animation tells us when the player starts closing.
  ModalRoute<dynamic>? _route;

  /// Holds the async results that land while the open flight is still running:
  /// each one rebuilds the whole page, and a changed render object inside it
  /// (the accent gradient, the heart) re-rasterises the page's window-sized
  /// layer on every remaining frame of the flight. Released in one rebuild when
  /// the route settles.
  late final FlightHold _flightHold = FlightHold((update) => setState(update));

  @override
  void initState() {
    super.initState();
    PlayerScreen._closing = false;
    PlayerScreen.openCount++;
    final audio = context.read<AudioPlayerService>();
    _audio = audio;
    // The full player owns the video while it is open; abandon an in-flight
    // mini auto-load so the two never resolve the same song at once.
    MiniVideo.instance.playerOpen = true;
    // Decided before the first frame, never a frame or two into the open:
    // switching the surface mid-flight replaces the destination Hero, and a
    // replaced Hero fades the flying frame out into a ghost over the page. A
    // live video (the mini player was showing it) means Video, whatever the
    // stored choice says.
    _videoMode =
        videoHandoff.isLiveFor(audio.currentSong?.id) || UserPrefs.videoMode;
    // Re-check on song change (auto-advance) and on any like toggled
    // elsewhere (Liked page / playlist rows) so the heart never goes stale.
    // The same tick keeps the cover breath in sync with play/pause.
    _audioListener = () {
      _syncLiked();
      _syncBreath();
      _syncUpcoming();
    };
    audio.addListener(_audioListener!);
    _storageService.addListener(_onStorageChanged);
  }

  @override
  void dispose() {
    _route?.animation?.removeStatusListener(_onRouteStatus);
    _route?.animation?.removeListener(_onRouteTick);
    _route = null;
    // Deferred: disposing can happen inside a build, and these notifiers'
    // listeners rebuild widgets. Only clear them if no other player is mounted.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (PlayerScreen.openCount == 0) {
        playerRouteOpen.value = false;
        playerOpenSettled.value = false;
      }
    });
    if (PlayerScreen.openCount > 0) PlayerScreen.openCount--;
    if (PlayerScreen.openCount == 0) PlayerScreen._closing = false;
    _audio?.removeListener(_audioListener!);
    _storageService.removeListener(_onStorageChanged);
    // The mini player may load the current song's video again the next time a
    // track starts while this page is closed.
    MiniVideo.instance.playerOpen = false;
    // Not disposed: a surface may clear it one frame after the page is gone
    // (a deferred write to a disposed notifier would throw). It dies with this
    // state object anyway.
    _breath.dispose();
    super.dispose();
  }

  /// The pop starts long before [dispose]: from this moment the route is no
  /// longer present in the navigator, so [isOpen] must say so. A back gesture
  /// that is cancelled animates forward again and clears the flag.
  void _onRouteStatus(AnimationStatus status) {
    if (status == AnimationStatus.reverse) {
      PlayerScreen._closing = true;
      // The close starts with the card still filling the window, so the nav is
      // fully covered: give it its frost back now, and it is already frosted
      // when the shrinking card uncovers it.
      playerOpenSettled.value = false;
    } else if (status == AnimationStatus.forward ||
        status == AnimationStatus.completed) {
      PlayerScreen._closing = false;
      // Forward is either the open flight or a cancelled close: both need the
      // nav frosted. Completed means the player is settled and its full-window
      // page covers the nav, so the frost pass can be skipped unseen. The
      // first frame of an entrance also reports completed while the route is
      // still offstage — that is the start of the flight, not its end.
      playerOpenSettled.value =
          status == AnimationStatus.completed && !(_route?.offstage ?? false);
    }
    // The card has landed: apply what was held for the flight, once. On the
    // frame *after* the landing, not on it: the last frame of the flight is
    // the one that must not do any page work, or the animation stalls exactly
    // as its edges meet the screen.
    if (status == AnimationStatus.completed) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _flightHold.release();
      });
    }
  }

  /// Keeps the mini bar's frost in step with the card's covered window.
  ///
  /// The card's opaque paper hides the bar from [kPlayerCardOpaqueFrom] of the
  /// flight in both directions: below that the paper fades away and the bar is
  /// visible. Flip the frost only at that edge, so the bar is never seen
  /// frosting on or off.
  void _onRouteTick() {
    final route = _route;
    if (route == null || route.offstage) return;
    final bool covered = (route.animation?.value ?? 0) >= kPlayerCardOpaqueFrom;
    if (playerRouteOpen.value != covered) playerRouteOpen.value = covered;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route != _route) {
      _route?.animation?.removeStatusListener(_onRouteStatus);
      _route?.animation?.removeListener(_onRouteTick);
      _route = route;
      route?.animation?.addStatusListener(_onRouteStatus);
      route?.animation?.addListener(_onRouteTick);
      // The first frame of an entrance builds the route offstage, where it
      // reports a completed animation: that frame is the start of the flight,
      // not its end. A player with no route animation applies updates at once.
      final animation = route?.animation;
      _flightHold.holding =
          animation != null && (route!.offstage || !animation.isCompleted);
    }
    _syncLiked();
    _syncBreath();
  }

  /// Runs the cover breath only while playing and when motion is allowed;
  /// a paused player stays completely calm.
  void _syncBreath() {
    if (!mounted) return;
    final should = (_audio?.isPlaying ?? false) && !AppMotion.reduced(context);
    if (should == _breathing) return;
    _breathing = should;
    if (should) {
      _breath.repeat(reverse: true);
    } else {
      _breath.stop();
      _breath.value = 0;
    }
  }

  void _onStorageChanged() => _syncLiked(force: true);

  /// Rebuild when the up-next peek changes. The service appends a
  /// continuation in the background, and that notify changes none of the
  /// fields [build] selects, so the peek would otherwise stay empty until
  /// something else moved.
  void _syncUpcoming() {
    final key = _audio?.upcoming.take(2).map((s) => s.id).join('|') ?? '';
    if (key == _upcomingKey) return;
    _upcomingKey = key;
    if (mounted) _flightHold.apply(() {});
  }

  /// Song/Video is a saved choice, so it also survives a track change: the
  /// surface is keyed by song id, so the next song opens its own video.
  void _setVideoMode(bool on) {
    if (on == _videoMode) return;
    setState(() {
      _videoMode = on;
    });
    UserPrefs().setVideoMode(on);
  }

  /// Live check for dispose paths: the surface must not park a video the
  /// precheck has since proven does not exist.
  bool _currentHasVideo() {
    final cur = _audio?.currentSong;
    return cur == null || (_audio?.hasVideo(cur) ?? true);
  }

  Future<void> _syncLiked({bool force = false}) async {
    final audioService = context.read<AudioPlayerService>();
    final cur = audioService.currentSong;
    if (cur == null) return;
    if (!force && _likedForId == cur.id) return;
    _likedForId = cur.id;
    final liked = await _storageService.isSongLiked(cur.id);
    if (mounted && _likedForId == cur.id) {
      _flightHold.apply(() => _isLiked = liked);
    }
  }

  Future<void> _toggleLike() async {
    final audioService = context.read<AudioPlayerService>();
    if (audioService.currentSong != null) {
      HapticFeedback.lightImpact();
      await _storageService.toggleLikedSong(audioService.currentSong!);
      // Explicit toggle bypasses song-id guard so heart refreshes.
      _likedForId = null;
      _syncLiked();
    }
  }

  /// Double-tap on the cover: always ends liked (never unlikes), then pops
  /// a thumbs-up. Skips the burst under reduce motion; the like still lands.
  void _doubleTapLike() {
    if (!_isLiked) unawaited(_toggleLike());
    if (AppMotion.reduced(context)) return;
    setState(() => _likeBurst++);
    final id = _likeBurst;
    Future.delayed(const Duration(milliseconds: 800), () {
      if (mounted && _likeBurst == id) setState(() => _likeBurst = 0);
    });
  }

  Future<void> _skip(Future<bool> Function() action) async {
    final ok = await action();
    if (!ok && mounted) {
      final audio = context.read<AudioPlayerService>();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(playbackErrorMessage(audio.lastFailure,
              podcast: audio.currentSong?.isPodcast ?? false)),
          duration: const Duration(seconds: 4),
        ),
      );
    }
  }

  /// The same per-song menu every list uses, anchored under the header's
  /// overflow button. The player is the one screen with no row to long-press,
  /// so without this its queue/export/add actions were unreachable.
  void _openSongActions() {
    final audio = context.read<AudioPlayerService>();
    final song = audio.currentSong;
    if (song == null) return;
    Rect? anchor;
    final box = _moreKey.currentContext?.findRenderObject();
    if (box is RenderBox && box.hasSize) {
      anchor = box.localToGlobal(Offset.zero) & box.size;
    }
    showSongActions(
      context,
      song: song,
      queue: audio.queue,
      anchor: anchor,
    );
  }

  @override
  Widget build(BuildContext context) {
    // Selective subscriptions: parent rebuilds on song/transport only,
    // never on 1/sec position ticks (those live in [_PlayerSlider]).
    final audioService = context.read<AudioPlayerService>();
    final song =
        context.select<AudioPlayerService, Song?>((s) => s.currentSong);
    // The load-time precheck keeps this answer in the service, so closing the
    // player and opening it again cannot re-enable a Video option this track
    // does not have.
    final videoAvailable = context.select<AudioPlayerService, bool>((s) {
      final cur = s.currentSong;
      return cur == null || s.hasVideo(cur);
    });
    final showVideo = _videoMode && videoAvailable;
    // Resolved high-res cover (same file the notification uses); null until
    // the download finishes, in which case the network thumbnail is shown.
    final artPath = context.select<AudioPlayerService, String?>(
        (s) => s.highResArtPathFor(s.currentSong));
    final hasSong = song != null;
    final artistName = song?.artist.trim() ?? '';
    final canOpenArtist =
        artistName.isNotEmpty && artistName.toLowerCase() != 'unknown';
    final isLoading =
        context.select<AudioPlayerService, bool>((s) => s.isLoading);
    // The queue fills in the background after the audio load ends, so the
    // placeholder follows the refill, not the load.
    final upNextLoading =
        context.select<AudioPlayerService, bool>((s) => s.upNextLoading);
    final isPlaying =
        context.select<AudioPlayerService, bool>((s) => s.isPlaying);
    final lastFailure =
        context.select<AudioPlayerService, String?>((s) => s.lastFailure);
    final pausedForOffline =
        context.select<AudioPlayerService, bool>((s) => s.pausedForOffline);
    final degraded =
        context.select<AudioPlayerService, bool>((s) => s.degradedOffline);
    final shuffle =
        context.select<AudioPlayerService, bool>((s) => s.shuffleEnabled);
    final loop =
        context.select<AudioPlayerService, LoopMode>((s) => s.loopMode);
    final sleepActive =
        context.select<AudioPlayerService, bool>((s) => s.sleepActive);
    final upcoming = audioService.upcoming;

    // Artwork colour is opt-in and player-only: everything else stays on the
    // app palette.
    final artworkColor =
        context.select<ThemeSettings, bool>((s) => s.artworkColor);
    if (artworkColor && song != null) {
      if (song.id != _accentFor) _loadAccent(song, artPath);
    } else if (_accent != null) {
      _accent = null;
      _accentFor = null;
    }
    final accent = artworkColor ? _accent : null;

    return LiquidBackground(
      gradient: accent == null
          ? null
          : LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Color.alphaBlend(
                    accent.withValues(alpha: 0.38), AppColors.paper),
                Color.alphaBlend(
                    accent.withValues(alpha: 0.12), AppColors.paper),
              ],
            ),
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          elevation: 0,
          leading: IconButton(
            icon:
                Icon(Icons.keyboard_arrow_down, size: 30, color: AppColors.ink),
            onPressed: () => Navigator.pop(context),
          ),
          // An eyebrow, not a title: the song owns the typographic weight.
          title: Text(
            'NOW PLAYING',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              letterSpacing: 1.6,
              color: AppColors.mute,
            ),
          ),
          centerTitle: true,
          actions: [
            if (hasSong)
              IconButton(
                tooltip: sleepActive ? 'Sleep timer on' : 'Sleep timer',
                icon: Icon(
                  sleepActive ? Icons.bedtime : Icons.bedtime_outlined,
                  color: sleepActive ? AppColors.ink : AppColors.inkSoft,
                ),
                onPressed: () => showSleepTimerSheet(context, audioService),
              ),
            if (hasSong)
              IconButton(
                key: _moreKey,
                tooltip: 'Song actions',
                icon: Icon(Icons.more_vert, color: AppColors.inkSoft),
                onPressed: _openSongActions,
              ),
            const SizedBox(width: 4),
          ],
        ),
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!isLoading &&
                    !isPlaying &&
                    (lastFailure != null ||
                        (hasSong && (pausedForOffline || degraded)))) ...[
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: AppColors.ink.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      hasSong && pausedForOffline
                          ? 'Paused: offline and not downloaded'
                          : hasSong && degraded
                              ? 'Stopped: some tracks need internet'
                              : 'Stopped: ${playbackErrorMessage(
                                  lastFailure,
                                  podcast: song?.isPodcast ?? false)}',
                      style: TextStyle(color: AppColors.mute, fontSize: 12),
                      textAlign: TextAlign.center,
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                if (song != null) ...[
                  // The cover takes whatever height the fixed rows leave, so
                  // the player always fits its screen. Nothing scrolls, which
                  // is what let the whole page be dragged up and down.
                  // shortcut: an extremely short viewport (landscape) can
                  // still clip the bottom row; add a scroll fallback if the
                  // player has to work in landscape.
                  Center(
                    child: _ModeToggle(
                      video: showVideo,
                      videoAvailable: videoAvailable,
                      podcast: song.isPodcast,
                      onChanged: _setVideoMode,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Flexible(
                    child: LayoutBuilder(
                      builder: (context, box) {
                        final side = box.maxWidth < box.maxHeight
                            ? box.maxWidth
                            : box.maxHeight;
                        return Center(
                          // No HeroMode gate: in Video mode the Hero is kept
                          // even before a controller exists, so opening or
                          // closing mid-load still flies — the shuttle carries
                          // VideoSurface's loading screen instead of a cover.
                          child: showVideo
                              // The Hero is inside the surface: it must not
                              // wrap an owning widget, or the flight would
                              // recreate it and re-park the video
                              // mid-transition. The boundary keeps its
                              // per-frame frame updates off the page raster.
                              ? RepaintBoundary(
                                  child: VideoSurface(
                                    key: ValueKey('video_${song.id}'),
                                    song: song,
                                    size: side,
                                    // The surface's answer feeds the same
                                    // service the precheck writes to.
                                    onVideoAvailability: (has) => audioService
                                        .setVideoAvailability(song.id, has),
                                    // Read live: if the precheck proves this
                                    // song has no video while the surface is
                                    // mounted, the auto-switch must hand the
                                    // audio back instead of parking a video.
                                    keepPlayingOnDetach: () =>
                                        _videoMode && _currentHasVideo(),
                                    controller: _videoController,
                                  ),
                                )
                              : _cover(song, artPath, side),
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 18),
                  // Own boundary: the heart lands a few frames into the open
                  // (see FlightHold). Without one, that tiny swap repaints the
                  // whole window-sized page at the very frame the card lands.
                  RepaintBoundary(child: _titleBlock(song, canOpenArtist)),
                  const SizedBox(height: 10),
                  // The video may be a different music video: these stats
                  // belong to the song's own art-track id.
                  // Own boundary: the stats land from the network after the
                  // page is up. Inside the page's single boundary their
                  // setState would re-raster the window-sized page.
                  if (!showVideo)
                    RepaintBoundary(
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: VideoStatsBar(videoId: song.videoId ?? song.id),
                      ),
                    ),
                  // Own boundary on both states, so the peek landing (a few
                  // frames into the open, see FlightHold) and the skeleton's
                  // pulse repaint this strip only, not the window-sized page.
                  if (upcoming.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    RepaintBoundary(child: _upNextBlock(upcoming)),
                    const SizedBox(height: 12),
                  ] else if (isLoading || upNextLoading) ...[
                    // The queue grows asynchronously, so "nothing next" while a
                    // load or a refill is running means "not known yet", not
                    // "the queue ended". A refill only starts while nothing is
                    // queued, and this placeholder is exactly as tall as the two
                    // real rows it stands in for, so the cover keeps its size
                    // when they land. Never reserve without a load running: a
                    // placeholder that no rows replace would collapse after the
                    // flight and resize (and re-decode) the cover right there.
                    const SizedBox(height: 12),
                    const RepaintBoundary(child: _UpNextSkeleton()),
                    const SizedBox(height: 12),
                  ],
                  // Own boundary: this row repaints on every position tick (and
                  // on every video tick in Video mode). Inside the page's single
                  // boundary that would re-raster the whole window each time.
                  RepaintBoundary(
                    child: _PlayerSlider(
                      accent: accent,
                      videoMode: showVideo,
                      video: _videoController,
                    ),
                  ),
                  const SizedBox(height: 4),
                  RepaintBoundary(
                    child: _transport(audioService, isPlaying, shuffle, loop,
                        accent, isLoading, showVideo),
                  ),
                  const SizedBox(height: 16),
                  // Own Material inside a boundary: a ripple is painted by the
                  // nearest Material, which here is the Scaffold's and spans
                  // the whole page — so these taps would otherwise redraw the
                  // window on every frame of the ripple.
                  RepaintBoundary(
                    child: Material(
                      type: MaterialType.transparency,
                      child: _actionRow(song, audioService, showVideo),
                    ),
                  ),
                ] else ...[
                  const Spacer(),
                  Icon(Icons.music_note, size: 88, color: AppColors.mute),
                  const SizedBox(height: 12),
                  Text('No song playing',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: AppColors.inkSoft)),
                  const Spacer(),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Reads the artwork's dominant colour for the tint. Called from [build]
  /// when the song changes; the result only repaints the player.
  void _loadAccent(Song song, String? artPath) {
    _accentFor = song.id;
    // A colour already read for this cover (the player was opened before)
    // paints on the first frame: no decode, and no gradient landing on the page
    // after the flight.
    _accent = cachedArtworkColor(song.thumbnailUrl, filePath: artPath);
    if (_accent != null) return;
    dominantArtworkColor(song.thumbnailUrl, filePath: artPath).then((color) {
      if (!mounted || _accentFor != song.id) return;
      _flightHold.apply(() => _accent = color);
    });
  }

  /// Ink that stays readable on a filled [color].
  static Color _onColor(Color color) =>
      color.computeLuminance() > 0.55 ? const Color(0xFF13131A) : Colors.white;

  /// Artwork alone, no frame: a soft drop shadow and a glass rim. A panel
  /// around the cover read as a card inside a card, and made the breathing
  /// animation wobble a border instead of the art.
  Widget _cover(Song song, String? artPath, double size) {
    final radius = BorderRadius.circular(22);
    // Own boundary *around* the breath. The transform marks paint dirty on
    // every tick, and the nearest boundary above it is the page's window-sized
    // layer: without this one, each breath frame re-rastered the whole player,
    // so the card stuttered whenever something else moved over it (the close).
    // Video mode has no breath, which is why it stayed smooth. Cover-sized now.
    return RepaintBoundary(
      child: ScaleTransition(
        scale: _breathScale,
        child: RepaintBoundary(
          // Sized by the layout, not by AspectRatio: the cover shrinks to fit the
          // screen instead of pushing the column into a scroll view.
          child: SizedBox(
            width: size,
            height: size,
            child: Stack(
              alignment: Alignment.center,
              children: [
                GestureDetector(
                  // Double-tap likes without stealing single taps: no onTap
                  // here, so transport, slider and video gestures keep theirs.
                  onDoubleTap: _doubleTapLike,
                  child: Hero(
                    // Same per-route tag the tapping mini bar stored: the cover only
                    // flies when that exact bar is the source.
                    tag: playerHeroTag,
                    // Linear: the player's curve is applied by the rect tween
                    // instead, so the cover and the card around it move as one.
                    curve: Curves.linear,
                    // Opening, this cover is the flight's destination, so it
                    // settles onto the full player on the open curve.
                    createRectTween: (b, e) => PlayerFlightRectTween(
                      begin: b,
                      end: e,
                      curve: AppMotion.playerOpenCurve,
                    ),
                    // The cover morphs into the big cover on open and back onto the
                    // thumb on close.
                    flightShuttleBuilder: (ctx, anim, dir, from, to) =>
                        CoverFlightShuttle(song.thumbnailUrl,
                            filePath: artPath,
                            songId: song.id,
                            animation: anim,
                            curve: playerFlightCurve(dir)),
                    // The landing spot stays empty while the shuttle flies. It is
                    // still mounted (Offstage) so it is already decoded when the
                    // shuttle lands instead of blinking in. Hiding it on close too
                    // keeps a second copy from sitting there under the shuttle.
                    placeholderBuilder: (context, size, child) => SizedBox(
                      width: size.width,
                      height: size.height,
                      child: Offstage(child: child),
                    ),
                    // Shadow and rim live inside the Hero, so nothing of the cover is
                    // left behind at the landing spot during the flight.
                    child: Container(
                      decoration: BoxDecoration(
                        borderRadius: radius,
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.55),
                            blurRadius: 40,
                            spreadRadius: -6,
                            offset: const Offset(0, 22),
                          ),
                        ],
                      ),
                      foregroundDecoration: BoxDecoration(
                        borderRadius: radius,
                        border: Border.all(color: AppColors.glassBorder),
                      ),
                      child: AnimatedSwitcher(
                        duration: AppMotion.dur(context, AppMotion.micro),
                        switchInCurve: AppMotion.curve,
                        switchOutCurve: AppMotion.curve,
                        transitionBuilder: (child, animation) =>
                            FadeTransition(opacity: animation, child: child),
                        child: Artwork(
                          song.thumbnailUrl,
                          key: ValueKey(song.id),
                          filePath: artPath,
                          size: size,
                          radius: 22,
                          fit: song.isPodcast ? BoxFit.contain : BoxFit.cover,
                          // One bitmap for the whole player: the same size the
                          // cover flight and the mini bar decode. The cover's box
                          // is whatever the fixed rows leave over, so keying the
                          // cache on it meant the artwork decoded again (and
                          // blinked) whenever the up-next peek changed the height.
                          decodeWidth: coverLogicalSize(context),
                        ),
                      ),
                    ),
                  ),
                ),
                // One-shot thumbs-up pop; dropped when its run ends, so no
                // controller to own or dispose.
                if (_likeBurst > 0)
                  Positioned.fill(
                    child: IgnorePointer(
                      child: _LikeBurst(key: ValueKey(_likeBurst)),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Left-aligned title block. The heart lives with the song instead of in
  /// the app bar, where it competed with the close affordance.
  Widget _titleBlock(Song song, bool canOpenArtist) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          song.title,
          maxLines: song.isPodcast ? 3 : 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: song.isPodcast ? 20 : 25,
            height: 1.15,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.4,
            color: AppColors.ink,
          ),
        ),
        const SizedBox(height: 2),
        Row(
          children: [
            Expanded(
              child: canOpenArtist
                  ? Align(
                      alignment: Alignment.centerLeft,
                      child: Wrap(
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          for (var i = 0; i < song.artistNames.length; i++) ...[
                            if (i > 0)
                              Text(' · ',
                                  style: TextStyle(
                                      fontSize: 14, color: AppColors.mute)),
                            InkWell(
                              borderRadius: BorderRadius.circular(6),
                              onTap: () => pushAppPage(
                                context,
                                ArtistScreen(
                                  name: song.artistNames[i],
                                  thumbnailUrl: song.thumbnailUrl,
                                ),
                              ),
                              child: Padding(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 3),
                                child: Text(song.artistNames[i],
                                    style: TextStyle(
                                        fontSize: 14,
                                        color: AppColors.inkSoft)),
                              ),
                            ),
                          ],
                        ],
                      ),
                    )
                  : Text(
                      song.artist,
                      style: TextStyle(fontSize: 14, color: AppColors.inkSoft),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
            ),
            const SizedBox(width: 8),
            IconButton(
              onPressed: _toggleLike,
              visualDensity: VisualDensity.compact,
              icon: AnimatedSwitcher(
                duration: AppMotion.dur(context, AppMotion.micro),
                switchInCurve: AppMotion.spring,
                switchOutCurve: AppMotion.curve,
                transitionBuilder: (child, animation) => ScaleTransition(
                  scale: animation,
                  child: FadeTransition(opacity: animation, child: child),
                ),
                child: Icon(
                  _isLiked ? Icons.favorite : Icons.favorite_border,
                  key: ValueKey(_isLiked),
                  color: _isLiked ? AppColors.ink : AppColors.mute,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  /// Two-track "up next" peek. A full-width square cover plus a couple of
  /// controls never fills a tall phone, so the middle of the screen shows the
  /// tracks that actually follow, in queue order. Tapping a row plays it; the
  /// full list with reasons and Rethink is behind the "Next up" button.
  Widget _upNextBlock(List<Song> songs) {
    final pinned = context.read<AudioPlayerService>().pinnedNext?.id;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'UP NEXT',
          style: TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w600,
            letterSpacing: 1.4,
            color: AppColors.mute,
          ),
        ),
        const SizedBox(height: 2),
        for (final next in songs.take(2))
          InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => _skip(() {
              final audio = context.read<AudioPlayerService>();
              final at = audio.queue.indexWhere((s) => s.id == next.id);
              // The first peek row can be the pending "Play next" override,
              // which is not in the queue yet — play it directly.
              if (at < 0) {
                audio.clearSleepStop();
                return audio.playSong(next);
              }
              return audio.playQueued(at);
            }),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: [
                  Artwork(next.thumbnailUrl, size: 36, radius: 7),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(next.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: AppColors.ink)),
                        const SizedBox(height: 1),
                        Text(next.artist,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style:
                                TextStyle(fontSize: 11, color: AppColors.mute)),
                      ],
                    ),
                  ),
                  if (pinned != null && pinned == next.id) ...[
                    const SizedBox(width: 8),
                    const PlayNextBadge(),
                  ],
                ],
              ),
            ),
          ),
      ],
    );
  }

  /// One row, no pill: play is the only heavy element, shuffle and repeat
  /// are demoted to quiet glyphs at the edges.
  Widget _transport(
      AudioPlayerService audioService,
      bool isPlaying,
      bool shuffle,
      LoopMode loop,
      Color? accent,
      bool loading,
      bool videoMode) {
    final iconColor = accent == null ? AppColors.charcoal : _onColor(accent);
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        MotionPress(
          scale: 0.9,
          child: IconButton(
            icon: AnimatedSwitcher(
              duration: AppMotion.dur(context, AppMotion.micro),
              child: Icon(Icons.shuffle,
                  key: ValueKey(shuffle),
                  color: shuffle ? AppColors.ink : AppColors.mute,
                  size: 21),
            ),
            onPressed: audioService.toggleShuffle,
          ),
        ),
        MotionPress(
          scale: 0.9,
          child: IconButton(
            key: const ValueKey('player_prev'),
            icon: Icon(Icons.skip_previous, size: 34, color: AppColors.ink),
            onPressed: () => _skip(audioService.playPrevious),
          ),
        ),
        if (videoMode)
          // Video mode: the button toggles the video once it is on screen.
          // Until then (resolving, initializing, failed) the audio is still
          // the playback, so the same button drives it — otherwise the song
          // keeps playing with no way to pause or seek it.
          ValueListenableBuilder<VideoPlayerController?>(
            valueListenable: _videoController,
            builder: (context, video, _) => video == null
                ? _playButton(
                    playing: isPlaying,
                    loading: loading,
                    iconColor: iconColor,
                    accent: accent,
                    onPressed: loading
                        ? null
                        : () {
                            if (isPlaying) {
                              audioService.pause();
                            } else {
                              audioService.resume();
                            }
                          },
                  )
                : ValueListenableBuilder<VideoPlayerValue>(
                    valueListenable: video,
                    builder: (context, value, _) => _playButton(
                      playing: value.isPlaying,
                      loading: false,
                      iconColor: iconColor,
                      accent: accent,
                      // A disposed controller can throw from an in-flight tap;
                      // the page must not surface an unhandled future for it.
                      onPressed: () {
                        // Pressing play outranks a finished sleep timer.
                        if (!value.isPlaying) audioService.clearSleepStop();
                        (value.isPlaying ? video.pause() : video.play())
                            .catchError((_) {});
                      },
                    ),
                  ),
          )
        else
          _playButton(
            playing: isPlaying,
            loading: loading,
            iconColor: iconColor,
            accent: accent,
            onPressed: loading
                ? null
                : () {
                    if (isPlaying) {
                      audioService.pause();
                    } else {
                      audioService.resume();
                    }
                  },
          ),
        MotionPress(
          scale: 0.9,
          child: IconButton(
            key: const ValueKey('player_next'),
            icon: Icon(Icons.skip_next, size: 34, color: AppColors.ink),
            onPressed: () => _skip(() => audioService.playNext(0, true)),
          ),
        ),
        MotionPress(
          scale: 0.9,
          child: IconButton(
            icon: AnimatedSwitcher(
              duration: AppMotion.dur(context, AppMotion.micro),
              child: Icon(
                loop == LoopMode.one ? Icons.repeat_one : Icons.repeat,
                key: ValueKey(loop == LoopMode.one),
                color: loop == LoopMode.one ? AppColors.ink : AppColors.mute,
                size: 21,
              ),
            ),
            onPressed: audioService.toggleRepeat,
          ),
        ),
      ],
    );
  }

  /// The heavy centre button, shared by Song (audio) and Video (video).
  Widget _playButton({
    required bool playing,
    required bool loading,
    required Color iconColor,
    required Color? accent,
    required VoidCallback? onPressed,
  }) {
    return Container(
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: accent ?? AppColors.action,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.4),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: MotionPress(
        scale: 0.9,
        child: SizedBox(
          width: 60,
          height: 60,
          child: IconButton(
            icon: AnimatedSwitcher(
              duration: AppMotion.dur(context, AppMotion.micro),
              switchInCurve: AppMotion.curve,
              child: loading
                  // Resume/pause is answered by a load, not instantly:
                  // a spinner is the honest state, and the service would
                  // ignore a second press anyway.
                  ? SizedBox(
                      key: const ValueKey('player_loading'),
                      width: 24,
                      height: 24,
                      child: CircularProgressIndicator(
                          strokeWidth: 2.4, color: iconColor),
                    )
                  : PlayPauseIcon(
                      key: const ValueKey('player_play_pause'),
                      playing: playing,
                      size: 30,
                      color: iconColor,
                    ),
            ),
            onPressed: onPressed,
          ),
        ),
      ),
    );
  }

  /// Replaces the two outlined pills. Borders at the bottom of a player are
  /// what made it read as a settings screen.
  Widget _actionRow(
      Song song, AudioPlayerService audioService, bool showVideo) {
    if (!song.isPodcast) {
      return Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          _action(
            Icon(Icons.lyrics_outlined, size: 22, color: AppColors.inkSoft),
            'Lyrics',
            key: const ValueKey('player_lyrics'),
            onTap: () {
              showModalBottomSheet(
                context: context,
                isScrollControlled: true,
                backgroundColor: Colors.transparent,
                builder: (_) => LyricsSheet(song: song, audio: audioService),
              );
            },
          ),
          _nextUpAction(audioService),
          _action(
            Icon(Icons.download_outlined, size: 22, color: AppColors.inkSoft),
            'Download',
            onTap: () => downloadSongFlow(context, song),
          ),
        ],
      );
    }
    return ValueListenableBuilder<VideoPlayerController?>(
      valueListenable: _videoController,
      builder: (context, video, _) {
        if (showVideo && video != null) {
          return ValueListenableBuilder<VideoPlayerValue>(
            valueListenable: video,
            builder: (context, value, _) => _podcastActions(
              audioService,
              showVideo,
              durationKnown: value.duration > Duration.zero,
            ),
          );
        }
        return Builder(
          builder: (context) {
            final known = context.select<AudioPlayerService, bool>(
                (s) => s.duration > Duration.zero);
            return _podcastActions(audioService, showVideo,
                durationKnown: known);
          },
        );
      },
    );
  }

  Widget _nextUpAction(AudioPlayerService audioService) => _action(
        Icon(Icons.queue_music, size: 22, color: AppColors.inkSoft),
        'Next up',
        onTap: () => showWhatsNextSheet(context, audioService),
      );

  Widget _podcastActions(AudioPlayerService audioService, bool showVideo,
      {required bool durationKnown}) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        _action(
          _seekIcon(15, reverse: true),
          '15s back',
          key: const ValueKey('player_seek_back'),
          onTap: durationKnown
              ? () => _seekBy(
                  audioService, const Duration(seconds: -15), showVideo)
              : null,
        ),
        _nextUpAction(audioService),
        _action(
          _seekIcon(30, reverse: false),
          '30s ahead',
          key: const ValueKey('player_seek_ahead'),
          onTap: durationKnown
              ? () => _seekBy(
                  audioService, const Duration(seconds: 30), showVideo)
              : null,
        ),
      ],
    );
  }

  /// The slider's seek path: the live video when video mode owns it, otherwise
  /// the audio, both in whole seconds and clamped to the known duration.
  void _seekBy(
      AudioPlayerService audioService, Duration delta, bool showVideo) {
    final video = showVideo ? _videoController.value : null;
    if (video != null) {
      final value = video.value;
      final durSec = value.duration.inSeconds;
      if (durSec <= 0) return;
      final at = (value.position.inSeconds + delta.inSeconds).clamp(0, durSec);
      video.seekTo(Duration(seconds: at)).catchError((_) {});
      return;
    }
    final durSec = audioService.duration.inSeconds;
    if (durSec <= 0) return;
    final at =
        (audioService.position.inSeconds + delta.inSeconds).clamp(0, durSec);
    audioService.seek(Duration(seconds: at));
  }

  Widget _seekIcon(int seconds, {required bool reverse}) {
    final glyph = Icon(Icons.replay, size: 22, color: AppColors.inkSoft);
    return Stack(
      alignment: Alignment.center,
      children: [
        reverse ? glyph : Transform.flip(flipX: true, child: glyph),
        Text('$seconds',
            style: TextStyle(
                fontSize: 8,
                fontWeight: FontWeight.w700,
                color: AppColors.inkSoft)),
      ],
    );
  }

  Widget _action(Widget icon, String label,
      {Key? key, VoidCallback? onTap}) {
    final content = InkWell(
      key: key,
      borderRadius: BorderRadius.circular(16),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            icon,
            const SizedBox(height: 4),
            Text(label,
                style: TextStyle(
                    fontSize: 10, letterSpacing: 0.3, color: AppColors.mute)),
          ],
        ),
      ),
    );
    return onTap == null ? Opacity(opacity: 0.4, child: content) : content;
  }
}

/// Thumbs-up pop for a double-tap like. One TweenAnimationBuilder run: it
/// springs in over the first third, holds, then dissolves. No controller to
/// own or dispose; the parent drops it when the run ends.
class _LikeBurst extends StatelessWidget {
  const _LikeBurst({super.key});

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0.0, end: 1.0),
      duration: const Duration(milliseconds: 800),
      builder: (context, t, _) {
        final pop = Curves.easeOutBack.transform((t / 0.35).clamp(0.0, 1.0));
        final fade = t < 0.12
            ? t / 0.12
            : 1.0 -
                Curves.easeIn.transform(((t - 0.55) / 0.45).clamp(0.0, 1.0));
        return Center(
          // Positioned.fill's tight constraints would otherwise stretch the
          // 88px pill over the whole cover; Center loosens them so the burst
          // stays a small badge.
          child: Opacity(
            opacity: fade.clamp(0.0, 1.0),
            child: Transform.scale(
              scale: 0.5 + 0.5 * pop,
              child: Container(
                width: 88,
                height: 88,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  // Dark scrim + white glyph reads on any artwork; the plain
                  // action fill vanished on bright covers like this one.
                  color: Colors.black.withValues(alpha: 0.55),
                  border:
                      Border.all(color: Colors.white.withValues(alpha: 0.9)),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.35),
                      blurRadius: 24,
                      offset: const Offset(0, 8),
                    ),
                  ],
                ),
                child:
                    const Icon(Icons.thumb_up, size: 40, color: Colors.white),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Placeholder for the up-next peek while the next tracks are being resolved.
/// Same geometry as a real row, so nothing jumps when the songs land.
class _UpNextSkeleton extends StatefulWidget {
  const _UpNextSkeleton();

  @override
  State<_UpNextSkeleton> createState() => _UpNextSkeletonState();
}

class _UpNextSkeletonState extends State<_UpNextSkeleton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 850),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // A pulsing placeholder is motion too: hold it still under reduce motion.
    if (AppMotion.reduced(context)) {
      if (_pulse.isAnimating) _pulse.stop();
    } else if (!_pulse.isAnimating) {
      _pulse.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  Widget _bar(double? width, double height) => Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          color: AppColors.ink.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(4),
        ),
      );

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: Tween<double>(begin: 0.45, end: 1).animate(_pulse),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'UP NEXT',
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w600,
              letterSpacing: 1.4,
              color: AppColors.mute,
            ),
          ),
          const SizedBox(height: 2),
          for (var i = 0; i < 2; i++)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: AppColors.mist,
                      borderRadius: BorderRadius.circular(7),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _bar(double.infinity, 11),
                        const SizedBox(height: 6),
                        _bar(96, 9),
                      ],
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// Two-option Song/Video pill above the cover: the only entry point to video.
class _ModeToggle extends StatelessWidget {
  const _ModeToggle({
    required this.video,
    required this.videoAvailable,
    required this.podcast,
    required this.onChanged,
  });

  final bool video;

  /// False when the app proved the song has no video: that half is dimmed and
  /// cannot be selected.
  final bool videoAvailable;
  final bool podcast;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    // Each half sets its own target: deriving it from `selected` inverted the
    // Song half, so tapping Song while in Video re-selected Video.
    Widget half(String label, bool selected, bool value, Key key,
        {bool enabled = true}) {
      final pill = InkWell(
        key: key,
        borderRadius: BorderRadius.circular(14),
        onTap: !enabled || selected ? null : () => onChanged(value),
        child: AnimatedContainer(
          duration: AppMotion.dur(context, AppMotion.micro),
          curve: AppMotion.curve,
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 6),
          decoration: BoxDecoration(
            color: selected ? AppColors.action : Colors.transparent,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 11,
              letterSpacing: 0.4,
              fontWeight: FontWeight.w600,
              color: !enabled
                  ? AppColors.mute.withValues(alpha: 0.35)
                  : selected
                      ? AppColors.charcoal
                      : AppColors.mute,
            ),
          ),
        ),
      );
      // A disabled half must not even react to a press: MotionPress has its own
      // pointer listener, independent of InkWell's onTap.
      return enabled ? MotionPress(scale: 0.94, child: pill) : pill;
    }

    return Container(
      height: 32,
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: AppColors.ink.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          half(podcast ? 'Audio' : 'Song', !video, false,
              const ValueKey('player_mode_song')),
          half('Video', video, true, const ValueKey('player_mode_video'),
              enabled: videoAvailable),
        ],
      ),
    );
  }
}

/// Slider + time labels isolated: only this row rebuilds per second.
class _PlayerSlider extends StatefulWidget {
  const _PlayerSlider({
    this.accent,
    this.videoMode = false,
    this.video,
  });

  /// Artwork colour when the option is on; null keeps the app palette.
  final Color? accent;

  /// Drives the video position/duration instead of the audio's.
  final bool videoMode;

  /// Live video controller while [videoMode] is open; null until it loads.
  final ValueNotifier<VideoPlayerController?>? video;

  @override
  State<_PlayerSlider> createState() => _PlayerSliderState();
}

class _PlayerSliderState extends State<_PlayerSlider> {
  double? _dragValue;
  String? _dragSongId;
  int? _lastSeekMinute;
  DateTime? _lastSeekTick;

  String _fmt(Duration d) {
    if (d.inHours >= 1) return formatClock(d);
    final m = d.inMinutes;
    final s = d.inSeconds % 60;
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  @override
  void didUpdateWidget(_PlayerSlider oldWidget) {
    super.didUpdateWidget(oldWidget);
    // The two players are separate clocks; an unfinished drag cannot carry
    // across a mode switch.
    if (oldWidget.videoMode != widget.videoMode) {
      _dragValue = null;
      _lastSeekMinute = null;
      _lastSeekTick = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final video = widget.video;
    if (widget.videoMode && video != null) {
      return ValueListenableBuilder<VideoPlayerController?>(
        valueListenable: video,
        builder: (context, c, _) {
          // No controller yet: the audio is the playback (see the transport).
          if (c == null) return _audioSlider(context);
          return ValueListenableBuilder<VideoPlayerValue>(
            valueListenable: c,
            builder: (context, value, _) => _slider(
              value.position.inSeconds,
              value.duration.inSeconds,
              (at) => c.seekTo(at).catchError((_) {}),
            ),
          );
        },
      );
    }
    return _audioSlider(context);
  }

  Widget _audioSlider(BuildContext context) {
    final posSec =
        context.select<AudioPlayerService, int>((s) => s.position.inSeconds);
    final durSec =
        context.select<AudioPlayerService, int>((s) => s.duration.inSeconds);
    final songId =
        context.select<AudioPlayerService, String?>((s) => s.currentSong?.id);
    if (songId != _dragSongId) {
      // A track change must not carry an unfinished drag onto the new song.
      _dragSongId = songId;
      _dragValue = null;
      _lastSeekMinute = null;
      _lastSeekTick = null;
    }
    final audio = context.read<AudioPlayerService>();
    return _slider(posSec, durSec, audio.seek);
  }

  /// Shared row; [seek] null means no player is ready yet (slider disabled).
  Widget _slider(
      int posSec, int durSec, Future<void> Function(Duration)? seek) {
    final max = durSec > 0 ? durSec.toDouble() : 1.0;
    final value = (_dragValue ?? posSec.toDouble()).clamp(0.0, max);
    final shownSec = _dragValue?.round() ?? posSec;
    return Column(
      children: [
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: 3,
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5),
            overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
            activeTrackColor: widget.accent ?? AppColors.ink,
            inactiveTrackColor: AppColors.line,
            thumbColor: widget.accent ?? AppColors.ink,
          ),
          child: Slider(
            value: value,
            max: max,
            onChangeStart: seek == null
                ? null
                : (v) {
                    _lastSeekMinute = v ~/ 60;
                    _lastSeekTick = null;
                  },
            onChanged: seek == null
                ? null
                : (v) {
                    final minute = v ~/ 60;
                    if (minute != _lastSeekMinute) {
                      _lastSeekMinute = minute;
                      final now = DateTime.now();
                      final last = _lastSeekTick;
                      if (last == null ||
                          now.difference(last) >=
                              const Duration(milliseconds: 100)) {
                        _lastSeekTick = now;
                        HapticFeedback.selectionClick();
                      }
                    }
                    setState(() => _dragValue = v);
                  },
            onChangeEnd: seek == null
                ? null
                : (v) {
                    seek(Duration(seconds: v.toInt()));
                    _lastSeekMinute = null;
                    _lastSeekTick = null;
                    setState(() => _dragValue = null);
                  },
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              // The clock follows the thumb while dragging, not the stream.
              Text(_fmt(Duration(seconds: shownSec)),
                  style: TextStyle(fontSize: 11, color: AppColors.inkSoft)),
              Text(_fmt(durSec > 0 ? Duration(seconds: durSec) : Duration.zero),
                  style: TextStyle(fontSize: 11, color: AppColors.inkSoft)),
            ],
          ),
        ),
      ],
    );
  }
}
