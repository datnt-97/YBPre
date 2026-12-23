import 'dart:async';
import 'dart:io' show Directory, File, Platform;
import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:just_audio/just_audio.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:rxdart/rxdart.dart';
import '../models/song.dart';
import '../services/sponsorblock_service.dart';
import '../services/youtube_service.dart';
import 'youtube_stream_audio_source.dart';

class PositionData {
  const PositionData({
    required this.position,
    required this.bufferedPosition,
    required this.duration,
  });

  final Duration position;
  final Duration bufferedPosition;
  final Duration duration;
}

enum EqualizerPreset {
  flat('Phẳng (Flat)', [0.0, 0.0, 0.0, 0.0, 0.0]),
  bassBoost('Tăng Bass', [5.0, 3.5, 0.5, 0.0, 1.0]),
  pop('Pop', [-1.0, 2.0, 4.0, 2.0, -1.0]),
  rock('Rock', [4.0, 2.0, -1.0, 2.5, 4.0]),
  vocal('Giọng hát (Vocal)', [-2.0, 1.0, 4.5, 3.0, 0.0]),
  acoustic('Acoustic', [2.0, 1.0, 1.5, 2.5, 3.0]);

  const EqualizerPreset(this.label, this.gainsDb);
  final String label;
  final List<double> gainsDb;
}

typedef TrackSignalCallback = Future<void> Function(
  Song song,
  SignalType signal,
);
typedef AutoplayFetcher = Future<List<Song>> Function(Song currentSong);
typedef LocalPathLookup = Future<String?> Function(String songId);

class YbAudioHandler extends BaseAudioHandler with QueueHandler, SeekHandler {
  YbAudioHandler({
    required YouTubeService youtubeService,
    SponsorBlockService? sponsorBlockService,
    this.onTrackSignal,
    this.onNeedAutoplay,
    this.localPathLookup,
  })  : _yt = youtubeService,
        _sponsorBlock = sponsorBlockService ?? SponsorBlockService() {
    _initPlayer();
    _init();
  }

  final YouTubeService _yt;
  final SponsorBlockService _sponsorBlock;
  late final AudioPlayer _player;
  AndroidEqualizer? _androidEqualizer;
  AndroidLoudnessEnhancer? _loudnessEnhancer;

  TrackSignalCallback? onTrackSignal;
  AutoplayFetcher? onNeedAutoplay;
  LocalPathLookup? localPathLookup;

  final List<Song> _songs = [];
  int _currentIndex = -1;
  bool _shuffleEnabled = false;
  AudioServiceRepeatMode _repeatMode = AudioServiceRepeatMode.none;
  AudioQuality _audioQuality = AudioQuality.high;
  bool _autoplayEnabled = true;
  bool _sponsorBlockEnabled = false;
  bool _skipSilenceEnabled = false;
  bool _loudnessBoostEnabled = false;
  EqualizerPreset _eqPreset = EqualizerPreset.flat;

  List<SkipSegment> _activeSkipSegments = const [];
  double? _lastSkippedSegmentStart;

  // Sleep timer state
  Timer? _sleepTimer;
  final BehaviorSubject<DateTime?> sleepTimerEnd$ =
      BehaviorSubject<DateTime?>.seeded(null);

  // Reactive streams for UI
  final BehaviorSubject<List<Song>> songsQueue$ =
      BehaviorSubject<List<Song>>.seeded(const []);
  final BehaviorSubject<Song?> currentSong$ =
      BehaviorSubject<Song?>.seeded(null);
  final BehaviorSubject<bool> isLoadingStream$ =
      BehaviorSubject<bool>.seeded(false);
  final BehaviorSubject<double> playbackSpeed$ =
      BehaviorSubject<double>.seeded(1.0);
  final BehaviorSubject<EqualizerPreset> eqPreset$ =
      BehaviorSubject<EqualizerPreset>.seeded(EqualizerPreset.flat);
  final BehaviorSubject<String?> sponsorSkipNotice$ =
      BehaviorSubject<String?>.seeded(null);

