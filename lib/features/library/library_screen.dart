import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../app/providers.dart';
import '../../app/theme/app_theme.dart';
import '../../core/models/song.dart';
import '../../core/services/download_service.dart';
import '../../core/widgets/song_tile.dart';

class LibraryScreen extends ConsumerWidget {
  const LibraryScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return DefaultTabController(
      length: 4,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Thư viện'),
          actions: [
            IconButton(
              tooltip: 'Nhập Playlist từ YouTube',
              icon: const Icon(Icons.download_for_offline_outlined),
              onPressed: () => _showImportYouTubeDialog(context, ref),
            ),
            IconButton(
              tooltip: 'Tạo Playlist mới',
              icon: const Icon(Icons.add_rounded),
              onPressed: () => _showCreatePlaylistDialog(context, ref),
            ),
          ],
          bottom: const TabBar(
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            tabs: [
              Tab(text: 'Yêu thích'),
              Tab(text: 'Playlist'),
              Tab(text: 'Offline'),
              Tab(text: 'Lịch sử'),
            ],
          ),
        ),
        body: const TabBarView(
          children: [
            _FavoritesTab(),
            _PlaylistsTab(),
            _DownloadsTab(),
            _HistoryTab(),
          ],
        ),
      ),
    );
  }

  void _showCreatePlaylistDialog(BuildContext context, WidgetRef ref) {
    final nameCtrl = TextEditingController();
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Tạo Playlist mới'),
        content: TextField(
          controller: nameCtrl,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'Tên playlist...'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Hủy'),
          ),
          FilledButton(
            onPressed: () async {
              if (nameCtrl.text.trim().isEmpty) return;
              Navigator.pop(ctx);
              await ref.read(playlistsProvider.notifier).create(nameCtrl.text);
            },
            child: const Text('Tạo'),
          ),
        ],
      ),
    );
  }

  void _showImportYouTubeDialog(BuildContext context, WidgetRef ref) {
    final urlCtrl = TextEditingController();
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Nhập Playlist từ YouTube'),
        content: TextField(
          controller: urlCtrl,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: 'Dán link hoặc ID playlist YouTube...',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Hủy'),
          ),
          FilledButton(
            onPressed: () async {
              final input = urlCtrl.text.trim();
              if (input.isEmpty) return;
              Navigator.pop(ctx);
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Đang nhập playlist từ YouTube...')),
              );
              try {
                await ref
                    .read(playlistsProvider.notifier)
                    .importFromYouTube(input);
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Đã nhập playlist thành công!')),
                  );
                }
              } catch (e) {
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('Lỗi nhập playlist: $e')),
                  );
                }
              }
            },
            child: const Text('Nhập'),
          ),
        ],
      ),
    );
  }
}

class _FavoritesTab extends ConsumerWidget {
  const _FavoritesTab();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final favAsync = ref.watch(favoritesProvider);
    return favAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(child: Text('Lỗi: $e')),
      data: (songs) {
        if (songs.isEmpty) {
          return const Center(
            child: Text('Chưa có bài hát yêu thích nào.\nNhấn ❤️ khi nghe nhạc để lưu lại!'),
          );
        }
        return ListView.builder(
          padding: const EdgeInsets.only(bottom: 100),
          itemCount: songs.length,
          itemBuilder: (context, index) => SongTile(
            song: songs[index],
            queueContext: songs,
          ),
        );
      },
    );
  }
}

class _PlaylistsTab extends ConsumerWidget {
  const _PlaylistsTab();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final plAsync = ref.watch(playlistsProvider);
    return plAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(child: Text('Lỗi: $e')),
      data: (playlists) {
        if (playlists.isEmpty) {
          return const Center(
            child: Text('Chưa có playlist nào.\nNhấn + để tạo hoặc nhập từ YouTube!'),
          );
        }
        return ListView.builder(
          padding: const EdgeInsets.only(bottom: 100),
          itemCount: playlists.length,
          itemBuilder: (context, index) {
            final pl = playlists[index];
            return ListTile(
              leading: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: pl.coverUrl != null && pl.coverUrl!.isNotEmpty
                    ? CachedNetworkImage(
                        imageUrl: pl.coverUrl!,
                        width: 52,
                        height: 52,
                        fit: BoxFit.cover,
                      )
                    : Container(
                        width: 52,
                        height: 52,
                        color: AppTheme.primaryAccent.withValues(alpha: 0.2),
                        child: const Icon(Icons.queue_music_rounded),
                      ),
              ),
              title: Text(pl.name, style: const TextStyle(fontWeight: FontWeight.w600)),
              subtitle: Text('${pl.songCount} bài hát'),
              trailing: IconButton(
                icon: const Icon(Icons.delete_outline_rounded, size: 20),
                onPressed: () =>
                    ref.read(playlistsProvider.notifier).delete(pl.id),
              ),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => _PlaylistDetailScreen(playlist: pl),
                ),
              ),
            );
          },
        );
      },
    );
  }
}

