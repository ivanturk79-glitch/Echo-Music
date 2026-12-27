import 'package:flutter/material.dart';
import '../models/track.dart';
import '../services/audio_handler.dart';
import '../services/nox_api.dart';
import '../services/offline_service.dart';
import '../services/storage_service.dart';
import '../widgets/track_tile.dart';

class LibraryScreen extends StatefulWidget {
  final NoxApi api;
  final NoxAudioHandler audio;
  final StorageService storage;
  final OfflineService offline;

  const LibraryScreen({
    super.key,
    required this.api,
    required this.audio,
    required this.storage,
    required this.offline,
  });

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  int _tab = 0; // 0=Любимые, 1=Скачанные, 2=Плейлисты, 3=История
  bool _reconnecting = false;

  Future<void> _reconnect() async {
    setState(() => _reconnecting = true);
    await widget.api.detectBestServer();
    if (mounted) setState(() => _reconnecting = false);
  }

  void _toast(String msg) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(msg),
          behavior: SnackBarBehavior.floating,
          backgroundColor: const Color(0xFF1D1D2A),
        ),
      );
  }

  void _openCreatePlaylistDialog() {
    final ctrl = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF14141F),
        title: const Text('Новый плейлист', style: TextStyle(color: Colors.white)),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          style: const TextStyle(color: Colors.white),
          decoration: const InputDecoration(
            hintText: 'Название плейлиста',
            hintStyle: TextStyle(color: Colors.white38),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Отмена', style: TextStyle(color: Colors.white54)),
          ),
          ElevatedButton(
            onPressed: () async {
              final name = ctrl.text.trim();
              if (name.isNotEmpty) {
                await widget.storage.createPlaylist(name);
              }
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: const Text('Создать'),
          ),
        ],
      ),
    );
  }

  void _openAccountDialog() {
    final ctrl = TextEditingController(text: widget.storage.accountCode);
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF14141F),
        title: const Text('Nox Account (Синк)', style: TextStyle(color: Colors.white)),
        content: TextField(
          controller: ctrl,
          style: const TextStyle(color: Colors.white),
          decoration: const InputDecoration(
            hintText: 'Логин / код аккаунта Nox',
            hintStyle: TextStyle(color: Colors.white38),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Отмена', style: TextStyle(color: Colors.white54)),
          ),
          ElevatedButton(
            onPressed: () async {
              final code = ctrl.text.trim();
              Navigator.pop(ctx);
              final msg = await widget.api.syncNoxAccount(code, widget.storage);
              if (mounted) _toast(msg);
            },
            child: const Text('Синхронизировать'),
          ),
        ],
      ),
    );
  }

  void _openPlaylistSheet(UserPlaylist pl) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF101018),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => SizedBox(
        height: MediaQuery.of(context).size.height * 0.78,
        child: Column(
          children: [
            const SizedBox(height: 12),
            Container(
              width: 38,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.white24,
                borderRadius: BorderRadius.circular(99),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 12, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      pl.name,
                      style: const TextStyle(color: Colors.white, fontSize: 19, fontWeight: FontWeight.w800),
                    ),
                  ),
                  IconButton(
                    onPressed: () async {
                      await widget.storage.deletePlaylist(pl.id);
                      if (mounted) Navigator.pop(context);
                    },
                    icon: const Icon(Icons.delete_outline_rounded, color: Color(0xFFFF6B6B)),
                  ),
                ],
              ),
            ),
            Expanded(
              child: pl.tracks.isEmpty
                  ? const Center(
                      child: Text('Плейлист пуст', style: TextStyle(color: Colors.white54)),
                    )
                  : ValueListenableBuilder<Track?>(
                      valueListenable: widget.audio.currentTrack,
                      builder: (_, cur, __) => ListView.builder(
                        physics: const BouncingScrollPhysics(),
                        padding: const EdgeInsets.fromLTRB(12, 0, 12, 24),
                        itemCount: pl.tracks.length,
                        itemBuilder: (_, i) {
                          final t = pl.tracks[i];
                          return TrackTile(
                            track: t,
                            api: widget.api,
                            isCurrent: cur?.stableKey == t.stableKey,
                            isLiked: widget.storage.isLiked(t),
                            onTap: () => widget.audio.playQueue(pl.tracks, i),
                            onLike: () => widget.storage.toggleLike(t),
                          );
                        },
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      bottom: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 14, 14, 10),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'Коллекция',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 26,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.6,
                  ),
                ),
                IconButton(
                  onPressed: _openAccountDialog,
                  constraints: const BoxConstraints.tightFor(width: 44, height: 44),
                  icon: const Icon(Icons.cloud_sync_rounded, color: Colors.white),
                  tooltip: 'Nox Account Sync',
                ),
              ],
            ),
          ),
          AnimatedBuilder(
            animation: widget.api,
            builder: (_, __) => Container(
              margin: const EdgeInsets.fromLTRB(18, 0, 18, 10),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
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
                      style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600),
                    ),
                  ),
                  TextButton(
                    onPressed: _reconnecting ? null : _reconnect,
                    child: Text(
                      _reconnecting ? '...' : 'Обновить',
                      style: const TextStyle(color: Colors.white70, fontSize: 12.5),
                    ),
                  ),
                ],
              ),
            ),
          ),
          SizedBox(
            height: 42,
            child: ListView(
              padding: const EdgeInsets.symmetric(horizontal: 18),
              scrollDirection: Axis.horizontal,
              children: [
                _segBtn('Любимые', 0),
                const SizedBox(width: 8),
                _segBtn('Скачанные', 1),
                const SizedBox(width: 8),
                _segBtn('Плейлисты', 2),
                const SizedBox(width: 8),
                _segBtn('История', 3),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Expanded(child: _buildTabBody()),
        ],
      ),
    );
  }

  Widget _buildTabBody() {
    if (_tab == 1) {
      return AnimatedBuilder(
        animation: widget.offline,
        builder: (_, __) {
          final items = widget.offline.downloads;
          if (items.isEmpty) {
            return const Center(
              child: Text(
                'Нет скачанных треков — нажми «Скачать» в плеере',
                style: TextStyle(color: Color(0xFF777788), fontSize: 13.5),
              ),
            );
          }
          final tracks = items.map((e) => e.track).toList();
          final mb = (widget.offline.totalBytes / (1024 * 1024)).toStringAsFixed(1);
          return ValueListenableBuilder<Track?>(
            valueListenable: widget.audio.currentTrack,
            builder: (_, cur, __) => ListView.builder(
              physics: const BouncingScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 140),
              itemCount: items.length + 1,
              itemBuilder: (_, idx) {
                if (idx == 0) {
                  return Padding(
                    padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
                    child: Text(
                      '${items.length} треков · $mb МБ (0 мс без интернета)',
                      style: const TextStyle(color: Color(0xFF8C8C9E), fontSize: 12.5),
                    ),
                  );
                }
                final e = items[idx - 1];
                return Dismissible(
                  key: ValueKey('off_${e.track.stableKey}'),
                  direction: DismissDirection.endToStart,
                  background: Container(
                    alignment: Alignment.centerRight,
                    padding: const EdgeInsets.only(right: 20),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFF5252).withValues(alpha: 0.25),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: const Icon(Icons.delete_rounded, color: Color(0xFFFF6B6B)),
                  ),
                  onDismissed: (_) => widget.offline.deleteDownload(e.track),
                  child: TrackTile(
                    track: e.track,
                    api: widget.api,
                    isCurrent: cur?.stableKey == e.track.stableKey,
                    isLiked: widget.storage.isLiked(e.track),
                    onTap: () => widget.audio.playQueue(tracks, idx - 1),
                    onLike: () => widget.storage.toggleLike(e.track),
                  ),
                );
              },
            ),
          );
        },
      );
    }

    if (_tab == 2) {
      return AnimatedBuilder(
        animation: widget.storage,
        builder: (_, __) {
          final pls = widget.storage.playlists;
          return ListView(
            physics: const BouncingScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(18, 4, 18, 140),
            children: [
              OutlinedButton.icon(
                onPressed: _openCreatePlaylistDialog,
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.white,
                  side: BorderSide(color: Colors.white.withValues(alpha: 0.22)),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  padding: const EdgeInsets.symmetric(vertical: 12),
                ),
                icon: const Icon(Icons.add_rounded),
                label: const Text('Создать плейлист', style: TextStyle(fontWeight: FontWeight.w700)),
              ),
              const SizedBox(height: 10),
              if (pls.isEmpty)
                const Padding(
                  padding: EdgeInsets.only(top: 32),
                  child: Center(
                    child: Text('Плейлистов пока нет', style: TextStyle(color: Color(0xFF777788))),
                  ),
                )
              else
                ...pls.map(
                  (pl) => Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    decoration: BoxDecoration(
                      color: const Color(0xFF14141E),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: ListTile(
                      leading: const Icon(Icons.queue_music_rounded, color: Colors.white70),
                      title: Text(pl.name, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
                      subtitle: Text('${pl.tracks.length} треков', style: const TextStyle(color: Colors.white54)),
                      trailing: const Icon(Icons.chevron_right_rounded, color: Colors.white38),
                      onTap: () => _openPlaylistSheet(pl),
                    ),
                  ),
                ),
            ],
          );
        },
      );
    }

    return AnimatedBuilder(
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
    );
  }

  Widget _segBtn(String label, int idx) {
    final sel = _tab == idx;
    return GestureDetector(
      onTap: () => setState(() => _tab = idx),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 8),
        decoration: BoxDecoration(
          color: sel ? Colors.white : Colors.white.withValues(alpha: 0.07),
          borderRadius: BorderRadius.circular(99),
        ),
        alignment: Alignment.center,
        child: Text(
          label,
          style: TextStyle(
            color: sel ? Colors.black : Colors.white70,
            fontSize: 13,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}
