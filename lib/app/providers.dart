import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../core/audio/yb_audio_handler.dart';
import '../core/database/app_database.dart';
import '../core/models/song.dart';
import '../core/services/download_service.dart';
import '../core/services/lyrics_service.dart';
import '../core/services/sponsorblock_service.dart';
import '../core/services/youtube_service.dart';
import '../features/personalization/personalization_engine.dart';

// ---- App Version Info ----
final appInfoProvider = FutureProvider<PackageInfo>((ref) {
  return PackageInfo.fromPlatform();
});

// ---- Core Singletons ----
final youtubeServiceProvider = Provider<YouTubeService>((ref) {
  final service = YouTubeService();
  ref.onDispose(service.dispose);
  return service;
});

final lyricsServiceProvider = Provider<LyricsService>((ref) {
  return LyricsService();
});

final sponsorBlockServiceProvider = Provider<SponsorBlockService>((ref) {
  return SponsorBlockService();
});

final databaseProvider = Provider<AppDatabase>((ref) {
  return AppDatabase.instance;
});

final downloadServiceProvider = Provider<DownloadService>((ref) {
  return DownloadService(
    yt: ref.watch(youtubeServiceProvider),
    db: ref.watch(databaseProvider),
  );
});

/// Overridden in main() after AudioService.init completes
final audioHandlerProvider = Provider<YbAudioHandler>((ref) {
  throw UnimplementedError('audioHandlerProvider must be overridden in main()');
});

final personalizationEngineProvider = Provider<PersonalizationEngine>((ref) {
  return PersonalizationEngine(
    db: ref.watch(databaseProvider),
    yt: ref.watch(youtubeServiceProvider),
  );
});

// ---- Audio Reactive Streams ----
final currentSongProvider = StreamProvider<Song?>((ref) {
  return ref.watch(audioHandlerProvider).currentSong$;
});

final queueSongsProvider = StreamProvider<List<Song>>((ref) {
  return ref.watch(audioHandlerProvider).songsQueue$;
});

final isLoadingAudioProvider = StreamProvider<bool>((ref) {
  return ref.watch(audioHandlerProvider).isLoadingStream$;
});

final positionDataProvider = StreamProvider<PositionData>((ref) {
  return ref.watch(audioHandlerProvider).positionDataStream;
});

final sleepTimerEndProvider = StreamProvider<DateTime?>((ref) {
  return ref.watch(audioHandlerProvider).sleepTimerEnd$;
});

final playbackSpeedProvider = StreamProvider<double>((ref) {
  return ref.watch(audioHandlerProvider).playbackSpeed$;
});

final eqPresetProvider = StreamProvider<EqualizerPreset>((ref) {
  return ref.watch(audioHandlerProvider).eqPreset$;
});

final sponsorSkipNoticeProvider = StreamProvider<String?>((ref) {
  return ref.watch(audioHandlerProvider).sponsorSkipNotice$;
});

// ---- Settings ----
class AppSettings {
  const AppSettings({
    this.amoledDark = false,
    this.audioQuality = AudioQuality.high,
    this.smartAutoplay = true,
    this.sponsorBlockEnabled = false,
    this.skipSilenceEnabled = false,
    this.loudnessBoostEnabled = false,
    this.dynamicPlayerTheme = true,
    this.proxyBaseUrl = 'http://127.0.0.1:8787',
    this.proxyApiKey = '',
  });

  final bool amoledDark;
  final AudioQuality audioQuality;
  final bool smartAutoplay;
  final bool sponsorBlockEnabled;
  final bool skipSilenceEnabled;
  final bool loudnessBoostEnabled;
  final bool dynamicPlayerTheme;
  final String proxyBaseUrl;
  final String proxyApiKey;

  AppSettings copyWith({
    bool? amoledDark,
    AudioQuality? audioQuality,
    bool? smartAutoplay,
    bool? sponsorBlockEnabled,
    bool? skipSilenceEnabled,
    bool? loudnessBoostEnabled,
    bool? dynamicPlayerTheme,
    String? proxyBaseUrl,
    String? proxyApiKey,
  }) {
    return AppSettings(
      amoledDark: amoledDark ?? this.amoledDark,
      audioQuality: audioQuality ?? this.audioQuality,
      smartAutoplay: smartAutoplay ?? this.smartAutoplay,
      sponsorBlockEnabled: sponsorBlockEnabled ?? this.sponsorBlockEnabled,
      skipSilenceEnabled: skipSilenceEnabled ?? this.skipSilenceEnabled,
      loudnessBoostEnabled: loudnessBoostEnabled ?? this.loudnessBoostEnabled,
      dynamicPlayerTheme: dynamicPlayerTheme ?? this.dynamicPlayerTheme,
      proxyBaseUrl: proxyBaseUrl ?? this.proxyBaseUrl,
      proxyApiKey: proxyApiKey ?? this.proxyApiKey,
    );
  }
}

