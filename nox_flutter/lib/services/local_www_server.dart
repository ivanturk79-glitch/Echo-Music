import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

class _YtDirectEntry {
  final String url;
  final String userAgent;
  final DateTime expiresAt;

  const _YtDirectEntry(this.url, this.userAgent, this.expiresAt);
}

class _HeadCacheEntry {
  final Uint8List data;
  final int total;
  final String contentType;
  final DateTime savedAt;

  const _HeadCacheEntry({
    required this.data,
    required this.total,
    required this.contentType,
    required this.savedAt,
  });
}

/// Локальный HTTP-сервер на 127.0.0.1:random:
/// 1. Раздаёт оригинальный index.html (с быстрым HTTP POST /_nox_ota + двухфазным откатом) и шрифты.
/// 2. Проксирует same-origin /api/* с авто-гонкой и 3.5с failover (127.0.0.1:8080 ↔ Tuna Free ↔ CloudPub).
/// 3. Отдаёт потоковое аудио /nox-stream.(m4a|mp3)?u=...&t=<nonce> с чистым Content-Length для iOS AVPlayer,
///    мгновенным failover между туннелями и прямым VPN Fast-Path для YouTube (без двойного прыжка через РФ!).
class LocalWwwServer {
  static const String tunaBase = 'https://silent-lynx-9669.a.tuna.free';
  static const String cloudPubBase = 'https://jointly-endorsing-grison.cloudpub.ru';
  static const String localTermuxBase = 'http://127.0.0.1:8080';
  static const int _maxApiBodyBytes = 5 * 1024 * 1024;
  static const int _maxOtaBodyBytes = 3 * 1024 * 1024;
  static const String _ua =
      'Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148';
  // ВАЖНО: Tuna Free выдаёт HTML-заглушку "Требуется подтверждение" на любой UA со словом AppleWebKit/Chrome/Safari!
  // Для наших туннелей (Tuna / CloudPub) всегда используем не-браузерный UA, чтобы исключить HTML вместо аудио/JSON!
  static const String _tunnelUa = 'NoxPlayer/4.0';

  static String _uaForUrl(String url, {String? customUa}) {
    if (customUa != null && customUa.isNotEmpty) return customUa;
    final low = url.toLowerCase();
    if (low.contains('tuna.free') || low.contains('tuna.am') || low.contains('cloudpub.ru') || low.contains('127.0.0.1:8080')) {
      return _tunnelUa;
    }
    return _ua;
  }

  static final RegExp _anyLoopbackApiRe = RegExp(r'^http://127\.0\.0\.1:\d+(/api/.*)$', caseSensitive: false);
  static final RegExp _tunnelStreamRe = RegExp(
    r'^https?://(?:127\.0\.0\.1:\d+|[^/]+\.(?:cloudpub\.ru|tuna\.free|tuna\.am|trycloudflare\.com|lhr\.life))(/api/stream.*)$',
    caseSensitive: false,
  );
  static const List<String> _allowedAudioHostSuffixes = <String>[
    'cloudpub.ru',
    'tuna.free',
    'tuna.am',
    'trycloudflare.com',
    'lhr.life',
    'googlevideo.com',
    'youtube.com',
    'sndcdn.com',
    'soundcloud.com',
    'hitmotop.com',
    'deliciouspeaches.com',
    'deliciousoranges.com',
    'hitmcdn.com',
    'vercel.app',
    'vkuseraudio.net',
    'userapi.com',
    'zvuk.com',
    'dzcdn.net',
    'deezer.com',
    'scdn.co',
    'mzstatic.com',
    'apple.com',
    'yandex.net',
    'telegram.org',
  ];
  static const int _maxAccBodyBytes = 8192;

  final String _streamToken = _genNonce();
  final Map<String, _YtDirectEntry> _ytDirectCache = <String, _YtDirectEntry>{};
  final Map<String, Future<_YtDirectEntry?>> _ytInFlight = <String, Future<_YtDirectEntry?>>{};
  DateTime _ytDirectCooldownUntil = DateTime.fromMillisecondsSinceEpoch(0);

  HttpServer? _server;
  int _port = 0;
  File? _otaFile;
  File? _otaPendingFile;
  File? _accFile;
  Directory? _offlineDir;
  static final RegExp _offlineNameRe = RegExp(r'^[a-zA-Z0-9_-]{4,64}\.(mp3|m4a)$');
  static const int _maxOfflineBodyBytes = 40 * 1024 * 1024;
  bool useLocalTermux = false;
  bool vpnOn = false;
  String bestTunnelBase = tunaBase;
  void Function()? onOtaPendingSaved;

  // Локальный RAM-кэш первых 128 КБ прогретых треков (~1.2 МБ RAM на телефоне):
  // мгновенно (0.5мс) отвечает на iOS AVPlayer Range: bytes=0-1 и bytes=0-65535 без похода в интернет!
  static const int _headCacheBytes = 131072;
  static const int _headCacheMaxEntries = 10;
  final Map<String, _HeadCacheEntry> _headCache = <String, _HeadCacheEntry>{};

  late final HttpClient _http = HttpClient()
    ..connectionTimeout = const Duration(seconds: 6)
    ..idleTimeout = const Duration(seconds: 45)
    ..maxConnectionsPerHost = 12
    ..autoUncompress = false;

  static String _genNonce() {
    final rng = Random.secure();
    final bytes = List<int>.generate(16, (_) => rng.nextInt(256));
    return base64UrlEncode(bytes).replaceAll('=', '');
  }

  String get originUrl => 'http://127.0.0.1:$_port';
  String get indexUrl => '$originUrl/index.html';
  String get localToken => _streamToken;
  String get activeUpstreamBase => useLocalTermux ? localTermuxBase : bestTunnelBase;

  bool _hasValidLocalToken(HttpRequest req, {bool allowQuery = false}) {
    final hdr = (req.headers.value('x-nox-local-token') ?? '').trim();
    if (hdr == _streamToken) return true;
    if (allowQuery && (req.uri.queryParameters['t'] ?? '') == _streamToken) return true;
    return false;
  }

  static bool _isPrivateOrLoopbackHost(String host) {
    final h = host.toLowerCase().trim();
    if (h == 'localhost' || h == '::1' || h == '0.0.0.0' || h.endsWith('.local')) return true;
    final ip = InternetAddress.tryParse(h);
    if (ip == null) return false;
    if (ip.isLoopback || ip.isLinkLocal || ip.isMulticast) return true;
    if (ip.type == InternetAddressType.IPv4) {
      final b = ip.rawAddress;
      if (b[0] == 10) return true;
      if (b[0] == 127) return true;
      if (b[0] == 169 && b[1] == 254) return true;
      if (b[0] == 172 && b[1] >= 16 && b[1] <= 31) return true;
      if (b[0] == 192 && b[1] == 168) return true;
      if (b[0] == 100 && b[1] >= 64 && b[1] <= 127) return true;
      if (b[0] == 0) return true;
    } else {
      final b = ip.rawAddress;
      if ((b[0] & 0xfe) == 0xfc) return true;
    }
    return false;
  }

