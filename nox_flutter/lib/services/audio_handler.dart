import 'dart:async';
import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';
import '../models/track.dart';
import 'nox_api.dart';
import 'storage_service.dart';

class NoxAudioHandler extends BaseAudioHandler with QueueHandler, SeekHandler {
  final NoxApi api;
  final StorageService storage;
  final AudioPlayer _player = AudioPlayer(
    audioLoadConfiguration: const AudioLoadConfiguration(
      androidLoadControl: AndroidLoadControl(
        minBufferDuration: Duration(seconds: 12),
        maxBufferDuration: Duration(seconds: 35),
        bufferForPlaybackDuration: Duration(milliseconds: 450),
        bufferForPlaybackAfterRebufferDuration: Duration(milliseconds: 1000),
      ),
    ),
  );

  List<Track> _tracks = [];
  int _currentIndex = -1;
  bool _shuffle = false;
  LoopMode _loopMode = LoopMode.off;
  int _playSeq = 0;

  final ValueNotifier<Track?> currentTrack = ValueNotifier<Track?>(null);
  final ValueNotifier<bool> isPlaying = ValueNotifier<bool>(false);
  final ValueNotifier<bool> isBuffering = ValueNotifier<bool>(false);
  final ValueNotifier<Duration> position = ValueNotifier<Duration>(Duration.zero);
  final ValueNotifier<Duration> duration = ValueNotifier<Duration>(Duration.zero);
  final ValueNotifier<bool> shuffleEnabled = ValueNotifier<bool>(false);
  final ValueNotifier<LoopMode> loopMode = ValueNotifier<LoopMode>(LoopMode.off);

  List<Track> get currentQueue => List.unmodifiable(_tracks);
  int get currentIndex => _currentIndex;

  NoxAudioHandler({required this.api, required this.storage}) {
    _initAudioSession();
    _bindPlayerStreams();
  }

  Future<void> _initAudioSession() async {
    final session = await AudioSession.instance;
    await session.configure(const AudioSessionConfiguration.music());
  }

  void _bindPlayerStreams() {
    _player.playbackEventStream.listen(_broadcastState);

    _player.playingStream.listen((playing) {
      isPlaying.value = playing;
    });

    _player.processingStateStream.listen((state) {
      isBuffering.value =
          state == ProcessingState.loading || state == ProcessingState.buffering;
      if (state == ProcessingState.completed) {
        if (_loopMode == LoopMode.one) {
          seek(Duration.zero);
          play();
        } else {
          skipToNext();
        }
      }
    });

    _player.positionStream.listen((pos) {
      position.value = pos;
    });

    _player.durationStream.listen((dur) {
      if (dur != null && dur > Duration.zero) {
        duration.value = dur;
        final cur = currentTrack.value;
        if (cur != null) {
          mediaItem.add(_toMediaItem(cur, dur));
        }
      }
    });
  }

  MediaItem _toMediaItem(Track t, [Duration? dur]) {
    final covUrl = api.buildCoverUrl(t.cover);
    return MediaItem(
      id: t.id,
      title: t.title,
      artist: t.artist,
      duration: dur ?? (t.duration > 0 ? Duration(seconds: t.duration) : null),
      artUri: covUrl.isNotEmpty ? Uri.tryParse(covUrl) : null,
    );
  }

  void _broadcastState(PlaybackEvent event) {
    final playing = _player.playing;
    playbackState.add(playbackState.value.copyWith(
      controls: [
        MediaControl.skipToPrevious,
        if (playing) MediaControl.pause else MediaControl.play,
        MediaControl.skipToNext,
      ],
      systemActions: const {
        MediaAction.seek,
        MediaAction.seekForward,
        MediaAction.seekBackward,
      },
      androidCompactActionIndices: const [0, 1, 2],
      processingState: const {
        ProcessingState.idle: AudioProcessingState.idle,
        ProcessingState.loading: AudioProcessingState.loading,
        ProcessingState.buffering: AudioProcessingState.buffering,
        ProcessingState.ready: AudioProcessingState.ready,
        ProcessingState.completed: AudioProcessingState.completed,
      }[_player.processingState]!,
      playing: playing,
      updatePosition: _player.position,
      bufferedPosition: _player.bufferedPosition,
      speed: _player.speed,
      queueIndex: _currentIndex >= 0 ? _currentIndex : null,
    ));
  }

  Future<void> playQueue(List<Track> tracks, int startIndex) async {
    if (tracks.isEmpty) return;
    _tracks = List<Track>.from(tracks);
    final idx = startIndex.clamp(0, _tracks.length - 1);
    queue.add(_tracks.map((t) => _toMediaItem(t)).toList());
    await _loadAndPlayIndex(idx);
  }