  bool _completionTriggeredForCurrent = false;
  bool _awaitingZeroPos = false;
  int _loadRequestId = 0;

  Stream<PositionData> get positionDataStream =>
      Rx.combineLatest4<Duration, Duration, Duration?, bool, PositionData>(
        _player.positionStream,
        _player.bufferedPositionStream,
        _player.durationStream,
        isLoadingStream$,
        (position, buffered, playerDuration, isLoading) {
          final metaDuration = currentSong$.value?.duration ?? Duration.zero;
          // While switching/loading a new track (or before player emits <= 2s),
          // keep timeline strictly at 0:00 so old track's position never leaks in.
          if (isLoading || _awaitingZeroPos) {
            return PositionData(
              position: Duration.zero,
              bufferedPosition: Duration.zero,
              duration: metaDuration,
            );
          }
          // Guard against YouTube DASH M4A containers reporting 2x inflated duration
          final effectiveDuration = _resolveEffectiveDuration(
            playerDuration,
            metaDuration,
          );
          final clampedPos = effectiveDuration > Duration.zero &&
                  position > effectiveDuration
              ? effectiveDuration
              : position;
          final clampedBuf = effectiveDuration > Duration.zero &&
                  buffered > effectiveDuration
              ? effectiveDuration
              : buffered;
          return PositionData(
            position: clampedPos,
            bufferedPosition: clampedBuf,
            duration: effectiveDuration,
          );
        },
      );

  Duration _resolveEffectiveDuration(
    Duration? playerDuration,
    Duration metaDuration,
  ) {
    if (playerDuration == null || playerDuration == Duration.zero) {
      return metaDuration;
    }
    if (metaDuration > Duration.zero) {
      // If container duration is > 15s longer than YouTube metadata (e.g. 2x DASH bug), trust metadata
      if (playerDuration > metaDuration + const Duration(seconds: 15)) {
        return metaDuration;
      }
    }
    return playerDuration;
  }

  bool get shuffleEnabled => _shuffleEnabled;
  AudioServiceRepeatMode get repeatMode => _repeatMode;
  AudioQuality get audioQuality => _audioQuality;
  bool get autoplayEnabled => _autoplayEnabled;
  bool get sponsorBlockEnabled => _sponsorBlockEnabled;
  bool get skipSilenceEnabled => _skipSilenceEnabled;
  bool get loudnessBoostEnabled => _loudnessBoostEnabled;
  EqualizerPreset get eqPreset => _eqPreset;
  AndroidEqualizer? get androidEqualizer => _androidEqualizer;
  bool get hasNativeEqualizer => _androidEqualizer != null;

  void _initPlayer() {
    const fastLoadConfig = AudioLoadConfiguration(
      androidLoadControl: AndroidLoadControl(
        minBufferDuration: Duration(seconds: 20),
        maxBufferDuration: Duration(minutes: 3),
        bufferForPlaybackDuration: Duration(milliseconds: 500),
        bufferForPlaybackAfterRebufferDuration: Duration(milliseconds: 1000),
      ),
    );

    if (!kIsWeb && Platform.isAndroid) {
      _androidEqualizer = AndroidEqualizer();
      _loudnessEnhancer = AndroidLoudnessEnhancer();
      _player = AudioPlayer(
        audioLoadConfiguration: fastLoadConfig,
        audioPipeline: AudioPipeline(
          androidAudioEffects: [
            _androidEqualizer!,
            _loudnessEnhancer!,
          ],
        ),
      );
    } else {
      _player = AudioPlayer(audioLoadConfiguration: fastLoadConfig);
    }
  }

