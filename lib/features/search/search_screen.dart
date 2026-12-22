import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../app/providers.dart';
import '../../core/models/song.dart';
import '../../core/widgets/song_tile.dart';

class SearchScreen extends ConsumerStatefulWidget {
  const SearchScreen({super.key});

  @override
  ConsumerState<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends ConsumerState<SearchScreen> {
  final _controller = TextEditingController();
  Timer? _debounce;
  List<String> _suggestions = [];
  List<Song> _results = [];
  bool _isSearching = false;
  bool _hasSearched = false;

  static const _quickGenres = [
    'V-Pop Chill',
    'Lo-fi Beats',
    'Acoustic Việt',
    'US-UK Hits',
    'Ballad Buồn',
    'EDM Workout',
    'Nhạc Trịnh',
    'Indie Việt',
  ];

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _onQueryChanged(String text) {
    _debounce?.cancel();
    if (text.trim().isEmpty) {
      setState(() {
        _suggestions = [];
        _results = [];
        _hasSearched = false;
      });
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 300), () async {
      final yt = ref.read(youtubeServiceProvider);
      final sug = await yt.getSearchSuggestions(text);
      if (mounted) {
        setState(() => _suggestions = sug);
      }
    });
  }

  Future<void> _submitSearch(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return;
    FocusScope.of(context).unfocus();
    _controller.text = trimmed;
    setState(() {
      _isSearching = true;
      _hasSearched = true;
      _suggestions = [];
    });

    try {
      final yt = ref.read(youtubeServiceProvider);
      final songs = await yt.searchSongs(trimmed, limit: 25);
      // Pre-warm top 2 search results on proxy while user picks a song
      final quality = ref.read(settingsProvider).audioQuality;
      for (final s in songs.take(2)) {
        yt.prefetchAudioUrl(s.id, quality: quality);
      }
      if (mounted) {
        setState(() {
          _results = songs;
          _isSearching = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isSearching = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Lỗi tìm kiếm: $e')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Tìm kiếm'),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            child: TextField(
              controller: _controller,
              onChanged: _onQueryChanged,
              onSubmitted: _submitSearch,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                hintText: 'Tên bài hát, nghệ sĩ, tâm trạng...',
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: _controller.text.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear_rounded),
                        onPressed: () {
                          _controller.clear();
                          _onQueryChanged('');
                        },
                      )
                    : null,
                filled: true,
                fillColor: Theme.of(context).colorScheme.surfaceContainerHighest,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ),

          Expanded(
            child: _isSearching
                ? const Center(child: CircularProgressIndicator())
                : _suggestions.isNotEmpty && !_hasSearched
                    ? ListView.builder(
                        itemCount: _suggestions.length,
                        itemBuilder: (context, index) {
                          final suggestion = _suggestions[index];
                          return ListTile(
                            leading: const Icon(Icons.search_rounded, size: 20),
                            title: Text(suggestion),
                            onTap: () => _submitSearch(suggestion),
                          );
                        },
                      )
                    : _hasSearched
                        ? _results.isEmpty
                            ? const Center(
                                child: Text('Không tìm thấy bài hát phù hợp'),
                              )
                            : ListView.builder(
                                padding: const EdgeInsets.only(bottom: 100),
                                itemCount: _results.length,
                                itemBuilder: (context, index) => SongTile(
                                  song: _results[index],
                                  queueContext: _results,
                                ),
                              )
                        : Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  'Khám phá theo chủ đề',
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 12),
                                Wrap(
                                  spacing: 10,
                                  runSpacing: 10,
                                  children: _quickGenres
                                      .map(
                                        (g) => ActionChip(
                                          label: Text(g),
                                          onPressed: () => _submitSearch(g),
                                        ),
                                      )
                                      .toList(),
                                ),
                              ],
                            ),
                          ),
          ),
        ],
      ),
    );
  }
}
