import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../models/track.dart';
import '../services/audio_handler.dart';
import '../services/lyrics_service.dart';
import '../services/nox_api.dart';
import '../widgets/track_tile.dart';

class LyricsSheet extends StatefulWidget {
  final Track track;
  final NoxAudioHandler audio;
  final NoxApi api;
  final LyricsService lyrics;

  const LyricsSheet({
    super.key,
    required this.track,
    required this.audio,
    required this.api,
    required this.lyrics,
  });

  @override
  State<LyricsSheet> createState() => _LyricsSheetState();
}

class _LyricsSheetState extends State<LyricsSheet> {
  final ScrollController _scroll = ScrollController();
  LyricsResult? _result;
  bool _loading = true;
  bool _showTranslation = false;
  bool _translating = false;
  List<String> _translated = const [];
  int _lastActiveIdx = -1;
  String _fontSizeMode = 'm'; // s | m | l
  bool _centerAlign = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final res = await widget.lyrics.fetchLyrics(widget.track);
    if (!mounted) return;
    setState(() {
      _result = res;
      _loading = false;
    });
  }

  Future<void> _toggleTranslate() async {
    HapticFeedback.selectionClick();
    if (_showTranslation) {
      setState(() => _showTranslation = false);
      return;
    }
    final res = _result;
    if (res == null || res.isEmpty) return;
    if (_translated.isNotEmpty) {
      setState(() => _showTranslation = true);
      return;
    }
    setState(() => _translating = true);
    final srcLines = res.hasSynced
        ? res.synced.map((e) => e.text).toList()
        : res.plain.split('\n').where((e) => e.trim().isNotEmpty).toList();
    final tr = await widget.lyrics.translateLines(widget.track.stableKey, srcLines);
    if (!mounted) return;
    setState(() {
      _translating = false;
      _translated = tr;
      _showTranslation = tr.isNotEmpty;
    });
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Color>(
      valueListenable: widget.audio.accentColor,
      builder: (_, accent, __) => Container(
        decoration: BoxDecoration(
          color: const Color(0xFF06060A),
          gradient: RadialGradient(
            center: const Alignment(-0.7, -0.85),
            radius: 1.15,
            colors: [
              accent.withValues(alpha: 0.36),
              const Color(0xFF0A0A10),
              const Color(0xFF06060A),
            ],
            stops: const [0.0, 0.56, 1.0],
          ),
        ),
        child: SafeArea(
          child: Stack(
            children: [
              Column(
                children: [
                  // Карточка трека сверху (.lyr-head)
                  Container(
                    margin: const EdgeInsets.fromLTRB(18, 12, 18, 8),
                    padding: const EdgeInsets.fromLTRB(10, 10, 8, 10),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.06),
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
                    ),
                    child: Row(
                      children: [
                        NoxCover(
                          rawUrl: widget.track.cover,
                          fallbackLetter: widget.track.title,
                          size: 46,
                          radius: 12,
                          api: widget.api,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                widget.track.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              Text(
                                widget.track.artist,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: Colors.white.withValues(alpha: 0.65),
                                  fontSize: 12.5,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (_result != null && !_result!.isEmpty)
                          GestureDetector(
                            onTap: _translating ? null : _toggleTranslate,
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                              decoration: BoxDecoration(
                                color: _showTranslation
                                    ? accent.withValues(alpha: 0.28)
                                    : Colors.white.withValues(alpha: 0.07),
                                borderRadius: BorderRadius.circular(99),
                                border: Border.all(
                                  color: _showTranslation
                                      ? accent.withValues(alpha: 0.58)
                                      : Colors.white.withValues(alpha: 0.12),
                                ),
                              ),
                              child: Text(
                                _translating ? '...' : (_showTranslation ? 'Оригинал' : 'Перевод'),
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ),
                        const SizedBox(width: 4),
                        IconButton(
                          onPressed: () => Navigator.pop(context),
                          constraints: const BoxConstraints.tightFor(width: 38, height: 38),
                          icon: const Icon(Icons.close_rounded, color: Colors.white70, size: 21),
                        ),
                      ],
                    ),
                  ),
                  // Панель Aa (.lyr-aa-bar): размер текста S / M / L + выравнивание
                  if (_result != null && !_result!.isEmpty)
                    Container(
                      margin: const EdgeInsets.fromLTRB(18, 0, 18, 6),
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.06),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: Colors.white.withValues(alpha: 0.09)),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Row(
                            children: [
                              for (final (k, lbl) in [('s', 'Aa S'), ('m', 'Aa M'), ('l', 'Aa L')])
                                GestureDetector(
                                  onTap: () {
                                    HapticFeedback.selectionClick();
                                    setState(() => _fontSizeMode = k);
                                  },
                                  child: Container(
                                    margin: const EdgeInsets.only(right: 6),
                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                                    decoration: BoxDecoration(
                                      color: _fontSizeMode == k
                                          ? accent.withValues(alpha: 0.28)
                                          : Colors.transparent,
                                      borderRadius: BorderRadius.circular(99),
                                      border: Border.all(
                                        color: _fontSizeMode == k
                                            ? accent.withValues(alpha: 0.56)
                                            : Colors.white.withValues(alpha: 0.12),
                                      ),
                                    ),
                                    child: Text(
                                      lbl,
                                      style: TextStyle(
                                        color: _fontSizeMode == k ? Colors.white : Colors.white60,
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          GestureDetector(
                            onTap: () {
                              HapticFeedback.selectionClick();
                              setState(() => _centerAlign = !_centerAlign);
                            },
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.06),
                                borderRadius: BorderRadius.circular(99),
                              ),
                              child: Icon(
                                _centerAlign ? Icons.format_align_center_rounded : Icons.format_align_left_rounded,
                                color: Colors.white70,
                                size: 17,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  Expanded(
                    child: _loading
                        ? const Center(child: CircularProgressIndicator(color: Colors.white))
                        : (_result == null || _result!.isEmpty)
                            ? const Center(
                                child: Text(
                                  'Текст для этого трека не найден',
                                  style: TextStyle(color: Colors.white54, fontSize: 15),
                                ),
                              )
                            : _result!.hasSynced
                                ? _buildSynced(_result!.synced, accent)
                                : _buildPlain(_result!.plain, accent),
                  ),
                ],
              ),

              // Плавающая капсула управления снизу (#lyrCtl)
              Positioned(
                left: 0,
                right: 0,
                bottom: 14,
                child: Center(
                  child: Container(
                    decoration: BoxDecoration(
                      color: const Color(0xF0101016),
                      borderRadius: BorderRadius.circular(99),
                      border: Border.all(color: accent.withValues(alpha: 0.28)),
                      boxShadow: const [
                        BoxShadow(
                          color: Color(0xC7000000),
                          blurRadius: 36,
                          offset: Offset(0, 14),
                        ),
                      ],
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(99),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(12, 7, 12, 7),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  onPressed: () {
                                    HapticFeedback.lightImpact();
                                    widget.audio.skipToPrevious();
                                  },
                                  constraints: const BoxConstraints.tightFor(width: 42, height: 42),
                                  icon: const Icon(Icons.skip_previous_rounded, color: Colors.white, size: 24),
                                ),
                                const SizedBox(width: 8),
                                ValueListenableBuilder<bool>(
                                  valueListenable: widget.audio.isPlaying,
                                  builder: (_, playing, __) => GestureDetector(
                                    onTap: () {
                                      HapticFeedback.lightImpact();
                                      widget.audio.togglePlayPause();
                                    },
                                    child: Container(
                                      width: 46,
                                      height: 46,
                                      decoration: const BoxDecoration(
                                        color: Colors.white,
                                        shape: BoxShape.circle,
                                      ),
                                      alignment: Alignment.center,
                                      child: Icon(
                                        playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                                        color: Colors.black,
                                        size: 26,
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                IconButton(
                                  onPressed: () {
                                    HapticFeedback.lightImpact();
                                    widget.audio.skipToNext();
                                  },
                                  constraints: const BoxConstraints.tightFor(width: 42, height: 42),
                                  icon: const Icon(Icons.skip_next_rounded, color: Colors.white, size: 24),
                                ),
                                const SizedBox(width: 4),
                                IconButton(
                                  onPressed: () => Navigator.pop(context),
                                  constraints: const BoxConstraints.tightFor(width: 42, height: 42),
                                  icon: const Icon(Icons.keyboard_arrow_down_rounded, color: Colors.white70, size: 24),
                                ),
                              ],
                            ),
                          ),
                          SizedBox(
                            width: 196,
                            height: 2.5,
                            child: ValueListenableBuilder<Duration>(
                              valueListenable: widget.audio.position,
                              builder: (_, pos, __) => ValueListenableBuilder<Duration>(
                                valueListenable: widget.audio.duration,
                                builder: (_, dur, __) {
                                  final p = dur.inMilliseconds > 0
                                      ? (pos.inMilliseconds / dur.inMilliseconds).clamp(0.0, 1.0)
                                      : 0.0;
                                  return Align(
                                    alignment: Alignment.centerLeft,
                                    child: FractionallySizedBox(
                                      widthFactor: p,
                                      child: Container(
                                        color: Colors.white.withValues(alpha: 0.85),
                                      ),
                                    ),
                                  );
                                },
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSynced(List<LyricLine> lines, Color accent) {
    return ValueListenableBuilder<Duration>(
      valueListenable: widget.audio.position,
      builder: (_, pos, __) {
        int active = -1;
        for (int i = 0; i < lines.length; i++) {
          if (pos + const Duration(milliseconds: 250) >= lines[i].time) {
            active = i;
          } else {
            break;
          }
        }
        if (active != _lastActiveIdx && active >= 0 && _scroll.hasClients) {
          _lastActiveIdx = active;
          final target = (active * 68.0 - 160.0).clamp(0.0, _scroll.position.maxScrollExtent);
          _scroll.animateTo(
            target,
            duration: const Duration(milliseconds: 340),
            curve: Curves.easeOutCubic,
          );
        }

        return ListView.builder(
          controller: _scroll,
          physics: const BouncingScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 150),
          itemCount: lines.length,
          itemBuilder: (_, i) {
            final line = lines[i];
            final isAct = i == active;
            final dist = active >= 0 ? (i - active).abs() : 99;
            final double alpha = isAct
                ? 1.0
                : (i < active ? 0.18 : (dist == 1 ? 0.56 : 0.24));
            final trText = (_showTranslation && i < _translated.length) ? _translated[i] : '';
            return GestureDetector(
              onTap: () {
                HapticFeedback.selectionClick();
                widget.audio.seek(line.time);
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 11),
                child: Column(
                  crossAxisAlignment: _centerAlign ? CrossAxisAlignment.center : CrossAxisAlignment.start,
                  children: [
                    AnimatedDefaultTextStyle(
                      duration: const Duration(milliseconds: 260),
                      curve: Curves.easeOutCubic,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: alpha),
                        fontSize: _fontSizeMode == 's'
                            ? (isAct ? 20 : 17)
                            : (_fontSizeMode == 'l' ? (isAct ? 29 : 25) : (isAct ? 25 : 22)),
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.5,
                        height: 1.26,
                        shadows: isAct
                            ? [
                                Shadow(
                                  color: accent.withValues(alpha: 0.62),
                                  blurRadius: 24,
                                  offset: const Offset(0, 4),
                                ),
                              ]
                            : null,
                      ),
                      child: Text(
                        line.text,
                        textAlign: _centerAlign ? TextAlign.center : TextAlign.left,
                      ),
                    ),
                    if (trText.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        trText,
                        textAlign: _centerAlign ? TextAlign.center : TextAlign.left,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: isAct ? 0.68 : 0.28),
                          fontSize: 14,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildPlain(String plain, Color accent) {
    final lines = plain.split('\n').where((e) => e.trim().isNotEmpty).toList();
    return ListView.builder(
      physics: const BouncingScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 130),
      itemCount: lines.length,
      itemBuilder: (_, i) {
        final trText = (_showTranslation && i < _translated.length) ? _translated[i] : '';
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 7),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                lines[i],
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                  height: 1.35,
                ),
              ),
              if (trText.isNotEmpty)
                Text(
                  trText,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.62),
                    fontSize: 13.5,
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}
