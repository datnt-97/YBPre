import 'dart:convert';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import '../models/song.dart';

class AppDatabase {
  AppDatabase._();
  static final AppDatabase instance = AppDatabase._();

  Database? _db;

  // In-memory store for Flutter Web preview (sqflite is mobile-only)
  final Map<String, Song> _webSongs = {};
  final List<String> _webFavorites = [];
  final List<PlaylistModel> _webPlaylists = [];
  final Map<String, List<String>> _webPlaylistSongs = {};
  final List<String> _webHistory = [];
  final List<UserSignal> _webSignals = [];

  Future<Database> get database async {
    if (_db != null) return _db!;
    final dbPath = await getDatabasesPath();
    final fullPath = p.join(dbPath, 'ybpre_music.db');
    _db = await openDatabase(
      fullPath,
      version: 1,
      onCreate: _onCreate,
    );
    return _db!;
  }

  Future<void> _onCreate(Database db, int version) async {
    await db.execute('''
      CREATE TABLE songs (
        id TEXT PRIMARY KEY,
        title TEXT NOT NULL,
        artist TEXT NOT NULL,
        thumbnail_url TEXT NOT NULL,
        duration_ms INTEGER NOT NULL,
        album TEXT,
        genre TEXT,
        local_path TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE favorites (
        song_id TEXT PRIMARY KEY,
        added_at_ms INTEGER NOT NULL,
        FOREIGN KEY (song_id) REFERENCES songs(id) ON DELETE CASCADE
      )
    ''');

    await db.execute('''
      CREATE TABLE playlists (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        description TEXT,
        cover_url TEXT,
        created_at_ms INTEGER NOT NULL,
        is_system INTEGER NOT NULL DEFAULT 0
      )
    ''');

    await db.execute('''
      CREATE TABLE playlist_songs (
        playlist_id TEXT NOT NULL,
        song_id TEXT NOT NULL,
        position INTEGER NOT NULL,
        added_at_ms INTEGER NOT NULL,
        PRIMARY KEY (playlist_id, song_id),
        FOREIGN KEY (playlist_id) REFERENCES playlists(id) ON DELETE CASCADE,
        FOREIGN KEY (song_id) REFERENCES songs(id) ON DELETE CASCADE
      )
    ''');

    await db.execute('''
      CREATE TABLE listening_history (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        song_id TEXT NOT NULL,
        played_at_ms INTEGER NOT NULL,
        FOREIGN KEY (song_id) REFERENCES songs(id) ON DELETE CASCADE
      )
    ''');

    await db.execute('''
      CREATE TABLE user_signals (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        song_id TEXT NOT NULL,
        artist TEXT NOT NULL,
        signal_type TEXT NOT NULL,
        weight REAL NOT NULL,
        timestamp_ms INTEGER NOT NULL,
        hour_of_day INTEGER NOT NULL
      )
    ''');

    await db.execute(
      'CREATE INDEX idx_signals_time ON user_signals(timestamp_ms DESC)',
    );
    await db.execute(
      'CREATE INDEX idx_history_time ON listening_history(played_at_ms DESC)',
    );
  }

