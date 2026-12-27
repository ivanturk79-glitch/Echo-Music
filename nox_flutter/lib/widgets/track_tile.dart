import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../models/track.dart';
import '../services/nox_api.dart';

class NoxCover extends StatelessWidget {
  final String rawUrl;
  final String fallbackLetter;
  final double size;
  final double radius;
  final NoxApi api;

  const NoxCover({
    super.key,
    required this.rawUrl,
    required this.fallbackLetter,
    required this.size,
    required this.api,
    this.radius = 12,
  });

  @override
  Widget build(BuildContext context) {
    final url = api.buildCoverUrl(rawUrl);
    final letter = fallbackLetter.isNotEmpty ? fallbackLetter[0].toUpperCase() : '♪';

    Widget placeholder() => Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(radius),
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFF1F1F28), Color(0xFF0B0B10)],
            ),
            border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
          ),
          alignment: Alignment.center,
          child: Text(
            letter,
            style: TextStyle(
              color: Colors.white70,
              fontSize: size * 0.34,
              fontWeight: FontWeight.w700,
            ),
          ),
        );

    if (url.isEmpty) return placeholder();

    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: CachedNetworkImage(
        imageUrl: url,
        httpHeaders: api.streamHeaders,
        width: size,
        height: size,
        fit: BoxFit.cover,
        memCacheWidth: (size * 2.5).round(),
        placeholder: (_, __) => placeholder(),
        errorWidget: (_, __, ___) => placeholder(),
      ),
    );
  }
}

class TrackTile extends StatelessWidget {
  final Track track;
  final NoxApi api;
  final bool isCurrent;
  final bool isLiked;
  final VoidCallback onTap;
  final VoidCallback onLike;

  const TrackTile({
    super.key,
    required this.track,
    required this.api,
    required this.isCurrent,
    required this.isLiked,
    required this.onTap,
    required this.onLike,
  });

  String _fmtDur(int sec) {
    if (sec <= 0) return '';
    final m = sec ~/ 60;
    final s = sec % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          color: isCurrent ? Colors.white.withValues(alpha: 0.08) : Colors.transparent,
        ),
        child: Row(
          children: [
            NoxCover(
              rawUrl: track.cover,
              fallbackLetter: track.title,
              size: 50,
              radius: 12,
              api: api,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    track.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 15,
                      fontWeight: isCurrent ? FontWeight.w700 : FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          track.artist,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Color(0xFF9696A4),
                            fontSize: 13,
                          ),
                        ),
                      ),
                      if (track.duration > 0) ...[
                        const Text(' · ', style: TextStyle(color: Color(0xFF5F5F6D), fontSize: 12)),
                        Text(
                          _fmtDur(track.duration),
                          style: const TextStyle(
                            color: Color(0xFF5F5F6D),
                            fontSize: 12,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
            IconButton(
              onPressed: () {
                HapticFeedback.lightImpact();
                onLike();
              },
              constraints: const BoxConstraints.tightFor(width: 44, height: 44),
              icon: Icon(
                isLiked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                size: 20,
                color: isLiked ? const Color(0xFFFF5C87) : Colors.white54,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
