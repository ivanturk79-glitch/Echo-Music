import 'dart:math' as math;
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
  final VoidCallback onOpenSettings;
  final VoidCallback onOpenFullPlayer;

  const WaveScreen({
    super.key,
    required this.api,
    required this.audio,
    required this.storage,
    required this.onOpenSettings,
    required this.onOpenFullPlayer,
  });

  @override
  State<WaveScreen> createState() => _WaveScreenState();
}

class _WaveScreenState extends State<WaveScreen> with TickerProviderStateMixin {
  static const _moods = ['Все', 'Заряд', 'Фокус', 'Ночь', 'Грусть'];
  String _selectedMood = 'Все';
  List<Track> _tracks = [];
  bool _loading = true;

  late final PageController _pageCtrl;
  late final AnimationController _snowCtrl;
  late final AnimationController _eqCtrl;
  double _pageVal = 0.0;
  bool _programmaticScroll = false;

  @override
  void initState() {
    super.initState();
    _pageCtrl = PageController(viewportFraction: 0.66)
      ..addListener(() {
        if (_pageCtrl.hasClients && _pageCtrl.page != null) {
          setState(() => _pageVal = _pageCtrl.page!);
        }
      });
    _snowCtrl = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 16),
    )..repeat();
    _eqCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 700),
    )..repeat(reverse: true);

    widget.api.addListener(_onApiChanged);
    widget.audio.currentTrack.addListener(_syncCarouselToAudio);
    if (widget.api.isConnected) {
      _loadWave();
    }
  }

  @override
  void dispose() {
    widget.api.removeListener(_onApiChanged);
    widget.audio.currentTrack.removeListener(_syncCarouselToAudio);
    _pageCtrl.dispose();
    _snowCtrl.dispose();
    _eqCtrl.dispose();
    super.dispose();
  }

  void _onApiChanged() {
    if (widget.api.isConnected && _tracks.isEmpty) {
      _loadWave();
    }
  }

  List<Track> _carouselItems() {
    final q = widget.audio.currentQueue;
    if (q.isNotEmpty) return q;
    return _tracks;
  }

  void _syncCarouselToAudio() {
    final items = _carouselItems();
    final cur = widget.audio.currentTrack.value;
    if (cur == null || items.isEmpty || !_pageCtrl.hasClients) return;
    final idx = items.indexWhere((t) => t.stableKey == cur.stableKey);
    if (idx >= 0 && (_pageCtrl.page?.round() ?? -1) != idx) {
      _programmaticScroll = true;
      _pageCtrl
          .animateToPage(
            idx,
            duration: const Duration(milliseconds: 340),
            curve: Curves.easeOutCubic,
          )
          .whenComplete(() => _programmaticScroll = false);
    }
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

  void _startOrPlay(int idx) {
    final items = _carouselItems();
    if (items.isNotEmpty) {
      final safeIdx = idx.clamp(0, items.length - 1);
      if (widget.audio.currentQueue.isNotEmpty) {
        widget.audio.playIndexInCurrentQueue(safeIdx);
      } else {
        widget.audio.playQueue(items, safeIdx);
      }
    } else {
      _loadWave(autoplay: true);
    }
  }

  Track? _nextUpTrack(List<Track> items, Track? cur) {
    if (items.length <= 1) return null;
    if (cur != null) {
      final idx = items.indexWhere((t) => t.stableKey == cur.stableKey);
      if (idx >= 0) return items[(idx + 1) % items.length];
    }
    return items[1];
  }

  @override
  Widget build(BuildContext context) {
    final screenH = MediaQuery.of(context).size.height;
    final topPad = MediaQuery.of(context).padding.top;
    final botPad = MediaQuery.of(context).padding.bottom;
    final stageMinH = (screenH - topPad - botPad - 134).clamp(440.0, 760.0);

    return Stack(
      children: [
        // Лёгкие падающие частицы (#snowLayer)
        Positioned.fill(
          child: IgnorePointer(
            child: AnimatedBuilder(
              animation: Listenable.merge([_snowCtrl, widget.storage]),
              builder: (_, __) {
                if (widget.storage.oledMode) return const SizedBox.shrink();
                return CustomPaint(
                  painter: _SnowParticlesPainter(_snowCtrl.value),
                );
              },
            ),
          ),
        ),

        SafeArea(
          bottom: false,
          child: RefreshIndicator(
            onRefresh: () => _loadWave(),
            color: Colors.white,
            backgroundColor: const Color(0xFF14141D),
            child: CustomScrollView(
              physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
              slivers: [
                // Шапка Pure Obsidian: слева "Моя волна", справа тихий текст "Nox"
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 14, 20, 4),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.baseline,
                      textBaseline: TextBaseline.alphabetic,
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'Моя волна',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 28,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.7,
                          ),
                        ),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            ValueListenableBuilder<String?>(
                              valueListenable: widget.audio.sleepLabel,
                              builder: (_, sl, __) => sl == null
                                  ? const SizedBox.shrink()
                                  : ValueListenableBuilder<Color>(
                                      valueListenable: widget.audio.accentColor,
                                      builder: (_, acc, __) => GestureDetector(
                                        onTap: widget.onOpenSettings,
                                        child: Container(
                                          margin: const EdgeInsets.only(right: 10),
                                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                          decoration: BoxDecoration(
                                            color: acc.withValues(alpha: 0.20),
                                            borderRadius: BorderRadius.circular(99),
                                            border: Border.all(color: acc.withValues(alpha: 0.38)),
                                          ),
                                          child: Text(
                                            sl,
                                            style: const TextStyle(
                                              color: Colors.white,
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.w500,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                            ),
                            GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: () {
                                HapticFeedback.selectionClick();
                                widget.onOpenSettings();
                              },
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                                child: Text(
                                  'Nox',
                                  style: TextStyle(
                                    color: Colors.white.withValues(alpha: 0.48),
                                    fontSize: 18,
                                    fontWeight: FontWeight.w500,
                                    letterSpacing: -0.3,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),

                // Первый экран: центральная сцена «Моей волны» + чипы + подсказка
                SliverToBoxAdapter(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(minHeight: stageMinH),
                    child: ValueListenableBuilder<Track?>(
                      valueListenable: widget.audio.currentTrack,
                      builder: (_, cur, __) {
                        final items = _carouselItems();
                        final shown = cur ?? (items.isNotEmpty ? items.first : null);
                        final nextTr = _nextUpTrack(items, cur);

                        return ValueListenableBuilder<Color>(
                          valueListenable: widget.audio.accentColor,
                          builder: (_, accent, __) => Column(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              const SizedBox(height: 6),
                              Column(
                                children: [
                                  // Статус ||| Моя волна
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      ValueListenableBuilder<bool>(
                                        valueListenable: widget.audio.isPlaying,
                                        builder: (_, playing, __) => _MiniEqBars(
                                          controller: _eqCtrl,
                                          playing: playing,
                                          color: accent,
                                        ),
                                      ),
                                      const SizedBox(width: 7),
                                      Text(
                                        'Моя волна',
                                        style: TextStyle(
                                          color: Colors.white.withValues(alpha: 0.62),
                                          fontSize: 12,
                                          fontWeight: FontWeight.w500,
                                          letterSpacing: 0.3,
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 16),

                                  // Карусель обложек с видимыми соседними (prev / center / next) + свечение
                                  SizedBox(
                                    height: 252,
                                    child: Stack(
                                      alignment: Alignment.center,
                                      children: [
                                        if (!widget.storage.oledMode)
                                          AnimatedContainer(
                                            duration: const Duration(milliseconds: 550),
                                            width: 310,
                                            height: 252,
                                            decoration: BoxDecoration(
                                              shape: BoxShape.circle,
                                              gradient: RadialGradient(
                                                colors: [
                                                  accent.withValues(alpha: 0.44),
                                                  accent.withValues(alpha: 0.14),
                                                  Colors.transparent,
                                                ],
                                                stops: const [0.0, 0.46, 0.78],
                                              ),
                                            ),
                                          ),
                                        if (items.isEmpty)
                                          NoxCover(
                                            rawUrl: '',
                                            fallbackLetter: 'N',
                                            size: 236,
                                            radius: 20,
                                            api: widget.api,
                                          )
                                        else
                                          PageView.builder(
                                            controller: _pageCtrl,
                                            physics: const BouncingScrollPhysics(),
                                            itemCount: items.length,
                                            onPageChanged: (idx) {
                                              if (_programmaticScroll) return;
                                              HapticFeedback.lightImpact();
                                              _startOrPlay(idx);
                                            },
                                            itemBuilder: (_, i) {
                                              final tr = items[i];
                                              final dist = (i - _pageVal).abs().clamp(0.0, 1.0);
                                              final scale = 1.0 - dist * 0.16;
                                              final opacity = (1.0 - dist * 0.78).clamp(0.22, 1.0);
                                              return Center(
                                                child: GestureDetector(
                                                  onTap: () {
                                                    if (dist < 0.25) {
                                                      if (cur != null) {
                                                        widget.onOpenFullPlayer();
                                                      } else {
                                                        _startOrPlay(i);
                                                      }
                                                    } else {
                                                      _pageCtrl.animateToPage(
                                                        i,
                                                        duration: const Duration(milliseconds: 300),
                                                        curve: Curves.easeOutCubic,
                                                      );
                                                    }
                                                  },
                                                  child: Opacity(
                                                    opacity: opacity,
                                                    child: Transform.scale(
                                                      scale: scale,
                                                      child: Container(
                                                        decoration: BoxDecoration(
                                                          borderRadius: BorderRadius.circular(20),
                                                          border: Border.all(
                                                            color: Colors.white.withValues(alpha: 0.13),
                                                          ),
                                                          boxShadow: dist < 0.35
                                                              ? [
                                                                  BoxShadow(
                                                                    color: accent.withValues(alpha: 0.44),
                                                                    blurRadius: 44,
                                                                    offset: const Offset(0, 18),
                                                                  ),
                                                                  const BoxShadow(
                                                                    color: Color(0xCC000000),
                                                                    blurRadius: 32,
                                                                    offset: Offset(0, 16),
                                                                  ),
                                                                ]
                                                              : const [
                                                                  BoxShadow(
                                                                    color: Color(0xA6000000),
                                                                    blurRadius: 28,
                                                                    offset: Offset(0, 14),
                                                                  ),
                                                                ],
                                                        ),
                                                        child: NoxCover(
                                                          rawUrl: tr.cover,
                                                          fallbackLetter: tr.title,
                                                          size: 236,
                                                          radius: 20,
                                                          api: widget.api,
                                                        ),
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                              );
                                            },
                                          ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(height: 18),

                                  // Название + артист
                                  GestureDetector(
                                    onTap: cur != null ? widget.onOpenFullPlayer : () => _startOrPlay(0),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(horizontal: 28),
                                      child: Column(
                                        children: [
                                          Text(
                                            shown?.title ?? (_loading ? 'Подбираем волну...' : 'Моя волна'),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            textAlign: TextAlign.center,
                                            style: const TextStyle(
                                              color: Colors.white,
                                              fontSize: 21,
                                              fontWeight: FontWeight.w600,
                                              letterSpacing: -0.45,
                                            ),
                                          ),
                                          const SizedBox(height: 4),
                                          Text(
                                            shown?.artist ?? 'Нажми Play для старта',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            textAlign: TextAlign.center,
                                            style: TextStyle(
                                              color: Colors.white.withValues(alpha: 0.56),
                                              fontSize: 14.5,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 14),

                                  // Тонкий градиентный прогресс-бар (#fseek, maxWidth 244)
                                  SizedBox(
                                    width: 244,
                                    child: ValueListenableBuilder<Duration>(
                                      valueListenable: widget.audio.position,
                                      builder: (_, pos, __) => ValueListenableBuilder<Duration>(
                                        valueListenable: widget.audio.duration,
                                        builder: (_, dur, __) {
                                          final maxMs = dur.inMilliseconds > 0 ? dur.inMilliseconds : 1;
                                          final p = cur != null
                                              ? (pos.inMilliseconds / maxMs).clamp(0.0, 1.0)
                                              : 0.0;
                                          return Column(
                                            children: [
                                              GestureDetector(
                                                behavior: HitTestBehavior.opaque,
                                                onTapDown: cur == null
                                                    ? null
                                                    : (d) {
                                                        final ratio = (d.localPosition.dx / 244).clamp(0.0, 1.0);
                                                        widget.audio.seek(Duration(milliseconds: (maxMs * ratio).round()));
                                                      },
                                                onHorizontalDragUpdate: cur == null
                                                    ? null
                                                    : (d) {
                                                        final ratio = (d.localPosition.dx / 244).clamp(0.0, 1.0);
                                                        widget.audio.seek(Duration(milliseconds: (maxMs * ratio).round()));
                                                      },
                                                child: Padding(
                                                  padding: const EdgeInsets.symmetric(vertical: 8),
                                                  child: ClipRRect(
                                                    borderRadius: BorderRadius.circular(99),
                                                    child: SizedBox(
                                                      height: 2.5,
                                                      width: 244,
                                                      child: Stack(
                                                        children: [
                                                          Container(color: Colors.white.withValues(alpha: 0.14)),
                                                          FractionallySizedBox(
                                                            widthFactor: p,
                                                            child: Container(
                                                              decoration: BoxDecoration(
                                                                gradient: LinearGradient(
                                                                  colors: [
                                                                    accent.withValues(alpha: 0.88),
                                                                    Colors.white,
                                                                  ],
                                                                ),
                                                              ),
                                                            ),
                                                          ),
                                                        ],
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                              ),
                                              Row(
                                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                                children: [
                                                  Text(
                                                    _fmt(cur != null ? pos : Duration.zero),
                                                    style: TextStyle(
                                                      color: Colors.white.withValues(alpha: 0.54),
                                                      fontSize: 11,
                                                      fontFeatures: const [FontFeature.tabularFigures()],
                                                    ),
                                                  ),
                                                  Text(
                                                    _fmt(cur != null ? dur : Duration(seconds: shown?.duration ?? 0)),
                                                    style: TextStyle(
                                                      color: Colors.white.withValues(alpha: 0.54),
                                                      fontSize: 11,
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
                                  ),
                                  const SizedBox(height: 14),

                                  // 3 кнопки: ♡ — 60px белая ▶ — ⏭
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
                                            constraints: const BoxConstraints.tightFor(width: 46, height: 46),
                                            icon: Icon(
                                              liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                                              color: liked
                                                  ? const Color(0xFFFF5C87)
                                                  : Colors.white.withValues(alpha: 0.78),
                                              size: 24,
                                            ),
                                          );
                                        },
                                      ),
                                      const SizedBox(width: 28),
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
                                              width: 60,
                                              height: 60,
                                              decoration: BoxDecoration(
                                                color: Colors.white,
                                                shape: BoxShape.circle,
                                                boxShadow: [
                                                  BoxShadow(
                                                    color: accent.withValues(alpha: 0.36),
                                                    blurRadius: 28,
                                                    offset: const Offset(0, 8),
                                                  ),
                                                  const BoxShadow(
                                                    color: Color(0x8C000000),
                                                    blurRadius: 20,
                                                    offset: Offset(0, 8),
                                                  ),
                                                ],
                                              ),
                                              alignment: Alignment.center,
                                              child: buf
                                                  ? const SizedBox(
                                                      width: 22,
                                                      height: 22,
                                                      child: CircularProgressIndicator(
                                                        strokeWidth: 2.3,
                                                        color: Colors.black,
                                                      ),
                                                    )
                                                  : Icon(
                                                      playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                                                      color: Colors.black,
                                                      size: 32,
                                                    ),
                                            ),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 28),
                                      IconButton(
                                        onPressed: () {
                                          HapticFeedback.lightImpact();
                                          if (cur != null) {
                                            widget.audio.skipToNext();
                                          } else {
                                            _startOrPlay(1);
                                          }
                                        },
                                        constraints: const BoxConstraints.tightFor(width: 46, height: 46),
                                        icon: Icon(
                                          Icons.skip_next_rounded,
                                          color: Colors.white.withValues(alpha: 0.78),
                                          size: 28,
                                        ),
                                      ),
                                    ],
                                  ),
                                  if (nextTr != null) ...[
                                    const SizedBox(height: 14),
                                    Padding(
                                      padding: const EdgeInsets.symmetric(horizontal: 28),
                                      child: Text(
                                        'Дальше: ${nextTr.title} — ${nextTr.artist}',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                          color: Colors.white.withValues(alpha: 0.56),
                                          fontSize: 12,
                                        ),
                                      ),
                                    ),
                                  ],
                                ],
                              ),

                              // Нижняя часть первого экрана: чипы настроений (цвета обложки!) + подсказка скролла
                              Padding(
                                padding: const EdgeInsets.only(top: 16, bottom: 6),
                                child: Column(
                                  children: [
                                    ShaderMask(
                                      shaderCallback: (bounds) => const LinearGradient(
                                        begin: Alignment.centerLeft,
                                        end: Alignment.centerRight,
                                        colors: [Colors.white, Colors.white, Colors.transparent],
                                        stops: [0.0, 0.90, 1.0],
                                      ).createShader(bounds),
                                      blendMode: BlendMode.dstIn,
                                      child: SizedBox(
                                        height: 36,
                                        child: ListView.separated(
                                          padding: const EdgeInsets.symmetric(horizontal: 20),
                                          scrollDirection: Axis.horizontal,
                                          itemCount: _moods.length,
                                          separatorBuilder: (_, __) => const SizedBox(width: 6),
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
                                                padding: const EdgeInsets.symmetric(horizontal: 14),
                                                decoration: BoxDecoration(
                                                  color: sel
                                                      ? accent.withValues(alpha: 0.24)
                                                      : Colors.white.withValues(alpha: 0.04),
                                                  borderRadius: BorderRadius.circular(99),
                                                  border: Border.all(
                                                    color: sel
                                                        ? accent.withValues(alpha: 0.54)
                                                        : Colors.white.withValues(alpha: 0.10),
                                                  ),
                                                  boxShadow: sel
                                                      ? [
                                                          BoxShadow(
                                                            color: accent.withValues(alpha: 0.22),
                                                            blurRadius: 14,
                                                            offset: const Offset(0, 4),
                                                          ),
                                                        ]
                                                      : null,
                                                ),
                                                alignment: Alignment.center,
                                                child: Text(
                                                  m,
                                                  style: TextStyle(
                                                    color: sel
                                                        ? Colors.white
                                                        : Colors.white.withValues(alpha: 0.58),
                                                    fontSize: 12.5,
                                                    fontWeight: sel ? FontWeight.w600 : FontWeight.w500,
                                                  ),
                                                ),
                                              ),
                                            );
                                          },
                                        ),
                                      ),
                                    ),
                                    const SizedBox(height: 10),
                                    Text(
                                      'Новые релизы и миксы ↓',
                                      style: TextStyle(
                                        color: Colors.white.withValues(alpha: 0.46),
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
                ),

                // Ниже первого экрана: Новые релизы (144x144, radius 14)
                if (!_loading && _tracks.isNotEmpty)
                  SliverToBoxAdapter(
                    child: Container(
                      margin: const EdgeInsets.only(top: 14),
                      padding: const EdgeInsets.fromLTRB(0, 20, 0, 100),
                      decoration: BoxDecoration(
                        border: Border(
                          top: BorderSide(color: Colors.white.withValues(alpha: 0.07)),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 20),
                            child: Text(
                              'Новые релизы',
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.92),
                                fontSize: 18,
                                fontWeight: FontWeight.w600,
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
                                    width: 144,
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        NoxCover(
                                          rawUrl: t.cover,
                                          fallbackLetter: t.title,
                                          size: 144,
                                          radius: 14,
                                          api: widget.api,
                                        ),
                                        const SizedBox(height: 8),
                                        Text(
                                          t.title,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            color: Colors.white.withValues(alpha: 0.94),
                                            fontSize: 14,
                                            fontWeight: FontWeight.w500,
                                          ),
                                        ),
                                        Text(
                                          t.artist,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            color: Colors.white.withValues(alpha: 0.52),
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
                  const SliverToBoxAdapter(child: SizedBox(height: 100)),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _MiniEqBars extends StatelessWidget {
  final AnimationController controller;
  final bool playing;
  final Color color;

  const _MiniEqBars({
    required this.controller,
    required this.playing,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: controller,
      builder: (_, __) {
        final t = controller.value;
        final h1 = playing ? 4.0 + 7.0 * (0.5 + 0.5 * math.sin(t * math.pi * 2)) : 5.0;
        final h2 = playing ? 4.0 + 7.0 * (0.5 + 0.5 * math.sin(t * math.pi * 2 + 1.8)) : 8.0;
        final h3 = playing ? 4.0 + 7.0 * (0.5 + 0.5 * math.sin(t * math.pi * 2 + 3.4)) : 4.0;
        return SizedBox(
          width: 12,
          height: 11,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              _bar(h1),
              _bar(h2),
              _bar(h3),
            ],
          ),
        );
      },
    );
  }

  Widget _bar(double h) => Container(
        width: 2.5,
        height: h,
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.90),
          borderRadius: BorderRadius.circular(2),
        ),
      );
}

class _SnowParticlesPainter extends CustomPainter {
  final double progress;
  _SnowParticlesPainter(this.progress);

  static const _seeds = [
    (0.08, 0.12, 1.5, 0.28),
    (0.22, 0.45, 2.0, 0.22),
    (0.37, 0.78, 1.4, 0.26),
    (0.51, 0.25, 1.8, 0.20),
    (0.68, 0.62, 1.6, 0.24),
    (0.81, 0.18, 2.1, 0.22),
    (0.92, 0.54, 1.4, 0.25),
    (0.15, 0.85, 1.7, 0.18),
    (0.44, 0.06, 1.5, 0.24),
    (0.74, 0.89, 1.9, 0.20),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..style = PaintingStyle.fill;
    for (int i = 0; i < _seeds.length; i++) {
      final (sx, sy, r, alpha) = _seeds[i];
      final y = ((sy + progress * (0.65 + (i % 3) * 0.18)) % 1.0) * size.height;
      final drift = math.sin((progress * 2 * math.pi) + i) * 10;
      final x = sx * size.width + drift;
      paint.color = Colors.white.withValues(alpha: alpha);
      canvas.drawCircle(Offset(x, y), r, paint);
    }
  }

  @override
  bool shouldRepaint(_SnowParticlesPainter old) => old.progress != progress;
}
