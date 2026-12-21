import 'dart:async';
import 'package:dio/dio.dart';
import 'package:just_audio/just_audio.dart';
import '../services/youtube_service.dart';

/// Custom [StreamAudioSource] that proxies YouTube audio byte ranges through
/// Dart's Dio HTTP client with the exact matching YouTube client User-Agent
/// and chunked Range headers — eliminating HTTP 403 errors and throttling.
// ignore_for_file: experimental_member_use
class YouTubeStreamAudioSource extends StreamAudioSource {
  YouTubeStreamAudioSource({
    required this.resolved,
    required this.dio,
    super.tag,
  });

  final ResolvedAudioStream resolved;
  final Dio dio;

  @override
  Future<StreamAudioResponse> request([int? start, int? end]) async {
    final totalBytes = resolved.contentLength;
    final rangeStart = start ?? 0;
    // Cap each request to 1.5MB chunks for instant startup & zero throttling
    final maxChunkEnd = rangeStart + (1536 * 1024);
    final rangeEndExclusive = end != null
        ? (end < totalBytes ? end : totalBytes)
        : (maxChunkEnd < totalBytes ? maxChunkEnd : totalBytes);

    final inclusiveEnd =
        (rangeEndExclusive - 1).clamp(rangeStart, totalBytes - 1);

    final response = await dio.get<ResponseBody>(
      resolved.url,
      options: Options(
        responseType: ResponseType.stream,
        headers: {
          'User-Agent': resolved.userAgent,
          'Range': 'bytes=$rangeStart-$inclusiveEnd',
          'Accept': '*/*',
        },
        validateStatus: (status) =>
            status != null && (status == 200 || status == 206),
      ),
    );

    final contentLength = inclusiveEnd - rangeStart + 1;

    return StreamAudioResponse(
      sourceLength: totalBytes,
      contentLength: contentLength,
      offset: rangeStart,
      stream: response.data!.stream.map((bytes) => bytes.toList()),
      contentType: resolved.mimeType,
      rangeRequestsSupported: true,
    );
  }
}