  Future<void> _init() async {
    final session = await AudioSession.instance;
    await session.configure(const AudioSessionConfiguration.music());

    // Pause when headphones are unplugged
    session.becomingNoisyEventStream.listen((_) => pause());

    // Forward player events AND playing state changes to audio_service PlaybackState
    _player.playbackEventStream.listen(_broadcastState);
    _player.playingStream.listen((_) => _broadcastState(_player.playbackEvent));

    // SponsorBlock auto-skip + guard against trailing silence past real YouTube duration
    _player.positionStream.listen((pos) {
      if (isLoadingStream$.value) return;
      if (_awaitingZeroPos) {
        if (pos <= const Duration(seconds: 2)) {
          _awaitingZeroPos = false;
        } else {
          // Ignore stale position carried over from previous longer track
          return;
        }
      }
      final song = currentSong$.value;
      if (song != null &&
          song.duration > Duration.zero &&
          !_completionTriggeredForCurrent &&
          pos >= song.duration + const Duration(seconds: 2)) {
        _completionTriggeredForCurrent = true;
        onTrackSignal?.call(song, SignalType.complete);
        unawaited(_handleTrackCompleted());
        return;
      }

      if (!_sponsorBlockEnabled || _activeSkipSegments.isEmpty) return;
      final sec = pos.inMilliseconds / 1000.0;
      for (final seg in _activeSkipSegments) {
        if (sec >= seg.startSec &&
            sec < seg.endSec - 0.5 &&
            _lastSkippedSegmentStart != seg.startSec) {
          _lastSkippedSegmentStart = seg.startSec;
          _player.seek(seg.end);
          sponsorSkipNotice$.add('Đã bỏ qua đoạn không phải nhạc (${seg.category})');
          break;
        }
      }
    });

    // Handle track completion
    _player.processingStateStream.listen((state) async {
      if (isLoadingStream$.value) return;
      if (state == ProcessingState.completed && !_completionTriggeredForCurrent) {
        _completionTriggeredForCurrent = true;
        final finishedSong = currentSong$.value;
        if (finishedSong != null) {
          onTrackSignal?.call(finishedSong, SignalType.complete);
        }
        await _handleTrackCompleted();
      }
    });
  }

  // ---- Phase 4 Audio DSP & Enhancement Controls ----
  void setAudioQuality(AudioQuality quality) {
    _audioQuality = quality;
  }

  void setAutoplayEnabled(bool enabled) {
    _autoplayEnabled = enabled;
  }

  void setSponsorBlockEnabled(bool enabled) {
    _sponsorBlockEnabled = enabled;
  }

  Future<void> setSkipSilenceEnabled(bool enabled) async {
    _skipSilenceEnabled = enabled;
    if (!kIsWeb && Platform.isAndroid) {
      await _player.setSkipSilenceEnabled(enabled);
    }
  }

  Future<void> setLoudnessBoostEnabled(bool enabled) async {
    _loudnessBoostEnabled = enabled;
    if (_loudnessEnhancer != null) {
      await _loudnessEnhancer!.setEnabled(enabled);
      await _loudnessEnhancer!.setTargetGain(enabled ? 0.5 : 0.0);
    }
  }

  Future<void> applyEqualizerPreset(EqualizerPreset preset) async {
    _eqPreset = preset;
    eqPreset$.add(preset);

    final eq = _androidEqualizer;
    if (eq == null) return;

    await eq.setEnabled(preset != EqualizerPreset.flat);
    try {
      final params = await eq.parameters;
      final bands = params.bands;
      for (var i = 0; i < bands.length; i++) {
        final gainIndex = i.clamp(0, preset.gainsDb.length - 1);
        final target = preset.gainsDb[gainIndex]
            .clamp(params.minDecibels, params.maxDecibels);
        await bands[i].setGain(target);
      }
    } catch (_) {
      // Equalizer hardware parameters unavailable on emulator/device
    }
  }

