import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:atlas_music/models/playlist.dart';
import 'package:atlas_music/models/song.dart';
import 'package:atlas_music/services/backup_service.dart';
import 'package:atlas_music/services/user_prefs.dart';
import 'package:atlas_music/widgets/floating_glass_nav.dart';
import 'package:atlas_music/widgets/liquid_background.dart';
import 'package:atlas_music/screens/onboarding_screen.dart';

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

  testWidgets('floating nav has 4 tabs with active glow', (tester) async {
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
    expect(find.byKey(const ValueKey('nav_3')), findsOneWidget);
    expect(find.text('Home'), findsOneWidget);
    expect(find.text('Profile'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('nav_2')));
    expect(tapped, 2);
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
