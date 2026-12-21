import 'package:dio/dio.dart';
import '../models/song.dart';

class LyricsResult {
  const LyricsResult({
    this.syncedLines = const [],
    this.plainLyrics,
    this.isInstrumental = false,
  });

  final List<LyricsLine> syncedLines;
  final String? plainLyrics;
  final bool isInstrumental;

  bool get hasSynced => syncedLines.isNotEmpty;
  bool get hasAny => hasSynced || (plainLyrics != null && plainLyrics!.isNotEmpty);
}

class LyricsService {
  LyricsService({Dio? dio})
      : _dio = dio ??
            Dio(BaseOptions(
              baseUrl: 'https://lrclib.net/api',
              connectTimeout: const Duration(seconds: 8),
              receiveTimeout: const Duration(seconds: 8),
              headers: {'User-Agent': 'YBPreMusic/1.0 (Flutter)'},
            ));

  final Dio _dio;
  final Map<String, LyricsResult> _cache = {};

  Future<LyricsResult> getLyrics(Song song) async {
    if (_cache.containsKey(song.id)) {
      return _cache[song.id]!;
    }

    final cleanTitle = _cleanTrackTitle(song.title);
    try {
      final response = await _dio.get<List<dynamic>>(
        '/search',
        queryParameters: {
          'track_name': cleanTitle,
          'artist_name': song.artist,
        },
      );

      final items = response.data;
      if (items != null && items.isNotEmpty) {
        final best = _pickBestMatch(items, song.duration.inSeconds);
        final syncedRaw = best['syncedLyrics'] as String?;
        final plain = best['plainLyrics'] as String?;
        final instrumental = best['instrumental'] as bool? ?? false;

        final result = LyricsResult(
          syncedLines: syncedRaw != null ? _parseLrc(syncedRaw) : const [],
          plainLyrics: plain,
          isInstrumental: instrumental,
        );
        _cache[song.id] = result;
        return result;
      }
    } catch (_) {
      // Fallback: no lyrics found
    }

    const empty = LyricsResult();
    _cache[song.id] = empty;
    return empty;
  }

  Map<String, dynamic> _pickBestMatch(List<dynamic> items, int durationSec) {
    Map<String, dynamic> best = Map<String, dynamic>.from(items.first as Map);
    int bestDiff = 999999;

    for (final raw in items) {
      final map = Map<String, dynamic>.from(raw as Map);
      final hasSynced = (map['syncedLyrics'] as String?)?.isNotEmpty == true;
      final itemDur = (map['duration'] as num?)?.toInt() ?? 0;
      final diff = (itemDur - durationSec).abs() - (hasSynced ? 10 : 0);
      if (diff < bestDiff) {
        bestDiff = diff;
        best = map;
      }
    }
    return best;
  }

  String _cleanTrackTitle(String title) {
    return title
        .replaceAll(RegExp(r'\(Official.*?\)', caseSensitive: false), '')
        .replaceAll(RegExp(r'\[Official.*?\]', caseSensitive: false), '')
        .replaceAll(RegExp(r'\(Lyrics?.*?\)', caseSensitive: false), '')
        .replaceAll(RegExp(r'\[Lyrics?.*?\]', caseSensitive: false), '')
        .replaceAll(RegExp(r'\(M/V\)', caseSensitive: false), '')
        .replaceAll(RegExp(r'\bMV\b', caseSensitive: false), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  List<LyricsLine> _parseLrc(String lrc) {
    final regex = RegExp(r'\[(\d{2}):(\d{2})(?:\.(\d{2,3}))?\](.*)');
    final lines = <LyricsLine>[];

    for (final rawLine in lrc.split('\n')) {
      final match = regex.firstMatch(rawLine.trim());
      if (match == null) continue;

      final minutes = int.parse(match.group(1)!);
      final seconds = int.parse(match.group(2)!);
      final msStr = match.group(3) ?? '0';
      final millis = msStr.length == 2
          ? int.parse(msStr) * 10
          : int.parse(msStr.padRight(3, '0'));
      final text = match.group(4)?.trim() ?? '';
      if (text.isEmpty) continue;

      lines.add(LyricsLine(
        timestamp: Duration(
          minutes: minutes,
          seconds: seconds,
          milliseconds: millis,
        ),
        text: text,
      ));
    }

    lines.sort((a, b) => a.timestamp.compareTo(b.timestamp));
    return lines;
  }
}
