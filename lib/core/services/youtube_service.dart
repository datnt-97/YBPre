import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:youtube_explode_dart/youtube_explode_dart.dart';
import '../models/song.dart';

class ResolvedAudioStream {
  ResolvedAudioStream({
    required this.url,
    required this.userAgent,
    required this.contentLength,
    required this.mimeType,
    required this.containerExt,
    required this.bitrate,
    required this.expiresAt,
  });

  final String url;
  final String userAgent;
  final int contentLength;
  final String mimeType;
  final String containerExt;
  final int bitrate;
  final DateTime expiresAt;

  bool get isExpired => DateTime.now().isAfter(expiresAt);
}

enum AudioQuality { low, medium, high }

/// CORS-enabled audio tracks used ONLY as fallback when running in a web browser
/// where browser CORS policy blocks direct YouTube API calls (Android/iOS stream directly).
const List<({Song song, String audioUrl})> _webPreviewCatalog = [
  (
    song: Song(
      id: 'web_demo_1',
      title: 'Midnight Lo-Fi Chill (Web Preview)',
      artist: 'YBPre Studio',
      thumbnailUrl: 'https://picsum.photos/seed/ybpre1/400/400',
      durationMs: 372000,
      album: 'Chill Beats Vol. 1',
    ),
    audioUrl: 'https://www.soundhelix.com/examples/mp3/SoundHelix-Song-1.mp3',
  ),
  (
    song: Song(
      id: 'web_demo_2',
      title: 'Sài Gòn Đêm Mưa (Acoustic)',
      artist: 'Lâm Acoustic',
      thumbnailUrl: 'https://picsum.photos/seed/ybpre2/400/400',
      durationMs: 425000,
      album: 'Acoustic Việt',
    ),
    audioUrl: 'https://www.soundhelix.com/examples/mp3/SoundHelix-Song-2.mp3',
  ),
  (
    song: Song(
      id: 'web_demo_3',
      title: 'Neon Horizon (Synthwave)',
      artist: 'Nova Pulse',
      thumbnailUrl: 'https://picsum.photos/seed/ybpre3/400/400',
      durationMs: 344000,
      album: 'Night Drive',
    ),
    audioUrl: 'https://www.soundhelix.com/examples/mp3/SoundHelix-Song-3.mp3',
  ),
  (
    song: Song(
      id: 'web_demo_4',
      title: 'Cà Phê Sáng Chủ Nhật',
      artist: 'Mộc Band',
      thumbnailUrl: 'https://picsum.photos/seed/ybpre4/400/400',
      durationMs: 302000,
      album: 'Indie Việt',
    ),
    audioUrl: 'https://www.soundhelix.com/examples/mp3/SoundHelix-Song-4.mp3',
  ),
  (
    song: Song(
      id: 'web_demo_5',
      title: 'Deep Focus Study Flow',
      artist: 'Ambient Lab',
      thumbnailUrl: 'https://picsum.photos/seed/ybpre5/400/400',
      durationMs: 353000,
      album: 'Focus Sessions',
    ),
    audioUrl: 'https://www.soundhelix.com/examples/mp3/SoundHelix-Song-5.mp3',
  ),
  (
    song: Song(
      id: 'web_demo_6',
      title: 'Hoàng Hôn Bên Biển',
      artist: 'Hải Đăng',
      thumbnailUrl: 'https://picsum.photos/seed/ybpre6/400/400',
      durationMs: 280000,
      album: 'V-Pop Chill',
    ),
    audioUrl: 'https://www.soundhelix.com/examples/mp3/SoundHelix-Song-6.mp3',
  ),
];

class YouTubeService {
  YouTubeService({YoutubeExplode? yt, Dio? dio})
      : _yt = yt ?? YoutubeExplode(),
        _dio = dio ??
            Dio(BaseOptions(
              connectTimeout: const Duration(seconds: 12),
              receiveTimeout: const Duration(seconds: 12),
              headers: {
                'User-Agent':
                    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36',
                'Accept-Language': 'vi-VN,vi;q=0.9,en;q=0.8',
              },
            ));

  final YoutubeExplode _yt;
  final Dio _dio;
  final Map<String, ResolvedAudioStream> _streamCache = {};

  /// Hybrid Backend Proxy URL (default: localhost:8787 via adb reverse / web,
  /// or user's LAN/VPS URL in Settings). Leave empty for direct client-side mode.
  String _proxyBaseUrl = 'http://127.0.0.1:8787';
  String _proxyApiKey = '';

