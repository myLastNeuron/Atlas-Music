import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:atlas_music/models/song.dart';
import 'package:atlas_music/services/youtube_service.dart';
import 'package:atlas_music/services/ytmusic_search.dart';

/// A search row: title, artist, video id and an optional length in the
/// subtitle.
Map<String, dynamic> row(
  String title,
  String artist,
  String videoId, {
  String? length,
}) {
  return {
    'musicResponsiveListItemRenderer': {
      'flexColumns': [
        {
          'musicResponsiveListItemFlexColumnRenderer': {
            'text': {
              'runs': [
                {'text': title}
              ]
            }
          }
        },
        {
          'musicResponsiveListItemFlexColumnRenderer': {
            'text': {
              'runs': [
                {'text': artist},
                {'text': ' • '},
                if (length != null) {'text': length},
              ]
            }
          }
        },
      ],
      'playlistItemData': {'videoId': videoId},
    }
  };
}

/// A row whose length sits in the fixed column instead of the subtitle.
Map<String, dynamic> rowWithFixedLength(String title, String length) {
  final r = row(title, 'Artist', 'fixed');
  r['musicResponsiveListItemRenderer']['fixedColumn'] = {
    'musicFixedColumnsRenderer': {
      'fixedColumn': {
        'text': {'simpleText': length}
      }
    }
  };
  return r;
}

/// A search response with one songs tab, optionally offering a continuation.
Map<String, dynamic> tabbed(List<Map<String, dynamic>> rows,
    {String? continuation}) {
  return {
    'contents': {
      'tabbedSearchResultsRenderer': {
        'tabs': [
          {
            'tabRenderer': {
              'content': {
                'sectionListRenderer': {
                  'contents': [
                    {
                      'musicShelfRenderer': {
                        'contents': rows,
                        if (continuation != null)
                          'continuations': [
                            {
                              'nextContinuationData': {
                                'continuation': continuation
                              }
                            }
                          ],
                      }
                    }
                  ]
                }
              }
            }
          }
        ]
      }
    }
  };
}

/// A continuation page: rows sit directly under the continuation action.
Map<String, dynamic> continuationPage(List<Map<String, dynamic>> rows) => {
      'contents': {
        'appendContinuationItemsAction': {'continuationItems': rows}
      }
    };

/// A continuation page that nests the rows under continuationContents, the
/// shape the real /youtubei/v1/search continuation returns.
Map<String, dynamic> shelfContinuationPage(List<Map<String, dynamic>> rows) => {
      'continuationContents': {
        'musicShelfContinuation': {'contents': rows}
      }
    };

/// A row whose length sits in the plural fixedColumns list, the shape real
/// album/artist browse rows use.
Map<String, dynamic> rowWithFixedColumnsLength(String title, String length) {
  final r = row(title, 'Artist', 'plural');
  r['musicResponsiveListItemRenderer']['fixedColumns'] = [
    {
      'musicResponsiveListItemFixedColumnRenderer': {
        'text': {
          'runs': [
            {'text': length}
          ]
        }
      }
    }
  ];
  return r;
}

/// A Videos-filter row: the id and YouTube's classification sit in the
/// thumbnail overlay's play endpoint, as in the live response.
Map<String, dynamic> videoRow(
    String title, String artist, String videoId, String type) {
  return {
    'musicResponsiveListItemRenderer': {
      'flexColumns': [
        {
          'musicResponsiveListItemFlexColumnRenderer': {
            'text': {
              'runs': [
                {'text': title}
              ]
            }
          }
        },
        {
          'musicResponsiveListItemFlexColumnRenderer': {
            'text': {
              'runs': [
                {'text': artist},
                {'text': ' • '},
                {'text': '4M views'},
              ]
            }
          }
        },
      ],
      'overlay': {
        'musicItemThumbnailOverlayRenderer': {
          'content': {
            'musicPlayButtonRenderer': {
              'playNavigationEndpoint': {
                'watchEndpoint': {
                  'videoId': videoId,
                  'watchEndpointMusicSupportedConfigs': {
                    'watchEndpointMusicConfig': {'musicVideoType': type}
                  }
                }
              }
            }
          }
        }
      },
    }
  };
}

http.Response jsonResponse(Object body) => http.Response(json.encode(body), 200,
    headers: {'content-type': 'application/json'});

/// Real (trimmed) podcast responses captured in Phase 0 / Phase 2 probe.
Map<String, dynamic> podcastFixture(String name) => json.decode(
      File('test/fixtures/podcasts/$name').readAsStringSync(),
    ) as Map<String, dynamic>;

/// A podcast episode search row whose subtitle links the show's `MPSP…` id.
Map<String, dynamic> podcastRow(
    String title, String show, String showId, String videoId) {
  return {
    'musicResponsiveListItemRenderer': {
      'flexColumns': [
        {
          'musicResponsiveListItemFlexColumnRenderer': {
            'text': {
              'runs': [
                {'text': title}
              ]
            }
          }
        },
        {
          'musicResponsiveListItemFlexColumnRenderer': {
            'text': {
              'runs': [
                {'text': 'Dec 20'},
                {'text': ' • '},
                {
                  'text': show,
                  'navigationEndpoint': {
                    'browseEndpoint': {'browseId': showId}
                  }
                },
              ]
            }
          }
        },
      ],
      'playlistItemData': {'videoId': videoId},
    }
  };
}

Map<String, dynamic> radioItem(
  String title,
  String artist,
  String videoId, {
  String length = '3:30',
}) {
  return {
    'playlistPanelVideoRenderer': {
      'videoId': videoId,
      'title': {
        'runs': [
          {'text': title}
        ]
      },
      'longBylineText': {
        'runs': [
          {'text': artist},
          {'text': ' • '},
          {'text': 'Some Album'},
        ]
      },
      'lengthText': {'simpleText': length},
      'thumbnail': {
        'thumbnails': [
          {
            'url': 'https://i.ytimg.com/vi/$videoId/hq.jpg',
            'width': 60,
            'height': 60
          }
        ]
      },
    }
  };
}

