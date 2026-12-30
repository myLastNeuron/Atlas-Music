import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/song.dart';
import '../services/audio_service.dart';
import '../services/storage_service.dart';
import '../theme/app_theme.dart';
import '../widgets/app_transitions.dart';
import '../widgets/artwork.dart';
import '../widgets/liquid_background.dart';
import '../widgets/mini_player.dart';
import '../widgets/play_helper.dart';
import '../widgets/skeleton_card.dart';
import '../widgets/song_actions.dart';

/// Shared list scaffold for a stored song collection (liked, downloaded).
/// Reloads whenever storage notifies, so changes made anywhere reflect here.
class SongCollectionScreen extends StatefulWidget {
  final String title;
  final String listKey;
  final IconData emptyIcon;
  final String emptyTitle;
  final String emptyHint;
  final Future<List<Song>> Function() load;
  final Widget Function(Song, int, List<Song>) trailing;

  /// Long-press counterpart of the row menu's "Remove from downloads". The
  /// menu builds its own callback through [trailing]; without this the same
  /// action is missing when the row is held.
  final Future<void> Function()? Function(Song, int, List<Song>)?
      onRemoveFromDownloads;

  /// Remote lists (an artist's release) load once; local collections
  /// (liked/downloads) reload on any storage change. Remote reloads would
  /// otherwise re-hit the network on every like or download anywhere.
  final bool reloadOnStorage;

  /// Queue tag forwarded to playback; podcast creator lists pass 'podcast'
  /// so the episode queue skips the music filter.
  final String? queueOrigin;

  const SongCollectionScreen({
    super.key,
    required this.title,
    required this.listKey,
    required this.emptyIcon,
    required this.emptyTitle,
    required this.emptyHint,
    required this.load,
    required this.trailing,
    this.onRemoveFromDownloads,
    this.reloadOnStorage = true,
    this.queueOrigin,
  });

  @override
  State<SongCollectionScreen> createState() => _SongCollectionScreenState();
}

class _SongCollectionScreenState extends State<SongCollectionScreen> {
  final _storage = StorageService.instance;
  List<Song> _songs = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    if (widget.reloadOnStorage) _storage.addListener(_load);
    _load();
  }

  @override
  void dispose() {
    if (widget.reloadOnStorage) _storage.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    List<Song> songs;
    try {
      songs = await widget.load();
    } catch (_) {
      // A throwing loader (e.g. an album fetch while offline) must not leave
      // the screen spinning forever. On a failed pull-to-refresh, keep the
      // rows already on screen instead of wiping them.
      songs = _loading ? const [] : _songs;
    }
    if (!mounted) return;
    setState(() {
      _songs = songs;
      _loading = false;
    });
  }

  /// Only remote collections (the artist's releases) get pull-to-refresh:
  /// stored lists already reload from the storage listener.
  Widget _withRefresh(Widget list) {
    if (widget.reloadOnStorage) return list;
    return RefreshSkeleton(
      onRefresh: _load,
      skeletonPadding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
      child: list,
    );
  }

  @override
  Widget build(BuildContext context) {
    final hasSong =
        context.select<AudioPlayerService, bool>((s) => s.currentSong != null);
    final isPodcast = widget.queueOrigin == 'podcast';
    return LiquidBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          elevation: 0,
          leading: IconButton(
            icon: Icon(Icons.arrow_back, color: AppColors.ink),
            onPressed: () => Navigator.pop(context),
          ),
          title: Text(widget.title,
              style: TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 17,
                  color: AppColors.ink)),
          centerTitle: true,
        ),
        body: SafeArea(
          bottom: false,
          child: Stack(
            children: [
              AnimatedSwitcher(
                duration: AppMotion.dur(context, AppMotion.modal),
                switchInCurve: AppMotion.curve,
                switchOutCurve: Curves.easeInCubic,
                transitionBuilder: fadeRiseTransition,
                child: _loading
                    ? const Center(
                        key: ValueKey('songs_loading'),
                        child: SizedBox(
                            width: 24,
                            height: 24,
                            child: CircularProgressIndicator(strokeWidth: 2)))
                    : _songs.isEmpty
                        ? Center(
                            key: const ValueKey('songs_empty'),
                            child: Padding(
                              padding: const EdgeInsets.all(32),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(widget.emptyIcon,
                                      size: 44, color: AppColors.mute),
                                  const SizedBox(height: 12),
                                  Text(widget.emptyTitle,
                                      style: TextStyle(
                                          fontSize: 15,
                                          fontWeight: FontWeight.w600,
                                          color: AppColors.ink)),
                                  const SizedBox(height: 6),
                                  Text(widget.emptyHint,
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                          fontSize: 13,
                                          color: AppColors.inkSoft)),
                                ],
                              ),
                            ),
                          )
                        : _withRefresh(
                            ListView.builder(
                              key: ValueKey(widget.listKey),
                              padding: EdgeInsets.only(
                                  left: isPodcast ? 16 : 8,
                                  right: isPodcast ? 12 : 8,
                                  top: 8,
                                  bottom: hasSong ? 190 : 120),
                              physics: widget.reloadOnStorage
                                  ? const BouncingScrollPhysics()
                                  : const AlwaysScrollableScrollPhysics(
                                      parent: BouncingScrollPhysics()),
                              itemCount: _songs.length,
                              itemBuilder: (_, i) {
                                final s = _songs[i];
                                if (isPodcast) {
                                  return _PodcastEpisodeRow(
                                    song: s,
                                    queue: _songs,
                                    index: i,
                                    queueOrigin: widget.queueOrigin,
                                    onRemoveFromDownloads: widget
                                        .onRemoveFromDownloads
                                        ?.call(s, i, _songs),
                                    trailing:
                                        widget.trailing(s, i, _songs),
                                  );
                                }
                                return MotionPress(
                                  child: SongLongPress(
                                    song: s,
                                    queue: _songs,
                                    index: i,
                                    queueOrigin: widget.queueOrigin,
                                    onRemoveFromDownloads: widget
                                        .onRemoveFromDownloads
                                        ?.call(s, i, _songs),
                                    child: ListTile(
                                      shape: RoundedRectangleBorder(
                                          borderRadius:
                                              BorderRadius.circular(14)),
                                      leading: Artwork(s.thumbnailUrl,
                                          size: 48, radius: 10),
                                      title: Text(s.title,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                              fontSize: 14,
                                              fontWeight: FontWeight.w500,
                                              color: AppColors.ink)),
                                      subtitle: Text(s.artist,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                              color: AppColors.inkSoft,
                                              fontSize: 12)),
                                      trailing: songTrailing(
                                          s, [widget.trailing(s, i, _songs)]),
                                      onTap: () => playSongs(context,
                                          song: s,
                                          queue: _songs,
                                          index: i,
                                          queueOrigin: widget.queueOrigin),
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
              ),
              if (hasSong)
                const Positioned(
                    left: 16, right: 16, bottom: 8, child: MiniPlayer()),
            ],
          ),
        ),
      ),
    );
  }
}

