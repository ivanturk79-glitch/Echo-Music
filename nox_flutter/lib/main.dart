import 'dart:async';
import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'screens/home_shell.dart';
import 'services/audio_handler.dart';
import 'services/nox_api.dart';
import 'services/storage_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.light,
    systemNavigationBarColor: Color(0xFF0B0B10),
    systemNavigationBarIconBrightness: Brightness.light,
  ));

  final api = NoxApi();
  final storage = StorageService();
  await storage.init();

  // Подключаемся к серверу в фоне (не блокируем первый кадр!)
  unawaited(api.init());

  NoxAudioHandler audioHandler;
  try {
    audioHandler = await AudioService.init<NoxAudioHandler>(
      builder: () => NoxAudioHandler(api: api, storage: storage),
      config: const AudioServiceConfig(
        androidNotificationChannelId: 'com.nox.flutter.channel.audio',
        androidNotificationChannelName: 'Nox Music',
        androidNotificationOngoing: true,
        androidStopForegroundOnPause: true,
      ),
    );
  } catch (_) {
    // Безопасный фоллбэк: даже если системный AudioService недоступен, плеер всё равно запускается!
    audioHandler = NoxAudioHandler(api: api, storage: storage);
  }

  runApp(NoxFlutterApp(api: api, audio: audioHandler, storage: storage));
}

class NoxFlutterApp extends StatelessWidget {
  final NoxApi api;
  final NoxAudioHandler audio;
  final StorageService storage;

  const NoxFlutterApp({
    super.key,
    required this.api,
    required this.audio,
    required this.storage,
  });

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Nox',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark(useMaterial3: true).copyWith(
        scaffoldBackgroundColor: const Color(0xFF06060A),
        colorScheme: const ColorScheme.dark(
          primary: Color(0xFFF6BE63),
          surface: Color(0xFF101018),
        ),
      ),
      home: HomeShell(api: api, audio: audio, storage: storage),
    );
  }
}