Map<String, dynamic> radioPage(List<Map<String, dynamic>> items) => {
      'contents': {
        'singleColumnMusicWatchNextResultsRenderer': {
          'tabbedRenderer': {
            'watchNextTabbedResultsRenderer': {
              'tabs': [
                {
                  'tabRenderer': {
                    'content': {
                      'musicQueueRenderer': {
                        'content': {
                          'playlistPanelRenderer': {'contents': items}
                        }
                      }
                    }
                  }
                }
              ]
            }
          }
        }
      }
    };

/// The policy's answer as the id tests assert on.
String? pickVideo(
  List<VideoCandidate> videos, {
  required String title,
  required String artist,
  required String excludeId,
}) =>
    YouTubeMusicSearch.pickOfficialVideo(videos,
            title: title, artist: artist, excludeId: excludeId)
        ?.videoId;

/// Same policy over plain youtube.com rows (no classification).
String? pickPlain(
  List<Song> rows, {
  required String title,
  required String artist,
  required String excludeId,
}) =>
    pickVideo(rows.map(VideoCandidate.fromSong).toList(),
        title: title, artist: artist, excludeId: excludeId);

void main() {
  test('search follows the continuation token to later pages', () async {
    var calls = 0;
    final client = MockClient((request) async {
      calls++;
      final body = json.decode(request.body) as Map<String, dynamic>;
      if (body.containsKey('continuation')) {
        return jsonResponse(
            continuationPage([row('Second page', 'Artist', 'b')]));
      }
      return jsonResponse(
          tabbed([row('First page', 'Artist', 'a')], continuation: 'TOKEN'));
    });

    final songs = await YouTubeMusicSearch(client: client)
        .searchSongs('query', limit: 20);

    expect(songs.map((s) => s.title), ['First page', 'Second page']);
    expect(calls, 2, reason: 'the second page needs its own request');
  });

  test('a query with no catalogue entry still finds the upload', () async {
    final client = MockClient((request) async {
      final body = json.decode(request.body) as Map<String, dynamic>;
      if (body['params'] != null) {
        // The songs filter returns nothing.
        return jsonResponse(tabbed([]));
      }
      return jsonResponse(tabbed([row('Upload', 'Artist', 'u')]));
    });

    final songs = await YouTubeMusicSearch(client: client)
        .searchSongs('query', limit: 20);

    expect(songs.single.title, 'Upload');
  });

  test('the length is read from the fixed column', () async {
    final client = MockClient((request) async =>
        jsonResponse(tabbed([rowWithFixedLength('Song', '3:45')])));

    final songs = await YouTubeMusicSearch(client: client)
        .searchSongs('query', limit: 20);

    expect(songs.single.duration, const Duration(minutes: 3, seconds: 45));
  });

  test('the length is read from the plural fixedColumns list', () async {
    final client = MockClient((request) async =>
        jsonResponse(tabbed([rowWithFixedColumnsLength('Song', '4:05')])));

    final songs = await YouTubeMusicSearch(client: client)
        .searchSongs('query', limit: 20);

    expect(songs.single.duration, const Duration(minutes: 4, seconds: 5));
  });

  test('a continuation nested under continuationContents is parsed', () async {
    var calls = 0;
    final client = MockClient((request) async {
      calls++;
      final body = json.decode(request.body) as Map<String, dynamic>;
      if (body.containsKey('continuation')) {
        return jsonResponse(
            shelfContinuationPage([row('Second page', 'Artist', 'b')]));
      }
      return jsonResponse(
          tabbed([row('First page', 'Artist', 'a')], continuation: 'TOKEN'));
    });

    final songs = await YouTubeMusicSearch(client: client)
        .searchSongs('query', limit: 20);

    expect(songs.map((s) => s.title), ['First page', 'Second page']);
    expect(calls, 2);
  });

  test('a throttled request is retried instead of failing the search',
      () async {
    var calls = 0;
    final client = MockClient((request) async {
      calls++;
      if (calls == 1) return http.Response('rate limited', 429);
      return jsonResponse(tabbed([row('Song', 'Artist', 'a')]));
    });

    final songs = await YouTubeMusicSearch(client: client)
        .searchSongs('query', limit: 20);

    expect(songs.single.title, 'Song');
    expect(calls, 2);
  });

  test('radio reads the up-next panel in YouTube order', () async {
    late Uri url;
    late Map<String, dynamic> body;
    final client = MockClient((request) async {
      url = request.url;
      body = json.decode(request.body) as Map<String, dynamic>;
      return jsonResponse(radioPage([
        radioItem('First', 'Artist One', 'a', length: '3:45'),
        radioItem('Second', 'Artist Two', 'b'),
      ]));
    });

    final songs = await YouTubeMusicSearch(client: client).radio('seed');

    expect(url.path, endsWith('/youtubei/v1/next'));
    expect(body['videoId'], 'seed');
    expect(body['playlistId'], 'RDAMVMseed');
    expect(songs.map((s) => s.title), ['First', 'Second']);
    expect(songs.first.artist, 'Artist One');
    expect(songs.first.duration, const Duration(minutes: 3, seconds: 45));
    expect(songs.first.thumbnailUrl, contains('hq.jpg'));
  });

  test('searchVideos sends the videos filter and keeps each row type',
      () async {
    late Map<String, dynamic> body;
    final client = MockClient((request) async {
      body = json.decode(request.body) as Map<String, dynamic>;
      return jsonResponse(tabbed([
        videoRow('Blinding Lights (Official Video)', 'The Weeknd', 'omv',
            'MUSIC_VIDEO_TYPE_OMV'),
        videoRow('Blinding Lights (Bass Boosted)', 'Van Royals', 'ugc',
            'MUSIC_VIDEO_TYPE_UGC'),
        // No overlay block: YouTube left the row unclassified. It must be
        // kept (lowest rank) rather than disabling the whole fallback.
        row('Blinding Lights', 'The Weeknd', 'untyped'),
      ]));
    });

    final videos =
        await YouTubeMusicSearch(client: client).searchVideos('Blinding');

    expect(body['params'], 'EgWKAQIQAWoMEA4QChADEAQQCRAF');
    expect(videos.map((v) => v.videoId), ['omv', 'ugc', 'untyped']);
    expect(videos.map((v) => v.musicVideoType),
        ['MUSIC_VIDEO_TYPE_OMV', 'MUSIC_VIDEO_TYPE_UGC', '']);
    expect(videos.first.channel, 'The Weeknd');
  });

  test('podcast episode search hydrates durations from batch queue', () async {
    final urls = <Uri>[];
    late Map<String, dynamic> searchBody;
    late Map<String, dynamic> queueBody;
    final client = MockClient((request) async {
      urls.add(request.url);
      final body = json.decode(request.body) as Map<String, dynamic>;
      if (request.url.path.endsWith('/music/get_queue')) {
        queueBody = body;
        return jsonResponse(podcastFixture('get_queue.json'));
      }
      searchBody = body;
      return jsonResponse(podcastFixture('episode_search_en.json'));
    });

    final songs = await YouTubeMusicSearch(client: client)
        .searchPodcastEpisodes('Lex Fridman Podcast', limit: 8);

    expect(urls.first.path, endsWith('/youtubei/v1/search'));
    expect(searchBody['params'], 'EgWKAQJIAWoMEA4QChADEAQQCRAF');
    expect(urls.last.path, endsWith('/music/get_queue'));
    expect(queueBody['videoIds'], ['Ghu6Od2nCuA', '69lmLakvDdE']);
    expect(songs.map((s) => s.videoId), ['Ghu6Od2nCuA', '69lmLakvDdE']);
    expect(songs.map((s) => s.duration), const [
      Duration(hours: 2, minutes: 33, seconds: 49),
      Duration(hours: 3, minutes: 40, seconds: 2),
    ]);
    expect(songs.map((s) => s.artist),
        ['Lex Fridman Podcast', 'Lex Fridman Podcast']);
    expect(
        songs.every((s) => s.channel == 'Lex Fridman Podcast' && s.isPodcast),
        isTrue);
  });

  test('Hindi podcast search keeps native script and show names', () async {
    final client = MockClient((request) async {
      if (request.url.path.endsWith('/music/get_queue')) {
        return jsonResponse(podcastFixture('get_queue.json'));
      }
      return jsonResponse(podcastFixture('episode_search_hi.json'));
    });

    final songs = await YouTubeMusicSearch(client: client)
        .searchPodcastEpisodes('हिंदी पॉडकास्ट', limit: 8);

    expect(songs.map((s) => s.videoId), ['nK9a7oPfEaA', '--MGkeVVR7s']);
    expect(songs.map((s) => s.duration), const [
      Duration(minutes: 20, seconds: 8),
      Duration(minutes: 11, seconds: 35),
    ]);
    expect(songs.map((s) => s.artist),
        ['Din Bhar : BBC Hindi Bulletin', "Centurion's Podcast"]);
    expect(songs[0].title, contains('Sheikh Hasina'));
    expect(songs[1].title, contains('हिंदी'));
    expect(songs.every((s) => s.isPodcast), isTrue);
  });

  test('episode MPSP show name wins over a different queue byline', () async {
    final queue = podcastFixture('get_queue.json');
    final datas = queue['queueDatas'] as List;
    final content = (datas.first as Map)['content'] as Map;
    final pvr = content['playlistPanelVideoRenderer'] as Map;
    pvr['longBylineText'] = {
      'runs': [
        {'text': 'Wrong Queue Byline'}
      ]
    };
    pvr['shortBylineText'] = {
      'runs': [
        {'text': 'Wrong Queue Byline'}
      ]
    };
    final client = MockClient((request) async {
      if (request.url.path.endsWith('/music/get_queue')) {
        return jsonResponse(queue);
      }
      return jsonResponse(podcastFixture('episode_search_en.json'));
    });

    final songs = await YouTubeMusicSearch(client: client)
        .searchPodcastEpisodes('Lex Fridman Podcast', limit: 8);

    expect(songs.first.artist, 'Lex Fridman Podcast');
    expect(songs.first.channel, 'Lex Fridman Podcast');
  });

  test('podcast episode search drops live rows with no length', () async {
    late Map<String, dynamic> queueBody;
    final client = MockClient((request) async {
      if (request.url.path.endsWith('/music/get_queue')) {
        queueBody = json.decode(request.body) as Map<String, dynamic>;
        return jsonResponse(podcastFixture('get_queue.json'));
      }
      return jsonResponse(podcastFixture('episode_search_live_en.json'));
    });

    final songs = await YouTubeMusicSearch(client: client)
        .searchPodcastEpisodes('live podcast', limit: 8);

    expect(queueBody['videoIds'], ['3m0SrJwfio8', 'h3amNfnSC-I']);
    expect(songs.map((s) => s.videoId), ['h3amNfnSC-I']);
    expect(songs.single.duration,
        const Duration(hours: 1, minutes: 3, seconds: 5));
    expect(songs.single.artist, "Conan O'Brien Needs A Friend");
  });

  test('45s and 1min clips are dropped after queue duration hydration',
      () async {
    final queue = podcastFixture('get_queue.json');
    final datas = queue['queueDatas'] as List;
    void setLength(int index, String length) {
      final content = (datas[index] as Map)['content'] as Map;
      final pvr = content['playlistPanelVideoRenderer'] as Map;
      pvr['lengthText'] = {
        'runs': [
          {'text': length}
        ]
      };
    }

    setLength(0, '0:45');
    setLength(1, '1:00');
    final client = MockClient((request) async {
      if (request.url.path.endsWith('/music/get_queue')) {
        return jsonResponse(queue);
      }
      return jsonResponse(podcastFixture('episode_search_en.json'));
    });

    final songs = await YouTubeMusicSearch(client: client)
        .searchPodcastEpisodes('Lex Fridman Podcast', limit: 8);

    expect(songs, isEmpty);
  });

  test('music search leaves ATV rows untagged as podcasts', () async {
    final client = MockClient((request) async =>
        jsonResponse(podcastFixture('songs_search_control_en.json')));

    final songs = await YouTubeMusicSearch(client: client)
        .searchSongs('Wonderwall', limit: 5);

    expect(songs.single.title, 'Wonderwall');
    expect(songs.single.artist, 'Oasis');
    expect(songs.single.isPodcast, isFalse);
  });

  test('podcast rows stay tagged through the shared music row parser', () {
    final songs = YouTubeMusicSearch.parseAlbumJson(
        podcastFixture('videos_search_fallback_en.json'));

    expect(songs.map((s) => s.isPodcast), [false, true]);
    expect(songs[0].artist, 'Sleepwalker Recordings');
    expect(songs[1].artist, 'TRANCELATION');
  });

  test('video-search podcast rows use the show name, not the date', () async {
    final client = MockClient((request) async =>
        jsonResponse(podcastFixture('videos_search_fallback_en.json')));

    final videos =
        await YouTubeMusicSearch(client: client).searchVideos('Lex Fridman');

    expect(videos.map((v) => v.musicVideoType),
        ['MUSIC_VIDEO_TYPE_UGC', 'MUSIC_VIDEO_TYPE_PODCAST_EPISODE']);
    expect(videos[0].channel, 'Sleepwalker Recordings');
    expect(videos[1].channel, 'TRANCELATION');
  });

  test('the fixed-column clock reads H:MM:SS lengths', () async {
    final client = MockClient((request) async =>
        jsonResponse(tabbed([rowWithFixedLength('Episode', '1:12:33')])));

    final songs = await YouTubeMusicSearch(client: client)
        .searchSongs('query', limit: 20);

    expect(songs.single.duration,
        const Duration(hours: 1, minutes: 12, seconds: 33));
  });

  test('podcast show browse parses human durations and show name', () {
    final songs = YouTubeMusicSearch.parsePodcastShowJson(
        podcastFixture('show_browse_en.json'));

    expect(songs.map((s) => s.videoId), ['Ghu6Od2nCuA', 'NYFGCESmikA']);
    expect(songs.map((s) => s.duration), const [
      Duration(hours: 2, minutes: 33),
      Duration(hours: 5, minutes: 15),
    ]);
    expect(
        songs.every((s) =>
            s.artist == 'Lex Fridman Podcast' &&
            s.channel == 'Lex Fridman Podcast' &&
            s.isPodcast),
        isTrue);
  });

  test('podcast show browse parses min/sec durations', () {
    final songs = YouTubeMusicSearch.parsePodcastShowJson(
        podcastFixture('show_browse_short_en.json'));

    expect(songs.map((s) => s.duration), const [
      Duration(minutes: 10, seconds: 4),
      Duration(minutes: 7, seconds: 1),
    ]);
    expect(songs.every((s) => s.artist == 'NPR News Now'), isTrue);
  });

  test('Hindi show browse parses minute durations and titles', () {
    final songs = YouTubeMusicSearch.parsePodcastShowJson(
        podcastFixture('show_browse_hi.json'));

    expect(songs.map((s) => s.duration),
        const [Duration(minutes: 20), Duration(minutes: 20)]);
    expect(songs.first.title, contains('Sheikh Hasina'));
    expect(
        songs.every(
            (s) => s.artist == 'Din Bhar : BBC Hindi Bulletin' && s.isPodcast),
        isTrue);
  });

  test('non-Latin creator names resolve to their show browseId', () async {
    const cases = {
      'हिंदी पॉडकास्ट': 'MPSPPLhindi',
      'परिवार हिंदी कहानी': 'MPSPPLfamily',
      'بودكاست أخبار': 'MPSPPLarabic',
      '뉴스 팟캐스트': 'MPSPPLkorean',
      'ニュース ポッドキャスト': 'MPSPPLjapanese',
      'новости подкаст': 'MPSPPLrussian',
      '新闻播客': 'MPSPPLchinese',
    };
    for (final entry in cases.entries) {
      final data = tabbed([podcastRow('Episode', entry.key, entry.value, 'v')]);
      expect(YouTubeMusicSearch.podcastNameKey(entry.key), isNotEmpty,
          reason: entry.key);
      expect(
          YouTubeMusicSearch.podcastShowIdFromSearchJson(data, entry.key),
          entry.value,
          reason: entry.key);
    }
    var calls = 0;
    final client = MockClient((request) async {
      calls++;
      return jsonResponse(tabbed([
        podcastRow('Episode', 'परिवार हिंदी कहानी', 'MPSPPLfamily', 'v')
      ]));
    });
    final id = await YouTubeMusicSearch(client: client)
        .resolvePodcastShowId('परिवार हिंदी कहानी');
    expect(id, 'MPSPPLfamily');
    expect(calls, 1);
  });

  test('podcast creator key keeps combining marks', () {
    expect(YouTubeMusicSearch.podcastNameKey('हिंदी'),
        isNot(YouTubeMusicSearch.podcastNameKey('हद')));
    expect(
        YouTubeMusicSearch.podcastCreatorMatches('हिंदी पॉडकास्ट', 'हिंदी'),
        isTrue);
    expect(
        YouTubeMusicSearch.podcastCreatorMatches('हद पॉडकास्ट', 'हिंदी'),
        isFalse);
  });

  test('creator matching avoids substring false positives', () {
    expect(YouTubeMusicSearch.podcastCreatorMatches('Daily', 'AI'), isFalse);
    expect(YouTubeMusicSearch.podcastCreatorMatches('Daily', 'Daily'), isTrue);
    expect(
        YouTubeMusicSearch.podcastCreatorMatches(
            'Lex Fridman Podcast', 'Lex Fridman'),
        isTrue);
    expect(
        YouTubeMusicSearch.podcastCreatorMatches('Showcase', 'Show'), isFalse);
    final data = tabbed([
      podcastRow('Ep', 'Daily', 'MPSPPLdaily', 'v1'),
      podcastRow('Ep', 'AI', 'MPSPPLai', 'v2'),
    ]);
    expect(
        YouTubeMusicSearch.podcastShowIdFromSearchJson(data, 'AI'),
        'MPSPPLai');
    expect(
        YouTubeMusicSearch.podcastShowIdFromSearchJson(
            tabbed([podcastRow('Ep', 'Daily', 'MPSPPLdaily', 'v1')]), 'AI'),
        isNull);
  });

  test('podcast show id resolves from episode search fixture', () {
    expect(
      YouTubeMusicSearch.podcastShowIdFromSearchJson(
          podcastFixture('episode_search_en.json'), 'Lex Fridman Podcast'),
      'MPSPPLrAXtmErZgOdP_8GztsuKi9nrraNbKKp4',
    );
    expect(
      YouTubeMusicSearch.podcastShowIdFromSearchJson(
          podcastFixture('episode_search_hi.json'), "Centurion's Podcast"),
      'MPSPPL6BssuQF4S7yZ2K_6AOCaqMFcBYzZK0FI',
    );
    expect(
      YouTubeMusicSearch.podcastShowIdFromSearchJson(
          podcastFixture('episode_search_en.json'), 'No Such Show'),
      isNull,
    );
  });

  test('resolvePodcastShowId uses the episodes search', () async {
    late Map<String, dynamic> body;
    final client = MockClient((request) async {
      body = json.decode(request.body) as Map<String, dynamic>;
      return jsonResponse(podcastFixture('episode_search_en.json'));
    });

    final id = await YouTubeMusicSearch(client: client)
        .resolvePodcastShowId('Lex Fridman Podcast');

    expect(id, 'MPSPPLrAXtmErZgOdP_8GztsuKi9nrraNbKKp4');
    expect(body['params'], 'EgWKAQJIAWoMEA4QChADEAQQCRAF');
  });

  test('browsePodcastShow reads MPSP episode rows', () async {
    late Map<String, dynamic> body;
    final client = MockClient((request) async {
      body = json.decode(request.body) as Map<String, dynamic>;
      return jsonResponse(podcastFixture('show_browse_en.json'));
    });

    final songs = await YouTubeMusicSearch(client: client)
        .browsePodcastShow('MPSPPLrAXtmErZgOdP_8GztsuKi9nrraNbKKp4');

    expect(body['browseId'], 'MPSPPLrAXtmErZgOdP_8GztsuKi9nrraNbKKp4');
    expect(songs.map((s) => s.videoId), ['Ghu6Od2nCuA', 'NYFGCESmikA']);
  });

  group('podcast live smoke (metadata only)', () {
    final enabled = Platform.environment['PODCAST_LIVE'] == '1';
    test('searchPodcasts returns real episodes', () async {
      final yt = YouTubeService();
      try {
        final songs = await yt.searchPodcasts('Lex Fridman Podcast', limit: 4);
        expect(songs, isNotEmpty);
        expect(songs.every((s) => s.isPodcast && s.duration > Duration.zero),
            isTrue);
        expect(songs.every((s) => s.artist.isNotEmpty), isTrue);
      } finally {
        yt.dispose();
      }
    }, skip: enabled ? false : 'set PODCAST_LIVE=1 to run live metadata smoke');
    test('podcastCreatorEpisodes returns real show episodes', () async {
      final yt = YouTubeService();
      try {
        final songs = await yt.podcastCreatorEpisodes('Lex Fridman Podcast');
        expect(songs, isNotEmpty);
        expect(songs.every((s) => s.isPodcast && s.duration > Duration.zero),
            isTrue);
        expect(songs.first.artist, contains('Lex Fridman'));
      } finally {
        yt.dispose();
      }
    }, skip: enabled ? false : 'set PODCAST_LIVE=1 to run live metadata smoke');
    test('Hindi searchPodcasts and podcastCreatorEpisodes work', () async {
      final yt = YouTubeService();
      try {
        final songs = await yt.searchPodcasts('हिंदी कहानी पॉडकास्ट', limit: 6);
        expect(songs, isNotEmpty);
        expect(songs.every((s) => s.isPodcast && s.duration > Duration.zero),
            isTrue);
        final creator = await yt.podcastCreatorEpisodes('परिवार हिंदी कहानी');
        expect(creator, isNotEmpty);
        expect(creator.every((s) => s.isPodcast && s.duration > Duration.zero),
            isTrue);
        expect(creator.first.artist, contains('परिवार'));
      } finally {
        yt.dispose();
      }
    }, skip: enabled ? false : 'set PODCAST_LIVE=1 to run live metadata smoke');
  });

  group('pickOfficialVideo', () {
    VideoCandidate c(String id, String type, String title,
            [String channel = '']) =>
        VideoCandidate(
            videoId: id, musicVideoType: type, title: title, channel: channel);

    test('an official video beats a better-titled upload', () {
      expect(
        pickVideo(
          [
            c('ugc', 'MUSIC_VIDEO_TYPE_UGC', 'Blinding Lights', 'The Weeknd'),
            c('omv', 'MUSIC_VIDEO_TYPE_OMV', 'Blinding Lights (Official Video)',
                'The Weeknd'),
          ],
          title: 'Blinding Lights',
          artist: 'The Weeknd',
          excludeId: 'atv',
        ),
        'omv',
      );
    });

    test('the artist name breaks the OMV tie', () {
      expect(
        pickVideo(
          [
            c('cover', 'MUSIC_VIDEO_TYPE_OMV', 'Kesariya (Cover)', 'Raag Band'),
            c('real', 'MUSIC_VIDEO_TYPE_OMV', 'Kesariya', 'Arijit Singh'),
          ],
          title: 'Kesariya (From "Brahmastra")',
          artist: 'Arijit Singh',
          excludeId: 'atv',
        ),
        'real',
      );
    });

    test('the art track itself and videos of other songs are skipped', () {
      expect(
        pickVideo(
          [
            c('atv', 'MUSIC_VIDEO_TYPE_ATV', 'Kesariya'),
            c('other', 'MUSIC_VIDEO_TYPE_OMV', 'Perfect', 'Ed Sheeran'),
            c('cast', 'MUSIC_VIDEO_TYPE_PODCAST_EPISODE', 'Kesariya'),
          ],
          title: 'Kesariya',
          artist: 'Arijit Singh',
          excludeId: 'atv',
        ),
        isNull,
      );
    });

    test('no title match returns null instead of an unrelated video', () {
      expect(
        pickVideo(
          [c('other', 'MUSIC_VIDEO_TYPE_OMV', 'Apna Bana Le', 'Arijit Singh')],
          title: 'Kesariya',
          artist: 'Arijit Singh',
          excludeId: 'atv',
        ),
        isNull,
      );
    });

    test('a non-Latin title still matches its video', () {
      expect(
        pickVideo(
          [c('mv', 'MUSIC_VIDEO_TYPE_OMV', '夜に駆ける', 'YOASOBI')],
          title: '夜に駆ける',
          artist: 'YOASOBI',
          excludeId: 'atv',
        ),
        'mv',
      );
    });

    test('a fully bracketed title falls back to the original title', () {
      expect(
        pickVideo(
          [c('mv', 'MUSIC_VIDEO_TYPE_OMV', '(Intro)', 'Arijit Singh')],
          title: '(Intro)',
          artist: 'Arijit Singh',
          excludeId: 'atv',
        ),
        'mv',
      );
    });

    test('an unclassified row is kept but ranks below UGC and OMV', () {
      final untyped = c('untyped', '', 'Kesariya', 'Arijit Singh');
      final ugc = c('ugc', 'MUSIC_VIDEO_TYPE_UGC', 'Kesariya', 'Arijit Singh');
      final omv = c('omv', 'MUSIC_VIDEO_TYPE_OMV', 'Kesariya', 'Arijit Singh');
      expect(
        pickVideo(
          [untyped, ugc],
          title: 'Kesariya',
          artist: 'Arijit Singh',
          excludeId: 'atv',
        ),
        'ugc',
      );
      expect(
        pickVideo(
          [untyped, omv],
          title: 'Kesariya',
          artist: 'Arijit Singh',
          excludeId: 'atv',
        ),
        'omv',
      );
      expect(
        pickVideo(
          [untyped],
          title: 'Kesariya',
          artist: 'Arijit Singh',
          excludeId: 'atv',
        ),
        'untyped',
      );
    });

    test("the song's own id is skipped even when it arrives unclassified", () {
      expect(
        pickVideo(
          [
            c('atv', '', 'Kesariya', 'Arijit Singh'),
            c('mv', 'MUSIC_VIDEO_TYPE_OMV', 'Kesariya', 'Arijit Singh'),
          ],
          title: 'Kesariya',
          artist: 'Arijit Singh',
          excludeId: 'atv',
        ),
        'mv',
      );
      // An unclassified echo of the song itself must not pass as its video.
      expect(
        pickVideo(
          [c('atv', '', 'Kesariya', 'Arijit Singh')],
          title: 'Kesariya',
          artist: 'Arijit Singh',
          excludeId: 'atv',
        ),
        isNull,
      );
    });

    test('a fan UGC upload is skipped even with a clean title', () {
      expect(
        pickVideo(
          [
            c('lofi', 'MUSIC_VIDEO_TYPE_UGC', 'Kesariya', 'Chillouts'),
            c('mv', 'MUSIC_VIDEO_TYPE_OMV', 'Kesariya', 'Arijit Singh'),
          ],
          title: 'Kesariya',
          artist: 'Arijit Singh',
          excludeId: 'atv',
        ),
        'mv',
      );
      expect(
        pickVideo(
          [c('lofi', 'MUSIC_VIDEO_TYPE_UGC', 'Kesariya', 'Chillouts')],
          title: 'Kesariya',
          artist: 'Arijit Singh',
          excludeId: 'atv',
        ),
        isNull,
      );
    });

    test('a lyric or audio upload is not the video', () {
      expect(
        pickVideo(
          [
            c('lyric', 'MUSIC_VIDEO_TYPE_OMV', 'Kesariya (Lyric Video)',
                'Arijit Singh'),
            c('mv', 'MUSIC_VIDEO_TYPE_OMV', 'Kesariya (Official Video)',
                'Arijit Singh'),
          ],
          title: 'Kesariya',
          artist: 'Arijit Singh',
          excludeId: 'atv',
        ),
        'mv',
      );
      expect(
        pickVideo(
          [c('audio', 'MUSIC_VIDEO_TYPE_OMV', 'Kesariya (Official Audio)',
              'Arijit Singh')],
          title: 'Kesariya',
          artist: 'Arijit Singh',
          excludeId: 'atv',
        ),
        isNull,
      );
    });

    test('an album name in brackets is not another version', () {
      // Live: the real video is catalogued as "Ek Din Pyaar (Tadipaar)" —
      // Tadipaar is the album, and it used to make the video look like a
      // different recording.
      expect(
        YouTubeMusicSearch.isSameSong(
          candidate: 'Ek Din Pyaar (Tadipaar)',
          wantTitle: 'Ek Din Pyaar',
          artist: 'MC Stan',
          channel: 'MC STAN',
          requireArtist: true,
          originalChannel: true,
          realVideo: true,
        ),
        isTrue,
      );
    });

    test('"Long Version" on the artist channel is the same video', () {
      // Live: Eminem's real video is "Stan (Long Version) (feat. Dido)".
      expect(
        YouTubeMusicSearch.isSameSong(
          candidate: 'Stan (Long Version) (feat. Dido)',
          wantTitle: 'Stan',
          artist: 'Eminem',
          channel: 'EminemMusic',
          requireArtist: true,
          originalChannel: true,
          realVideo: true,
        ),
        isTrue,
      );
    });

    test('stylised letters still name the artist', () {
      // Live: "MC STΔN - EK DIN PYAAR | TADIPAAR | 2K20" (Greek delta) is the
      // only original on plain YouTube.
      expect(
        YouTubeMusicSearch.isSameSong(
          candidate: 'MC STΔN - EK DIN PYAAR | TADIPAAR | 2K20',
          wantTitle: 'Ek Din Pyaar',
          artist: 'MC Stan',
          channel: 'MC STAN',
          requireArtist: true,
          originalChannel: true,
          realVideo: true,
        ),
        isTrue,
      );
    });

    test('the real video wins over its lyric uploads', () {
      // Live: Eminem's "Stan (Long Version)" is the real video; every other row
      // is a lyric channel.
      expect(
        pickVideo(
          [
            c('lyrics', 'MUSIC_VIDEO_TYPE_UGC', 'Eminem - Stan (Lyrics)',
                '7clouds'),
            c('mv', 'MUSIC_VIDEO_TYPE_OMV', 'Stan (Long Version) (feat. Dido)',
                'Eminem'),
          ],
          title: 'Stan',
          artist: 'Eminem',
          excludeId: 'atv',
        ),
        'mv',
      );
    });

    test('a fan reupload is not the video, even with a clean title', () {
      // A slowed/reverb version often carries the plain title and names the
      // artist; only YouTube's OMV tag or an own/label channel can stand for
      // the song.
      expect(
        pickVideo(
          [
            c('fan', 'MUSIC_VIDEO_TYPE_UGC',
                'Blinding Lights - The Weeknd', 'ButenkoDV'),
            c('mv', 'MUSIC_VIDEO_TYPE_OMV', 'Blinding Lights', 'The Weeknd'),
          ],
          title: 'Blinding Lights',
          artist: 'The Weeknd',
          excludeId: 'atv',
        ),
        'mv',
      );
      expect(
        pickVideo(
          [
            c('fan', 'MUSIC_VIDEO_TYPE_UGC',
                'Blinding Lights - The Weeknd', 'ButenkoDV'),
          ],
          title: 'Blinding Lights',
          artist: 'The Weeknd',
          excludeId: 'atv',
        ),
        isNull,
      );
    });
  });

  group('the real Falak Tak rows', () {
    const songTitle = 'Falak Tak (From "Tashan")';
    const songArtist = 'Vishal and Sheykhar, Udit Narayan & Mahalaxmi Iyer';
    const ownId = 'PfcwlfCm7fc';

    test('the official OMV wins when credits use "-" instead of "and"', () {
      expect(
        pickVideo(
          const [
            VideoCandidate(
              videoId: 'RHK3G4dvHIw',
              musicVideoType: 'MUSIC_VIDEO_TYPE_UGC',
              title: 'Falak Tak Chal Saath Mere',
              channel: 'Hindi Party Song',
            ),
            VideoCandidate(
              videoId: 'vr8RaNuWjWc',
              musicVideoType: 'MUSIC_VIDEO_TYPE_OMV',
              title: 'Falak Tak (From "Tashan")',
              channel: 'Vishal - Shekhar, Mahalakshmi Iyer & Udit Narayan',
            ),
          ],
          title: songTitle,
          artist: songArtist,
          excludeId: ownId,
        ),
        'vr8RaNuWjWc',
      );
    });

    test('the label upload beats a fan "Entertainment" reupload', () {
      Song row(String id, String channel) => Song(
            id: id,
            title:
                'Falak Tak Song | Tashan | Akshay Kumar, Kareena Kapoor, Udit Narayan, Mahalaxmi Iyer, Vishal-Shekhar',
            artist: channel,
            thumbnailUrl: '',
            duration: const Duration(minutes: 4),
            videoId: id,
            channel: channel,
          );
      final rows = [row('vr8RaNuWjWc', 'YRF'), row('mc69o7D-VXs', 'The House of Entertainment')];
      expect(
        pickPlain(
          rows,
          title: songTitle,
          artist: songArtist,
          excludeId: ownId,
        ),
        'vr8RaNuWjWc',
      );
      expect(
        pickPlain(
          [row('mc69o7D-VXs', 'The House of Entertainment')],
          title: songTitle,
          artist: songArtist,
          excludeId: ownId,
        ),
        isNull,
      );
    });
  });

  group('isSameSong', () {
    test('a title that only contains the wanted one is another song', () {
      expect(
        YouTubeMusicSearch.isSameSong(
          candidate: 'Stay With Me (Official Video)',
          wantTitle: 'Stay',
          artist: 'The Kid LAROI',
        ),
        isFalse,
      );
    });

    test('release suffixes, artist and featured artists are allowed', () {
      expect(
        YouTubeMusicSearch.isSameSong(
          candidate: 'The Weeknd - Blinding Lights (Official Video) feat. Zara',
          wantTitle: 'Blinding Lights',
          artist: 'The Weeknd',
        ),
        isTrue,
      );
    });

    test('slowed, lofi and remix uploads are rejected', () {
      for (final suffix in [
        '(Slowed + Reverb)',
        '(Lofi Mix)',
        '(Speed Up)',
        '(Remix)',
        '(Cover)',
        '- S L O W E D',
        '- R E V E R B',
        '(Remixed by DJ X)',
        '- Bass Boosted',
        '- Female Version',
        '- Chill Mix',
        '(Synthwave)',
      ]) {
        expect(
          YouTubeMusicSearch.isSameSong(
            candidate: 'Kesariya $suffix',
            wantTitle: 'Kesariya',
            artist: 'Arijit Singh',
          ),
          isFalse,
          reason: suffix,
        );
      }
    });

    test('a song whose own title holds a variant word still matches', () {
      expect(
        YouTubeMusicSearch.isSameSong(
          candidate: 'Cover Me (Official Video)',
          wantTitle: 'Cover Me',
          artist: 'Bruce Springsteen',
        ),
        isTrue,
      );
    });

    test('another creator version is rejected, the official one is not', () {
      // Live data: the real video is "Often (NSFW) (Official Video)" by
      // TheWeekndVEVO; the wrong one was "The Weeknd - Often (Ethan Swope
      // Version)" on the fan's own channel.
      expect(
        YouTubeMusicSearch.isSameSong(
          candidate: 'Often (NSFW) (Official Video)',
          wantTitle: 'Often',
          artist: 'The Weeknd',
          channel: 'TheWeekndVEVO',
          requireArtist: true,
        ),
        isTrue,
      );
      expect(
        YouTubeMusicSearch.isSameSong(
          candidate: 'The Weeknd - Often (Ethan Swope Version)',
          wantTitle: 'Often',
          artist: 'The Weeknd',
          channel: 'Ethan Swope',
          requireArtist: true,
        ),
        isFalse,
      );
    });

    test('an upload that never names the artist is not the song video', () {
      // Seen live: a fan upload titled only "Often" was a slowed remix.
      expect(
        YouTubeMusicSearch.isSameSong(
          candidate: 'Often',
          wantTitle: 'Often',
          artist: 'The Weeknd',
          channel: 'Chill Vibes',
          requireArtist: true,
        ),
        isFalse,
      );
      expect(
        YouTubeMusicSearch.isSameSong(
          candidate: 'The Weeknd - Often (Official Video)',
          wantTitle: 'Often',
          artist: 'The Weeknd',
          channel: 'TheWeekndVEVO',
          requireArtist: true,
        ),
        isTrue,
      );
    });

    test('a remix that names the original artist is still rejected', () {
      // Seen live: YouTube classifies "Kesariya (Synthwave)" by
      // "VDJ Fly & Arijit Singh" as an official music video.
      expect(
        YouTubeMusicSearch.isSameSong(
          candidate: 'Kesariya (Synthwave)',
          wantTitle: 'Kesariya (From "Brahmastra")',
          artist: 'Arijit Singh',
          channel: 'VDJ Fly & Arijit Singh',
        ),
        isFalse,
      );
    });

    test('a release suffix on the song itself is not a version marker', () {
      expect(
        YouTubeMusicSearch.isSameSong(
          candidate: 'Kesariya (From "Brahmastra")',
          wantTitle: 'Kesariya (From "Brahmastra")',
          artist: 'Arijit Singh',
        ),
        isTrue,
      );
    });

    test('a non-Latin title matches its upload', () {
      expect(
        YouTubeMusicSearch.isSameSong(
          candidate: '夜に駆ける - YOASOBI (Official Video)',
          wantTitle: '夜に駆ける',
          artist: 'YOASOBI',
        ),
        isTrue,
      );
    });
  });

  group('pickOfficialVideo on plain rows', () {
    Song v(String id, String title, String channel) => Song(
          id: id,
          title: title,
          artist: channel,
          thumbnailUrl: '',
          duration: const Duration(minutes: 4),
          videoId: id,
          channel: channel,
        );

    test('prefers the artist-matched upload over a cover', () {
      expect(
        pickPlain(
          [
            v('cover', 'Kesariya (Cover)', 'Raag Band'),
            v('official', 'Kesariya - Brahmastra | Arijit Singh',
                'Sony Music India'),
          ],
          title: 'Kesariya (From "Brahmastra")',
          artist: 'Arijit Singh',
          excludeId: 'atv',
        ),
        'official',
      );
    });

    test('skips Topic art tracks and the song itself', () {
      expect(
        pickPlain(
          [
            v('atv', 'Kesariya', 'Arijit Singh - Topic'),
            v('self', 'Kesariya', 'Arijit Singh'),
            v('mv', 'Kesariya', 'Sony Music India'),
          ],
          title: 'Kesariya',
          artist: 'Arijit Singh',
          excludeId: 'self',
        ),
        'mv',
      );
    });

    test('a label lyric upload is skipped for the real video', () {
      expect(
        pickPlain(
          [
            v('lyric', 'Kesariya - Official Lyric | Brahmastra',
                'Sony Music India'),
            v('mv', 'Kesariya - Brahmastra | Arijit Singh', 'Sony Music India'),
          ],
          title: 'Kesariya',
          artist: 'Arijit Singh',
          excludeId: 'atv',
        ),
        'mv',
      );
    });

    test('a fan reupload with the plain title is skipped', () {
      expect(
        pickPlain(
          [
            v('fan', 'Blinding Lights - The Weeknd', 'ButenkoDV'),
            v('real', 'The Weeknd - Blinding Lights (Official Video)',
                'The Weeknd'),
          ],
          title: 'Blinding Lights',
          artist: 'The Weeknd',
          excludeId: 'atv',
        ),
        'real',
      );
      expect(
        pickPlain(
          [v('fan', 'Blinding Lights - The Weeknd', 'ButenkoDV')],
          title: 'Blinding Lights',
          artist: 'The Weeknd',
          excludeId: 'atv',
        ),
        isNull,
      );
    });

    test('no title match returns null', () {
      expect(
        pickPlain(
          [v('other', 'Apna Bana Le', 'Sony Music India')],
          title: 'Kesariya',
          artist: 'Arijit Singh',
          excludeId: 'atv',
        ),
        isNull,
      );
    });
  });
}
