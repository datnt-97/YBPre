import 'dart:ui';
import 'package:audio_service/audio_service.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../app/providers.dart';
import '../../app/theme/app_theme.dart';
import '../../core/audio/yb_audio_handler.dart';
import '../../core/models/song.dart';
import '../../core/widgets/song_tile.dart';
import 'equalizer_sheet.dart';

class FullPlayerScreen extends ConsumerStatefulWidget {
  const FullPlayerScreen({super.key});

  @override
  ConsumerState<FullPlayerScreen> createState() => _FullPlayerScreenState();
}

class _FullPlayerScreenState extends ConsumerState<FullPlayerScreen> {
  bool _showLyrics = false;
  String? _extractedSongId;
  Color _dynamicAccent = AppTheme.primaryAccent;
  Color _dynamicBgTint = const Color(0xFF1A1625);
  double? _dragPositionMs;

  Future<void> _extractDynamicColors(Song song) async {
    if (_extractedSongId == song.id || song.thumbnailUrl.isEmpty) return;
    _extractedSongId = song.id;
    try {
      final scheme = await ColorScheme.fromImageProvider(
        provider: CachedNetworkImageProvider(song.thumbnailUrl),
        brightness: Brightness.dark,
      );
      if (mounted && _extractedSongId == song.id) {
        setState(() {
          _dynamicAccent = scheme.primary;
          _dynamicBgTint = scheme.primaryContainer;
        });
      }
    } catch (_) {
      // Keep default colors if image extraction fails
    }
  }

