import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/song.dart';
import '../services/audio_service.dart';
import '../services/song_filter.dart';
import '../services/storage_service.dart';
import '../services/user_prefs.dart';
import '../services/youtube_service.dart';
import '../theme/app_theme.dart';
import '../widgets/app_transitions.dart';
import '../widgets/artwork.dart';
import '../widgets/friendly_error.dart';
import '../widgets/liquid_background.dart';
import '../widgets/play_helper.dart';
import '../widgets/skeleton_card.dart';
import '../widgets/song_actions.dart';
import 'song_collection_screen.dart';

enum _PodcastSort { relevance, shortest, longest }

const _genericFriendlyError = 'Something went wrong. Please try again.';

/// Episodes shorter than this are clips/shorts, not full episodes. Recents and
/// Discover enforce it here; search and show lists are filtered by the service.
const _minEpisodeDuration = Duration(minutes: 5);

/// Episodes kept per Discover topic so a show cannot fill the whole row.
const _episodesPerTopic = 5;

/// Topic rails shown on the idle screen. Order is the progressive load order:
/// the first topic also supplies the featured episode.
const List<String> _topicTitles = [
  'Business & ideas',
  'Stories',
  'Comedy',
  'Science',
];

/// One targeted episode search per topic, in native script where the language
/// has one. Kept to four searches so boot traffic stays bounded; each episode
/// search also hydrates durations in a second request.
const Map<MusicLanguage, List<String>> _topicQueries = {
  MusicLanguage.all: [
    'business podcast',
    'storytelling podcast',
    'comedy podcast',
    'science podcast',
  ],
  MusicLanguage.english: [
    'business podcast',
    'storytelling podcast',
    'comedy podcast',
    'science podcast',
  ],
  MusicLanguage.hindi: [
    'बिजनेस पॉडकास्ट',
    'कहानी पॉडकास्ट',
    'कॉमेडी पॉडकास्ट',
    'विज्ञान पॉडकास्ट',
  ],
  MusicLanguage.spanish: [
    'podcast negocios',
    'podcast historias',
    'podcast comedia',
    'podcast ciencia',
  ],
  MusicLanguage.korean: [
    '비즈니스 팟캐스트',
    '이야기 팟캐스트',
    '코미디 팟캐스트',
    '과학 팟캐스트',
  ],
  MusicLanguage.japanese: [
    'ビジネス ポッドキャスト',
    'ストーリー ポッドキャスト',
    'お笑い ポッドキャスト',
    '科学 ポッドキャスト',
  ],
  MusicLanguage.portuguese: [
    'podcast negócios',
    'podcast histórias',
    'podcast comédia',
    'podcast ciência',
  ],
  MusicLanguage.french: [
    'podcast business',
    'podcast histoires',
    'podcast humour',
    'podcast science',
  ],
  MusicLanguage.punjabi: [
    'ਬਿਜ਼ਨਸ ਪੋਡਕਾਸਟ',
    'ਕਹਾਣੀ ਪੋਡਕਾਸਟ',
    'ਕਾਮੇਡੀ ਪੋਡਕਾਸਟ',
    'ਵਿਗਿਆਨ ਪੋਡਕਾਸਟ',
  ],
  MusicLanguage.arabic: [
    'بودكاست أعمال',
    'بودكاست قصص',
    'بودكاست كوميدي',
    'بودكاست علوم',
  ],
  MusicLanguage.german: [
    'Business Podcast',
    'Geschichten Podcast',
    'Comedy Podcast',
    'Wissenschaft Podcast',
  ],
  MusicLanguage.italian: [
    'podcast business',
    'podcast storie',
    'podcast commedia',
    'podcast scienza',
  ],
  MusicLanguage.indonesian: [
    'podcast bisnis',
    'podcast cerita',
    'podcast komedi',
    'podcast sains',
  ],
  MusicLanguage.turkish: [
    'iş podcast',
    'hikaye podcast',
    'komedi podcast',
    'bilim podcast',
  ],
  MusicLanguage.tamil: [
    'வணிக பாட்காஸ்ட்',
    'கதை பாட்காஸ்ட்',
    'நகைச்சுவை பாட்காஸ்ட்',
    'அறிவியல் பாட்காஸ்ட்',
  ],
  MusicLanguage.telugu: [
    'వ్యాపార పాడ్‌కాస్ట్',
    'కథలు పాడ్‌కాస్ట్',
    'కామెడీ పాడ్‌కాస్ట్',
    'సైన్స్ పాడ్‌కాస్ట్',
  ],
  MusicLanguage.russian: [
    'бизнес подкаст',
    'истории подкаст',
    'юмор подкаст',
    'наука подкаст',
  ],
  MusicLanguage.bengali: [
    'ব্যবসা পডকাস্ট',
    'গল্প পডকাস্ট',
    'কমেডি পডকাস্ট',
    'বিজ্ঞান পডকাস্ট',
  ],
  MusicLanguage.thai: [
    'ธุรกิจ พอดแคสต์',
    'เรื่องเล่า พอดแคสต์',
    'ตลก พอดแคสต์',
    'วิทยาศาสตร์ พอดแคสต์',
  ],
  MusicLanguage.filipino: [
    'negosyo podcast',
    'kuwento podcast',
    'komedya podcast',
    'agham podcast',
  ],
  MusicLanguage.dutch: [
    'business podcast',
    'verhalen podcast',
    'komedie podcast',
    'wetenschap podcast',
  ],
  MusicLanguage.kannada: [
    'ವ್ಯಾಪಾರ ಪಾಡ್‌ಕಾಸ್ಟ್',
    'ಕಥೆ ಪಾಡ್‌ಕಾಸ್ಟ್',
    'ಕಾಮೆಡಿ ಪಾಡ್‌ಕಾಸ್ಟ್',
    'ವಿಜ್ಞಾನ ಪಾಡ್‌ಕಾಸ್ಟ್',
  ],
  MusicLanguage.marathi: [
    'व्यवसाय पॉडकास्ट',
    'गोष्टी पॉडकास्ट',
    'विनोद पॉडकास्ट',
    'विज्ञान पॉडकास्ट',
  ],
};

