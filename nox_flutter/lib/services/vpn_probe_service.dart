import 'dart:async';
import 'package:http/http.dart' as http;

class NoxNetEnv {
  final bool localServer;
  final bool vpnOn;
  final String bestTunnelBase;

  const NoxNetEnv({
    required this.localServer,
    required this.vpnOn,
    required this.bestTunnelBase,
  });

  Map<String, dynamic> toJson() => {
        'localServer': localServer,
        'vpnOn': vpnOn,
        'bestTunnelBase': bestTunnelBase,
      };
}

/// Умная авто-проверка сети (<1.8с):
/// 1. Локальный Termux сервер на 127.0.0.1:8080 (5мс на Android).
/// 2. Наличие активного VPN (прямой доступ к YouTube 204 / SoundCloud без таймаута).
/// 3. Параллельная гонка RU-туннелей (Tuna Free vs CloudPub) — выбирает самый быстрый живой!
class VpnProbeService {
  static const String tunaBase = 'https://silent-lynx-9669.a.tuna.free';
  static const String cloudPubBase = 'https://jointly-endorsing-grison.cloudpub.ru';

  final http.Client _client = http.Client();
  bool _disposed = false;
  Future<NoxNetEnv>? _inFlight;

  Future<NoxNetEnv> probe() {
    if (_disposed) {
      return Future.value(const NoxNetEnv(localServer: false, vpnOn: false, bestTunnelBase: tunaBase));
    }
    return _inFlight ??= _runProbe().whenComplete(() => _inFlight = null);
  }

  Future<NoxNetEnv> _runProbe() async {
    final localFut = _probeLocalTermux();
    final vpnFut = _probeVpnDirect();
    final tunaMsFut = _probeTunnelMs(tunaBase);
    final cpMsFut = _probeTunnelMs(cloudPubBase);

    final localOk = await localFut;
    final vpnOn = await vpnFut;
    final tunaMs = await tunaMsFut;
    final cpMs = await cpMsFut;

    String best = tunaBase;
    if (cpMs >= 0 && (tunaMs < 0 || cpMs < tunaMs)) {
      best = cloudPubBase;
    }

    return NoxNetEnv(
      localServer: localOk,
      vpnOn: vpnOn,
      bestTunnelBase: best,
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

  Future<int> _probeTunnelMs(String base) async {
    final sw = Stopwatch()..start();
    try {
      final hdrs = <String, String>{'User-Agent': 'NoxProbe/3.4'};
      if (base.contains('tuna.free') || base.contains('tuna.am')) {
        hdrs['X-Tuna-Skip-Browser-Warning'] = 'true';
      }
      final r = await _client
          .get(Uri.parse('$base/api/health'), headers: hdrs)
          .timeout(const Duration(milliseconds: 1800));
      sw.stop();
      final ct = (r.headers['content-type'] ?? '').toLowerCase();
      if (r.statusCode == 200 && ct.contains('application/json')) {
        return sw.elapsedMilliseconds;
      }
    } catch (_) {}
    return -1;
  }

  Future<bool> probeVpnFast() {
    if (_disposed) return Future.value(false);
    return _probeVpnDirect();
  }

  Future<bool> _probeVpnDirect() {
    final winner = Completer<bool>();
    var remaining = 2;

    void onDone(bool ok) {
      if (ok && !winner.isCompleted) {
        winner.complete(true);
      }
      remaining--;
      if (remaining == 0 && !winner.isCompleted) {
        winner.complete(false);
      }
    }

    unawaited(_client
        .get(
          Uri.parse('https://www.youtube.com/generate_204'),
          headers: const {'User-Agent': 'Mozilla/5.0'},
        )
        .timeout(const Duration(milliseconds: 1200))
        .then((r) => onDone(r.statusCode == 204 || r.statusCode == 200))
        .catchError((_) => onDone(false)));

    unawaited(_client
        .head(
          Uri.parse('https://soundcloud.com/'),
          headers: const {'User-Agent': 'Mozilla/5.0'},
        )
        .timeout(const Duration(milliseconds: 1200))
        .then((r) => onDone(r.statusCode >= 200 && r.statusCode < 400))
        .catchError((_) => onDone(false)));

    return winner.future;
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _client.close();
  }
}
