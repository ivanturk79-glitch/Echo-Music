import 'dart:async';
import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:just_audio/just_audio.dart';
import 'local_www_server.dart';

typedef JsEventSink = void Function(Map<String, dynamic> event);
typedef JsCommandSink = void Function(String jsCode);

/// Нативный ExoPlayer (Android) / AVPlayer (iOS) движок с 300мс fast-start буфером,
/// поддержкой кроссфейда, экраном блокировки (audio_service) и потоковым прокси.
class WebAudioBridgeHandler extends BaseAudioHandler with SeekHandler {
  final LocalWwwServer wwwServer;

  final AudioPlayer _player = AudioPlayer(
    audioLoadConfiguration: const AudioLoadConfiguration(
      androidLoadControl: AndroidLoadControl(
        minBufferDuration: Duration(seconds: 10),
        maxBufferDuration: Duration(seconds: 32),
        bufferForPlaybackDuration: Duration(milliseconds: 300),
        bufferForPlaybackAfterRebufferDuration: Duration(milliseconds: 700),
      ),
    ),
  );

  final List<StreamSubscription<dynamic>> _subs = <StreamSubscription<dynamic>>[];

  JsEventSink? onJsEvent;
  JsCommandSink? onJsCommand;

  int _loadSeq = 0;
  String _title = 'Nox';
  String _artist = '';
  double _maxDuration = 0;
  double _targetVolume = 1.0;
  DateTime _lastTimeSent = DateTime.fromMillisecondsSinceEpoch(0);
  bool _endedFiredForSeq = false;
  String _lastPreloadedUrl = '';
  Map<String, dynamic>? _nextQueuedTrack;
  Timer? _bgAutoNextTimer;
  bool _wasPlayingBeforeInterrupt = false;

  WebAudioBridgeHandler({required this.wwwServer}) {
    _initSession();
    _bindStreams();
  }

  Future<void> _initSession() async {
    try {
      final session = await AudioSession.instance;
      await session.configure(const AudioSessionConfiguration.music());
      // Корректная обработка звонков, голосовых сообщений и отключения наушников в фоне!
      _subs.add(session.interruptionEventStream.listen((ev) {
        if (ev.begin) {
          if (ev.type == AudioInterruptionType.duck) {
            unawaited(_player.setVolume((_targetVolume * 0.35).clamp(0.05, 1.0)).catchError((_) {}));
          } else {
            _wasPlayingBeforeInterrupt = _player.playing;
            unawaited(_player.pause().catchError((_) {}));
          }
        } else {
          if (ev.type == AudioInterruptionType.duck) {
            unawaited(_player.setVolume(_targetVolume).catchError((_) {}));
          } else if (_wasPlayingBeforeInterrupt && ev.type == AudioInterruptionType.pause) {
            _wasPlayingBeforeInterrupt = false;
            unawaited(_player.play().catchError((_) {}));
          }
        }
      }));
      _subs.add(session.becomingNoisyEventStream.listen((_) {
        unawaited(_player.pause().catchError((_) {}));
      }));
    } catch (_) {}
  }

