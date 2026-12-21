import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../app/providers.dart';
import '../../app/theme/app_theme.dart';
import '../models/song.dart';

class SongTile extends ConsumerWidget {
  const SongTile({
    super.key,
    required this.song,
    this.queueContext,
    this.trailing,
    this.onTapOverride,
  });

  final Song song;
  final List<Song>? queueContext;
  final Widget? trailing;
  final VoidCallback? onTapOverride;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final currentSong = ref.watch(currentSongProvider).asData?.value;
    final downloads = ref.watch(downloadsProvider).asData?.value ?? [];
    final isDownloaded = downloads.any((s) => s.id == song.id);
    final isCurrent = currentSong?.id == song.id;

    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
      leading: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: SizedBox(
          width: 52,
          height: 52,
          child: Stack(
            fit: StackFit.expand,
            children: [
              CachedNetworkImage(
                imageUrl: song.thumbnailUrl,
                fit: BoxFit.cover,
                errorWidget: (_, _, _) => Container(
                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
                  child: const Icon(Icons.music_note_rounded),
                ),
              ),
              if (isCurrent)
                Container(
                  color: Colors.black.withValues(alpha: 0.5),
                  child: const Icon(
                    Icons.equalizer_rounded,
                    color: AppTheme.primaryAccent,
                  ),
                ),
            ],
          ),
        ),
      ),
      title: Text(
        song.title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontWeight: isCurrent ? FontWeight.w700 : FontWeight.w500,
          color: isCurrent
              ? AppTheme.primaryAccent
              : Theme.of(context).colorScheme.onSurface,
        ),
      ),
      subtitle: Row(
        children: [
          if (isDownloaded) ...[
            const Icon(
              Icons.download_done_rounded,
              size: 14,
              color: Colors.greenAccent,
            ),
            const SizedBox(width: 4),
          ],
          Expanded(
            child: Text(
              '${song.artist} • ${formatDuration(song.duration)}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12.5,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
      trailing: trailing ??
          IconButton(
            icon: const Icon(Icons.more_vert_rounded, size: 20),
            onPressed: () => showSongOptionsSheet(context, ref, song),
          ),
      onTap: onTapOverride ??
          () async {
            try {
              final handler = ref.read(audioHandlerProvider);
              final db = ref.read(databaseProvider);
              await db.recordHistory(song);
              await handler.playSong(song, queueSongs: queueContext);
            } catch (e) {
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text('Không thể phát bài này: $e')),
                );
              }
            }
          },
    );
  }
}

void showSongOptionsSheet(BuildContext context, WidgetRef ref, Song song) {
  final favorites = ref.read(favoritesProvider).asData?.value ?? [];
  final isFav = favorites.any((s) => s.id == song.id);
  final downloads = ref.read(downloadsProvider).asData?.value ?? [];
  final isDownloaded = downloads.any((s) => s.id == song.id);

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
          const SizedBox(height: 8),
          Container(
            width: 36,
            height: 4,
            decoration: BoxDecoration(
              color: Colors.white24,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          ListTile(
            leading: ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: CachedNetworkImage(
                imageUrl: song.thumbnailUrl,
                width: 44,
                height: 44,
                fit: BoxFit.cover,
              ),
            ),
            title: Text(song.title, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text(song.artist, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
          const Divider(height: 1),
          ListTile(
            leading: Icon(
              isFav ? Icons.favorite_rounded : Icons.favorite_border_rounded,
              color: isFav ? AppTheme.primaryAccent : null,
            ),
            title: Text(isFav ? 'Bỏ khỏi Yêu thích' : 'Thêm vào Yêu thích'),
            onTap: () async {
              Navigator.pop(ctx);
              await ref.read(favoritesProvider.notifier).toggle(song);
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(
                      isFav ? 'Đã bỏ khỏi Yêu thích' : 'Đã thêm vào Yêu thích',
                    ),
                  ),
                );
              }
            },
          ),
          ListTile(
            leading: const Icon(Icons.playlist_play_rounded),
            title: const Text('Phát tiếp theo'),
            onTap: () async {
              Navigator.pop(ctx);
              await ref.read(audioHandlerProvider).playNextInQueue(song);
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Đã thêm vào phát tiếp theo')),
                );
              }
            },
          ),
          ListTile(
            leading: const Icon(Icons.queue_music_rounded),
            title: const Text('Thêm vào hàng đợi'),
            onTap: () async {
              Navigator.pop(ctx);
              await ref.read(audioHandlerProvider).addToQueue(song);
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Đã thêm vào hàng đợi')),
                );
              }
            },
          ),
          ListTile(
            leading: const Icon(Icons.playlist_add_rounded),
            title: const Text('Thêm vào Playlist'),
            onTap: () {
              Navigator.pop(ctx);
              _showAddToPlaylistDialog(context, ref, song);
            },
          ),
          ListTile(
            leading: Icon(
              isDownloaded
                  ? Icons.delete_outline_rounded
                  : Icons.download_for_offline_outlined,
              color: isDownloaded ? Colors.redAccent : Colors.greenAccent,
            ),
            title: Text(
              isDownloaded ? 'Xóa bản tải Offline' : 'Tải về nghe Offline',
            ),
            onTap: () async {
              Navigator.pop(ctx);
              try {
                if (isDownloaded) {
                  await ref.read(downloadsProvider.notifier).remove(song);
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Đã xóa bản tải Offline')),
                    );
                  }
                } else {
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Đang tải bài hát về máy...')),
                    );
                  }
                  await ref.read(downloadsProvider.notifier).download(song);
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Đã tải xong để nghe Offline!')),
                    );
                  }
                }
              } catch (e) {
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('Lỗi tải Offline: $e')),
                  );
                }
              }
            },
          ),
          ListTile(
            leading: const Icon(Icons.thumb_down_off_alt_rounded),
            title: const Text('Không gợi ý bài này nữa'),
            onTap: () async {
              Navigator.pop(ctx);
              await ref
                  .read(databaseProvider)
                  .recordSignal(song, SignalType.dislike);
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Đã cập nhật gu nhạc của bạn'),
                  ),
                );
              }
            },
          ),
          const SizedBox(height: 8),
        ],
      ),
    ),
  );
}

void _showAddToPlaylistDialog(BuildContext context, WidgetRef ref, Song song) {
  final playlists = ref.read(playlistsProvider).asData?.value ?? [];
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
              'Chọn Playlist',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
            ),
          ),
          if (playlists.isEmpty)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Text('Chưa có playlist nào. Hãy tạo playlist mới trong Thư viện!'),
            )
          else
            ...playlists.map(
              (pl) => ListTile(
                leading: const Icon(Icons.queue_music_rounded),
                title: Text(pl.name),
                subtitle: Text('${pl.songCount} bài hát'),
                onTap: () async {
                  Navigator.pop(ctx);
                  await ref
                      .read(playlistsProvider.notifier)
                      .addSong(pl.id, song);
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('Đã thêm vào "${pl.name}"')),
                    );
                  }
                },
              ),
            ),
          const SizedBox(height: 12),
        ],
      ),
    ),
  );
}
