import 'dart:async';
import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:just_audio/just_audio.dart';

typedef JsEventSink = void Function(Map<String, dynamic> event);
typedef JsCommandSink = void Function(String jsCode);

/// Нативный ExoPlayer (Android) / AVPlayer (iOS) движок с 450мс fast-start буфером,
/// экраном блокировки (audio_service) и 100% совместимостью с протоколом index.html (noxNative).
class WebAudioBridgeHandler extends BaseAudioHandler with SeekHandler {
  final AudioPlayer _player = AudioPlayer(
    audioLoadConfiguration: const AudioLoadConfiguration(
      androidLoadControl: AndroidLoadControl(
        minBufferDuration: Duration(seconds: 10),
        maxBufferDuration: Duration(seconds: 32),
        bufferForPlaybackDuration: Duration(milliseconds: 450),
        bufferForPlaybackAfterRebufferDuration: Duration(milliseconds: 900),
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

  WebAudioBridgeHandler() {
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
      if (now.difference(_lastTimeSent).inMilliseconds < 240) return;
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

    mediaItem.add(MediaItem(
      id: url,
      title: _title,
      artist: _artist,
      duration: duration > 0 ? Duration(milliseconds: (duration * 1000).round()) : null,
      artUri: artwork.isNotEmpty ? Uri.tryParse(artwork) : null,
    ));

    final headers = <String, String>{
      'User-Agent': 'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 Chrome/126.0 Mobile Safari/537.36',
    };
    if (url.contains('tuna.free') || url.contains('tuna.am')) {
      headers['X-Tuna-Skip-Browser-Warning'] = 'true';
    }
    if (url.contains('hitmotop') || url.contains('deliciouspeaches') || url.contains('hitmcdn')) {
      headers['Referer'] = 'https://rus.hitmotop.com/';
    }

    Future<bool> tryUrl(String target) async {
      try {
        final src = AudioSource.uri(Uri.parse(target), headers: headers);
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

    var ok = await tryUrl(url);
    if (!ok && seq == _loadSeq && url.contains('/api/stream?') && !url.contains('.m3u8')) {
      // Фоллбэк с явным расширением (.m3u8 для SoundCloud, .mp3 для iOS AVPlayer)
      final ext = url.contains('src=sc') ? '/api/stream.m3u8?' : '/api/stream.mp3?';
      ok = await tryUrl(url.replaceFirst('/api/stream?', ext));
    }
    if (!ok && seq == _loadSeq && url.contains('/api/stream') && url.contains('src=yt')) {
      // Однократный быстрый повтор на случай холодного старта YouTube
      ok = await tryUrl(url);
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