  String get proxyBaseUrl => _proxyBaseUrl;
  String get proxyApiKey => _proxyApiKey;
  bool get useProxy => _proxyBaseUrl.trim().isNotEmpty;

  void setProxyConfig(String url, {String? apiKey}) {
    _proxyBaseUrl = url.trim().replaceAll(RegExp(r'/+$'), '');
    if (apiKey != null) {
      _proxyApiKey = apiKey.trim();
    }
  }

  void setProxyBaseUrl(String url) => setProxyConfig(url);

  Map<String, String> get _proxyHeaders => {
        if (_proxyApiKey.isNotEmpty) 'X-API-Key': _proxyApiKey,
      };

  String getProxyStreamUrl(
    String videoId, {
    AudioQuality quality = AudioQuality.high,
  }) {
    final keyParam = _proxyApiKey.isNotEmpty
        ? '&key=${Uri.encodeQueryComponent(_proxyApiKey)}'
        : '';
    return '$_proxyBaseUrl/api/stream/$videoId?quality=${quality.name}$keyParam';
  }

  /// Ensures the proxy server has finished downloading/caching the track
  /// before ExoPlayer opens it (avoids ExoPlayer's 8-second read timeout on cold songs).
  Future<void> warmUpProxyStream(
    String videoId, {
    AudioQuality quality = AudioQuality.high,
  }) async {
    if (!useProxy) return;
    final url = getProxyStreamUrl(videoId, quality: quality);
    await _dio.get<List<int>>(
      url,
      options: Options(
        responseType: ResponseType.bytes,
        receiveTimeout: const Duration(seconds: 45),
        sendTimeout: const Duration(seconds: 15),
        headers: {
          ..._proxyHeaders,
          'Range': 'bytes=0-1',
        },
        validateStatus: (s) => s != null && (s == 200 || s == 206),
      ),
    );
  }

  Dio get dio => _dio;

  static const _webInnerTubeContext = {
    'client': {
      'clientName': 'WEB',
      'clientVersion': '2.20250115.01.00',
      'hl': 'vi',
      'gl': 'VN',
    },
  };

  static const _iosUa =
      'com.google.ios.youtube/20.10.4 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)';
  static const _androidSdklessUa =
      'com.google.android.youtube/20.10.38 (Linux; U; Android 11) gzip';

  /// Search songs on YouTube directly via InnerTube API (or Proxy on Web)
  Future<List<Song>> searchSongs(
    String query, {
    int limit = 20,
    int? maxDurationMinutes,
  }) async {
    if (query.trim().isEmpty) return [];
    if (kIsWeb) {
      if (useProxy) {
        try {
          final res = await _dio.get<List<dynamic>>(
            '$_proxyBaseUrl/api/search',
            queryParameters: {
              'q': query.trim(),
              'limit': limit,
              'max_minutes': ?maxDurationMinutes,
            },
            options: Options(headers: _proxyHeaders),
          );
          if (res.data != null && res.data!.isNotEmpty) {
            return res.data!
                .whereType<Map<String, dynamic>>()
                .map(Song.fromMap)
                .toList();
          }
        } catch (_) {
          // Fallback to demo preview if local proxy is offline
        }
      }
      return _searchWebPreview(query, limit: limit);
    }

    final response = await _dio.post<Map<String, dynamic>>(
      'https://www.youtube.com/youtubei/v1/search',
      queryParameters: {'prettyPrint': 'false'},
      data: {
        'context': _webInnerTubeContext,
        'query': query.trim(),
      },
      options: Options(contentType: Headers.jsonContentType),
    );

    final songs = <Song>[];
    final seenIds = <String>{};
    _extractVideoRenderers(
      response.data,
      songs: songs,
      seenIds: seenIds,
      limit: limit,
      maxDurationMinutes: maxDurationMinutes,
    );
    return songs;
  }

  List<Song> _searchWebPreview(String query, {int limit = 20}) {
    final q = query.toLowerCase();
    final matched = _webPreviewCatalog
        .where(
          (item) =>
              item.song.title.toLowerCase().contains(q) ||
              item.song.artist.toLowerCase().contains(q) ||
              (item.song.album?.toLowerCase().contains(q) ?? false),
        )
        .map((e) => e.song)
        .toList();
    if (matched.isNotEmpty) return matched.take(limit).toList();
    return _webPreviewCatalog.map((e) => e.song).take(limit).toList();
  }

