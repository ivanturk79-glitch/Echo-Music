import 'dart:async';
import 'package:flutter/material.dart';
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
    ('mp3', 'MP3 320'),
    ('yt', 'YouTube'),
    ('sc', 'SoundCloud'),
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
    final list = await widget.api.search(q, src: _src);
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
    return SafeArea(
      bottom: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(18, 14, 18, 10),
            child: Text(
              'Поиск',
              style: TextStyle(
                color: Colors.white,
                fontSize: 26,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.6,
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18),
            child: TextField(
              controller: _ctrl,
              onChanged: _onChanged,
              onSubmitted: (_) => _submit(),
              textInputAction: TextInputAction.search,
              style: const TextStyle(color: Colors.white, fontSize: 15),
              decoration: InputDecoration(
                hintText: 'Трек, артист или строчка из песни',
                hintStyle: const TextStyle(color: Color(0xFF777788)),
                prefixIcon: const Icon(Icons.search_rounded, color: Colors.white60),
                suffixIcon: _ctrl.text.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.close_rounded, color: Colors.white54),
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
                fillColor: const Color(0xFF14141D),
                contentPadding: const EdgeInsets.symmetric(vertical: 12),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(16),
                  borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.1)),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(16),
                  borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.1)),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(16),
                  borderSide: const BorderSide(color: Color(0xFFF6BE63)),
                ),
              ),
            ),
          ),
          SizedBox(
            height: 48,
            child: ListView.separated(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
              scrollDirection: Axis.horizontal,
              itemCount: _sources.length,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (_, i) {
                final (key, label) = _sources[i];
                final sel = key == _src;
                return GestureDetector(
                  onTap: () {
                    setState(() => _src = key);
                    if (_ctrl.text.trim().isNotEmpty) _submit();
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
                    decoration: BoxDecoration(
                      color: sel
                          ? const Color(0xFFF6BE63).withValues(alpha: 0.18)
                          : Colors.white.withValues(alpha: 0.06),
                      borderRadius: BorderRadius.circular(99),
                      border: Border.all(
                        color: sel
                            ? const Color(0xFFF6BE63).withValues(alpha: 0.7)
                            : Colors.white.withValues(alpha: 0.09),
                      ),
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      label,
                      style: TextStyle(
                        color: sel ? const Color(0xFFF6BE63) : Colors.white70,
                        fontSize: 12.5,
                        fontWeight: sel ? FontWeight.w700 : FontWeight.w500,
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          if (_suggestions.isNotEmpty)
            Container(
              margin: const EdgeInsets.fromLTRB(18, 0, 18, 8),
              decoration: BoxDecoration(
                color: const Color(0xFF14141E),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: Colors.white.withValues(alpha: 0.09)),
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
                ? const Center(child: CircularProgressIndicator(color: Color(0xFFF6BE63)))
                : !_hasSearched
                    ? _buildRecentSearches()
                    : _results.isEmpty
                        ? const Center(
                            child: Text(
                              'Ничего не нашлось',
                              style: TextStyle(color: Color(0xFF8C8C9E), fontSize: 15),
                            ),
                          )
                        : AnimatedBuilder(
                            animation: widget.storage,
                            builder: (_, __) => ValueListenableBuilder<Track?>(
                              valueListenable: widget.audio.currentTrack,
                              builder: (_, cur, __) => ListView.builder(
                                physics: const BouncingScrollPhysics(),
                                padding: const EdgeInsets.fromLTRB(12, 4, 12, 140),
                                itemCount: _results.length,
                                itemBuilder: (_, i) {
                                  final t = _results[i];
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
    );
  }

  Widget _buildRecentSearches() {
    return AnimatedBuilder(
      animation: widget.storage,
      builder: (_, __) {
        final recents = widget.storage.recentSearches;
        if (recents.isEmpty) {
          return const Center(
            child: Text(
              'Введи название трека или артиста',
              style: TextStyle(color: Color(0xFF777788), fontSize: 14),
            ),
          );
        }
        return ListView(
          padding: const EdgeInsets.fromLTRB(18, 6, 18, 140),
          children: [
            const Text(
              'Недавние запросы',
              style: TextStyle(color: Color(0xFF8C8C9E), fontSize: 13, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: recents
                  .map(
                    (q) => ActionChip(
                      label: Text(q, style: const TextStyle(color: Colors.white)),
                      backgroundColor: const Color(0xFF161622),
                      side: BorderSide(color: Colors.white.withValues(alpha: 0.1)),
                      onPressed: () => _submit(q),
                    ),
                  )
                  .toList(),
            ),
          ],
        );
      },
    );
  }
}