/// Keep a specific cause from friendlyError; when it only has the generic
/// sentence, name the failed action and the Retry control instead.
String _retryCopy(Object error, String fallback) {
  final message = friendlyError(error);
  return message == _genericFriendlyError ? fallback : message;
}

String _sortLabel(_PodcastSort sort) => switch (sort) {
      _PodcastSort.relevance => 'Relevance',
      _PodcastSort.shortest => 'Shortest',
      _PodcastSort.longest => 'Longest',
    };

String _languageName(MusicLanguage lang) =>
    lang.name[0].toUpperCase() + lang.name.substring(1);

/// Sort results without losing relevance order between equal lengths:
/// List.sort is not stable, so ties fall back to the original index.
List<Song> _sortedEpisodes(List<Song> songs, _PodcastSort sort) {
  if (sort == _PodcastSort.relevance) return songs;
  final indexed = songs.asMap().entries.toList();
  indexed.sort((a, b) {
    final cmp =
        a.value.duration.inSeconds.compareTo(b.value.duration.inSeconds);
    final ordered = sort == _PodcastSort.shortest ? cmp : -cmp;
    return ordered != 0 ? ordered : a.key.compareTo(b.key);
  });
  return [for (final e in indexed) e.value];
}

String _titleKey(Song s) => s.title
    .toLowerCase()
    .replaceAll(RegExp(r'[^\p{L}\p{N}]', unicode: true), '');

/// Adds the episode to [seen] and reports whether it was already there, by
/// video id and by title+show so the same episode cannot fill two rails.
bool _seenEpisode(Set<String> seen, Song s) {
  final id = s.videoId ?? s.id;
  final title = _titleKey(s);
  final show = s.artist.trim().toLowerCase();
  final titleShow = title.isEmpty ? '' : '$title|$show';
  if (seen.contains(id) || (titleShow.isNotEmpty && seen.contains(titleShow))) {
    return true;
  }
  seen.add(id);
  if (titleShow.isNotEmpty) seen.add(titleShow);
  return false;
}

/// Per-topic slice of Discover; [loading] while its search is in flight.
class _TopicSlice {
  final List<Song> episodes;
  final bool loading;
  final String? error;

  const _TopicSlice({
    this.episodes = const [],
    this.loading = true,
    this.error,
  });
}

class PodcastsScreen extends StatefulWidget {
  const PodcastsScreen({super.key});

  @override
  State<PodcastsScreen> createState() => _PodcastsScreenState();
}

class _PodcastsScreenState extends State<PodcastsScreen> {
  final _ctrl = TextEditingController();
  final _yt = YouTubeService();
  final _storage = StorageService.instance;

  MusicLanguage _language = MusicLanguage.all;

  List<Song> _results = [];
  List<String> _creators = [];
  bool _loading = false;
  bool _searched = false;
  String? _searchError;
  String? _lastQuery;
  // Query the currently displayed rows answer, so a failed refresh of the
  // same query can keep them while a failed new query cannot.
  String? _resultsQuery;
  // Language the displayed rows were filtered with; a different selection
  // makes them stale even when the query text is unchanged.
  MusicLanguage? _resultsLanguage;
  _PodcastSort _sort = _PodcastSort.relevance;
  int _searchGen = 0;