  // ---- Songs ----
  Future<void> upsertSong(Song song) async {
    if (kIsWeb) {
      final existing = _webSongs[song.id];
      _webSongs[song.id] = song.copyWith(
        localPath: song.localPath ?? existing?.localPath,
      );
      return;
    }
    final db = await database;
    // Preserve existing local_path if caller didn't pass one
    final existing = await db.query(
      'songs',
      columns: ['local_path'],
      where: 'id = ?',
      whereArgs: [song.id],
    );
    final existingPath = existing.isNotEmpty
        ? existing.first['local_path'] as String?
        : null;
    final merged = song.copyWith(localPath: song.localPath ?? existingPath);
    await db.insert(
      'songs',
      merged.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> updateSongLocalPath(Song song, String? localPath) async {
    if (kIsWeb) {
      _webSongs[song.id] = Song(
        id: song.id,
        title: song.title,
        artist: song.artist,
        thumbnailUrl: song.thumbnailUrl,
        durationMs: song.durationMs,
        album: song.album,
        genre: song.genre,
        localPath: localPath,
      );
      return;
    }
    final db = await database;
    await upsertSong(song);
    await db.update(
      'songs',
      {'local_path': localPath},
      where: 'id = ?',
      whereArgs: [song.id],
    );
  }

  Future<List<Song>> getDownloadedSongs() async {
    if (kIsWeb) {
      return _webSongs.values
          .where((s) => s.localPath != null && s.localPath!.isNotEmpty)
          .toList();
    }
    final db = await database;
    final rows = await db.query(
      'songs',
      where: "local_path IS NOT NULL AND local_path != ''",
    );
    return rows.map(Song.fromMap).toList();
  }

  // ---- Favorites ----
  Future<bool> toggleFavorite(Song song) async {
    if (kIsWeb) {
      _webSongs[song.id] = song;
      if (_webFavorites.contains(song.id)) {
        _webFavorites.remove(song.id);
        return false;
      } else {
        _webFavorites.insert(0, song.id);
        await recordSignal(song, SignalType.like);
        return true;
      }
    }
    final db = await database;
    await upsertSong(song);
    final existing = await db.query(
      'favorites',
      where: 'song_id = ?',
      whereArgs: [song.id],
    );
    if (existing.isNotEmpty) {
      await db.delete('favorites', where: 'song_id = ?', whereArgs: [song.id]);
      return false;
    } else {
      await db.insert('favorites', {
        'song_id': song.id,
        'added_at_ms': DateTime.now().millisecondsSinceEpoch,
      });
      await recordSignal(song, SignalType.like);
      return true;
    }
  }

  Future<List<Song>> getFavorites() async {
    if (kIsWeb) {
      return _webFavorites
          .map((id) => _webSongs[id])
          .whereType<Song>()
          .toList();
    }
    final db = await database;
    final rows = await db.rawQuery('''
      SELECT s.* FROM songs s
      INNER JOIN favorites f ON s.id = f.song_id
      ORDER BY f.added_at_ms DESC
    ''');
    return rows.map(Song.fromMap).toList();
  }

  // ---- Playlists ----
  Future<PlaylistModel> createPlaylist(String name, {String? description}) async {
    final id = 'pl_${DateTime.now().millisecondsSinceEpoch}';
    final now = DateTime.now().millisecondsSinceEpoch;
    final playlist = PlaylistModel(
      id: id,
      name: name.trim(),
      description: description?.trim(),
      createdAtMs: now,
    );
    if (kIsWeb) {
      _webPlaylists.insert(0, playlist);
      _webPlaylistSongs[id] = [];
      return playlist;
    }
    final db = await database;
    await db.insert('playlists', playlist.toMap());
    return playlist;
  }

  Future<void> deletePlaylist(String playlistId) async {
    if (kIsWeb) {
      _webPlaylists.removeWhere((p) => p.id == playlistId);
      _webPlaylistSongs.remove(playlistId);
      return;
    }
    final db = await database;
    await db.delete('playlist_songs', where: 'playlist_id = ?', whereArgs: [playlistId]);
    await db.delete('playlists', where: 'id = ?', whereArgs: [playlistId]);
  }

  Future<List<PlaylistModel>> getPlaylists() async {
    if (kIsWeb) {
      return _webPlaylists.map((p) {
        final ids = _webPlaylistSongs[p.id] ?? [];
        final firstCover = ids.isNotEmpty ? _webSongs[ids.first]?.thumbnailUrl : null;
        return PlaylistModel(
          id: p.id,
          name: p.name,
          description: p.description,
          coverUrl: p.coverUrl ?? firstCover,
          createdAtMs: p.createdAtMs,
          songCount: ids.length,
          isSystem: p.isSystem,
        );
      }).toList();
    }
    final db = await database;
    final rows = await db.rawQuery('''
      SELECT p.*, COUNT(ps.song_id) as song_count,
             (SELECT s.thumbnail_url FROM songs s
              INNER JOIN playlist_songs ps2 ON s.id = ps2.song_id
              WHERE ps2.playlist_id = p.id
              ORDER BY ps2.position ASC LIMIT 1) as first_cover
      FROM playlists p
      LEFT JOIN playlist_songs ps ON p.id = ps.playlist_id
      GROUP BY p.id
      ORDER BY p.created_at_ms DESC
    ''');
    return rows.map((row) {
      final map = Map<String, dynamic>.from(row);
      if ((map['cover_url'] as String?)?.isEmpty ?? true) {
        map['cover_url'] = row['first_cover'];
      }
      return PlaylistModel.fromMap(
        map,
        songCount: (row['song_count'] as int?) ?? 0,
      );
    }).toList();
  }

  Future<void> addSongToPlaylist(String playlistId, Song song) async {
    if (kIsWeb) {
      _webSongs[song.id] = song;
      final list = _webPlaylistSongs.putIfAbsent(playlistId, () => []);
      if (!list.contains(song.id)) {
        list.add(song.id);
      }
      await recordSignal(song, SignalType.addToPlaylist);
      return;
    }
    final db = await database;
    await upsertSong(song);
    final countResult = await db.rawQuery(
      'SELECT COALESCE(MAX(position), -1) + 1 as next_pos FROM playlist_songs WHERE playlist_id = ?',
      [playlistId],
    );
    final nextPos = (countResult.first['next_pos'] as int?) ?? 0;
    await db.insert(
      'playlist_songs',
      {
        'playlist_id': playlistId,
        'song_id': song.id,
        'position': nextPos,
        'added_at_ms': DateTime.now().millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
    await recordSignal(song, SignalType.addToPlaylist);
  }

  Future<void> removeSongFromPlaylist(String playlistId, String songId) async {
    if (kIsWeb) {
      _webPlaylistSongs[playlistId]?.remove(songId);
      return;
    }
    final db = await database;
    await db.delete(
      'playlist_songs',
      where: 'playlist_id = ? AND song_id = ?',
      whereArgs: [playlistId, songId],
    );
  }

  Future<List<Song>> getPlaylistSongs(String playlistId) async {
    if (kIsWeb) {
      final ids = _webPlaylistSongs[playlistId] ?? [];
      return ids.map((id) => _webSongs[id]).whereType<Song>().toList();
    }
    final db = await database;
    final rows = await db.rawQuery('''
      SELECT s.* FROM songs s
      INNER JOIN playlist_songs ps ON s.id = ps.song_id
      WHERE ps.playlist_id = ?
      ORDER BY ps.position ASC
    ''', [playlistId]);
    return rows.map(Song.fromMap).toList();
  }

  // ---- History ----
  Future<void> recordHistory(Song song) async {
    if (kIsWeb) {
      _webSongs[song.id] = song;
      _webHistory.remove(song.id);
      _webHistory.insert(0, song.id);
      return;
    }
    final db = await database;
    await upsertSong(song);
    await db.insert('listening_history', {
      'song_id': song.id,
      'played_at_ms': DateTime.now().millisecondsSinceEpoch,
    });
  }

  Future<List<Song>> getRecentHistory({int limit = 30}) async {
    if (kIsWeb) {
      return _webHistory
          .take(limit)
          .map((id) => _webSongs[id])
          .whereType<Song>()
          .toList();
    }
    final db = await database;
    final rows = await db.rawQuery('''
      SELECT s.* FROM songs s
      INNER JOIN (
        SELECT song_id, MAX(played_at_ms) as last_played
        FROM listening_history
        GROUP BY song_id
      ) h ON s.id = h.song_id
      ORDER BY h.last_played DESC
      LIMIT ?
    ''', [limit]);
    return rows.map(Song.fromMap).toList();
  }

  Future<Set<String>> getPlayedSongIdsWithinHours(int hours) async {
    if (kIsWeb) {
      return _webHistory.toSet();
    }
    final db = await database;
    final cutoff = DateTime.now()
        .subtract(Duration(hours: hours))
        .millisecondsSinceEpoch;
    final rows = await db.query(
      'listening_history',
      columns: ['song_id'],
      where: 'played_at_ms >= ?',
      whereArgs: [cutoff],
    );
    return rows.map((r) => r['song_id'] as String).toSet();
  }

  // ---- Personalization Signals ----
  Future<void> recordSignal(Song song, SignalType type) async {
    final now = DateTime.now();
    if (kIsWeb) {
      _webSongs[song.id] = song;
      _webSignals.insert(
        0,
        UserSignal(
          songId: song.id,
          artist: song.artist,
          signalType: type.name,
          weight: type.weight,
          timestampMs: now.millisecondsSinceEpoch,
          hourOfDay: now.hour,
        ),
      );
      return;
    }
    final db = await database;
    await upsertSong(song);
    await db.insert('user_signals', {
      'song_id': song.id,
      'artist': song.artist,
      'signal_type': type.name,
      'weight': type.weight,
      'timestamp_ms': now.millisecondsSinceEpoch,
      'hour_of_day': now.hour,
    });
  }

  Future<List<UserSignal>> getRecentSignals({int limit = 500}) async {
    if (kIsWeb) {
      return _webSignals.take(limit).toList();
    }
    final db = await database;
    final rows = await db.query(
      'user_signals',
      orderBy: 'timestamp_ms DESC',
      limit: limit,
    );
    return rows.map(UserSignal.fromMap).toList();
  }

  Future<Set<String>> getDislikedSongIds() async {
    if (kIsWeb) {
      return _webSignals
          .where((s) => s.signalType == SignalType.dislike.name)
          .map((s) => s.songId)
          .toSet();
    }
    final db = await database;
    final rows = await db.query(
      'user_signals',
      columns: ['song_id'],
      where: 'signal_type = ?',
      whereArgs: [SignalType.dislike.name],
    );
    return rows.map((r) => r['song_id'] as String).toSet();
  }

  Future<Song?> getSongById(String id) async {
    if (kIsWeb) {
      return _webSongs[id];
    }
    final db = await database;
    final rows = await db.query('songs', where: 'id = ?', whereArgs: [id]);
    if (rows.isEmpty) return null;
    return Song.fromMap(rows.first);
  }

  // ---- Backup & Restore (JSON) ----
  Future<String> exportBackupJson() async {
    final favorites = await getFavorites();
    final playlists = await getPlaylists();
    final playlistMap = <String, dynamic>{};
    for (final pl in playlists) {
      final songs = await getPlaylistSongs(pl.id);
      playlistMap[pl.name] = {
        'description': pl.description,
        'songs': songs.map((s) => s.toMap()).toList(),
      };
    }
    return jsonEncode({
      'version': 1,
      'exported_at': DateTime.now().toIso8601String(),
      'favorites': favorites.map((s) => s.toMap()).toList(),
      'playlists': playlistMap,
    });
  }
}
