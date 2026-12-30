import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:youtube_explode_dart/youtube_explode_dart.dart' hide Playlist;
import '../models/artist.dart';
import '../models/song.dart';
import '../models/playlist.dart';
import '../models/video_stats.dart';
import 'playlist_parser.dart';
import 'ytmusic_search.dart';

/// Metadata facade: search, related, playlists, trending.
/// NOTE: audio streams are NOT resolved here. All stream resolution,
/// ranking, downloading, and fallback live behind [MediaResolver]
/// implementations in lib/media/providers/.
/// If YouTube changes InnerTube tomorrow, only YouTubeProvider changes.
class YouTubeService {
  static const _timeout = Duration(seconds: 35);
  final YoutubeExplode _yt = YoutubeExplode();
  final PlaylistParser _parser = PlaylistParser();
  final YouTubeMusicSearch _ytm = YouTubeMusicSearch();

  /// Recent search results, so repeating a query costs no network. Ten
  /// minutes is long enough to skip a re-typed search and short enough that
  /// a fresh release shows up. Static: the service is instantiated per
  /// consumer, and every one of them wants the same answers.
  static final Map<String, _CachedSearch> _searchCache = {};
  static const _searchCacheTtl = Duration(minutes: 10);
  static const _searchCacheMax = 20;

  Future<List<Song>> search(String query, {int limit = 20}) =>
      _cachedSearch('s:$query:$limit', () async {
        // Preferred path: YouTube Music's "Songs" catalogue. It classifies
        // results, so it excludes the music videos / lyric uploads / covers
        // that plain youtube.com search mixes in. Falls back to legacy YouTube
        // search only when the query has no song entry (some regional/indie
        // tracks exist only as videos) or YTMusic is unreachable.
        try {
          final songs = await _ytm.searchSongs(query, limit: limit);
          if (songs.isNotEmpty) return songs;
        } catch (_) {
          // Fall through to the plain YouTube search below.
        }
        return _legacySearch(query, limit: limit);
      });

  /// Union of YouTube Music "Songs" and plain YouTube video results, for the
  /// explicit Search tab. Keeps user uploads (slowed/reverb, remix, lyric,
  /// covers) that catalogue-only [search] never returns. Callers still screen
  /// out trailers/movies/long-form via `SongFilter.applySearch`.
  ///
  /// One source failing must not blank the other: only when BOTH throw is the
  /// error surfaced.
  Future<List<Song>> searchAll(String query, {int limit = 25}) =>
      _cachedSearch('a:$query:$limit', () async {
        Object? firstError;
        var anySourceOk = false;
        final songs = <Song>[];
        final videos = <Song>[];

        Future<void> run(
            Future<List<Song>> Function() fetch, List<Song> sink) async {
          try {
            sink.addAll(await fetch());
            anySourceOk = true;
          } catch (e) {
            firstError ??= e;
          }
        }

        await Future.wait([
          run(() => _ytm.searchSongs(query, limit: limit), songs),
          run(() => _legacySearch(query, limit: limit), videos),
        ]);
        if (!anySourceOk) throw firstError ?? Exception('Search failed');
        return mergeResults(songs, videos, cap: limit * 2);
      });

  /// Podcast episodes for [query] (YouTube Music's episodes filter), tagged
  /// `isPodcast` with the show name as artist and lengths from the batch queue
  /// metadata. Full episodes are prioritized: short clips (<5 min) and obvious
  /// shorts/highlights are hidden, with extra result pages fetched as needed so
  /// [limit] full episodes are still returned. No legacy YouTube fallback: it
  /// has no podcast classification and would mix unrelated videos into the
  /// podcast lane.
  Future<List<Song>> searchPodcasts(String query, {int limit = 16}) =>
      _cachedSearch('p:$query:$limit',
          () => _ytm.searchPodcastEpisodes(query, limit: limit));

  /// Episodes for one podcast show/creator [name]. Resolves the show's
  /// `MPSP…` browseId and reads its episode list (durations included, short
  /// clips/highlights hidden, continuation pages followed until enough full
  /// episodes are collected), then falls back to a name-filtered episode search.
  Future<List<Song>> podcastCreatorEpisodes(String name) {
    final clean = name.trim();
    if (clean.isEmpty) return Future.value(const []);
    return _cachedSearch('pc:$clean', () async {
      try {
        final showId = await _ytm.resolvePodcastShowId(clean);
        if (showId != null) {
          final episodes = await _ytm.browsePodcastShow(showId);
          if (episodes.isNotEmpty) return episodes;
        }
      } catch (_) {
        // Show page failed; fall back to the name-filtered search below.
      }
      final found = await searchPodcasts(clean, limit: 30);
      return found
          .where((s) =>
              YouTubeMusicSearch.podcastCreatorMatches(s.artist, clean) ||
              YouTubeMusicSearch.podcastCreatorMatches(s.channel, clean))
          .toList();
    });
  }

