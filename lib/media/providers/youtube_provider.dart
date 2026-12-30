import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart' show debugPrint, visibleForTesting;
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart';
import '../../models/song.dart';
import '../media_source.dart';
import '../media_resolver.dart';
import '../resolve_failure.dart';

/// A playable video URL plus whether it is the same media as the playing
/// audio. `matchAudioPosition` is true only for the song's own video; a found
/// music video is a different edit, but the player still opens both at the
/// song's position so the switch cannot look like it lost the timeline.
typedef VideoSource = ({String url, bool matchAudioPosition});

/// Outcome of a video lookup. A null [source] means "nothing playable" for
/// two very different reasons, and only [failed] tells them apart: a proven
/// miss may disable Video, a failed lookup must leave it unknown (it used to
/// dim Video for the rest of the run after one stalled lookup).
class VideoLookup {
  const VideoLookup.found(this.source) : failed = false;
  const VideoLookup.none() : source = null, failed = false;
  const VideoLookup.failed() : source = null, failed = true;

  final VideoSource? source;

  /// True when the lookup could not answer (transport, timeout, budget
  /// exhausted). Never cache this answer and never dim Video on it.
  final bool failed;
}

/// Internal: every attempt failed or ran out of budget, so the lookup never
/// got a definitive answer. Never escapes [YouTubeProvider.videoLookup].
class _VideoLookupFailed implements Exception {
  const _VideoLookupFailed();
}

/// Sole owner of `youtube_explode_dart` (3.1.0, pinned) and of all
/// googlevideo range semantics. If YouTube changes InnerTube tomorrow,
/// only this file changes.
///
/// Client: VISIONOS (vendored below). Android/ANDROID clients trigger the
/// "downloaded this stream too many times" throttle that 403s googlevideo
/// after a few ranged requests — the exact failure on throttled networks.
/// VisionOS is a non-Android Apple client, no POT requirement, not subject
/// to that throttle. Same idea as the Harmony-Music fork of the library.
/// ANDROID_VR runs only if VISIONOS stalls or is gated, each under its own
/// short budget. Both carry a per-run `visitorData` token: without it,
/// bot-gated IPs (UK/EU) refuse every client with LOGIN_REQUIRED.
///
/// Ranking (deterministic, documented):
///  1. Compatible container/codec first: MP4/AAC (`mp4a`) beats Opus/WebM.
///     Reason: ExoPlayer handles both, but AAC-in-MP4 survives more
///     network stacks, proxies and download-then-play paths.
///  2. Within one codec family: highest bitrate first. (The library's
///     `sortByBitrate()` already returns highest-first despite its doc
///     comment; we keep that order, we do NOT pick `.last`.)
///  3. Streams with known non-zero content length beat unknown ones.
///  4. Absolute quality last: a reliable 48kbps AAC wins over an
///     unreliable 160kbps opus. Reliability is established by [validate].
class YouTubeProvider extends MediaResolver {
  /// Per-client and total budgets for one manifest resolve. One stalled
  /// client must not eat the whole budget: the old single 30s wrapper died
  /// on the first (watch-page) request in the UK.
  static const _perClientManifestBudget = Duration(seconds: 10);
  static const _manifestBudget = Duration(seconds: 25);

  /// Download chunk size. 1MB BY MEASUREMENT (live probe 2026-09):
  /// throttled ANDROID URLs 403 open-ended and 10MB ranges, 206 ≤1MB.
  /// Static + tested so nobody "upgrades" it back to library-style 10MB.
  static const downloadChunkBytes = 1024 * 1024;

  // Fresh connection per request: a middlebox/ISP that closes idle
  // keep-alive sockets made dart:io reuse a dead connection, which surfaced
  // as `Connection closed while receiving data` and then poisoned every
  // subsequent request — the whole queue failed to resolve (`resolve failed
  // ... attempts=2`, preloads `unresolvable`). Disabling keep-alive costs a
  // handshake per request but removes the dead-socket reuse entirely.
  final YoutubeExplode _yt =
      YoutubeExplode(httpClient: YoutubeHttpClient(_FreshConnectionClient()));
  final http.Client _http;

  /// Optional staleness check callback. If provided, called during long
  /// operations (resolve/download) to check if the load has been superseded.
  /// Defaults to always returning false (never stale). Mutable so the owner
  /// can point it at the live playback generation — a hard-wired
  /// `() => false` made the abort hook dead code.
  bool Function()? stale;

  /// One wall-clock budget for the own video, the finder, and the found
  /// video's stream. Callers keep a safety net a few seconds longer, so a
  /// slow lookup cannot outlive the tap that started it. The old 20s caller
  /// vs 25s+15s provider race made the first tap fail and the second tap
  /// return the fallback the orphaned resolve had cached.
  final Duration videoBudget;

  static const videoSourceBudget = Duration(seconds: 15);

  YouTubeProvider({
    this.stale,
    http.Client? httpClient,
    Duration? videoBudget,
  })  : _http = httpClient ?? _FreshConnectionClient(),
        videoBudget = videoBudget ?? videoSourceBudget;

  /// Manifest cache: one InnerTube player call serves resolve, retries,
  /// downloads, and replays of the same video. Without it every retry
  /// re-hits the API and a 429 spiral takes playback down entirely.
  final Map<String, _CachedManifest> _manifests = {};
  static const _manifestTtl = Duration(minutes: 20);

