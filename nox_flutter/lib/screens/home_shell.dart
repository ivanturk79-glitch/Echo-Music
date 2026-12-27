import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../services/audio_handler.dart';
import '../services/lyrics_service.dart';
import '../services/nox_api.dart';
import '../services/offline_service.dart';
import '../services/storage_service.dart';
import '../widgets/mini_player.dart';
import 'full_player_sheet.dart';
import 'library_screen.dart';
import 'search_screen.dart';
import 'wave_screen.dart';

class HomeShell extends StatefulWidget {
  final NoxApi api;
  final NoxAudioHandler audio;
  final StorageService storage;
  final OfflineService offline;
  final LyricsService lyrics;

  const HomeShell({
    super.key,
    required this.api,
    required this.audio,
    required this.storage,
    required this.offline,
    required this.lyrics,
  });

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _tab = 0;

  void _openFullPlayer() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => SizedBox(
        height: MediaQuery.of(context).size.height * 0.94,
        child: FullPlayerSheet(
          audio: widget.audio,
          api: widget.api,
          storage: widget.storage,
          offline: widget.offline,
          lyrics: widget.lyrics,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF06060A),
      body: Stack(
        children: [
          IndexedStack(
            index: _tab,
            children: [
              WaveScreen(api: widget.api, audio: widget.audio, storage: widget.storage),
              SearchScreen(api: widget.api, audio: widget.audio, storage: widget.storage),
              LibraryScreen(
                api: widget.api,
                audio: widget.audio,
                storage: widget.storage,
                offline: widget.offline,
              ),
            ],
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                MiniPlayer(
                  audio: widget.audio,
                  api: widget.api,
                  onOpenFull: _openFullPlayer,
                ),
                SafeArea(
                  top: false,
                  child: Container(
                    margin: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                    height: 58,
                    decoration: BoxDecoration(
                      color: const Color(0xF5111118),
                      borderRadius: BorderRadius.circular(24),
                      border: Border.all(color: Colors.white.withValues(alpha: 0.11)),
                      boxShadow: const [
                        BoxShadow(
                          color: Color(0x80000000),
                          blurRadius: 20,
                          offset: Offset(0, 6),
                        ),
                      ],
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceAround,
                      children: [
                        _navItem(0, Icons.graphic_eq_rounded, 'Волна'),
                        _navItem(1, Icons.search_rounded, 'Поиск'),
                        _navItem(2, Icons.library_music_rounded, 'Коллекция'),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _navItem(int idx, IconData icon, String label) {
    final active = _tab == idx;
    return Expanded(
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: () {
          if (_tab != idx) HapticFeedback.selectionClick();
          setState(() => _tab = idx);
        },
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, color: active ? Colors.white : Colors.white38, size: 23),
            const SizedBox(height: 3),
            Text(
              label,
              style: TextStyle(
                color: active ? Colors.white : Colors.white38,
                fontSize: 11,
                fontWeight: active ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
