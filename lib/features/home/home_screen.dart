import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../app/providers.dart';
import '../../app/theme/app_theme.dart';
import '../../core/models/song.dart';
import '../../core/widgets/song_tile.dart';

class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final feedAsync = ref.watch(homeFeedProvider);

    return Scaffold(
      body: RefreshIndicator(
        onRefresh: () => ref.refresh(homeFeedProvider.future),
        child: feedAsync.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (err, _) => Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.wifi_off_rounded, size: 48, color: Colors.white54),
                  const SizedBox(height: 12),
                  Text(
                    'Không thể tải gợi ý lúc này.\n$err',
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 16),
                  FilledButton.icon(
                    onPressed: () => ref.invalidate(homeFeedProvider),
                    icon: const Icon(Icons.refresh_rounded),
                    label: const Text('Thử lại'),
                  ),
                ],
              ),
            ),
          ),
          data: (feed) => CustomScrollView(
            slivers: [
              SliverAppBar(
                floating: true,
                title: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          colors: [AppTheme.primaryAccent, AppTheme.secondaryAccent],
                        ),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Icon(Icons.graphic_eq_rounded, size: 20),
                    ),
                    const SizedBox(width: 10),
                    const Text('YBPre Music'),
                  ],
                ),
                actions: [
                  if (feed.isPersonalized)
                    Padding(
                      padding: const EdgeInsets.only(right: 12),
                      child: Chip(
                        avatar: const Icon(
                          Icons.auto_awesome_rounded,
                          size: 16,
                          color: AppTheme.primaryAccent,
                        ),
                        label: const Text('Cá nhân hóa', style: TextStyle(fontSize: 12)),
                        side: BorderSide.none,
                        backgroundColor:
                            AppTheme.primaryAccent.withValues(alpha: 0.14),
                      ),
                    ),
                ],
              ),

              // Greeting Banner
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        feed.greeting,
                        style: const TextStyle(
                          fontSize: 26,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.5,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        feed.subtitle,
                        style: TextStyle(
                          fontSize: 14,
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              // Recently Played Horizontal Strip
              if (feed.recentlyPlayed.isNotEmpty) ...[
                const SliverToBoxAdapter(
                  child: _SectionHeader(title: 'Nghe lại gần đây'),
                ),
                SliverToBoxAdapter(
                  child: SizedBox(
                    height: 178,
                    child: ListView.separated(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      scrollDirection: Axis.horizontal,
                      itemCount: feed.recentlyPlayed.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 12),
                      itemBuilder: (context, index) {
                        final song = feed.recentlyPlayed[index];
                        return _HorizontalSongCard(
                          song: song,
                          queueContext: feed.recentlyPlayed,
                        );
                      },
                    ),
                  ),
                ),
                const SliverToBoxAdapter(child: SizedBox(height: 12)),
              ],

              // Daily Mix Section
              if (feed.dailyMixSongs.isNotEmpty) ...[
                SliverToBoxAdapter(
                  child: _SectionHeader(
                    title: feed.dailyMixTitle,
                    actionLabel: 'Phát tất cả',
                    onAction: () async {
                      final handler = ref.read(audioHandlerProvider);
                      final db = ref.read(databaseProvider);
                      await db.recordHistory(feed.dailyMixSongs.first);
                      await handler.playSong(
                        feed.dailyMixSongs.first,
                        queueSongs: feed.dailyMixSongs,
                      );
                    },
                  ),
                ),
                SliverToBoxAdapter(
                  child: SizedBox(
                    height: 178,
                    child: ListView.separated(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      scrollDirection: Axis.horizontal,
                      itemCount: feed.dailyMixSongs.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 12),
                      itemBuilder: (context, index) {
                        final song = feed.dailyMixSongs[index];
                        return _HorizontalSongCard(
                          song: song,
                          queueContext: feed.dailyMixSongs,
                        );
                      },
                    ),
                  ),
                ),
                const SliverToBoxAdapter(child: SizedBox(height: 12)),
              ],

              // Quick Picks List
              SliverToBoxAdapter(
                child: _SectionHeader(
                  title: feed.isPersonalized
                      ? 'Gợi ý hợp gu cho bạn'
                      : 'Khám phá thịnh hành',
                  actionLabel: 'Phát tất cả',
                  onAction: feed.quickPicks.isEmpty
                      ? null
                      : () async {
                          final handler = ref.read(audioHandlerProvider);
                          final db = ref.read(databaseProvider);
                          await db.recordHistory(feed.quickPicks.first);
                          await handler.playSong(
                            feed.quickPicks.first,
                            queueSongs: feed.quickPicks,
                          );
                        },
                ),
              ),
              SliverList.builder(
                itemCount: feed.quickPicks.length,
                itemBuilder: (context, index) => SongTile(
                  song: feed.quickPicks[index],
                  queueContext: feed.quickPicks,
                ),
              ),
              const SliverToBoxAdapter(child: SizedBox(height: 100)),
            ],
          ),
        ),
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({
    required this.title,
    this.actionLabel,
    this.onAction,
  });

  final String title;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 12, 10),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Text(
              title,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
            ),
          ),
          if (actionLabel != null && onAction != null)
            TextButton(
              onPressed: onAction,
              child: Text(actionLabel!),
            ),
        ],
      ),
    );
  }
}

class _HorizontalSongCard extends ConsumerWidget {
  const _HorizontalSongCard({
    required this.song,
    required this.queueContext,
  });

  final Song song;
  final List<Song> queueContext;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: () async {
        final handler = ref.read(audioHandlerProvider);
        final db = ref.read(databaseProvider);
        await db.recordHistory(song);
        await handler.playSong(song, queueSongs: queueContext);
      },
      child: SizedBox(
        width: 132,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: CachedNetworkImage(
                imageUrl: song.thumbnailUrl,
                width: 132,
                height: 124,
                fit: BoxFit.cover,
                errorWidget: (_, _, _) => Container(
                  width: 132,
                  height: 124,
                  color: Colors.white10,
                  child: const Icon(Icons.music_note_rounded, size: 36),
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              song.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
            ),
            Text(
              song.artist,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.5,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