  Song? _featured;
  List<_TopicSlice> _topics =
      List.generate(_topicTitles.length, (_) => const _TopicSlice());
  bool _discoverLoading = true;
  String? _discoverError;
  int _discoverGen = 0;

  List<Song> _recentEpisodes = [];
  List<String> _recentCreators = [];
  int _recentGen = 0;

  @override
  void initState() {
    super.initState();
    _storage.addListener(_loadRecents);
    _loadRecents();
    _loadDiscover();
  }

  @override
  void dispose() {
    _storage.removeListener(_loadRecents);
    _yt.dispose();
    _ctrl.dispose();
    super.dispose();
  }

  String _creatorOf(Song s) {
    final artist = s.artist.trim();
    if (artist.isNotEmpty && artist.toLowerCase() != 'unknown') return artist;
    final channel = s.channel.trim();
    return channel.isEmpty ? 'Unknown show' : channel;
  }

  List<String> _creatorsFrom(Iterable<Song> songs) {
    final out = <String>[];
    final seen = <String>{};
    for (final s in songs) {
      final name = _creatorOf(s);
      if (name.isEmpty || name.toLowerCase() == 'unknown') continue;
      if (seen.add(name.toLowerCase())) out.add(name);
    }
    return out;
  }

  /// Tagged, duration-checked episodes for Discover: no clips under five
  /// minutes, no livestream title noise, strict language gate.
  List<Song> _discoverEpisodes(List<Song> raw, MusicLanguage lang) {
    return SongFilter.applyPodcasts(raw, language: lang)
        .where((s) => s.duration >= _minEpisodeDuration)
        .toList();
  }

  Future<void> _loadRecents() async {
    final gen = ++_recentGen;
    List<Song> recent;
    try {
      recent = await _storage.getRecentlyPlayed();
    } catch (_) {
      return;
    }
    if (!mounted || gen != _recentGen) return;
    final episodes = <Song>[];
    final seen = <String>{};
    for (final s in recent) {
      if (!s.isPodcast) continue;
      if (s.duration < _minEpisodeDuration) continue;
      if (!_seenEpisode(seen, s)) episodes.add(s);
    }
    final valid = SongFilter.applyPodcasts(episodes, language: _language);
    setState(() {
      _recentEpisodes = valid;
      _recentCreators = _creatorsFrom(valid);
    });
  }

  /// Loads Discover one topic at a time so the first rail appears before the
  /// rest finish. [keep] leaves existing rows on screen during a refresh and
  /// restores them if a topic's request fails.
  Future<void> _loadDiscover({bool keep = false}) async {
    final gen = ++_discoverGen;
    final lang = _language;
    final previous = List<_TopicSlice>.of(_topics);
    setState(() {
      _discoverLoading = true;
      _discoverError = null;
      if (!keep) {
        _featured = null;
        _topics =
            List.generate(_topicTitles.length, (_) => const _TopicSlice());
      } else {
        _topics = [
          for (final slice in _topics)
            _TopicSlice(episodes: slice.episodes, loading: true),
        ];
      }
    });
    final queries =
        _topicQueries[lang] ?? _topicQueries[MusicLanguage.english]!;
    final seen = <String>{};
    var failures = 0;
    for (var i = 0; i < queries.length; i++) {
      if (!mounted || gen != _discoverGen) return;
      try {
        final raw = await _yt.searchPodcasts(queries[i], limit: 8);
        if (!mounted || gen != _discoverGen) return;
        final fresh = <Song>[];
        for (final s in _discoverEpisodes(raw, lang)) {
          if (_seenEpisode(seen, s)) continue;
          fresh.add(s);
        }
        setState(() {
          if (i == 0 && fresh.isNotEmpty) {
            _featured = fresh.removeAt(0);
          }
          _topics[i] = _TopicSlice(
            episodes: fresh.take(_episodesPerTopic).toList(growable: false),
            loading: false,
          );
        });
      } catch (e) {
        failures++;
        if (!mounted || gen != _discoverGen) return;
        setState(() {
          _topics[i] = _TopicSlice(
            episodes: keep ? previous[i].episodes : const [],
            loading: false,
            error: _retryCopy(
                e, 'Couldn\'t load ${_topicTitles[i]}. Tap Retry to try again.'),
          );
        });
      }
    }
    if (!mounted || gen != _discoverGen) return;
    setState(() {
      _discoverLoading = false;
      final any = _featured != null ||
          _topics.any((t) => t.episodes.isNotEmpty);
      if (!any && failures > 0) {
        // Keep the previous rails on a failed refresh; only the banner changes.
        _discoverError = 'Couldn’t load podcasts. Check your connection.';
      }
    });
  }