/// Podcast creator rows: large 16:9 artwork contained (never cropped), full
/// title, show name and length legible, whole row plays.
class _PodcastEpisodeRow extends StatelessWidget {
  final Song song;
  final List<Song> queue;
  final int index;
  final String? queueOrigin;
  final Future<void> Function()? onRemoveFromDownloads;
  final Widget trailing;

  const _PodcastEpisodeRow({
    required this.song,
    required this.queue,
    required this.index,
    required this.queueOrigin,
    required this.trailing,
    this.onRemoveFromDownloads,
  });

  String get _show {
    final artist = song.artist.trim();
    if (artist.isNotEmpty && artist.toLowerCase() != 'unknown') return artist;
    final channel = song.channel.trim();
    return channel.isEmpty ? 'Unknown show' : channel;
  }

  @override
  Widget build(BuildContext context) {
    const artWidth = 132.0;
    const artHeight = artWidth * 9 / 16;
    return MotionPress(
      child: SongLongPress(
        song: song,
        queue: queue,
        index: index,
        queueOrigin: queueOrigin,
        onRemoveFromDownloads: onRemoveFromDownloads,
        child: Semantics(
          button: true,
          label: 'Play ${song.title}',
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => playSongs(context,
                song: song, queue: queue, index: index, queueOrigin: queueOrigin),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Stack(
                    children: [
                      Artwork(song.thumbnailUrl,
                          width: artWidth,
                          height: artHeight,
                          radius: 12,
                          fit: BoxFit.contain),
                      Positioned(
                        right: 8,
                        bottom: 8,
                        child: IgnorePointer(
                          child: Container(
                            width: 26,
                            height: 26,
                            decoration: BoxDecoration(
                              color: AppColors.action,
                              shape: BoxShape.circle,
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(
                                      alpha: AppColors.isLight ? 0.18 : 0.35),
                                  blurRadius: 8,
                                  offset: const Offset(0, 2),
                                ),
                              ],
                            ),
                            child: Icon(Icons.play_arrow_rounded,
                                size: 17, color: AppColors.charcoal),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(song.title,
                            style: TextStyle(
                                color: AppColors.ink,
                                fontSize: 14.5,
                                fontWeight: FontWeight.w600,
                                height: 1.28)),
                        const SizedBox(height: 5),
                        Text(_show,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                color: AppColors.inkSoft,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w500,
                                height: 1.2)),
                        const SizedBox(height: 4),
                        Row(
                          children: [
                            Icon(Icons.schedule,
                                size: 13, color: AppColors.mute),
                            const SizedBox(width: 4),
                            Text(formatClock(song.duration),
                                style: TextStyle(
                                    color: AppColors.mute,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600)),
                          ],
                        ),
                      ],
                    ),
                  ),
                  trailing,
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
