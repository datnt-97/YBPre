import 'package:audio_service/audio_service.dart';

class Song {
  const Song({
    required this.id,
    required this.title,
    required this.artist,
    required this.thumbnailUrl,
    required this.durationMs,
    this.album,
    this.genre,
    this.localPath,
  });

  final String id; // YouTube Video ID
  final String title;
  final String artist;
  final String thumbnailUrl;
  final int durationMs;
  final String? album;
  final String? genre;
  final String? localPath;

  Duration get duration => Duration(milliseconds: durationMs);

  Song copyWith({
    String? id,
    String? title,
    String? artist,
    String? thumbnailUrl,
    int? durationMs,
    String? album,
    String? genre,
    String? localPath,
  }) {
    return Song(
      id: id ?? this.id,
      title: title ?? this.title,
      artist: artist ?? this.artist,
      thumbnailUrl: thumbnailUrl ?? this.thumbnailUrl,
      durationMs: durationMs ?? this.durationMs,
      album: album ?? this.album,
      genre: genre ?? this.genre,
      localPath: localPath ?? this.localPath,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'title': title,
      'artist': artist,
      'thumbnail_url': thumbnailUrl,
      'duration_ms': durationMs,
      'album': album,
      'genre': genre,
      'local_path': localPath,
    };
  }

  factory Song.fromMap(Map<String, dynamic> map) {
    return Song(
      id: map['id'] as String,
      title: map['title'] as String,
      artist: map['artist'] as String,
      thumbnailUrl: map['thumbnail_url'] as String? ?? '',
      durationMs: map['duration_ms'] as int? ?? 0,
      album: map['album'] as String?,
      genre: map['genre'] as String?,
      localPath: map['local_path'] as String?,
    );
  }

  MediaItem toMediaItem() {
    return MediaItem(
      id: id,
      title: title,
      artist: artist,
      album: album ?? 'YBPre Music',
      duration: duration,
      artUri: thumbnailUrl.isNotEmpty ? Uri.tryParse(thumbnailUrl) : null,
      extras: {
        'genre': genre,
        'localPath': localPath,
      },
    );
  }

  factory Song.fromMediaItem(MediaItem item) {
    return Song(
      id: item.id,
      title: item.title,
      artist: item.artist ?? 'Không rõ nghệ sĩ',
      thumbnailUrl: item.artUri?.toString() ?? '',
      durationMs: item.duration?.inMilliseconds ?? 0,
      album: item.album,
      genre: item.extras?['genre'] as String?,
      localPath: item.extras?['localPath'] as String?,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) || (other is Song && other.id == id);

  @override
  int get hashCode => id.hashCode;
}

class PlaylistModel {
  const PlaylistModel({
    required this.id,
    required this.name,
    this.description,
    this.coverUrl,
    required this.createdAtMs,
    this.songCount = 0,
    this.isSystem = false,
  });

  final String id;
  final String name;
  final String? description;
  final String? coverUrl;
  final int createdAtMs;
  final int songCount;
  final bool isSystem;

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'name': name,
      'description': description,
      'cover_url': coverUrl,
      'created_at_ms': createdAtMs,
      'is_system': isSystem ? 1 : 0,
    };
  }

  factory PlaylistModel.fromMap(Map<String, dynamic> map, {int songCount = 0}) {
    return PlaylistModel(
      id: map['id'] as String,
      name: map['name'] as String,
      description: map['description'] as String?,
      coverUrl: map['cover_url'] as String?,
      createdAtMs: map['created_at_ms'] as int? ?? 0,
      songCount: songCount,
      isSystem: (map['is_system'] as int? ?? 0) == 1,
    );
  }
}

enum SignalType {
  like(5.0),
  addToPlaylist(4.0),
  complete(3.0),
  partialPlay(1.0),
  skip(-2.5),
  dislike(-10.0);

  const SignalType(this.weight);
  final double weight;
}

class UserSignal {
  const UserSignal({
    this.id,
    required this.songId,
    required this.artist,
    required this.signalType,
    required this.weight,
    required this.timestampMs,
    required this.hourOfDay,
  });

  final int? id;
  final String songId;
  final String artist;
  final String signalType;
  final double weight;
  final int timestampMs;
  final int hourOfDay;

  Map<String, dynamic> toMap() {
    return {
      if (id != null) 'id': id,
      'song_id': songId,
      'artist': artist,
      'signal_type': signalType,
      'weight': weight,
      'timestamp_ms': timestampMs,
      'hour_of_day': hourOfDay,
    };
  }

  factory UserSignal.fromMap(Map<String, dynamic> map) {
    return UserSignal(
      id: map['id'] as int?,
      songId: map['song_id'] as String,
      artist: map['artist'] as String,
      signalType: map['signal_type'] as String,
      weight: (map['weight'] as num).toDouble(),
      timestampMs: map['timestamp_ms'] as int,
      hourOfDay: map['hour_of_day'] as int,
    );
  }
}

class LyricsLine {
  const LyricsLine({
    required this.timestamp,
    required this.text,
  });

  final Duration timestamp;
  final String text;
}
