import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:atlas_music/models/song.dart';
import 'package:atlas_music/screens/podcasts_screen.dart';
import 'package:atlas_music/services/audio_service.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('podcasts screen renders and fits a narrow phone',
      (tester) async {
    tester.view.physicalSize = const Size(640, 1280);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    final audio = _RecordingAudio();
    await tester.pumpWidget(
      ChangeNotifierProvider<AudioPlayerService>.value(
        value: audio,
        child: const MaterialApp(home: PodcastsScreen()),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Podcasts'), findsOneWidget);
    expect(find.text('All'), findsOneWidget);
    // No podcast history yet: both personal rails stay hidden.
    expect(find.text('Recently played'), findsNothing);
    expect(find.text('Your creators'), findsNothing);
    // One top-aligned Retry, not one per failed topic.
    expect(find.text('Retry'), findsOneWidget);
    expect(tester.getTopLeft(find.text('Retry')).dy, lessThan(220));
    expect(find.text('Couldn’t load podcasts. Check your connection.'),
        findsOneWidget);

    final semantics = tester.ensureSemantics();
    expect(tester.getSemantics(find.text('All')),
        isSemantics(isSelected: true));
    expect(tester.getSemantics(find.text('Hindi')),
        isSemantics(isSelected: false));

    await tester.tap(find.text('Hindi'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(tester.getSemantics(find.text('Hindi')),
        isSemantics(isSelected: true));
    expect(tester.getSemantics(find.text('All')),
        isSemantics(isSelected: false));
    expect(find.text('Retry'), findsOneWidget);
    expect(find.text('Couldn’t load podcasts. Check your connection.'),
        findsOneWidget);
    semantics.dispose();
  });

  testWidgets('recent episode card fits narrow phone at large text',
      (tester) async {
    tester.view.physicalSize = const Size(640, 1280);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    final episode = Song(
      id: 'ep-long',
      title:
          'A Very Long Episode Title That Keeps Going Across Several Lines To Test Wrapping',
      artist:
          'An Extremely Long Podcast Show Creator Name That Should Ellipsize',
      thumbnailUrl: '',
      duration: const Duration(hours: 2, minutes: 34, seconds: 56),
      videoId: 'ep-long',
      channel:
          'An Extremely Long Podcast Show Creator Name That Should Ellipsize',
      isPodcast: true,
    );
    SharedPreferences.setMockInitialValues({
      'recently_played': jsonEncode([episode.toJson()]),
    });
    final audio = _RecordingAudio();
    await tester.pumpWidget(
      ChangeNotifierProvider<AudioPlayerService>.value(
        value: audio,
        child: MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(2.0)),
            child: child!,
          ),
          home: const PodcastsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Recently played'), findsOneWidget);
    expect(find.text('2:34:56'), findsOneWidget);
  });

  testWidgets('recent podcast episodes and creators render and play as podcast',
      (tester) async {
    final episode = Song(
      id: 'ep-1',
      title: 'Episode One',
      artist: 'Show Host',
      thumbnailUrl: '',
      duration: const Duration(hours: 1, minutes: 5),
      videoId: 'ep-1',
      channel: 'Show Host',
      isPodcast: true,
    );
    final music = Song(
      id: 's-1',
      title: 'Music Song',
      artist: 'Artist',
      thumbnailUrl: '',
      duration: const Duration(minutes: 3),
      videoId: 's-1',
      channel: 'Artist',
    );
    SharedPreferences.setMockInitialValues({
      'recently_played': jsonEncode([episode.toJson(), music.toJson()]),
    });
    final audio = _RecordingAudio();
    await tester.pumpWidget(
      ChangeNotifierProvider<AudioPlayerService>.value(
        value: audio,
        child: const MaterialApp(home: PodcastsScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Recently played'), findsOneWidget);
    expect(find.text('Your creators'), findsOneWidget);
    expect(find.text('Episode One'), findsOneWidget);
    expect(find.text('Music Song'), findsNothing);
    expect(find.text('1:05:00'), findsOneWidget);

    await tester.ensureVisible(find.text('Episode One'));
    await tester.tap(find.text('Episode One'));
    await tester.pumpAndSettle();
    expect(audio.lastOrigin, 'podcast');
    expect(audio.lastQueue?.map((s) => s.id), ['ep-1']);
  });
}

class _RecordingAudio extends ChangeNotifier implements AudioPlayerService {
  String? lastOrigin;
  List<Song>? lastQueue;

  @override
  Song? get currentSong => null;

  @override
  bool get isLoading => false;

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