  /// Resolved video sources by videoId, same TTL as the manifests: opening
  /// the video twice in one session must not cost a second player call.
  /// Keyed by the *song's* video id, so a found music video answers the next
  /// open of the same song.
  final Map<String, _CachedVideo> _videoCache = {};

  /// Converts an exception to a [FailureScope].
  /// Network/DNS/timeout errors -> provider scope (affects all songs).
  /// Other errors -> song scope (isolated to this video).
  FailureScope _scopeFor(Object e) {
    final t = e.toString().toLowerCase();
    if (t.contains('socket') ||
        t.contains('dns') ||
        t.contains('host lookup') ||
        t.contains('unreachable') ||
        t.contains('connection') ||
        t.contains('timeout') ||
        t.contains('429') ||
        t.contains('rate limit') ||
        t.contains('503') ||
        t.contains('502') ||
        t.contains('504')) {
      return FailureScope.provider;
    }
    return FailureScope.song;
  }

  /// Ranks audio streams by quality: codec compatibility > bitrate > reliability.
  /// Prefers MP4/AAC (mp4a) over Opus/WebM for ExoPlayer compatibility.
  /// Falls back to unsorted audioOnly if sorting fails.
  static List<AudioOnlyStreamInfo> rankAudio(StreamManifest manifest) {
    final audio = manifest.audioOnly;
    if (audio.isEmpty) return [];
    try {
      // Sort: MP4/AAC first (mp4a), then by bitrate descending, then known content-length.
      audio.sort((a, b) {
        final aCodec = a.codec.toString().toLowerCase();
        final bCodec = b.codec.toString().toLowerCase();
        final aIsAac =
            aCodec.contains('mp4a') || a.container.name.toLowerCase() == 'mp4';
        final bIsAac =
            bCodec.contains('mp4a') || b.container.name.toLowerCase() == 'mp4';
        if (aIsAac != bIsAac) return aIsAac ? -1 : 1;
        final aBr = a.bitrate.bitsPerSecond;
        final bBr = b.bitrate.bitsPerSecond;
        if (aBr != bBr) return bBr.compareTo(aBr);
        final aLen = a.size.totalBytes;
        final bLen = b.size.totalBytes;
        if (aLen > 0 && bLen > 0) return bLen.compareTo(aLen);
        if (aLen > 0) return -1;
        if (bLen > 0) return 1;
        return 0;
      });
    } catch (_) {
      // Sort failed, use original order
    }
    return audio;
  }

  /// One retry for a stalled client chain; rate limits keep the backoff
  /// ladder. The wrapped chain error hides the exception type, so match text.
  @visibleForTesting
  static bool shouldRetryManifest(Object e, int attempt) {
    if (isRateLimited(e)) return true;
    return attempt == 0 && e.toString().toLowerCase().contains('timeout');
  }

  Future<StreamManifest> _fetchManifest(String videoId) async {
    final hit = _manifests[videoId];
    if (hit != null && DateTime.now().difference(hit.at) < _manifestTtl) {
      return hit.manifest;
    }
    // Rate limits are worth waiting out (short backoff); a stall gets one
    // retry; anything else fails fast so one bad video never stalls playback
    // for seconds.
    const waits = [Duration.zero, Duration(seconds: 2), Duration(seconds: 5)];
    Object? last;
    for (var attempt = 0; attempt < waits.length; attempt++) {
      if (attempt > 0) await Future.delayed(waits[attempt]);
      try {
        final m = await _fetchUncachedManifest(videoId);
        _manifests[videoId] = _CachedManifest(m, DateTime.now());
        if (_manifests.length > 60) {
          _manifests.remove(_manifests.keys.first);
        }
        return m;
      } catch (e) {
        last = e;
        if (!shouldRetryManifest(e, attempt)) rethrow;
      }
    }
    throw last!;
  }

  /// Tries each client in order under a per-client and a total budget.
  /// Throws with the client chain + elapsed time so a regional report names
  /// the failing path.
  Future<StreamManifest> _fetchUncachedManifest(String videoId) async {
    final started = DateTime.now();
    final chain = _manifestClients.map(_clientName).join(' → ');
    // Cheap on the happy path (one call per app run) and decisive on
    // bot-gated IPs: without it every client answers LOGIN_REQUIRED.
    final visitorData = await _visitorDataOrNull();
    try {
      return await attemptWithBudget(
        clients: _manifestClients
            .map((c) => withVisitorData(c, visitorData))
            .toList(),
        total: _manifestBudget,
        perClient: _perClientManifestBudget,
        attempt: (client, budget) async {
          final m = await _yt.videos.streamsClient
              .getManifest(
                VideoId(videoId),
                ytClients: [client],
                requireWatchPage: false,
              )
              .timeout(budget);
          if (m.audioOnly.isEmpty) {
            throw StateError('no audio streams from ${_clientName(client)}');
          }
          return m;
        },
      );
    } catch (e) {
      final text = e.toString().toLowerCase();
      if (text.contains('bot') || text.contains('sign in')) {
        _visitorData = null;
      }
      throw Exception(
        'no client resolved after '
        '${DateTime.now().difference(started).inMilliseconds}ms '
        '($chain); last: $e',
      );
    }
  }

  static String _clientName(YoutubeApiClient client) =>
      '${client.payload['context']?['client']?['clientName'] ?? '?'}';