  Future<void> playSong(Song song, {List<Song>? queueSongs}) async {
    _recordSkipOrPartialIfNeeded();

    if (queueSongs != null && queueSongs.isNotEmpty) {
      _songs
        ..clear()
        ..addAll(queueSongs);
      _currentIndex = _songs.indexWhere((s) => s.id == song.id);
      if (_currentIndex == -1) {
        _songs.insert(0, song);
        _currentIndex = 0;
      }
    } else {
      final existingIdx = _songs.indexWhere((s) => s.id == song.id);
      if (existingIdx != -1) {
        _currentIndex = existingIdx;
      } else {
        _songs
          ..clear()
          ..add(song);
        _currentIndex = 0;
      }
    }

    _syncQueueStreams();
    await _loadAndPlayCurrent();
  }

  Future<void> addToQueue(Song song) async {
    if (_songs.any((s) => s.id == song.id)) return;
    _songs.add(song);
    _syncQueueStreams();
  }

  Future<void> playNextInQueue(Song song) async {
    _songs.removeWhere((s) => s.id == song.id);
    final insertAt = (_currentIndex + 1).clamp(0, _songs.length);
    _songs.insert(insertAt, song);
    _syncQueueStreams();
  }

  Future<void> reorderQueue(int oldIndex, int newIndex) async {
    if (oldIndex < 0 || oldIndex >= _songs.length) return;
    if (newIndex < 0 || newIndex >= _songs.length) return;
    final moved = _songs.removeAt(oldIndex);
    _songs.insert(newIndex, moved);
    if (_currentIndex == oldIndex) {
      _currentIndex = newIndex;
    } else if (oldIndex < _currentIndex && newIndex >= _currentIndex) {
      _currentIndex -= 1;
    } else if (oldIndex > _currentIndex && newIndex <= _currentIndex) {
      _currentIndex += 1;
    }
    _syncQueueStreams();
  }

  Future<void> removeFromQueue(int index) async {
    if (index < 0 || index >= _songs.length) return;
    if (index == _currentIndex) return;
    _songs.removeAt(index);
    if (index < _currentIndex) _currentIndex -= 1;
    _syncQueueStreams();
  }

