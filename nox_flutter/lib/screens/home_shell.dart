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
      backgroundColor: const Color(0xFF050508),
      body: Stack(
        children: [
          // Фирменное мягкое свечение фона от цвета обложки (#bg)
          Positioned.fill(
            child: ValueListenableBuilder<Color>(
              valueListenable: widget.audio.accentColor,
              builder: (_, accent, __) => AnimatedContainer(
                duration: const Duration(milliseconds: 600),
                curve: Curves.easeOutCubic,
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    center: const Alignment(0, -0.45),
                    radius: 0.95,
                    colors: [
                      accent.withValues(alpha: _tab == 0 ? 0.34 : 0.20),
                      const Color(0xFF050508),
                    ],
                  ),
                ),
              ),
            ),
          ),

          IndexedStack(
            index: _tab,
            children: [
              WaveScreen(
                api: widget.api,
                audio: widget.audio,
                storage: widget.storage,
                onGoSearch: () => setState(() => _tab = 1),
                onGoLibrary: () => setState(() => _tab = 2),
                onOpenFullPlayer: _openFullPlayer,
              ),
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
                // Мини-плеер скрыт на вкладке «Волна» (как в нашем index.html!)
                if (_tab != 0)
                  MiniPlayer(
                    audio: widget.audio,
                    api: widget.api,
                    onOpenFull: _openFullPlayer,
                  ),
                // Чистая минималистичная нижняя навигация #050508 как в index.html
                Container(
                  decoration: BoxDecoration(
                    color: const Color(0xFA050508),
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
        onTap: () {
          if (_tab != idx) HapticFeedback.selectionClick();
          setState(() => _tab = idx);
        },
        child: SizedBox(
          height: 56,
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
      ),
    );
  }
}
