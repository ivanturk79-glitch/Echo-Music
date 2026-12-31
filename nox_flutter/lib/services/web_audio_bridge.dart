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
    handleInterruptions: false,
    audioLoadConfiguration: const AudioLoadConfiguration(
      androidLoadControl: AndroidLoadControl(
        minBufferDuration: Duration(seconds: 6),
        maxBufferDuration: Duration(seconds: 28),
        bufferForPlaybackDuration: Duration(milliseconds: 200),
        bufferForPlaybackAfterRebufferDuration: Duration(milliseconds: 500),
      ),
      darwinLoadControl: DarwinLoadControl(
        automaticallyWaitsToMinimizeStalling: false,
        preferredForwardBufferDuration: Duration(seconds: 6),
      ),
    ),
  );

  final List<StreamSubscription<dynamic>> _subs = <StreamSubscription<dynamic>>[];
  AudioSession? _audioSession;

  JsEventSink? onJsEvent;
  JsCommandSink? onJsCommand;

  bool isInBackground = false;
  int _loadSeq = 0;
  int _activeReqId = 0;
  String _currentTrackKey = '';
  String _playMode = 'all';
  bool _sleepEndOfTrack = false;
  int _bgFailStreak = 0;
  bool _skipAcked = false;
  String _title = 'Nox';
  String _artist = '';
  String _currentUrl = '';
  String _currentArtwork = '';
  double _currentDuration = 0;
  double _maxDuration = 0;
  double _targetVolume = 1.0;
  DateTime _lastTimeSent = DateTime.fromMillisecondsSinceEpoch(0);
  bool _endedFiredForSeq = false;
  String _lastPreloadedUrl = '';
  Map<String, dynamic>? _nextQueuedTrack;
  final List<Map<String, dynamic>> _nativeQueue = <Map<String, dynamic>>[];
  final List<Map<String, dynamic>> _nativeHistory = <Map<String, dynamic>>[];
  ConcatenatingAudioSource? _playlist;
  final List<Map<String, dynamic>> _playlistMeta = <Map<String, dynamic>>[];
  int _lastPlaylistIndex = 0;
  bool _settingSource = false;
  int _queueUpdateSeq = 0;
  Timer? _bgAutoNextTimer;
  Timer? _bgSkipTimer;
  bool _wasPlayingBeforeInterrupt = false;

  WebAudioBridgeHandler({required this.wwwServer}) {
    _initSession();
    _bindStreams();
  }

  Future<void> _initSession() async {
    try {
      final session = await AudioSession.instance;
      _audioSession = session;
      await session.configure(const AudioSessionConfiguration.music());
      // Корректная обработка звонков, голосовых сообщений и отключения наушников в фоне!
      _subs.add(session.interruptionEventStream.listen((ev) {
        if (ev.begin) {
          if (ev.type == AudioInterruptionType.duck) {
            unawaited(_player.setVolume((_targetVolume * 0.35).clamp(0.05, 1.0)).catchError((_) {}));
          } else {
            _wasPlayingBeforeInterrupt = _player.playing && ev.type != AudioInterruptionType.unknown;
            unawaited(_player.pause().catchError((_) {}));
          }
        } else {
          if (ev.type == AudioInterruptionType.duck) {
            unawaited(_player.setVolume(_targetVolume).catchError((_) {}));
          } else if (_wasPlayingBeforeInterrupt && ev.type == AudioInterruptionType.pause) {
            _wasPlayingBeforeInterrupt = false;
            unawaited(play());
          }
        }
      }));
      _subs.add(session.becomingNoisyEventStream.listen((_) {
        _wasPlayingBeforeInterrupt = false;
        unawaited(_player.pause().catchError((_) {}));
      }));
    } catch (_) {}
  }

  void _emit(Map<String, dynamic> ev) {
    onJsEvent?.call({
      ...ev,
      'reqId': _activeReqId,
      'trackKey': _currentTrackKey,
    });
  }

  void _onTrackFinished(int finishedSeq) {
    if (_endedFiredForSeq || finishedSeq != _loadSeq) return;
    _endedFiredForSeq = true;

    if (_sleepEndOfTrack) {
      _sleepEndOfTrack = false;
      unawaited(_player.pause().catchError((_) {}));
      _emit({'event': 'sleepStop'});
      return;
    }

    if (_playMode == 'one') {
      if (isInBackground) {
        unawaited(() async {
          await seek(Duration.zero);
          await play();
        }());
        return;
      }
      _emit({'event': 'ended'});
      _bgAutoNextTimer?.cancel();
      _bgAutoNextTimer = Timer(const Duration(milliseconds: 1200), () {
        if (_loadSeq == finishedSeq && _endedFiredForSeq) {
          unawaited(() async {
            await seek(Duration.zero);
            await play();
          }());
        }
      });
      return;
    }

    if (isInBackground) {
      // В фоне единственный владелец автоперехода — нативный движок (исключает двойной скип!).
      unawaited(_playNextFromNativeQueue());
      return;
    }

    _emit({'event': 'ended'});
    // Страховка на случай, если приложение свернули прямо в момент завершения трека:
    _bgAutoNextTimer?.cancel();
    _bgAutoNextTimer = Timer(const Duration(milliseconds: 1200), () {
      if (_loadSeq == finishedSeq) {
        unawaited(_playNextFromNativeQueue());
      }
    });
  }

  void _bindStreams() {
    _subs.add(_player.playbackEventStream.listen(_broadcastState));

    _subs.add(_player.playingStream.listen((playing) {
      _emit({'event': playing ? 'play' : 'pause'});
    }));

    _subs.add(_player.durationStream.listen((dur) {
      if (dur != null && dur > Duration.zero) {
        final dSec = dur.inMilliseconds / 1000.0;
        final curItem = mediaItem.value;
        if (curItem != null) {
          mediaItem.add(curItem.copyWith(duration: dur));
        }
        _emit({'event': 'meta', 'd': dSec});
      }
    }));

    _subs.add(_player.positionStream.listen((pos) {
      final now = DateTime.now();
      if (now.difference(_lastTimeSent).inMilliseconds < 220) return;
      _lastTimeSent = now;
      final tSec = pos.inMilliseconds / 1000.0;
      final dSec = (_player.duration?.inMilliseconds ?? 0) / 1000.0;
      if (_maxDuration > 30 && tSec >= _maxDuration && !_endedFiredForSeq) {
        _onTrackFinished(_loadSeq);
        return;
      }
      _emit({
        'event': 'time',
        't': tSec,
        'd': dSec,
        'playing': _player.playing,
      });
    }));

    _subs.add(_player.currentIndexStream.listen((idx) {
      if (_settingSource || idx == null || idx < 0 || idx >= _playlistMeta.length) return;
      if (idx == _lastPlaylistIndex) return;
      final prevIdx = _lastPlaylistIndex;
      _lastPlaylistIndex = idx;
      if (_sleepEndOfTrack && idx > prevIdx) {
        _sleepEndOfTrack = false;
        unawaited(_player.pause().catchError((_) {}));
        _emit({'event': 'sleepStop'});
        return;
      }
      if (_currentUrl.isNotEmpty && idx > prevIdx) {
        _nativeHistory.add({
          'url': _currentUrl,
          'title': _title,
          'artist': _artist,
          'artwork': _currentArtwork,
          'duration': _currentDuration,
          'trackKey': _currentTrackKey,
        });
        if (_nativeHistory.length > 30) _nativeHistory.removeAt(0);
      }
      final meta = _playlistMeta[idx];
      _endedFiredForSeq = false;
      _maxDuration = 0;
      _currentUrl = (meta['url'] ?? '').toString();
      _title = (meta['title'] ?? 'Nox').toString();
      _artist = (meta['artist'] ?? '').toString();
      _currentArtwork = (meta['artwork'] ?? '').toString();
      _currentDuration = (meta['duration'] is num) ? (meta['duration'] as num).toDouble() : 0.0;
      _currentTrackKey = (meta['trackKey'] ?? '').toString();
      final upUrl = wwwServer.resolveUpstreamUrl(_currentUrl);
      mediaItem.add(MediaItem(
        id: upUrl.isNotEmpty ? upUrl : _currentUrl,
        title: _title,
        artist: _artist,
        duration: _currentDuration > 0 ? Duration(milliseconds: (_currentDuration * 1000).round()) : null,
        artUri: _resolveArtUri(_currentArtwork),
      ));
      if (idx > prevIdx && _nativeQueue.isNotEmpty) {
        final removeCount = (idx - prevIdx).clamp(0, _nativeQueue.length);
        _nativeQueue.removeRange(0, removeCount);
        _nextQueuedTrack = _nativeQueue.isNotEmpty ? _nativeQueue.first : null;
      }
      sendSync();
      if (idx + 1 < _playlistMeta.length) {
        final nextU = (_playlistMeta[idx + 1]['url'] ?? '').toString();
        if (nextU.isNotEmpty && !nextU.startsWith('/_nox_off/')) {
          unawaited(wwwServer.warmStream(nextU));
        }
      }
    }));

    _subs.add(_player.processingStateStream.listen((state) {
      final dur = _player.duration ?? Duration.zero;
      if (state == ProcessingState.completed && !_endedFiredForSeq && dur > const Duration(seconds: 2)) {
        _onTrackFinished(_loadSeq);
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
      _currentArtwork = artwork;
      mediaItem.add(cur.copyWith(artUri: artUri));
    }
  }

  void updateNowPlaying({
    required String title,
    required String artist,
    String artwork = '',
    double duration = 0,
  }) {
    if (title.isNotEmpty) _title = title;
    if (artist.isNotEmpty) _artist = artist;
    if (artwork.isNotEmpty) _currentArtwork = artwork;
    if (duration > 0) _currentDuration = duration;
    final cur = mediaItem.value;
    final artUri = artwork.isNotEmpty ? _resolveArtUri(artwork) : cur?.artUri;
    final dur = duration > 0 ? Duration(milliseconds: (duration * 1000).round()) : cur?.duration;
    mediaItem.add(MediaItem(
      id: cur?.id ?? (_currentUrl.isNotEmpty ? _currentUrl : 'nox'),
      title: _title,
      artist: _artist,
      duration: dur,
      artUri: artUri,
    ));
  }

  void setMode({String? mode, bool? sleepEndOfTrack}) {
    if (mode != null && mode.isNotEmpty) {
      _playMode = mode;
      final lm = (mode == 'one') ? LoopMode.one : LoopMode.off;
      unawaited(_player.setLoopMode(lm).catchError((_) {}));
    }
    if (sleepEndOfTrack != null) {
      _sleepEndOfTrack = sleepEndOfTrack;
    }
  }

  void ackSkip() {
    _skipAcked = true;
    _bgSkipTimer?.cancel();
  }

  AudioSource? _buildSourceForUrl(String rawUrl) {
    final playUrl = wwwServer.buildNativeStreamUrl(rawUrl);
    if (playUrl.isEmpty) return null;
    final uri = Uri.tryParse(playUrl);
    if (uri == null) return null;
    return AudioSource.uri(uri);
  }

  void setNativeQueue(List<Map<String, dynamic>> items) {
    _nativeQueue
      ..clear()
      ..addAll(items.where((m) => (m['url']?.toString().isNotEmpty ?? false)).take(50));
    if (_nativeQueue.isNotEmpty) {
      _nextQueuedTrack = _nativeQueue.first;
      final firstUrl = (_nativeQueue.first['url'] ?? '').toString();
      if (firstUrl.isNotEmpty && firstUrl != _lastPreloadedUrl && !firstUrl.startsWith('/_nox_off/')) {
        _lastPreloadedUrl = firstUrl;
        unawaited(wwwServer.warmStream(firstUrl));
      }
    } else {
      _nextQueuedTrack = null;
    }
    unawaited(_syncTailToNativePlaylist());
  }

  /// Динамически обновляет хвост нативного AVQueuePlayer / ExoPlayer плейлиста без прерывания текущего трека!
  Future<void> _syncTailToNativePlaylist() async {
    final pl = _playlist;
    if (pl == null || _settingSource) return;
    final mySeq = ++_queueUpdateSeq;
    try {
      final curIdx = _player.currentIndex ?? _lastPlaylistIndex;
      if (curIdx < 0 || curIdx >= pl.length) return;
      if (pl.length > curIdx + 1) {
        await pl.removeRange(curIdx + 1, pl.length);
        if (_playlistMeta.length > curIdx + 1) {
          _playlistMeta.removeRange(curIdx + 1, _playlistMeta.length);
        }
      }
      if (mySeq != _queueUpdateSeq || _playlist != pl || _settingSource) return;
      final toAdd = <AudioSource>[];
      final metaAdd = <Map<String, dynamic>>[];
      for (final item in _nativeQueue.take(15)) {
        final u = (item['url'] ?? '').toString();
        if (u.isEmpty) continue;
        final src = _buildSourceForUrl(u);
        if (src == null) continue;
        toAdd.add(src);
        metaAdd.add({
          'url': u,
          'title': (item['title'] ?? 'Nox').toString(),
          'artist': (item['artist'] ?? '').toString(),
          'artwork': (item['artwork'] ?? '').toString(),
          'duration': (item['duration'] is num) ? (item['duration'] as num).toDouble() : 0.0,
          'trackKey': (item['trackKey'] ?? '').toString(),
        });
      }
      if (toAdd.isNotEmpty && mySeq == _queueUpdateSeq && _playlist == pl && !_settingSource) {
        _playlistMeta.addAll(metaAdd);
        await pl.addAll(toAdd);
      }
    } catch (_) {}
  }

  Future<void> _playNextFromNativeQueue() async {
    Map<String, dynamic>? next;
    if (_nativeQueue.isNotEmpty) {
      next = _nativeQueue.removeAt(0);
      _nextQueuedTrack = _nativeQueue.isNotEmpty ? _nativeQueue.first : null;
    } else if (_nextQueuedTrack != null) {
      next = _nextQueuedTrack;
      _nextQueuedTrack = null;
    }
    if (next == null) return;
    final u = (next['url'] ?? '').toString();
    if (u.isEmpty) return;
    final ok = await avLoad(
      url: u,
      title: (next['title'] ?? 'Nox').toString(),
      artist: (next['artist'] ?? '').toString(),
      artwork: (next['artwork'] ?? '').toString(),
      duration: (next['duration'] is num) ? (next['duration'] as num).toDouble() : 0.0,
      trackKey: (next['trackKey'] ?? '').toString(),
      autoplay: true,
    );
    if (!ok) {
      _bgFailStreak++;
      if (_bgFailStreak < 3 && (_nativeQueue.isNotEmpty || _nextQueuedTrack != null)) {
        unawaited(_playNextFromNativeQueue());
      }
      return;
    }
    _bgFailStreak = 0;
    sendSync();
    if (_nativeQueue.isNotEmpty) {
      final upcoming = (_nativeQueue.first['url'] ?? '').toString();
      if (upcoming.isNotEmpty && !upcoming.startsWith('/_nox_off/')) {
        unawaited(wwwServer.warmStream(upcoming));
      }
    }
  }

  Future<void> _playPrevFromNativeHistory() async {
    if (_nativeHistory.isEmpty) {
      await seek(Duration.zero);
      return;
    }
    final prev = _nativeHistory.removeLast();
    if (_currentUrl.isNotEmpty) {
      _nativeQueue.insert(0, {
        'url': _currentUrl,
        'title': _title,
        'artist': _artist,
        'artwork': _currentArtwork,
        'duration': _currentDuration,
        'trackKey': _currentTrackKey,
      });
    }
    await avLoad(
      url: (prev['url'] ?? '').toString(),
      title: (prev['title'] ?? 'Nox').toString(),
      artist: (prev['artist'] ?? '').toString(),
      artwork: (prev['artwork'] ?? '').toString(),
      duration: (prev['duration'] is num) ? (prev['duration'] as num).toDouble() : 0.0,
      trackKey: (prev['trackKey'] ?? '').toString(),
      autoplay: true,
      recordHistory: false,
    );
    sendSync();
  }

  void avPreload(
    String url, {
    String title = '',
    String artist = '',
    String artwork = '',
    double duration = 0,
    String trackKey = '',
  }) {
    if (url.isEmpty) return;
    _nextQueuedTrack = {
      'url': url,
      'title': title.isNotEmpty ? title : 'Nox',
      'artist': artist,
      'artwork': artwork,
      'duration': duration,
      'trackKey': trackKey,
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
    int reqId = 0,
    String trackKey = '',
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
      reqId: reqId,
      trackKey: trackKey,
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

  Future<bool> avLoad({
    required String url,
    required String title,
    required String artist,
    String artwork = '',
    double duration = 0,
    double maxDuration = 0,
    double rate = 1.0,
    bool autoplay = true,
    double? initialVolume,
    int reqId = 0,
    String trackKey = '',
    bool recordHistory = true,
  }) async {
    _bgAutoNextTimer?.cancel();
    _bgSkipTimer?.cancel();
    _skipAcked = true;
    final seq = ++_loadSeq;
    if (recordHistory && _currentUrl.isNotEmpty && _currentUrl != url) {
      _nativeHistory.add({
        'url': _currentUrl,
        'title': _title,
        'artist': _artist,
        'artwork': _currentArtwork,
        'duration': _currentDuration,
        'trackKey': _currentTrackKey,
      });
      if (_nativeHistory.length > 30) _nativeHistory.removeAt(0);
    }
    _endedFiredForSeq = false;
    if (reqId > 0) _activeReqId = reqId;
    _currentTrackKey = trackKey;
    _title = title.isNotEmpty ? title : 'Nox';
    _artist = artist;
    _currentUrl = url;
    _currentArtwork = artwork;
    _currentDuration = duration;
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

    // ВАЖНО: используем ConcatenatingAudioSource (нативный AVQueuePlayer на iOS / ExoPlayer playlist на Android),
    // чтобы iOS сам бесшовно переключал 1 -> 2 -> 3 треки при выключенном экране без разрыва аудиосессии!
    String lastErrReason = '';
    int lastErrStatus = 0;
    String lastErrDetail = '';
    Future<bool> tryUrl(String target) async {
      if (target.isEmpty) {
        lastErrReason = 'empty_url';
        return false;
      }
      _settingSource = true;
      try {
        if (_player.processingState == ProcessingState.completed) {
          try {
            await _player.pause();
          } catch (_) {}
        }
        final firstSrc = AudioSource.uri(Uri.parse(target));
        final tailSources = <AudioSource>[];
        final tailMetas = <Map<String, dynamic>>[];
        final metas = <Map<String, dynamic>>[
          {
            'url': url,
            'title': _title,
            'artist': _artist,
            'artwork': _currentArtwork,
            'duration': _currentDuration,
            'trackKey': _currentTrackKey,
          },
        ];
        for (final item in _nativeQueue.take(15)) {
          final u = (item['url'] ?? '').toString();
          if (u.isEmpty || u == url) continue;
          final s = _buildSourceForUrl(u);
          if (s == null) continue;
          tailSources.add(s);
          tailMetas.add({
            'url': u,
            'title': (item['title'] ?? 'Nox').toString(),
            'artist': (item['artist'] ?? '').toString(),
            'artwork': (item['artwork'] ?? '').toString(),
            'duration': (item['duration'] is num) ? (item['duration'] as num).toDouble() : 0.0,
            'trackKey': (item['trackKey'] ?? '').toString(),
          });
        }
        // Мгновенный старт: сначала грузим в ExoPlayer/AVPlayer только 1-й трек, а хвост очереди доклеиваем ПОСЛЕ play()!
        final pl = ConcatenatingAudioSource(useLazyPreparation: true, children: <AudioSource>[firstSrc]);
        _playlist = pl;
        _playlistMeta
          ..clear()
          ..addAll(metas);
        _lastPlaylistIndex = 0;

        await _player.setAudioSource(pl, initialIndex: 0).timeout(const Duration(seconds: 16));
        if (seq != _loadSeq) return true;
        final wantLoop = _playMode == 'one' ? LoopMode.one : LoopMode.off;
        final wantVol = (initialVolume ?? _targetVolume).clamp(0.0, 1.0);
        final targetRate = rate.clamp(0.5, 2.0);
        final prepFuts = <Future<void>>[];
        if (_player.loopMode != wantLoop) prepFuts.add(_player.setLoopMode(wantLoop));
        if ((_player.volume - wantVol).abs() > 0.01) prepFuts.add(_player.setVolume(wantVol));
        if ((_player.speed - targetRate).abs() > 0.01) prepFuts.add(_player.setSpeed(targetRate));
        if (prepFuts.isNotEmpty) {
          await Future.wait(prepFuts);
        }
        if (autoplay) {
          try {
            await _audioSession?.setActive(true);
          } catch (_) {}
          unawaited(_player.play().catchError((_) {}));
          // Страховка на iOS: если AVPlayer после смены источника остался в rate==0, мягко подталкиваем play()
          Future<void>.delayed(const Duration(milliseconds: 350), () {
            if (seq == _loadSeq && !_player.playing && _player.processingState != ProcessingState.idle) {
              unawaited(_player.play().catchError((_) {}));
            }
          });
        }
        if (tailSources.isNotEmpty) {
          unawaited(Future<void>.delayed(const Duration(milliseconds: 120), () async {
            if (seq != _loadSeq || !identical(_playlist, pl)) return;
            try {
              await pl.addAll(tailSources);
              if (seq == _loadSeq && identical(_playlist, pl)) {
                _playlistMeta.addAll(tailMetas);
              }
            } catch (_) {}
          }));
        }
        return true;
      } on TimeoutException {
        lastErrReason = 'timeout';
        lastErrDetail = 'setAudioSource_16s_timeout';
        return false;
      } on PlayerException catch (e) {
        final msg = (e.message ?? '').toLowerCase();
        lastErrDetail = '${e.code}:${e.message ?? ''}'.substring(0, ('${e.code}:${e.message ?? ''}').length.clamp(0, 140));
        final httpM = RegExp(r'\b(401|403|404|410|416|500|502|503|504)\b').firstMatch(msg);
        if (httpM != null) {
          lastErrStatus = int.tryParse(httpM.group(1)!) ?? 0;
        }
        if (msg.contains('timeout') || msg.contains('timed out')) {
          lastErrReason = 'timeout';
        } else if (msg.contains('codec') || msg.contains('format') || msg.contains('unrecognized')) {
          lastErrReason = 'unsupported_format';
        } else if (msg.contains('decode')) {
          lastErrReason = 'decode_error';
        } else if (lastErrStatus == 502 || lastErrStatus == 503 || lastErrStatus == 504) {
          lastErrReason = 'server_down';
        } else if (lastErrStatus == 404 || lastErrStatus == 410) {
          lastErrReason = 'not_found';
        } else if (lastErrStatus == 401 || lastErrStatus == 403) {
          lastErrReason = 'forbidden';
        } else {
          lastErrReason = 'network';
        }
        return false;
      } catch (e) {
        final s = e.toString().toLowerCase();
        lastErrReason = s.contains('timeout') ? 'timeout' : 'network';
        lastErrDetail = e.toString().substring(0, e.toString().length.clamp(0, 140));
        return false;
      } finally {
        _settingSource = false;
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
    if (ok && seq == _loadSeq) {
      _bgFailStreak = 0;
    } else if (!ok && seq == _loadSeq) {
      _emit({
        'event': 'error',
        'reason': lastErrReason.isNotEmpty ? lastErrReason : 'network',
        'httpStatus': lastErrStatus,
        'detail': lastErrDetail,
      });
    }
    return ok;
  }

  void setMaxDuration(double maxDur) {
    _maxDuration = maxDur;
  }

  void sendSync() {
    _emit({
      'event': 'sync',
      't': _player.position.inMilliseconds / 1000.0,
      'd': (_player.duration?.inMilliseconds ?? 0) / 1000.0,
      'playing': _player.playing,
      'title': _title,
      'artist': _artist,
      'url': _currentUrl,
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
    try {
      await _audioSession?.setActive(true);
    } catch (_) {}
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
    _endedFiredForSeq = false;
    try {
      await _player.seek(position);
    } catch (_) {}
  }

  @override
  Future<void> skipToNext() async {
    if (isInBackground) {
      if (_player.hasNext) {
        try {
          await _player.seekToNext();
          await play();
          return;
        } catch (_) {}
      }
      unawaited(_playNextFromNativeQueue());
      return;
    }
    final seqBefore = _loadSeq;
    _skipAcked = false;
    onJsCommand?.call('if(typeof step==="function")step(1,true);');
    _bgSkipTimer?.cancel();
    _bgSkipTimer = Timer(const Duration(milliseconds: 700), () {
      if (!_skipAcked && _loadSeq == seqBefore) {
        if (_player.hasNext) {
          unawaited(() async {
            await _player.seekToNext();
            await play();
          }());
        } else {
          unawaited(_playNextFromNativeQueue());
        }
      }
    });
  }

  @override
  Future<void> skipToPrevious() async {
    if (isInBackground) {
      if (_player.hasPrevious) {
        try {
          await _player.seekToPrevious();
          await play();
          return;
        } catch (_) {}
      }
      unawaited(_playPrevFromNativeHistory());
      return;
    }
    final seqBefore = _loadSeq;
    _skipAcked = false;
    onJsCommand?.call('if(typeof step==="function")step(-1);');
    _bgSkipTimer?.cancel();
    _bgSkipTimer = Timer(const Duration(milliseconds: 700), () {
      if (!_skipAcked && _loadSeq == seqBefore) {
        if (_player.hasPrevious) {
          unawaited(() async {
            await _player.seekToPrevious();
            await play();
          }());
        } else {
          unawaited(_playPrevFromNativeHistory());
        }
      }
    });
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
    _bgSkipTimer?.cancel();
    for (final s in _subs) {
      await s.cancel();
    }
    _subs.clear();
    await _player.dispose();
  }
}