  Future<File> _getStreamCacheFile(String songId) async {
    final tmp = await getTemporaryDirectory();
    final dir = Directory(p.join(tmp.path, 'ybpre_stream_cache'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    // Lightweight LRU cleanup when temp stream cache exceeds 250MB
    unawaited(_trimStreamCache(dir));
    final safeId = songId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    return File(p.join(dir.path, '${safeId}_${_audioQuality.name}.m4a'));
  }

  Future<void> _trimStreamCache(Directory dir) async {
    try {
      const maxBytes = 250 * 1024 * 1024;
      final files = <File>[];
      int total = 0;
      await for (final entity in dir.list()) {
        if (entity is File) {
          final len = await entity.length();
          total += len;
          files.add(entity);
        }
      }
      if (total <= maxBytes) return;
      final stats = await Future.wait(
        files.map((f) async => (file: f, stat: await f.stat())),
      );
      stats.sort((a, b) => a.stat.modified.compareTo(b.stat.modified));
      for (final entry in stats) {
        if (total <= maxBytes * 0.75) break;
        total -= entry.stat.size;
        await entry.file.delete();
      }
    } catch (_) {}
  }

  Future<void> _loadAndPlayCurrent({bool retry = false}) async {
    if (_currentIndex < 0 || _currentIndex >= _songs.length) return;
    final reqId = ++_loadRequestId;
    final song = _songs[_currentIndex];
    currentSong$.add(song);
    mediaItem.add(song.toMediaItem());
    isLoadingStream$.add(true);
    _activeSkipSegments = const [];
    _lastSkippedSegmentStart = null;
    _completionTriggeredForCurrent = false;
    _awaitingZeroPos = true;

    // Immediately stop old track & reset playback controls so the UI,
    // notification, and lock screen switch to the new song right away.
    _broadcastState(_player.playbackEvent);
    if (!retry) {
      await _player.stop();
      if (reqId != _loadRequestId) return;
    }

    // Fetch SponsorBlock segments in background without delaying playback
    if (_sponsorBlockEnabled) {
      unawaited(
        _sponsorBlock.getSkipSegments(song.id).then((segments) {
          if (reqId == _loadRequestId && currentSong$.value?.id == song.id) {
            _activeSkipSegments = segments;
          }
        }),
      );
    }

    try {
      AudioSource source;
      final savedLocalPath = song.localPath ?? await localPathLookup?.call(song.id);
      if (reqId != _loadRequestId) return;

      final hasRealLocalFile = !kIsWeb &&
          savedLocalPath != null &&
          savedLocalPath.isNotEmpty &&
          await File(savedLocalPath).exists();
      if (reqId != _loadRequestId) return;

      if (hasRealLocalFile) {
        source = AudioSource.file(savedLocalPath);
      } else if (_yt.useProxy && !song.id.startsWith('web_demo_')) {
        // Wait for proxy to cache cold tracks (up to 45s) so ExoPlayer never hits 8s timeout
        await _yt.warmUpProxyStream(song.id, quality: _audioQuality);
        if (reqId != _loadRequestId) return;
        final proxyUrl = _yt.getProxyStreamUrl(
          song.id,
          quality: _audioQuality,
        );
        final isLongMix = song.duration > const Duration(minutes: 15);
        if (!kIsWeb && !isLongMix) {
          // Disk-caching source for normal tracks (<= 15m):
          // Preloads smoothly to 100% and NEVER re-downloads when seeking back or replaying!
          final cacheFile = await _getStreamCacheFile(song.id);
          if (reqId != _loadRequestId) return;
          // ignore: experimental_member_use
          source = LockCachingAudioSource(
            Uri.parse(proxyUrl),
            cacheFile: cacheFile,
            tag: song.id,
          );
        } else {
          // For 1-hour+ mixes, use HTTP 206 Range streaming so clicking minute 45 jumps immediately
          source = AudioSource.uri(Uri.parse(proxyUrl));
        }
      } else if (kIsWeb) {
        final url = await _yt.getAudioStreamUrl(
          song.id,
          quality: _audioQuality,
          forceRefresh: retry,
        );
        if (reqId != _loadRequestId) return;
        source = AudioSource.uri(Uri.parse(url));
      } else {
        final resolved = await _yt.getResolvedAudioStream(
          song.id,
          quality: _audioQuality,
          forceRefresh: retry,
        );
        if (reqId != _loadRequestId) return;
        source = YouTubeStreamAudioSource(
          resolved: resolved,
          dio: _yt.dio,
          tag: song.id,
        );
      }

      if (reqId != _loadRequestId) return;
      final session = await AudioSession.instance;
      await session.setActive(true);
      if (reqId != _loadRequestId) return;

      await _player.setAudioSource(
        source,
        initialPosition: Duration.zero,
        preload: true,
      );
      if (reqId != _loadRequestId) return;

      // Always force player position back to 0:00 before starting the new track
      await _player.seek(Duration.zero);
      if (reqId != _loadRequestId) return;
      if (_player.position <= const Duration(seconds: 2)) {
        _awaitingZeroPos = false;
      }

      isLoadingStream$.add(false);
      _broadcastState(_player.playbackEvent);
      // Do NOT await _player.play() — in just_audio, play() completes only when paused/finished!
      unawaited(_player.play());
      // Ensure playback actually starts on first tap if ExoPlayer was still settling
      Future<void>.delayed(const Duration(milliseconds: 200), () {
        if (reqId == _loadRequestId &&
            !_player.playing &&
            _player.processingState == ProcessingState.ready) {
          unawaited(_player.play());
        }
      });

      // Pre-fetch next 2 tracks in queue in background so skipping is instant
      for (var offset = 1; offset <= 2; offset++) {
        if (_currentIndex + offset < _songs.length) {
          final nextSong = _songs[_currentIndex + offset];
          unawaited(_yt.prefetchAudioUrl(nextSong.id, quality: _audioQuality));
        }
      }
    } catch (e) {
      if (reqId != _loadRequestId) return;
      final isAuthError = e.toString().contains('401');
      if (!retry && !isAuthError && song.localPath == null) {
        await _loadAndPlayCurrent(retry: true);
        return;
      }
      rethrow;
    } finally {
      if (reqId == _loadRequestId) {
        isLoadingStream$.add(false);
      }
    }
  }

  Future<void> _handleTrackCompleted() async {
    if (_repeatMode == AudioServiceRepeatMode.one) {
      _completionTriggeredForCurrent = false;
      await _player.seek(Duration.zero);
      unawaited(_player.play());
      return;
    }

    if (_currentIndex + 1 < _songs.length) {
      _currentIndex += 1;
      await _loadAndPlayCurrent();
      return;
    }

    if (_repeatMode == AudioServiceRepeatMode.all && _songs.isNotEmpty) {
      _currentIndex = 0;
      await _loadAndPlayCurrent();
      return;
    }

    // Smart Autoplay: fetch personalized related tracks
    if (_autoplayEnabled && currentSong$.value != null && onNeedAutoplay != null) {
      final related = await onNeedAutoplay!(currentSong$.value!);
      final existingIds = _songs.map((s) => s.id).toSet();
      final fresh = related.where((s) => !existingIds.contains(s.id)).toList();
      if (fresh.isNotEmpty) {
        _songs.addAll(fresh);
        _currentIndex += 1;
        _syncQueueStreams();
        await _loadAndPlayCurrent();
      }
    }
  }

  void _recordSkipOrPartialIfNeeded() {
    final prev = currentSong$.value;
    if (prev == null) return;
    final posSec = _player.position.inSeconds;
    final durSec = (_player.duration ?? prev.duration).inSeconds;
    if (durSec <= 0) return;

    final ratio = posSec / durSec;
    if (posSec > 2 && posSec < 15 && ratio < 0.2) {
      onTrackSignal?.call(prev, SignalType.skip);
    } else if (ratio >= 0.4 && ratio < 0.8) {
      onTrackSignal?.call(prev, SignalType.partialPlay);
    } else if (ratio >= 0.8) {
      onTrackSignal?.call(prev, SignalType.complete);
    }
  }

  void _syncQueueStreams() {
    songsQueue$.add(List.unmodifiable(_songs));
    queue.add(_songs.map((s) => s.toMediaItem()).toList());
  }

  // ---- Sleep Timer ----
  void setSleepTimer(Duration? duration) {
    _sleepTimer?.cancel();
    if (duration == null) {
      sleepTimerEnd$.add(null);
      return;
    }
    final endTime = DateTime.now().add(duration);
    sleepTimerEnd$.add(endTime);
    _sleepTimer = Timer(duration, () async {
      const steps = 10;
      final initialVol = _player.volume;
      for (var i = steps - 1; i >= 0; i--) {
        await _player.setVolume(initialVol * (i / steps));
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
      await pause();
      await _player.setVolume(initialVol);
      sleepTimerEnd$.add(null);
    });
  }

  // ---- BaseAudioHandler Overrides ----
  @override
  Future<void> play() => _player.play();

  @override
  Future<void> pause() => _player.pause();

  @override
  Future<void> seek(Duration position) {
    _awaitingZeroPos = false;
    return _player.seek(position);
  }

  @override
  Future<void> stop() async {
    await _player.stop();
    await super.stop();
  }

  @override
  Future<void> skipToNext() async {
    if (_songs.isEmpty) return;
    _recordSkipOrPartialIfNeeded();
    if (_currentIndex + 1 < _songs.length) {
      _currentIndex += 1;
      await _loadAndPlayCurrent();
    } else if (_repeatMode == AudioServiceRepeatMode.all) {
      _currentIndex = 0;
      await _loadAndPlayCurrent();
    } else if (_autoplayEnabled && currentSong$.value != null && onNeedAutoplay != null) {
      final related = await onNeedAutoplay!(currentSong$.value!);
      final existingIds = _songs.map((s) => s.id).toSet();
      final fresh = related.where((s) => !existingIds.contains(s.id)).toList();
      if (fresh.isNotEmpty) {
        _songs.addAll(fresh);
        _currentIndex += 1;
        _syncQueueStreams();
        await _loadAndPlayCurrent();
      }
    }
  }

  @override
  Future<void> skipToPrevious() async {
    if (_songs.isEmpty) return;
    if (_player.position.inSeconds > 3) {
      await _player.seek(Duration.zero);
      return;
    }
    if (_currentIndex > 0) {
      _currentIndex -= 1;
      await _loadAndPlayCurrent();
    }
  }

  @override
  Future<void> skipToQueueItem(int index) async {
    if (index < 0 || index >= _songs.length) return;
    _recordSkipOrPartialIfNeeded();
    _currentIndex = index;
    await _loadAndPlayCurrent();
  }

  @override
  Future<void> setSpeed(double speed) async {
    await _player.setSpeed(speed);
    playbackSpeed$.add(speed);
  }

  @override
  Future<void> setRepeatMode(AudioServiceRepeatMode repeatMode) async {
    _repeatMode = repeatMode;
    _broadcastState(_player.playbackEvent);
  }

  @override
  Future<void> setShuffleMode(AudioServiceShuffleMode shuffleMode) async {
    _shuffleEnabled = shuffleMode != AudioServiceShuffleMode.none;
    if (_shuffleEnabled && _songs.length > 2) {
      final current = _currentIndex >= 0 ? _songs[_currentIndex] : null;
      final rest = _songs.where((s) => s.id != current?.id).toList()..shuffle();
      _songs
        ..clear()
        ..addAll([?current, ...rest]);
      _currentIndex = current != null ? 0 : -1;
      _syncQueueStreams();
    }
    _broadcastState(_player.playbackEvent);
  }

  void _broadcastState(PlaybackEvent event) {
    final loadingNewTrack = isLoadingStream$.value;
    final hideStalePos = loadingNewTrack || _awaitingZeroPos;
    final playing = !loadingNewTrack && _player.playing;
    playbackState.add(
      playbackState.value.copyWith(
        controls: [
          MediaControl.skipToPrevious,
          if (playing) MediaControl.pause else MediaControl.play,
          MediaControl.skipToNext,
          MediaControl.stop,
        ],
        systemActions: const {
          MediaAction.seek,
          MediaAction.seekForward,
          MediaAction.seekBackward,
        },
        androidCompactActionIndices: const [0, 1, 2],
        processingState: loadingNewTrack
            ? AudioProcessingState.loading
            : const {
                ProcessingState.idle: AudioProcessingState.idle,
                ProcessingState.loading: AudioProcessingState.loading,
                ProcessingState.buffering: AudioProcessingState.buffering,
                ProcessingState.ready: AudioProcessingState.ready,
                ProcessingState.completed: AudioProcessingState.completed,
              }[_player.processingState]!,
        playing: playing,
        updatePosition: hideStalePos ? Duration.zero : _player.position,
        bufferedPosition:
            hideStalePos ? Duration.zero : _player.bufferedPosition,
        speed: _player.speed,
        queueIndex: _currentIndex >= 0 ? _currentIndex : null,
        repeatMode: _repeatMode,
        shuffleMode: _shuffleEnabled
            ? AudioServiceShuffleMode.all
            : AudioServiceShuffleMode.none,
      ),
    );
  }

  Future<void> disposeHandler() async {
    _sleepTimer?.cancel();
    await sleepTimerEnd$.close();
    await songsQueue$.close();
    await currentSong$.close();
    await isLoadingStream$.close();
    await playbackSpeed$.close();
    await eqPreset$.close();
    await sponsorSkipNotice$.close();
    await _player.dispose();
  }
}