  /// Per-client budget inside a shared total: one stalled client cannot eat
  /// the whole resolve. Public for the unit test only.
  @visibleForTesting
  static Future<T> attemptWithBudget<T>({
    required List<YoutubeApiClient> clients,
    required Duration total,
    required Duration perClient,
    required Future<T> Function(YoutubeApiClient client, Duration budget)
        attempt,
  }) async {
    final deadline = DateTime.now().add(total);
    Object? last;
    for (final client in clients) {
      final remaining = deadline.difference(DateTime.now());
      if (remaining <= Duration.zero) break;
      final budget = remaining < perClient ? remaining : perClient;
      try {
        return await attempt(client, budget);
      } catch (e) {
        last = e;
      }
    }
    throw last ?? StateError('manifest budget exhausted');
  }

  /// VisionOS YouTube client (from the Harmony-Music fork of
  /// youtube_explode_dart). Non-Android Apple client: no androidSdkVersion,
  /// no POT requirement, and crucially NOT subject to the Android "you
  /// downloaded this stream too many times" throttle that 403s ANDROID
  /// URLs after a few ranged requests. Publicly constructible in the pinned
  /// 3.1.0 library, so we vendor the payload instead of depending on a fork.
  static const _visionosClient = YoutubeApiClient({
    'context': {
      'client': {
        'clientName': 'VISIONOS',
        'clientVersion': '1.02',
        'deviceMake': 'Apple',
        'deviceModel': 'RealityDevice17,1',
        'userAgent':
            'Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15',
        'osName': 'visionOS',
        'osVersion': '26.5.23O471',
        'hl': 'en',
        'timeZone': 'UTC',
        'utcOffsetMinutes': 0,
      },
    },
  }, 'https://www.youtube.com/youtubei/v1/player?prettyPrint=false');

  /// Fallback, used only when VISIONOS stalls or is gated. Measured in the
  /// UK without `visitorData`: VISIONOS and ANDROID_VR answer
  /// "Sign in to confirm you're not a bot" (LOGIN_REQUIRED). With the token
  /// both return direct URLs. IOS was dropped: even when OK it returns no
  /// usable URL (ciphered, and there is no JS solver here).
  static const _androidVrClient = YoutubeApiClient({
    'context': {
      'client': {
        'clientName': 'ANDROID_VR',
        'clientVersion': '1.65.10',
        'deviceMake': 'Oculus',
        'deviceModel': 'Quest 3',
        'androidSdkVersion': 32,
        'userAgent':
            'com.google.android.apps.youtube.vr.oculus/1.65.10 (Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip',
        'osName': 'Android',
        'osVersion': '12L',
        'hl': 'en',
        'timeZone': 'UTC',
        'utcOffsetMinutes': 0,
      },
    },
  }, 'https://www.youtube.com/youtubei/v1/player?prettyPrint=false');

  /// Tried in order, one `getManifest` call each: passing them as a list
  /// would merge streams from clients whose media later 403s.
  static const _manifestClients = <YoutubeApiClient>[
    _visionosClient,
    _androidVrClient,
  ];

  /// Anonymous player calls from some IPs (UK/EU measured) are refused with
  /// LOGIN_REQUIRED / "Sign in to confirm you're not a bot". Supplying a
  /// visitorData token (as yt-dlp/NewPipe do) makes the same client return
  /// normal streams. Fetched once per app run; a bot-gated failure drops the
  /// cache so the next resolve gets a fresh token.
  String? _visitorData;

  Future<String?> _visitorDataOrNull() async {
    final cached = _visitorData;
    if (cached != null) return cached;
    try {
      final resp = await _http
          .post(
            Uri.parse('https://www.youtube.com/youtubei/v1/visitor_id'
                '?prettyPrint=false'),
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode({
              'context': {
                'client': {
                  'clientName': 'WEB',
                  'clientVersion': '2.20250312.04.00',
                  'hl': 'en',
                  'timeZone': 'UTC',
                  'utcOffsetMinutes': 0,
                },
              },
            }),
          )
          .timeout(const Duration(seconds: 10));
      if (resp.statusCode != 200) return null;
      final vd = (jsonDecode(resp.body)['responseContext']
          as Map<String, dynamic>?)?['visitorData'] as String?;
      if (vd == null || vd.isEmpty) return null;
      return _visitorData = vd;
    } catch (_) {
      // No token is better than no resolve: clients still work on IPs that
      // are not bot-gated.
      return null;
    }
  }

  /// Copies [base] with [visitorData] added to `context.client`. The const
  /// payloads stay const; the token is per-run, so it cannot live in them.
  @visibleForTesting
  static YoutubeApiClient withVisitorData(
      YoutubeApiClient base, String? visitorData) {
    if (visitorData == null) return base;
    final payload = Map<String, dynamic>.from(base.payload);
    final context = Map<String, dynamic>.from(payload['context'] as Map);
    context['client'] = {
      ...(context['client'] as Map),
      'visitorData': visitorData,
    };
    payload['context'] = context;
    // The library only sends the header itself when a watch page was
    // fetched; we skip the watch page, so send it here like yt-dlp does.
    return YoutubeApiClient(payload, base.apiUrl, headers: {
      ...base.headers,
      'X-Goog-Visitor-Id': visitorData,
    });
  }

  @override
  MediaProvider get provider => MediaProvider.youTube;

  @override
  Duration get resolveBudget => const Duration(seconds: 60);

  static const String videoUserAgent =
      'Mozilla/5.0 (Linux; Android 11; Pixel 5) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36';

