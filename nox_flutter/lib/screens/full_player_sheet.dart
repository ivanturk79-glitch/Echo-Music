import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';
import '../models/track.dart';
import '../services/audio_handler.dart';
import '../services/nox_api.dart';
import '../services/storage_service.dart';
import '../widgets/track_tile.dart';

class FullPlayerSheet extends StatelessWidget {
  final NoxAudioHandler audio;
  final NoxApi api;
  final StorageService storage;

  const FullPlayerSheet({
    super.key,
    required this.audio,
    required this.api,
    required this.storage,
  });

  String _fmt(Duration d) {
    final total = d.inSeconds;
    final m = total ~/ 60;
    final s = total % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF1A1626), Color(0xFF08080D)],
        ),
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      child: SafeArea(
        child: ValueListenableBuilder<Track?>(
          valueListenable: audio.currentTrack,
          builder: (context, track, _) {
            if (track == null) return const SizedBox.shrink();
            return Padding(
              padding: const EdgeInsets.fromLTRB(24, 10, 24, 24),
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
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      IconButton(
                        onPressed: () => Navigator.pop(context),
                        icon: const Icon(Icons.keyboard_arrow_down_rounded, color: Colors.white, size: 30),
                      ),
                      Text(
                        track.src,
                        style: const TextStyle(color: Colors.white54, fontSize: 12.5, fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(width: 48),
                    ],
                  ),
                  const Spacer(),
                  GestureDetector(
                    onHorizontalDragEnd: (d) {
                      final v = d.primaryVelocity ?? 0;
                      if (v < -220) audio.skipToNext();
                      if (v > 220) audio.skipToPrevious();
                    },
                    child: Hero(
                      tag: 'nox_player_cover',
                      child: NoxCover(
                        rawUrl: track.cover,
                        fallbackLetter: track.title,
                        size: MediaQuery.of(context).size.width * 0.76,
                        radius: 26,
                        api: api,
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
                            const SizedBox(height: 4),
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
                  const SizedBox(height: 18),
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
                                Text(_fmt(pos), style: const TextStyle(color: Colors.white54, fontSize: 12)),
                                Text(_fmt(dur), style: const TextStyle(color: Colors.white54, fontSize: 12)),
                              ],
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 16),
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
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}
