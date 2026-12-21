import 'package:flutter_test/flutter_test.dart';
import 'package:ybpre/app/theme/app_theme.dart';
import 'package:ybpre/core/models/song.dart';

void main() {
  test('formatDuration formats minutes and hours properly', () {
    expect(formatDuration(const Duration(seconds: 65)), '1:05');
    expect(formatDuration(const Duration(minutes: 3, seconds: 9)), '3:09');
    expect(
      formatDuration(const Duration(hours: 1, minutes: 2, seconds: 5)),
      '1:02:05',
    );
  });

  test('Song serialization round-trip preserves fields', () {
    const song = Song(
      id: 'abc123',
      title: 'Test Track',
      artist: 'Test Artist',
      thumbnailUrl: 'https://example.com/thumb.jpg',
      durationMs: 215000,
      album: 'Test Album',
    );
    final restored = Song.fromMap(song.toMap());
    expect(restored.id, song.id);
    expect(restored.title, song.title);
    expect(restored.artist, song.artist);
    expect(restored.durationMs, song.durationMs);
  });
}