  /// Headers the player must send: the same UA the HEAD probe proved.
  static const Map<String, String> videoHeaders = {
    'User-Agent': videoUserAgent,
    'Referer': 'https://www.youtube.com/',
    'Origin': 'https://www.youtube.com',
  };

  /// The video for [song], a proven miss, or a failed lookup. Only a null
  /// [VideoLookup.source] with [VideoLookup.failed] false may disable Video;
  /// a failed lookup leaves the song undecided. Never throws.
  ///
  /// YT Music's Songs filter only lists auto-generated art tracks (channel
  /// "<Artist> - Topic"), whose HLS stream is the still album art. For those
  /// (or when the song's own player call fails) [findMusicVideo] is asked for
  /// the id of a real music video, which is different media and starts at 0.
  /// Without a finder the art track itself is returned — unchanged behaviour.
  ///
  /// [refresh] busts the cached result so a Retry can retry a URL that has
  /// gone stale in the player; the fresh answer is cached as usual.
  ///
  /// shortcut: the master is adaptive bitrate, not pinned 360p — the platform
  /// player picks the variant. Pin a rendition only if the cap ever matters.
  Future<VideoLookup> videoLookup(
    Song song, {
    Future<String?> Function(Song song)? findMusicVideo,
    bool refresh = false,
  }) async {
    final videoId = song.videoId ?? song.id;
    if (!refresh) {
      final hit = _videoCache[videoId];
      if (hit != null && DateTime.now().difference(hit.at) < _manifestTtl) {
        return VideoLookup.found(hit.source);
      }
    }
    final deadline = DateTime.now().add(videoBudget);
    ({String url, bool artTrack})? own;
    var failed = false;
    try {
      own = await _hlsMasterUrl(videoId, deadline: deadline);
    } on _VideoLookupFailed {
      // Unknown, not a proven miss. The finder may still name a video.
      failed = true;
    }
    // A flaky/absent own stream must not veto a findable music video.
    VideoSource? found;
    if ((own == null || own.artTrack) && findMusicVideo != null) {
      try {
        found = await _musicVideoSource(
            videoId, () => findMusicVideo(song),
            deadline: deadline);
      } on _VideoLookupFailed {
        // The finder answered, its stream did not: still unknown.
        failed = true;
      }
    }
    final pick = chooseVideoSource(
      own: own,
      found: found,
      hasFinder: findMusicVideo != null,
    );
    // Past the budget the answer belongs to a tap the user already left: it
    // must not be cached for the next tap, nor read as "no video".
    if (DateTime.now().isAfter(deadline)) return const VideoLookup.failed();
    if (pick == null) {
      return failed ? const VideoLookup.failed() : const VideoLookup.none();
    }
    return VideoLookup.found(
        pick.cache ? _cacheVideo(videoId, pick.source) : pick.source);
  }

  /// Picks what [videoLookup] returns: the song's own stream when it is a real
  /// video, else a found music video, else — only without a finder — the art
  /// track itself. The art-track fallback is not cached: a later open may find
  /// the real video. Pure for the test.
  @visibleForTesting
  static ({VideoSource source, bool cache})? chooseVideoSource({
    required ({String url, bool artTrack})? own,
    required VideoSource? found,
    required bool hasFinder,
  }) {
    if (own != null && !own.artTrack) {
      return (source: (url: own.url, matchAudioPosition: true), cache: true);
    }
    if (found != null) return (source: found, cache: true);
    if (own != null && !hasFinder) {
      return (source: (url: own.url, matchAudioPosition: true), cache: false);
    }
    return null;
  }

  /// HLS of the music video [find] names, or null when the finder answered
  /// "nothing". A finder that did not answer (timeout) or ran out of budget
  /// throws, so it is never recorded as "no video". The song's own id is
  /// rejected so a finder that echoes it cannot produce the art track again.
  Future<VideoSource?> _musicVideoSource(
    String ownId,
    Future<String?> Function() find, {
    required DateTime deadline,
  }) async {
    final left = deadline.difference(DateTime.now());
    if (left <= Duration.zero) throw const _VideoLookupFailed();
    final id = await find().timeout(
          left,
          onTimeout: () => throw const _VideoLookupFailed(),
        );
    if (id == null || id.isEmpty || id == ownId) return null;
    final master = await _hlsMasterUrl(id, deadline: deadline);
    if (master == null) return null;
    return (url: master.url, matchAudioPosition: false);
  }

  VideoSource _cacheVideo(String videoId, VideoSource source) {
    _videoCache[videoId] = _CachedVideo(source, DateTime.now());
    if (_videoCache.length > 20) {
      _videoCache.remove(_videoCache.keys.first);
    }
    return source;
  }

  /// Fetches the HLS master playlist at [masterUrl] and returns its playable
  /// HTTPS media playlist URL: the default EXT-X-MEDIA audio rendition,
  /// else the first audio rendition, else the highest-bandwidth audio-only
  /// variant. Null when none is found or the URL is not HTTPS.
  Future<String?> podcastHlsUrl(String masterUrl) async {
    final master = Uri.tryParse(masterUrl);
    if (master == null || master.scheme != 'https') {
      debugPrint('YouTubeProvider podcast master=invalid');
      return null;
    }
    if (stale?.call() ?? false) return null;
    try {
      final resp = await _http.get(
        master,
        headers: {...videoHeaders, 'Accept': '*/*'},
      ).timeout(const Duration(seconds: 10));
      if (resp.statusCode != 200) {
        debugPrint('YouTubeProvider podcast master=status${resp.statusCode}');
        return null;
      }
      final picked = pickPodcastHlsUrl(masterUrl, resp.body);
      if (picked == null) {
        debugPrint('YouTubeProvider podcast master=none');
      }
      return picked;
    } catch (e) {
      debugPrint('YouTubeProvider podcast master=error:${e.runtimeType}');
      return null;
    }
  }

