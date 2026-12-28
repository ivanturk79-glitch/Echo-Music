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
import 'settings_sheet.dart';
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
        height: MediaQuery.of(context).size.height,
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

  void _openSettings() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => SettingsSheet(
        api: widget.api,
        audio: widget.audio,
        storage: widget.storage,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF000000),
      body: Stack(
        children: [
          // Фирменное двойное фоновое свечение (#bg) на чистом #000000
          Positioned.fill(
            child: AnimatedBuilder(
              animation: widget.storage,
              builder: (_, __) {
                if (widget.storage.oledMode) {
                  return const ColoredBox(color: Color(0xFF000000));
                }
                return ValueListenableBuilder<bool>(
                  valueListenable: widget.audio.isPlaying,
                  builder: (_, playing, __) => ValueListenableBuilder<Color>(
                    valueListenable: widget.audio.accentColor,
                    builder: (_, accent, __) => AnimatedOpacity(
                      opacity: playing ? 1.0 : 0.36,
                      duration: const Duration(milliseconds: 480),
                      curve: Curves.easeOutCubic,
                      child: Stack(
                        children: [
                          AnimatedContainer(
                            duration: const Duration(milliseconds: 650),
                            curve: Curves.easeOutCubic,
                            decoration: BoxDecoration(
                              color: const Color(0xFF000000),
                              gradient: RadialGradient(
                                center: const Alignment(0.0, -0.42),
                                radius: 0.92,
                                colors: [
                                  accent.withValues(alpha: _tab == 0 ? 0.38 : 0.24),
                                  accent.withValues(alpha: _tab == 0 ? 0.13 : 0.06),
                                  const Color(0xFF000000),
                                ],
                                stops: const [0.0, 0.44, 0.85],
                              ),
                            ),
                          ),
                          AnimatedContainer(
                            duration: const Duration(milliseconds: 700),
                            curve: Curves.easeOutCubic,
                            decoration: BoxDecoration(
                              gradient: RadialGradient(
                                center: const Alignment(0.75, 0.55),
                                radius: 0.85,
                                colors: [
                                  accent.withValues(alpha: _tab == 0 ? 0.17 : 0.09),
                                  Colors.transparent,
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),

          IndexedStack(
            index: _tab,
            children: [
              WaveScreen(
                api: widget.api,
                audio: widget.audio,
                storage: widget.storage,
                onOpenSettings: _openSettings,
                onOpenFullPlayer: _openFullPlayer,
              ),
              SearchScreen(
                api: widget.api,
                audio: widget.audio,
                storage: widget.storage,
              ),
              LibraryScreen(
                api: widget.api,
                audio: widget.audio,
                storage: widget.storage,
                offline: widget.offline,
                onOpenSettings: _openSettings,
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
                // Мини-плеер скрыт на вкладке «Волна» (как в index.html!)
                if (_tab != 0)
                  MiniPlayer(
                    audio: widget.audio,
                    api: widget.api,
                    onOpenFull: _openFullPlayer,
                  ),
                // Чистая чёрная нижняя панель Pure Obsidian (#nav)
                Container(
                  decoration: BoxDecoration(
                    color: const Color(0xEB000000),
                    border: Border(
                      top: BorderSide(color: Colors.white.withValues(alpha: 0.075)),
                    ),
                  ),
                  child: SafeArea(
                    top: false,
                    child: SizedBox(
                      height: 56,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceAround,
                        children: [
                          _navItem(
                            0,
                            _PulseWaveIcon(
                              color: _tab == 0 ? Colors.white : Colors.white.withValues(alpha: 0.40),
                            ),
                            'Волна',
                          ),
                          _navItem(
                            1,
                            Icon(
                              Icons.search_rounded,
                              color: _tab == 1 ? Colors.white : Colors.white.withValues(alpha: 0.40),
                              size: 22,
                            ),
                            'Поиск',
                          ),
                          _navItem(
                            2,
                            Icon(
                              Icons.library_music_outlined,
                              color: _tab == 2 ? Colors.white : Colors.white.withValues(alpha: 0.40),
                              size: 21,
                            ),
                            'Коллекция',
                          ),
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

  Widget _navItem(int idx, Widget icon, String label) {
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
              icon,
              const SizedBox(height: 3),
              Text(
                label,
                style: TextStyle(
                  color: active ? Colors.white : Colors.white.withValues(alpha: 0.40),
                  fontSize: 10.5,
                  fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Фирменная иконка пульса «Волна» (1-в-1 из index.html)
class _PulseWaveIcon extends StatelessWidget {
  final Color color;
  const _PulseWaveIcon({required this.color});

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: const Size(22, 22),
      painter: _PulseWavePainter(color),
    );
  }
}

class _PulseWavePainter extends CustomPainter {
  final Color color;
  _PulseWavePainter(this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = color
      ..strokeWidth = 1.8
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;

    final path = Path()
      ..moveTo(size.width * 0.12, size.height * 0.50)
      ..lineTo(size.width * 0.30, size.height * 0.50)
      ..lineTo(size.width * 0.42, size.height * 0.24)
      ..lineTo(size.width * 0.58, size.height * 0.76)
      ..lineTo(size.width * 0.70, size.height * 0.50)
      ..lineTo(size.width * 0.88, size.height * 0.50);

    canvas.drawPath(path, p);
  }

  @override
  bool shouldRepaint(_PulseWavePainter old) => old.color != color;
}