  void _bindStreams() {
    _subs.add(_player.playbackEventStream.listen(_broadcastState));

    _subs.add(_player.playingStream.listen((playing) {
      onJsEvent?.call({'event': playing ? 'play' : 'pause'});
    }));

    _subs.add(_player.durationStream.listen((dur) {
      if (dur != null && dur > Duration.zero) {
        final dSec = dur.inMilliseconds / 1000.0;
        final curItem = mediaItem.value;
        if (curItem != null) {
          mediaItem.add(curItem.copyWith(duration: dur));
        }
        onJsEvent?.call({'event': 'meta', 'd': dSec});
      }
    }));

    _subs.add(_player.positionStream.listen((pos) {
      final now = DateTime.now();
      if (now.difference(_lastTimeSent).inMilliseconds < 220) return;
      _lastTimeSent = now;
      final tSec = pos.inMilliseconds / 1000.0;
      final dSec = (_player.duration?.inMilliseconds ?? 0) / 1000.0;
      if (_maxDuration > 30 && tSec >= _maxDuration && !_endedFiredForSeq) {
        _endedFiredForSeq = true;
        onJsEvent?.call({'event': 'ended'});
        return;
      }
      onJsEvent?.call({
        'event': 'time',
        't': tSec,
        'd': dSec,
        'playing': _player.playing,
      });
    }));

    _subs.add(_player.processingStateStream.listen((state) {
      final dur = _player.duration ?? Duration.zero;
      if (state == ProcessingState.completed && !_endedFiredForSeq && dur > const Duration(seconds: 2)) {
        _endedFiredForSeq = true;
        final finishedSeq = _loadSeq;
        onJsEvent?.call({'event': 'ended'});
        // Фоновая страховка для iOS: если WKWebView усыплён и не прислал avLoad за 1.6с —
        // нативно запускаем предзагруженный следующий трек, чтобы музыка в фоне не обрывалась!
        _bgAutoNextTimer?.cancel();
        final queued = _nextQueuedTrack;
        if (queued != null && (queued['url']?.toString().isNotEmpty ?? false)) {
          _bgAutoNextTimer = Timer(const Duration(milliseconds: 1600), () {
            if (_loadSeq == finishedSeq && _nextQueuedTrack != null) {
              final next = _nextQueuedTrack!;
              _nextQueuedTrack = null;
              unawaited(avLoad(
                url: (next['url'] ?? '').toString(),
                title: (next['title'] ?? 'Nox').toString(),
                artist: (next['artist'] ?? '').toString(),
                artwork: (next['artwork'] ?? '').toString(),
                duration: (next['duration'] is num) ? (next['duration'] as num).toDouble() : 0.0,
                autoplay: true,
              ));
            }
          });
        }
      }
    }));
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
    ));
  }

  Uri? _resolveArtUri(String artwork) {
    if (artwork.isEmpty) return null;
    final up = wwwServer.resolveUpstreamUrl(artwork);
    return up.isNotEmpty ? Uri.tryParse(up) : null;
  }

  void updateArtwork(String artwork) {
    final cur = mediaItem.value;
    final artUri = _resolveArtUri(artwork);
    if (cur != null && artUri != null) {
      mediaItem.add(cur.copyWith(artUri: artUri));
    }
  }

  void avPreload(
    String url, {
    String title = '',
    String artist = '',
    String artwork = '',
    double duration = 0,
  }) {
    if (url.isEmpty) return;
    _nextQueuedTrack = {
      'url': url,
      'title': title.isNotEmpty ? title : 'Nox',
      'artist': artist,
      'artwork': artwork,
      'duration': duration,
    };
    if (url == _lastPreloadedUrl) return;
    _lastPreloadedUrl = url;
    unawaited(wwwServer.warmStream(url));
  }

  /// Плавный кроссфейд-переход: короткий fade-out текущего трека -> avLoad -> плавный fade-in.
  Future<void> avCrossfade({
    required String url,
    required String title,
    required String artist,
    String artwork = '',
    double duration = 0,
    double maxDuration = 0,
    double rate = 1.0,
    double fadeSec = 2.0,
  }) async {
    final startSeq = _loadSeq;
    final baseVol = _targetVolume.clamp(0.05, 1.0);
    if (_player.playing) {
      for (final step in const [0.75, 0.50, 0.28, 0.12]) {
        if (_loadSeq != startSeq) return;
        try {
          await _player.setVolume((baseVol * step).clamp(0.0, 1.0));
        } catch (_) {}
        await Future<void>.delayed(const Duration(milliseconds: 90));
      }
    }
    if (_loadSeq != startSeq) return;
    await avLoad(
      url: url,
      title: title,
      artist: artist,
      artwork: artwork,
      duration: duration,
      maxDuration: maxDuration,
      rate: rate,
      autoplay: true,
      initialVolume: (baseVol * 0.25).clamp(0.05, 1.0),
    );
    final afterSeq = _loadSeq;
    final fadeSteps = fadeSec > 1.0 ? 5 : 3;
    for (var i = 1; i <= fadeSteps; i++) {
      if (_loadSeq != afterSeq) return;
      await Future<void>.delayed(const Duration(milliseconds: 110));
      final v = baseVol * (0.25 + 0.75 * (i / fadeSteps));
      try {
        await _player.setVolume(v.clamp(0.0, 1.0));
      } catch (_) {}
    }
  }

  Future<void> avLoad({
    required String url,
    required String title,
    required String artist,
    String artwork = '',
    double duration = 0,
    double maxDuration = 0,
    double rate = 1.0,
    bool autoplay = true,
    double? initialVolume,
  }) async {
    _bgAutoNextTimer?.cancel();
    final seq = ++_loadSeq;
    _endedFiredForSeq = false;
    _title = title.isNotEmpty ? title : 'Nox';
    _artist = artist;
    _maxDuration = maxDuration;

    final upstreamUrl = wwwServer.resolveUpstreamUrl(url);
    final playUrl = wwwServer.buildNativeStreamUrl(url);

    mediaItem.add(MediaItem(
      id: upstreamUrl.isNotEmpty ? upstreamUrl : url,
      title: _title,
      artist: _artist,
      duration: duration > 0 ? Duration(milliseconds: (duration * 1000).round()) : null,
      artUri: _resolveArtUri(artwork),
    ));

    // ВАЖНО: не передаём headers в AudioSource.uri, чтобы just_audio на iOS не поднимал
    // внутренний прокси без расширения (причина -11828). Все заголовки ставит LocalWwwServer!
    Future<bool> tryUrl(String target) async {
      if (target.isEmpty) return false;
      try {
        final src = AudioSource.uri(Uri.parse(target));
        await _player.setAudioSource(src).timeout(const Duration(seconds: 18));
        if (seq != _loadSeq) return true;
        await _player.setVolume((initialVolume ?? _targetVolume).clamp(0.0, 1.0));
        if ((rate - 1.0).abs() > 0.01) {
          await _player.setSpeed(rate.clamp(0.5, 2.0));
        }
        if (autoplay) {
          unawaited(_player.play().catchError((_) {}));
        }
        return true;
      } catch (_) {
        return false;
      }
    }

    var ok = await tryUrl(playUrl);
    if (!ok && seq == _loadSeq && upstreamUrl.contains('/api/stream') && upstreamUrl.contains('src=sc') && !upstreamUrl.contains('.m3u8')) {
      final hls = upstreamUrl.replaceFirst('/api/stream', '/api/stream.m3u8');
      ok = await tryUrl(hls);
    }
    if (!ok && seq == _loadSeq && upstreamUrl.contains('/api/stream') && upstreamUrl.contains('src=yt')) {
      ok = await tryUrl(playUrl);
    }
    if (!ok && seq == _loadSeq) {
      onJsEvent?.call({'event': 'error'});
    }
  }

  void setMaxDuration(double maxDur) {
    _maxDuration = maxDur;
  }

  void sendSync() {
    onJsEvent?.call({
      'event': 'sync',
      't': _player.position.inMilliseconds / 1000.0,
      'd': (_player.duration?.inMilliseconds ?? 0) / 1000.0,
      'playing': _player.playing,
      'title': _title,
      'artist': _artist,
    });
  }

  Future<void> setVolume(double vol) async {
    _targetVolume = vol.clamp(0.0, 1.0);
    try {
      await _player.setVolume(_targetVolume);
    } catch (_) {}
  }

  Future<void> setRate(double rate) async {
    try {
      await _player.setSpeed(rate.clamp(0.5, 2.0));
    } catch (_) {}
  }

  @override
  Future<void> play() async {
    unawaited(_player.play().catchError((_) {}));
  }

  @override
  Future<void> pause() async {
    try {
      await _player.pause();
    } catch (_) {}
  }

  @override
  Future<void> seek(Duration position) async {
    try {
      await _player.seek(position);
    } catch (_) {}
  }

  @override
  Future<void> skipToNext() async {
    onJsCommand?.call('if(typeof step==="function")step(1,true);');
  }

  @override
  Future<void> skipToPrevious() async {
    onJsCommand?.call('if(typeof step==="function")step(-1);');
  }

  @override
  Future<void> stop() async {
    try {
      await _player.stop();
    } catch (_) {}
    await super.stop();
  }

  Future<void> dispose() async {
    _bgAutoNextTimer?.cancel();
    for (final s in _subs) {
      await s.cancel();
    }
    _subs.clear();
    await _player.dispose();
  }
}
