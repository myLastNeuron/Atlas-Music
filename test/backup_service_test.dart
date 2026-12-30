import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:atlas_music/models/playlist.dart';
import 'package:atlas_music/models/song.dart';
import 'package:atlas_music/screens/advanced_settings_screen.dart';
import 'package:atlas_music/services/backup_service.dart';
import 'package:atlas_music/services/storage_service.dart';
import 'package:atlas_music/services/theme_settings.dart';
import 'package:atlas_music/services/user_prefs.dart';

void main() {
  final song = Song(
    id: 'song-1',
    title: 'Midnight Drive',
    artist: 'Atlas',
    thumbnailUrl: 'https://example.com/a.jpg',
    duration: const Duration(seconds: 200),
    videoId: 'song-1',
    channel: 'Atlas Music',
  );

  Map<String, dynamic> backupJson() => {
        'app': 'atlas_music',
        'version': 1,
        'name': 'Ravi',
        'settings': {
          'themeMode': 'amoled',
          'artworkColor': true,
          'glassLevel': 0.8,
          'videoMode': true,
          'language': 'hindi',
          'genres': ['Pop'],
          'artists': ['Atlas'],
        },
        'likes': [
          song.toJson(),
          {'id': 'bad', 'duration': 'not-a-number'}
        ],
        'history': {
          'recentlyPlayed': [song.toJson()],
          'listeningStats': {
            'song-1': {'playCount': 3, 'totalMs': 600000},
            // Hand-edited values: JSON decimals must not reach recordListen's
            // `as int` casts, and missing fields must be filled in.
            'song-2': {
              'playCount': 3.0,
              'totalMs': 1000.5,
              'skipTimes': [1.5, 2]
            },
          },
          'searchHistory': ['atlas', 42],
        },
        'fetchedSongs': [
          {'song': song.toJson(), 'foundAt': '2026-01-01T00:00:00.000Z'},
        ],
        'playlists': [
          {
            'id': 'playlist-1',
            'name': 'Night Mix',
            // One malformed song must not drop the whole playlist.
            'songs': [
              song.toJson(),
              {'id': 'bad-song', 'duration': 'nope'}
            ],
            'createdAt': '2026-01-01T00:00:00.000Z',
            // Downloads never travel with a backup.
            'isDownloaded': true,
            'downloadedSongIds': ['song-1'],
            'isSystemManaged': false,
          },
          {
            'id': StorageService.downloadedPlaylistId,
            'name': 'Downloaded Music',
            'songs': [song.toJson()],
            'createdAt': '2026-01-01T00:00:00.000Z',
          },
          {
            'id': 'playlist-2',
            // Wrong types must not drop the playlist or the whole import.
            'name': 123,
            'description': {'x': 1},
            'thumbnailUrl': [],
            'source': 7,
            'songs': [],
            'createdAt': 'not-a-date',
          },
        ],
      };

  test('parse restores every supported field and drops downloads', () {
    final data = BackupService.instance.parse(jsonEncode(backupJson()));

    expect(data.name, 'Ravi');
    expect(data.themeMode, 'amoled');
    expect(data.artworkColor, isTrue);
    expect(data.glassLevel, 0.8);
    expect(data.videoMode, isTrue);
    expect(data.language, 'hindi');
    expect(data.genres, {'Pop'});
    expect(data.artists, {'Atlas'});

    // A malformed song is skipped instead of failing the whole restore.
    expect(data.likes.length, 1);
    expect(data.likes.single.id, 'song-1');
    expect(data.recentlyPlayed.single.id, 'song-1');
    expect(data.listeningStats['song-1']!['playCount'], 3);
    final edited = data.listeningStats['song-2']!;
    expect(edited['playCount'], 3);
    expect(edited['totalMs'], 1000);
    expect(edited['skipCount'], 0);
    expect(edited['lastPlayed'], 0);
    expect(edited['skipTimes'], [1, 2]);
    expect(data.searchHistory, ['atlas']);
    expect(data.fetchedSongs.single.song.id, 'song-1');

    // The hidden Downloaded Music playlist and all download state are ignored.
    expect(data.playlists.length, 2);
    final playlist = data.playlists.first;
    expect(playlist.name, 'Night Mix');
    expect(playlist.songs.length, 1);
    expect(playlist.songs.single.id, 'song-1');
    expect(playlist.isDownloaded, isFalse);
    expect(playlist.offlineSongIds, isEmpty);
    expect(playlist.isSystemManaged, isFalse);

    // A playlist with wrong-typed metadata survives with model defaults.
    final sanitized = data.playlists.last;
    expect(sanitized.name, 'Untitled');
    expect(sanitized.description, isNull);
    expect(sanitized.thumbnailUrl, isNull);
    expect(sanitized.source, isNull);
    expect(sanitized.createdAt.year, greaterThanOrEqualTo(2026));
  });

  test('parse keeps a song whose duration is a JSON decimal', () {
    // A file written by another tool may say 200.0; dropping the song would
    // silently lose a like/history entry on an otherwise "successful" import.
    final doubled = Map<String, dynamic>.from(song.toJson())
      ..['duration'] = 200.0;
    final data = BackupService.instance.parse(jsonEncode({
      'app': 'atlas_music',
      'version': 1,
      'likes': [doubled],
    }));

    expect(data.likes.single.id, 'song-1');
    expect(data.likes.single.duration, const Duration(seconds: 200));
  });

  test('parse keeps sensible defaults when the file has no settings', () {
    final data = BackupService.instance.parse(jsonEncode({
      'app': 'atlas_music',
      'version': 1,
    }));

    expect(data.name, isNull);
    expect(data.themeMode, 'grey');
    expect(data.glassLevel, 0.5);
    expect(data.language, 'all');
    expect(data.likes, isEmpty);
    expect(data.playlists, isEmpty);
  });

  test('parse rejects other files and broken JSON', () {
    expect(
      () => BackupService.instance.parse(jsonEncode({'app': 'other'})),
      throwsFormatException,
    );
    expect(
      () => BackupService.instance.parse('{not json'),
      throwsFormatException,
    );
  });

  testWidgets('scan flags and folder errors distinguish manual from startup',
      (tester) async {
    const channel = MethodChannel('atlas/permissions');
    final messenger = tester.binding.defaultBinaryMessenger;
    final calls = <MethodCall>[];
    var code = 'folder_access';
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      throw PlatformException(code: code);
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    final service = BackupService.instance;
    expect(await service.scanBackups(), isEmpty);
    for (final error in ['folder_access', 'cancelled']) {
      code = error;
      await expectLater(
        service.scanBackups(
          requestPermission: true,
          chooseNewFolder: error == 'cancelled',
        ),
        throwsA(isA<PlatformException>().having((e) => e.code, 'code', error)),
      );
    }
    expect(calls.map((call) => call.method), everyElement('scanBackupFiles'));
    expect(calls.map((call) => call.arguments), [
      {'requestPermission': false, 'chooseNewFolder': false},
      {'requestPermission': true, 'chooseNewFolder': false},
      {'requestPermission': true, 'chooseNewFolder': true},
    ]);
  });

  test('scan results keep valid backups once, newest first', () {
    final older = Map<String, dynamic>.from(backupJson())
      ..['name'] = 'Older'
      ..['exportedAt'] = '2026-01-01T00:00:00.000Z';
    final newer = Map<String, dynamic>.from(backupJson())
      ..['name'] = 'Newer'
      ..['exportedAt'] = '2026-02-01T00:00:00.000Z';

    final found = BackupService.instance.candidatesFromScan([
      {'name': 'old.json', 'modifiedAt': 1, 'content': jsonEncode(older)},
      {'name': 'broken.json', 'content': '{not json'},
      {
        'name': 'other.json',
        'content': jsonEncode({'app': 'other'})
      },
      {'name': 'new.json', 'content': jsonEncode(newer)},
      // The same file copied twice is shown once.
      {'name': 'copy.json', 'content': jsonEncode(newer)},
    ]);

    expect(found.length, 2);
    expect(found.first.fileName, 'new.json');
    expect(found.first.data.name, 'Newer');
    expect(found.last.data.name, 'Older');
  });

  test('parse keeps the format version', () {
    expect(
      BackupService.instance.parse(jsonEncode({'app': 'atlas_music'})).version,
      1,
    );
    expect(
      BackupService.instance
          .parse(jsonEncode({'app': 'atlas_music', 'version': 2}))
          .version,
      2,
    );
    // A junk version reads as the format this build knows.
    expect(
      BackupService.instance
          .parse(jsonEncode({'app': 'atlas_music', 'version': 'two'}))
          .version,
      1,
    );
  });

  test('parse drops a duplicated like and sanitises dismissals', () {
    final data = BackupService.instance.parse(jsonEncode({
      'app': 'atlas_music',
      'version': 1,
      // The same song twice cannot be un-liked in one tap.
      'likes': [song.toJson(), song.toJson()],
      'notInterested': {
        'song-1': {'at': 1.9, 'artist': 'Atlas'},
        'song-2': {'at': 2},
        'song-3': 'not-a-map',
        '': {'at': 3},
      },
    }));

    expect(data.likes.length, 1);
    expect(data.notInterested.keys, {'song-1', 'song-2'});
    expect(data.notInterested['song-1'], {'at': 1, 'artist': 'Atlas'});
    expect(data.notInterested['song-2']!['artist'], '');
    expect(data.notInterested['song-2']!['at'], 2);
  });

  test('parse keeps the export date, and the dialog shows it', () {
    final data = BackupService.instance.parse(jsonEncode({
      'app': 'atlas_music',
      'exportedAt': '2026-11-20T12:00:00.000Z',
    }));

    expect(data.exportedAt, DateTime.utc(2026, 11, 20, 12));
    final local = DateTime.utc(2026, 11, 20, 12).toLocal();
    expect(
      AdvancedSettingsScreen.describeBackup(data),
      contains('Exported ${local.day} Nov ${local.year}'),
    );

    // A date nobody can read says nothing instead of inventing one.
    final junk = BackupService.instance
        .parse(jsonEncode({'app': 'atlas_music', 'exportedAt': 'someday'}));
    expect(junk.exportedAt, isNull);
    expect(
      AdvancedSettingsScreen.describeBackup(junk),
      isNot(contains('Exported')),
    );
  });

  test('parse keeps a playlist cover only when the file still exists', () {
    final dir = Directory.systemTemp.createTempSync('atlas_backup_test');
    final cover = File('${dir.path}/cover.png')..writeAsBytesSync(const [0]);
    Map<String, dynamic> withCover(String? path) => {
          'app': 'atlas_music',
          'version': 1,
          'playlists': [
            {
              'id': 'p1',
              'name': 'Night Mix',
              'songs': [song.toJson()],
              'createdAt': '2026-01-01T00:00:00.000Z',
              'coverPath': path,
            },
          ],
        };

    expect(
      BackupService.instance
          .parse(jsonEncode(withCover(cover.path)))
          .playlists
          .single
          .coverPath,
      cover.path,
    );
    expect(
      BackupService.instance
          .parse(jsonEncode(withCover('/nowhere/cover.png')))
          .playlists
          .single
          .coverPath,
      isNull,
    );
    dir.deleteSync(recursive: true);
  });

  group('apply', () {
    setUp(() {
      TestWidgetsFlutterBinding.ensureInitialized();
      SharedPreferences.setMockInitialValues({});
    });

    test('a backup without a name keeps the current one', () async {
      final prefs = UserPrefs();
      await prefs.setName('Keeper');

      await BackupService.instance.apply(
        BackupService.instance.parse(jsonEncode({'app': 'atlas_music'})),
        theme: ThemeSettings(),
      );

      expect(await prefs.getName(), 'Keeper');
    });

    test('a backup with a name replaces it', () async {
      final prefs = UserPrefs();
      await prefs.setName('Old');

      await BackupService.instance.apply(
        BackupService.instance
            .parse(jsonEncode({'app': 'atlas_music', 'name': 'Ravi'})),
        theme: ThemeSettings(),
      );

      expect(await prefs.getName(), 'Ravi');
    });

    test('restore enforces the history and search caps', () async {
      final storage = StorageService();
      final history = [
        for (var i = 0; i < 60; i++)
          Song(
            id: 'h$i',
            title: 'Song $i',
            artist: 'Atlas',
            thumbnailUrl: '',
            duration: const Duration(seconds: 100),
          ),
      ];
      final searches = [for (var i = 0; i < 30; i++) 'query $i'];

      await BackupService.instance.apply(
        BackupData(recentlyPlayed: history, searchHistory: searches),
        theme: ThemeSettings(),
      );

      expect((await storage.getRecentlyPlayed()).length,
          StorageService.recentlyPlayedLimit);
      expect((await storage.getSearchHistory()).length,
          StorageService.searchHistoryLimit);
      // The oldest entries are the ones dropped: newest-first is preserved.
      expect((await storage.getRecentlyPlayed()).first.id, 'h0');
    });

    test('a restored like clears the dismissal the file also carried',
        () async {
      final storage = StorageService();

      await BackupService.instance.apply(
        BackupData(
          likes: [song],
          notInterested: {
            song.id: {'at': 1, 'artist': 'Atlas'},
          },
        ),
        theme: ThemeSettings(),
      );

      expect((await storage.getLikedSongs()).single.id, song.id);
      expect(await storage.getNotInterested(), isEmpty);
    });

    test('restore rebuilds a playlist offline set from this phone', () async {
      final storage = StorageService();
      final offline = Song(
        id: 'song-2',
        title: 'Still Here',
        artist: 'Atlas',
        thumbnailUrl: '',
        duration: const Duration(seconds: 120),
      );
      // The audio was cached in this install before the restore.
      await storage.addDownloadedSong(offline);
      final playlist = Playlist(
        id: 'p1',
        name: 'Night Mix',
        createdAt: DateTime.utc(2026, 1, 1),
        songs: [offline, song],
      );

      await BackupService.instance.apply(
        BackupData(playlists: [playlist]),
        theme: ThemeSettings(),
      );

      final restored = (await storage.getPlaylists()).single;
      expect(restored.offlineSongIds, {offline.id});
      expect(restored.isDownloaded, isFalse); // one of the two is online-only

      // Deleting the playlist takes its audio with it, as it does when the
      // download was made in this install.
      expect(await storage.deletePlaylist('p1'), isTrue);
      expect(await storage.getDownloadedSongs(), isEmpty);
    });

    test('a fully downloaded playlist restores as downloaded', () async {
      final storage = StorageService();
      await storage.addDownloadedSong(song);
      final playlist = Playlist(
        id: 'p2',
        name: 'All Offline',
        createdAt: DateTime.utc(2026, 1, 1),
        songs: [song],
      );

      await BackupService.instance.apply(
        BackupData(playlists: [playlist]),
        theme: ThemeSettings(),
      );

      final restored = (await storage.getPlaylists()).single;
      expect(restored.isDownloaded, isTrue);
      expect(restored.offlineSongIds, {song.id});
    });

    test('a restore on a phone with no downloads stays online-only', () async {
      final storage = StorageService();
      final playlist = Playlist(
        id: 'p3',
        name: 'New Phone',
        createdAt: DateTime.utc(2026, 1, 1),
        songs: [song],
      );

      await BackupService.instance.apply(
        BackupData(playlists: [playlist]),
        theme: ThemeSettings(),
      );

      final restored = (await storage.getPlaylists()).single;
      expect(restored.offlineSongIds, isEmpty);
      expect(restored.isDownloaded, isFalse);
    });

    test('a failed restore rolls the previous library and name back', () async {
      final storage = StorageService();
      final prefs = UserPrefs();
      await prefs.setName('Keeper');
      await storage.replaceLikedSongs([song]);
      await storage.replacePlaylists([
        Playlist(
          id: 'keep-me',
          name: 'Keep Me',
          createdAt: DateTime.utc(2026, 1, 1),
          songs: [song],
        ),
      ]);

      // jsonEncode cannot write this stats value, so the restore fails after
      // it has already replaced likes and playlists.
      const broken = BackupData(
        name: 'Broken',
        listeningStats: {
          'song-1': {'value': Object()},
        },
      );

      await expectLater(
        BackupService.instance.apply(broken, theme: ThemeSettings()),
        throwsA(anything),
      );

      expect((await storage.getLikedSongs()).single.id, song.id);
      expect((await storage.getPlaylists()).single.id, 'keep-me');
      expect(await prefs.getName(), 'Keeper');
    });
  });

  group('saveSnapshot', () {
    setUp(() {
      TestWidgetsFlutterBinding.ensureInitialized();
      SharedPreferences.setMockInitialValues({});
    });

    test('unreadable likes cannot overwrite the previous snapshot', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      const channel = MethodChannel('atlas/permissions');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final writes = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        writes.add(call.arguments['content'] as String);
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      Future<bool> save() => BackupService.instance.saveSnapshot(
            theme: ThemeSettings(),
            glass: null,
            canWrite: () => true,
          );
      await StorageService().replaceLikedSongs([song]);
      expect(await save(), isTrue);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('liked_songs', '[{');
      expect(await save(), isFalse);
      expect(BackupService.instance.parse(writes.single).likes.single.id, song.id);
      expect(await StorageService().getLikedSongs(), isEmpty);

      await StorageService().replaceLikedSongs([]);
      expect(await save(), isTrue);
      expect(BackupService.instance.parse(writes.last).likes, isEmpty);
    });

    test('saves restore-compatible content without permission prompts',
        () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      const channel = MethodChannel('atlas/permissions');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return call.method == 'saveSnapshot' ? true : false;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      final prefs = UserPrefs();
      await prefs.setName('Ravi');
      await prefs.setVideoMode(true);
      await prefs.setLanguage(MusicLanguage.hindi);
      await prefs.setGenres({'Pop'});
      await prefs.setArtists({'Atlas'});
      await StorageService().replaceLikedSongs([song]);

      final service = BackupService.instance;
      final saved = await service.saveSnapshot(
        theme: ThemeSettings(),
        glass: null,
        canWrite: () => true,
      );
      debugDefaultTargetPlatformOverride = null;

      expect(saved, isTrue);
      expect(calls.map((call) => call.method), ['saveSnapshot']);
      final args = Map<String, dynamic>.from(calls.single.arguments as Map);
      expect(args.keys, ['content']);
      final backup = service.parse(args['content'] as String);
      expect(backup.name, 'Ravi');
      expect(backup.themeMode, 'grey');
      expect(backup.glassLevel, 0.5);
      expect(backup.videoMode, isTrue);
      expect(backup.language, 'hindi');
      expect(backup.genres, {'Pop'});
      expect(backup.artists, {'Atlas'});
      expect(backup.likes.single.id, song.id);

      // Turning snapshots off skips the native write right before saving.
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final skipped = await service.saveSnapshot(
        theme: ThemeSettings(),
        glass: null,
        canWrite: () => false,
      );
      debugDefaultTargetPlatformOverride = null;
      expect(skipped, isFalse);
      expect(calls.length, 1);
    });

    test('skips while a restore is applying', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      const channel = MethodChannel('atlas/permissions');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      var saves = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'saveSnapshot') saves++;
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      final service = BackupService.instance;
      final applying = service.apply(
        const BackupData(name: 'Ravi'),
        theme: ThemeSettings(),
      );
      final saved = await service.saveSnapshot(
        theme: ThemeSettings(),
        glass: null,
        canWrite: () => true,
      );
      await applying;
      debugDefaultTargetPlatformOverride = null;

      expect(saved, isFalse);
      expect(saves, 0);
    });

    test('rethrows snapshot_conflict and treats other platform errors as failed',
        () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      const channel = MethodChannel('atlas/permissions');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      var code = 'snapshot_conflict';
      messenger.setMockMethodCallHandler(channel, (call) async {
        throw PlatformException(code: code);
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      final service = BackupService.instance;
      await expectLater(
        service.saveSnapshot(
          theme: ThemeSettings(),
          glass: null,
          canWrite: () => true,
        ),
        throwsA(isA<PlatformException>().having(
          (e) => e.code,
          'code',
          'snapshot_conflict',
        )),
      );

      code = 'io_error';
      final saved = await service.saveSnapshot(
        theme: ThemeSettings(),
        glass: null,
        canWrite: () => true,
      );
      expect(saved, isFalse);
    });

    test('requestSnapshotPermission reuses the export permission', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      const channel = MethodChannel('atlas/permissions');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      final granted =
          await BackupService.instance.requestSnapshotPermission();
      debugDefaultTargetPlatformOverride = null;

      expect(granted, isTrue);
      expect(calls.map((call) => call.method), ['requestStoragePermission']);
    });
  });

  group('export', () {
    setUp(() {
      TestWidgetsFlutterBinding.ensureInitialized();
      SharedPreferences.setMockInitialValues({});
    });

    test('an absent platform bridge reads as unsupported, not as a failure',
        () async {
      final result = await BackupService.instance.export(
        name: 'Ravi',
        theme: ThemeSettings(),
        glass: null,
        videoMode: false,
        language: 'all',
        genres: const {},
        artists: const {},
      );

      // Tests run on the host VM, so the Android channel does not exist. The
      // user-facing message depends on this being its own outcome.
      expect(result.outcome, ExportOutcome.unsupported);
      expect(result.fileName, isNull);
    });
  });
}
