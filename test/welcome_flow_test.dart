import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:atlas_music/models/playlist.dart';
import 'package:atlas_music/models/song.dart';
import 'package:atlas_music/services/audio_service.dart';
import 'package:atlas_music/services/backup_service.dart';
import 'package:atlas_music/services/user_prefs.dart';
import 'package:atlas_music/widgets/floating_glass_nav.dart';
import 'package:atlas_music/widgets/liquid_background.dart';
import 'package:atlas_music/screens/home_screen.dart';
import 'package:atlas_music/screens/library_screen.dart';
import 'package:atlas_music/screens/onboarding_screen.dart';
import 'package:atlas_music/screens/podcasts_screen.dart';
import 'package:atlas_music/screens/profile_screen.dart';
import 'package:atlas_music/screens/search_screen.dart';
import 'package:atlas_music/screens/song_collection_screen.dart';
import 'package:atlas_music/screens/welcome_flow.dart';

void main() {
  test('name persists locally', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = UserPrefs();
    expect(await prefs.getName(), isNull);
    await prefs.setName('  Ada  ');
    expect(await prefs.getName(), 'Ada');
    await prefs.clearName();
    expect(await prefs.getName(), isNull);
  });

  test('legacy stock profile avatars are removed', () async {
    SharedPreferences.setMockInitialValues({
      'user_avatar': 'https://i.pravatar.cc/150?img=5',
    });
    expect(await UserPrefs().getAvatar(), isNull);
    final stored = await SharedPreferences.getInstance();
    expect(stored.getString('user_avatar'), isNull);
  });

  testWidgets('onboarding shows prompt + glass input + continue',
      (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: OnboardingContent(onContinue: _noop),
        ),
      ),
    );
    expect(find.text("What's your name?"), findsOneWidget);
    expect(find.byKey(const ValueKey('name_input')), findsOneWidget);
    expect(find.byKey(const ValueKey('name_continue')), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('name_input')), 'Ada');
    expect(find.text('Ada'), findsOneWidget);
  });

  testWidgets('onboarding shows detected backups and restores the chosen one',
      (tester) async {
    final song = Song(
      id: 'song-1',
      title: 'Midnight Drive',
      artist: 'Atlas',
      thumbnailUrl: '',
      duration: const Duration(seconds: 200),
    );
    BackupCandidate candidate(String name, String exportedAt) =>
        BackupCandidate(
          fileName: '$name.json',
          data: BackupData(
            name: name,
            exportedAt: DateTime.parse(exportedAt),
            likes: [song],
            playlists: [
              Playlist(
                id: 'p-$name',
                name: 'Night Mix',
                songs: [song],
                createdAt: DateTime.utc(2026, 1, 1),
              ),
            ],
          ),
        );
    final older = candidate('Older', '2026-01-01T00:00:00.000Z');
    final newer = candidate('Newer', '2026-02-01T00:00:00.000Z');
    BackupCandidate? restored;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: OnboardingContent(
            onContinue: _noop,
            scanBackups: () async => [newer, older],
            onRestore: (chosen, _) async {
              restored = chosen;
              return true;
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('backup_detected')), findsOneWidget);
    expect(find.text('2 previous backups detected'), findsOneWidget);
    expect(find.text('Newer'), findsOneWidget);
    expect(find.text('Older'), findsOneWidget);
    expect(find.textContaining('1 liked songs'), findsWidgets);

    await tester.tap(find.text('Older'));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('restore_backup')));
    await tester.pumpAndSettle();

    expect(restored, same(older));
  });

  testWidgets('onboarding find button scans on tap and shows the backup',
      (tester) async {
    var autoScans = 0;
    var findScans = 0;
    final backup = BackupCandidate(
      fileName: 'atlas-backup.json',
      data: BackupData(name: 'Ravi'),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: OnboardingContent(
            onContinue: _noop,
            scanBackups: () async {
              autoScans++;
              return const [];
            },
            findBackups: () async {
              findScans++;
              return [backup];
            },
            onRestore: (_, __) async => true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    // Startup scan is silent and the permission-asking scan waits for a tap.
    expect(autoScans, 1);
    expect(findScans, 0);
    expect(find.byKey(const ValueKey('backup_detected')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('find_backups')));
    await tester.pumpAndSettle();

    expect(findScans, 1);
    expect(find.byKey(const ValueKey('backup_detected')), findsOneWidget);
    expect(find.text('Ravi'), findsOneWidget);
  });

  BackupCandidate candidate(String name) =>
      BackupCandidate(fileName: '$name.json', data: BackupData(name: name));

  testWidgets('late startup scan preserves manual results and selection',
      (tester) async {
    final startup = Completer<List<BackupCandidate>>();
    final manual = Completer<List<BackupCandidate>>();
    final second = candidate('Second');
    BackupCandidate? restored;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: OnboardingContent(
          onContinue: _noop,
          scanBackups: () => startup.future,
          findBackups: () => manual.future,
          onRestore: (chosen, _) async {
            restored = chosen;
            return true;
          },
        ),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('find_backups')));
    await tester.pump();
    manual.complete([candidate('First'), second]);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Second'));
    await tester.pump();
    startup.complete([candidate('Late')]);
    await tester.pumpAndSettle();
    expect(find.text('Late'), findsNothing);
    expect(find.text('First'), findsOneWidget);
    expect(find.text('Second'), findsOneWidget);
    final restore = find.byKey(const ValueKey('restore_backup'));
    await tester.ensureVisible(restore);
    await tester.tap(restore);
    await tester.pumpAndSettle();
    expect(restored, same(second));
  });

  testWidgets('file picker previews before restore and cancellation keeps preview',
      (tester) async {
    BackupData? picked = const BackupData(name: 'Picked');
    BackupData? restored;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: OnboardingContent(
          onContinue: _noop,
          scanBackups: () async => [candidate('Detected')],
          pickBackup: () async => picked,
          onRestore: (chosen, _) async {
            restored = chosen.data;
            return true;
          },
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Detected'), findsOneWidget);
    final choose = find.text('Choose backup file');
    await tester.ensureVisible(choose);
    await tester.tap(choose);
    await tester.pumpAndSettle();
    expect(find.text('Picked'), findsOneWidget);
    picked = null;
    await tester.tap(choose);
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsNothing);
    expect(find.text('Picked'), findsOneWidget);
    expect(restored, isNull);
    final restore = find.byKey(const ValueKey('restore_backup'));
    await tester.ensureVisible(restore);
    await tester.tap(restore);
    await tester.pumpAndSettle();
    expect(restored?.name, 'Picked');
  });

  testWidgets('change folder recovers from empty and inaccessible folders',
      (tester) async {
    var changes = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: OnboardingContent(
          onContinue: _noop,
          findBackups: () async => [],
          changeFolder: () async {
            changes++;
            if (changes == 1) throw PlatformException(code: 'folder_access');
            if (changes == 2) return [candidate('Folder B')];
            throw PlatformException(code: 'cancelled');
          },
          onRestore: (_, __) async => true,
        ),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Search folder'));
    await tester.pumpAndSettle();
    expect(find.text('No Atlas backups found there.'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    final change = find.text('Change folder');
    await tester.tap(change);
    await tester.pumpAndSettle();
    expect(find.textContaining('Cannot access'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    await tester.tap(change);
    await tester.pumpAndSettle();
    expect(find.text('Folder B'), findsOneWidget);
    await tester.ensureVisible(change);
    await tester.tap(change);
    await tester.pumpAndSettle();
    expect(changes, 3);
    expect(find.byType(SnackBar), findsNothing);
    expect(find.text('Folder B'), findsOneWidget);
  });

  testWidgets('continue as new user leaves the backup and resumes onboarding',
      (tester) async {
    var scans = 0;
    var restores = 0;
    String? continued;
    const backup = BackupCandidate(
      fileName: 'atlas-backup.json',
      data: BackupData(name: 'Ravi'),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: OnboardingContent(
            onContinue: (name) => continued = name,
            scanBackups: () async {
              scans++;
              return [backup];
            },
            onRestore: (_, __) async {
              restores++;
              return true;
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('continue_new_user')));
    await tester.pump();

    expect(find.byKey(const ValueKey('backup_detected')), findsNothing);
    expect(restores, 0);

    await tester.enterText(find.byKey(const ValueKey('name_input')), 'Ada');
    await tester.tap(find.byKey(const ValueKey('name_continue')));
    await tester.pump();
    expect(continued, 'Ada');
    // Dismissing is not a delete: the scan ran once and the file is untouched.
    expect(scans, 1);
  });

  testWidgets('floating nav has 5 tabs with Podcasts between Search and Library',
      (tester) async {
    int tapped = -1;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: const SizedBox.shrink(),
          bottomNavigationBar: FloatingGlassNav(
            currentIndex: 0,
            onTap: (i) => tapped = i,
          ),
        ),
      ),
    );
    expect(find.byKey(const ValueKey('nav_0')), findsOneWidget);
    expect(find.byKey(const ValueKey('nav_4')), findsOneWidget);
    expect(find.byKey(const ValueKey('nav_5')), findsNothing);
    for (final label in ['Home', 'Search', 'Podcasts', 'Library', 'Profile']) {
      expect(find.text(label), findsOneWidget);
    }
    double x(int i) => tester.getCenter(find.byKey(ValueKey('nav_$i'))).dx;
    expect(x(1), lessThan(x(2)));
    expect(x(2), lessThan(x(3)));
    await tester.tap(find.byKey(const ValueKey('nav_2')));
    expect(tapped, 2);
  });

  testWidgets('floating nav keeps all five labels readable on a narrow phone',
      (tester) async {
    tester.view.physicalSize = const Size(640, 1280);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: const SizedBox.shrink(),
          bottomNavigationBar: FloatingGlassNav(
            currentIndex: 2,
            onTap: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    const labels = ['Home', 'Search', 'Podcasts', 'Library', 'Profile'];
    for (var i = 0; i < labels.length; i++) {
      final slot = tester.getRect(find.byKey(ValueKey('nav_$i')));
      final text = tester.getRect(find.text(labels[i]));
      expect(text.left, greaterThanOrEqualTo(slot.left),
          reason: '${labels[i]} stays inside its tab');
      expect(text.right, lessThanOrEqualTo(slot.right),
          reason: '${labels[i]} stays inside its tab');
      expect(text.width, greaterThan(0), reason: '${labels[i]} is visible');
    }
  });

  testWidgets('floating nav exposes button role and selected state',
      (tester) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: const SizedBox.shrink(),
          bottomNavigationBar: FloatingGlassNav(
            currentIndex: 2,
            onTap: (_) {},
          ),
        ),
      ),
    );
    expect(
      tester.getSemantics(find.byKey(const ValueKey('nav_2'))),
      isSemantics(
        label: 'Podcasts',
        isButton: true,
        isSelected: true,
        hasTapAction: true,
      ),
    );
    expect(
      tester.getSemantics(find.byKey(const ValueKey('nav_0'))),
      isSemantics(
        label: 'Home',
        isButton: true,
        isSelected: false,
        hasTapAction: true,
      ),
    );
    semantics.dispose();
  });

  testWidgets('podcast collection plays with podcast origin and hour length',
      (tester) async {
    final audio = _RecordingAudio();
    final episode = Song(
      id: 'ep-1',
      title: 'Long Episode',
      artist: 'Host',
      thumbnailUrl: '',
      duration: const Duration(hours: 1, minutes: 12, seconds: 33),
      isPodcast: true,
    );
    final second = Song(
      id: 'ep-2',
      title: 'Second Episode',
      artist: 'Host',
      thumbnailUrl: '',
      duration: const Duration(minutes: 45),
      isPodcast: true,
    );
    await tester.pumpWidget(
      ChangeNotifierProvider<AudioPlayerService>.value(
        value: audio,
        child: MaterialApp(
          home: SongCollectionScreen(
            title: 'My Show',
            listKey: 'creator_list',
            emptyIcon: Icons.podcasts,
            emptyTitle: 'No episodes found',
            emptyHint: 'No playable episodes right now.',
            reloadOnStorage: false,
            queueOrigin: 'podcast',
            load: () async => [episode, second],
            trailing: (s, i, queue) => const SizedBox.shrink(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('1:12:33'), findsOneWidget);
    expect(find.text('45:00'), findsOneWidget);
    await tester.tap(find.text('Long Episode'));
    await tester.pumpAndSettle();
    expect(audio.lastOrigin, 'podcast');
    expect(audio.lastQueue?.map((s) => s.id), ['ep-1', 'ep-2']);
  });

  testWidgets('main navigation lazily builds Podcasts and keeps tab state',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    PackageInfo.setMockInitialValues(
      appName: 'Atlas Music',
      packageName: 'com.atlas.music.atlas_music',
      version: '1.0.0',
      buildNumber: '1',
      buildSignature: '',
    );
    final audio = _RecordingAudio();
    await tester.pumpWidget(
      ChangeNotifierProvider<AudioPlayerService>.value(
        value: audio,
        child: const MaterialApp(home: MainNavigation(userName: 'Ada')),
      ),
    );
    await tester.pump();

    // IndexedStack mounts the other tabs, but Podcasts waits for its first tap.
    expect(find.byType(HomeScreen, skipOffstage: false), findsOneWidget);
    expect(find.byType(SearchScreen, skipOffstage: false), findsOneWidget);
    expect(find.byType(LibraryScreen, skipOffstage: false), findsOneWidget);
    expect(find.byType(ProfileScreen, skipOffstage: false), findsOneWidget);
    expect(find.byType(PodcastsScreen, skipOffstage: false), findsNothing);

    final homeState =
        tester.state(find.byType(HomeScreen, skipOffstage: false));
    final searchState =
        tester.state(find.byType(SearchScreen, skipOffstage: false));
    final libraryState =
        tester.state(find.byType(LibraryScreen, skipOffstage: false));
    final profileState =
        tester.state(find.byType(ProfileScreen, skipOffstage: false));

    // Leave a draft in Search before Podcasts is opened for the first time.
    await tester.tap(find.byKey(const ValueKey('nav_1')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    await tester.enterText(
        find.descendant(
            of: find.byType(SearchScreen), matching: find.byType(TextField)),
        'music draft');
    await tester.pump();

    await tester.tap(find.byKey(const ValueKey('nav_2')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byType(PodcastsScreen), findsOneWidget);
    expect(tester.state(find.byType(HomeScreen, skipOffstage: false)),
        same(homeState));
    expect(tester.state(find.byType(SearchScreen, skipOffstage: false)),
        same(searchState));
    expect(tester.state(find.byType(LibraryScreen, skipOffstage: false)),
        same(libraryState));
    expect(tester.state(find.byType(ProfileScreen, skipOffstage: false)),
        same(profileState));

    final podcastState = tester.state(find.byType(PodcastsScreen));
    await tester.enterText(
        find.descendant(
            of: find.byType(PodcastsScreen), matching: find.byType(TextField)),
        'draft episode');
    await tester.pump();

    // Away and back: Podcasts keeps its unsubmitted text and State instance.
    await tester.tap(find.byKey(const ValueKey('nav_0')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byType(PodcastsScreen), findsNothing);
    expect(find.byType(PodcastsScreen, skipOffstage: false), findsOneWidget);
    expect(tester.state(find.byType(PodcastsScreen, skipOffstage: false)),
        same(podcastState));

    await tester.tap(find.byKey(const ValueKey('nav_1')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(
        tester
            .widget<TextField>(find.descendant(
                of: find.byType(SearchScreen),
                matching: find.byType(TextField)))
            .controller
            ?.text,
        'music draft');
    expect(tester.state(find.byType(SearchScreen, skipOffstage: false)),
        same(searchState));

    await tester.tap(find.byKey(const ValueKey('nav_3')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byType(LibraryScreen), findsOneWidget);
    expect(tester.state(find.byType(LibraryScreen, skipOffstage: false)),
        same(libraryState));

    await tester.tap(find.byKey(const ValueKey('nav_4')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byType(ProfileScreen), findsOneWidget);
    expect(tester.state(find.byType(ProfileScreen, skipOffstage: false)),
        same(profileState));

    await tester.tap(find.byKey(const ValueKey('nav_2')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(tester.state(find.byType(PodcastsScreen)), same(podcastState));
    expect(
        tester
            .widget<TextField>(find.descendant(
                of: find.byType(PodcastsScreen),
                matching: find.byType(TextField)))
            .controller
            ?.text,
        'draft episode');

    // Flush offline fetch failures before the test ends.
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    // Unmount explicitly: dispose must remove its audio listener without
    // looking up the Provider from a deactivated element.
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);
    await tester.pump();
  });

  testWidgets('glass panel renders child without overflow on small phone',
      (tester) async {
    tester.view.physicalSize = const Size(720, 1280);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      const MaterialApp(
        home: LiquidBackground(
          child: Scaffold(
            backgroundColor: Colors.transparent,
            body: SingleChildScrollView(
              child: GlassPanel(
                radius: 28,
                padding: EdgeInsets.all(16),
                child: SizedBox(height: 200, child: Text('hero')),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
}

void _noop(String _) {}

class _RecordingAudio extends ChangeNotifier implements AudioPlayerService {
  String? lastOrigin;
  List<Song>? lastQueue;

  @override
  Song? get currentSong => null;

  @override
  bool get isLoading => false;

  @override
  List<Song> get queue => const [];

  @override
  bool isCurrent(Song song) => false;

  @override
  void clearSleepStop() {}

  @override
  Future<bool> playSong(Song song,
      {List<Song>? queue,
      int? index,
      bool autoplayOnEnd = true,
      String? queueOrigin,
      bool forceReload = false}) async {
    lastOrigin = queueOrigin;
    lastQueue = queue;
    return true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