  static bool _isAllowedAudioUri(Uri? uri) {
    if (uri == null) return false;
    if (uri.scheme != 'http' && uri.scheme != 'https') return false;
    final host = uri.host.toLowerCase();
    if (host.isEmpty) return false;
    if (host == '127.0.0.1' && uri.port == 8080 && uri.path.startsWith('/api/')) {
      return true;
    }
    if (_isPrivateOrLoopbackHost(host)) return false;
    for (final suffix in _allowedAudioHostSuffixes) {
      if (host == suffix || host.endsWith('.$suffix')) return true;
    }
    return false;
  }

  void _applyTunaHeaders(HttpClientRequest req, String url) {
    if (url.contains('tuna.free') || url.contains('tuna.am')) {
      req.headers.set('X-Tuna-Skip-Browser-Warning', 'true');
      req.headers.set('tuna-skip-browser-warning', 'true');
    }
  }

  List<String> _orderedUpstreams() {
    final backup = bestTunnelBase == tunaBase ? cloudPubBase : tunaBase;
    return <String>[
      if (useLocalTermux) localTermuxBase,
      bestTunnelBase,
      backup,
    ];
  }

  static const int preferredPort = 47891;

  Future<void> start() async {
    if (_server != null) return;
    try {
      final dir = await getApplicationDocumentsDirectory();
      _otaFile = File('${dir.path}/nox_ota_index.html');
      _otaPendingFile = File('${dir.path}/nox_ota_pending.html');
      _accFile = File('${dir.path}/nox_account.json');
      _offlineDir = Directory('${dir.path}/nox_offline');
      if (!await _offlineDir!.exists()) {
        await _offlineDir!.create(recursive: true);
      }
    } catch (_) {}
    // Постоянный порт 47891 гарантирует единый origin (http://127.0.0.1:47891):
    // localStorage (аккаунт, плейлисты), IndexedDB (оффлайн-треки) и Keychain/Password Manager сохраняются между запусками!
    await _bindServer(preferredPort);
  }

