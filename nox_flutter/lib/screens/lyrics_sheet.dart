import 'package:flutter/material.dart';
import '../models/track.dart';
import '../services/audio_handler.dart';
import '../services/lyrics_service.dart';

class LyricsSheet extends StatefulWidget {
  final Track track;
  final NoxAudioHandler audio;
  final LyricsService lyrics;

  const LyricsSheet({
    super.key,
    required this.track,
    required this.audio,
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
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              accent.withValues(alpha: 0.42),
              const Color(0xFF08080D),
            ],
          ),
          borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        ),
        child: SafeArea(
          child: Column(
            children: [
              const SizedBox(height: 10),
              Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.white24,
                  borderRadius: BorderRadius.circular(99),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 14, 10),
                child: Row(
                  children: [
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
                              fontSize: 17,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          Text(
                            widget.track.artist,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Colors.white60, fontSize: 13),
                          ),
                        ],
                      ),
                    ),
                    if (_result != null && !_result!.isEmpty)
                      TextButton.icon(
                        onPressed: _translating ? null : _toggleTranslate,
                        icon: Icon(
                          Icons.translate_rounded,
                          size: 18,
                          color: _showTranslation ? const Color(0xFFF6BE63) : Colors.white70,
                        ),
                        label: Text(
                          _translating ? '...' : (_showTranslation ? 'Оригинал' : 'Перевод'),
                          style: TextStyle(
                            color: _showTranslation ? const Color(0xFFF6BE63) : Colors.white70,
                            fontSize: 13,
                          ),
                        ),
                      ),
                    IconButton(
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close_rounded, color: Colors.white70),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: _loading
                    ? const Center(child: CircularProgressIndicator(color: Color(0xFFF6BE63)))
                    : (_result == null || _result!.isEmpty)
                        ? const Center(
                            child: Text(
                              'Текст для этого трека не найден',
                              style: TextStyle(color: Colors.white54, fontSize: 15),
                            ),
                          )
                        : _result!.hasSynced
                            ? _buildSynced(_result!.synced)
                            : _buildPlain(_result!.plain),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSynced(List<LyricLine> lines) {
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
          final target = (active * 64.0 - 160.0).clamp(0.0, _scroll.position.maxScrollExtent);
          _scroll.animateTo(
            target,
            duration: const Duration(milliseconds: 340),
            curve: Curves.easeOutCubic,
          );
        }

        return ListView.builder(
          controller: _scroll,
          physics: const BouncingScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 120),
          itemCount: lines.length,
          itemBuilder: (_, i) {
            final line = lines[i];
            final isAct = i == active;
            final isPast = i < active;
            final trText = (_showTranslation && i < _translated.length) ? _translated[i] : '';
            return GestureDetector(
              onTap: () => widget.audio.seek(line.time),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    AnimatedDefaultTextStyle(
                      duration: const Duration(milliseconds: 200),
                      style: TextStyle(
                        color: isAct
                            ? Colors.white
                            : (isPast ? Colors.white38 : Colors.white54),
                        fontSize: isAct ? 23 : 19,
                        fontWeight: isAct ? FontWeight.w800 : FontWeight.w600,
                        height: 1.25,
                      ),
                      child: Text(line.text),
                    ),
                    if (trText.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(
                        trText,
                        style: TextStyle(
                          color: isAct
                              ? const Color(0xFFF6BE63)
                              : const Color(0xFFF6BE63).withValues(alpha: 0.45),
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

  Widget _buildPlain(String plain) {
    final lines = plain.split('\n').where((e) => e.trim().isNotEmpty).toList();
    return ListView.builder(
      physics: const BouncingScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 80),
      itemCount: lines.length,
      itemBuilder: (_, i) {
        final trText = (_showTranslation && i < _translated.length) ? _translated[i] : '';
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                lines[i],
                style: const TextStyle(color: Colors.white, fontSize: 17, height: 1.35),
              ),
              if (trText.isNotEmpty)
                Text(
                  trText,
                  style: const TextStyle(color: Color(0xFFF6BE63), fontSize: 13.5),
                ),
            ],
          ),
        );
      },
    );
  }
}
