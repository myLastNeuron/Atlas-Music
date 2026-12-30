import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:atlas_music/models/song.dart';
import 'package:atlas_music/theme/app_theme.dart';
import 'package:atlas_music/widgets/song_actions.dart';

Song song(Duration d) => Song(
      id: 'id',
      title: 'Title',
      artist: 'Artist',
      thumbnailUrl: '',
      duration: d,
    );

void main() {
  testWidgets('a song row shows its length', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
          body: Row(children: [
        songLength(song(const Duration(minutes: 3, seconds: 45)))
      ])),
    ));
    expect(find.text('3:45'), findsOneWidget);
  });

  testWidgets('an unknown length renders nothing', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: Row(children: [songLength(song(Duration.zero))])),
    ));
    expect(find.byType(Text), findsNothing);
  });

  testWidgets('a row past an hour shows H:MM:SS while shorter rows stay m:ss',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Row(children: [
          songLength(song(const Duration(hours: 1, minutes: 12, seconds: 33))),
          songLength(song(const Duration(minutes: 59, seconds: 59))),
        ]),
      ),
    ));
    expect(find.text('1:12:33'), findsOneWidget);
    expect(find.text('59:59'), findsOneWidget);
  });

  test('formatClock keeps m:ss below an hour and adds H:MM:SS at an hour', () {
    expect(formatClock(const Duration(minutes: 3, seconds: 45)), '3:45');
    expect(formatClock(const Duration(minutes: 59, seconds: 59)), '59:59');
    expect(formatClock(const Duration(hours: 1)), '1:00:00');
    expect(formatClock(const Duration(hours: 1, minutes: 2, seconds: 3)),
        '1:02:03');
  });
}
