import 'package:flutter/material.dart';
import '../services/audio_handler.dart';
import '../services/nox_api.dart';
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

  const HomeShell({
    super.key,
    required this.api,
    required this.audio,
    required this.storage,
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
              LibraryScreen(api: widget.api, audio: widget.audio, storage: widget.storage),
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
                Container(
                  decoration: BoxDecoration(
                    color: const Color(0xF50B0B10),
                    border: Border(
                      top: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
                    ),
                  ),
                  child: SafeArea(
                    top: false,
                    child: SizedBox(
                      height: 60,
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
        onTap: () => setState(() => _tab = idx),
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
