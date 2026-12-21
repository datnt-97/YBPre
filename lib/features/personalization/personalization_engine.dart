import 'dart:math' as math;
import '../../core/database/app_database.dart';
import '../../core/models/song.dart';
import '../../core/services/youtube_service.dart';

class HomeFeedData {
  const HomeFeedData({
    required this.greeting,
    required this.subtitle,
    required this.quickPicks,
    required this.dailyMixTitle,
    required this.dailyMixSongs,
    required this.recentlyPlayed,
    required this.isPersonalized,
  });

  final String greeting;
  final String subtitle;
  final List<Song> quickPicks;
  final String dailyMixTitle;
  final List<Song> dailyMixSongs;
  final List<Song> recentlyPlayed;
  final bool isPersonalized;
}

class PersonalizationEngine {
  PersonalizationEngine({
    required this._db,
    required this._yt,
  });

  final AppDatabase _db;
  final YouTubeService _yt;

  // Half-life = 30 days => lambda = ln(2) / 30
  static final double _decayLambda = math.log(2) / 30.0;

  /// Compute time-decayed affinity scores per artist and per song
  Future<({Map<String, double> artistScores, Map<String, double> songScores})>
      computeAffinityScores() async {
    final signals = await _db.getRecentSignals(limit: 500);
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final currentHour = DateTime.now().hour;

    final artistScores = <String, double>{};
    final songScores = <String, double>{};

    for (final s in signals) {
      final ageDays = (nowMs - s.timestampMs) / (1000 * 60 * 60 * 24);
      final decay = math.exp(-_decayLambda * ageDays.clamp(0, 365));

      // Context-aware time-of-day boost (+20% if within ±3 hours)
      final hourDiff = (currentHour - s.hourOfDay).abs();
      final circularDiff = math.min(hourDiff, 24 - hourDiff);
      final timeBoost = circularDiff <= 3 ? 1.2 : 1.0;

      final effectiveWeight = s.weight * decay * timeBoost;
      final normalizedArtist = s.artist.toLowerCase().trim();

      artistScores[normalizedArtist] =
          (artistScores[normalizedArtist] ?? 0.0) + effectiveWeight;
      songScores[s.songId] = (songScores[s.songId] ?? 0.0) + effectiveWeight;
    }

    return (artistScores: artistScores, songScores: songScores);
  }

  /// Build personalized Home Feed (with cold-start fallback for brand new users)
  Future<HomeFeedData> buildHomeFeed() async {
    final (greeting, subtitle) = _getTimeGreeting();
    final recent = await _db.getRecentHistory(limit: 15);
    final disliked = await _db.getDislikedSongIds();
    final scores = await computeAffinityScores();

    final hasProfile = scores.songScores.isNotEmpty;

    if (!hasProfile) {
      // Cold start: fetch single tracks (<= 10 min) so buffering & playback are instant
      final discovery = await _yt.searchSongs(
        'Vpop official music video lyrics',
        limit: 12,
        maxDurationMinutes: 10,
      );
      final mix = await _yt.searchSongs(
        'acoustic chill viet official audio',
        limit: 10,
        maxDurationMinutes: 10,
      );
      // Pre-warm top 2 tracks in background for instant first tap
      for (final s in discovery.take(2)) {
        _yt.prefetchAudioUrl(s.id);
      }
      return HomeFeedData(
        greeting: greeting,
        subtitle: 'Bắt đầu nghe nhạc để YBPre học gu của bạn',
        quickPicks: discovery,
        dailyMixTitle: 'Khám phá Chill & Acoustic',
        dailyMixSongs: mix,
        recentlyPlayed: recent,
        isPersonalized: false,
      );
    }

    // Pick top seed songs for Candidate Generation
    final sortedSongs = scores.songScores.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final topSeedIds = sortedSongs
        .where((e) => e.value > 0 && !disliked.contains(e.key))
        .take(2)
        .map((e) => e.key)
        .toList();

    final candidates = <Song>[];
    final seenIds = <String>{};

    for (final seedId in topSeedIds) {
      final related = await _yt.getRelatedSongs(seedId, limit: 12);
      for (final song in related) {
        if (!disliked.contains(song.id) && seenIds.add(song.id)) {
          candidates.add(song);
        }
      }
    }

    // Re-rank candidates using user's affinity + novelty
    final playedRecently = await _db.getPlayedSongIdsWithinHours(24);
    final ranked = _reRankCandidates(
      candidates,
      artistScores: scores.artistScores,
      songScores: scores.songScores,
      playedRecently: playedRecently,
    );

    // Top artist for Daily Mix
    final sortedArtists = scores.artistScores.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final topArtist =
        sortedArtists.isNotEmpty ? sortedArtists.first.key : 'nhạc hay';

    List<Song> dailyMix = ranked.skip(8).take(12).toList();
    if (dailyMix.length < 5) {
      dailyMix = await _yt.searchSongs('$topArtist official audio', limit: 10);
    }

    return HomeFeedData(
      greeting: greeting,
      subtitle: subtitle,
      quickPicks: ranked.take(10).toList(),
      dailyMixTitle: 'Daily Mix • Dành riêng cho bạn',
      dailyMixSongs: dailyMix,
      recentlyPlayed: recent,
      isPersonalized: true,
    );
  }

  /// Smart Autoplay: returns personalized next tracks when queue finishes
  Future<List<Song>> getSmartAutoplayTracks(Song currentSong) async {
    final related = await _yt.getRelatedSongs(currentSong.id, limit: 15);
    if (related.isEmpty) return [];

    final disliked = await _db.getDislikedSongIds();
    final playedRecently = await _db.getPlayedSongIdsWithinHours(6);
    final scores = await computeAffinityScores();

    final filtered = related.where((s) => !disliked.contains(s.id)).toList();
    return _reRankCandidates(
      filtered,
      artistScores: scores.artistScores,
      songScores: scores.songScores,
      playedRecently: playedRecently,
    ).take(8).toList();
  }

  List<Song> _reRankCandidates(
    List<Song> candidates, {
    required Map<String, double> artistScores,
    required Map<String, double> songScores,
    required Set<String> playedRecently,
  }) {
    final rng = math.Random();
    final scored = candidates.map((song) {
      final artistScore = artistScores[song.artist.toLowerCase().trim()] ?? 0.0;
      final trackScore = songScores[song.id] ?? 0.0;
      final noveltyBonus = trackScore == 0 ? 1.5 : 0.0; // Explore 20% fresh songs
      final repeatPenalty = playedRecently.contains(song.id) ? -4.0 : 0.0;
      final jitter = rng.nextDouble() * 0.8;

      final total = (artistScore * 0.6) +
          (trackScore * 0.4) +
          noveltyBonus +
          repeatPenalty +
          jitter;
      return (song: song, score: total);
    }).toList();

    scored.sort((a, b) => b.score.compareTo(a.score));
    return scored.map((e) => e.song).toList();
  }

  (String, String) _getTimeGreeting() {
    final hour = DateTime.now().hour;
    if (hour >= 5 && hour < 12) {
      return ('Chào buổi sáng', 'Năng lượng tích cực cho ngày mới');
    } else if (hour >= 12 && hour < 18) {
      return ('Chào buổi chiều', 'Giai điệu tập trung & thư giãn');
    } else if (hour >= 18 && hour < 22) {
      return ('Chào buổi tối', 'Thả lỏng cùng danh sách hợp gu');
    } else {
      return ('Nhạc đêm khuya', 'Giai điệu dịu êm dành riêng cho bạn');
    }
  }
}