  Future<void> _refreshIdle() async {
    await Future.wait([_loadDiscover(keep: true), _loadRecents()]);
  }

  Future<void> _search(String query, {bool showLoading = true}) async {
    final q = query.trim();
    if (q.isEmpty) return;
    final gen = ++_searchGen;
    final lang = _language;
    FocusScope.of(context).unfocus();
    final same = q == _resultsQuery && lang == _resultsLanguage;
    setState(() {
      _lastQuery = q;
      _loading = showLoading;
      _searchError = null;
      if (!same) {
        // Different query or language: rows filtered for the previous request
        // must not linger as if they matched this one.
        _results = [];
        _creators = [];
        _resultsQuery = null;
        _resultsLanguage = null;
        _searched = false;
      }
    });
    try {
      // Podcast queries stay out of the global music search history.
      final raw = await _yt.searchPodcasts(q, limit: 30);
      if (!mounted || gen != _searchGen) return;
      final filtered = SongFilter.applyPodcasts(raw, language: lang)
          .where((s) => s.videoId != null)
          .toList();
      setState(() {
        _results = filtered;
        _resultsQuery = q;
        _resultsLanguage = lang;
        _creators = _creatorsFrom(filtered);
        _loading = false;
        _searched = true;
        _searchError = null;
      });
    } catch (e) {
      if (!mounted || gen != _searchGen) return;
      setState(() {
        _loading = false;
        _searched = true;
        _searchError = _retryCopy(
            e,
            same
                ? 'Couldn\'t refresh episodes. Tap Retry to try again.'
                : 'Couldn\'t load episodes. Tap Retry to try again.');
      });
    }
  }

  Future<void> _refreshSearch() async {
    final q = _resultsQuery ?? _lastQuery;
    if (q == null || q.isEmpty) return;
    await _search(q, showLoading: false);
  }

  void _clearSearch() {
    _searchGen++;
    _ctrl.clear();
    FocusScope.of(context).unfocus();
    setState(() {
      _results = [];
      _creators = [];
      _searched = false;
      _loading = false;
      _searchError = null;
      _lastQuery = null;
      _resultsQuery = null;
      _resultsLanguage = null;
      _sort = _PodcastSort.relevance;
    });
  }

  void _setLanguage(MusicLanguage lang) {
    if (lang == _language) return;
    setState(() {
      _language = lang;
      // Discover rows are language-filtered: drop the old language's picks
      // instead of showing them under the new selection while loading.
      _featured = null;
      _topics =
          List.generate(_topicTitles.length, (_) => const _TopicSlice());
      _discoverError = null;
    });
    _loadDiscover();
    _loadRecents();
    final q = _resultsQuery ?? _lastQuery;
    if (q != null && q.isNotEmpty) _search(q);
  }

  Future<void> _play(Song song, List<Song> queue, int index) async {
    // History is committed by the audio service on a successful play only.
    await playSongs(context,
        song: song, queue: queue, index: index, queueOrigin: 'podcast');
  }