  Future<void> _loadAndPlayIndex(int index) async {
    if (index < 0 || index >= _tracks.length) return;
    final seq = ++_playSeq;
    _currentIndex = index;
    var tr = _tracks[index];

    currentTrack.value = tr;
    isBuffering.value = true;
    position.value = Duration.zero;
    duration.value = tr.duration > 0 ? Duration(seconds: tr.duration) : Duration.zero;
    mediaItem.add(_toMediaItem(tr));

    await api.ensureSession();
    if (seq != _playSeq) return;

    var url = api.buildStreamUrl(tr);
    if (url.isEmpty) {
      final resolved = await api.resolveTrack(tr);
      if (seq != _playSeq) return;
      if (resolved != null) {
        tr = resolved;
        _tracks[index] = tr;
        currentTrack.value = tr;
        url = api.buildStreamUrl(tr);
      }
    }

    if (url.isEmpty) {
      isBuffering.value = false;
      return;
    }

    Future<bool> tryPlayUrl(String targetUrl, Track trackForTag) async {
      try {
        final source = AudioSource.uri(
          Uri.parse(targetUrl),
          headers: api.streamHeaders,
          tag: _toMediaItem(trackForTag),
        );
        await _player.setAudioSource(source);
        if (seq != _playSeq) return true;
        unawaited(_player.play().catchError((_) {}));
        unawaited(storage.addHistory(trackForTag));
        _prewarmNeighbors(index);
        return true;
      } catch (_) {
        return false;
      }
    }

    // 1. Основная попытка воспроизведения
    if (await tryPlayUrl(url, tr)) return;
    if (seq != _playSeq) return;

    // 2. Для SoundCloud HLS: ExoPlayer требует расширение .m3u8 в пути URL!
    if (url.contains('src=sc') && url.contains('/api/stream?')) {
      final hlsUrl = url.replaceFirst('/api/stream?', '/api/stream.m3u8?');
      if (await tryPlayUrl(hlsUrl, tr)) return;
      if (seq != _playSeq) return;
    }

    // 3. Для холодного YouTube (src=yt): если первый запрос упёрся в 8с таймаут ExoPlayer,
    // к моменту повтора сервер уже закончил yt-dlp и отдаёт поток мгновенно!
    if (url.contains('src=yt')) {
      if (await tryPlayUrl(url, tr)) return;
      if (seq != _playSeq) return;
    }

    // 4. Фоллбэк: пробуем перерезолвить трек на альтернативный источник (MP3 <-> YT)
    final fallback = await api.resolveTrack(tr, prefer: tr.mp3Url.isNotEmpty ? 'yt' : 'mp3');
    if (seq != _playSeq) return;
    if (fallback != null) {
      final fbUrl = api.buildStreamUrl(fallback);
      if (fbUrl.isNotEmpty) {
        _tracks[index] = fallback;
        currentTrack.value = fallback;
        if (await tryPlayUrl(fbUrl, fallback)) return;
      }
    }
    if (seq == _playSeq) {
      isBuffering.value = false;
    }
  }

  void _prewarmNeighbors(int index) {
    if (_tracks.length < 2) return;
    final nextIdx = (index + 1) % _tracks.length;
    unawaited(api.preresolve(_tracks[nextIdx]));
    if (_tracks.length > 2) {
      final prevIdx = (index - 1 + _tracks.length) % _tracks.length;
      unawaited(api.preresolve(_tracks[prevIdx]));
    }
  }

  @override
  Future<void> play() => _player.play();

  @override
  Future<void> pause() => _player.pause();

  @override
  Future<void> seek(Duration pos) => _player.seek(pos);

  @override
  Future<void> skipToNext() async {
    if (_tracks.isEmpty) return;
    int nextIdx;
    if (_shuffle && _tracks.length > 1) {
      nextIdx = (DateTime.now().microsecondsSinceEpoch % _tracks.length);
      if (nextIdx == _currentIndex) nextIdx = (nextIdx + 1) % _tracks.length;
    } else {
      nextIdx = (_currentIndex + 1) % _tracks.length;
    }
    await _loadAndPlayIndex(nextIdx);
  }

  @override
  Future<void> skipToPrevious() async {
    if (_tracks.isEmpty) return;
    if (_player.position.inSeconds > 4) {
      await seek(Duration.zero);
      return;
    }
    final prevIdx = (_currentIndex - 1 + _tracks.length) % _tracks.length;
    await _loadAndPlayIndex(prevIdx);
  }

  Future<void> togglePlayPause() async {
    if (_player.playing) {
      await pause();
    } else {
      await play();
    }
  }

  void toggleShuffle() {
    _shuffle = !_shuffle;
    shuffleEnabled.value = _shuffle;
  }

  void cycleLoopMode() {
    if (_loopMode == LoopMode.off) {
      _loopMode = LoopMode.all;
    } else if (_loopMode == LoopMode.all) {
      _loopMode = LoopMode.one;
    } else {
      _loopMode = LoopMode.off;
    }
    loopMode.value = _loopMode;
  }

  @override
  Future<void> stop() async {
    await _player.stop();
    await super.stop();
  }
}
