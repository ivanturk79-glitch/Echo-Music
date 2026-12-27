import 'package:flutter/material.dart';
import '../models/track.dart';
import '../services/audio_handler.dart';
import '../services/nox_api.dart';
import '../services/storage_service.dart';
import '../widgets/track_tile.dart';

class WaveScreen extends StatefulWidget {
  final NoxApi api;
  final NoxAudioHandler audio;
  final StorageService storage;

  const WaveScreen({
    super.key,
    required this.api,
    required this.audio,
    required this.storage,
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

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      bottom: false,
      child: RefreshIndicator(
        onRefresh: () => _loadWave(),
        color: const Color(0xFFF6BE63),
        backgroundColor: const Color(0xFF14141D),
        child: CustomScrollView(
          physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(18, 14, 18, 10),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Моя волна',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 26,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.6,
                          ),
                        ),
                        SizedBox(height: 2),
                        Text(
                          'Nox Native · 120 FPS',
                          style: TextStyle(color: Color(0xFF8C8C9E), fontSize: 12.5),
                        ),
                      ],
                    ),
                    AnimatedBuilder(
                      animation: widget.api,
                      builder: (_, __) => Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.07),
                          borderRadius: BorderRadius.circular(99),
                          border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 7,
                              height: 7,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: widget.api.isConnected
                                    ? const Color(0xFF39D98A)
                                    : const Color(0xFFFF6B6B),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              widget.api.isLocal ? '127.0.0.1' : 'CloudPub',
                              style: const TextStyle(color: Colors.white70, fontSize: 11.5),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: _WaveHeroCard(
                audio: widget.audio,
                api: widget.api,
                tracks: _tracks,
                loading: _loading,
                onStartWave: () {
                  if (_tracks.isNotEmpty) {
                    widget.audio.playQueue(_tracks, 0);
                  } else {
                    _loadWave(autoplay: true);
                  }
                },
              ),
            ),
            SliverToBoxAdapter(
              child: SizedBox(
                height: 46,
                child: ListView.separated(
                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 6),
                  scrollDirection: Axis.horizontal,
                  itemCount: _moods.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 8),
                  itemBuilder: (_, i) {
                    final m = _moods[i];
                    final sel = m == _selectedMood;
                    return GestureDetector(
                      onTap: () {
                        if (_selectedMood == m) return;
                        setState(() => _selectedMood = m);
                        _loadWave(autoplay: widget.audio.isPlaying.value);
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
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
                          m,
                          style: TextStyle(
                            color: sel ? const Color(0xFFF6BE63) : Colors.white70,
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
            if (_loading)
              const SliverFillRemaining(
                hasScrollBody: false,
                child: Center(
                  child: CircularProgressIndicator(color: Color(0xFFF6BE63)),
                ),
              )
            else
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 140),
                sliver: AnimatedBuilder(
                  animation: widget.storage,
                  builder: (_, __) => ValueListenableBuilder<Track?>(
                    valueListenable: widget.audio.currentTrack,
                    builder: (_, cur, __) => SliverList.builder(
                      itemCount: _tracks.length,
                      itemBuilder: (_, i) {
                        final t = _tracks[i];
                        return TrackTile(
                          track: t,
                          api: widget.api,
                          isCurrent: cur?.stableKey == t.stableKey,
                          isLiked: widget.storage.isLiked(t),
                          onTap: () => widget.audio.playQueue(_tracks, i),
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
}

class _WaveHeroCard extends StatelessWidget {
  final NoxAudioHandler audio;
  final NoxApi api;
  final List<Track> tracks;
  final bool loading;
  final VoidCallback onStartWave;

  const _WaveHeroCard({
    required this.audio,
    required this.api,
    required this.tracks,
    required this.loading,
    required this.onStartWave,
  });

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Track?>(
      valueListenable: audio.currentTrack,
      builder: (_, cur, __) {
        final shown = cur ?? (tracks.isNotEmpty ? tracks.first : null);
        return ValueListenableBuilder<Color>(
          valueListenable: audio.accentColor,
          builder: (_, accent, __) => AnimatedContainer(
            duration: const Duration(milliseconds: 480),
            margin: const EdgeInsets.fromLTRB(18, 6, 18, 12),
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(24),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [accent.withValues(alpha: 0.45), const Color(0xFF101018)],
              ),
              border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
            ),
            child: Row(
            children: [
              NoxCover(
                rawUrl: shown?.cover ?? '',
                fallbackLetter: shown?.title ?? 'N',
                size: 86,
                radius: 18,
                api: api,
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      shown?.title ?? (loading ? 'Подбираем волну...' : 'Запустить волну'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      shown?.artist ?? 'Персональный поток',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Color(0xFF9A9AA8), fontSize: 13),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        ValueListenableBuilder<bool>(
                          valueListenable: audio.isPlaying,
                          builder: (_, playing, __) => ElevatedButton.icon(
                            onPressed: cur != null ? audio.togglePlayPause : onStartWave,
                            style: ElevatedButton.styleFrom(
                              backgroundColor: Colors.white,
                              foregroundColor: Colors.black,
                              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(99),
                              ),
                            ),
                            icon: Icon(
                              playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                              size: 20,
                            ),
                            label: Text(
                              playing ? 'Пауза' : 'Слушать',
                              style: const TextStyle(fontWeight: FontWeight.w700),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        IconButton(
                          onPressed: cur != null ? audio.skipToNext : onStartWave,
                          icon: const Icon(Icons.skip_next_rounded, color: Colors.white),
                          style: IconButton.styleFrom(
                            backgroundColor: Colors.white.withValues(alpha: 0.1),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          ),
        );
      },
    );
  }
}
