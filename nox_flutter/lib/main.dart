import 'dart:async';
import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'screens/nox_webview_screen.dart';
import 'services/local_www_server.dart';
import 'services/vpn_probe_service.dart';
import 'services/web_audio_bridge.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    final view = WidgetsBinding.instance.platformDispatcher.views.firstOrNull;
    final shortest = view != null ? (view.physicalSize.shortestSide / view.devicePixelRatio) : 400.0;
    if (shortest < 600) {
      await SystemChrome.setPreferredOrientations(const <DeviceOrientation>[
        DeviceOrientation.portraitUp,
      ]);
    }
  } catch (_) {}
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.light,
    systemNavigationBarColor: Color(0xFF000000),
    systemNavigationBarIconBrightness: Brightness.light,
  ));

  final wwwServer = LocalWwwServer();
  await wwwServer.start();

  final vpnProbe = VpnProbeService();

  WebAudioBridgeHandler audioHandler;
  try {
    audioHandler = await AudioService.init<WebAudioBridgeHandler>(
      builder: () => WebAudioBridgeHandler(wwwServer: wwwServer),
      config: const AudioServiceConfig(
        androidNotificationChannelId: 'com.nox.flutter.channel.audio',
        androidNotificationChannelName: 'Nox',
        androidNotificationIcon: 'mipmap/ic_launcher',
        androidShowNotificationBadge: false,
        androidNotificationOngoing: false,
        androidStopForegroundOnPause: false,
      ),
    );
  } catch (_) {
    audioHandler = WebAudioBridgeHandler(wwwServer: wwwServer);
  }

  runApp(NoxHybridApp(
    server: wwwServer,
    audio: audioHandler,
    vpnProbe: vpnProbe,
  ));
}

class NoxHybridApp extends StatelessWidget {
  final LocalWwwServer server;
  final WebAudioBridgeHandler audio;
  final VpnProbeService vpnProbe;

  const NoxHybridApp({
    super.key,
    required this.server,
    required this.audio,
    required this.vpnProbe,
  });

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Nox',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark(useMaterial3: true).copyWith(
        scaffoldBackgroundColor: const Color(0xFF000000),
      ),
      home: NoxWebViewScreen(
        server: server,
        audio: audio,
        vpnProbe: vpnProbe,
      ),
    );
  }
}
