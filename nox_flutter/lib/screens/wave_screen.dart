import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../models/track.dart';
import '../services/audio_handler.dart';
import '../services/nox_api.dart';
import '../services/storage_service.dart';
import '../widgets/track_tile.dart';

class WaveScreen extends StatefulWidget {
  final NoxApi api;
  final NoxAudioHandler audio;
  final StorageService storage;
  final VoidCallback onGoSearch;
  final VoidCallback onGoLibrary;
  final VoidCallback onOpenFullPlayer;

  const WaveScreen({
    super.key,
    required this.api,
    required this.audio,
    required this.storage,
    required this.onGoSearch,
    required this.onGoLibrary,
    required this.onOpenFullPlayer,
  });

  @override
  State<WaveScreen> createState() => _WaveScreenState();
}

class _WaveScreenState extends State<WaveScreen> {
  static const _moods = ['Все', 'Заряд', 'Фокус', 'Ночь', 'Грусть'];
  String _selectedMood = 'Все';
  List<Track> _tracks = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    widget.api.addListener(_onApiChanged);
    if (widget.api.isConnected) {
      _loadWave();
    }
  }

  @override
  void dispose() {
    widget.api.removeListener(_onApiChanged);
    super.dispose();
  }

  void _onApiChanged() {
    if (widget.api.isConnected && _tracks.isEmpty) {
      _loadWave();
    }
  }

  String _greeting() {
    final h = DateTime.now().hour;
    if (h >= 5 && h < 12) return 'Доброе утро';
    if (h >= 12 && h < 18) return 'Добрый день';
    if (h >= 18 && h < 23) return 'Добрый вечер';
    return 'Доброй ночи';
  }

  String _fmt(Duration d) {
    final total = d.inSeconds;
    final m = total ~/ 60;
    final s = total % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  Future<void> _loadWave({bool autoplay = false}) async {
    setState(() => _loading = true);
    final list = await widget.api.loadWaveTracks(mood: _selectedMood);
    if (!mounted) return;
    setState(() {
      _tracks = list;
      _loading = false;
    });
    if (list.isNotEmpty) {
      if (autoplay) {
        await widget.audio.playQueue(list, 0);
      } else {
        widget.api.preresolve(list.first);
      }
    }
  }

  Track? _nextUpTrack(Track? cur) {
    final q = widget.audio.currentQueue;
    if (q.length > 1 && widget.audio.currentIndex >= 0) {
      return q[(widget.audio.currentIndex + 1) % q.length];
    }
    if (_tracks.length > 1) return _tracks[1];
    return null;
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      bottom: false,
      child: RefreshIndicator(
        onRefresh: () => _loadWave(),
        color: Colors.white,
        backgroundColor: const Color(0xFF14141D),
        child: CustomScrollView(
          physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
          slivers: [
            // Шапка как в нашем index.html: Приветствие + Поиск + Аватар Nox
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 16, 6),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _greeting(),
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 24,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.5,
                            ),
                          ),
                          const SizedBox(height: 2),
                          AnimatedBuilder(
                            animation: widget.api,
                            builder: (_, __) => Text(
                              widget.api.isConnected
                                  ? 'Персональный поток · ${widget.api.isLocal ? '127.0.0.1' : 'CloudPub'}'
                                  : 'Персональный поток Nox',
                              style: const TextStyle(color: Color(0xFF8C8C9E), fontSize: 12.5),
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: () {
                        HapticFeedback.selectionClick();
                        widget.onGoSearch();
                      },
                      constraints: const BoxConstraints.tightFor(width: 44, height: 44),
                      icon: const Icon(Icons.search_rounded, color: Colors.white, size: 23),
                    ),
                    const SizedBox(width: 4),
                    GestureDetector(
                      onTap: () {
                        HapticFeedback.selectionClick();
                        widget.onGoLibrary();
                      },
                      child: Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: Colors.white.withValues(alpha: 0.10),
                          border: Border.all(color: Colors.white.withValues(alpha: 0.16)),
                        ),
                        alignment: Alignment.center,
                        child: const Text(
                          'Nox',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // Центральный фирменный Hero-плеер «Моей волны»
            SliverToBoxAdapter(
              child: ValueListenableBuilder<Track?>(
                valueListenable: widget.audio.currentTrack,
                builder: (_, cur, __) {
                  final shown = cur ?? (_tracks.isNotEmpty ? _tracks.first : null);
                  final nextTr = _nextUpTrack(cur);
                  return ValueListenableBuilder<Color>(
                    valueListenable: widget.audio.accentColor,
                    builder: (_, accent, __) => Padding(
                      padding: const EdgeInsets.fromLTRB(20, 14, 20, 10),
                      child: Column(
                        children: [
                          // Большая свайпаемая обложка 240x240 по центру
                          GestureDetector(
                            onTap: cur != null ? widget.onOpenFullPlayer : () => _startOrPlay(0),
                            onHorizontalDragEnd: (d) {
                              final v = d.primaryVelocity ?? 0;
                              if (v < -200) {
                                HapticFeedback.lightImpact();
                                if (cur != null) {
                                  widget.audio.skipToNext();
                                } else {
                                  _startOrPlay(1);
                                }
                              } else if (v > 200) {
                                HapticFeedback.lightImpact();
                                if (cur != null) widget.audio.skipToPrevious();
                              }
                            },
                            child: ValueListenableBuilder<bool>(
                              valueListenable: widget.audio.isPlaying,
                              builder: (_, playing, child) => AnimatedScale(
                                scale: playing ? 1.0 : 0.92,
                                duration: const Duration(milliseconds: 360),
                                curve: Curves.easeOutCubic,
                                child: child,
                              ),
                              child: AnimatedSwitcher(
                                duration: const Duration(milliseconds: 240),
                                child: Container(
                                  key: ValueKey(shown?.stableKey ?? 'empty'),
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(28),
                                    boxShadow: [
                                      BoxShadow(
                                        color: accent.withValues(alpha: 0.44),
                                        blurRadius: 48,
                                        offset: const Offset(0, 20),
                                      ),
                                    ],
                                  ),
                                  child: NoxCover(
                                    rawUrl: shown?.cover ?? '',
                                    fallbackLetter: shown?.title ?? 'N',
                                    size: 240,
                                    radius: 28,
                                    api: widget.api,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 22),

                          // Название и артист по центру
                          Text(
                            shown?.title ?? (_loading ? 'Подбираем волну...' : 'Моя волна'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 21,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.3,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            shown?.artist ?? 'Нажми Play для старта',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: const TextStyle(color: Color(0xFF9C9CAA), fontSize: 14.5),
                          ),
                          const SizedBox(height: 14),

                          // Тонкий прогресс-бар
                          ValueListenableBuilder<Duration>(
                            valueListenable: widget.audio.position,
                            builder: (_, pos, __) => ValueListenableBuilder<Duration>(
                              valueListenable: widget.audio.duration,
                              builder: (_, dur, __) {
                                final maxMs = dur.inMilliseconds > 0 ? dur.inMilliseconds.toDouble() : 1.0;
                                final curMs = pos.inMilliseconds.clamp(0, maxMs.toInt()).toDouble();
                                return Column(
                                  children: [
                                    SliderTheme(
                                      data: SliderTheme.of(context).copyWith(
                                        trackHeight: 3,
                                        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5),
                                        overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
                                        activeTrackColor: Colors.white,
                                        inactiveTrackColor: Colors.white24,
                                        thumbColor: Colors.white,
                                      ),
                                      child: Slider(
                                        value: cur != null ? curMs : 0,
                                        max: maxMs,
                                        onChanged: cur != null
                                            ? (v) => widget.audio.seek(Duration(milliseconds: v.round()))
                                            : null,
                                      ),
                                    ),
                                    Padding(
                                      padding: const EdgeInsets.symmetric(horizontal: 6),
                                      child: Row(
                                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                        children: [
                                          Text(
                                            _fmt(cur != null ? pos : Duration.zero),
                                            style: const TextStyle(
                                              color: Colors.white54,
                                              fontSize: 11.5,
                                              fontFeatures: [FontFeature.tabularFigures()],
                                            ),
                                          ),
                                          Text(
                                            _fmt(cur != null ? dur : Duration(seconds: shown?.duration ?? 0)),
                                            style: const TextStyle(
                                              color: Colors.white54,
                                              fontSize: 11.5,
                                              fontFeatures: [FontFeature.tabularFigures()],
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                );
                              },
                            ),
                          ),
                          const SizedBox(height: 10),

                          // 3 фирменные кнопки: ♡ — большая белая ▶ — ⏭
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              AnimatedBuilder(
                                animation: widget.storage,
                                builder: (_, __) {
                                  final liked = shown != null && widget.storage.isLiked(shown);
                                  return IconButton(
                                    onPressed: shown == null
                                        ? null
                                        : () {
                                            HapticFeedback.lightImpact();
                                            widget.storage.toggleLike(shown);
                                          },
                                    constraints: const BoxConstraints.tightFor(width: 50, height: 50),
                                    icon: Icon(
                                      liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                                      color: liked ? const Color(0xFFFF5C87) : Colors.white70,
                                      size: 26,
                                    ),
                                  );
                                },
                              ),
                              const SizedBox(width: 24),
                              ValueListenableBuilder<bool>(
                                valueListenable: widget.audio.isBuffering,
                                builder: (_, buf, __) => ValueListenableBuilder<bool>(
                                  valueListenable: widget.audio.isPlaying,
                                  builder: (_, playing, __) => GestureDetector(
                                    onTap: () {
                                      HapticFeedback.lightImpact();
                                      if (cur != null) {
                                        widget.audio.togglePlayPause();
                                      } else {
                                        _startOrPlay(0);
                                      }
                                    },
                                    child: Container(
                                      width: 66,
                                      height: 66,
                                      decoration: const BoxDecoration(
                                        color: Colors.white,
                                        shape: BoxShape.circle,
                                        boxShadow: [
                                          BoxShadow(
                                            color: Color(0x55FFFFFF),
                                            blurRadius: 20,
                                            offset: Offset(0, 6),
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
                              const SizedBox(width: 24),
                              IconButton(
                                onPressed: () {
                                  HapticFeedback.lightImpact();
                                  if (cur != null) {
                                    widget.audio.skipToNext();
                                  } else {
                                    _startOrPlay(1);
                                  }
                                },
                                constraints: const BoxConstraints.tightFor(width: 50, height: 50),
                                icon: const Icon(Icons.skip_next_rounded, color: Colors.white, size: 30),
                              ),
                            ],
                          ),
                          if (nextTr != null) ...[
                            const SizedBox(height: 12),
                            Text(
                              'Дальше: ${nextTr.title} — ${nextTr.artist}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: Color(0xFF7C7C8C), fontSize: 12.5),
                            ),
                          ],
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),

            // Чипы настроений
            SliverToBoxAdapter(
              child: SizedBox(
                height: 48,
                child: ListView.separated(
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
                  scrollDirection: Axis.horizontal,
                  itemCount: _moods.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 8),
                  itemBuilder: (_, i) {
                    final m = _moods[i];
                    final sel = m == _selectedMood;
                    return GestureDetector(
                      onTap: () {
                        if (_selectedMood == m) return;
                        HapticFeedback.selectionClick();
                        setState(() => _selectedMood = m);
                        _loadWave(autoplay: widget.audio.isPlaying.value);
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                        decoration: BoxDecoration(
                          color: sel ? Colors.white.withValues(alpha: 0.14) : Colors.white.withValues(alpha: 0.05),
                          borderRadius: BorderRadius.circular(99),
                          border: Border.all(
                            color: sel ? Colors.white.withValues(alpha: 0.55) : Colors.white.withValues(alpha: 0.09),
                          ),
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          m,
                          style: TextStyle(
                            color: sel ? Colors.white : Colors.white60,
                            fontSize: 13,
                            fontWeight: sel ? FontWeight.w700 : FontWeight.w500,
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),

            // «Новые релизы» ниже под скроллом (горизонтальные карточки 144x144 как в нашем index.html!)
            if (!_loading && _tracks.isNotEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(0, 22, 0, 110),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 20),
                        child: Text(
                          'Новые релизы',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.3,
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      SizedBox(
                        height: 196,
                        child: ListView.separated(
                          padding: const EdgeInsets.symmetric(horizontal: 20),
                          scrollDirection: Axis.horizontal,
                          physics: const BouncingScrollPhysics(),
                          itemCount: _tracks.length.clamp(0, 12),
                          separatorBuilder: (_, __) => const SizedBox(width: 12),
                          itemBuilder: (_, i) {
                            final t = _tracks[i];
                            return GestureDetector(
                              onTap: () {
                                HapticFeedback.selectionClick();
                                widget.audio.playQueue(_tracks, i);
                              },
                              child: SizedBox(
                                width: 142,
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    NoxCover(
                                      rawUrl: t.cover,
                                      fallbackLetter: t.title,
                                      size: 142,
                                      radius: 18,
                                      api: widget.api,
                                    ),
                                    const SizedBox(height: 8),
                                    Text(
                                      t.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    Text(
                                      t.artist,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: Color(0xFF8C8C9E),
                                        fontSize: 12,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              )
            else
              const SliverToBoxAdapter(child: SizedBox(height: 120)),
          ],
        ),
      ),
    );
  }

  void _startOrPlay(int idx) {
    if (_tracks.isNotEmpty) {
      widget.audio.playQueue(_tracks, idx.clamp(0, _tracks.length - 1));
    } else {
      _loadWave(autoplay: true);
    }
  }
}
