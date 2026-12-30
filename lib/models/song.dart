class Song {
  final String id;
  final String title;
  final String artist;
  final String thumbnailUrl;
  final Duration duration;
  final String? videoId;
  /// Uploader channel name (YouTube). Empty when unknown (cache,
  /// playlists). Recommendation filter trusts official channels.
  final String channel;
  /// YouTube Music podcast episode. Music lanes reject it; the podcast
  /// lane requires it.
  final bool isPodcast;

  Song({
    required this.id,
    required this.title,
    required this.artist,
    required this.thumbnailUrl,
    required this.duration,
    this.videoId,
    this.channel = '',
    this.isPodcast = false,
  });

  factory Song.fromYouTube(Map<String, dynamic> json) {
    return Song(
      id: json['id'] ?? '',
      title: json['title'] ?? 'Unknown',
      artist: json['artist'] ?? 'Unknown',
      thumbnailUrl: json['thumbnail'] ?? '',
      // A JSON decimal (200.0) is a valid duration; Duration needs an int.
      duration: Duration(seconds: (json['duration'] as num?)?.toInt() ?? 0),
      videoId: json['videoId'] ?? json['id'],
      channel: json['channel'] ?? '',
      isPodcast: json['isPodcast'] == true,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'title': title,
      'artist': artist,
      'thumbnailUrl': thumbnailUrl,
      'duration': duration.inSeconds,
      'videoId': videoId,
      'channel': channel,
      // Omitted when false so music JSON stays byte-identical.
      if (isPodcast) 'isPodcast': true,
    };
  }

  /// Every credited artist: "A, B & C feat. D" → [A, B, C, D].
  List<String> get artistNames => artist
      .split(RegExp(r',|&| x | feat\.? | ft\.? ', caseSensitive: false))
      .map((n) => n.trim())
      .where((n) => n.isNotEmpty)
      .toList();

  factory Song.fromJson(Map<String, dynamic> json) {
    return Song(
      id: json['id'] ?? '',
      title: json['title'] ?? 'Unknown',
      artist: json['artist'] ?? 'Unknown',
      thumbnailUrl: json['thumbnailUrl'] ?? '',
      // A backup written with 200.0 instead of 200 must not drop the song.
      duration: Duration(seconds: (json['duration'] as num?)?.toInt() ?? 0),
      videoId: json['videoId'],
      channel: json['channel'] ?? '',
      isPodcast: json['isPodcast'] == true,
    );
  }
}