  /// Runs a search through the recent-results cache.
  Future<List<Song>> _cachedSearch(
      String key, Future<List<Song>> Function() fetch) async {
    final hit = _searchCache[key];
    if (hit != null && DateTime.now().difference(hit.at) < _searchCacheTtl) {
      return List.of(hit.songs);
    }
    final songs = await fetch();
    if (_searchCache.length >= _searchCacheMax) {
      _searchCache.remove(_searchCache.keys.first);
    }
    _searchCache[key] = _CachedSearch(songs, DateTime.now());
    return songs;
  }

  /// Merges catalogue songs with video results, keeping first occurrence by
  /// video id and collapsing the same track (normalized title + artist, so
  /// "Artist" and "Artist - Topic" match). Distinct uploads such as
  /// "Song (Slowed + Reverb)" keep distinct keys. Pure; unit-tested.
  static List<Song> mergeResults(
    List<Song> catalogue,
    List<Song> videos, {
    int cap = 50,
  }) {
    final out = <Song>[];
    final seenVideo = <String>{};
    final seenTrack = <String>{};
    for (final s in [...catalogue, ...videos]) {
      final vid = s.videoId ?? s.id;
      if (!seenVideo.add(vid)) continue;
      final key = '${_searchKey(s.title)}|${_searchKey(s.artist)}';
      if (!seenTrack.add(key)) continue;
      out.add(s);
      if (out.length >= cap) break;
    }
    return out;
  }

  /// Lowercase, punctuation/space-stripped, with trailing channel noise
  /// ("- Topic", "VEVO", "Official") removed so a catalogue entry and its
  /// upload collapse to one key.
  static String _searchKey(String value) {
    // Unicode letters and digits: an ASCII-only strip erased every Japanese,
    // Cyrillic, Devanagari or Arabic title into "" (one key for all of them,
    // so the merge kept a single result).
    final v = value
        .toLowerCase()
        .replaceAll(RegExp(r'[^\p{L}\p{N}]', unicode: true), '');
    return v.replaceAll(RegExp(r'(topic|vevo|official)$'), '');
  }

  /// Artist page for a plain artist *name* ([Song.artist] is only a string).
  /// Resolves the YouTube Music channel and reads songs + albums/singles.
  /// When the artist cannot be resolved (unknown, offline, composite name),
  /// falls back to a plain song search so the screen still has content.
  Future<ArtistPage> artistByName(String name,
      {String? fallbackThumbnail}) async {
    final clean = name.trim();
    try {
      final id = await _ytm.resolveArtistId(clean);
      if (id != null) {
        final page = await _ytm.browseArtist(id);
        if (!page.isEmpty) {
          var songs = page.songs;
          final moreId = page.songsBrowseId;
          if (moreId != null) {
            try {
              final all = await _ytm.browseAlbum(moreId);
              if (all.length > songs.length) songs = all;
            } catch (_) {
              // Keep the preview songs when the full list cannot be read.
            }
          }
          return ArtistPage(
            name: page.name.isEmpty ? clean : page.name,
            imageUrl: page.imageUrl ?? fallbackThumbnail,
            songs: songs,
            albums: page.albums,
          );
        }
      }
    } catch (_) {
      // Fall through to the plain song search below.
    }
    final songs = await search(clean, limit: 25);
    return ArtistPage(name: clean, imageUrl: fallbackThumbnail, songs: songs);
  }

  /// Track list for one album/single browseId returned by [artistByName].
  Future<List<Song>> albumSongs(String browseId) => _ytm.browseAlbum(browseId);

  /// Plain youtube.com video search. Only the Video toggle's fallback uses
  /// this: YT Music's "Videos" filter omits some label uploads (Sony Music
  /// India's Kesariya, for one), while plain search ranks them first.
  Future<List<Song>> searchVideos(String query, {int limit = 10}) =>
      _legacySearch(query, limit: limit);

  Future<List<Song>> _legacySearch(String query, {int limit = 20}) async {
    // Uses searchContent (raw SearchResult union) instead of search():
    // search() eagerly maps every item to Video and throws the whole
    // batch away on one unparsable renderer (live/"Streamed" results).
    // Filtering to SearchVideo with per-item guards keeps one bad item
    // from failing the whole search.
    try {
      final content = await _yt.search
          .searchContent(query, filter: TypeFilters.video)
          .timeout(_timeout);
      final songs = <Song>[];
      for (final item in content) {
        if (songs.length >= limit) break;
        if (item is! SearchVideo) continue;
        try {
          songs.add(songFromSearchVideo(item));
        } catch (_) {
          continue;
        }
      }
      return songs;
    } catch (e) {
      throw Exception('Search failed: $e');
    }
  }

