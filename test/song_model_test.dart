import 'package:flutter_test/flutter_test.dart';
import 'package:atlas_music/models/song.dart';

void main() {
  test('music toJson has no isPodcast key', () {
    final song = Song(
      id: 'm1',
      title: 'Song',
      artist: 'Artist',
      thumbnailUrl: '',
      duration: const Duration(seconds: 200),
    );
    expect(song.isPodcast, isFalse);
    expect(song.toJson().containsKey('isPodcast'), isFalse);
  });

  test('podcast survives JSON and fromYouTube round-trips', () {
    final song = Song(
      id: 'p1',
      title: 'Episode 1',
      artist: 'Host',
      thumbnailUrl: '',
      duration: const Duration(minutes: 45),
      isPodcast: true,
    );
    expect(song.toJson()['isPodcast'], isTrue);
    expect(Song.fromJson(song.toJson()).isPodcast, isTrue);
    expect(Song.fromYouTube(song.toJson()).isPodcast, isTrue);
  });

  test('legacy JSON without the key parses as music', () {
    final legacy = {
      'id': 'm1',
      'title': 'Song',
      'artist': 'Artist',
      'thumbnailUrl': '',
      'duration': 200,
      'videoId': 'm1',
      'channel': '',
    };
    expect(Song.fromJson(legacy).isPodcast, isFalse);
    expect(Song.fromYouTube(legacy).isPodcast, isFalse);
  });
}
