import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../models/track.dart';
import '../services/audio_handler.dart';
import '../services/nox_api.dart';
import 'track_tile.dart';

class MiniPlayer extends StatelessWidget {
  final NoxAudioHandler audio;
  final NoxApi api;
  final VoidCallback onOpenFull;

  const MiniPlayer({
    super.key,
    required this.audio,
    required this.api,
    required this.onOpenFull,
  });

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Track?>(
      valueListenable: audio.currentTrack,
      builder: (context, track, _) {
        if (track == null) return const SizedBox.shrink();

        return ValueListenableBuilder<Color>(
          valueListenable: audio.accentColor,
          builder: (_, accent, __) => GestureDetector(
            onTap: onOpenFull,
            onVerticalDragEnd: (d) {
              if ((d.primaryVelocity ?? 0) < -180) onOpenFull();
            },
            child: Container(
              margin: const EdgeInsets.fromLTRB(10, 0, 10, 6),
              decoration: BoxDecoration(
                color: const Color(0xF0101014),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: Colors.white.withValues(alpha: 0.09)),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0xB8000000),
                    blurRadius: 28,
                    offset: Offset(0, 10),
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
                      child: Row(
                        children: [
                          NoxCover(
                            rawUrl: track.cover,
                            fallbackLetter: track.title,
                            size: 40,
                            radius: 9,
                            api: api,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  track.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 14,
                                    fontWeight: FontWeight.w600,
                                    letterSpacing: -0.15,
                                  ),
                                ),
                                const SizedBox(height: 1),
                                Text(
                                  track.artist,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: Colors.white.withValues(alpha: 0.48),
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            onPressed: () {
                              HapticFeedback.lightImpact();
                              audio.skipToPrevious();
                            },
                            icon: Icon(
                              Icons.skip_previous_rounded,
                              color: Colors.white.withValues(alpha: 0.82),
                              size: 21,
                            ),
                            constraints: const BoxConstraints.tightFor(width: 38, height: 40),
                            padding: EdgeInsets.zero,
                          ),
                          _RingPlayButton(audio: audio, accent: accent),
                          IconButton(
                            onPressed: () {
                              HapticFeedback.lightImpact();
                              audio.skipToNext();
                            },
                            icon: Icon(
                              Icons.skip_next_rounded,
                              color: Colors.white.withValues(alpha: 0.82),
                              size: 21,
                            ),
                            constraints: const BoxConstraints.tightFor(width: 38, height: 40),
                            padding: EdgeInsets.zero,
                          ),
                        ],
                      ),
                    ),
                    // Тонкая акцентная полоса прогресса #mini .pb (1.5px, градиент accent -> white)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      child: ValueListenableBuilder<Duration>(
                        valueListenable: audio.position,
                        builder: (_, pos, __) => ValueListenableBuilder<Duration>(
                          valueListenable: audio.duration,
                          builder: (_, dur, __) {
                            final p = dur.inMilliseconds > 0
                                ? (pos.inMilliseconds / dur.inMilliseconds).clamp(0.0, 1.0)
                                : 0.0;
                            return SizedBox(
                              height: 2,
                              width: double.infinity,
                              child: Stack(
                                children: [
                                  Container(
                                    decoration: BoxDecoration(
                                      color: Colors.white.withValues(alpha: 0.07),
                                      borderRadius: BorderRadius.circular(2),
                                    ),
                                  ),
                                  FractionallySizedBox(
                                    widthFactor: p,
                                    child: Container(
                                      decoration: BoxDecoration(
                                        borderRadius: BorderRadius.circular(2),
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
        );
      },
    );
  }
}

class _RingPlayButton extends StatelessWidget {
  final NoxAudioHandler audio;
  final Color accent;
  const _RingPlayButton({required this.audio, required this.accent});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Duration>(
      valueListenable: audio.position,
      builder: (_, pos, __) => ValueListenableBuilder<Duration>(
        valueListenable: audio.duration,
        builder: (_, dur, __) {
          final progress = dur.inMilliseconds > 0
              ? (pos.inMilliseconds / dur.inMilliseconds).clamp(0.0, 1.0)
              : 0.0;
          return ValueListenableBuilder<bool>(
            valueListenable: audio.isBuffering,
            builder: (_, buffering, __) => ValueListenableBuilder<bool>(
              valueListenable: audio.isPlaying,
              builder: (_, playing, __) => GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  HapticFeedback.lightImpact();
                  audio.togglePlayPause();
                },
                child: SizedBox(
                  width: 42,
                  height: 42,
                  child: Center(
                    child: SizedBox(
                      width: 36,
                      height: 36,
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          SizedBox(
                            width: 36,
                            height: 36,
                            child: CircularProgressIndicator(
                              value: buffering ? null : progress,
                              strokeWidth: 2.0,
                              backgroundColor: Colors.white.withValues(alpha: 0.16),
                              valueColor: AlwaysStoppedAnimation<Color>(
                                accent.withValues(alpha: 0.94),
                              ),
                            ),
                          ),
                          Icon(
                            playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                            color: Colors.white,
                            size: 20,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
