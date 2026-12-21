import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'app/main_shell.dart';
import 'app/providers.dart';
import 'app/theme/app_theme.dart';
import 'core/audio/yb_audio_handler.dart';
import 'core/database/app_database.dart';
import 'core/services/sponsorblock_service.dart';
import 'core/services/youtube_service.dart';
import 'features/personalization/personalization_engine.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  final youtubeService = YouTubeService();
  final sponsorBlockService = SponsorBlockService();
  final database = AppDatabase.instance;
  final personalization = PersonalizationEngine(
    db: database,
    yt: youtubeService,
  );

  final audioHandler = await AudioService.init<YbAudioHandler>(
    builder: () => YbAudioHandler(
      youtubeService: youtubeService,
      sponsorBlockService: sponsorBlockService,
      onTrackSignal: (song, signal) => database.recordSignal(song, signal),
      onNeedAutoplay: (song) => personalization.getSmartAutoplayTracks(song),
      localPathLookup: (songId) async =>
          (await database.getSongById(songId))?.localPath,
    ),
    config: const AudioServiceConfig(
      androidNotificationChannelId: 'com.ybpre.music.channel.audio',
      androidNotificationChannelName: 'YBPre Music Playback',
      androidNotificationOngoing: true,
      androidStopForegroundOnPause: true,
    ),
  );

  runApp(
    ProviderScope(
      overrides: [
        youtubeServiceProvider.overrideWithValue(youtubeService),
        sponsorBlockServiceProvider.overrideWithValue(sponsorBlockService),
        databaseProvider.overrideWithValue(database),
        personalizationEngineProvider.overrideWithValue(personalization),
        audioHandlerProvider.overrideWithValue(audioHandler),
      ],
      child: const YbPreApp(),
    ),
  );
}

class YbPreApp extends ConsumerWidget {
  const YbPreApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);

    return MaterialApp(
      title: 'YBPre Music',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.dark(amoled: settings.amoledDark),
      home: const MainShell(),
    );
  }
}
