import 'package:flutter/material.dart';
import '../widgets/dialog_helpers.dart';
import 'dart:async';
import 'package:flutter/rendering.dart';
import 'package:provider/provider.dart';
import '../models/song.dart';
import '../models/playlist.dart';
import '../services/audio_service.dart';
import '../services/storage_service.dart';
import 'dart:io';
import '../services/user_prefs.dart';
import '../services/song_filter.dart';
import '../services/quick_picks.dart';
import '../services/youtube_service.dart';
import '../theme/app_theme.dart';
import '../widgets/app_transitions.dart';
import '../widgets/artwork.dart';
import '../widgets/liquid_background.dart';
import '../widgets/play_helper.dart';
import '../widgets/skeleton_card.dart';
import '../widgets/song_actions.dart';
import 'history_screen.dart';
import 'playlist_detail_screen.dart';

const _popularBadPhrases = [
  'viral',
  'whatsapp status',
  'reels song',
  'tiktok version',
  'speed up',
  'slowed + reverb',
  'slowed & reverb',
  'bass boosted',
  '8d audio',
  'use headphones',
  'cover song',
  'fan made',
  'unreleased',
  'billboard hot 100',
  'billboard hot',
  'trailer',
  'teaser',
  'official trailer',
  'movie',
  'clip',
];

const _badChannels = [
  'youtube movies',
  'trailer',
  'film',
  'netflix',
  'prime video',
  'hbo',
  'disney',
  'clip official',
];

const _recommendationBadPhrases = [
  'lyric video',
  'lyrics',
  'karaoke',
  'fan made',
  'fanmade',
  'sped up',
  'speed up',
  'slowed',
  'reverb',
  'bass boosted',
  'nightcore',
  'mashup',
  'bootleg',
  'unofficial',
  'reaction',
  'compilation',
  'full album',
  '1 hour',
  '10 hours',
  'movie scene',
  'dialogue',
  'full movie',
  'trailer',
  'teaser',
  'movie clip',
  'whatsapp status',
  'tiktok version',
  'reels song',
  'behind the scenes',
];
final _recommendationBadWords = RegExp(
    r'\b(remix|remixed|remixaudio|edit|edits|cover|covers|short|shorts|tiktok|instrumental|upload|reupload|loop|looped|extended|8d|10d|podcast|interview|tribute|karaoke|live performance|concert)\b');

bool _titleLongEnough(String s) => s.trim().split(RegExp(r'\s+')).length >= 2;

/// Artists the user has shown taste for, from every available signal.
Set<String> _tasteArtistsOf(
  Iterable<String> selected,
  Iterable<String> topArtists,
  Iterable<Song> recent,
  Iterable<Song> liked,
) =>
    <String>{
      ...selected,
      ...topArtists,
      ...recent.map((s) => s.artist),
      ...liked.map((s) => s.artist),
    }..removeWhere((a) => a.trim().isEmpty || a.toLowerCase() == 'unknown');

/// The taste artist a generated "<artist> songs" query belongs to, or null.
String? _canonicalArtistFor(String query, Iterable<String> tasteArtists) {
  final key = query.trim().toLowerCase();
  for (final artist in tasteArtists) {
    if (key == '${artist.toLowerCase()} songs') return artist;
  }
  return null;
}

/// Exact size of the RECOMMENDED FOR YOU rail: fill to 15, never exceed it.
const int _recommendedTarget = 15;

List<Song> filterRecommendedSongs(List<Song> songs,
    {String? userName,
    String? canonicalArtist,
    MusicLanguage language = MusicLanguage.all}) {
  Set<String> tokens(String s) => s
      .toLowerCase()
      .split(RegExp(r'[^a-z0-9\u00c0-\u024f\u0900-\u097f]+'))
      .where((t) => t.length > 1)
      .toSet();

  final canon = canonicalArtist == null ? <String>{} : tokens(canonicalArtist);
  return songs.where((s) {
    final t = s.title.toLowerCase();
    final a = s.artist.toLowerCase();
    final c = s.channel.toLowerCase();
    if (t.trim().isEmpty) return false;
    // Discovery candidates must have a known, plausible song length; unlike
    // explicit user libraries, unknown-duration search hits are too risky.
    if (s.duration.inSeconds <= 0) return false;
    if (!_titleLongEnough(t) && (a.trim().isEmpty || a == 'unknown')) {
      return false;
    }
    // GLOBAL rules: 00:45–07:00 window + strict selected language.
    if (s.isPodcast) return false;
    if (!SongFilter.inDurationWindow(s)) return false;
    if (SongFilter.isMusicVideo(s)) return false;
    if (!SongFilter.matchesLanguage(s, language)) return false;
    if (_recommendationBadPhrases.any((b) => t.contains(b) || a.contains(b))) {
      return false;
    }
    if (_popularBadPhrases.any((b) => t.contains(b))) return false;
    if (_recommendationBadWords.hasMatch(t) ||
        _recommendationBadWords.hasMatch(a)) {
      return false;
    }
    if (_badChannels.any((b) => c.contains(b))) return false;
    if (canon.isNotEmpty) {
      final titleHit = tokens(s.title).intersection(canon).isNotEmpty;
      final artistHit = tokens(s.artist).intersection(canon).isNotEmpty;
      if (!titleHit && !artistHit) return false;
      final channel = c.trim();
      if (channel.isNotEmpty) {
        final channelHit = tokens(channel).intersection(canon).isNotEmpty;
        const trustedLabelHints = [
          'vevo',
          'topic',
          'official',
          'records',
          'music',
          'entertainment',
          'sony',
          'universal',
          'warner',
          'interscope',
          'republic',
          't-series',
          'zee',
          'saregama',
          'yrf',
        ];
        final labelChannel =
            trustedLabelHints.any((hint) => channel.contains(hint));
        if (!channelHit && !labelChannel) return false;
      }
    }
    final uname = userName?.toLowerCase() ?? '';
    if (uname.length > 2 && (t.contains(uname) || a.contains(uname))) {
      return false;
    }
    return true;
  }).toList();
}

