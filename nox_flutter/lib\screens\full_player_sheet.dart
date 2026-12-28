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
          backgroundColor: const Color(0xFF16161C),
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
        height: MediaQuery.of(context).size.height,
        child: LyricsSheet(track: track, audio: audio, api: api, lyrics: lyrics),
      ),
    );
  }

  void _openQueue(BuildContext context) {
    final q = audio.currentQueue;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF09090C),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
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
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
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
      backgroundColor: const Color(0xFF09090C),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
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
                    style: const TextStyle(color: Colors.white70, fontWeight: FontWeight.w600),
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
                    style: const TextStyle(color: Colors.white70, fontWeight: FontWeight.w600),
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
      backgroundColor: const Color(0xFF09090C),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text(
                'Таймер сна',
                style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w700),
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
    final acc = audio.accentColor.value;
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF09090C),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Wrap(
            spacing: 10,
            runSpacing: 10,
            alignment: WrapAlignment.center,
            children: [0.75, 0.9, 1.0, 1.15, 1.25, 1.5].map((sp) {
              final sel = (audio.playbackSpeed.value - sp).abs() < 0.02;
              return GestureDetector(
                onTap: () {
                  HapticFeedback.selectionClick();
                  audio.setPlaybackSpeed(sp);
                  Navigator.pop(ctx);
                  _toast(context, 'Скорость: ${sp}×');
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
                  decoration: BoxDecoration(
                    color: sel ? acc.withValues(alpha: 0.24) : Colors.white.withValues(alpha: 0.05),
                    borderRadius: BorderRadius.circular(99),
                    border: Border.all(
                      color: sel ? acc.withValues(alpha: 0.54) : Colors.white.withValues(alpha: 0.10),
                    ),
                  ),
                  child: Text(
                    '${sp}×',
                    style: TextStyle(
                      color: sel ? Colors.white : Colors.white70,
                      fontWeight: sel ? FontWeight.w700 : FontWeight.w500,
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
        ),
      ),
    );
  }

  void _openAddToPlaylist(BuildContext context, Track track) {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF09090C),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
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
                    style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w700),
                  ),
                ),
                if (pls.isEmpty)
                  const Padding(
                    padding: EdgeInsets.only(bottom: 18),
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
          color: const Color(0xFF000000),
          gradient: storage.oledMode
              ? null
              : RadialGradient(
                  center: const Alignment(0, -0.42),
                  radius: 0.95,
                  colors: [
                    accent.withValues(alpha: 0.34),
                    const Color(0xF006080C),
                    const Color(0xFF000000),
                  ],
                  stops: const [0.0, 0.64, 1.0],
                ),
        ),
        child: SafeArea(
          child: ValueListenableBuilder<Track?>(
            valueListenable: audio.currentTrack,
            builder: (context, track, _) {
              if (track == null) return const SizedBox.shrink();
              final covSize = (MediaQuery.of(context).size.width * 0.82).clamp(240.0, 356.0);
              return Padding(
                padding: const EdgeInsets.fromLTRB(24, 8, 24, 20),
                child: Column(
                  children: [
                    // Шапка: стеклянная капсула ⌄ | Nox + badge | стеклянная капсула •••
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        GestureDetector(
                          onTap: () {
                            HapticFeedback.selectionClick();
                            Navigator.pop(context);
                          },
                          child: Container(
                            width: 40,
                            height: 40,
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.06),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
                            ),
                            alignment: Alignment.center,
                            child: Icon(
                              Icons.keyboard_arrow_down_rounded,
                              color: Colors.white.withValues(alpha: 0.84),
                              size: 26,
                            ),
                          ),
                        ),
                        Column(
                          children: [
                            Text(
                              'Nox',
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.72),
                                fontSize: 13.5,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                            Text(
                              offline.isDownloaded(track) ? 'Оффлайн' : track.src.toUpperCase(),
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.54),
                                fontSize: 11,
                              ),
                            ),
                          ],
                        ),
                        GestureDetector(
                          onTap: () {
                            HapticFeedback.selectionClick();
                            _openMoreSheet(context, track);
                          },
                          child: Container(
                            width: 40,
                            height: 40,
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.06),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
                            ),
                            alignment: Alignment.center,
                            child: Icon(
                              Icons.more_horiz_rounded,
                              color: Colors.white.withValues(alpha: 0.84),
                              size: 22,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const Spacer(),

                    // Свайпаемая обложка с пружинным масштабом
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
                          scale: playing ? 1.0 : 0.92,
                          duration: const Duration(milliseconds: 380),
                          curve: Curves.easeOutCubic,
                          child: child,
                        ),
                        child: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 240),
                          child: Container(
                            key: ValueKey(track.stableKey),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(22),
                              border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
                              boxShadow: [
                                BoxShadow(
                                  color: accent.withValues(alpha: 0.42),
                                  blurRadius: 48,
                                  offset: const Offset(0, 18),
                                ),
                                const BoxShadow(
                                  color: Color(0xD9000000),
                                  blurRadius: 64,
                                  offset: Offset(0, 28),
                                ),
                              ],
                            ),
                            child: NoxCover(
                              rawUrl: track.cover,
                              fallbackLetter: track.title,
                              size: covSize,
                              radius: 22,
                              api: api,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const Spacer(),

                    // Строка названия трека + Скачать + Сердце (как .pl-meta-row в index.html)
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
                                  fontWeight: FontWeight.w600,
                                  letterSpacing: -0.45,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                track.artist,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: Colors.white.withValues(alpha: 0.54),
                                  fontSize: 15,
                                ),
                              ),
                            ],
                          ),
                        ),
                        AnimatedBuilder(
                          animation: offline,
                          builder: (_, __) {
                            final isDl = offline.isDownloaded(track);
                            final prog = offline.progressOf(track);
                            return IconButton(
                              onPressed: () async {
                                HapticFeedback.lightImpact();
                                final msg = await offline.downloadTrack(track);
                                if (context.mounted) _toast(context, msg);
                              },
                              constraints: const BoxConstraints.tightFor(width: 44, height: 44),
                              icon: prog != null
                                  ? SizedBox(
                                      width: 20,
                                      height: 20,
                                      child: CircularProgressIndicator(
                                        value: prog,
                                        strokeWidth: 2,
                                        color: Colors.white,
                                      ),
                                    )
                                  : Icon(
                                      isDl ? Icons.download_done_rounded : Icons.download_rounded,
                                      color: isDl ? Colors.white : Colors.white.withValues(alpha: 0.48),
                                      size: 22,
                                    ),
                            );
                          },
                        ),
                        AnimatedBuilder(
                          animation: storage,
                          builder: (_, __) {
                            final liked = storage.isLiked(track);
                            return IconButton(
                              onPressed: () {
                                HapticFeedback.lightImpact();
                                storage.toggleLike(track);
                              },
                              constraints: const BoxConstraints.tightFor(width: 44, height: 44),
                              icon: Icon(
                                liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                                color: liked
                                    ? const Color(0xFFFF5C87)
                                    : Colors.white.withValues(alpha: 0.72),
                                size: 23,
                              ),
                            );
                          },
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),

                    // Тонкий градиентный прогресс-бар (#pbar)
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
                                  trackHeight: 2.5,
                                  thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5.5),
                                  overlayShape: const RoundSliderOverlayShape(overlayRadius: 15),
                                  activeTrackColor: Colors.white,
                                  inactiveTrackColor: Colors.white.withValues(alpha: 0.16),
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
                                    style: TextStyle(
                                      color: Colors.white.withValues(alpha: 0.44),
                                      fontSize: 11.5,
                                      fontFeatures: const [FontFeature.tabularFigures()],
                                    ),
                                  ),
                                  Text(
                                    _fmt(dur),
                                    style: TextStyle(
                                      color: Colors.white.withValues(alpha: 0.44),
                                      fontSize: 11.5,
                                      fontFeatures: const [FontFeature.tabularFigures()],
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

                    // Кнопки управления (.ctl): Повтор — ⏮ — чистая белая ▶/⏸ — ⏭ — + в плейлист
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        ValueListenableBuilder<LoopMode>(
                          valueListenable: audio.loopMode,
                          builder: (_, lm, __) => IconButton(
                            onPressed: () {
                              HapticFeedback.selectionClick();
                              audio.cycleLoopMode();
                            },
                            constraints: const BoxConstraints.tightFor(width: 44, height: 44),
                            icon: Icon(
                              lm == LoopMode.one ? Icons.repeat_one_rounded : Icons.repeat_rounded,
                              color: lm != LoopMode.off
                                  ? Colors.white
                                  : Colors.white.withValues(alpha: 0.32),
                              size: 22,
                            ),
                          ),
                        ),
                        IconButton(
                          onPressed: () {
                            HapticFeedback.lightImpact();
                            audio.skipToPrevious();
                          },
                          constraints: const BoxConstraints.tightFor(width: 48, height: 48),
                          icon: const Icon(Icons.skip_previous_rounded, color: Colors.white, size: 32),
                        ),
                        ValueListenableBuilder<bool>(
                          valueListenable: audio.isBuffering,
                          builder: (_, buf, __) => ValueListenableBuilder<bool>(
                            valueListenable: audio.isPlaying,
                            builder: (_, playing, __) => GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: () {
                                HapticFeedback.lightImpact();
                                audio.togglePlayPause();
                              },
                              child: Container(
                                width: 66,
                                height: 66,
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  shape: BoxShape.circle,
                                  boxShadow: [
                                    BoxShadow(
                                      color: accent.withValues(alpha: 0.34),
                                      blurRadius: 28,
                                      offset: const Offset(0, 10),
                                    ),
                                    const BoxShadow(
                                      color: Color(0x80000000),
                                      blurRadius: 20,
                                      offset: Offset(0, 8),
                                    ),
                                  ],
                                ),
                                alignment: Alignment.center,
                                child: buf
                                    ? const SizedBox(
                                        width: 24,
                                        height: 24,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2.5,
                                          color: Colors.black,
                                        ),
                                      )
                                    : Icon(
                                        playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                                        color: Colors.black,
                                        size: 36,
                                      ),
                              ),
                            ),
                          ),
                        ),
                        IconButton(
                          onPressed: () {
                            HapticFeedback.lightImpact();
                            audio.skipToNext();
                          },
                          constraints: const BoxConstraints.tightFor(width: 48, height: 48),
                          icon: const Icon(Icons.skip_next_rounded, color: Colors.white, size: 32),
                        ),
                        IconButton(
                          onPressed: () {
                            HapticFeedback.selectionClick();
                            _openAddToPlaylist(context, track);
                          },
                          constraints: const BoxConstraints.tightFor(width: 44, height: 44),
                          icon: Icon(
                            Icons.add_rounded,
                            color: Colors.white.withValues(alpha: 0.36),
                            size: 24,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),

                    // Нижний ряд плоских кнопок (.pl-extra-row): Текст | Сон / Скорость | Очередь
                    Row(
                      children: [
                        Expanded(
                          child: _footBtn(
                            icon: Icons.lyrics_outlined,
                            label: 'Текст',
                            onTap: () => _openLyrics(context, track),
                          ),
                        ),
                        Expanded(
                          child: ValueListenableBuilder<String?>(
                            valueListenable: audio.sleepLabel,
                            builder: (_, sl, __) => _footBtn(
                              icon: Icons.bedtime_outlined,
                              label: sl ?? 'Таймер',
                              active: sl != null,
                              onTap: () => _openSleepTimer(context),
                            ),
                          ),
                        ),
                        Expanded(
                          child: _footBtn(
                            icon: Icons.queue_music_rounded,
                            label: 'Очередь',
                            onTap: () => _openQueue(context),
                          ),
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

  Widget _footBtn({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    bool active = false,
  }) {
    final col = active ? Colors.white : Colors.white.withValues(alpha: 0.60);
    return InkWell(
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      borderRadius: BorderRadius.circular(12),
      child: SizedBox(
        height: 44,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, color: col, size: 17),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: col, fontSize: 13, fontWeight: FontWeight.w500),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
