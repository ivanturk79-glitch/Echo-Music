import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';
import '../models/track.dart';
import '../services/audio_handler.dart';
import '../services/lyrics_service.dart';
import '../services/nox_api.dart';
import '../services/offline_service.dart';
import '../services/storage_service.dart';
import '../widgets/track_tile.dart';
import 'lyrics_sheet.dart';

class FullPlayerSheet extends StatelessWidget {
  final NoxAudioHandler audio;
  final NoxApi api;
  final StorageService storage;
  final OfflineService offline;
  final LyricsService lyrics;

  const FullPlayerSheet({
    super.key,
    required this.audio,
    required this.api,
    required this.storage,
    required this.offline,
    required this.lyrics,
  });

  String _fmt(Duration d) {
    final total = d.inSeconds;
    final m = total ~/ 60;
    final s = total % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  void _toast(BuildContext context, String msg) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(msg),
          behavior: SnackBarBehavior.floating,
          backgroundColor: const Color(0xFF1D1D2A),
          duration: const Duration(seconds: 2),
        ),
      );
  }

  void _openLyrics(BuildContext context, Track track) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => SizedBox(
        height: MediaQuery.of(context).size.height * 0.9,
        child: LyricsSheet(track: track, audio: audio, lyrics: lyrics),
      ),
    );
  }

  void _openQueue(BuildContext context) {
    final q = audio.currentQueue;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF101018),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => SizedBox(
        height: MediaQuery.of(context).size.height * 0.72,
        child: Column(
          children: [
            const SizedBox(height: 12),
            Container(
              width: 38,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.white24,
                borderRadius: BorderRadius.circular(99),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 12, 8),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Очередь (${q.length})',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded, color: Colors.white60),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ValueListenableBuilder<Track?>(
                valueListenable: audio.currentTrack,
                builder: (_, cur, __) => ListView.builder(
                  physics: const BouncingScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 24),
                  itemCount: q.length,
                  itemBuilder: (_, i) {
                    final t = q[i];
                    return TrackTile(
                      track: t,
                      api: api,
                      isCurrent: cur?.stableKey == t.stableKey,
                      isLiked: storage.isLiked(t),
                      onTap: () {
                        audio.playIndexInCurrentQueue(i);
                        Navigator.pop(context);
                      },
                      onLike: () => storage.toggleLike(t),
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _openMoreSheet(BuildContext context, Track track) {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF12121B),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 38,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.white24,
                  borderRadius: BorderRadius.circular(99),
                ),
              ),
              const SizedBox(height: 14),
              ListTile(
                leading: const Icon(Icons.playlist_add_rounded, color: Colors.white),
                title: const Text('Добавить в плейлист', style: TextStyle(color: Colors.white)),
                onTap: () {
                  Navigator.pop(ctx);
                  _openAddToPlaylist(context, track);
                },
              ),
              ListTile(
                leading: const Icon(Icons.bedtime_rounded, color: Colors.white),
                title: const Text('Таймер сна', style: TextStyle(color: Colors.white)),
                trailing: ValueListenableBuilder<String?>(
                  valueListenable: audio.sleepLabel,
                  builder: (_, lbl, __) => Text(
                    lbl ?? 'Выкл',
                    style: const TextStyle(color: Color(0xFFF6BE63)),
                  ),
                ),
                onTap: () {
                  Navigator.pop(ctx);
                  _openSleepTimer(context);
                },
              ),
              ListTile(
                leading: const Icon(Icons.speed_rounded, color: Colors.white),
                title: const Text('Скорость воспроизведения', style: TextStyle(color: Colors.white)),
                trailing: ValueListenableBuilder<double>(
                  valueListenable: audio.playbackSpeed,
                  builder: (_, sp, __) => Text(
                    '${sp.toStringAsFixed(2)}×',
                    style: const TextStyle(color: Color(0xFFF6BE63)),
                  ),
                ),
                onTap: () {
                  Navigator.pop(ctx);
                  _openSpeedPicker(context);
                },
              ),
              ListTile(
                leading: const Icon(Icons.swap_horiz_rounded, color: Colors.white),
                title: const Text('Сменить источник (MP3 / YouTube)', style: TextStyle(color: Colors.white)),
                subtitle: Text('Сейчас: ${track.src}', style: const TextStyle(color: Colors.white54)),
                onTap: () async {
                  Navigator.pop(ctx);
                  final next = track.mp3Url.isNotEmpty ? 'yt' : 'mp3';
                  _toast(context, 'Переключаю источник на ${next.toUpperCase()}...');
                  final msg = await audio.switchCurrentSource(next);
                  if (context.mounted) _toast(context, msg);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _openSleepTimer(BuildContext context) {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF12121B),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text(
                'Таймер сна',
                style: TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w700),
              ),
            ),
            for (final mins in [15, 30, 45, 60])
              ListTile(
                title: Text('$mins минут', style: const TextStyle(color: Colors.white)),
                onTap: () {
                  audio.setSleepTimer(duration: Duration(minutes: mins));
                  Navigator.pop(ctx);
                  _toast(context, 'Таймер сна: $mins мин');
                },
              ),
            ListTile(
              title: const Text('В конце трека', style: TextStyle(color: Colors.white)),
              onTap: () {
                audio.setSleepTimer(endOfTrack: true);
                Navigator.pop(ctx);
                _toast(context, 'Пауза в конце текущего трека');
              },
            ),
            ListTile(
              title: const Text('Отключить таймер', style: TextStyle(color: Color(0xFFFF6B6B))),
              onTap: () {
                audio.setSleepTimer();
                Navigator.pop(ctx);
                _toast(context, 'Таймер сна отключён');
              },
            ),
          ],
        ),
      ),
    );
  }

  void _openSpeedPicker(BuildContext context) {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF12121B),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Wrap(
            spacing: 10,
            runSpacing: 10,
            alignment: WrapAlignment.center,
            children: [0.75, 0.9, 1.0, 1.15, 1.25, 1.5]
                .map(
                  (sp) => ChoiceChip(
                    label: Text('${sp}×'),
                    selected: (audio.playbackSpeed.value - sp).abs() < 0.02,
                    onSelected: (_) {
                      audio.setPlaybackSpeed(sp);
                      Navigator.pop(ctx);
                      _toast(context, 'Скорость: ${sp}×');
                    },
                  ),
                )
                .toList(),
          ),
        ),
      ),
    );
  }

  void _openAddToPlaylist(BuildContext context, Track track) {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF12121B),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => SafeArea(
        child: AnimatedBuilder(
          animation: storage,
          builder: (_, __) {
            final pls = storage.playlists;
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text(
                    'Добавить в плейлист',
                    style: TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w700),
                  ),
                ),
                if (pls.isEmpty)
                  const Padding(
                    padding: EdgeInsets.only(bottom: 16),
                    child: Text(
                      'Создай первый плейлист во вкладке «Коллекция»',
                      style: TextStyle(color: Colors.white54),
                    ),
                  )
                else
                  ...pls.map(
                    (pl) => ListTile(
                      leading: const Icon(Icons.queue_music_rounded, color: Colors.white70),
                      title: Text(pl.name, style: const TextStyle(color: Colors.white)),
                      subtitle: Text('${pl.tracks.length} треков', style: const TextStyle(color: Colors.white54)),
                      onTap: () async {
                        final added = await storage.toggleTrackInPlaylist(pl.id, track);
                        if (ctx.mounted) Navigator.pop(ctx);
                        if (context.mounted) {
                          _toast(context, added ? 'Добавлено в «${pl.name}»' : 'Убрано из «${pl.name}»');
                        }
                      },
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Color>(
      valueListenable: audio.accentColor,
      builder: (_, accent, __) => AnimatedContainer(
        duration: const Duration(milliseconds: 520),
        curve: Curves.easeOutCubic,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              accent.withValues(alpha: 0.52),
              const Color(0xFF0A0A10),
              const Color(0xFF06060A),
            ],
            stops: const [0.0, 0.56, 1.0],
          ),
          borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        ),
        child: SafeArea(
          child: ValueListenableBuilder<Track?>(
            valueListenable: audio.currentTrack,
            builder: (context, track, _) {
              if (track == null) return const SizedBox.shrink();
              return Padding(
                padding: const EdgeInsets.fromLTRB(24, 10, 24, 20),
                child: Column(
                  children: [
                    Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: Colors.white24,
                        borderRadius: BorderRadius.circular(99),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        IconButton(
                          onPressed: () => Navigator.pop(context),
                          icon: const Icon(Icons.keyboard_arrow_down_rounded, color: Colors.white, size: 30),
                        ),
                        Column(
                          children: [
                            Text(
                              offline.isDownloaded(track) ? 'ОФФЛАЙН' : track.src.toUpperCase(),
                              style: const TextStyle(
                                color: Colors.white60,
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 1.0,
                              ),
                            ),
                            ValueListenableBuilder<String?>(
                              valueListenable: audio.sleepLabel,
                              builder: (_, sl, __) => sl == null
                                  ? const SizedBox.shrink()
                                  : Text(
                                      'Сон: $sl',
                                      style: const TextStyle(color: Color(0xFFF6BE63), fontSize: 11),
                                    ),
                            ),
                          ],
                        ),
                        IconButton(
                          onPressed: () => _openMoreSheet(context, track),
                          icon: const Icon(Icons.more_horiz_rounded, color: Colors.white, size: 26),
                        ),
                      ],
                    ),
                    const Spacer(),
                    GestureDetector(
                      onHorizontalDragEnd: (d) {
                        final v = d.primaryVelocity ?? 0;
                        if (v < -220) {
                          HapticFeedback.lightImpact();
                          audio.skipToNext();
                        }
                        if (v > 220) {
                          HapticFeedback.lightImpact();
                          audio.skipToPrevious();
                        }
                      },
                      child: ValueListenableBuilder<bool>(
                        valueListenable: audio.isPlaying,
                        builder: (_, playing, child) => AnimatedScale(
                          scale: playing ? 1.0 : 0.90,
                          duration: const Duration(milliseconds: 360),
                          curve: Curves.easeOutCubic,
                          child: child,
                        ),
                        child: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 240),
                          child: Container(
                            key: ValueKey(track.stableKey),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(26),
                              boxShadow: [
                                BoxShadow(
                                  color: accent.withValues(alpha: 0.45),
                                  blurRadius: 42,
                                  offset: const Offset(0, 18),
                                ),
                              ],
                            ),
                            child: NoxCover(
                              rawUrl: track.cover,
                              fallbackLetter: track.title,
                              size: MediaQuery.of(context).size.width * 0.75,
                              radius: 26,
                              api: api,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const Spacer(),
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                track.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 22,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                track.artist,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(color: Color(0xFFA0A0B0), fontSize: 15),
                              ),
                            ],
                          ),
                        ),
                        AnimatedBuilder(
                          animation: storage,
                          builder: (_, __) {
                            final liked = storage.isLiked(track);
                            return IconButton(
                              onPressed: () => storage.toggleLike(track),
                              icon: Icon(
                                liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                                color: liked ? const Color(0xFFFF5C87) : Colors.white70,
                                size: 28,
                              ),
                            );
                          },
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    ValueListenableBuilder<Duration>(
                      valueListenable: audio.position,
                      builder: (_, pos, __) => ValueListenableBuilder<Duration>(
                        valueListenable: audio.duration,
                        builder: (_, dur, __) {
                          final maxMs = dur.inMilliseconds > 0 ? dur.inMilliseconds.toDouble() : 1.0;
                          final curMs = pos.inMilliseconds.clamp(0, maxMs.toInt()).toDouble();
                          return Column(
                            children: [
                              SliderTheme(
                                data: SliderTheme.of(context).copyWith(
                                  trackHeight: 3.5,
                                  thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                                  activeTrackColor: Colors.white,
                                  inactiveTrackColor: Colors.white24,
                                  thumbColor: Colors.white,
                                ),
                                child: Slider(
                                  value: curMs,
                                  max: maxMs,
                                  onChanged: (v) => audio.seek(Duration(milliseconds: v.round())),
                                ),
                              ),
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(
                                    _fmt(pos),
                                    style: const TextStyle(
                                      color: Colors.white54,
                                      fontSize: 12,
                                      fontFeatures: [FontFeature.tabularFigures()],
                                    ),
                                  ),
                                  Text(
                                    _fmt(dur),
                                    style: const TextStyle(
                                      color: Colors.white54,
                                      fontSize: 12,
                                      fontFeatures: [FontFeature.tabularFigures()],
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          );
                        },
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        ValueListenableBuilder<bool>(
                          valueListenable: audio.shuffleEnabled,
                          builder: (_, sh, __) => IconButton(
                            onPressed: audio.toggleShuffle,
                            icon: Icon(
                              Icons.shuffle_rounded,
                              color: sh ? const Color(0xFFF6BE63) : Colors.white54,
                            ),
                          ),
                        ),
                        IconButton(
                          onPressed: audio.skipToPrevious,
                          icon: const Icon(Icons.skip_previous_rounded, color: Colors.white, size: 36),
                        ),
                        ValueListenableBuilder<bool>(
                          valueListenable: audio.isBuffering,
                          builder: (_, buf, __) => ValueListenableBuilder<bool>(
                            valueListenable: audio.isPlaying,
                            builder: (_, playing, __) => GestureDetector(
                              onTap: audio.togglePlayPause,
                              child: Container(
                                width: 68,
                                height: 68,
                                decoration: const BoxDecoration(
                                  color: Colors.white,
                                  shape: BoxShape.circle,
                                ),
                                alignment: Alignment.center,
                                child: buf
                                    ? const SizedBox(
                                        width: 26,
                                        height: 26,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2.6,
                                          color: Colors.black,
                                        ),
                                      )
                                    : Icon(
                                        playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                                        color: Colors.black,
                                        size: 38,
                                      ),
                              ),
                            ),
                          ),
                        ),
                        IconButton(
                          onPressed: audio.skipToNext,
                          icon: const Icon(Icons.skip_next_rounded, color: Colors.white, size: 36),
                        ),
                        ValueListenableBuilder<LoopMode>(
                          valueListenable: audio.loopMode,
                          builder: (_, lm, __) => IconButton(
                            onPressed: audio.cycleLoopMode,
                            icon: Icon(
                              lm == LoopMode.one ? Icons.repeat_one_rounded : Icons.repeat_rounded,
                              color: lm != LoopMode.off ? const Color(0xFFF6BE63) : Colors.white54,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: [
                        _actionBtn(
                          icon: Icons.lyrics_rounded,
                          label: 'Текст',
                          onTap: () => _openLyrics(context, track),
                        ),
                        AnimatedBuilder(
                          animation: offline,
                          builder: (_, __) {
                            final isDl = offline.isDownloaded(track);
                            final prog = offline.progressOf(track);
                            return _actionBtn(
                              icon: isDl
                                  ? Icons.download_done_rounded
                                  : (prog != null ? Icons.downloading_rounded : Icons.download_rounded),
                              label: isDl
                                  ? 'Скачан'
                                  : (prog != null ? '${(prog * 100).round()}%' : 'Скачать'),
                              highlight: isDl || prog != null,
                              onTap: () async {
                                final msg = await offline.downloadTrack(track);
                                if (context.mounted) _toast(context, msg);
                              },
                            );
                          },
                        ),
                        _actionBtn(
                          icon: Icons.queue_music_rounded,
                          label: 'Очередь',
                          onTap: () => _openQueue(context),
                        ),
                      ],
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _actionBtn({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    bool highlight = false,
  }) {
    final col = highlight ? const Color(0xFFF6BE63) : Colors.white70;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: col, size: 22),
            const SizedBox(height: 3),
            Text(label, style: TextStyle(color: col, fontSize: 11.5, fontWeight: FontWeight.w600)),
          ],
        ),
      ),
    );
  }
}