class HomeScreen extends StatefulWidget {
  final String userName;
  const HomeScreen({super.key, required this.userName});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  final YouTubeService _yt = YouTubeService();
  final StorageService _storage = StorageService();
  final UserPrefs _prefs = UserPrefs();

  MusicLanguage _selectedLanguage = MusicLanguage.all;
  Set<String> _selectedGenres = {};
  Set<String> _selectedArtists = {};

  List<Song> _recommended = [];
  List<Song> _recent = [];
  List<QuickPick> _quickPicks = [];
  bool _qpLoading = false;
  // No picks until first play: the first real song heard flips this
  // false and builds session-driven picks via the listener below.
  bool _qpCold = false;
  ImageProvider? _avatarProvider;
  // Last song already recorded to Recently Played. The player notifies
  // listeners every second while playing — without this guard every tick
  // rewrote storage and rebuilt Home, churning the UI constantly.
  String? _lastRecentId;
  List<Playlist> _playlists = [];
  bool _recError = false;
  bool _loading = false;
  String? _avatarUrl;
  bool _hasHistory = false;

  AudioPlayerService? _audio;
  VoidCallback? _playbackListener;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    userAvatarVersion.addListener(_onAvatarChanged);
    _loadPreferences();
    _listenToPlayback();
  }

  void _listenToPlayback() {
    final audio = context.read<AudioPlayerService>();
    _audio = audio;
    _playbackListener = () {
      if (!mounted) return;
      final svc = audio;
      final cur = svc.currentSong;
      // One record per song, on song change only. Position ticks fire
      // every second while playing — recording on every tick rewrote
      // storage + rebuilt this screen constantly. Pauses, background
      // preloads, and queue growth never count as new activity.
      if (cur != null && svc.isPlaying && cur.id != _lastRecentId) {
        _lastRecentId = cur.id;
        unawaited(_recordPlay(cur));
        // First real signal: swap cold-start generic picks for
        // session-driven ones exactly once.
        if (_qpCold && !_qpLoading) {
          _qpCold = false;
          _fetchQuickPicks(force: true);
        }
      }
    };
    audio.addListener(_playbackListener!);
  }

  Future<void> _refreshRecent() async {
    final r = await _storage.getRecentlyPlayed();
    if (mounted) {
      // History is raw user data: no discovery filtering, so the rail
      // reflects exactly what was played (including playlist tracks).
      setState(() => _recent = r);
    }
  }

  /// Write then re-read: re-reading before the write lands rendered the rail
  /// one song behind (and left the first play missing entirely).
  Future<void> _recordPlay(Song song) async {
    await _storage.addToRecentlyPlayed(song);
    if (!mounted) return;
    await _refreshRecent();
  }

  Future<void> _openHistory() async {
    await pushAppPage(context, const HistoryScreen());
    // Deletions on the History page must reflect on the rail.
    await _refreshRecent();
  }

  /// Same shared avatar as Profile: standalone read with its own guard,
  /// so a corrupt unrelated pref can never blank the photo on one
  /// screen while the other still shows it.
  bool _avatarError = false;
  Future<void> _refreshAvatar() async {
    try {
      final avatar = await _prefs.getAvatar();
      if (!mounted) return;
      if (avatar != _avatarUrl) {
        ImageProvider? provider;
        if (avatar != null) {
          try {
            provider = (avatar.startsWith('http')
                ? NetworkImage(avatar)
                : FileImage(File(avatar))) as ImageProvider;
          } catch (_) {
            provider = null;
          }
        }
        setState(() {
          _avatarUrl = avatar;
          _avatarError = false;
          _avatarProvider = provider;
        });
      }
    } catch (_) {}
  }

  Future<void> _loadPreferences() async {
    // Avatar first and independent: must match Profile even if another
    // pref read below throws.
    await _refreshAvatar();
    final language = await _prefs.getLanguage();
    final genres = await _prefs.getGenres();
    final artists = await _prefs.getArtists();
    if (!mounted) return;
    setState(() {
      _selectedLanguage = language;
      _selectedGenres = genres;
      _selectedArtists = artists;
    });
    await _load();
  }

  Future<void> _load({bool force = false}) async {
    if (_loading && !force) return;
    _loading = true;
    try {
      final recent = await _storage.getRecentlyPlayed();
      final pls = (await _storage.getPlaylists())
          .where((p) => p.id != StorageService.downloadedPlaylistId)
          .toList();
      final hasHistory = await _storage.hasEnoughHistory();
      if (!mounted) return;
      setState(() {
        _recent = recent;
        _playlists = pls;
        _hasHistory = hasHistory;
      });

      if (!hasHistory) {
        setState(() {
          _recommended = [];
          _recError = false;
        });
        await _fetchQuickPicks();
        return;
      }

      // Build queries only from actual user taste; never fall back to a
      // global celebrity/trending list when personal signals are missing.
      final queries = <String>[];
      void addQuery(String value) {
        final query = value.trim();
        if (query.isEmpty) return;
        final key = query.toLowerCase();
        if (!queries.any((existing) => existing.toLowerCase() == key)) {
          queries.add(query);
        }
      }

      final langName = _selectedLanguage != MusicLanguage.all
          ? _selectedLanguage.name.toLowerCase()
          : '';
      final topArtists = await _storage.getTopArtists(limit: 8);

      final liked = await _storage.getLikedSongs();
      final searchHistory = await _storage.getSearchHistory();
      // Podcast episodes are history, never a music-recommendation seed.
      final recentMusic = recent.where((s) => !s.isPodcast).toList();
      final likedMusic = liked.where((s) => !s.isPodcast).toList();

      for (final artist in _selectedArtists) {
        addQuery('$artist songs');
      }
      for (final artist in topArtists.take(5)) {
        addQuery('$artist songs');
      }
      for (final song in recentMusic.take(6)) {
        if (song.artist.trim().isNotEmpty &&
            song.artist.toLowerCase() != 'unknown') {
          addQuery('${song.artist} songs');
        }
      }
      for (final song in likedMusic.take(4)) {
        if (song.artist.trim().isNotEmpty &&
            song.artist.toLowerCase() != 'unknown') {
          addQuery('${song.artist} songs');
        }
      }
      for (final genre in _selectedGenres.take(5)) {
        addQuery('$genre ${langName.isEmpty ? '' : '$langName '}songs');
      }
      for (final query in searchHistory.take(3)) {
        addQuery(query);
      }

      final tasteArtists = _tasteArtistsOf(
          _selectedArtists, topArtists, recentMusic, likedMusic);
      String? canonicalArtistFor(String query) =>
          _canonicalArtistFor(query, tasteArtists);

      // Quick picks remain their own personalized rail. Recommendation
      // results are gathered first and ranked as one pool, not appended in
      // whichever network request happens to finish first.
      final picksFuture = _fetchQuickPicks();
      final resultGroups = await Future.wait(
        queries.take(8).map((query) => _fetchRecommended(
              query,
              canonicalArtist: canonicalArtistFor(query),
            )),
      );
      await picksFuture;
      if (!mounted) return;
      final candidates = resultGroups.expand((group) => group).toList();
      final stats = await _storage.getListeningStats();
      final notInterested = await _storage.getNotInterested();
      if (!mounted) return;
      final audio = context.read<AudioPlayerService>();
      final queueIds = audio.queue
          .expand((song) => [song.id, song.videoId ?? song.id])
          .followedBy(_quickPicks.expand(
              (pick) => [pick.song.id, pick.song.videoId ?? pick.song.id]))
          .toSet();
      // Taste-only fill: strict personalized picks first; if the narrow
      // pool falls short of the 15-song rail, a second pass relaxes the
      // personal-signal gate and the per-artist cap. Never trending/global.
      List<QuickPick> rankFor(int perArtist, bool personal) =>
          QuickPicksEngine.rank(
            recent: recentMusic.take(5).toList(),
            candidates: candidates,
            stats: stats,
            notInterested: notInterested,
            topArtists: topArtists,
            likedIds: likedMusic.map((song) => song.id).toSet(),
            queueIds: queueIds,
            userLanguage: _selectedLanguage,
            selectedArtists: _selectedArtists.toList(),
            count: _recommendedTarget,
            maxPerArtist: perArtist,
            requirePersonalSignal: personal,
          );
      var ranked = rankFor(2, true);
      if (ranked.length < _recommendedTarget) {
        final seen = ranked.map((pick) => pick.song.id).toSet();
        final extra = rankFor(4, false).where((pick) => seen.add(pick.song.id));
        ranked = [...ranked, ...extra].take(_recommendedTarget).toList();
      }
      if (!mounted) return;
      setState(() {
        _recommended = ranked.map((pick) => pick.song).toList();
        _recError = candidates.isEmpty;
      });
    } catch (_) {
      // A storage/provider throw must not escape (unhandled async) or leave
      // the rails blank with no explanation. Surface the error state.
      if (mounted) {
        setState(() => _recError = true);
      }
    } finally {
      _loading = false;
    }
  }

  /// Session-aware Quick Picks: the seed (current or latest track) drives
  /// candidate queries, then [QuickPicksEngine] ranks them. Generated
  /// ONCE per app launch and on manual refresh only — never rolling.
  /// Playing, skipping, pausing, browsing, or background queue growth
  /// must not replace the visible rail.
  Future<void> _fetchQuickPicks({bool force = false}) async {
    if (_qpLoading) return;
    // Stable rail: keep showing the current picks unless the user asked
    // for fresh ones (pull-to-refresh / refresh button) or there are none
    // yet (cold start).
    if (!force && _quickPicks.isNotEmpty) return;
    _qpLoading = true;
    try {
      final audio = context.read<AudioPlayerService>();
      final current = audio.currentSong;
      final seed = current != null && !current.isPodcast ? current : null;
      final rawRecent = await _storage.getRecentlyPlayed();
      final recent = SongFilter.apply(rawRecent, language: _selectedLanguage);
      final effectiveSeed = seed ?? (recent.isNotEmpty ? recent.first : null);
      final stats = await _storage.getListeningStats();
      final topArtists = await _storage.getTopArtists(limit: 10);

      final liked = await _storage.getLikedSongs();
      final likedMusic = liked.where((s) => !s.isPodcast).toList();
      final notInterested = await _storage.getNotInterested();
      final searches = await _storage.getSearchHistory();
      final queueIds = audio.queue
          .map((s) => s.videoId ?? s.id)
          .followedBy(audio.queue.map((s) => s.id))
          .toSet();

      // No listening yet: no picks at all. Quick Picks only suggest
      // after the user heard a song — never generic placeholders.
      if (effectiveSeed == null && recent.isEmpty) {
        if (!mounted) return;
        setState(() {
          _quickPicks = [];
          _qpCold = true;
        });
        return;
      }

      final lang = _selectedLanguage;
      // Diverse queries: every taste source gets its own query so the pool
      // spans artists. Single-artist pools collapse below 10 after the
      // engine's per-artist cap. Session artists lead for similarity.
      final queries = <String>[];
      void addQuery(String q) {
        final query = q.trim();
        if (query.isEmpty) return;
        final key = query.toLowerCase();
        if (!queries.any((e) => e.toLowerCase() == key)) queries.add(query);
      }

      if (effectiveSeed != null && effectiveSeed.artist.isNotEmpty) {
        addQuery('${effectiveSeed.artist} songs');
      }
      for (final artist in topArtists.take(4)) {
        if (effectiveSeed != null &&
            artist.toLowerCase() == effectiveSeed.artist.toLowerCase()) {
          continue;
        }
        addQuery('$artist songs');
      }
      for (final artist in _selectedArtists.take(3)) {
        addQuery('$artist songs');
      }
      for (final song in likedMusic.take(4)) {
        if (song.artist.trim().isNotEmpty &&
            song.artist.toLowerCase() != 'unknown') {
          addQuery('${song.artist} songs');
        }
      }
      for (final song in recent.skip(1).take(4)) {
        if (song.artist.trim().isNotEmpty &&
            song.artist.toLowerCase() != 'unknown') {
          addQuery('${song.artist} songs');
        }
      }
      for (final genre in _selectedGenres.take(3)) {
        addQuery('$genre songs');
      }
      for (final query in searches.take(2)) {
        addQuery(query);
      }

      final tasteArtists =
          _tasteArtistsOf(_selectedArtists, topArtists, recent, likedMusic);
      String? canonicalArtistFor(String query) =>
          _canonicalArtistFor(query, tasteArtists);

      final pool = <Song>[];
      final seen = <String>{};
      final sourceScores = <String, double>{};

      Future<List<Song>> fetchQuery(String q,
          {int limit = 12, String? canonicalArtist}) async {
        try {
          final songs = await _yt
              .search(q, limit: limit)
              .timeout(const Duration(seconds: 8));
          return filterRecommendedSongs(
            songs,
            userName: widget.userName,
            canonicalArtist: canonicalArtist,
            language: lang,
          );
        } catch (_) {
          return const [];
        }
      }

      // YouTube Music's radio for the current seed: the only candidate
      // source that knows genre/co-listen neighbours, not just artists.
      final seedId = effectiveSeed?.videoId ?? effectiveSeed?.id ?? '';
      final radioFuture = seedId.isEmpty
          ? Future.value(const <Song>[])
          : _yt
              .getRadioSongs(seedId, limit: 25)
              .timeout(const Duration(seconds: 8))
              .catchError((Object _) => const <Song>[]);

      final groups = await Future.wait(queries.take(6).map((q) =>
          fetchQuery(q, limit: 16, canonicalArtist: canonicalArtistFor(q))));
      final radio = await radioFuture;
      if (!mounted) return;

      // Fixed assembly order (radio, then rails in query order) so the same
      // state produces the same pool regardless of which request finished
      // first.
      final qualifiedRadio = filterRecommendedSongs(
        radio.where((s) => s.id != seedId).toList(),
        userName: widget.userName,
        language: lang,
      );
      for (var i = 0; i < qualifiedRadio.length; i++) {
        final song = qualifiedRadio[i];
        final vid = song.videoId ?? song.id;
        if (!seen.add(vid)) continue;
        pool.add(song);
        sourceScores[vid] = 1 - i / qualifiedRadio.length;
      }
      for (final group in groups) {
        for (final song in group) {
          if (seen.add(song.videoId ?? song.id)) pool.add(song);
        }
      }

      if (!mounted) return;
      final sessionRecent = effectiveSeed != null
          ? [
              effectiveSeed,
              ...recent.where((s) => s.id != effectiveSeed.id).take(4)
            ]
          : recent.take(5).toList();
      final picks = QuickPicksEngine.rank(
        recent: sessionRecent,
        candidates: pool,
        stats: stats,
        notInterested: notInterested,
        sourceScores: sourceScores,
        topArtists: topArtists,
        likedIds: likedMusic.map((s) => s.id).toSet(),
        queueIds: queueIds,
        userLanguage: lang,
        selectedArtists: _selectedArtists.toList(),
        count: 10,
        requirePersonalSignal: true,
      );
      if (!mounted) return;
      setState(() {
        _quickPicks = picks;
        // No session signal went in: placeholders until first play.
        _qpCold = sessionRecent.isEmpty;
      });
    } finally {
      _qpLoading = false;
    }
  }

  /// Manual Quick Picks refresh: clear the stable rail and generate a
  /// fresh set. This + pull-to-refresh + cold start are the ONLY paths
  /// that replace the visible picks.
  Future<void> _refreshQuickPicks() async {
    setState(() => _quickPicks = []);
    await _fetchQuickPicks(force: true);
  }

  Future<List<Song>> _fetchRecommended(
    String query, {
    String? canonicalArtist,
  }) async {
    try {
      final songs = await _yt
          .search(query, limit: 15)
          .timeout(const Duration(seconds: 8));
      if (songs.isEmpty) return const [];
      return filterRecommendedSongs(songs,
          userName: widget.userName,
          canonicalArtist: canonicalArtist,
          language: _selectedLanguage);
    } catch (_) {
      return const [];
    }
  }

  Future<void> _play(Song song, List<Song> queue, int index,
      {String? queueOrigin}) async {
    bool matches(Song s) =>
        (song.videoId != null && s.videoId == song.videoId) || s.id == song.id;
    // Keep the tapped position when it still holds this song: queues keep
    // non-consecutive duplicates, so resolving by id alone started the wrong
    // row.
    final at = index >= 0 && index < queue.length && matches(queue[index])
        ? index
        : queue.indexWhere(matches);
    await playSongs(context,
        song: song,
        queue: queue,
        index: at >= 0 ? at : index,
        queueOrigin: queueOrigin);
    await _storage.addToRecentlyPlayed(song);
    await _refreshRecent();
  }

  /// "Play Quick Picks": play every currently displayed pick in order,
  /// starting immediately. The queue is tagged so that when the picks
  /// finish, personalized continuations keep playing automatically.
  Future<void> _playQuickPicks() async {
    final songs = _quickPicks.map((e) => e.song).toList();
    if (songs.isEmpty) return;
    await _play(songs.first, songs, 0, queueOrigin: 'quickPicks');
  }

  Future<void> _createPlaylistDialog() async {
    final ctrl = TextEditingController();
    final name = await showDisposingDialog<String>(
      context: context,
      controllers: [ctrl],
      builder: (_) => AlertDialog(
        title: const Text('New playlist'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(
              hintText: 'Playlist name', border: OutlineInputBorder()),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel')),
          TextButton(
              onPressed: () => Navigator.pop(context, ctrl.text.trim()),
              child: const Text('Create')),
        ],
      ),
    );
    if (name == null || name.isEmpty) return;
    try {
      await _storage.savePlaylist(Playlist(
        id: 'local-${DateTime.now().microsecondsSinceEpoch}',
        name: name,
        songs: const [],
        createdAt: DateTime.now(),
        source: 'local',
      ));
      if (!mounted) return;
      final p = (await _storage.getPlaylists())
          .where((pl) => pl.id != StorageService.downloadedPlaylistId)
          .toList();
      if (!mounted) return;
      setState(() {
        _playlists = p;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Playlist "$name" created')),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not create playlist')),
      );
    }
  }

  Widget _createPlaylistBanner() {
    return MotionPress(
      child: GestureDetector(
        onTap: _createPlaylistDialog,
        child: GlassSurface(
          borderRadius: const BorderRadius.all(Radius.circular(20)),
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              Stack(
                alignment: Alignment.center,
                children: [
                  Container(
                    width: 84,
                    height: 84,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: AppColors.mist,
                    ),
                    child: Icon(Icons.album, size: 84, color: AppColors.mute),
                  ),
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: AppColors.action,
                    ),
                    child: Icon(Icons.add, size: 28, color: AppColors.charcoal),
                  ),
                ],
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('CREATE NEW\nPLAYLIST',
                        style: TextStyle(
                            color: AppColors.ink,
                            fontSize: 20,
                            fontWeight: FontWeight.w800,
                            height: 1.1)),
                    const SizedBox(height: 8),
                    Text('Build your dream mix',
                        style:
                            TextStyle(color: AppColors.inkSoft, fontSize: 12)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _playlistsSection() {
    if (_playlists.isEmpty) {
      return MotionPress(
        child: GestureDetector(
          onTap: _createPlaylistDialog,
          child: GlassSurface(
            width: double.infinity,
            borderRadius: const BorderRadius.all(Radius.circular(16)),
            padding: const EdgeInsets.symmetric(vertical: 22),
            child: Column(
              children: [
                Icon(Icons.queue_music, size: 32, color: AppColors.mute),
                const SizedBox(height: 8),
                Text('No playlists yet',
                    style: TextStyle(
                        color: AppColors.inkSoft, fontWeight: FontWeight.w600)),
                const SizedBox(height: 4),
                Text('Tap to build your first mix',
                    style: TextStyle(color: AppColors.mute, fontSize: 12)),
              ],
            ),
          ),
        ),
      );
    }
    return SizedBox(
      height: 84,
      child: ListView.separated(
        scrollCacheExtent: const ScrollCacheExtent.pixels(600),
        scrollDirection: Axis.horizontal,
        addAutomaticKeepAlives: false,
        addRepaintBoundaries: true,
        itemCount: _playlists.length,
        separatorBuilder: (_, __) => const SizedBox(width: 12),
        itemBuilder: (context, i) {
          final p = _playlists[i];
          final art = p.thumbnailUrl ?? '';
          return MotionPress(
            child: GestureDetector(
              onTap: () async {
                await pushAppPage(
                  context,
                  PlaylistDetailScreen(playlist: p),
                );
                // Refresh playlists after returning (song may have been
                // added/removed).
                final updated = (await _storage.getPlaylists())
                    .where((p) => p.id != StorageService.downloadedPlaylistId)
                    .toList();
                if (mounted) {
                  setState(() {
                    _playlists = updated;
                  });
                }
              },
              child: GlassSurface(
                width: 220,
                borderRadius: const BorderRadius.all(Radius.circular(16)),
                padding: const EdgeInsets.all(10),
                child: Row(
                  children: [
                    art.isEmpty
                        ? Container(
                            width: 64,
                            height: 64,
                            decoration: BoxDecoration(
                              color: AppColors.mist,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child:
                                Icon(Icons.queue_music, color: AppColors.mute),
                          )
                        : Artwork(art, size: 64, radius: 12),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(p.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  color: AppColors.ink,
                                  fontWeight: FontWeight.w600,
                                  fontSize: 13)),
                          const SizedBox(height: 4),
                          Text('${p.songs.length} songs',
                              style: TextStyle(
                                  color: AppColors.inkSoft, fontSize: 11)),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _recentlyPlayedSection() {
    if (_recent.isEmpty) {
      return GlassSurface(
        width: double.infinity,
        borderRadius: const BorderRadius.all(Radius.circular(16)),
        padding: const EdgeInsets.symmetric(vertical: 24),
        child: Column(
          children: [
            Icon(Icons.history, size: 32, color: AppColors.mute),
            const SizedBox(height: 8),
            Text('No recently played songs',
                style: TextStyle(
                    color: AppColors.inkSoft, fontWeight: FontWeight.w600)),
            const SizedBox(height: 4),
            Text('Songs you play will appear here',
                style: TextStyle(color: AppColors.mute, fontSize: 12)),
          ],
        ),
      );
    }
    return SizedBox(
      height: 200,
      child: ListView.builder(
        scrollCacheExtent: const ScrollCacheExtent.pixels(600),
        scrollDirection: Axis.horizontal,
        addAutomaticKeepAlives: false,
        addRepaintBoundaries: true,
        // At most 10 songs, then a "Show all" entry into full history.
        itemCount: (_recent.length > 10 ? 10 : _recent.length) + 1,
        itemBuilder: (context, i) {
          final shown = _recent.length > 10 ? 10 : _recent.length;
          if (i == shown) return _showAllCard();
          final s = _recent[i];
          return MotionPress(
            child: SongLongPress(
              song: s,
              queue: _recent,
              index: i,
              child: GestureDetector(
                onTap: () => _play(s, _recent, i),
                child: Container(
                  width: 150,
                  margin: const EdgeInsets.only(right: 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(16),
                        child: Stack(
                          children: [
                            Artwork(s.thumbnailUrl,
                                width: 150, height: 130, radius: 0),
                            Positioned(
                              top: 4,
                              right: 4,
                              child: SongMenuButton(
                                compact: true,
                                song: s,
                                queue: _recent,
                                index: i,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(s.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              color: AppColors.ink,
                              fontSize: 13,
                              fontWeight: FontWeight.w500)),
                      songArtistLine(s),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _showAllCard() {
    return MotionPress(
      child: GestureDetector(
        onTap: _openHistory,
        child: Container(
          width: 110,
          margin: const EdgeInsets.only(right: 12),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: 72,
                height: 72,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: AppColors.ink.withValues(alpha: 0.08),
                  border: Border.all(color: AppColors.glassBorder),
                ),
                child: Icon(Icons.arrow_forward, color: AppColors.ink),
              ),
              const SizedBox(height: 10),
              Text('Show all',
                  style: TextStyle(
                      color: AppColors.ink,
                      fontWeight: FontWeight.w600,
                      fontSize: 13)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _recommendedList() {
    if (_loading && _recommended.isEmpty) {
      return SizedBox(
        height: 300,
        child: ListView.builder(
          physics: const NeverScrollableScrollPhysics(),
          itemCount: 15,
          itemBuilder: (_, __) => const SkeletonListItem(),
        ),
      );
    }
    if (_recommended.isEmpty) {
      if (!_hasHistory) {
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 24),
          child: Center(
            child: Text('Listen to some music and we\'ll find your best picks.',
                style: TextStyle(color: AppColors.inkSoft, fontSize: 13)),
          ),
        );
      }
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 24),
        child: Center(
          child: Text('No unique recommendations — check back soon',
              style: TextStyle(color: AppColors.mute, fontSize: 12)),
        ),
      );
    }
    final items = _recommended;
    return ListView.separated(
      shrinkWrap: true,
      // A ScrollView with no padding of its own pads itself with
      // MediaQuery.padding — and inside the shell that is the floating mini
      // player + nav height, which this page's SafeArea(bottom: false) leaves
      // in place. Without this the list grew a second 173px band under its last
      // row. The page's own bottom padding is the one that clears the bars.
      padding: EdgeInsets.zero,
      physics: const NeverScrollableScrollPhysics(),
      itemCount:
          items.length > _recommendedTarget ? _recommendedTarget : items.length,
      separatorBuilder: (_, __) => const SizedBox(height: 4),
      itemBuilder: (context, i) {
        final s = items[i];
        return MotionPress(
          child: SongLongPress(
            song: s,
            queue: items,
            index: i,
            child: ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 4),
              leading: Artwork(s.thumbnailUrl, size: 48, radius: 10),
              title: Text(s.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      color: AppColors.ink,
                      fontSize: 13,
                      fontWeight: FontWeight.w500)),
              subtitle: Text(s.artist,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: AppColors.inkSoft, fontSize: 11)),
              trailing: songTrailing(s, [
                SongMenuButton(song: s, queue: items, index: i),
              ]),
              onTap: () => _play(s, items, i),
            ),
          ),
        );
      },
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Warm resume is NOT a reopen: refresh the recent rail + avatar only.
    // A full reload would regenerate Quick Picks every time the user
    // returns from background or the player screen.
    if (state == AppLifecycleState.resumed && mounted) {
      _refreshRecent();
      _refreshAvatar();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    userAvatarVersion.removeListener(_onAvatarChanged);
    final audio = _audio;
    if (audio != null && _playbackListener != null) {
      audio.removeListener(_playbackListener!);
    }
    _yt.dispose();
    super.dispose();
  }

  void _onAvatarChanged() {
    _refreshAvatar();
  }

  Future<void> _onRefresh() async {
    _recommended = [];
    _quickPicks = [];
    _lastRecentId = null;
    _recent = [];
    _playlists = [];
    _recError = false;
    if (mounted) setState(() {});
    await _load(force: true);
  }

  @override
  Widget build(BuildContext context) {
    // The shell draws the mini player + floating nav over the body
    // (extendBody). Pad the end of the list above them, or the last rows show
    // through the glass — which reads as ghosted text on top of the bar.
    final bool hasSong = context.select<AudioPlayerService, bool>(
        (s) => s.currentSong != null || s.isLoading);
    // Stable rail: NO seed check here. The picks generated at cold start
    // (or manual refresh) stay put while playing, skipping, pausing, or
    // browsing. Background continuation + preloading never touch them.
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        bottom: false,
        child: RefreshIndicator(
          onRefresh: _onRefresh,
          backgroundColor: AppColors.glass,
          color: AppColors.ink,
          child: SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(
                parent: BouncingScrollPhysics()),
            child: Padding(
              padding: EdgeInsets.fromLTRB(16, 12, 16, hasSong ? 190 : 100),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      CircleAvatar(
                        radius: 20,
                        backgroundColor: AppColors.mist,
                        backgroundImage:
                            (_avatarError || _avatarProvider == null)
                                ? null
                                : _avatarProvider,
                        onBackgroundImageError:
                            (_avatarError || _avatarProvider == null)
                                ? null
                                : (_, __) {
                                    // Dead file / offline URL: fall back to the icon
                                    // instead of a blank circle that would mismatch
                                    // the other header.
                                    if (mounted && !_avatarError) {
                                      setState(() {
                                        _avatarError = true;
                                        _avatarProvider = null;
                                      });
                                    }
                                  },
                        child: (_avatarUrl == null || _avatarError)
                            ? Icon(Icons.person,
                                size: 20, color: AppColors.inkSoft)
                            : null,
                      ),
                      const SizedBox(width: 12),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(widget.userName,
                              style: TextStyle(
                                  color: AppColors.ink,
                                  fontSize: 16,
                                  fontWeight: FontWeight.bold)),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  if (_recent.isNotEmpty) ...[
                    Row(
                      children: [
                        Text('Recently Played',
                            style: TextStyle(
                                color: AppColors.ink,
                                fontSize: 16,
                                fontWeight: FontWeight.bold)),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 2),
                          decoration: BoxDecoration(
                            color: AppColors.ink.withValues(alpha: 0.08),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: AppColors.glassBorder),
                          ),
                          child: Text(
                            '${_recent.length} songs',
                            style: TextStyle(
                                color: AppColors.inkSoft, fontSize: 11),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    _recentlyPlayedSection(),
                    const SizedBox(height: 16),
                  ],
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(7),
                        decoration: BoxDecoration(
                          color: AppColors.ink.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: AppColors.glassBorder),
                        ),
                        child: Icon(Icons.bolt, size: 16, color: AppColors.ink),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Quick Picks',
                                style: TextStyle(
                                    color: AppColors.ink,
                                    fontSize: 16,
                                    fontWeight: FontWeight.bold)),
                            Text('Tuned to your session',
                                style: TextStyle(
                                    color: AppColors.inkSoft, fontSize: 11)),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: 'Refresh Quick Picks',
                        onPressed: _refreshQuickPicks,
                        icon: Icon(Icons.refresh,
                            size: 20, color: AppColors.inkSoft),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      onPressed: _quickPicks.isEmpty ? null : _playQuickPicks,
                      icon: const Icon(Icons.play_arrow, size: 20),
                      label: const Text('Play Quick Picks',
                          style: TextStyle(
                              fontSize: 14, fontWeight: FontWeight.w600)),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.action,
                        foregroundColor: AppColors.charcoal,
                        disabledBackgroundColor:
                            AppColors.action.withValues(alpha: 0.25),
                        disabledForegroundColor:
                            AppColors.inkSoft.withValues(alpha: 0.6),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16)),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        elevation: 0,
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    height: 200,
                    child: AnimatedSwitcher(
                      duration: AppMotion.dur(context, AppMotion.modal),
                      switchInCurve: AppMotion.curve,
                      switchOutCurve: Curves.easeInCubic,
                      transitionBuilder: fadeRiseTransition,
                      child: _loading && _quickPicks.isEmpty
                          ? ListView.builder(
                              key: const ValueKey('qp_loading'),
                              scrollDirection: Axis.horizontal,
                              itemCount: 10,
                              itemBuilder: (_, __) => const SkeletonCard(),
                            )
                          : _quickPicks.isEmpty
                              ? Center(
                                  key: const ValueKey('qp_empty'),
                                  child: _recError
                                      ? TextButton.icon(
                                          onPressed: () {
                                            setState(() => _recError = false);
                                            _load();
                                          },
                                          icon: Icon(Icons.refresh,
                                              color: AppColors.inkSoft),
                                          label: Text(
                                              'Couldn\'t load songs — tap to retry',
                                              style: TextStyle(
                                                  color: AppColors.inkSoft,
                                                  fontSize: 13)),
                                        )
                                      : Text(
                                          'Play a song to get picks tuned to your session',
                                          textAlign: TextAlign.center,
                                          style: TextStyle(
                                              color: AppColors.mute,
                                              fontSize: 13)),
                                )
                              : Builder(
                                  key: const ValueKey('qp_list'),
                                  builder: (context) {
                                    final songs =
                                        _quickPicks.map((e) => e.song).toList();
                                    return ListView.builder(
                                      scrollCacheExtent:
                                          const ScrollCacheExtent.pixels(600),
                                      scrollDirection: Axis.horizontal,
                                      addAutomaticKeepAlives: false,
                                      addRepaintBoundaries: true,
                                      itemCount: _quickPicks.length,
                                      itemBuilder: (context, i) {
                                        final pick = _quickPicks[i];
                                        final s = pick.song;
                                        return MotionPress(
                                          child: GestureDetector(
                                            onTap: () => _play(s, songs, i,
                                                queueOrigin: 'quickPicks'),
                                            child: Container(
                                              width: 150,
                                              margin: const EdgeInsets.only(
                                                  right: 12),
                                              child: Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  ClipRRect(
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                            16),
                                                    child: Stack(
                                                      children: [
                                                        Artwork(s.thumbnailUrl,
                                                            width: 150,
                                                            height: 112,
                                                            radius: 0),
                                                        Positioned(
                                                          bottom: 6,
                                                          right: 6,
                                                          child: Container(
                                                            padding:
                                                                const EdgeInsets
                                                                    .all(6),
                                                            decoration:
                                                                BoxDecoration(
                                                              color:
                                                                  Colors.white,
                                                              borderRadius:
                                                                  BorderRadius
                                                                      .circular(
                                                                          20),
                                                              boxShadow: [
                                                                BoxShadow(
                                                                  color: Colors
                                                                      .black
                                                                      .withValues(
                                                                          alpha:
                                                                              0.35),
                                                                  blurRadius:
                                                                      10,
                                                                  offset:
                                                                      const Offset(
                                                                          0, 3),
                                                                ),
                                                              ],
                                                            ),
                                                            child: Icon(
                                                                Icons
                                                                    .play_arrow,
                                                                size: 18,
                                                                color: AppColors
                                                                    .charcoal),
                                                          ),
                                                        ),
                                                      ],
                                                    ),
                                                  ),
                                                  const SizedBox(height: 8),
                                                  Text(s.title,
                                                      maxLines: 1,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      style: TextStyle(
                                                          color: AppColors.ink,
                                                          fontSize: 13,
                                                          fontWeight:
                                                              FontWeight.w500)),
                                                  songArtistLine(s),
                                                  Text(pick.reason,
                                                      maxLines: 1,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      style: TextStyle(
                                                          color: AppColors.mute,
                                                          fontSize: 10)),
                                                ],
                                              ),
                                            ),
                                          ),
                                        );
                                      },
                                    );
                                  }),
                    ),
                  ),
                  const SizedBox(height: 20),
                  _createPlaylistBanner(),
                  const SizedBox(height: 20),
                  Text('YOUR PLAYLISTS',
                      style: TextStyle(
                          color: AppColors.ink,
                          fontSize: 15,
                          fontWeight: FontWeight.w800)),
                  const SizedBox(height: 10),
                  _playlistsSection(),
                  const SizedBox(height: 20),
                  Text('RECOMMENDED FOR YOU',
                      style: TextStyle(
                          color: AppColors.ink,
                          fontSize: 15,
                          fontWeight: FontWeight.w800)),
                  const SizedBox(height: 6),
                  AnimatedSwitcher(
                    duration: AppMotion.dur(context, AppMotion.modal),
                    switchInCurve: AppMotion.curve,
                    switchOutCurve: Curves.easeInCubic,
                    transitionBuilder: fadeRiseTransition,
                    child: _recommendedList(),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