class SettingsNotifier extends Notifier<AppSettings> {
  @override
  AppSettings build() {
    _load();
    return const AppSettings();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final amoled = prefs.getBool('amoled_dark') ?? false;
    final qualityIdx = prefs.getInt('audio_quality') ?? AudioQuality.high.index;
    final autoplay = prefs.getBool('smart_autoplay') ?? true;
    final sponsorBlock = prefs.getBool('sponsor_block') ?? false;
    final skipSilence = prefs.getBool('skip_silence') ?? false;
    final loudnessBoost = prefs.getBool('loudness_boost') ?? false;
    final dynamicTheme = prefs.getBool('dynamic_theme') ?? true;
    final proxyUrl = prefs.getString('proxy_base_url') ?? 'http://127.0.0.1:8787';
    final proxyKey = prefs.getString('proxy_api_key') ?? '';
    final quality = AudioQuality
        .values[qualityIdx.clamp(0, AudioQuality.values.length - 1)];

    state = AppSettings(
      amoledDark: amoled,
      audioQuality: quality,
      smartAutoplay: autoplay,
      sponsorBlockEnabled: sponsorBlock,
      skipSilenceEnabled: skipSilence,
      loudnessBoostEnabled: loudnessBoost,
      dynamicPlayerTheme: dynamicTheme,
      proxyBaseUrl: proxyUrl,
      proxyApiKey: proxyKey,
    );

    ref.read(youtubeServiceProvider).setProxyConfig(proxyUrl, apiKey: proxyKey);
    final handler = ref.read(audioHandlerProvider);
    handler.setAudioQuality(quality);
    handler.setAutoplayEnabled(autoplay);
    handler.setSponsorBlockEnabled(sponsorBlock);
    await handler.setSkipSilenceEnabled(skipSilence);
    await handler.setLoudnessBoostEnabled(loudnessBoost);
  }

  Future<void> setAmoledDark(bool value) async {
    state = state.copyWith(amoledDark: value);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('amoled_dark', value);
  }

  Future<void> setAudioQuality(AudioQuality quality) async {
    state = state.copyWith(audioQuality: quality);
    ref.read(audioHandlerProvider).setAudioQuality(quality);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('audio_quality', quality.index);
  }

  Future<void> setSmartAutoplay(bool enabled) async {
    state = state.copyWith(smartAutoplay: enabled);
    ref.read(audioHandlerProvider).setAutoplayEnabled(enabled);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('smart_autoplay', enabled);
  }

  Future<void> setSponsorBlockEnabled(bool enabled) async {
    state = state.copyWith(sponsorBlockEnabled: enabled);
    ref.read(audioHandlerProvider).setSponsorBlockEnabled(enabled);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('sponsor_block', enabled);
  }

  Future<void> setSkipSilenceEnabled(bool enabled) async {
    state = state.copyWith(skipSilenceEnabled: enabled);
    await ref.read(audioHandlerProvider).setSkipSilenceEnabled(enabled);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('skip_silence', enabled);
  }

  Future<void> setLoudnessBoostEnabled(bool enabled) async {
    state = state.copyWith(loudnessBoostEnabled: enabled);
    await ref.read(audioHandlerProvider).setLoudnessBoostEnabled(enabled);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('loudness_boost', enabled);
  }

  Future<void> setDynamicPlayerTheme(bool enabled) async {
    state = state.copyWith(dynamicPlayerTheme: enabled);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('dynamic_theme', enabled);
  }

  Future<void> setProxyConfig(String url, {String? apiKey}) async {
    final cleanUrl = url.trim().replaceAll(RegExp(r'/+$'), '');
    final cleanKey = (apiKey ?? state.proxyApiKey).trim();
    state = state.copyWith(proxyBaseUrl: cleanUrl, proxyApiKey: cleanKey);
    ref.read(youtubeServiceProvider).setProxyConfig(cleanUrl, apiKey: cleanKey);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('proxy_base_url', cleanUrl);
    await prefs.setString('proxy_api_key', cleanKey);
  }

  Future<void> setProxyBaseUrl(String url) => setProxyConfig(url);
}

final settingsProvider = NotifierProvider<SettingsNotifier, AppSettings>(
  SettingsNotifier.new,
);

// ---- Offline Downloads ----
class DownloadProgressNotifier extends Notifier<Map<String, double>> {
  @override
  Map<String, double> build() => const {};