  Future<void> _bindServer(int targetPort) async {
    HttpServer? srv;
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        srv = await HttpServer.bind(InternetAddress.loopbackIPv4, targetPort);
        break;
      } catch (_) {
        if (attempt == 0) {
          await Future<void>.delayed(const Duration(milliseconds: 150));
        }
      }
    }
    srv ??= await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server = srv;
    _port = srv.port;
    srv.listen(_handleRequest, onError: (_) {});
  }

  /// Проверяет, жив ли локальный сокет после долгого сна iOS; при обрыве переподнимает сервер на том же порту.
  Future<void> ensureRunning() async {
    if (_server != null && _port > 0) {
      try {
        final sock = await Socket.connect(
          InternetAddress.loopbackIPv4,
          _port,
          timeout: const Duration(milliseconds: 600),
        );
        sock.destroy();
        return;
      } catch (_) {
        try {
          await _server?.close(force: true);
        } catch (_) {}
        _server = null;
      }
    }
    await _bindServer(_port > 0 ? _port : preferredPort);
  }

  /// Превращает локальный или относительный URL в реальный upstream URL (без петель на самого себя).
  /// Также переписывает устаревшие случайные порты 127.0.0.1:<OLD_PORT>/api/... из кэша localStorage.
  String resolveUpstreamUrl(String rawUrl) {
    final u = rawUrl.trim();
    if (u.isEmpty) return '';
    if (u.startsWith('/')) {
      return '$activeUpstreamBase$u';
    }
    if (_port > 0 && u.startsWith(originUrl)) {
      final tail = u.substring(originUrl.length);
      return '$activeUpstreamBase${tail.startsWith('/') ? tail : '/$tail'}';
    }
    final m = _anyLoopbackApiRe.firstMatch(u);
    if (m != null) {
      return '$activeUpstreamBase${m.group(1)}';
    }
    return u;
  }

  /// Оборачивает аудио-ссылку в локальный потоковый URL с явным расширением (.m4a / .mp3)
  /// и одноразовым per-launch токеном для защиты от сторонних приложений на loopback.
  String buildNativeStreamUrl(String rawUrl) {
    final trimmed = rawUrl.trim();
    if (trimmed.startsWith('/_nox_off/')) {
      final sep = trimmed.contains('?') ? '&' : '?';
      return trimmed.contains('t=') ? '$originUrl$trimmed' : '$originUrl$trimmed${sep}t=$_streamToken';
    }
    if (_port > 0 && trimmed.startsWith('$originUrl/_nox_off/')) {
      final sep = trimmed.contains('?') ? '&' : '?';
      return trimmed.contains('t=') ? trimmed : '$trimmed${sep}t=$_streamToken';
    }
    final upstream = resolveUpstreamUrl(rawUrl);
    if (upstream.isEmpty) return '';
    final lower = upstream.toLowerCase();
    if (lower.contains('.m3u8')) {
      return upstream;
    }
    // На Android ExoPlayer умеет играть локальный Termux (127.0.0.1:8080/api/stream) напрямую без двойного прокси!
    if (Platform.isAndroid && useLocalTermux && upstream.startsWith('$localTermuxBase/api/stream')) {
      return upstream;
    }
    final isM4a = lower.contains('src=yt') || lower.contains('.m4a') || lower.contains('mime=audio%2Fmp4');
    final ext = isM4a ? 'm4a' : 'mp3';
    return '$originUrl/nox-stream.$ext?u=${Uri.encodeQueryComponent(upstream)}&t=$_streamToken';
  }

  /// Прямой VPN Fast-Path для YouTube: когда на телефоне включён VPN, получаем прямой googlevideo.com
  /// через гонку первого победителя Innertube ANDROID_VR/IOS прямо с телефона (~200–350мс),
  /// без двойного прыжка через РФ-туннель и без ожидания медленного второго клиента!
  Future<_YtDirectEntry?> _resolveYtDirectVpn(String vid) {
    if (!vpnOn || useLocalTermux || vid.length != 11) return Future.value(null);
    if (DateTime.now().isBefore(_ytDirectCooldownUntil)) return Future.value(null);
    final cached = _ytDirectCache[vid];
    if (cached != null && DateTime.now().isBefore(cached.expiresAt)) {
      return Future.value(cached);
    }
    final existing = _ytInFlight[vid];
    if (existing != null) return existing;

    final fut = _fetchYtDirectVpn(vid).whenComplete(() {
      _ytInFlight.remove(vid);
    });
    _ytInFlight[vid] = fut;
    return fut;
  }

  Future<_YtDirectEntry?> _fetchYtDirectVpn(String vid) async {
    const clients = <List<dynamic>>[
      [
        'ANDROID_VR',
        '1.65.10',
        'com.google.android.apps.youtube.vr.oculus/1.65.10 (Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip',
        {'deviceMake': 'Oculus', 'deviceModel': 'Quest 3', 'osName': 'Android', 'osVersion': '12L'},
      ],
      [
        'IOS',
        '20.10.4',
        'com.google.ios.youtube/20.10.4 (iPhone16,2; U; CPU iOS 18_3_1 like Mac OS X;)',
        {'deviceMake': 'Apple', 'deviceModel': 'iPhone16,2', 'osName': 'iPhone', 'osVersion': '18.3.1'},
      ],
    ];

    final winner = Completer<_YtDirectEntry?>();
    var remaining = clients.length;
    var timedOutCount = 0;

    Future<void> tryClient(List<dynamic> c) async {
      HttpClientRequest? req;
      _YtDirectEntry? found;
      try {
        req = await _http
            .postUrl(Uri.parse('https://www.youtube.com/youtubei/v1/player?prettyPrint=false'))
            .timeout(const Duration(milliseconds: 1800));
        req.headers.set('User-Agent', c[2] as String);
        req.headers.set('Content-Type', 'application/json');
        req.headers.set('Origin', 'https://www.youtube.com');
        req.headers.set('accept-encoding', 'identity');
        final payload = jsonEncode({
          'videoId': vid,
          'contentCheckOk': true,
          'racyCheckOk': true,
          'context': {
            'client': {
              'clientName': c[0],
              'clientVersion': c[1],
              'hl': 'en',
              'gl': 'US',
              ...(c[3] as Map<String, dynamic>),
            },
          },
        });
        req.add(utf8.encode(payload));
        final resp = await req.close().timeout(const Duration(milliseconds: 1800));
        if (resp.statusCode != 200) {
          await resp.drain<void>();
        } else {
          final txt = await utf8.decodeStream(resp).timeout(const Duration(milliseconds: 1800));
          final data = jsonDecode(txt);
          if (data is Map<String, dynamic>) {
            final ps = data['playabilityStatus'];
            final sd = data['streamingData'];
            if (ps is Map && ps['status'] == 'OK' && sd is Map && sd['adaptiveFormats'] is List) {
              final af = sd['adaptiveFormats'] as List;
              String? bestUrl;
              for (final f in af) {
                if (f is Map && f['itag'] == 140 && f['url'] is String && (f['url'] as String).isNotEmpty) {
                  bestUrl = f['url'] as String;
                  break;
                }
              }
              bestUrl ??= af
                  .whereType<Map>()
                  .where((f) =>
                      (f['mimeType']?.toString().toLowerCase().contains('audio/mp4') ?? false) &&
                      f['url'] is String &&
                      (f['url'] as String).isNotEmpty)
                  .map((f) => f['url'] as String)
                  .firstOrNull;

              if (bestUrl != null && bestUrl.startsWith('https://')) {
                found = _YtDirectEntry(
                  bestUrl,
                  c[2] as String,
                  DateTime.now().add(const Duration(minutes: 20)),
                );
              }
            }
          }
        }
      } on TimeoutException {
        timedOutCount++;
        try {
          req?.abort();
        } catch (_) {}
      } on SocketException {
        timedOutCount++;
        try {
          req?.abort();
        } catch (_) {}
      } catch (_) {
        try {
          req?.abort();
        } catch (_) {}
      }

      if (found != null && !winner.isCompleted) {
        if (_ytDirectCache.length > 60) {
          _ytDirectCache.remove(_ytDirectCache.keys.first);
        }
        _ytDirectCache[vid] = found;
        winner.complete(found);
      }

      remaining--;
      if (remaining == 0 && !winner.isCompleted) {
        if (timedOutCount >= clients.length) {
          _ytDirectCooldownUntil = DateTime.now().add(const Duration(seconds: 25));
        }
        winner.complete(null);
      }
    }

    for (final c in clients) {
      unawaited(tryClient(c));
    }
    return winner.future;
  }

  static String _headCacheKey(String url) {
    final m = _tunnelStreamRe.firstMatch(url);
    return m != null ? m.group(1)! : url;
  }

  static List<int>? _parseRange(String? hdr) {
    if (hdr == null || hdr.isEmpty) return null;
    final m = RegExp(r'^bytes=(\d+)-(\d*)$').firstMatch(hdr.trim());
    if (m == null) return null;
    final s = int.tryParse(m.group(1) ?? '');
    if (s == null) return null;
    final eStr = m.group(2) ?? '';
    final e = eStr.isEmpty ? -1 : (int.tryParse(eStr) ?? -1);
    if (e >= 0 && e < s) return null;
    return <int>[s, e];
  }

  static int _extractTotalSize(HttpClientResponse resp, int fallbackLen) {
    final cr = resp.headers.value('content-range') ?? '';
    final m = RegExp(r'/(\d+)$').firstMatch(cr.trim());
    if (m != null) {
      return int.tryParse(m.group(1)!) ?? fallbackLen;
    }
    final cl = int.tryParse(resp.headers.value('content-length') ?? '');
    if (cl != null && cl > 0) return cl;
    return fallbackLen;
  }

  Future<Uint8List> _readCapped(HttpClientResponse resp, int maxBytes) async {
    final b = BytesBuilder(copy: false);
    var got = 0;
    await for (final ch in resp) {
      if (ch.isEmpty) continue;
      final rem = maxBytes - got;
      if (rem <= 0) break;
      if (ch.length <= rem) {
        b.add(ch);
        got += ch.length;
      } else {
        b.add(ch.sublist(0, rem));
        got += rem;
        break;
      }
      if (got >= maxBytes) break;
    }
    return b.takeBytes();
  }

  void _putHeadCache(String key, Uint8List data, int total, String ct) {
    if (data.isEmpty || total <= 0) return;
    _headCache.remove(key);
    _headCache[key] = _HeadCacheEntry(data: data, total: total, contentType: ct, savedAt: DateTime.now());
    while (_headCache.length > _headCacheMaxEntries) {
      _headCache.remove(_headCache.keys.first);
    }
  }

  /// Прогревает первые 128 КБ прямого VPN-потока (googlevideo / Hitmotop) в локальный _headCache.
  Future<void> _warmDirectHead(String cacheKey, String rawDirectUrl, {String? customUa}) async {
    var currentUri = Uri.tryParse(rawDirectUrl);
    if (!_isAllowedAudioUri(currentUri)) return;
    HttpClientRequest? req;
    try {
      HttpClientResponse? resp;
      for (var hop = 0; hop < 4; hop++) {
        if (!_isAllowedAudioUri(currentUri)) return;
        final uStr = currentUri!.toString();
        req = await _http.getUrl(currentUri).timeout(const Duration(milliseconds: 3500));
        req.followRedirects = false;
        req.headers.set('User-Agent', _uaForUrl(uStr, customUa: customUa));
        req.headers.set('accept-encoding', 'identity');
        req.headers.set('Range', 'bytes=0-${_headCacheBytes - 1}');
        if (uStr.contains('hitmotop') || uStr.contains('deliciouspeaches') || uStr.contains('deliciousoranges') || uStr.contains('hitmcdn')) {
          req.headers.set('Referer', 'https://rus.hitmotop.com/');
        }
        final r = await req.close().timeout(const Duration(seconds: 5));
        if (r.statusCode >= 300 && r.statusCode < 400) {
          final loc = r.headers.value(HttpHeaders.locationHeader);
          await r.drain<void>();
          if (loc == null || loc.isEmpty || hop == 3) return;
          currentUri = currentUri.resolve(loc);
          continue;
        }
        resp = r;
        break;
      }
      if (resp == null) return;
      final ct = (resp.headers.value('content-type') ?? '').split(';').first.trim().toLowerCase();
      if ((resp.statusCode == 200 || resp.statusCode == 206) && (ct.startsWith('audio/') || ct == 'application/octet-stream')) {
        final bytes = await _readCapped(resp, _headCacheBytes).timeout(const Duration(seconds: 5));
        final total = _extractTotalSize(resp, bytes.length);
        if (bytes.length >= 4096) {
          _putHeadCache(cacheKey, bytes, total, ct.startsWith('audio/') ? ct : (rawDirectUrl.contains('googlevideo') ? 'audio/mp4' : 'audio/mpeg'));
        }
      } else {
        await resp.drain<void>().timeout(const Duration(seconds: 2));
      }
    } catch (_) {
      try {
        req?.abort();
      } catch (_) {}
    }
  }

  /// Фоновый прогрев первых 128 КБ следующего трека прямо в локальный RAM-кэш телефона!
  Future<void> warmStream(String rawUrl) async {
    final upstream = resolveUpstreamUrl(rawUrl);
    if (upstream.isEmpty || !upstream.startsWith('http')) return;
    final key = _headCacheKey(upstream);
    final existing = _headCache[key];
    if (existing != null && DateTime.now().difference(existing.savedAt).inMinutes < 15) {
      return;
    }
    try {
      final parsed = Uri.parse(upstream);
      if (vpnOn && !useLocalTermux && parsed.path.startsWith('/api/stream')) {
        final src = parsed.queryParameters['src'] ?? '';
        if (src == 'yt') {
          final vid = parsed.queryParameters['id'] ?? '';
          if (vid.length == 11) {
            final direct = await _resolveYtDirectVpn(vid);
            if (direct != null) {
              await _warmDirectHead(key, direct.url, customUa: direct.userAgent);
              return;
            }
          }
        } else if (src == 'mp3') {
          final mp3Raw = parsed.queryParameters['url'] ?? '';
          final mp3Uri = Uri.tryParse(mp3Raw);
          if (mp3Raw.isNotEmpty && _isAllowedAudioUri(mp3Uri)) {
            await _warmDirectHead(key, mp3Raw);
            return;
          }
        }
      }
      final req = await _http.getUrl(parsed).timeout(const Duration(seconds: 5));
      req.headers.set('User-Agent', _uaForUrl(upstream));
      req.headers.set('accept-encoding', 'identity');
      req.headers.set('Range', 'bytes=0-${_headCacheBytes - 1}');
      _applyTunaHeaders(req, upstream);
      if (upstream.contains('hitmotop') || upstream.contains('deliciouspeaches') || upstream.contains('deliciousoranges') || upstream.contains('hitmcdn')) {
        req.headers.set('Referer', 'https://rus.hitmotop.com/');
      }
      final resp = await req.close().timeout(const Duration(seconds: 6));
      final ct = (resp.headers.value('content-type') ?? '').split(';').first.trim().toLowerCase();
      if ((resp.statusCode == 200 || resp.statusCode == 206) && (ct.startsWith('audio/') || ct == 'application/octet-stream')) {
        final bytes = await _readCapped(resp, _headCacheBytes).timeout(const Duration(seconds: 5));
        final total = _extractTotalSize(resp, bytes.length);
        if (bytes.length >= 4096) {
          _putHeadCache(key, bytes, total, ct.startsWith('audio/') ? ct : 'audio/mpeg');
        }
      } else {
        await resp.drain<void>().timeout(const Duration(seconds: 3));
      }
    } catch (_) {}
  }

  /// Сохраняет OTA во временный pending-файл. Промоут в основной произойдёт только после otaConfirmBoot!
  Future<bool> savePendingOtaHtml(String html) async {
    if (html.length < 10000 || !html.contains('<html')) return false;
    final pf = _otaPendingFile;
    if (pf == null) return false;
    final tmp = File('${pf.path}.tmp');
    await tmp.writeAsBytes(utf8.encode(html), flush: true);
    await tmp.rename(pf.path);
    return true;
  }

  Future<void> confirmOtaBoot() async {
    final pf = _otaPendingFile;
    final of = _otaFile;
    if (pf == null || of == null) return;
    try {
      if (await pf.exists()) {
        await pf.rename(of.path);
      }
    } catch (_) {}
  }

  Future<void> rollbackOta({bool clearConfirmed = false}) async {
    try {
      if (_otaPendingFile != null && await _otaPendingFile!.exists()) {
        await _otaPendingFile!.delete();
      }
      if (clearConfirmed && _otaFile != null && await _otaFile!.exists()) {
        await _otaFile!.delete();
      }
    } catch (_) {}
  }

  Future<bool> hasPendingOta() async {
    final pf = _otaPendingFile;
    if (pf == null) return false;
    try {
      return await pf.exists();
    } catch (_) {
      return false;
    }
  }

  Future<void> _handleRequest(HttpRequest req) async {
    final path = req.uri.path;

    if (req.method == 'OPTIONS') {
      _setCors(req.response);
      req.response.statusCode = HttpStatus.noContent;
      await req.response.close();
      return;
    }

    if (path == '/_nox_ota' && req.method == 'POST') {
      await _handleOtaUpload(req);
      return;
    }

    if (path == '/_nox_warm' && req.method == 'GET') {
      await _handleWarmRequest(req);
      return;
    }

    if (path == '/_nox_acc') {
      await _handleAccountBackup(req);
      return;
    }

    if (path.startsWith('/_nox_off/')) {
      await _handleOfflineAudio(req);
      return;
    }

    if (path.startsWith('/api/')) {
      await _proxyApi(req);
      return;
    }

    if (path.startsWith('/nox-stream.')) {
      await _proxyAudioStream(req);
      return;
    }

    await _serveStaticAsset(req);
  }

  Future<void> _handleWarmRequest(HttpRequest req) async {
    _setCors(req.response);
    if (!_hasValidLocalToken(req, allowQuery: true)) {
      req.response.statusCode = HttpStatus.forbidden;
      await req.response.close();
      return;
    }
    final u = (req.uri.queryParameters['u'] ?? '').trim();
    if (vpnOn && !useLocalTermux && u.isNotEmpty) {
      unawaited(warmStream(u));
    }
    req.response.statusCode = HttpStatus.noContent;
    await req.response.close();
  }

  Future<void> _handleOtaUpload(HttpRequest req) async {
    _setCors(req.response);
    req.response.headers.set('Content-Type', 'application/json; charset=utf-8');
    final origin = (req.headers.value('origin') ?? '').trim();
    if (!_hasValidLocalToken(req) || (origin.isNotEmpty && origin != originUrl)) {
      req.response.statusCode = HttpStatus.forbidden;
      req.response.write('{"ok":false,"error":"forbidden_origin"}');
      await req.response.close();
      return;
    }
    try {
      final builder = BytesBuilder(copy: false);
      var total = 0;
      await for (final chunk in req) {
        total += chunk.length;
        if (total > _maxOtaBodyBytes) {
          req.response.statusCode = HttpStatus.requestEntityTooLarge;
          req.response.write('{"ok":false,"error":"ota_too_large"}');
          await req.response.close();
          return;
        }
        builder.add(chunk);
      }
      final html = utf8.decode(builder.takeBytes(), allowMalformed: false);
      final ok = await savePendingOtaHtml(html);
      if (!ok) {
        req.response.statusCode = HttpStatus.badRequest;
        req.response.write('{"ok":false,"error":"invalid_ota_html"}');
        await req.response.close();
        return;
      }
      onOtaPendingSaved?.call();
      req.response.statusCode = HttpStatus.ok;
      req.response.write('{"ok":true}');
      await req.response.close();
    } catch (_) {
      req.response.statusCode = HttpStatus.internalServerError;
      req.response.write('{"ok":false,"error":"ota_save_failed"}');
      await req.response.close();
    }
  }

  /// Надёжный файловый бэкап аккаунта (nox_account.json), чтобы вход не слетал даже при очистке кэша WebView.
  Future<void> _handleAccountBackup(HttpRequest req) async {
    _setCors(req.response);
    req.response.headers.set('Content-Type', 'application/json; charset=utf-8');
    final origin = (req.headers.value('origin') ?? '').trim();
    if (!_hasValidLocalToken(req) || (origin.isNotEmpty && origin != originUrl)) {
      req.response.statusCode = HttpStatus.forbidden;
      req.response.write('{"ok":false}');
      await req.response.close();
      return;
    }
    final f = _accFile;
    if (f == null) {
      req.response.statusCode = HttpStatus.ok;
      req.response.write('{"ok":true,"acc":null}');
      await req.response.close();
      return;
    }
    if (req.method == 'GET') {
      try {
        if (await f.exists()) {
          final txt = await f.readAsString();
          req.response.statusCode = HttpStatus.ok;
          req.response.write(txt.trim().isNotEmpty ? txt : '{"ok":true,"acc":null}');
        } else {
          req.response.statusCode = HttpStatus.ok;
          req.response.write('{"ok":true,"acc":null}');
        }
      } catch (_) {
        req.response.statusCode = HttpStatus.ok;
        req.response.write('{"ok":true,"acc":null}');
      }
      await req.response.close();
      return;
    }
    if (req.method == 'POST') {
      try {
        final builder = BytesBuilder(copy: false);
        var total = 0;
        await for (final chunk in req) {
          total += chunk.length;
          if (total > _maxAccBodyBytes) {
            req.response.statusCode = HttpStatus.requestEntityTooLarge;
            req.response.write('{"ok":false}');
            await req.response.close();
            return;
          }
          builder.add(chunk);
        }
        final raw = utf8.decode(builder.takeBytes(), allowMalformed: false);
        if (raw.trim().isEmpty || raw.trim() == 'null' || raw.trim() == '{}') {
          if (await f.exists()) await f.delete();
          req.response.statusCode = HttpStatus.ok;
          req.response.write('{"ok":true}');
        } else {
          await f.writeAsString(raw, flush: true);
          req.response.statusCode = HttpStatus.ok;
          req.response.write('{"ok":true}');
        }
      } catch (_) {
        req.response.statusCode = HttpStatus.internalServerError;
        req.response.write('{"ok":false}');
      }
      await req.response.close();
      return;
    }
    req.response.statusCode = HttpStatus.methodNotAllowed;
    await req.response.close();
  }

  void _setCors(HttpResponse res) {
    res.headers.set('Access-Control-Allow-Origin', originUrl);
    res.headers.set('Vary', 'Origin');
    res.headers.set('Access-Control-Allow-Methods', 'GET, POST, DELETE, HEAD, OPTIONS');
    res.headers.set('Access-Control-Allow-Headers', 'Content-Type, X-Nox-Session, X-Tg-Init-Data, X-Nox-Local-Token, Range');
    res.headers.set(
      'Access-Control-Expose-Headers',
      'Content-Range, Content-Length, Accept-Ranges, X-Nox-Corrected-Query, X-Nox-Lyrics-Match',
    );
  }

  Future<void> _proxyApi(HttpRequest req) async {
    final pathAndQuery = req.uri.hasQuery ? '${req.uri.path}?${req.uri.query}' : req.uri.path;
    List<int>? bodyBytes;
    if (req.method != 'GET' && req.method != 'HEAD') {
      final builder = BytesBuilder(copy: false);
      var total = 0;
      await for (final chunk in req) {
        total += chunk.length;
        if (total > _maxApiBodyBytes) {
          _setCors(req.response);
          req.response.statusCode = HttpStatus.requestEntityTooLarge;
          req.response.write('{"ok":false,"error":"payload_too_large"}');
          await req.response.close();
          return;
        }
        builder.add(chunk);
      }
      bodyBytes = builder.takeBytes();
    }

    final candidates = _orderedUpstreams();
    final canRetry = req.method == 'GET' || req.method == 'HEAD';
    HttpClientResponse? upResp;
    for (var i = 0; i < candidates.length; i++) {
      final base = candidates[i];
      final isLast = i == candidates.length - 1;
      HttpClientRequest? upReq;
      try {
        final targetUri = Uri.parse('$base$pathAndQuery');
        final connMs = base == localTermuxBase ? 900 : (isLast ? 10000 : 3500);
        upReq = await _http.openUrl(req.method, targetUri).timeout(Duration(milliseconds: connMs));
        upReq.followRedirects = true;
        upReq.headers.set('User-Agent', _uaForUrl(base));
        _applyTunaHeaders(upReq, base);
        final clientAe = (req.headers.value('accept-encoding') ?? '').toLowerCase();
        upReq.headers.set('accept-encoding', clientAe.contains('gzip') ? 'gzip' : 'identity');
        for (final h in const [
          'content-type',
          'x-nox-session',
          'x-tg-init-data',
          'range',
          'accept',
          'if-none-match',
        ]) {
          final val = req.headers.value(h);
          if (val != null && val.isNotEmpty) {
            upReq.headers.set(h, val);
          }
        }
        if (bodyBytes != null && bodyBytes.isNotEmpty) {
          upReq.contentLength = bodyBytes.length;
          upReq.add(bodyBytes);
        }
        final respTimeout = base == localTermuxBase ? 12000 : (isLast ? 15000 : 6500);
        final resp = await upReq.close().timeout(Duration(milliseconds: respTimeout));
        final ct = (resp.headers.value('content-type') ?? '').toLowerCase();
        if (ct.contains('text/html') || (!isLast && canRetry && resp.statusCode >= 502)) {
          await resp.drain<void>();
          if (!isLast && canRetry) continue;
          break;
        }
        if (base == tunaBase || base == cloudPubBase) {
          bestTunnelBase = base;
        }
        upResp = resp;
        break;
      } catch (_) {
        try {
          upReq?.abort();
        } catch (_) {}
        if (base == localTermuxBase) {
          useLocalTermux = false;
        }
        if (!canRetry) break;
      }
    }

    if (upResp == null) {
      _setCors(req.response);
      req.response.statusCode = HttpStatus.badGateway;
      req.response.headers.set('Content-Type', 'application/json; charset=utf-8');
      req.response.write('{"ok":false,"error":"upstream_unreachable"}');
      await req.response.close();
      return;
    }

    try {
      _setCors(req.response);
      req.response.statusCode = upResp.statusCode;
      for (final h in const [
        'content-type',
        'content-encoding',
        'content-range',
        'accept-ranges',
        'cache-control',
        'etag',
        'x-nox-corrected-query',
        'x-nox-lyrics-match',
      ]) {
        final v = upResp.headers.value(h);
        if (v != null && v.isNotEmpty) {
          req.response.headers.set(h, v);
        }
      }
      final apiCl = int.tryParse(upResp.headers.value('content-length') ?? '');
      if (apiCl != null && apiCl >= 0) {
        req.response.contentLength = apiCl;
        req.response.headers.chunkedTransferEncoding = false;
      }
      if (req.method == 'HEAD') {
        await upResp.drain<void>();
        await req.response.close();
      } else {
        await upResp.pipe(req.response);
      }
    } catch (_) {
      try {
        await req.response.close();
      } catch (_) {}
    }
  }

  Future<void> _proxyAudioStream(HttpRequest req) async {
    final token = req.uri.queryParameters['t'] ?? '';
    if (token != _streamToken) {
      req.response.statusCode = HttpStatus.forbidden;
      await req.response.close();
      return;
    }
    final rawTarget = req.uri.queryParameters['u'] ?? '';
    final target = resolveUpstreamUrl(rawTarget);
    final parsedTarget = Uri.tryParse(target);
    if (target.isEmpty || !_isAllowedAudioUri(parsedTarget)) {
      req.response.statusCode = HttpStatus.forbidden;
      await req.response.close();
      return;
    }

    // 0. Мгновенная отдача iOS AVPlayer probe/head Range (bytes=0-1, bytes=0-65535) из локального RAM-кэша (<1мс)!
    final reqRange = req.headers.value('range');
    final parsedRng = _parseRange(reqRange);
    final headKey = _headCacheKey(target);
    if (req.method == 'GET' && parsedRng != null) {
      final cached = _headCache[headKey];
      if (cached != null && DateTime.now().difference(cached.savedAt).inMinutes < 15) {
        final s = parsedRng[0];
        final e = parsedRng[1];
        if (s >= cached.total) {
          _setCors(req.response);
          req.response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
          req.response.headers.set('Accept-Ranges', 'bytes');
          req.response.headers.set('Content-Range', 'bytes */${cached.total}');
          req.response.contentLength = 0;
          await req.response.close();
          return;
        }
        if (e >= 0) {
          final effEnd = e < cached.total ? e : (cached.total - 1);
          if (effEnd < cached.data.length) {
            final slice = Uint8List.sublistView(cached.data, s, effEnd + 1);
            _setCors(req.response);
            req.response.statusCode = HttpStatus.partialContent;
            req.response.headers.set('Content-Type', cached.contentType);
            req.response.headers.set('Accept-Ranges', 'bytes');
            req.response.headers.set('Content-Range', 'bytes $s-$effEnd/${cached.total}');
            req.response.contentLength = slice.length;
            req.response.headers.chunkedTransferEncoding = false;
            req.response.add(slice);
            await req.response.close();
            return;
          }
        }
      }
    }

    // Формируем список кандидатов потока:
    // 1) При включённом VPN для YouTube и MP3 (Hitmotop) — прямой CDN с телефона (0 прыжков через РФ!)
    // 2) Если это наш серверный /api/stream — failover между самым быстрым туннелем и резервным!
    final attempts = <Map<String, String>>[];
    if (vpnOn &&
        !useLocalTermux &&
        parsedTarget != null &&
        parsedTarget.path.startsWith('/api/stream')) {
      final src = parsedTarget.queryParameters['src'] ?? '';
      if (src == 'yt') {
        final vid = parsedTarget.queryParameters['id'] ?? '';
        if (vid.length == 11) {
          final direct = await _resolveYtDirectVpn(vid);
          if (direct != null) {
            attempts.add({'url': direct.url, 'ua': direct.userAgent, 'vid': vid, 'direct': '1'});
          }
        }
      } else if (src == 'mp3') {
        final mp3Raw = parsedTarget.queryParameters['url'] ?? '';
        final mp3Uri = Uri.tryParse(mp3Raw);
        if (mp3Raw.isNotEmpty && _isAllowedAudioUri(mp3Uri)) {
          attempts.add({'url': mp3Raw, 'ua': _ua, 'direct': '1', 'mp3': '1'});
        }
      }
    }

    final tm = _tunnelStreamRe.firstMatch(target);
    if (tm != null) {
      final tail = tm.group(1)!;
      for (final base in _orderedUpstreams()) {
        attempts.add({'url': '$base$tail', 'ua': _uaForUrl(base), 'base': base});
      }
    } else {
      attempts.add({'url': target, 'ua': _uaForUrl(target)});
    }

    HttpClientResponse? upResp;
    var coalescedUsed = false;
    for (var i = 0; i < attempts.length; i++) {
      final att = attempts[i];
      var currentUri = Uri.tryParse(att['url'] ?? '');
      if (!_isAllowedAudioUri(currentUri)) continue;
      final isLast = i == attempts.length - 1;
      // Только для прямого VPN-потока: если iOS AVPlayer шлёт probe Range: bytes=0-1,
      // сразу забираем 128 КБ в локальный _headCache одним запросом, чтобы следующий bytes=0-65535 отработал за 0.5мс!
      final coalesceProbe = vpnOn &&
          !useLocalTermux &&
          att['direct'] == '1' &&
          req.method == 'GET' &&
          parsedRng != null &&
          parsedRng[0] == 0 &&
          parsedRng[1] >= 0 &&
          parsedRng[1] <= 1024 &&
          !_headCache.containsKey(headKey);
      HttpClientRequest? upReq;
      try {
        final isLocal = att['base'] == localTermuxBase;
        final isDirect = att['direct'] == '1';
        final connTimeoutMs = isLocal ? 900 : (isDirect ? 3500 : (isLast ? 14000 : 4500));
        final respTimeoutSec = isLocal ? 16 : (isDirect ? 8 : (isLast ? 16 : 10));
        HttpClientResponse? resp;
        for (var hop = 0; hop < 4; hop++) {
          if (!_isAllowedAudioUri(currentUri)) {
            resp = null;
            break;
          }
          final attUrl = currentUri!.toString();
          upReq = await _http.openUrl(req.method, currentUri).timeout(Duration(milliseconds: connTimeoutMs));
          upReq.followRedirects = false;
          upReq.headers.set('User-Agent', _uaForUrl(attUrl, customUa: isDirect ? att['ua'] : null));
          upReq.headers.set('accept-encoding', 'identity');
          if (coalesceProbe) {
            upReq.headers.set('Range', 'bytes=0-${_headCacheBytes - 1}');
          } else if (reqRange != null && reqRange.isNotEmpty) {
            upReq.headers.set('Range', reqRange);
          }
          _applyTunaHeaders(upReq, attUrl);
          if (attUrl.contains('hitmotop') || attUrl.contains('deliciouspeaches') || attUrl.contains('deliciousoranges') || attUrl.contains('hitmcdn')) {
            upReq.headers.set('Referer', 'https://rus.hitmotop.com/');
          }
          final r = await upReq.close().timeout(Duration(seconds: respTimeoutSec));
          if (r.statusCode >= 300 && r.statusCode < 400) {
            final loc = r.headers.value(HttpHeaders.locationHeader);
            await r.drain<void>();
            if (loc == null || loc.isEmpty || hop == 3) {
              resp = null;
              break;
            }
            currentUri = currentUri.resolve(loc);
            continue;
          }
          resp = r;
          break;
        }
        if (resp == null) continue;
        final upCt = (resp.headers.value('content-type') ?? '').toLowerCase();
        if (upCt.contains('text/html') || resp.statusCode >= 500 || (isDirect && (resp.statusCode == 403 || resp.statusCode == 404))) {
          if (isDirect && att['vid'] != null) {
            _ytDirectCache.remove(att['vid']);
          }
          await resp.drain<void>();
          if (!isLast) continue;
          _setCors(req.response);
          req.response.statusCode = HttpStatus.badGateway;
          await req.response.close();
          return;
        }
        if (coalesceProbe && (resp.statusCode == 200 || resp.statusCode == 206)) {
          final bytes = await _readCapped(resp, _headCacheBytes).timeout(const Duration(seconds: 5));
          final total = _extractTotalSize(resp, bytes.length);
          final fallbackCt = req.uri.path.endsWith('.m4a') ? 'audio/mp4' : 'audio/mpeg';
          final cleanCt = (upCt.isNotEmpty && !upCt.contains('octet-stream')) ? upCt.split(';').first.trim() : fallbackCt;
          if (bytes.isNotEmpty && total > 0) {
            if (bytes.length >= 4096) {
              _putHeadCache(headKey, bytes, total, cleanCt);
            }
            final reqEnd = parsedRng[1];
            final effEnd = reqEnd < bytes.length ? reqEnd : (bytes.length - 1);
            final slice = Uint8List.sublistView(bytes, 0, effEnd + 1);
            _setCors(req.response);
            req.response.statusCode = HttpStatus.partialContent;
            req.response.headers.set('Content-Type', cleanCt);
            req.response.headers.set('Accept-Ranges', 'bytes');
            req.response.headers.set('Content-Range', 'bytes 0-$effEnd/$total');
            req.response.contentLength = slice.length;
            req.response.headers.chunkedTransferEncoding = false;
            req.response.add(slice);
            await req.response.close();
            coalescedUsed = true;
            break;
          }
        }
        final b = att['base'];
        if (b == tunaBase || b == cloudPubBase) {
          bestTunnelBase = b!;
        }
        upResp = resp;
        break;
      } catch (e) {
        try {
          upReq?.abort();
        } catch (_) {}
        // Отключаем localTermuxBase ТОЛЬКО при реальной ошибке сокета (сервер выключен), а не при таймауте холодного YouTube!
        if (att['base'] == localTermuxBase && e is SocketException) {
          useLocalTermux = false;
        }
      }
    }

    if (coalescedUsed) return;

    if (upResp == null) {
      try {
        req.response.statusCode = HttpStatus.badGateway;
        await req.response.close();
      } catch (_) {}
      return;
    }

    try {
      final upCt = (upResp.headers.value('content-type') ?? '').toLowerCase();
      _setCors(req.response);
      req.response.statusCode = upResp.statusCode;

      final fallbackCt = req.uri.path.endsWith('.m4a') ? 'audio/mp4' : 'audio/mpeg';
      req.response.headers.set(
        'Content-Type',
        (upCt.isNotEmpty && !upCt.contains('octet-stream')) ? upCt : fallbackCt,
      );

      for (final h in const ['content-range', 'accept-ranges']) {
        final v = upResp.headers.value(h);
        if (v != null && v.isNotEmpty) {
          req.response.headers.set(h, v);
        }
      }
      // Критично для iOS AVPlayer (206 Partial Content / Range: bytes=0-1):
      // задаём точный contentLength и отключаем Transfer-Encoding: chunked!
      final streamCl = int.tryParse(upResp.headers.value('content-length') ?? '');
      if (streamCl != null && streamCl >= 0) {
        req.response.contentLength = streamCl;
        req.response.headers.chunkedTransferEncoding = false;
      }
      if (req.method == 'HEAD') {
        await upResp.drain<void>();
        await req.response.close();
      } else {
        await upResp.pipe(req.response);
      }
    } catch (_) {
      try {
        await req.response.close();
      } catch (_) {}
    }
  }

  Future<void> _serveStaticAsset(HttpRequest req) async {
    try {
      var rel = req.uri.path;
      if (rel.isEmpty || rel == '/') rel = '/index.html';
      if (rel.contains('..')) {
        req.response
          ..statusCode = HttpStatus.forbidden
          ..close();
        return;
      }

      if (rel == '/index.html') {
        for (final candidate in <File?>[_otaPendingFile, _otaFile]) {
          if (candidate != null && await candidate.exists()) {
            final otaBytes = await candidate.readAsBytes();
            if (otaBytes.length > 10000) {
              req.response.statusCode = HttpStatus.ok;
              req.response.headers.set('Content-Type', 'text/html; charset=utf-8');
              req.response.headers.set('Cache-Control', 'no-cache, no-store');
              req.response.add(otaBytes);
              await req.response.close();
              return;
            }
          }
        }
      }

      final assetPath = 'assets/www$rel';
      final data = await rootBundle.load(assetPath);
      final bytes = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);

      req.response.statusCode = HttpStatus.ok;
      req.response.headers.set('Content-Type', _mimeFor(rel));
      req.response.headers.set(
        'Cache-Control',
        rel.endsWith('.woff2') ? 'public, max-age=31536000' : 'no-cache',
      );
      req.response.add(bytes);
      await req.response.close();
    } catch (_) {
      req.response.statusCode = HttpStatus.notFound;
      await req.response.close();
    }
  }

  String _mimeFor(String path) {
    final p = path.toLowerCase();
    if (p.endsWith('.html')) return 'text/html; charset=utf-8';
    if (p.endsWith('.css')) return 'text/css; charset=utf-8';
    if (p.endsWith('.js')) return 'application/javascript; charset=utf-8';
    if (p.endsWith('.woff2')) return 'font/woff2';
    if (p.endsWith('.json')) return 'application/json; charset=utf-8';
    if (p.endsWith('.png')) return 'image/png';
    if (p.endsWith('.svg')) return 'image/svg+xml';
    return 'application/octet-stream';
  }

  /// Локальное хранилище оффлайн-треков на 127.0.0.1:47891/_nox_off/<id>.(mp3|m4a)
  /// с поддержкой Range (206 Partial Content) для нативного iOS AVPlayer / ExoPlayer.
  Future<void> _handleOfflineAudio(HttpRequest req) async {
    _setCors(req.response);
    final allowQuery = req.method == 'GET' || req.method == 'HEAD';
    if (!_hasValidLocalToken(req, allowQuery: allowQuery)) {
      req.response.statusCode = HttpStatus.forbidden;
      await req.response.close();
      return;
    }
    final dir = _offlineDir;
    if (dir == null) {
      req.response.statusCode = HttpStatus.serviceUnavailable;
      await req.response.close();
      return;
    }
    final name = req.uri.path.substring('/_nox_off/'.length);
    if (name == '_list' && req.method == 'GET') {
      try {
        final files = <String>[];
        await for (final ent in dir.list(followLinks: false)) {
          if (ent is File) {
            final base = ent.uri.pathSegments.isNotEmpty ? ent.uri.pathSegments.last : '';
            if (_offlineNameRe.hasMatch(base) && await ent.length() > 10000) {
              files.add(base);
            }
          }
        }
        req.response.statusCode = HttpStatus.ok;
        req.response.headers.set('Content-Type', 'application/json; charset=utf-8');
        req.response.write(jsonEncode({'ok': true, 'files': files}));
      } catch (_) {
        req.response.statusCode = HttpStatus.ok;
        req.response.headers.set('Content-Type', 'application/json; charset=utf-8');
        req.response.write('{"ok":true,"files":[]}');
      }
      await req.response.close();
      return;
    }
    if (!_offlineNameRe.hasMatch(name)) {
      req.response.statusCode = HttpStatus.badRequest;
      await req.response.close();
      return;
    }
    final file = File('${dir.path}/$name');
    try {
      if (req.method == 'POST') {
        if (await file.exists() && await file.length() > 10000) {
          req.response.statusCode = HttpStatus.ok;
          req.response.headers.set('Content-Type', 'application/json');
          req.response.write('{"ok":true,"cached":true}');
          await req.response.close();
          return;
        }
        final tmp = File('${file.path}.tmp.${DateTime.now().microsecondsSinceEpoch}');
        final sink = tmp.openWrite();
        var total = 0;
        var aborted = false;
        try {
          await for (final chunk in req) {
            total += chunk.length;
            if (total > _maxOfflineBodyBytes) {
              aborted = true;
              break;
            }
            sink.add(chunk);
          }
          await sink.flush();
        } finally {
          await sink.close();
        }
        if (aborted) {
          try {
            if (await tmp.exists()) await tmp.delete();
          } catch (_) {}
          req.response.statusCode = HttpStatus.requestEntityTooLarge;
          await req.response.close();
          return;
        }
        if (total < 10000) {
          try {
            if (await tmp.exists()) await tmp.delete();
          } catch (_) {}
          req.response.statusCode = HttpStatus.badRequest;
          await req.response.close();
          return;
        }
        await tmp.rename(file.path);
        req.response.statusCode = HttpStatus.ok;
        req.response.headers.set('Content-Type', 'application/json');
        req.response.write('{"ok":true}');
        await req.response.close();
        return;
      }
      if (req.method == 'DELETE') {
        if (await file.exists()) await file.delete();
        req.response.statusCode = HttpStatus.ok;
        await req.response.close();
        return;
      }
      if (req.method == 'GET' || req.method == 'HEAD') {
        if (!await file.exists()) {
          req.response.statusCode = HttpStatus.notFound;
          await req.response.close();
          return;
        }
        final len = await file.length();
        if (len <= 0) {
          req.response.statusCode = HttpStatus.notFound;
          await req.response.close();
          return;
        }
        final mime = name.endsWith('.m4a') ? 'audio/mp4' : 'audio/mpeg';
        req.response.headers.set('Content-Type', mime);
        req.response.headers.set('Accept-Ranges', 'bytes');
        req.response.headers.set('Cache-Control', 'no-cache');
        final rangeHdr = req.headers.value(HttpHeaders.rangeHeader);
        var start = 0;
        var end = len - 1;
        var partial = false;
        if (rangeHdr != null && rangeHdr.startsWith('bytes=')) {
          final parts = rangeHdr.substring(6).split(',')[0].trim().split('-');
          if (parts.length == 2) {
            final s = int.tryParse(parts[0].trim());
            final e = int.tryParse(parts[1].trim());
            if (s != null) {
              if (s < 0 || s >= len || (e != null && e < s)) {
                req.response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
                req.response.headers.set(HttpHeaders.contentRangeHeader, 'bytes */$len');
                await req.response.close();
                return;
              }
              start = s;
              end = (e != null && e < len) ? e : len - 1;
              partial = true;
            } else if (e != null && e > 0) {
              start = (len - e).clamp(0, len - 1);
              end = len - 1;
              partial = true;
            } else {
              req.response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
              req.response.headers.set(HttpHeaders.contentRangeHeader, 'bytes */$len');
              await req.response.close();
              return;
            }
          }
        }
        final chunkLen = (end - start) + 1;
        req.response.statusCode = partial ? HttpStatus.partialContent : HttpStatus.ok;
        req.response.headers.set(HttpHeaders.contentLengthHeader, chunkLen.toString());
        if (partial) {
          req.response.headers.set(HttpHeaders.contentRangeHeader, 'bytes $start-$end/$len');
        }
        if (req.method == 'HEAD') {
          await req.response.close();
          return;
        }
        await req.response.addStream(file.openRead(start, end + 1));
        await req.response.close();
        return;
      }
      req.response.statusCode = HttpStatus.methodNotAllowed;
      await req.response.close();
    } catch (_) {
      try {
        req.response.statusCode = HttpStatus.internalServerError;
        await req.response.close();
      } catch (_) {}
    }
  }

  Future<void> stop() async {
    _http.close(force: true);
    await _server?.close(force: true);
    _server = null;
  }
}