  void _openCreator(String name) {
    pushAppPage(
      context,
      SongCollectionScreen(
        title: name,
        listKey: 'podcast_creator_${name.toLowerCase()}',
        emptyIcon: Icons.podcasts_outlined,
        emptyTitle: 'No episodes found',
        emptyHint: 'Nothing from this creator right now. Pull to refresh.',
        reloadOnStorage: false,
        queueOrigin: 'podcast',
        load: () async => SongFilter.applyPodcasts(
            await _yt.podcastCreatorEpisodes(name),
            language: _language),
        trailing: (s, i, queue) => SongMenuButton(
          song: s,
          queue: queue,
          index: i,
          queueOrigin: 'podcast',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final hasSong = context.select<AudioPlayerService, bool>(
        (s) => s.currentSong != null || s.isLoading);
    final shown = _sortedEpisodes(_results, _sort);
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.only(left: 20, right: 20, top: 14),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text('Podcasts',
                    style: TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.3,
                        color: AppColors.ink)),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
              child: GlassPanel(
                radius: 16,
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Semantics(
                  label: 'Search podcasts',
                  child: TextField(
                    controller: _ctrl,
                    decoration: InputDecoration(
                      hintText: 'Search podcasts',
                      hintStyle: TextStyle(color: AppColors.mute),
                      prefixIcon: Icon(Icons.search, color: AppColors.mute),
                      suffixIcon: ValueListenableBuilder<TextEditingValue>(
                        valueListenable: _ctrl,
                        builder: (_, value, __) {
                          if (value.text.isEmpty) {
                            return const SizedBox.shrink();
                          }
                          return IconButton(
                            tooltip: 'Clear search',
                            icon: const Icon(Icons.clear, size: 20),
                            onPressed: _clearSearch,
                          );
                        },
                      ),
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      contentPadding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                    onChanged: (v) {
                      if (v.isEmpty &&
                          (_loading ||
                              _searched ||
                              _results.isNotEmpty ||
                              _searchError != null)) {
                        _clearSearch();
                      }
                    },
                    onSubmitted: (q) => _search(q),
                    textInputAction: TextInputAction.search,
                  ),
                ),
              ),
            ),
            _languageBar(),
            SizedBox(
              height: 2,
              child:
                  _loading ? const LinearProgressIndicator(minHeight: 2) : null,
            ),
            const SizedBox(height: 6),
            Expanded(
              child: AnimatedSwitcher(
                duration: AppMotion.dur(context, AppMotion.micro),
                switchInCurve: AppMotion.curve,
                switchOutCurve: Curves.easeInCubic,
                transitionBuilder: fadeRiseTransition,
                // Top-left so a content-height scroll view is not centered
                // in the free space above it.
                layoutBuilder: (currentChild, previousChildren) => Stack(
                  alignment: Alignment.topLeft,
                  children: [
                    ...previousChildren,
                    if (currentChild != null) currentChild,
                  ],
                ),
                child: _body(hasSong, shown),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Compact scrollable language tabs instead of a wall of filled chips.
  Widget _languageBar() {
    return SizedBox(
      height: 38,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        physics: const BouncingScrollPhysics(),
        itemCount: MusicLanguage.values.length,
        separatorBuilder: (_, __) => const SizedBox(width: 6),
        itemBuilder: (_, i) {
          final lang = MusicLanguage.values[i];
          final selected = _language == lang;
          return Center(
            child: Semantics(
              button: true,
              selected: selected,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => _setLanguage(lang),
                child: AnimatedContainer(
                  duration: AppMotion.dur(context, AppMotion.micro),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                  decoration: BoxDecoration(
                    color: selected ? AppColors.action : Colors.transparent,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                        color: selected ? Colors.transparent : AppColors.line),
                  ),
                  child: Text(
                    _languageName(lang),
                    style: TextStyle(
                      color:
                          selected ? AppColors.charcoal : AppColors.inkSoft,
                      fontSize: 12.5,
                      fontWeight:
                          selected ? FontWeight.w700 : FontWeight.w500,
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _body(bool hasSong, List<Song> shown) {
    if (_loading && _results.isEmpty) {
      return ListView.builder(
        key: const ValueKey('podcast-loading'),
        physics: const NeverScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(16, 8, 12, hasSong ? 190 : 120),
        itemCount: 6,
        itemBuilder: (_, __) => const _EpisodeSkeletonTile(),
      );
    }
    if (_results.isNotEmpty) {
      return RefreshSkeleton(
        key: const ValueKey('podcast-results'),
        onRefresh: _refreshSearch,
        skeleton: ListView.builder(
          key: const ValueKey('podcast-results-skeleton'),
          physics: const NeverScrollableScrollPhysics(),
          padding: EdgeInsets.fromLTRB(16, 8, 12, hasSong ? 190 : 120),
          itemCount: 6,
          itemBuilder: (_, __) => const _EpisodeSkeletonTile(),
        ),
        child: ListView.builder(
          key: const ValueKey('podcast-results-list'),
          physics: const AlwaysScrollableScrollPhysics(
              parent: BouncingScrollPhysics()),
          padding:
              EdgeInsets.only(left: 16, right: 12, bottom: hasSong ? 190 : 120),
          itemCount: shown.length + 1,
          itemBuilder: (_, i) {
            if (i == 0) return _resultsHeader(shown);
            return _episodeTile(shown[i - 1], shown, i - 1);
          },
        ),
      );
    }
    if (_searchError != null) return _searchErrorState();
    if (_searched) return _searchEmptyState();
    return _idleBody(hasSong);
  }

  Widget _idleBody(bool hasSong) {
    final featuredLoading = _featured == null &&
        _topics.isNotEmpty &&
        _topics.first.loading &&
        _discoverError == null;
    final allEmpty = !_discoverLoading &&
        _featured == null &&
        _discoverError == null &&
        _topics.every((t) => t.episodes.isEmpty && t.error == null);
    return RefreshIndicator(
      key: const ValueKey('podcast-idle'),
      onRefresh: _refreshIdle,
      backgroundColor: AppColors.glass,
      color: AppColors.ink,
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(
            parent: BouncingScrollPhysics()),
        padding: EdgeInsets.only(top: 4, bottom: hasSong ? 190 : 120),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (_discoverError != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
                child: _retryBanner(_discoverError!, _loadDiscover),
              ),
            if (featuredLoading) ...[
              _sectionHeader('Featured episode'),
              _featuredSkeleton(),
            ] else if (_featured != null) ...[
              _sectionHeader('Featured episode'),
              _featuredCard(_featured!),
            ],
            if (_recentEpisodes.isNotEmpty) ...[
              const SizedBox(height: 22),
              _sectionHeader('Recently played'),
              _episodeRail(_recentEpisodes),
            ],
            if (_recentCreators.isNotEmpty) ...[
              const SizedBox(height: 22),
              _sectionHeader('Your creators'),
              _creatorRow(_recentCreators),
            ],
            if (_discoverError == null)
              for (var i = 0; i < _topicTitles.length; i++) _topicSection(i),
            if (allEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
                child: Text(
                  'No episodes to discover right now. Pull to refresh or search above.',
                  style: TextStyle(color: AppColors.inkSoft, fontSize: 13),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _topicSection(int i) {
    final slice = _topics[i];
    if (slice.episodes.isEmpty && !slice.loading && slice.error == null) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(top: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionHeader(_topicTitles[i]),
          if (slice.episodes.isNotEmpty) ...[
            if (slice.error != null)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: _retryBanner(
                    slice.error!, () => _loadDiscover(keep: true)),
              ),
            _episodeRail(slice.episodes),
          ] else if (slice.loading)
            _railSkeleton()
          else if (slice.error != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: _retryBanner(
                  slice.error!, () => _loadDiscover(keep: true)),
            ),
        ],
      ),
    );
  }

  Widget _sectionHeader(String title) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
      child: Text(title,
          style: TextStyle(
              color: AppColors.ink,
              fontSize: 17,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.2)),
    );
  }

  Widget _retryBanner(String message, VoidCallback onRetry) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        children: [
          Expanded(
            child: Text(message,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: AppColors.danger, fontSize: 12)),
          ),
          TextButton(onPressed: onRetry, child: const Text('Retry')),
        ],
      ),
    );
  }

  Widget _playBadge(double size) {
    return IgnorePointer(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: AppColors.action,
          shape: BoxShape.circle,
          boxShadow: [
            BoxShadow(
              color: Colors.black
                  .withValues(alpha: AppColors.isLight ? 0.18 : 0.35),
              blurRadius: 8,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Icon(Icons.play_arrow_rounded,
            color: AppColors.charcoal, size: size * 0.66),
      ),
    );
  }

  /// Natural-aspect artwork: 16:9 frame, contained (never cropped) over the
  /// recessed fill so wide video thumbs and square show art both show whole.
  Widget _episodeArt(
    String url, {
    double? width,
    double? height,
    double radius = 14,
    double? badge,
  }) {
    final art = (width != null && height != null)
        ? Artwork(url,
            width: width, height: height, radius: radius, fit: BoxFit.contain)
        : AspectRatio(
            aspectRatio: 16 / 9,
            child: LayoutBuilder(
              builder: (_, c) => Artwork(url,
                  width: c.maxWidth,
                  height: c.maxHeight,
                  radius: 0,
                  fit: BoxFit.contain),
            ),
          );
    if (badge == null) return art;
    return Stack(
      children: [
        art,
        Positioned(right: 8, bottom: 8, child: _playBadge(badge)),
      ],
    );
  }

  List<Song> _featuredQueue(Song featured) {
    final first = _topics.isEmpty ? const <Song>[] : _topics.first.episodes;
    return [
      featured,
      for (final s in first)
        if ((s.videoId ?? s.id) != (featured.videoId ?? featured.id)) s,
    ];
  }

  Widget _featuredCard(Song s) {
    final queue = _featuredQueue(s);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: MotionPress(
        child: SongLongPress(
          song: s,
          queue: queue,
          index: 0,
          queueOrigin: 'podcast',
          child: Semantics(
            button: true,
            label: 'Play ${s.title}',
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => _play(s, queue, 0),
              child: Container(
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  color: AppColors.card,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: AppColors.line),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _episodeArt(s.thumbnailUrl, radius: 0),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 12, 4, 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(_creatorOf(s),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  color: AppColors.inkSoft,
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600)),
                          const SizedBox(height: 5),
                          Text(s.title,
                              style: TextStyle(
                                  color: AppColors.ink,
                                  fontSize: 17,
                                  fontWeight: FontWeight.w700,
                                  height: 1.25)),
                          const SizedBox(height: 6),
                          Row(
                            children: [
                              Icon(Icons.schedule,
                                  size: 14, color: AppColors.mute),
                              const SizedBox(width: 4),
                              Text(formatClock(s.duration),
                                  style: TextStyle(
                                      color: AppColors.mute,
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w600)),
                              const Spacer(),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 12, vertical: 7),
                                decoration: BoxDecoration(
                                  color: AppColors.action,
                                  borderRadius: BorderRadius.circular(20),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.play_arrow_rounded,
                                        size: 18, color: AppColors.charcoal),
                                    const SizedBox(width: 3),
                                    Text('Play',
                                        style: TextStyle(
                                            color: AppColors.charcoal,
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w700)),
                                  ],
                                ),
                              ),
                              SongMenuButton(
                                song: s,
                                queue: queue,
                                index: 0,
                                queueOrigin: 'podcast',
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _episodeRail(List<Song> songs) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 20),
      physics: const BouncingScrollPhysics(),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < songs.length; i++)
            Padding(
              padding: const EdgeInsets.only(right: 14),
              child: _episodeCard(songs[i], songs, i),
            ),
        ],
      ),
    );
  }

  Widget _episodeCard(Song s, List<Song> queue, int index) {
    const cardWidth = 224.0;
    const artHeight = cardWidth * 9 / 16;
    return SizedBox(
      width: cardWidth,
      child: MotionPress(
        child: SongLongPress(
          song: s,
          queue: queue,
          index: index,
          queueOrigin: 'podcast',
          child: Semantics(
            button: true,
            label: 'Play ${s.title}',
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => _play(s, queue, index),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Stack(
                    children: [
                      _episodeArt(s.thumbnailUrl,
                          width: cardWidth,
                          height: artHeight,
                          radius: 14,
                          badge: 34),
                      Positioned(
                        top: 2,
                        right: 2,
                        child: SongMenuButton(
                          compact: true,
                          song: s,
                          queue: queue,
                          index: index,
                          queueOrigin: 'podcast',
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(s.title,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          color: AppColors.ink,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          height: 1.25)),
                  const SizedBox(height: 5),
                  Text(_creatorOf(s),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          color: AppColors.inkSoft,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w500)),
                  const SizedBox(height: 3),
                  Row(
                    children: [
                      Icon(Icons.schedule, size: 13, color: AppColors.mute),
                      const SizedBox(width: 4),
                      Text(formatClock(s.duration),
                          style: TextStyle(
                              color: AppColors.mute,
                              fontSize: 12,
                              fontWeight: FontWeight.w500)),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _creatorCard(String name) {
    return SizedBox(
      width: 168,
      child: MotionPress(
        child: Semantics(
          button: true,
          label: 'Open $name',
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _openCreator(name),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
              decoration: BoxDecoration(
                color: AppColors.card,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: AppColors.line),
              ),
              child: Row(
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: AppColors.ink.withValues(alpha: 0.08),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(Icons.podcasts,
                        size: 17, color: AppColors.inkSoft),
                  ),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Text(name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            color: AppColors.ink,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            height: 1.2)),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _creatorRow(List<String> names, {double horizontal = 20}) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: EdgeInsets.symmetric(horizontal: horizontal),
      physics: const BouncingScrollPhysics(),
      child: Row(
        children: [
          for (final name in names)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: _creatorCard(name),
            ),
        ],
      ),
    );
  }

  Widget _resultsHeader(List<Song> shown) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 4, 0, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_searchError != null) _retryBanner(_searchError!, _refreshSearch),
          if (_creators.isNotEmpty) ...[
            Text('Creators',
                style: TextStyle(
                    color: AppColors.inkSoft,
                    fontSize: 12,
                    fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            _creatorRow(_creators, horizontal: 0),
            const SizedBox(height: 12),
          ],
          Row(
            children: [
              Expanded(
                child: Text(
                  '${shown.length} episode${shown.length == 1 ? '' : 's'}',
                  style: TextStyle(
                      color: AppColors.inkSoft,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600),
                ),
              ),
              PopupMenuButton<_PodcastSort>(
                tooltip: 'Sort episodes',
                initialValue: _sort,
                onSelected: (v) => setState(() => _sort = v),
                borderRadius: BorderRadius.circular(20),
                clipBehavior: Clip.antiAlias,
                itemBuilder: (_) => [
                  for (final option in _PodcastSort.values)
                    PopupMenuItem(
                      value: option,
                      child: Row(
                        children: [
                          if (_sort == option)
                            Icon(Icons.check, size: 16, color: AppColors.ink)
                          else
                            const SizedBox(width: 16),
                          const SizedBox(width: 8),
                          Text(_sortLabel(option)),
                        ],
                      ),
                    ),
                ],
                child: SizedBox(
                  height: 44,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.sort, size: 16, color: AppColors.inkSoft),
                        const SizedBox(width: 4),
                        Text(_sortLabel(_sort),
                            style: TextStyle(
                                color: AppColors.inkSoft, fontSize: 12.5)),
                        Icon(Icons.arrow_drop_down,
                            size: 18, color: AppColors.inkSoft),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _episodeTile(Song s, List<Song> queue, int index) {
    const artWidth = 132.0;
    const artHeight = artWidth * 9 / 16;
    return MotionPress(
      child: SongLongPress(
        song: s,
        queue: queue,
        index: index,
        queueOrigin: 'podcast',
        child: Semantics(
          button: true,
          label: 'Play ${s.title}',
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _play(s, queue, index),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _episodeArt(s.thumbnailUrl,
                      width: artWidth,
                      height: artHeight,
                      radius: 12,
                      badge: 26),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(s.title,
                            style: TextStyle(
                                color: AppColors.ink,
                                fontSize: 14.5,
                                fontWeight: FontWeight.w600,
                                height: 1.28)),
                        const SizedBox(height: 5),
                        Text(_creatorOf(s),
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
                            Text(formatClock(s.duration),
                                style: TextStyle(
                                    color: AppColors.mute,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600)),
                          ],
                        ),
                      ],
                    ),
                  ),
                  SongMenuButton(
                    song: s,
                    queue: queue,
                    index: index,
                    queueOrigin: 'podcast',
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _featuredSkeleton() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Container(
        decoration: BoxDecoration(
          color: AppColors.card,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: AppColors.line),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AspectRatio(
              aspectRatio: 16 / 9,
              child: ColoredBox(color: AppColors.mist),
            ),
            Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _bar(110, 11),
                  const SizedBox(height: 9),
                  _bar(double.infinity, 15),
                  const SizedBox(height: 6),
                  _bar(200, 15),
                  const SizedBox(height: 12),
                  _bar(64, 11),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _railSkeleton() {
    return const SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: EdgeInsets.symmetric(horizontal: 20),
      physics: NeverScrollableScrollPhysics(),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _EpisodeSkeletonCard(),
          _EpisodeSkeletonCard(),
        ],
      ),
    );
  }

  Widget _searchErrorState() {
    return Center(
      key: const ValueKey('podcast-search-error'),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(32, 24, 32, 120),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.cloud_off, size: 44, color: AppColors.mute),
            const SizedBox(height: 12),
            Text('Search didn\'t work',
                style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: AppColors.ink)),
            const SizedBox(height: 6),
            Text(_searchError ?? '',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, color: AppColors.inkSoft)),
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                OutlinedButton(
                  onPressed:
                      _lastQuery == null ? null : () => _search(_lastQuery!),
                  child: const Text('Retry'),
                ),
                TextButton(
                  onPressed: _clearSearch,
                  child: const Text('Clear search'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _searchEmptyState() {
    return Center(
      key: const ValueKey('podcast-search-empty'),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(32, 24, 32, 120),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.podcasts_outlined, size: 44, color: AppColors.mute),
            const SizedBox(height: 12),
            Text('No episodes found',
                style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: AppColors.ink)),
            const SizedBox(height: 6),
            Text(
                _language == MusicLanguage.all
                    ? 'Try a different search.'
                    : 'Try a different search or switch the language to All.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, color: AppColors.inkSoft)),
            const SizedBox(height: 12),
            TextButton.icon(
              onPressed: _clearSearch,
              icon: const Icon(Icons.clear, size: 18),
              label: const Text('Clear search'),
            ),
          ],
        ),
      ),
    );
  }
}

Widget _bar(double width, double height) => Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: AppColors.line,
        borderRadius: BorderRadius.circular(4),
      ),
    );

/// Matches the search result tile so swapping in placeholders never jumps.
class _EpisodeSkeletonTile extends StatelessWidget {
  const _EpisodeSkeletonTile();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 132,
            height: 132 * 9 / 16,
            decoration: BoxDecoration(
              color: AppColors.line,
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _bar(double.infinity, 12),
                const SizedBox(height: 7),
                _bar(150, 12),
                const SizedBox(height: 10),
                _bar(96, 10),
                const SizedBox(height: 6),
                _bar(48, 10),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _EpisodeSkeletonCard extends StatelessWidget {
  const _EpisodeSkeletonCard();

  @override
  Widget build(BuildContext context) {
    const width = 224.0;
    return Padding(
      padding: const EdgeInsets.only(right: 14),
      child: SizedBox(
        width: width,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: width,
              height: width * 9 / 16,
              decoration: BoxDecoration(
                color: AppColors.line,
                borderRadius: BorderRadius.circular(14),
              ),
            ),
            const SizedBox(height: 10),
            _bar(width, 12),
            const SizedBox(height: 6),
            _bar(width * 0.7, 12),
            const SizedBox(height: 10),
            _bar(width * 0.45, 10),
          ],
        ),
      ),
    );
  }
}