  /// Fetch autocomplete search suggestions via YouTube suggest API
  Future<List<String>> getSearchSuggestions(String query) async {
    if (query.trim().isEmpty) return [];
    if (kIsWeb) {
      final q = query.toLowerCase();
      return _webPreviewCatalog
          .map((e) => e.song.title)
          .where((t) => t.toLowerCase().contains(q))
          .take(5)
          .toList();
    }
    try {
      final response = await _dio.get<List<dynamic>>(
        'https://suggestqueries.google.com/complete/search',
        queryParameters: {
          'client': 'firefox',
          'ds': 'yt',
          'q': query.trim(),
        },
        options: Options(responseType: ResponseType.json),
      );
      final data = response.data;
      if (data != null && data.length > 1 && data[1] is List) {
        return (data[1] as List).map((e) => e.toString()).take(8).toList();
      }
    } catch (_) {
      // Ignore autocomplete network errors
    }
    return [];
  }

  /// Ultra-fast (~110-350ms) direct InnerTube /player audio stream resolver.
  /// Bypasses youtube_explode_dart's broken 4K video HEAD validation (itag 313 403)
  /// and fetches audio-only streams (itag 140/139/251/250/249) directly.
  Future<ResolvedAudioStream> getResolvedAudioStream(
    String videoId, {
    AudioQuality quality = AudioQuality.high,
    bool forceRefresh = false,
  }) async {
    final cacheKey = '${videoId}_${quality.name}';
    final cached = _streamCache[cacheKey];
    if (!forceRefresh && cached != null && !cached.isExpired) {
      return cached;
    }

    final clients = [
      (
        ua: _iosUa,
        payload: {
          'videoId': videoId,
          'contentCheckOk': true,
          'racyCheckOk': true,
          'context': {
            'client': {
              'clientName': 'IOS',
              'clientVersion': '20.10.4',
              'deviceMake': 'Apple',
              'deviceModel': 'iPhone16,2',
              'userAgent': _iosUa,
              'hl': 'vi',
              'gl': 'VN',
              'osName': 'IOS',
              'osVersion': '18.3.2.22D82',
            },
          },
        },
      ),
      (
        ua: _androidSdklessUa,
        payload: {
          'videoId': videoId,
          'contentCheckOk': true,
          'racyCheckOk': true,
          'context': {
            'client': {
              'clientName': 'ANDROID',
              'clientVersion': '20.10.38',
              'userAgent': _androidSdklessUa,
              'hl': 'vi',
              'gl': 'VN',
              'osName': 'Android',
              'osVersion': '11',
            },
          },
        },
      ),
    ];

    Object? lastError;
    for (final client in clients) {
      try {
        final response = await _dio.post<Map<String, dynamic>>(
          'https://www.youtube.com/youtubei/v1/player',
          queryParameters: {'prettyPrint': 'false'},
          data: client.payload,
          options: Options(
            contentType: Headers.jsonContentType,
            headers: {'User-Agent': client.ua},
          ),
        );

        final data = response.data;
        if (data == null) continue;
        final status = data['playabilityStatus']?['status'] as String?;
        if (status != 'OK') {
          lastError = data['playabilityStatus']?['reason'] ?? status;
          continue;
        }

        final adaptive =
            (data['streamingData']?['adaptiveFormats'] as List?) ?? const [];
        final audioFormats = adaptive
            .whereType<Map<String, dynamic>>()
            .where((f) =>
                (f['mimeType'] as String? ?? '').startsWith('audio/') &&
                (f['url'] as String?)?.isNotEmpty == true)
            .toList();

        if (audioFormats.isEmpty) continue;

        // Sort ascending by bitrate
        audioFormats.sort((a, b) =>
            ((a['bitrate'] as num?) ?? 0).compareTo((b['bitrate'] as num?) ?? 0));

        // Prefer M4A (audio/mp4) for universal Android/iOS compatibility
        final m4aFormats = audioFormats
            .where((f) => (f['mimeType'] as String).startsWith('audio/mp4'))
            .toList();
        final pool = m4aFormats.isNotEmpty ? m4aFormats : audioFormats;

        final chosen = switch (quality) {
          AudioQuality.low => pool.first,
          AudioQuality.medium => pool[pool.length ~/ 2],
          AudioQuality.high => pool.last,
        };

        final rawMime = (chosen['mimeType'] as String).split(';').first.trim();
        final isMp4 = rawMime.contains('mp4');
        final contentLen =
            int.tryParse(chosen['contentLength']?.toString() ?? '') ?? 0;

        final resolved = ResolvedAudioStream(
          url: chosen['url'] as String,
          userAgent: client.ua,
          contentLength: contentLen,
          mimeType: rawMime.isNotEmpty ? rawMime : 'audio/mp4',
          containerExt: isMp4 ? 'm4a' : 'webm',
          bitrate: (chosen['bitrate'] as num?)?.toInt() ?? 128000,
          expiresAt: DateTime.now().add(const Duration(hours: 4)),
        );
        _streamCache[cacheKey] = resolved;
        return resolved;
      } catch (e) {
        lastError = e;
      }
    }

    throw Exception(
      'Không thể tải luồng âm thanh cho bài hát này (${lastError ?? 'Không rõ lỗi'}).',
    );
  }

