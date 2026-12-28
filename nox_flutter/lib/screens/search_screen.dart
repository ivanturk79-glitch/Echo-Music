import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../models/track.dart';
import '../services/audio_handler.dart';
import '../services/nox_api.dart';
import '../services/storage_service.dart';
import '../widgets/track_tile.dart';

class SearchScreen extends StatefulWidget {
  final NoxApi api;
  final NoxAudioHandler audio;
  final StorageService storage;

  const SearchScreen({
    super.key,
    required this.api,
    required this.audio,
    required this.storage,
  });

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final TextEditingController _ctrl = TextEditingController();
  Timer? _debounce;
  String _src = 'all';
  List<String> _suggestions = [];
  List<Track> _results = [];
  bool _loading = false;
  bool _hasSearched = false;

  static const _sources = [
    ('all', 'Все'),
    ('yt', 'YouTube'),
    ('sc', 'SoundCloud'),
    ('mp3', 'MP3'),
    ('lyr', 'По тексту'),
  ];

  static const _popularArtists = [
    ('Скриптонит', 'https://cdn-images.dzcdn.net/images/artist/9585852f8c76f9766323e4a90b7b7d53/250x250-000000-80-0-0.jpg'),
    ('Баста', 'https://cdn-images.dzcdn.net/images/artist/46f2c7f7c92a4c56a41b8df0c58f53d1/250x250-000000-80-0-0.jpg'),
    ('Big Baby Tape', 'https://cdn-images.dzcdn.net/images/artist/7c6e4b3025a3c431f44b8f19393372f9/250x250-000000-80-0-0.jpg'),
    ('MACAN', 'https://cdn-images.dzcdn.net/images/artist/f228eb5b70ee5ef5295ca1fac4e5455a/250x250-000000-80-0-0.jpg'),
    ('Miyagi', 'https://cdn-images.dzcdn.net/images/artist/45916b0842081063164d2d708037995e/250x250-000000-80-0-0.jpg'),
    ('Jakone', 'https://cdn-images.dzcdn.net/images/artist/e265da9a5b06cd6cbe2c5a5474a6803a/250x250-000000-80-0-0.jpg'),
  ];

  @override
  void dispose() {
    _debounce?.cancel();
    _ctrl.dispose();
    super.dispose();
  }