  /// Maps raw search results defensively. Static for unit tests.
  static Song songFromSearchVideo(SearchVideo v) {
    String thumb = 'https://i.ytimg.com/vi/${v.id.value}/hqdefault.jpg';
    try {
      if (v.thumbnails.isNotEmpty) {
        final best = v.thumbnails
            .reduce((a, b) => a.width * a.height >= b.width * b.height ? a : b);
        thumb = best.url.toString();
      }
    } catch (_) {}
    return Song(
      id: v.id.value,
      title: v.title,
      artist: v.author,
      thumbnailUrl: thumb,
      duration: parseDurationString(v.duration),
      videoId: v.id.value,
      channel: v.author,
    );
  }

  /// Parses "HH:MM:SS" / "MM:SS". Anything else (live, empty) → zero.
  /// Static for unit tests.
  static Duration parseDurationString(String text) {
    try {
      final parts = text.split(':').map((p) => int.parse(p.trim())).toList();
      if (parts.length == 3) {
        return Duration(hours: parts[0], minutes: parts[1], seconds: parts[2]);
      }
      if (parts.length == 2) {
        return Duration(minutes: parts[0], seconds: parts[1]);
      }
      if (parts.length == 1) return Duration(seconds: parts[0]);
    } catch (_) {}
    return Duration.zero;
  }

  /// Read-only engagement for one exact video. Returns null when the lookup
  /// fails (network, rate limit, gone) so callers can show "N/A" instead of
  /// inventing numbers. Dislikes are usually null (YouTube removed them) —
  /// see [VideoStats].
  ///
  /// One lookup per video: the full player is a fresh route on every open, so
  /// closing and reopening it (or tapping the mini bar twice quickly) used to
  /// fetch and parse the same watch page again each time — work that lands
  /// right in the middle of the open flight. A read that is still running is
  /// shared, and a failure is dropped so the next open retries.
  Future<VideoStats?> getVideoStats(String videoId) {
    if (videoId.isEmpty) return Future.value(null);
    final pending = _statsCache[videoId];
    if (pending != null) return pending;
    if (_statsCache.length >= _statsCacheMax) {
      _statsCache.remove(_statsCache.keys.first);
    }
    final read = _readVideoStats(videoId).then((stats) {
      if (stats == null) _statsCache.remove(videoId);
      return stats;
    });
    _statsCache[videoId] = read;
    return read;
  }

  static final Map<String, Future<VideoStats?>> _statsCache = {};
  static const _statsCacheMax = 24;

  /// Test seam: the network lookup, so the cache can be checked offline.
  @visibleForTesting
  static Future<VideoStats?> Function(String videoId)? debugFetchStats;

  Future<VideoStats?> _readVideoStats(String videoId) async {
    final fetch = debugFetchStats;
    if (fetch != null) return fetch(videoId);
    try {
      final video = await _yt.videos.get(VideoId(videoId)).timeout(_timeout);
      final engagement = video.engagement;
      return VideoStats(
        likes: engagement.likeCount,
        dislikes: engagement.dislikeCount,
      );
    } catch (_) {
      return null;
    }
  }

  /// YouTube Music's own "Up next" for [videoId] (its radio), order intact.
  /// This is the primary autoplay candidate source: YouTube's editorial
  /// similarity beats plain YouTube "related" videos for music.
  Future<List<Song>> getRadioSongs(String videoId, {int limit = 30}) async {
    try {
      return await _ytm.radio(videoId, limit: limit).timeout(_timeout);
    } catch (_) {
      return [];
    }
  }

  Future<Playlist> getPlaylist(String playlistId) async {
    // Metadata via library (still works), songs via custom parser because
    // YouTube replaced playlistVideoRenderer with lockupViewModel items.
    String name = 'Imported Playlist';
    String? description;
    try {
      final meta = await _yt.playlists.get(playlistId).timeout(_timeout);
      name = meta.title;
      description = meta.description;
    } catch (_) {
      // Keep defaults, songs matter most.
    }

    List<Song> songs = [];
    try {
      songs = await _parser.fetchVideos(playlistId);
    } catch (e) {
      throw Exception('Failed to read playlist songs: $e');
    }
    // Playlists keep every song the user imported. The global language and
    // duration rules govern discovery (search, trending, recommendations),
    // not an explicit import — filtering here would drop songs from the
    // playlist.

    if (songs.isEmpty) {
      throw Exception('No playable songs found in this playlist');
    }

    return Playlist(
      id: playlistId,
      name: name,
      description: description,
      thumbnailUrl: songs.first.thumbnailUrl,
      songs: songs,
      createdAt: DateTime.now(),
      source: 'youtube',
    );
  }

  void dispose() {
    _ytm.dispose();
    _yt.close();
  }
}

/// One cached search result set.
class _CachedSearch {
  final List<Song> songs;
  final DateTime at;
  _CachedSearch(this.songs, this.at);
}