  @override
  Widget build(BuildContext context) {
    final currentSong = ref.watch(currentSongProvider).asData?.value;
    if (currentSong == null) {
      return const Scaffold(
        body: Center(child: Text('Chưa có bài hát nào đang phát')),
      );
    }

    // Clear any in-progress slider drag position when the active song changes
    ref.listen<AsyncValue<Song?>>(currentSongProvider, (prev, next) {
      if (prev?.asData?.value?.id != next.asData?.value?.id &&
          _dragPositionMs != null &&
          mounted) {
        setState(() => _dragPositionMs = null);
      }
    });

    // Notify user when SponsorBlock skips a non-music segment
    ref.listen<AsyncValue<String?>>(sponsorSkipNoticeProvider, (_, next) {
      final msg = next.asData?.value;
      if (msg != null && msg.isNotEmpty && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(msg),
            duration: const Duration(seconds: 2),
          ),
        );
      }
    });

    final settings = ref.watch(settingsProvider);
    if (settings.dynamicPlayerTheme && _extractedSongId != currentSong.id) {
      _extractDynamicColors(currentSong);
    }

    final accent =
        settings.dynamicPlayerTheme ? _dynamicAccent : AppTheme.primaryAccent;
    final bgTint =
        settings.dynamicPlayerTheme ? _dynamicBgTint : const Color(0xFF1A1625);

    final handler = ref.watch(audioHandlerProvider);
    final posData = ref.watch(positionDataProvider).asData?.value;
    final isLoading = ref.watch(isLoadingAudioProvider).asData?.value ?? false;
    final favorites = ref.watch(favoritesProvider).asData?.value ?? [];
    final isFav = favorites.any((s) => s.id == currentSong.id);
    final downloads = ref.watch(downloadsProvider).asData?.value ?? [];
    final isDownloaded = downloads.any((s) => s.id == currentSong.id);
    final downloadProgress =
        ref.watch(downloadProgressProvider)[currentSong.id];
    final sleepEnd = ref.watch(sleepTimerEndProvider).asData?.value;
    final speed = ref.watch(playbackSpeedProvider).asData?.value ?? 1.0;
    final eqPreset =
        ref.watch(eqPresetProvider).asData?.value ?? EqualizerPreset.flat;

    final position = posData?.position ?? Duration.zero;
    final buffered = posData?.bufferedPosition ?? Duration.zero;
    final duration = posData?.duration ?? currentSong.duration;
    final maxMs = duration.inMilliseconds.toDouble().clamp(1.0, double.infinity);
    final displayPosMs = (_dragPositionMs ?? position.inMilliseconds.toDouble())
        .clamp(0.0, maxMs);
    final bufferedMs = buffered.inMilliseconds.toDouble().clamp(0.0, maxMs);

    return Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          // Blurred album art atmospheric background
          CachedNetworkImage(
            imageUrl: currentSong.thumbnailUrl,
            fit: BoxFit.cover,
            errorWidget: (_, _, _) => Container(color: const Color(0xFF141622)),
          ),
          BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 48, sigmaY: 48),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 500),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    bgTint.withValues(alpha: 0.55),
                    const Color(0xFF0E0F14).withValues(alpha: 0.90),
                    const Color(0xFF0E0F14),
                  ],
                ),
              ),
            ),
          ),

          SafeArea(
            child: Column(
              children: [
                // Top Bar
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      IconButton(
                        icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 30),
                        onPressed: () => Navigator.pop(context),
                      ),
                      Column(
                        children: [
                          Text(
                            isDownloaded ? 'PHÁT OFFLINE' : 'ĐANG PHÁT',
                            style: TextStyle(
                              fontSize: 11,
                              letterSpacing: 1.5,
                              color: isDownloaded
                                  ? Colors.greenAccent
                                  : Colors.white.withValues(alpha: 0.65),
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const Text(
                            'YBPre Audio',
                            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                          ),
                        ],
                      ),
                      IconButton(
                        icon: const Icon(Icons.more_vert_rounded),
                        onPressed: () =>
                            showSongOptionsSheet(context, ref, currentSong),
                      ),
                    ],
                  ),
                ),

                // Center Area: Artwork OR Synced Lyrics
                Expanded(
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 280),
                    child: _showLyrics
                        ? _LyricsPanel(song: currentSong, position: position)
                        : Padding(
                            key: const ValueKey('artwork'),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 28,
                              vertical: 16,
                            ),
                            child: Center(
                              child: AspectRatio(
                                aspectRatio: 1,
                                child: Container(
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(20),
                                    boxShadow: [
                                      BoxShadow(
                                        color: accent.withValues(alpha: 0.25),
                                        blurRadius: 32,
                                        offset: const Offset(0, 14),
                                      ),
                                    ],
                                  ),
                                  clipBehavior: Clip.antiAlias,
                                  child: CachedNetworkImage(
                                    imageUrl: currentSong.thumbnailUrl,
                                    fit: BoxFit.cover,
                                    errorWidget: (_, _, _) => Container(
                                      color: Colors.white10,
                                      child: const Icon(
                                        Icons.music_note_rounded,
                                        size: 72,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                  ),
                ),

                // Song Info + Download + Favorite
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              currentSong.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 21,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              currentSong.artist,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 15,
                                color: Colors.white.withValues(alpha: 0.72),
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (downloadProgress != null)
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          child: SizedBox(
                            width: 24,
                            height: 24,
                            child: CircularProgressIndicator(
                              value: downloadProgress,
                              strokeWidth: 2.5,
                              color: accent,
                            ),
                          ),
                        )
                      else
                        IconButton(
                          tooltip: isDownloaded ? 'Đã tải Offline' : 'Tải nghe Offline',
                          icon: Icon(
                            isDownloaded
                                ? Icons.download_done_rounded
                                : Icons.download_outlined,
                            color: isDownloaded ? Colors.greenAccent : Colors.white70,
                          ),
                          onPressed: () async {
                            try {
                              if (isDownloaded) {
                                await ref
                                    .read(downloadsProvider.notifier)
                                    .remove(currentSong);
                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                      content: Text('Đã xóa bản tải Offline'),
                                    ),
                                  );
                                }
                              } else {
                                await ref
                                    .read(downloadsProvider.notifier)
                                    .download(currentSong);
                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                      content: Text('Đã tải xong để nghe Offline!'),
                                    ),
                                  );
                                }
                              }
                            } catch (e) {
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text('Lỗi tải Offline: $e'),
                                  ),
                                );
                              }
                            }
                          },
                        ),
                      IconButton(
                        icon: Icon(
                          isFav
                              ? Icons.favorite_rounded
                              : Icons.favorite_border_rounded,
                          color: isFav ? accent : Colors.white,
                          size: 28,
                        ),
                        onPressed: () =>
                            ref.read(favoritesProvider.notifier).toggle(currentSong),
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 12),

                // Seekbar with Preload/Buffer Bar & Smooth Click/Drag-to-Seek
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Column(
                    children: [
                      SliderTheme(
                        data: SliderTheme.of(context).copyWith(
                          activeTrackColor: accent,
                          secondaryActiveTrackColor:
                              Colors.white.withValues(alpha: 0.36),
                          inactiveTrackColor: Colors.white.withValues(alpha: 0.14),
                          overlayColor: accent.withValues(alpha: 0.2),
                        ),
                        child: Slider(
                          value: displayPosMs,
                          secondaryTrackValue: bufferedMs,
                          max: maxMs,
                          onChangeStart: (v) {
                            setState(() => _dragPositionMs = v);
                          },
                          onChanged: (v) {
                            setState(() => _dragPositionMs = v);
                          },
                          onChangeEnd: (v) {
                            setState(() => _dragPositionMs = null);
                            handler.seek(Duration(milliseconds: v.round()));
                          },
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              formatDuration(
                                Duration(milliseconds: displayPosMs.round()),
                              ),
                              style: TextStyle(
                                fontSize: 12,
                                color: Colors.white.withValues(alpha: 0.65),
                              ),
                            ),
                            Text(
                              formatDuration(duration),
                              style: TextStyle(
                                fontSize: 12,
                                color: Colors.white.withValues(alpha: 0.65),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 8),

                // Playback Controls
                StreamBuilder<PlaybackState>(
                  stream: handler.playbackState,
                  builder: (context, snapshot) {
                    final state = snapshot.data;
                    final playing = state?.playing ?? false;
                    final repeat = state?.repeatMode ?? AudioServiceRepeatMode.none;
                    final shuffle =
                        (state?.shuffleMode ?? AudioServiceShuffleMode.none) !=
                            AudioServiceShuffleMode.none;

                    return Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                        children: [
                          IconButton(
                            icon: Icon(
                              Icons.shuffle_rounded,
                              color: shuffle ? accent : Colors.white70,
                            ),
                            onPressed: () => handler.setShuffleMode(
                              shuffle
                                  ? AudioServiceShuffleMode.none
                                  : AudioServiceShuffleMode.all,
                            ),
                          ),
                          IconButton(
                            icon: const Icon(Icons.skip_previous_rounded, size: 38),
                            onPressed: handler.skipToPrevious,
                          ),
                          Container(
                            width: 68,
                            height: 68,
                            decoration: const BoxDecoration(
                              shape: BoxShape.circle,
                              color: Colors.white,
                            ),
                            child: isLoading
                                ? const Center(
                                    child: SizedBox(
                                      width: 28,
                                      height: 28,
                                      child: CircularProgressIndicator(
                                        color: Colors.black,
                                        strokeWidth: 3,
                                      ),
                                    ),
                                  )
                                : IconButton(
                                    icon: Icon(
                                      playing
                                          ? Icons.pause_rounded
                                          : Icons.play_arrow_rounded,
                                      color: Colors.black,
                                      size: 38,
                                    ),
                                    onPressed:
                                        playing ? handler.pause : handler.play,
                                  ),
                          ),
                          IconButton(
                            icon: const Icon(Icons.skip_next_rounded, size: 38),
                            onPressed: handler.skipToNext,
                          ),
                          IconButton(
                            icon: Icon(
                              repeat == AudioServiceRepeatMode.one
                                  ? Icons.repeat_one_rounded
                                  : Icons.repeat_rounded,
                              color: repeat != AudioServiceRepeatMode.none
                                  ? accent
                                  : Colors.white70,
                            ),
                            onPressed: () {
                              final next = switch (repeat) {
                                AudioServiceRepeatMode.none =>
                                  AudioServiceRepeatMode.all,
                                AudioServiceRepeatMode.all =>
                                  AudioServiceRepeatMode.one,
                                _ => AudioServiceRepeatMode.none,
                              };
                              handler.setRepeatMode(next);
                            },
                          ),
                        ],
                      ),
                    );
                  },
                ),

                const SizedBox(height: 16),

                // Advanced Bottom Action Row: Lyrics, EQ, Speed, Sleep Timer, Queue
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      _ActionPill(
                        icon: Icons.lyrics_rounded,
                        label: 'Lời nhạc',
                        active: _showLyrics,
                        accent: accent,
                        onTap: () => setState(() => _showLyrics = !_showLyrics),
                      ),
                      _ActionPill(
                        icon: Icons.equalizer_rounded,
                        label: 'EQ',
                        active: eqPreset != EqualizerPreset.flat,
                        accent: accent,
                        onTap: () => showEqualizerSheet(context, ref),
                      ),
                      _ActionPill(
                        icon: Icons.speed_rounded,
                        label: '${speed}x',
                        active: speed != 1.0,
                        accent: accent,
                        onTap: () => _showSpeedDialog(context, handler, speed),
                      ),
                      _ActionPill(
                        icon: Icons.bedtime_rounded,
                        label: sleepEnd != null ? 'Đang hẹn' : 'Hẹn giờ',
                        active: sleepEnd != null,
                        accent: accent,
                        onTap: () => _showSleepTimerSheet(context, handler, sleepEnd),
                      ),
                      _ActionPill(
                        icon: Icons.queue_music_rounded,
                        label: 'Hàng đợi',
                        active: false,
                        accent: accent,
                        onTap: () => _showQueueSheet(context, ref),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
              ],
            ),
          ),
        ],
      ),
    );
  }

  void _showSpeedDialog(
    BuildContext context,
    YbAudioHandler handler,
    double currentSpeed,
  ) {
    final speeds = [0.75, 0.9, 1.0, 1.15, 1.25, 1.5, 2.0];
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Theme.of(context).colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'Tốc độ phát',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: speeds.map((s) {
                  final selected = (s - currentSpeed).abs() < 0.01;
                  return ChoiceChip(
                    label: Text('${s}x'),
                    selected: selected,
                    onSelected: (_) {
                      handler.setSpeed(s);
                      Navigator.pop(ctx);
                    },
                  );
                }).toList(),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showSleepTimerSheet(
    BuildContext context,
    YbAudioHandler handler,
    DateTime? currentEnd,
  ) {
    final options = [10, 15, 30, 45, 60];
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Theme.of(context).colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text(
                'Hẹn giờ tắt nhạc (Fade-out mượt)',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
              ),
            ),
            if (currentEnd != null)
              ListTile(
                leading: const Icon(
                  Icons.timer_off_rounded,
                  color: AppTheme.primaryAccent,
                ),
                title: const Text('Hủy hẹn giờ hiện tại'),
                onTap: () {
                  handler.setSleepTimer(null);
                  Navigator.pop(ctx);
                },
              ),
            ...options.map(
              (mins) => ListTile(
                leading: const Icon(Icons.bedtime_outlined),
                title: Text('$mins phút'),
                onTap: () {
                  handler.setSleepTimer(Duration(minutes: mins));
                  Navigator.pop(ctx);
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('Nhạc sẽ tắt sau $mins phút')),
                  );
                },
              ),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  void _showQueueSheet(BuildContext context, WidgetRef ref) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => DraggableScrollableSheet(
        initialChildSize: 0.65,
        maxChildSize: 0.9,
        minChildSize: 0.4,
        expand: false,
        builder: (_, scrollController) {
          return Consumer(
            builder: (context, ref, _) {
              final queue = ref.watch(queueSongsProvider).asData?.value ?? [];
              final current = ref.watch(currentSongProvider).asData?.value;
              final handler = ref.watch(audioHandlerProvider);

              return Column(
                children: [
                  const SizedBox(height: 10),
                  Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Colors.white24,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'Hàng đợi phát (${queue.length})',
                          style: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const Text(
                          'Kéo để sắp xếp',
                          style: TextStyle(fontSize: 12, color: Colors.white54),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: ReorderableListView.builder(
                      scrollController: scrollController,
                      itemCount: queue.length,
                      onReorderItem: (oldIndex, newIndex) =>
                          handler.reorderQueue(oldIndex, newIndex),
                      itemBuilder: (context, index) {
                        final song = queue[index];
                        final isCurrent = song.id == current?.id;
                        return ListTile(
                          key: ValueKey(song.id),
                          leading: ClipRRect(
                            borderRadius: BorderRadius.circular(6),
                            child: CachedNetworkImage(
                              imageUrl: song.thumbnailUrl,
                              width: 44,
                              height: 44,
                              fit: BoxFit.cover,
                            ),
                          ),
                          title: Text(
                            song.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: isCurrent ? AppTheme.primaryAccent : null,
                              fontWeight: isCurrent ? FontWeight.w700 : null,
                            ),
                          ),
                          subtitle: Text(
                            song.artist,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          trailing: const Icon(Icons.drag_handle_rounded),
                          onTap: () => handler.skipToQueueItem(index),
                        );
                      },
                    ),
                  ),
                ],
              );
            },
          );
        },
      ),
    );
  }
}