  /// Pure master-playlist picker. Prefers a DEFAULT=YES audio rendition,
  /// else the first EXT-X-MEDIA audio URI, else the best audio-only
  /// EXT-X-STREAM-INF variant. Resolves relative URIs and rejects cleartext.
  @visibleForTesting
  static String? pickPodcastHlsUrl(String masterUrl, String body) {
    final base = Uri.tryParse(masterUrl);
    if (base == null || base.scheme != 'https') return null;
    String? defaultAudio;
    String? firstAudio;
    String? audioVariant;
    var bestBandwidth = -1;
    bool? pendingAudioOnly;
    var pendingBandwidth = 0;
    for (final raw in const LineSplitter().convert(body)) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      if (line.startsWith('#EXT-X-STREAM-INF:')) {
        final a = _hlsAttrs(line);
        final codecs = (a['CODECS'] ?? '').toLowerCase();
        final hasVideoCodec = RegExp(
          r'(^|,)\s*(avc1|avc3|hvc1|hev1|vp09?|av01)',
        ).hasMatch(codecs);
        pendingAudioOnly = !hasVideoCodec &&
            a['RESOLUTION'] == null &&
            a['AUDIO'] == null;
        pendingBandwidth = int.tryParse(a['BANDWIDTH'] ?? '') ?? 0;
        continue;
      }
      if (line.startsWith('#')) {
        pendingAudioOnly = null;
        if (!line.startsWith('#EXT-X-MEDIA:')) continue;
        final a = _hlsAttrs(line);
        if ((a['TYPE'] ?? '').toUpperCase() != 'AUDIO') continue;
        final uri = a['URI'];
        if (uri == null || uri.isEmpty) continue;
        if ((a['DEFAULT'] ?? '').toUpperCase() == 'YES') {
          defaultAudio ??= uri;
        } else {
          firstAudio ??= uri;
        }
        continue;
      }
      if (pendingAudioOnly == true &&
          (audioVariant == null || pendingBandwidth > bestBandwidth)) {
        audioVariant = line;
        bestBandwidth = pendingBandwidth;
      }
      pendingAudioOnly = null;
    }
    final pick = defaultAudio ?? firstAudio ?? audioVariant;
    if (pick == null) return null;
    final resolved = base.resolve(pick);
    if (resolved.scheme != 'https') return null;
    return resolved.toString();
  }

  static Map<String, String> _hlsAttrs(String line) {
    final out = <String, String>{};
    final colon = line.indexOf(':');
    if (colon < 0) return out;
    final s = line.substring(colon + 1);
    var i = 0;
    while (i < s.length) {
      while (i < s.length && (s[i] == ',' || s[i] == ' ')) {
        i++;
      }
      final keyStart = i;
      while (i < s.length && s[i] != '=' && s[i] != ',') {
        i++;
      }
      if (i >= s.length || s[i] != '=') {
        while (i < s.length && s[i] != ',') {
          i++;
        }
        continue;
      }
      final key = s.substring(keyStart, i).trim().toUpperCase();
      i++;
      String value;
      if (i < s.length && s[i] == '"') {
        i++;
        final valueStart = i;
        while (i < s.length && s[i] != '"') {
          i++;
        }
        value = s.substring(valueStart, i);
        if (i < s.length) i++;
      } else {
        final valueStart = i;
        while (i < s.length && s[i] != ',') {
          i++;
        }
        value = s.substring(valueStart, i).trim();
      }
      if (key.isNotEmpty) out[key] = value;
    }
    return out;
  }

  /// Two attempts under the caller's deadline. Null only for a proven answer
  /// (playable, no HLS master); when every attempt fails it throws, so the
  /// caller never records a failed lookup as "this song has no video".
  Future<({String url, bool artTrack})?> _hlsMasterUrl(
    String videoId, {
    required DateTime deadline,
  }) async {
    var sawFailure = false;
    for (var attempt = 0; attempt < 2; attempt++) {
      // A retry always starts from a fresh token: a bot-gated token makes
      // VISIONOS answer LOGIN_REQUIRED instead of an HLS master.
      if (attempt > 0) _visitorData = null;
      final remaining = deadline.difference(DateTime.now());
      if (remaining <= Duration.zero) {
        sawFailure = true;
        break;
      }
      // Share what is left between the attempts still to run, so a stalled
      // first attempt cannot leave the retry with zero seconds.
      final budget = remaining ~/ (2 - attempt);
      try {
        // Null means a playable video with no HLS master: a retry cannot
        // conjure one, so this attempt ends the lookup.
        return await _masterOnce(videoId).timeout(budget);
      } catch (_) {
        // Transport/status failure or the budget ran out: next attempt.
        sawFailure = true;
      }
    }
    if (sawFailure) throw const _VideoLookupFailed();
    return null;
  }

  /// One VISIONOS player call. Returns null only for a playable video with
  /// no HLS master (permanent); every retryable failure throws.
  Future<({String url, bool artTrack})?> _masterOnce(String videoId) async {
    final client =
        withVisitorData(_visionosClient, await _visitorDataOrNull());
    final resp = await _http.post(
      Uri.parse(client.apiUrl),
      headers: {...client.headers, 'Content-Type': 'application/json'},
      body: jsonEncode({...client.payload, 'videoId': videoId}),
    );
    if (resp.statusCode != 200) {
      throw StateError('player HTTP ${resp.statusCode}');
    }
    final json = jsonDecode(resp.body) as Map<String, dynamic>;
    if ((json['playabilityStatus'] as Map?)?['status'] != 'OK') {
      throw StateError('player not OK');
    }
    final master = hlsMasterFromPlayerJson(json);
    // Playable but no HLS master is permanent: a retry cannot conjure it.
    if (master == null) return null;
    // No HEAD probe here: on this path a 10s probe can outlive the UI's
    // patience and reject a master ExoPlayer would play.
    return (url: master, artTrack: isArtTrackPlayerJson(json));
  }

  /// True when a player response is an auto-generated art track: a still
  /// album image on a "<Artist> - Topic" channel.
  ///
  /// Verified live (2026-10) with the VISIONOS client used here: every
  /// MUSIC_VIDEO_TYPE_ATV row answered `videoDetails.author` = "<Artist> -
  /// Topic", while real music videos named their channel ("Ed Sheeran",
  /// "TheWeekndVEVO"). VISIONOS responses carry neither `microformat` nor
  /// `musicVideoType`, so `author` is the only field that can decide.
  @visibleForTesting
  static bool isArtTrackPlayerJson(Map<String, dynamic> json) {
    final details = json['videoDetails'];
    final author = details is Map ? details['author'] : null;
    if (author is! String) return false;
    return author.trim().toLowerCase().endsWith(' - topic');
  }

  /// `hlsManifestUrl` of a player response, or null when the video is not
  /// playable or the response has no HLS master. Pure for the test.
  @visibleForTesting
  static String? hlsMasterFromPlayerJson(Map<String, dynamic> json) {
    if ((json['playabilityStatus'] as Map?)?['status'] != 'OK') return null;
    final master = (json['streamingData'] as Map?)?['hlsManifestUrl'];
    if (master is! String || master.isEmpty) return null;
    return master;
  }

  @override
  Future<MediaSource> resolve(Song song) async {
    final videoId = song.videoId ?? song.id;
    StreamManifest manifest;
    try {
      manifest = await _fetchManifest(videoId);
    } catch (e) {
      throw ResolveFailure(
        provider: provider,
        stage: ResolveStage.resolution,
        scope: _scopeFor(e),
        detail: 'manifest failed for $videoId: $e',
        retryable: true,
      );
    }
    final ranked = rankAudio(manifest);
    if (ranked.isEmpty) {
      throw ResolveFailure(
        provider: provider,
        stage: ResolveStage.resolution,
        scope: FailureScope.song,
        detail: 'no audio streams for $videoId',
        retryable: true,
      );
    }
    // Probe top candidates: one expired/throttled URL must not burn the
    // whole provider. First passing HEAD wins; per-URL misses are
    // url-scoped and recorded in the detail line.
    final misses = <String>[];
    var sawNetworkError = false;
    var allExpired = true;
    for (final info in ranked.take(3)) {
      // A superseded load must not keep probing URLs or fetch a fresh
      // manifest for a track nobody is waiting on.
      if (stale?.call() ?? false) {
        throw ResolveFailure(
          provider: provider,
          stage: ResolveStage.resolution,
          detail: 'resolve superseded for $videoId',
          retryable: false,
        );
      }
      final src = _toSource(info, videoId);
      try {
        await _head(src.url);
        return src;
      } on ResolveFailure catch (e) {
        if (e.scope == FailureScope.provider) sawNetworkError = true;
        if (e.scope != FailureScope.url) allExpired = false;
        misses.add('${info.tag}: ${e.detail}');
      }
    }
    // All HEAD probes got403/400: the cached manifest URLs are expired.
    // Clear the cache so the next resolve fetches fresh URLs.
    if (allExpired && misses.isNotEmpty) {
      _manifests.remove(videoId);
    }
    if (sawNetworkError) {
      throw ResolveFailure(
        provider: provider,
        stage: ResolveStage.resolution,
        scope: FailureScope.provider,
        detail: 'all candidates failed: ${misses.join('; ')}',
        retryable: true,
      );
    }
    throw ResolveFailure(
      provider: provider,
      stage: ResolveStage.resolution,
      scope: FailureScope.song,
      detail: 'all candidates rejected: ${misses.join('; ')}',
      retryable: false,
    );
  }

  @override
  Future<MediaSource> validate(MediaSource source) async {
    // resolve() already probed this exact URL seconds earlier. Re-probing
    // wastes time and can 403 a working URL. Trust the resolve probe unless
    // it's stale (>30s). Some URLs expire quickly; a fresh HEAD is cheap.
    if (DateTime.now().difference(source.resolvedAt) <
        const Duration(seconds: 30)) {
      return source;
    }
    try {
      await _head(source.url);
      return MediaSource(
        provider: source.provider,
        url: source.url,
        mimeType: source.mimeType,
        codec: source.codec,
        container: source.container,
        bitrate: source.bitrate,
        contentLength: source.contentLength,
        expiresAt: source.expiresAt,
        mediaId: source.mediaId,
        resolvedAt: DateTime.now(),
      );
    } on ResolveFailure catch (e) {
      throw ResolveFailure(
        provider: provider,
        stage: ResolveStage.validation,
        scope: _scopeFor(e),
        detail: 'validation failed for ${source.url}: ${e.detail}',
        retryable: true,
      );
    }
  }

  MediaSource _toSource(AudioOnlyStreamInfo info, String videoId) {
    final container = info.container.name.toLowerCase();
    final codec = info.codec.toString().toLowerCase();
    final bitrate = info.bitrate.bitsPerSecond;
    final clen = info.size.totalBytes;
    // Extract expiration from URL query parameters (googlevideo URLs have 'expire' param)
    DateTime? expiresAt;
    final expireParam = info.url.queryParameters['expire'];
    if (expireParam != null) {
      final secs = int.tryParse(expireParam);
      if (secs != null) {
        expiresAt =
            DateTime.fromMillisecondsSinceEpoch(secs * 1000, isUtc: true);
      }
    }
    // Use the full MediaType (includes codec params) as mimeType
    final mimeType = info.codec.toString();
    return MediaSource(
      provider: provider,
      url: info.url.toString(),
      mimeType: mimeType,
      codec: codec,
      container: container,
      bitrate: bitrate,
      contentLength: clen,
      expiresAt: expiresAt,
      mediaId: videoId,
      resolvedAt: DateTime.now(),
    );
  }

  static const _headHeaders = {
    'User-Agent': videoUserAgent,
    'Accept': '*/*',
    'Accept-Language': 'en-US,en;q=0.9',
    'Origin': 'https://www.youtube.com',
    'Referer': 'https://www.youtube.com/',
    'Connection': 'keep-alive',
  };

  Future<void> _head(String url) async {
    try {
      final req = http.Request('HEAD', Uri.parse(url))
        ..headers.addAll(_headHeaders);
      final resp = await _http.send(req).timeout(const Duration(seconds: 10));
      if (resp.statusCode >= 400) {
        // 403/400 on googlevideo = expired/throttled URL, not a dead
        // provider. Mark url-scoped so it doesn't trigger cooldown.
        final scope = (resp.statusCode == 403 || resp.statusCode == 400)
            ? FailureScope.url
            : FailureScope.provider;
        throw ResolveFailure(
          provider: provider,
          stage: ResolveStage.validation,
          scope: scope,
          detail: 'HEAD ${resp.statusCode} for $url',
          retryable: true,
        );
      }
    } on ResolveFailure {
      rethrow;
    } catch (e) {
      throw ResolveFailure(
        provider: provider,
        stage: ResolveStage.validation,
        scope: FailureScope.provider,
        detail: 'HEAD failed for $url: $e',
        retryable: true,
      );
    }
  }

  @override
  Future<void> download(MediaSource source, File file) async {
    // One dead URL must not kill the download: throttle counters appear
    // per-URL (short clips download in 1 request; full songs die after a
    // few hits on the same URL). So try the passed URL, then up to 2
    // freshly-resolved alternates (different itags = different counters).
    final tried = <String>{};
    ResolveFailure? last;
    MediaSource? current = source;
    for (var attempt = 0; attempt < 3 && current != null; attempt++) {
      if (stale?.call() ?? false) {
        throw ResolveFailure(
          provider: provider,
          stage: ResolveStage.download,
          detail: 'download superseded',
          retryable: false,
        );
      }
      if (!tried.add(current.url)) break;
      try {
        await _downloadUrl(current.url, file, current.contentLength);
        return;
      } on ResolveFailure catch (e) {
        last = e;
        try {
          if (await file.exists()) await file.delete();
        } catch (_) {}
        // Superseded: stop immediately instead of resolving fresh alternates
        // for a track nobody is waiting on.
        if (stale?.call() ?? false) break;
        // Do not resolve a fresh candidate after the final attempt: the
        // answer would be discarded by the loop condition, so the manifest
        // fetch + URL probes are pure waste on the throttled path.
        if (attempt == 2) break;
        current = await _nextCandidate(current, tried);
      }
    }
    throw last ??
        ResolveFailure(
          provider: provider,
          stage: ResolveStage.download,
          detail: 'no downloadable URL',
          retryable: true,
        );
  }

  /// Fresh manifest, first ranked untried URL, probed. Null when
  /// nothing new is available.
  Future<MediaSource?> _nextCandidate(
      MediaSource failed, Set<String> tried) async {
    final videoId = failed.mediaId;
    if (videoId == null || videoId.isEmpty) return null;
    try {
      final manifest = await _fetchManifest(videoId);
      for (final info in rankAudio(manifest)) {
        final src = _toSource(info, videoId);
        if (tried.contains(src.url)) continue;
        try {
          await _head(src.url);
          return src;
        } catch (_) {
          tried.add(src.url);
          continue;
        }
      }
    } catch (_) {}
    return null;
  }

  /// Chunked fetch of one URL with adaptive shrink (1MB → 64KB).
  /// Range semantics: visionos URLs return 200 (not 206) with the exact
  /// ranged body, and 416 past EOF. So completion is decided by byte
  /// accounting against [contentLength] when known, not by status code.
  Future<void> _downloadUrl(String url, File file, int? contentLength) async {
    var chunk = downloadChunkBytes;
    final baseUri = Uri.parse(url);
    final isAndroid = baseUri.queryParameters['c'] == 'ANDROID';
    final total =
        contentLength ?? int.tryParse(baseUri.queryParameters['clen'] ?? '');
    int start = 0;
    var requests = 0;
    final sink = file.openWrite();
    try {
      while (total == null || start < total) {
        // Pathological guard: a server that keeps answering with a few bytes
        // per range request must not loop forever (one 60s request each).
        // A real song needs far fewer requests than this even at the 64KB
        // floor; hitting the cap means treat it as a failed download.
        if (++requests > 4096) {
          throw ResolveFailure(
            provider: provider,
            stage: ResolveStage.download,
            detail: 'too many range requests for $url',
            retryable: true,
          );
        }
        final end = start + chunk - 1;
        final http.Request req;
        if (isAndroid) {
          req = http.Request('GET', baseUri)
            ..headers.addAll({
              'Range': 'bytes=$start-$end',
              'Connection': 'keep-alive',
            });
        } else {
          final uri = baseUri.replace(queryParameters: {
            ...baseUri.queryParameters,
            'range': '$start-$end',
          });
          req = http.Request('GET', uri)
            ..headers.addAll({'Connection': 'keep-alive'});
        }
        final resp = await _http.send(req).timeout(const Duration(seconds: 60));
        if (resp.statusCode == 416) break; // past EOF
        if (resp.statusCode == 403 || resp.statusCode == 400) {
          try {
            await resp.stream.drain();
          } catch (_) {}
          throw ResolveFailure(
            provider: provider,
            stage: ResolveStage.download,
            scope: FailureScope.provider,
            detail: 'HTTP ${resp.statusCode} for $url',
            retryable: true,
          );
        }
        if (resp.statusCode != 200 && resp.statusCode != 206) {
          try {
            await resp.stream.drain();
          } catch (_) {}
          throw ResolveFailure(
            provider: provider,
            stage: ResolveStage.download,
            scope: FailureScope.provider,
            detail: 'unexpected ${resp.statusCode} for $url',
            retryable: true,
          );
        }
        var wrote = 0;
        // `send()` only bounds the response headers, so a body that stalls
        // mid-file used to wait for the outer 180s while the abandoned
        // transfer kept downloading in parallel with the retry.
        await for (final chunkBytes
            in resp.stream.timeout(const Duration(seconds: 30))) {
          if (stale?.call() ?? false) {
            // Superseded mid-download: fail, don't return normally. A normal
            // return would make download() report success and let the caller
            // commit this half-written file to the cache.
            throw ResolveFailure(
              provider: provider,
              stage: ResolveStage.download,
              detail: 'download superseded for $url',
              retryable: false,
            );
          }
          sink.add(chunkBytes);
          wrote += chunkBytes.length;
          start += chunkBytes.length;
        }
        if (wrote == 0) break; // EOF
        if (total != null && start >= total) break;
        if (wrote < chunk) {
          chunk = (wrote ~/ 2).clamp(64 * 1024, downloadChunkBytes);
        }
      }
    } on TimeoutException catch (e) {
      // Header or body stall: a URL-level failure, so download() tries a
      // fresh candidate instead of handing a bare TimeoutException upward.
      throw ResolveFailure(
        provider: provider,
        stage: ResolveStage.download,
        scope: FailureScope.url,
        detail: 'download stalled for $url: $e',
        retryable: true,
      );
    } finally {
      await sink.flush();
      await sink.close();
    }
    // A short read (got < chunk) ends the loop, but on flaky networks the
    // connection can drop mid-file with no error. Against a known total
    // that is truncation, not EOF: fail so download() retries a fresh
    // itag instead of caching a file that plays seconds then stops.
    // (A stale abort throws from inside the try above and never reaches here.)
    // A server that ignores the range parameter and returns the whole body
    // repeats it every iteration, so the request cap alone still allows
    // ~4 GB written to one staging file. Bound the bytes too.
    const maxStagingBytes = 256 * 1024 * 1024;
    if (start > maxStagingBytes) {
      throw ResolveFailure(
        provider: provider,
        stage: ResolveStage.download,
        detail: 'download exceeded $maxStagingBytes bytes for $url',
        retryable: true,
      );
    }
    if (total != null && start < total) {
      try {
        if (await file.exists()) await file.delete();
      } catch (_) {}
      throw ResolveFailure(
        provider: provider,
        stage: ResolveStage.download,
        detail: 'incomplete download (got $start of $total bytes)',
        retryable: true,
      );
    }
  }

  void dispose() {
    _manifests.clear();
    _videoCache.clear();
    _http.close();
    _yt.close();
  }
}

/// Wraps a client and forces `Connection: close` on every request so no
/// dead keep-alive socket is ever reused. See the field comment in
/// [YouTubeProvider].
class _FreshConnectionClient extends http.BaseClient {
  final http.Client _inner;
  _FreshConnectionClient([http.Client? inner])
      : _inner = inner ??
            IOClient(HttpClient()
              // Shorter than the 10s per-client budget: a dead route hands
              // over to the next client instead of eating the whole slice.
              // Dart does not race addresses (no Happy Eyeballs).
              ..connectionTimeout = const Duration(seconds: 4));

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    request.headers['Connection'] = 'close';
    return _inner.send(request);
  }

  @override
  void close() => _inner.close();
}

/// In-memory manifest entry. URLs carry their own expiry; the TTL only
/// bounds reuse so retries and replays share one InnerTube call.
class _CachedManifest {
  final StreamManifest manifest;
  final DateTime at;
  _CachedManifest(this.manifest, this.at);
}

/// In-memory video answer, same reuse rule as [_CachedManifest].
class _CachedVideo {
  final VideoSource source;
  final DateTime at;
  _CachedVideo(this.source, this.at);
}
