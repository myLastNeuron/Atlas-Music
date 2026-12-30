import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart' show LoopMode;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:atlas_music/models/song.dart';
import 'package:atlas_music/screens/player_screen.dart';
import 'package:atlas_music/services/audio_service.dart';
import 'package:atlas_music/services/theme_settings.dart';
import 'package:atlas_music/widgets/whats_next_sheet.dart';

// Podcasts get 15s back / 30s ahead around Next up instead of Lyrics and
// Download; music keeps the original row.
void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    PlayerScreen.openCount = 0;
  });

  testWidgets('music keeps Lyrics and Download, no seek controls',
      (tester) async {
    final audio = _FakeAudio(_song(isPodcast: false));
    addTearDown(audio.dispose);
    await _pump(tester, audio);

    expect(find.byKey(const ValueKey('player_lyrics')), findsOneWidget);
    expect(find.byKey(const ValueKey('player_seek_back')), findsNothing);
    expect(find.byKey(const ValueKey('player_seek_ahead')), findsNothing);
    expect(find.text('Lyrics'), findsOneWidget);
    expect(find.text('Download'), findsOneWidget);
  });

  testWidgets('podcast replaces Lyrics/Download with clamped 15s/30s controls',
      (tester) async {
    final audio = _FakeAudio(_song(isPodcast: true));
    audio.positionValue = const Duration(seconds: 5);
    addTearDown(audio.dispose);
    await _pump(tester, audio);

    expect(find.byKey(const ValueKey('player_lyrics')), findsNothing);
    expect(find.byKey(const ValueKey('player_seek_back')), findsOneWidget);
    expect(find.byKey(const ValueKey('player_seek_ahead')), findsOneWidget);
    expect(find.text('Next up'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('player_seek_back')));
    await tester.pump();
    expect(audio.seeks, [Duration.zero]);

    audio.positionValue = const Duration(seconds: 90);
    await tester.tap(find.byKey(const ValueKey('player_seek_ahead')));
    await tester.pump();
    expect(audio.seeks.last, const Duration(seconds: 100));

    audio.positionValue = const Duration(seconds: 20);
    await tester.tap(find.byKey(const ValueKey('player_seek_ahead')));
    await tester.pump();
    expect(audio.seeks.last, const Duration(seconds: 50));
  });

  testWidgets('podcast seek controls do nothing while duration is unknown',
      (tester) async {
    final audio = _FakeAudio(_song(isPodcast: true));
    audio.durationValue = Duration.zero;
    addTearDown(audio.dispose);
    await _pump(tester, audio);

    await tester.tap(find.byKey(const ValueKey('player_seek_back')));
    await tester.tap(find.byKey(const ValueKey('player_seek_ahead')));
    await tester.pump();
    expect(audio.seeks, isEmpty);
  });

  testWidgets('player clock formats hour-plus durations as h:mm:ss',
      (tester) async {
    final audio = _FakeAudio(_song(isPodcast: true));
    audio.durationValue = const Duration(hours: 1, minutes: 5);
    addTearDown(audio.dispose);
    await _pump(tester, audio);

    expect(find.text('1:05:00'), findsOneWidget);
  });

  testWidgets("podcast What's Next hides music-only Rethink", (tester) async {
    final podcastAudio = _FakeAudio(_song(isPodcast: true));
    addTearDown(podcastAudio.dispose);
    await _pumpSheet(tester, podcastAudio);
    expect(find.byKey(const ValueKey('whats_next_rethink')), findsNothing);
    expect(find.textContaining('Rethink builds'), findsNothing);

    final musicAudio = _FakeAudio(_song(isPodcast: false));
    addTearDown(musicAudio.dispose);
    await _pumpSheet(tester, musicAudio);
    expect(find.byKey(const ValueKey('whats_next_rethink')), findsOneWidget);
  });
}

Song _song({required bool isPodcast}) => Song(
      id: isPodcast ? 'ep-1' : 'song-1',
      title: isPodcast ? 'Episode 1' : 'Song 1',
      artist: 'Artist',
      thumbnailUrl: '',
      duration: const Duration(seconds: 100),
      isPodcast: isPodcast,
    );

Future<void> _pump(WidgetTester tester, _FakeAudio audio) async {
  final theme = ThemeSettings();
  await theme.load();
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<AudioPlayerService>.value(value: audio),
        ChangeNotifierProvider<ThemeSettings>.value(value: theme),
      ],
      child: const MaterialApp(home: PlayerScreen()),
    ),
  );
  await tester.pump();
}

Future<void> _pumpSheet(WidgetTester tester, _FakeAudio audio) async {
  final theme = ThemeSettings();
  await theme.load();
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<AudioPlayerService>.value(value: audio),
        ChangeNotifierProvider<ThemeSettings>.value(value: theme),
      ],
      child: MaterialApp(
        home: Scaffold(body: WhatsNextSheet(audio: audio)),
      ),
    ),
  );
  await tester.pump();
}

class _FakeAudio extends ChangeNotifier implements AudioPlayerService {
  _FakeAudio(this.song);

  Song? song;
  Duration positionValue = Duration.zero;
  Duration durationValue = const Duration(seconds: 100);
  final List<Duration> seeks = [];

  @override
  Song? get currentSong => song;

  @override
  Duration get position => positionValue;

  @override
  Duration get duration => durationValue;

  @override
  Future<void> seek(Duration position) async => seeks.add(position);

  @override
  String? highResArtPathFor(Song? song) => null;

  @override
  List<Song> get upcoming => const [];

  @override
  Song? get pinnedNext => null;

  @override
  bool get isLoading => false;

  @override
  bool get upNextLoading => false;

  @override
  bool get isPlaying => false;

  @override
  bool get sleepActive => false;

  @override
  String? get lastFailure => null;

  @override
  bool get pausedForOffline => false;

  @override
  bool get degradedOffline => false;

  @override
  bool get shuffleEnabled => false;

  @override
  LoopMode get loopMode => LoopMode.off;

  @override
  bool hasVideo(Song song) => true;

  @override
  void setVideoAvailability(String songId, bool available) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