class _ActionPill extends StatelessWidget {
  const _ActionPill({
    required this.icon,
    required this.label,
    required this.active,
    required this.accent,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool active;
  final Color accent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 22,
              color: active ? accent : Colors.white70,
            ),
            const SizedBox(height: 4),
            Text(
              label,
              style: TextStyle(
                fontSize: 11,
                color: active ? accent : Colors.white70,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LyricsPanel extends ConsumerWidget {
  const _LyricsPanel({required this.song, required this.position});

  final Song song;
  final Duration position;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lyricsAsync = ref.watch(currentLyricsProvider(song));
    final handler = ref.watch(audioHandlerProvider);

    return lyricsAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (_, _) => const Center(child: Text('Không thể tải lời bài hát')),
      data: (result) {
        if (result.isInstrumental) {
          return const Center(
            child: Text(
              '🎵 Nhạc không lời (Instrumental)',
              style: TextStyle(fontSize: 16, color: Colors.white70),
            ),
          );
        }
        if (!result.hasAny) {
          return const Center(
            child: Text(
              'Chưa tìm thấy lời bài hát cho bản nhạc này',
              style: TextStyle(fontSize: 15, color: Colors.white60),
            ),
          );
        }
        if (result.hasSynced) {
          int activeIdx = -1;
          for (var i = 0; i < result.syncedLines.length; i++) {
            if (result.syncedLines[i].timestamp <= position) {
              activeIdx = i;
            } else {
              break;
            }
          }
          return ListView.builder(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
            itemCount: result.syncedLines.length,
            itemBuilder: (context, index) {
              final line = result.syncedLines[index];
              final isActive = index == activeIdx;
              return GestureDetector(
                onTap: () => handler.seek(line.timestamp),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: AnimatedDefaultTextStyle(
                    duration: const Duration(milliseconds: 200),
                    style: TextStyle(
                      fontSize: isActive ? 21 : 17,
                      fontWeight: isActive ? FontWeight.w700 : FontWeight.w500,
                      color: isActive
                          ? Colors.white
                          : Colors.white.withValues(alpha: 0.42),
                      height: 1.4,
                    ),
                    child: Text(line.text),
                  ),
                ),
              );
            },
          );
        }

        return SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Text(
            result.plainLyrics ?? '',
            style: const TextStyle(fontSize: 16, height: 1.6, color: Colors.white70),
          ),
        );
      },
    );
  }
}