class _PlaylistDetailScreen extends ConsumerStatefulWidget {
  const _PlaylistDetailScreen({required this.playlist});
  final PlaylistModel playlist;

  @override
  ConsumerState<_PlaylistDetailScreen> createState() =>
      _PlaylistDetailScreenState();
}

class _PlaylistDetailScreenState extends ConsumerState<_PlaylistDetailScreen> {
  late Future<List<Song>> _songsFuture;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  void _reload() {
    _songsFuture =
        ref.read(databaseProvider).getPlaylistSongs(widget.playlist.id);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.playlist.name)),
      body: FutureBuilder<List<Song>>(
        future: _songsFuture,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          final songs = snapshot.data ?? [];
          if (songs.isEmpty) {
            return const Center(child: Text('Playlist này chưa có bài hát nào.'));
          }
          return Column(
            children: [
              Padding(
                padding: const EdgeInsets.all(16),
                child: SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    icon: const Icon(Icons.play_arrow_rounded),
                    label: Text('Phát tất cả (${songs.length} bài)'),
                    onPressed: () async {
                      final handler = ref.read(audioHandlerProvider);
                      await handler.playSong(songs.first, queueSongs: songs);
                    },
                  ),
                ),
              ),
              Expanded(
                child: ListView.builder(
                  itemCount: songs.length,
                  itemBuilder: (context, index) => SongTile(
                    song: songs[index],
                    queueContext: songs,
                    trailing: IconButton(
                      icon: const Icon(Icons.remove_circle_outline_rounded, size: 20),
                      onPressed: () async {
                        await ref
                            .read(databaseProvider)
                            .removeSongFromPlaylist(widget.playlist.id, songs[index].id);
                        ref.invalidate(playlistsProvider);
                        setState(_reload);
                      },
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _DownloadsTab extends ConsumerWidget {
  const _DownloadsTab();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final dlAsync = ref.watch(downloadsProvider);
    final bytes = ref.watch(offlineStorageBytesProvider).asData?.value ?? 0;

    return dlAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(child: Text('Lỗi: $e')),
      data: (songs) {
        if (songs.isEmpty) {
          return const Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Text(
                'Chưa có bài hát Offline nào.\nNhấn nút Tải xuống ở trình phát hoặc menu bài hát để nghe không cần mạng!',
                textAlign: TextAlign.center,
              ),
            ),
          );
        }
        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '${songs.length} bài đã tải • ${formatBytes(bytes)}',
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  FilledButton.tonalIcon(
                    icon: const Icon(Icons.play_arrow_rounded, size: 18),
                    label: const Text('Phát tất cả'),
                    onPressed: () async {
                      await ref
                          .read(audioHandlerProvider)
                          .playSong(songs.first, queueSongs: songs);
                    },
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView.builder(
                padding: const EdgeInsets.only(bottom: 100),
                itemCount: songs.length,
                itemBuilder: (context, index) => SongTile(
                  song: songs[index],
                  queueContext: songs,
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _HistoryTab extends ConsumerWidget {
  const _HistoryTab();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final histAsync = ref.watch(historyProvider);
    return histAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(child: Text('Lỗi: $e')),
      data: (songs) {
        if (songs.isEmpty) {
          return const Center(child: Text('Lịch sử nghe nhạc đang trống.'));
        }
        return ListView.builder(
          padding: const EdgeInsets.only(bottom: 100),
          itemCount: songs.length,
          itemBuilder: (context, index) => SongTile(
            song: songs[index],
            queueContext: songs,
          ),
        );
      },
    );
  }
}
