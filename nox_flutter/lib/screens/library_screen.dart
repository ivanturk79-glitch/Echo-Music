import 'package:flutter/material.dart';
import '../models/track.dart';
import '../services/audio_handler.dart';
import '../services/nox_api.dart';
import '../services/storage_service.dart';
import '../widgets/track_tile.dart';

class LibraryScreen extends StatefulWidget {
  final NoxApi api;
  final NoxAudioHandler audio;
  final StorageService storage;

  const LibraryScreen({
    super.key,
    required this.api,
    required this.audio,
    required this.storage,
  });

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  int _tab = 0; // 0 = Любимые, 1 = История
  bool _reconnecting = false;

  Future<void> _reconnect() async {
    setState(() => _reconnecting = true);
    await widget.api.detectBestServer();
    if (mounted) setState(() => _reconnecting = false);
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
              'Коллекция',
              style: TextStyle(
                color: Colors.white,
                fontSize: 26,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.6,
              ),
            ),
          ),
          AnimatedBuilder(
            animation: widget.api,
            builder: (_, __) => Container(
              margin: const EdgeInsets.fromLTRB(18, 0, 18, 12),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: const Color(0xFF14141E),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: Colors.white.withValues(alpha: 0.09)),
              ),
              child: Row(
                children: [
                  Container(
                    width: 9,
                    height: 9,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: widget.api.isConnected
                          ? const Color(0xFF39D98A)
                          : const Color(0xFFFF6B6B),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      widget.api.connectionLabel,
                      style: const TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w600),
                    ),
                  ),
                  TextButton(
                    onPressed: _reconnecting ? null : _reconnect,
                    child: Text(
                      _reconnecting ? '...' : 'Обновить',
                      style: const TextStyle(color: Color(0xFFF6BE63), fontSize: 13),
                    ),
                  ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18),
            child: Row(
              children: [
                _segBtn('Любимые', 0),
                const SizedBox(width: 8),
                _segBtn('История', 1),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: AnimatedBuilder(
              animation: widget.storage,
              builder: (_, __) {
                final list = _tab == 0 ? widget.storage.liked : widget.storage.history;
                if (list.isEmpty) {
                  return Center(
                    child: Text(
                      _tab == 0 ? 'Пока нет любимых треков' : 'История прослушиваний пуста',
                      style: const TextStyle(color: Color(0xFF777788), fontSize: 14),
                    ),
                  );
                }
                return ValueListenableBuilder<Track?>(
                  valueListenable: widget.audio.currentTrack,
                  builder: (_, cur, __) => ListView.builder(
                    physics: const BouncingScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(12, 4, 12, 140),
                    itemCount: list.length,
                    itemBuilder: (_, i) {
                      final t = list[i];
                      return TrackTile(
                        track: t,
                        api: widget.api,
                        isCurrent: cur?.stableKey == t.stableKey,
                        isLiked: widget.storage.isLiked(t),
                        onTap: () => widget.audio.playQueue(list, i),
                        onLike: () => widget.storage.toggleLike(t),
                      );
                    },
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _segBtn(String label, int idx) {
    final sel = _tab == idx;
    return GestureDetector(
      onTap: () => setState(() => _tab = idx),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        decoration: BoxDecoration(
          color: sel ? Colors.white : Colors.white.withValues(alpha: 0.07),
          borderRadius: BorderRadius.circular(99),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: sel ? Colors.black : Colors.white70,
            fontSize: 13.5,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}
