import 'dart:async';
import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'screens/home_shell.dart';
import 'services/audio_handler.dart';
import 'services/lyrics_service.dart';
import 'services/nox_api.dart';
import 'services/offline_service.dart';
import 'services/storage_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.light,
    systemNavigationBarColor: Color(0xFF000000),
    systemNavigationBarIconBrightness: Brightness.light,
  ));

  final api = NoxApi();
  final storage = StorageService();
  final offline = OfflineService(api: api);
  final lyrics = LyricsService(api: api);
  await Future.wait([storage.init(), offline.init()]);

  // Подключаемся к серверу в фоне (не блокируем первый кадр!)
  unawaited(api.init());

  NoxAudioHandler audioHandler;
  try {
    audioHandler = await AudioService.init<NoxAudioHandler>(
      builder: () => NoxAudioHandler(api: api, storage: storage, offline: offline),
      config: const AudioServiceConfig(
        androidNotificationChannelId: 'com.nox.flutter.channel.audio',
        androidNotificationChannelName: 'Nox',
        androidNotificationOngoing: true,
        androidStopForegroundOnPause: true,
      ),
    );
  } catch (_) {
    audioHandler = NoxAudioHandler(api: api, storage: storage, offline: offline);
  }

  runApp(NoxFlutterApp(
    api: api,
    audio: audioHandler,
    storage: storage,
    offline: offline,
    lyrics: lyrics,
  ));
}

class NoxFlutterApp extends StatelessWidget {
  final NoxApi api;
  final NoxAudioHandler audio;
  final StorageService storage;
  final OfflineService offline;
  final LyricsService lyrics;

  const NoxFlutterApp({
    super.key,
    required this.api,
    required this.audio,
    required this.storage,
    required this.offline,
    required this.lyrics,
  });

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Nox',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark(useMaterial3: true).copyWith(
        scaffoldBackgroundColor: const Color(0xFF000000),
        colorScheme: const ColorScheme.dark(
          primary: Colors.white,
          surface: Color(0xFF09090C),
        ),
      ),
      home: _NoxSplashGate(
        child: HomeShell(
          api: api,
          audio: audio,
          storage: storage,
          offline: offline,
          lyrics: lyrics,
        ),
      ),
    );
  }
}

/// Фирменный сплэш-экран #noxSplash (3 белые вертикальные полоски + NOX на чистом #000000)
class _NoxSplashGate extends StatefulWidget {
  final Widget child;
  const _NoxSplashGate({required this.child});

  @override
  State<_NoxSplashGate> createState() => _NoxSplashGateState();
}

class _NoxSplashGateState extends State<_NoxSplashGate> {
  bool _fading = false;
  bool _gone = false;

  @override
  void initState() {
    super.initState();
    Future.delayed(const Duration(milliseconds: 420), () {
      if (!mounted) return;
      setState(() => _fading = true);
      Future.delayed(const Duration(milliseconds: 340), () {
        if (mounted) setState(() => _gone = true);
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        widget.child,
        if (!_gone)
          Positioned.fill(
            child: IgnorePointer(
              ignoring: _fading,
              child: AnimatedOpacity(
                opacity: _fading ? 0.0 : 1.0,
                duration: const Duration(milliseconds: 320),
                curve: Curves.easeOutCubic,
                child: ColoredBox(
                  color: const Color(0xFF000000),
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            _bar(26),
                            const SizedBox(width: 9),
                            _bar(46),
                            const SizedBox(width: 9),
                            _bar(34),
                          ],
                        ),
                        const SizedBox(height: 18),
                        const Text(
                          'NOX',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 20,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 7.0,
                            decoration: TextDecoration.none,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _bar(double h) => Container(
        width: 9,
        height: h,
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(99),
        ),
      );
}
