import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../database/app_database.dart';
import '../models/song.dart';
import 'youtube_service.dart';

class DownloadService {
  DownloadService({
    required this._yt,
    required this._db,
  });

  final YouTubeService _yt;
  final AppDatabase _db;
  final Set<String> _activeDownloads = {};

  Future<Directory> _getOfflineDir() async {
    final base = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(base.path, 'ybpre_offline_audio'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  /// Download audio-only stream for offline playback using chunked HTTP Range streaming
  /// (avoids 403/throttling and preserves the exact audio container extension).
  Future<Song> downloadSong(
    Song song, {
    AudioQuality quality = AudioQuality.high,
    void Function(double progress)? onProgress,
  }) async {
    if (kIsWeb) {
      onProgress?.call(1.0);
      final updated = song.copyWith(localPath: 'web_cached://${song.id}');
      await _db.updateSongLocalPath(song, updated.localPath);
      return updated;
    }

    if (_activeDownloads.contains(song.id)) {
      throw Exception('Bài hát này đang được tải xuống.');
    }
    _activeDownloads.add(song.id);

    try {
      final dir = await _getOfflineDir();
      final safeId = song.id.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');

      // Use Proxy Server when enabled (zero 403, full speed, works on all copyrighted MVs)
      if (_yt.useProxy) {
        final proxyUrl = _yt.getProxyStreamUrl(song.id, quality: quality);
        final tempPath = p.join(dir.path, '$safeId.part');
        final tempFile = File(tempPath);
        try {
          final response = await _yt.dio.download(
            proxyUrl,
            tempPath,
            options: Options(receiveTimeout: const Duration(seconds: 60)),
            onReceiveProgress: (received, total) {
              if (total > 0) {
                onProgress?.call((received / total).clamp(0.0, 1.0));
              }
            },
          );
          if (!await tempFile.exists() || await tempFile.length() < 1024) {
            throw Exception('File âm thanh tải về không hợp lệ hoặc bị rỗng.');
          }
          final ext = response.headers.value('x-audio-ext') ?? 'm4a';
          final finalPath = p.join(dir.path, '$safeId.$ext');
          final targetFile = File(finalPath);
          if (await targetFile.exists()) {
            await targetFile.delete();
          }
          await tempFile.rename(finalPath);
          final updated = song.copyWith(localPath: finalPath);
          await _db.updateSongLocalPath(song, finalPath);
          return updated;
        } catch (e) {
          if (await tempFile.exists()) {
            await tempFile.delete();
          }
          rethrow;
        }
      }

      final resolved = await _yt.getResolvedAudioStream(
        song.id,
        quality: quality,
      );
      final finalPath = p.join(dir.path, '$safeId.${resolved.containerExt}');
      final tempFile = File('$finalPath.part');

      final totalBytes = resolved.contentLength;
      int receivedBytes = 0;

      final sink = tempFile.openWrite();
      try {
        await for (final chunk in _yt.openAudioStream(resolved)) {
          sink.add(chunk);
          receivedBytes += chunk.length;
          if (totalBytes > 0) {
            onProgress?.call((receivedBytes / totalBytes).clamp(0.0, 1.0));
          }
        }
        await sink.flush();
        await sink.close();

        if (receivedBytes < 1024) {
          throw Exception('Tệp âm thanh tải về bị rỗng.');
        }

        final targetFile = File(finalPath);
        if (await targetFile.exists()) {
          await targetFile.delete();
        }
        await tempFile.rename(finalPath);
      } catch (e) {
        try {
          await sink.close();
        } catch (_) {}
        if (await tempFile.exists()) {
          await tempFile.delete();
        }
        rethrow;
      }

      final updated = song.copyWith(localPath: finalPath);
      await _db.updateSongLocalPath(song, finalPath);
      return updated;
    } finally {
      _activeDownloads.remove(song.id);
    }
  }

  Future<void> deleteDownloadedSong(Song song) async {
    if (!kIsWeb && song.localPath != null && song.localPath!.isNotEmpty) {
      final file = File(song.localPath!);
      if (await file.exists()) {
        await file.delete();
      }
    }
    await _db.updateSongLocalPath(song, null);
  }

  /// Total bytes used by downloaded offline audio files
  Future<int> getOfflineStorageBytes() async {
    if (kIsWeb) return 0;
    final dir = await _getOfflineDir();
    int total = 0;
    await for (final entity in dir.list()) {
      if (entity is File && !entity.path.endsWith('.part')) {
        total += await entity.length();
      }
    }
    return total;
  }

  Future<void> clearAllOfflineDownloads() async {
    final downloaded = await _db.getDownloadedSongs();
    for (final song in downloaded) {
      await deleteDownloadedSong(song);
    }
  }
}

String formatBytes(int bytes) {
  if (bytes <= 0) return '0 MB';
  const mb = 1024 * 1024;
  if (bytes < mb) {
    return '${(bytes / 1024).toStringAsFixed(1)} KB';
  }
  return '${(bytes / mb).toStringAsFixed(1)} MB';
}