  /// Chunked HTTP Range stream for reliable, full-speed offline downloading (zero 403)
  Stream<List<int>> openAudioStream(ResolvedAudioStream resolved) async* {
    const chunkSize = 1024 * 1024; // 1MB chunks
    final total = resolved.contentLength;

    if (total <= 0) {
      final res = await _dio.get<ResponseBody>(
        resolved.url,
        options: Options(
          responseType: ResponseType.stream,
          headers: {'User-Agent': resolved.userAgent},
        ),
      );
      await for (final bytes in res.data!.stream) {
        yield bytes;
      }
      return;
    }

    int start = 0;
    while (start < total) {
      final end = (start + chunkSize - 1).clamp(start, total - 1);
      final res = await _dio.get<ResponseBody>(
        resolved.url,
        options: Options(
          responseType: ResponseType.stream,
          headers: {
            'User-Agent': resolved.userAgent,
            'Range': 'bytes=$start-$end',
          },
          validateStatus: (s) => s != null && (s == 200 || s == 206),
        ),
      );
      await for (final bytes in res.data!.stream) {
        yield bytes;
      }
      start = end + 1;
    }
  }

  /// Resolve audio-only stream URL (used for Web preview fallback)
  Future<String> getAudioStreamUrl(
    String videoId, {
    AudioQuality quality = AudioQuality.high,
    bool forceRefresh = false,
  }) async {
    if (kIsWeb) {
      final match = _webPreviewCatalog.where((e) => e.song.id == videoId);
      if (match.isNotEmpty) return match.first.audioUrl;
      return _webPreviewCatalog.first.audioUrl;
    }

    final resolved = await getResolvedAudioStream(
      videoId,
      quality: quality,
      forceRefresh: forceRefresh,
    );
    return resolved.url;
  }

  /// Background pre-warm so tapping or skipping to the next track starts instantly
  Future<void> prefetchAudioUrl(
    String videoId, {
    AudioQuality quality = AudioQuality.high,
  }) async {
    if (useProxy) {
      try {
        await _dio.post<void>(
          '$_proxyBaseUrl/api/prefetch/$videoId',
          queryParameters: {'quality': quality.name},
          options: Options(headers: _proxyHeaders),
        );
      } catch (_) {
        // Silent background prefetch
      }
      return;
    }
    if (kIsWeb) return;
    final cacheKey = '${videoId}_${quality.name}';
    final cached = _streamCache[cacheKey];
    if (cached != null && !cached.isExpired) return;
    try {
      await getResolvedAudioStream(videoId, quality: quality);
    } catch (_) {
      // Silent background prefetch
    }
  }

  /// Get related tracks via InnerTube /next endpoint (or Proxy on Web)
  Future<List<Song>> getRelatedSongs(String videoId, {int limit = 15}) async {
    if (kIsWeb) {
      if (useProxy) {
        try {
          final res = await _dio.get<List<dynamic>>(
            '$_proxyBaseUrl/api/related/$videoId',
            queryParameters: {'limit': limit},
            options: Options(headers: _proxyHeaders),
          );
          if (res.data != null && res.data!.isNotEmpty) {
            return res.data!
                .whereType<Map<String, dynamic>>()
                .map(Song.fromMap)
                .toList();
          }
        } catch (_) {}
      }
      return _webPreviewCatalog
          .where((e) => e.song.id != videoId)
          .map((e) => e.song)
          .take(limit)
          .toList();
    }
    try {
      final response = await _dio.post<Map<String, dynamic>>(
        'https://www.youtube.com/youtubei/v1/next',
        queryParameters: {'prettyPrint': 'false'},
        data: {
          'context': _webInnerTubeContext,
          'videoId': videoId,
        },
        options: Options(contentType: Headers.jsonContentType),
      );
      final songs = <Song>[];
      final seenIds = <String>{videoId};
      _extractVideoRenderers(
        response.data,
        songs: songs,
        seenIds: seenIds,
        limit: limit,
        maxDurationMinutes: 15,
      );
      return songs;
    } catch (_) {
      return [];
    }
  }