  void _onChanged(String val) {
    _debounce?.cancel();
    if (val.trim().length < 2) {
      setState(() => _suggestions = []);
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 220), () async {
      final list = await widget.api.suggest(val);
      if (!mounted) return;
      setState(() => _suggestions = list);
    });
  }

  Future<void> _submit([String? overrideQuery]) async {
    final q = (overrideQuery ?? _ctrl.text).trim();
    if (q.isEmpty) return;
    if (overrideQuery != null) {
      _ctrl.text = q;
      _ctrl.selection = TextSelection.collapsed(offset: q.length);
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _loading = true;
      _hasSearched = true;
      _suggestions = [];
    });
    unawaited(widget.storage.addRecentSearch(q));
    final apiSrc = _src == 'lyr' ? 'all' : _src;
    final list = await widget.api.search(q, src: apiSrc);
    if (!mounted) return;
    setState(() {
      _results = list;
      _loading = false;
    });
    for (final tr in list.take(2)) {
      unawaited(widget.api.preresolve(tr));
    }
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Color>(
      valueListenable: widget.audio.accentColor,
      builder: (_, accent, __) => SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 14, 20, 14),
              child: Text(
                'Поиск',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 28,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.7,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: TextField(
                controller: _ctrl,
                onChanged: _onChanged,
                onSubmitted: (_) => _submit(),
                textInputAction: TextInputAction.search,
                style: const TextStyle(color: Colors.white, fontSize: 15.5),
                decoration: InputDecoration(
                  hintText: 'Трек, артист или строчка из текста',
                  hintStyle: TextStyle(color: Colors.white.withValues(alpha: 0.44)),
                  prefixIcon: Icon(Icons.search_rounded, color: Colors.white.withValues(alpha: 0.72), size: 22),
                  suffixIcon: _ctrl.text.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.close_rounded, color: Colors.white54, size: 19),
                          onPressed: () {
                            _ctrl.clear();
                            setState(() {
                              _suggestions = [];
                              _results = [];
                              _hasSearched = false;
                            });
                          },
                        )
                      : null,
                  filled: true,
                  fillColor: const Color(0xFF111114),
                  contentPadding: const EdgeInsets.symmetric(vertical: 12),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.09)),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.09)),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide(color: accent.withValues(alpha: 0.50)),
                  ),
                ),
              ),
            ),
            ShaderMask(
              shaderCallback: (bounds) => const LinearGradient(
                begin: Alignment.centerLeft,
                end: Alignment.centerRight,
                colors: [Colors.white, Colors.white, Colors.transparent],
                stops: [0.0, 0.90, 1.0],
              ).createShader(bounds),
              blendMode: BlendMode.dstIn,
              child: SizedBox(
                height: 52,
                child: ListView.separated(
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
                  scrollDirection: Axis.horizontal,
                  itemCount: _sources.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 8),
                  itemBuilder: (_, i) {
                    final (key, label) = _sources[i];
                    final sel = key == _src;
                    return GestureDetector(
                      onTap: () {
                        HapticFeedback.selectionClick();
                        setState(() => _src = key);
                        if (_ctrl.text.trim().isNotEmpty) _submit();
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
                          label,
                          style: TextStyle(
                            color: sel ? Colors.white : Colors.white.withValues(alpha: 0.58),
                            fontSize: 13,
                            fontWeight: sel ? FontWeight.w600 : FontWeight.w500,
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
            if (_suggestions.isNotEmpty)
              Container(
                margin: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                decoration: BoxDecoration(
                  color: const Color(0xFF111116),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: _suggestions
                      .map(
                        (s) => ListTile(
                          dense: true,
                          leading: const Icon(Icons.north_west_rounded, size: 17, color: Colors.white54),
                          title: Text(s, style: const TextStyle(color: Colors.white, fontSize: 14)),
                          onTap: () => _submit(s),
                        ),
                      )
                      .toList(),
                ),
              ),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator(color: Colors.white))
                  : !_hasSearched
                      ? _buildDiscoverBody()
                      : _results.isEmpty
                          ? Center(
                              child: Text(
                                'Ничего не нашлось',
                                style: TextStyle(color: Colors.white.withValues(alpha: 0.52), fontSize: 15),
                              ),
                            )
                          : AnimatedBuilder(
                              animation: widget.storage,
                              builder: (_, __) => ValueListenableBuilder<Track?>(
                                valueListenable: widget.audio.currentTrack,
                                builder: (_, cur, __) => ListView.builder(
                                  physics: const BouncingScrollPhysics(),
                                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 145),
                                  itemCount: _results.length,
                                  itemBuilder: (_, i) {
                                    final t = _results[i];
                                    if (i == 0) {
                                      return GestureDetector(
                                        onTap: () {
                                          HapticFeedback.lightImpact();
                                          widget.audio.playQueue(_results, 0);
                                        },
                                        child: Container(
                                          margin: const EdgeInsets.fromLTRB(4, 4, 4, 10),
                                          padding: const EdgeInsets.all(14),
                                          decoration: BoxDecoration(
                                            borderRadius: BorderRadius.circular(20),
                                            gradient: LinearGradient(
                                              begin: Alignment.topLeft,
                                              end: Alignment.bottomRight,
                                              colors: [
                                                accent.withValues(alpha: 0.18),
                                                Colors.white.withValues(alpha: 0.045),
                                              ],
                                            ),
                                            border: Border.all(
                                              color: Colors.white.withValues(alpha: 0.11),
                                            ),
                                          ),
                                          child: Row(
                                            children: [
                                              NoxCover(
                                                rawUrl: t.cover,
                                                fallbackLetter: t.title,
                                                size: 64,
                                                radius: 14,
                                                api: widget.api,
                                              ),
                                              const SizedBox(width: 14),
                                              Expanded(
                                                child: Column(
                                                  crossAxisAlignment: CrossAxisAlignment.start,
                                                  children: [
                                                    Text(
                                                      'ЛУЧШИЙ РЕЗУЛЬТАТ',
                                                      style: TextStyle(
                                                        color: Colors.white.withValues(alpha: 0.55),
                                                        fontSize: 10.5,
                                                        fontWeight: FontWeight.w700,
                                                        letterSpacing: 0.8,
                                                      ),
                                                    ),
                                                    const SizedBox(height: 3),
                                                    Text(
                                                      t.title,
                                                      maxLines: 1,
                                                      overflow: TextOverflow.ellipsis,
                                                      style: const TextStyle(
                                                        color: Colors.white,
                                                        fontSize: 16,
                                                        fontWeight: FontWeight.w600,
                                                      ),
                                                    ),
                                                    const SizedBox(height: 2),
                                                    Text(
                                                      t.artist,
                                                      maxLines: 1,
                                                      overflow: TextOverflow.ellipsis,
                                                      style: TextStyle(
                                                        color: Colors.white.withValues(alpha: 0.62),
                                                        fontSize: 13,
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                              const SizedBox(width: 10),
                                              Container(
                                                width: 42,
                                                height: 42,
                                                decoration: const BoxDecoration(
                                                  color: Colors.white,
                                                  shape: BoxShape.circle,
                                                  boxShadow: [
                                                    BoxShadow(
                                                      color: Color(0x66000000),
                                                      blurRadius: 18,
                                                      offset: Offset(0, 6),
                                                    ),
                                                  ],
                                                ),
                                                alignment: Alignment.center,
                                                child: const Icon(
                                                  Icons.play_arrow_rounded,
                                                  color: Colors.black,
                                                  size: 24,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      );
                                    }
                                    return TrackTile(
                                      track: t,
                                      api: widget.api,
                                      isCurrent: cur?.stableKey == t.stableKey,
                                      isLiked: widget.storage.isLiked(t),
                                      onTap: () => widget.audio.playQueue(_results, i),
                                      onLike: () => widget.storage.toggleLike(t),
                                    );
                                  },
                                ),
                              ),
                            ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDiscoverBody() {
    return ListView(
      physics: const BouncingScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(0, 12, 0, 145),
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Text(
            'Популярные артисты',
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.92),
              fontSize: 18,
              fontWeight: FontWeight.w600,
              letterSpacing: -0.3,
            ),
          ),
        ),
        const SizedBox(height: 14),
        SizedBox(
          height: 126,
          child: ListView.separated(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            scrollDirection: Axis.horizontal,
            physics: const BouncingScrollPhysics(),
            itemCount: _popularArtists.length,
            separatorBuilder: (_, __) => const SizedBox(width: 16),
            itemBuilder: (_, i) {
              final (name, img) = _popularArtists[i];
              return GestureDetector(
                onTap: () {
                  HapticFeedback.selectionClick();
                  _submit(name);
                },
                child: SizedBox(
                  width: 92,
                  child: Column(
                    children: [
                      NoxCover(
                        rawUrl: img,
                        fallbackLetter: name,
                        size: 92,
                        radius: 46,
                        api: widget.api,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
        AnimatedBuilder(
          animation: widget.storage,
          builder: (_, __) {
            final recents = widget.storage.recentSearches;
            if (recents.isEmpty) return const SizedBox.shrink();
            return Padding(
              padding: const EdgeInsets.fromLTRB(20, 22, 20, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Недавние запросы',
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.92),
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                      letterSpacing: -0.3,
                    ),
                  ),
                  const SizedBox(height: 8),
                  for (final q in recents)
                    InkWell(
                      onTap: () => _submit(q),
                      borderRadius: BorderRadius.circular(12),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 12),
                        child: Row(
                          children: [
                            Icon(Icons.history_rounded, size: 20, color: Colors.white.withValues(alpha: 0.45)),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Text(
                                q,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(color: Colors.white, fontSize: 15),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            );
          },
        ),
      ],
    );
  }
}
