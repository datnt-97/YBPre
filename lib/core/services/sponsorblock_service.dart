import 'package:dio/dio.dart';

class SkipSegment {
  const SkipSegment({
    required this.startSec,
    required this.endSec,
    required this.category,
  });

  final double startSec;
  final double endSec;
  final String category;

  Duration get start => Duration(milliseconds: (startSec * 1000).round());
  Duration get end => Duration(milliseconds: (endSec * 1000).round());
}

/// Integrates with SponsorBlock public API to automatically skip
/// non-music sections (intro/outro, talking, sponsors) in YouTube MVs.
class SponsorBlockService {
  SponsorBlockService({Dio? dio})
      : _dio = dio ??
            Dio(BaseOptions(
              baseUrl: 'https://sponsor.ajay.app/api',
              connectTimeout: const Duration(seconds: 5),
              receiveTimeout: const Duration(seconds: 5),
            ));

  final Dio _dio;
  final Map<String, List<SkipSegment>> _cache = {};

  Future<List<SkipSegment>> getSkipSegments(String videoId) async {
    if (videoId.startsWith('web_demo_')) return const [];
    if (_cache.containsKey(videoId)) return _cache[videoId]!;

    try {
      final response = await _dio.get<List<dynamic>>(
        '/skipSegments',
        queryParameters: {
          'videoID': videoId,
          'categories': '["music_offtopic","sponsor","intro","outro"]',
        },
        options: Options(
          validateStatus: (status) => status != null && (status == 200 || status == 404),
        ),
      );

      if (response.statusCode == 200 && response.data != null) {
        final segments = <SkipSegment>[];
        for (final item in response.data!) {
          final map = item as Map<String, dynamic>;
          final seg = map['segment'] as List<dynamic>?;
          if (seg != null && seg.length >= 2) {
            segments.add(SkipSegment(
              startSec: (seg[0] as num).toDouble(),
              endSec: (seg[1] as num).toDouble(),
              category: map['category'] as String? ?? 'music_offtopic',
            ));
          }
        }
        segments.sort((a, b) => a.startSec.compareTo(b.startSec));
        _cache[videoId] = segments;
        return segments;
      }
    } catch (_) {
      // Ignore network/timeout errors so playback is never blocked
    }

    _cache[videoId] = const [];
    return const [];
  }
}