  void setProgress(String songId, double progress) {
    state = {...state, songId: progress};
  }

  void clearProgress(String songId) {
    final next = Map<String, double>.from(state)..remove(songId);
    state = next;
  }
}

final downloadProgressProvider =
    NotifierProvider<DownloadProgressNotifier, Map<String, double>>(
  DownloadProgressNotifier.new,
);

class DownloadsNotifier extends AsyncNotifier<List<Song>> {
  @override
  Future<List<Song>> build() async {
    return ref.read(databaseProvider).getDownloadedSongs();
  }

  Future<void> download(Song song) async {
    final progressNotifier = ref.read(downloadProgressProvider.notifier);
    progressNotifier.setProgress(song.id, 0.05);
    try {
      final quality = ref.read(settingsProvider).audioQuality;
      await ref.read(downloadServiceProvider).downloadSong(
        song,
        quality: quality,
        onProgress: (p) => progressNotifier.setProgress(song.id, p),
      );
      state = AsyncData(await ref.read(databaseProvider).getDownloadedSongs());
      ref.invalidate(offlineStorageBytesProvider);
    } finally {
      progressNotifier.clearProgress(song.id);
    }
  }

  Future<void> remove(Song song) async {
    await ref.read(downloadServiceProvider).deleteDownloadedSong(song);
    state = AsyncData(await ref.read(databaseProvider).getDownloadedSongs());
    ref.invalidate(offlineStorageBytesProvider);
  }

  Future<void> clearAll() async {
    await ref.read(downloadServiceProvider).clearAllOfflineDownloads();
    state = const AsyncData([]);
    ref.invalidate(offlineStorageBytesProvider);
  }
}

final downloadsProvider = AsyncNotifierProvider<DownloadsNotifier, List<Song>>(
  DownloadsNotifier.new,
);

final offlineStorageBytesProvider = FutureProvider<int>((ref) {
  return ref.read(downloadServiceProvider).getOfflineStorageBytes();
});

// ---- Library State (Favorites, Playlists, History) ----
class FavoritesNotifier extends AsyncNotifier<List<Song>> {
  @override
  Future<List<Song>> build() async {
    return ref.read(databaseProvider).getFavorites();
  }

  Future<bool> toggle(Song song) async {
    final isNowFav = await ref.read(databaseProvider).toggleFavorite(song);
    state = AsyncData(await ref.read(databaseProvider).getFavorites());
    return isNowFav;
  }
}

final favoritesProvider = AsyncNotifierProvider<FavoritesNotifier, List<Song>>(
  FavoritesNotifier.new,
);

class PlaylistsNotifier extends AsyncNotifier<List<PlaylistModel>> {
  @override
  Future<List<PlaylistModel>> build() async {
    return ref.read(databaseProvider).getPlaylists();
  }

  Future<PlaylistModel> create(String name, {String? description}) async {
    final pl = await ref
        .read(databaseProvider)
        .createPlaylist(name, description: description);
    state = AsyncData(await ref.read(databaseProvider).getPlaylists());
    return pl;
  }

  Future<void> delete(String id) async {
    await ref.read(databaseProvider).deletePlaylist(id);
    state = AsyncData(await ref.read(databaseProvider).getPlaylists());
  }

  Future<void> addSong(String playlistId, Song song) async {
    await ref.read(databaseProvider).addSongToPlaylist(playlistId, song);
    state = AsyncData(await ref.read(databaseProvider).getPlaylists());
  }

  Future<void> importFromYouTube(String urlOrId) async {
    final result = await ref.read(youtubeServiceProvider).importPlaylist(urlOrId);
    final pl = await ref.read(databaseProvider).createPlaylist(
          result.title,
          description: 'Nhập từ YouTube',
        );
    for (final song in result.songs) {
      await ref.read(databaseProvider).addSongToPlaylist(pl.id, song);
    }
    state = AsyncData(await ref.read(databaseProvider).getPlaylists());
  }
}

final playlistsProvider =
    AsyncNotifierProvider<PlaylistsNotifier, List<PlaylistModel>>(
  PlaylistsNotifier.new,
);

final historyProvider = FutureProvider<List<Song>>((ref) async {
  ref.watch(currentSongProvider);
  return ref.read(databaseProvider).getRecentHistory(limit: 30);
});

// ---- Personalized Home Feed ----
final homeFeedProvider = FutureProvider<HomeFeedData>((ref) async {
  return ref.read(personalizationEngineProvider).buildHomeFeed();
});

// ---- Lyrics for current song ----
final currentLyricsProvider = FutureProvider.family<LyricsResult, Song>((ref, song) {
  return ref.read(lyricsServiceProvider).getLyrics(song);
});