  /// Import songs from a YouTube playlist URL or ID
  Future<({String title, List<Song> songs})> importPlaylist(
    String playlistUrlOrId, {
    int limit = 50,
  }) async {
    final playlist = await _yt.playlists.get(playlistUrlOrId.trim());
    final songs = <Song>[];
    await for (final video in _yt.playlists.getVideos(playlist.id)) {
      if (video.isLive) continue;
      songs.add(_videoToSong(video));
      if (songs.length >= limit) break;
    }
    return (title: playlist.title, songs: songs);
  }

  void _extractVideoRenderers(
    dynamic node, {
    required List<Song> songs,
    required Set<String> seenIds,
    required int limit,
    int? maxDurationMinutes,
  }) {
    if (songs.length >= limit || node == null) return;

    if (node is Map<String, dynamic>) {
      for (final key in const ['videoRenderer', 'compactVideoRenderer']) {
        final renderer = node[key];
        if (renderer is Map<String, dynamic>) {
          final parsed = _parseRenderer(
            renderer,
            maxDurationMinutes: maxDurationMinutes,
          );
          if (parsed != null && seenIds.add(parsed.id)) {
            songs.add(parsed);
            if (songs.length >= limit) return;
          }
        }
      }

      for (final value in node.values) {
        if (songs.length >= limit) return;
        _extractVideoRenderers(
          value,
          songs: songs,
          seenIds: seenIds,
          limit: limit,
          maxDurationMinutes: maxDurationMinutes,
        );
      }
    } else if (node is List) {
      for (final item in node) {
        if (songs.length >= limit) return;
        _extractVideoRenderers(
          item,
          songs: songs,
          seenIds: seenIds,
          limit: limit,
          maxDurationMinutes: maxDurationMinutes,
        );
      }
    }
  }

  Song? _parseRenderer(
    Map<String, dynamic> r, {
    int? maxDurationMinutes,
  }) {
    final videoId = r['videoId'] as String?;
    if (videoId == null || videoId.isEmpty) return null;

    final title = _readText(r['title']);
    if (title.isEmpty) return null;

    final lengthStr = _readText(r['lengthText']);
    if (lengthStr.isEmpty) return null;
    final durationMs = _parseDurationMs(lengthStr);
    if (durationMs < 30000) return null;
    if (maxDurationMinutes != null && durationMs > maxDurationMinutes * 60000) {
      return null;
    }

    final rawArtist = _readText(r['ownerText']).isNotEmpty
        ? _readText(r['ownerText'])
        : _readText(r['longBylineText']).isNotEmpty
            ? _readText(r['longBylineText'])
            : _readText(r['shortBylineText']);
    final cleanArtist = rawArtist
        .replaceAll(' - Topic', '')
        .replaceAll('VEVO', '')
        .trim();

    return Song(
      id: videoId,
      title: title,
      artist: cleanArtist.isEmpty ? 'YouTube' : cleanArtist,
      thumbnailUrl: 'https://i.ytimg.com/vi/$videoId/hqdefault.jpg',
      durationMs: durationMs,
    );
  }

  String _readText(dynamic field) {
    if (field == null) return '';
    if (field is String) return field;
    if (field is Map<String, dynamic>) {
      final simple = field['simpleText'];
      if (simple is String) return simple;
      final runs = field['runs'];
      if (runs is List) {
        return runs
            .whereType<Map<String, dynamic>>()
            .map((e) => e['text']?.toString() ?? '')
            .join();
      }
    }
    return '';
  }

  int _parseDurationMs(String text) {
    final parts = text.trim().split(':').map(int.tryParse).toList();
    if (parts.any((p) => p == null)) return 0;
    if (parts.length == 2) {
      return ((parts[0]! * 60) + parts[1]!) * 1000;
    } else if (parts.length == 3) {
      return ((parts[0]! * 3600) + (parts[1]! * 60) + parts[2]!) * 1000;
    }
    return 0;
  }

  Song _videoToSong(Video video) {
    final cleanArtist = video.author
        .replaceAll(' - Topic', '')
        .replaceAll('VEVO', '')
        .trim();
    return Song(
      id: video.id.value,
      title: video.title,
      artist: cleanArtist.isEmpty ? video.author : cleanArtist,
      thumbnailUrl: video.thumbnails.highResUrl,
      durationMs: (video.duration ?? Duration.zero).inMilliseconds,
    );
  }

  void dispose() {
    _yt.close();
  }
}
