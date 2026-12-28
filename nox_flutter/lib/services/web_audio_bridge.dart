import 'dart:async';
import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:just_audio/just_audio.dart';
import 'local_www_server.dart';

typedef JsEventSink = void Function(Map<String, dynamic> event);
typedef JsCommandSink = void Function(String jsCode);

/// Нативный ExoPlayer (Android) / AVPlayer (iOS) движок с 300мс fast-start буфером,
/// экраном блокировки (audio_service) и потоковым прокси без ошибок iOS -11828.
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

  JsEventSink? onJsEvent;
  JsCommandSink? onJsCommand;

  int _loadSeq = 0;
  String _title = 'Nox';
  String _artist = '';
  double _maxDuration = 0;
  DateTime _lastTimeSent = DateTime.fromMillisecondsSinceEpoch(0);
  bool _endedFiredForSeq = false;
  String _lastPreloadedUrl = '';

  WebAudioBridgeHandler({required this.wwwServer}) {
    _initSession();
    _bindStreams();
  }

  Future<void> _initSession() async {
    final session = await AudioSession.instance;
    await session.configure(const AudioSessionConfiguration.music());
  }

  void _bindStreams() {
    _player.playbackEventStream.listen(_broadcastState);

    _player.playingStream.listen((playing) {
      onJsEvent?.call({'event': playing ? 'play' : 'pause'});
    });

    _player.durationStream.listen((dur) {
      if (dur != null && dur > Duration.zero) {
        final dSec = dur.inMilliseconds / 1000.0;
        final curItem = mediaItem.value;
        if (curItem != null) {
          mediaItem.add(curItem.copyWith(duration: dur));
        }
        onJsEvent?.call({'event': 'meta', 'd': dSec});
      }
    });

    _player.positionStream.listen((pos) {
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
    });

    _player.processingStateStream.listen((state) {
      if (state == ProcessingState.completed && !_endedFiredForSeq) {
        _endedFiredForSeq = true;
        onJsEvent?.call({'event': 'ended'});
      }
    });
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

  void avPreload(String url) {
    if (url.isEmpty || url == _lastPreloadedUrl) return;
    _lastPreloadedUrl = url;
    unawaited(wwwServer.warmStream(url));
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
  }) async {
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
      // SoundCloud HLS fallback (.m3u8) напрямую
      final hls = upstreamUrl.replaceFirst('/api/stream', '/api/stream.m3u8');
      ok = await tryUrl(hls);
    }
    if (!ok && seq == _loadSeq && upstreamUrl.contains('/api/stream') && upstreamUrl.contains('src=yt')) {
      // Однократный быстрый повтор на случай холодного старта YouTube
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
    await _player.setVolume(vol.clamp(0.0, 1.0));
  }

  Future<void> setRate(double rate) async {
    await _player.setSpeed(rate.clamp(0.5, 2.0));
  }

  @override
  Future<void> play() async {
    unawaited(_player.play().catchError((_) {}));
  }

  @override
  Future<void> pause() async {
    await _player.pause();
  }

  @override
  Future<void> seek(Duration position) async {
    await _player.seek(position);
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
    await _player.stop();
    await super.stop();
  }
}
