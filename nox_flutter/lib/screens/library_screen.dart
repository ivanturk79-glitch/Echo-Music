import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
  final VoidCallback onOpenSettings;

  const LibraryScreen({
    super.key,
    required this.api,
    required this.audio,
    required this.storage,
    required this.offline,
    required this.onOpenSettings,
  });

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  String _section = 'all'; // all | liked | pls | ars
  String _sort = 'recent'; // recent | title | artist
  final TextEditingController _filterCtrl = TextEditingController();
  String _filter = '';

  @override
  void dispose() {
    _filterCtrl.dispose();
    super.dispose();
  }

  void _toast(String msg) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(msg),
          behavior: SnackBarBehavior.floating,
          backgroundColor: const Color(0xFF16161C),
        ),
      );
  }

  String _pluralTracks(int n) {
    final mod10 = n % 10;
    final mod100 = n % 100;
    if (mod10 == 1 && mod100 != 11) return '$n трек';
    if (mod10 >= 2 && mod10 <= 4 && (mod100 < 12 || mod100 > 14)) return '$n трека';
    return '$n треков';
  }

  void _openCreatePlaylistDialog() {
    final ctrl = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF111116),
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
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.white,
              foregroundColor: Colors.black,
            ),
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

  void _openTrackListSheet(String title, List<Track> list, {bool allowDeleteOffline = false}) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF09090C),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (_) => SizedBox(
        height: MediaQuery.of(context).size.height * 0.82,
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
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded, color: Colors.white60),
                  ),
                ],
              ),
            ),
            Expanded(
              child: list.isEmpty
                  ? const Center(
                      child: Text('Пока пусто', style: TextStyle(color: Colors.white54)),
                    )
                  : ValueListenableBuilder<Track?>(
                      valueListenable: widget.audio.currentTrack,
                      builder: (_, cur, __) => ListView.builder(
                        physics: const BouncingScrollPhysics(),
                        padding: const EdgeInsets.fromLTRB(12, 0, 12, 24),
                        itemCount: list.length,
                        itemBuilder: (_, i) {
                          final t = list[i];
                          final tile = TrackTile(
                            track: t,
                            api: widget.api,
                            isCurrent: cur?.stableKey == t.stableKey,
                            isLiked: widget.storage.isLiked(t),
                            onTap: () => widget.audio.playQueue(list, i),
                            onLike: () => widget.storage.toggleLike(t),
                          );
                          if (!allowDeleteOffline) return tile;
                          return Dismissible(
                            key: ValueKey('off_s_${t.stableKey}'),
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
                            onDismissed: (_) => widget.offline.deleteDownload(t),
                            child: tile,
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

  void _openStatsSheet() {
    final hist = widget.storage.history;
    final counts = <String, int>{};
    int totalSec = 0;
    for (final t in hist) {
      counts[t.artist] = (counts[t.artist] ?? 0) + 1;
      totalSec += t.duration > 0 ? t.duration : 195;
    }
    final topArtists = counts.entries.toList()..sort((a, b) => b.value.compareTo(a.value));

    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF09090C),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (_) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 14, 22, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.white24,
                    borderRadius: BorderRadius.circular(99),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              const Text(
                'Твои итоги',
                style: TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              Text(
                'Прослушано: ${hist.length} треков · ~${(totalSec / 60).round()} мин · Любимых: ${widget.storage.liked.length}',
                style: TextStyle(color: Colors.white.withValues(alpha: 0.58), fontSize: 13.5),
              ),
              const SizedBox(height: 16),
              if (topArtists.isEmpty)
                Text(
                  'Откроется после первых прослушиваний',
                  style: TextStyle(color: Colors.white.withValues(alpha: 0.45)),
                )
              else
                ...topArtists.take(5).map(
                      (e) => Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Text(
                                e.key,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            Text(
                              '${e.value}×',
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.54),
                                fontSize: 13.5,
                                fontFeatures: const [FontFeature.tabularFigures()],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
            ],
          ),
        ),
      ),
    );
  }

  void _openPlaylistSheet(UserPlaylist pl) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF09090C),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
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
                      style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w700),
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

  List<Track> _filteredLiked() {
    var list = List<Track>.from(widget.storage.liked);
    if (_filter.trim().isNotEmpty) {
      final q = _filter.trim().toLowerCase();
      list = list
          .where((t) => t.title.toLowerCase().contains(q) || t.artist.toLowerCase().contains(q))
          .toList();
    }
    if (_sort == 'title') {
      list.sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
    } else if (_sort == 'artist') {
      list.sort((a, b) => a.artist.toLowerCase().compareTo(b.artist.toLowerCase()));
    }
    return list;
  }

  Widget _accentChip({
    required String label,
    required bool selected,
    required Color accent,
    required VoidCallback onTap,
    bool compact = false,
  }) {
    return GestureDetector(
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: Container(
        padding: EdgeInsets.symmetric(
          horizontal: compact ? 12 : 15,
          vertical: compact ? 6 : 8,
        ),
        decoration: BoxDecoration(
          color: selected ? accent.withValues(alpha: 0.24) : Colors.white.withValues(alpha: 0.04),
          borderRadius: BorderRadius.circular(99),
          border: Border.all(
            color: selected ? accent.withValues(alpha: 0.54) : Colors.white.withValues(alpha: 0.10),
          ),
        ),
        alignment: Alignment.center,
        child: Text(
          label,
          style: TextStyle(
            color: selected ? Colors.white : Colors.white.withValues(alpha: 0.58),
            fontSize: compact ? 12 : 13,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
          ),
        ),
      ),
    );
  }

  Widget _hubCard({
    required String title,
    required String subtitle,
    required IconData icon,
    required Color tint,
    required List<Color> iconGrad,
    required bool isEmpty,
    required VoidCallback onTap,
    required VoidCallback onPlay,
  }) {
    return Expanded(
      child: GestureDetector(
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [tint.withValues(alpha: 0.18), const Color(0xFF0D0D10)],
              stops: const [0.0, 0.72],
            ),
            border: Border.all(color: Colors.white.withValues(alpha: 0.09)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(10),
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: iconGrad,
                      ),
                    ),
                    alignment: Alignment.center,
                    child: Icon(icon, color: Colors.white, size: 20),
                  ),
                  GestureDetector(
                    onTap: () {
                      HapticFeedback.lightImpact();
                      onPlay();
                    },
                    child: Opacity(
                      opacity: isEmpty ? 0.32 : 1.0,
                      child: Container(
                        width: 34,
                        height: 34,
                        decoration: const BoxDecoration(
                          color: Colors.white,
                          shape: BoxShape.circle,
                        ),
                        alignment: Alignment.center,
                        child: const Icon(Icons.play_arrow_rounded, color: Colors.black, size: 20),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 15.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.52),
                  fontSize: 12,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Color>(
      valueListenable: widget.audio.accentColor,
      builder: (_, accent, __) => AnimatedBuilder(
        animation: Listenable.merge([widget.storage, widget.offline]),
        builder: (_, __) {
          final likedAll = widget.storage.liked;
          final likedFiltered = _filteredLiked();
          final downloads = widget.offline.downloads;
          final pls = widget.storage.playlists;
          final hist = widget.storage.history;

          // Уникальные артисты из избранного
          final artistMap = <String, Track>{};
          for (final t in likedAll) {
            artistMap.putIfAbsent(t.artist, () => t);
          }
          final favArtists = artistMap.values.toList();

          return SafeArea(
            bottom: false,
            child: ListView(
              physics: const BouncingScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 150),
              children: [
                // Шапка: Коллекция + Синк + Настройки
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      'Коллекция',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 28,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.7,
                      ),
                    ),
                    Row(
                      children: [
                        IconButton(
                          onPressed: () {
                            HapticFeedback.selectionClick();
                            widget.onOpenSettings();
                          },
                          constraints: const BoxConstraints.tightFor(width: 40, height: 40),
                          icon: Icon(
                            Icons.swap_horiz_rounded,
                            color: Colors.white.withValues(alpha: 0.70),
                            size: 22,
                          ),
                        ),
                        IconButton(
                          onPressed: () {
                            HapticFeedback.selectionClick();
                            widget.onOpenSettings();
                          },
                          constraints: const BoxConstraints.tightFor(width: 40, height: 40),
                          icon: Icon(
                            Icons.settings_outlined,
                            color: Colors.white.withValues(alpha: 0.70),
                            size: 22,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 14),

                // 2 фирменные Hub-карточки (Мне нравится + Скачанные)
                Row(
                  children: [
                    _hubCard(
                      title: 'Мне нравится',
                      subtitle: _pluralTracks(likedAll.length),
                      icon: Icons.favorite_rounded,
                      tint: const Color(0xFFFF6B8B),
                      iconGrad: const [Color(0xFFFF6B8B), Color(0xFF3A1230)],
                      isEmpty: likedAll.isEmpty,
                      onTap: () => _openTrackListSheet('Мне нравится', likedAll),
                      onPlay: () {
                        if (likedAll.isNotEmpty) {
                          widget.audio.playQueue(likedAll, 0);
                        } else {
                          _toast('Добавь треки в «Мне нравится»');
                        }
                      },
                    ),
                    const SizedBox(width: 10),
                    _hubCard(
                      title: 'Скачанные',
                      subtitle: '${_pluralTracks(downloads.length)} · оффлайн',
                      icon: Icons.download_rounded,
                      tint: const Color(0xFF5EA8FF),
                      iconGrad: const [Color(0xFF5EA8FF), Color(0xFF132A4A)],
                      isEmpty: downloads.isEmpty,
                      onTap: () => _openTrackListSheet(
                        'Скачанные',
                        downloads.map((e) => e.track).toList(),
                        allowDeleteOffline: true,
                      ),
                      onPlay: () {
                        if (downloads.isNotEmpty) {
                          widget.audio.playQueue(downloads.map((e) => e.track).toList(), 0);
                        } else {
                          _toast('Нет скачанных треков');
                        }
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 10),

                // Твои итоги + История
                Row(
                  children: [
                    Expanded(
                      child: GestureDetector(
                        onTap: () {
                          HapticFeedback.selectionClick();
                          _openStatsSheet();
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 13),
                          decoration: BoxDecoration(
                            color: const Color(0xFF0D0D10),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: Colors.white.withValues(alpha: 0.07)),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Text(
                                      'Твои итоги',
                                      style: TextStyle(
                                        color: Colors.white,
                                        fontSize: 15,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      hist.isEmpty
                                          ? 'Откроется после первых треков'
                                          : '${_pluralTracks(hist.length)} в истории',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: Colors.white.withValues(alpha: 0.52),
                                        fontSize: 12.5,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Icon(Icons.chevron_right_rounded, color: Colors.white.withValues(alpha: 0.5)),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    GestureDetector(
                      onTap: () {
                        HapticFeedback.selectionClick();
                        _openTrackListSheet('История', hist);
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 13),
                        decoration: BoxDecoration(
                          color: const Color(0xFF0D0D10),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: Colors.white.withValues(alpha: 0.07)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'История',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Недавнее',
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.52),
                                fontSize: 12.5,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),

                // Чипы разделов (цвета обложки + фейд правого края!)
                ShaderMask(
                  shaderCallback: (bounds) => const LinearGradient(
                    begin: Alignment.centerLeft,
                    end: Alignment.centerRight,
                    colors: [Colors.white, Colors.white, Colors.transparent],
                    stops: [0.0, 0.90, 1.0],
                  ).createShader(bounds),
                  blendMode: BlendMode.dstIn,
                  child: SizedBox(
                    height: 36,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      children: [
                        _accentChip(
                          label: 'Всё',
                          selected: _section == 'all',
                          accent: accent,
                          onTap: () => setState(() => _section = 'all'),
                        ),
                        const SizedBox(width: 8),
                        _accentChip(
                          label: 'Избранное',
                          selected: _section == 'liked',
                          accent: accent,
                          onTap: () => setState(() => _section = 'liked'),
                        ),
                        const SizedBox(width: 8),
                        _accentChip(
                          label: 'Плейлисты',
                          selected: _section == 'pls',
                          accent: accent,
                          onTap: () => setState(() => _section = 'pls'),
                        ),
                        const SizedBox(width: 8),
                        _accentChip(
                          label: 'Артисты',
                          selected: _section == 'ars',
                          accent: accent,
                          onTap: () => setState(() => _section = 'ars'),
                        ),
                      ],
                    ),
                  ),
                ),

                // Секция Избранное + Поиск в коллекции + Сортировка
                if (_section == 'all' || _section == 'liked') ...[
                  const SizedBox(height: 12),
                  TextField(
                    controller: _filterCtrl,
                    onChanged: (v) => setState(() => _filter = v),
                    style: const TextStyle(color: Colors.white, fontSize: 14),
                    decoration: InputDecoration(
                      hintText: 'Поиск в коллекции…',
                      hintStyle: TextStyle(color: Colors.white.withValues(alpha: 0.42)),
                      filled: true,
                      fillColor: Colors.white.withValues(alpha: 0.05),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide(color: accent.withValues(alpha: 0.50)),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      _accentChip(
                        label: 'Недавние',
                        selected: _sort == 'recent',
                        accent: accent,
                        compact: true,
                        onTap: () => setState(() => _sort = 'recent'),
                      ),
                      _accentChip(
                        label: 'А→Я Название',
                        selected: _sort == 'title',
                        accent: accent,
                        compact: true,
                        onTap: () => setState(() => _sort = 'title'),
                      ),
                      _accentChip(
                        label: 'А→Я Артист',
                        selected: _sort == 'artist',
                        accent: accent,
                        compact: true,
                        onTap: () => setState(() => _sort = 'artist'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  if (likedFiltered.isNotEmpty)
                    ValueListenableBuilder<Track?>(
                      valueListenable: widget.audio.currentTrack,
                      builder: (_, cur, __) => Column(
                        children: [
                          for (int i = 0; i < likedFiltered.length; i++)
                            TrackTile(
                              track: likedFiltered[i],
                              api: widget.api,
                              isCurrent: cur?.stableKey == likedFiltered[i].stableKey,
                              isLiked: true,
                              onTap: () => widget.audio.playQueue(likedFiltered, i),
                              onLike: () => widget.storage.toggleLike(likedFiltered[i]),
                            ),
                        ],
                      ),
                    )
                  else if (_section == 'liked')
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 28),
                      child: Center(
                        child: Text(
                          _filter.isNotEmpty ? 'Ничего не найдено' : 'Пока нет любимых треков',
                          style: TextStyle(color: Colors.white.withValues(alpha: 0.45)),
                        ),
                      ),
                    ),
                ],

                // Секция Плейлисты (сетка 2 колонки + карточка создания)
                if (_section == 'all' || _section == 'pls') ...[
                  const SizedBox(height: 22),
                  const Text(
                    'Плейлисты',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                      letterSpacing: -0.3,
                    ),
                  ),
                  const SizedBox(height: 12),
                  GridView.count(
                    crossAxisCount: 2,
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    mainAxisSpacing: 12,
                    crossAxisSpacing: 12,
                    childAspectRatio: 0.78,
                    children: [
                      for (final pl in pls) _playlistCard(pl),
                      GestureDetector(
                        onTap: () {
                          HapticFeedback.selectionClick();
                          _openCreatePlaylistDialog();
                        },
                        child: Container(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.14),
                            ),
                          ),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(Icons.add_rounded, color: Colors.white.withValues(alpha: 0.56), size: 30),
                              const SizedBox(height: 6),
                              Text(
                                'Новый плейлист',
                                style: TextStyle(
                                  color: Colors.white.withValues(alpha: 0.56),
                                  fontSize: 13,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ],

                // Секция Любимые исполнители
                if ((_section == 'all' || _section == 'ars') && favArtists.isNotEmpty) ...[
                  const SizedBox(height: 24),
                  const Text(
                    'Любимые исполнители',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                      letterSpacing: -0.3,
                    ),
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    height: 124,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      physics: const BouncingScrollPhysics(),
                      itemCount: favArtists.length,
                      separatorBuilder: (_, __) => const SizedBox(width: 14),
                      itemBuilder: (_, i) {
                        final t = favArtists[i];
                        return GestureDetector(
                          onTap: () {
                            final byArt = likedAll.where((x) => x.artist == t.artist).toList();
                            if (byArt.isNotEmpty) widget.audio.playQueue(byArt, 0);
                          },
                          child: SizedBox(
                            width: 92,
                            child: Column(
                              children: [
                                NoxCover(
                                  rawUrl: t.cover,
                                  fallbackLetter: t.artist,
                                  size: 92,
                                  radius: 46,
                                  api: widget.api,
                                ),
                                const SizedBox(height: 7),
                                Text(
                                  t.artist,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 13,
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
                ],
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _playlistCard(UserPlaylist pl) {
    final covers = pl.tracks.take(4).toList();
    return GestureDetector(
      onTap: () {
        HapticFeedback.selectionClick();
        _openPlaylistSheet(pl);
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: Container(
                width: double.infinity,
                color: Colors.white.withValues(alpha: 0.04),
                child: covers.isEmpty
                    ? const Center(
                        child: Icon(Icons.queue_music_rounded, color: Colors.white38, size: 36),
                      )
                    : covers.length < 4
                        ? NoxCover(
                            rawUrl: covers.first.cover,
                            fallbackLetter: pl.name,
                            size: 160,
                            radius: 14,
                            api: widget.api,
                          )
                        : GridView.count(
                            crossAxisCount: 2,
                            physics: const NeverScrollableScrollPhysics(),
                            mainAxisSpacing: 1.5,
                            crossAxisSpacing: 1.5,
                            children: covers
                                .map(
                                  (c) => NoxCover(
                                    rawUrl: c.cover,
                                    fallbackLetter: c.title,
                                    size: 80,
                                    radius: 0,
                                    api: widget.api,
                                  ),
                                )
                                .toList(),
                          ),
              ),
            ),
          ),
          const SizedBox(height: 7),
          Text(
            pl.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 14,
              fontWeight: FontWeight.w600,
            ),
          ),
          Text(
            _pluralTracks(pl.tracks.length),
            style: TextStyle(color: Colors.white.withValues(alpha: 0.50), fontSize: 12),
          ),
        ],
      ),
    );
  }
}
