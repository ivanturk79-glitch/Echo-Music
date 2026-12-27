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

        return GestureDetector(
          onTap: onOpenFull,
          onVerticalDragEnd: (d) {
            if ((d.primaryVelocity ?? 0) < -180) onOpenFull();
          },
          child: Container(
            margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            decoration: BoxDecoration(
              color: const Color(0xF5111116),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: Colors.white.withValues(alpha: 0.11)),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x99000000),
                  blurRadius: 24,
                  offset: Offset(0, 8),
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(18),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(10, 7, 6, 7),
                    child: Row(
                      children: [
                        NoxCover(
                          rawUrl: track.cover,
                          fallbackLetter: track.title,
                          size: 42,
                          radius: 10,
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
                                ),
                              ),
                              const SizedBox(height: 1),
                              Text(
                                track.artist,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Color(0xFF9696A4),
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
                          icon: const Icon(Icons.skip_previous_rounded, color: Colors.white, size: 22),
                          constraints: const BoxConstraints.tightFor(width: 44, height: 44),
                          padding: EdgeInsets.zero,
                        ),
                        _RingPlayButton(audio: audio),
                        IconButton(
                          onPressed: () {
                            HapticFeedback.lightImpact();
                            audio.skipToNext();
                          },
                          icon: const Icon(Icons.skip_next_rounded, color: Colors.white, size: 22),
                          constraints: const BoxConstraints.tightFor(width: 44, height: 44),
                          padding: EdgeInsets.zero,
                        ),
                      ],
                    ),
                  ),
                  ValueListenableBuilder<Duration>(
                    valueListenable: audio.position,
                    builder: (_, pos, __) => ValueListenableBuilder<Duration>(
                      valueListenable: audio.duration,
                      builder: (_, dur, __) {
                        final p = dur.inMilliseconds > 0
                            ? (pos.inMilliseconds / dur.inMilliseconds).clamp(0.0, 1.0)
                            : 0.0;
                        return LinearProgressIndicator(
                          value: p,
                          minHeight: 2,
                          backgroundColor: Colors.white.withValues(alpha: 0.08),
                          valueColor: const AlwaysStoppedAnimation<Color>(Colors.white),
                        );
                      },
                    ),
                  ),
                ],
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
  const _RingPlayButton({required this.audio});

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
                  width: 44,
                  height: 44,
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
                              strokeWidth: 2.3,
                              backgroundColor: Colors.white.withValues(alpha: 0.18),
                              valueColor: const AlwaysStoppedAnimation<Color>(Colors.white),
                            ),
                          ),
                          Icon(
                            playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                            color: Colors.white,
                            size: 21,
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
