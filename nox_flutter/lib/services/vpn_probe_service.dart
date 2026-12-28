import 'dart:async';
import 'package:http/http.dart' as http;

class NoxNetEnv {
  final bool localServer;
  final bool vpnOn;

  const NoxNetEnv({
    required this.localServer,
    required this.vpnOn,
  });

  Map<String, dynamic> toJson() => {
        'localServer': localServer,
        'vpnOn': vpnOn,
      };
}

/// Умная авто-проверка сети (<1.2с):
/// 1. Локальный Termux сервер на 127.0.0.1:8080 (5мс на Android).
/// 2. Наличие активного VPN (прямой доступ к YouTube 204 / SoundCloud без таймаута).
class VpnProbeService {
  final http.Client _client = http.Client();
  bool _disposed = false;

  Future<NoxNetEnv> probe() async {
    if (_disposed) {
      return const NoxNetEnv(localServer: false, vpnOn: false);
    }
    final results = await Future.wait<bool>([
      _probeLocalTermux(),
      _probeVpnDirect(),
    ]);
    return NoxNetEnv(
      localServer: results[0],
      vpnOn: results[1],
    );
  }

  Future<bool> _probeLocalTermux() async {
    try {
      final r = await _client
          .get(Uri.parse('http://127.0.0.1:8080/api/health'))
          .timeout(const Duration(milliseconds: 450));
      return r.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  Future<bool> _probeVpnDirect() async {
    // Проверяем напрямую YouTube 204 — в РФ без VPN он либо висит, либо режется DPI.
    // С VPN отвечает 204 за 120-500мс!
    try {
      final r = await _client
          .get(
            Uri.parse('https://www.youtube.com/generate_204'),
            headers: const {'User-Agent': 'Mozilla/5.0'},
          )
          .timeout(const Duration(milliseconds: 1200));
      if (r.statusCode == 204 || r.statusCode == 200) return true;
    } catch (_) {}

    // Запасная проверка SoundCloud
    try {
      final r = await _client
          .head(
            Uri.parse('https://soundcloud.com/'),
            headers: const {'User-Agent': 'Mozilla/5.0'},
          )
          .timeout(const Duration(milliseconds: 1100));
      return r.statusCode >= 200 && r.statusCode < 400;
    } catch (_) {
      return false;
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _client.close();
  }
}
