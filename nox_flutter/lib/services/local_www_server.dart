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

  static final RegExp _anyLoopbackApiRe = RegExp(r'^http://127\.0\.0\.1:\d+(/api/.*)$', caseSensitive: false);
  static final RegExp _tunnelStreamRe = RegExp(
    r'^https?://(?:127\.0\.0\.1:\d+|[^/]+\.(?:cloudpub\.ru|tuna\.free|tuna\.am|trycloudflare\.com|lhr\.life))(/api/stream.*)$',
    caseSensitive: false,
  );

  final String _streamToken = _genNonce();
  final Map<String, _YtDirectEntry> _ytDirectCache = <String, _YtDirectEntry>{};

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
  String get activeUpstreamBase => useLocalTermux ? localTermuxBase : bestTunnelBase;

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
    try {
      _server = await HttpServer.bind(InternetAddress.loopbackIPv4, preferredPort, shared: true);
    } catch (_) {
      _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    }
    _port = _server!.port;
    _server!.listen(_handleRequest, onError: (_) {});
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
      return '$originUrl$trimmed';
    }
    if (_port > 0 && trimmed.startsWith('$originUrl/_nox_off/')) {
      return trimmed;
    }
    final upstream = resolveUpstreamUrl(rawUrl);
    if (upstream.isEmpty) return '';
    final lower = upstream.toLowerCase();
    if (lower.contains('.m3u8')) {
      return upstream;
    }
    final isM4a = lower.contains('src=yt') || lower.contains('.m4a') || lower.contains('mime=audio%2Fmp4');
    final ext = isM4a ? 'm4a' : 'mp3';
    return '$originUrl/nox-stream.$ext?u=${Uri.encodeQueryComponent(upstream)}&t=$_streamToken';
  }

  /// Прямой VPN Fast-Path для YouTube: когда на телефоне включён VPN, получаем прямой googlevideo.com
  /// через Innertube ANDROID_VR/IOS прямо с телефона (~250мс), без двойного прыжка через РФ-туннель!
  Future<_YtDirectEntry?> _resolveYtDirectVpn(String vid) async {
    if (!vpnOn || useLocalTermux || vid.length != 11) return null;
    final cached = _ytDirectCache[vid];
    if (cached != null && DateTime.now().isBefore(cached.expiresAt)) {
      return cached;
    }

    const clients = <List<dynamic>>[
      [
        'ANDROID_VR',
        '1.60.19',
        'com.google.android.apps.youtube.vr.oculus/1.60.19 (Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip',
        {'deviceMake': 'Oculus', 'deviceModel': 'Quest 3', 'osName': 'Android', 'osVersion': '12L'},
      ],
      [
        'IOS',
        '19.45.4',
        'com.google.ios.youtube/19.45.4 (iPhone16,2; U; CPU iOS 18_1_0 like Mac OS X;)',
        {'deviceMake': 'Apple', 'deviceModel': 'iPhone16,2', 'osName': 'iPhone', 'osVersion': '18.1.0'},
      ],
    ];

    for (final c in clients) {
      try {
        final req = await _http
            .postUrl(Uri.parse('https://www.youtube.com/youtubei/v1/player?prettyPrint=false'))
            .timeout(const Duration(milliseconds: 2200));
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
        final resp = await req.close().timeout(const Duration(milliseconds: 2400));
        if (resp.statusCode != 200) {
          await resp.drain<void>();
          continue;
        }
        final txt = await utf8.decodeStream(resp).timeout(const Duration(milliseconds: 2400));
        final data = jsonDecode(txt);
        if (data is! Map<String, dynamic>) continue;
        final ps = data['playabilityStatus'];
        if (ps is! Map || ps['status'] != 'OK') continue;
        final sd = data['streamingData'];
        if (sd is! Map) continue;
        final af = sd['adaptiveFormats'];
        if (af is! List) continue;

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
          final entry = _YtDirectEntry(
            bestUrl,
            c[2] as String,
            DateTime.now().add(const Duration(minutes: 20)),
          );
          if (_ytDirectCache.length > 60) {
            _ytDirectCache.remove(_ytDirectCache.keys.first);
          }
          _ytDirectCache[vid] = entry;
          return entry;
        }
      } catch (_) {}
    }
    return null;
  }

  /// Фоновый прогрев первых 64 КБ следующего трека (прогревает TLS + кэш на сервере или VPN Innertube).
  Future<void> warmStream(String rawUrl) async {
    final upstream = resolveUpstreamUrl(rawUrl);
    if (upstream.isEmpty || !upstream.startsWith('http')) return;
    try {
      final parsed = Uri.parse(upstream);
      if (vpnOn && !useLocalTermux && parsed.path.startsWith('/api/stream') && parsed.queryParameters['src'] == 'yt') {
        final vid = parsed.queryParameters['id'] ?? '';
        if (vid.length == 11) {
          await _resolveYtDirectVpn(vid);
          return;
        }
      }
      final req = await _http.getUrl(parsed).timeout(const Duration(seconds: 5));
      req.headers.set('User-Agent', _ua);
      req.headers.set('accept-encoding', 'identity');
      req.headers.set('Range', 'bytes=0-65535');
      if (upstream.contains('tuna.free') || upstream.contains('tuna.am')) {
        req.headers.set('X-Tuna-Skip-Browser-Warning', 'true');
      }
      if (upstream.contains('hitmotop') || upstream.contains('deliciouspeaches') || upstream.contains('hitmcdn')) {
        req.headers.set('Referer', 'https://rus.hitmotop.com/');
      }
      final resp = await req.close().timeout(const Duration(seconds: 5));
      await resp.drain<void>().timeout(const Duration(seconds: 4));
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

  Future<void> _handleOtaUpload(HttpRequest req) async {
    _setCors(req.response);
    req.response.headers.set('Content-Type', 'application/json; charset=utf-8');
    final origin = (req.headers.value('origin') ?? '').trim();
    if (origin.isNotEmpty && origin != originUrl) {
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
    if (origin.isNotEmpty && origin != originUrl) {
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
        final raw = await utf8.decoder.bind(req).join();
        if (raw.length > 8192) {
          req.response.statusCode = HttpStatus.requestEntityTooLarge;
          req.response.write('{"ok":false}');
        } else if (raw.trim().isEmpty || raw.trim() == 'null' || raw.trim() == '{}') {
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
    res.headers.set('Access-Control-Allow-Methods', 'GET, POST, HEAD, OPTIONS');
    res.headers.set('Access-Control-Allow-Headers', 'Content-Type, X-Nox-Session, X-Tg-Init-Data, Range');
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
    HttpClientResponse? upResp;
    for (var i = 0; i < candidates.length; i++) {
      final base = candidates[i];
      final isLast = i == candidates.length - 1;
      try {
        final targetUri = Uri.parse('$base$pathAndQuery');
        final connMs = base == localTermuxBase ? 900 : (isLast ? 10000 : 3500);
        final upReq = await _http.openUrl(req.method, targetUri).timeout(Duration(milliseconds: connMs));
        upReq.followRedirects = true;
        upReq.headers.set('User-Agent', _ua);
        if (base.contains('tuna.free') || base.contains('tuna.am')) {
          upReq.headers.set('X-Tuna-Skip-Browser-Warning', 'true');
        }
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
        if (!isLast && (resp.statusCode >= 502 || ct.contains('text/html'))) {
          await resp.drain<void>();
          continue;
        }
        if (base == tunaBase || base == cloudPubBase) {
          bestTunnelBase = base;
        }
        upResp = resp;
        break;
      } catch (_) {
        if (base == localTermuxBase) {
          useLocalTermux = false;
        }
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
    if (target.isEmpty || !target.startsWith('http')) {
      req.response.statusCode = HttpStatus.badRequest;
      await req.response.close();
      return;
    }

    // Формируем список кандидатов потока:
    // 1) При включённом VPN для YouTube — прямой googlevideo.com (0 прыжков через РФ!)
    // 2) Если это наш серверный /api/stream — failover между самым быстрым туннелем и резервным!
    final attempts = <Map<String, String>>[];
    final parsedTarget = Uri.tryParse(target);
    if (vpnOn &&
        !useLocalTermux &&
        parsedTarget != null &&
        parsedTarget.path.startsWith('/api/stream') &&
        parsedTarget.queryParameters['src'] == 'yt') {
      final vid = parsedTarget.queryParameters['id'] ?? '';
      if (vid.length == 11) {
        final direct = await _resolveYtDirectVpn(vid);
        if (direct != null) {
          attempts.add({'url': direct.url, 'ua': direct.userAgent, 'vid': vid, 'direct': '1'});
        }
      }
    }

    final tm = _tunnelStreamRe.firstMatch(target);
    if (tm != null) {
      final tail = tm.group(1)!;
      for (final base in _orderedUpstreams()) {
        attempts.add({'url': '$base$tail', 'ua': _ua, 'base': base});
      }
    } else {
      attempts.add({'url': target, 'ua': _ua});
    }

    HttpClientResponse? upResp;
    for (var i = 0; i < attempts.length; i++) {
      final att = attempts[i];
      final attUrl = att['url']!;
      final isLast = i == attempts.length - 1;
      try {
        final timeoutSec = isLast ? 14 : 4;
        final upReq = await _http.openUrl(req.method, Uri.parse(attUrl)).timeout(Duration(seconds: timeoutSec));
        upReq.followRedirects = true;
        upReq.headers.set('User-Agent', att['ua'] ?? _ua);
        upReq.headers.set('accept-encoding', 'identity');
        final range = req.headers.value('range');
        if (range != null && range.isNotEmpty) {
          upReq.headers.set('Range', range);
        }
        if (attUrl.contains('tuna.free') || attUrl.contains('tuna.am')) {
          upReq.headers.set('X-Tuna-Skip-Browser-Warning', 'true');
        }
        if (attUrl.contains('hitmotop') || attUrl.contains('deliciouspeaches') || attUrl.contains('hitmcdn')) {
          upReq.headers.set('Referer', 'https://rus.hitmotop.com/');
        }
        final resp = await upReq.close().timeout(Duration(seconds: isLast ? 16 : 6));
        final upCt = (resp.headers.value('content-type') ?? '').toLowerCase();
        if (upCt.contains('text/html') || resp.statusCode >= 500 || (att['direct'] == '1' && resp.statusCode == 403)) {
          if (att['direct'] == '1' && att['vid'] != null) {
            _ytDirectCache.remove(att['vid']);
          }
          await resp.drain<void>();
          if (!isLast) continue;
          _setCors(req.response);
          req.response.statusCode = HttpStatus.badGateway;
          await req.response.close();
          return;
        }
        final b = att['base'];
        if (b == tunaBase || b == cloudPubBase) {
          bestTunnelBase = b!;
        }
        upResp = resp;
        break;
      } catch (_) {
        if (att['base'] == localTermuxBase) {
          useLocalTermux = false;
        }
      }
    }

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
    final dir = _offlineDir;
    if (dir == null) {
      req.response.statusCode = HttpStatus.serviceUnavailable;
      await req.response.close();
      return;
    }
    final name = req.uri.path.substring('/_nox_off/'.length);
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
          req.response.write('{"ok":true,"cached":true}');
          await req.response.close();
          return;
        }
        final builder = BytesBuilder(copy: false);
        var total = 0;
        await for (final chunk in req) {
          total += chunk.length;
          if (total > _maxOfflineBodyBytes) {
            req.response.statusCode = HttpStatus.requestEntityTooLarge;
            await req.response.close();
            return;
          }
          builder.add(chunk);
        }
        final bytes = builder.takeBytes();
        if (bytes.length < 10000) {
          req.response.statusCode = HttpStatus.badRequest;
          await req.response.close();
          return;
        }
        final tmp = File('${file.path}.tmp');
        await tmp.writeAsBytes(bytes, flush: true);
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
              start = s.clamp(0, len - 1);
              end = (e != null ? e : len - 1).clamp(start, len - 1);
              partial = true;
            } else if (e != null && e > 0) {
              start = (len - e).clamp(0, len - 1);
              end = len - 1;
              partial = true;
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
