import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

/// Локальный HTTP-сервер на 127.0.0.1:random:
/// 1. Раздаёт оригинальный index.html (с поддержкой OTA) и шрифты Onest/Unbounded.
/// 2. Проксирует same-origin /api/* на локальный Termux (127.0.0.1:8000, 5мс) или CloudPub
///    через пул постоянных keep-alive соединений (0 CORS, 0 OPTIONS preflight!).
/// 3. Отдаёт потоковое аудио /nox-stream.(m4a|mp3|m3u8)?u=... с пробросом Range / 206,
///    гарантируя правильное расширение файла для iOS AVPlayer (-11828 fix) и Android ExoPlayer.
class LocalWwwServer {
  static const String cloudPubBase = 'https://jointly-endorsing-grison.cloudpub.ru';
  static const String localTermuxBase = 'http://127.0.0.1:8000';
  static const String _ua =
      'Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148';

  HttpServer? _server;
  int _port = 0;
  File? _otaFile;
  bool useLocalTermux = false;

  late final HttpClient _http = HttpClient()
    ..connectionTimeout = const Duration(seconds: 8)
    ..idleTimeout = const Duration(seconds: 45)
    ..maxConnectionsPerHost = 12
    ..autoUncompress = false;

  String get originUrl => 'http://127.0.0.1:$_port';
  String get indexUrl => '$originUrl/index.html';
  String get activeUpstreamBase => useLocalTermux ? localTermuxBase : cloudPubBase;

  Future<void> start() async {
    if (_server != null) return;
    try {
      final dir = await getApplicationDocumentsDirectory();
      _otaFile = File('${dir.path}/nox_ota_index.html');
    } catch (_) {}
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _port = _server!.port;
    _server!.listen(_handleRequest, onError: (_) {});
  }

  /// Превращает локальный или относительный URL в реальный upstream URL (без петель на самого себя).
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
    return u;
  }

  /// Оборачивает аудио-ссылку в локальный потоковый URL с явным расширением (.m4a / .mp3)
  /// для мгновенного нативного воспроизведения в iOS AVPlayer и Android ExoPlayer.
  String buildNativeStreamUrl(String rawUrl) {
    final upstream = resolveUpstreamUrl(rawUrl);
    if (upstream.isEmpty) return '';
    final lower = upstream.toLowerCase();
    // HLS плейлисты (.m3u8) уже имеют расширение и относительные сегменты — отдаём напрямую!
    if (lower.contains('.m3u8')) {
      return upstream;
    }
    final isM4a = lower.contains('src=yt') || lower.contains('.m4a') || lower.contains('mime=audio%2Fmp4');
    final ext = isM4a ? 'm4a' : 'mp3';
    return '$originUrl/nox-stream.$ext?u=${Uri.encodeQueryComponent(upstream)}';
  }

  /// Фоновый прогрев первых 64 КБ следующего трека (прогревает TLS + кэш на сервере).
  Future<void> warmStream(String rawUrl) async {
    final upstream = resolveUpstreamUrl(rawUrl);
    if (upstream.isEmpty || !upstream.startsWith('http')) return;
    try {
      final uri = Uri.parse(upstream);
      final req = await _http.getUrl(uri).timeout(const Duration(seconds: 6));
      req.headers.set('User-Agent', _ua);
      req.headers.set('Range', 'bytes=0-65535');
      if (upstream.contains('tuna.free') || upstream.contains('tuna.am')) {
        req.headers.set('X-Tuna-Skip-Browser-Warning', 'true');
      }
      if (upstream.contains('hitmotop') || upstream.contains('deliciouspeaches') || upstream.contains('hitmcdn')) {
        req.headers.set('Referer', 'https://rus.hitmotop.com/');
      }
      final resp = await req.close().timeout(const Duration(seconds: 6));
      await resp.drain<void>().timeout(const Duration(seconds: 4));
    } catch (_) {}
  }

  Future<bool> saveOtaHtml(String html) async {
    if (html.length < 10000 || !html.contains('<html')) return false;
    final f = _otaFile;
    if (f == null) return false;
    final tmp = File('${f.path}.tmp');
    await tmp.writeAsBytes(utf8.encode(html), flush: true);
    await tmp.rename(f.path);
    return true;
  }

  Future<void> _handleRequest(HttpRequest req) async {
    final path = req.uri.path;

    if (req.method == 'OPTIONS') {
      _setCors(req.response);
      req.response.statusCode = HttpStatus.noContent;
      await req.response.close();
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

  void _setCors(HttpResponse res) {
    res.headers.set('Access-Control-Allow-Origin', '*');
    res.headers.set('Access-Control-Allow-Methods', 'GET, POST, HEAD, OPTIONS');
    res.headers.set('Access-Control-Allow-Headers', 'Content-Type, X-Nox-Session, Range');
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
      await for (final chunk in req) {
        builder.add(chunk);
      }
      bodyBytes = builder.takeBytes();
    }

    final candidates = <String>[
      if (useLocalTermux) localTermuxBase,
      cloudPubBase,
    ];

    HttpClientResponse? upResp;
    for (final base in candidates) {
      try {
        final targetUri = Uri.parse('$base$pathAndQuery');
        final upReq = await _http.openUrl(req.method, targetUri).timeout(
              Duration(milliseconds: base == localTermuxBase ? 900 : 12000),
            );
        upReq.followRedirects = true;
        upReq.headers.set('User-Agent', _ua);
        for (final h in const ['content-type', 'x-nox-session', 'range', 'accept']) {
          final val = req.headers.value(h);
          if (val != null && val.isNotEmpty) {
            upReq.headers.set(h, val);
          }
        }
        if (bodyBytes != null && bodyBytes.isNotEmpty) {
          upReq.contentLength = bodyBytes.length;
          upReq.add(bodyBytes);
        }
        upResp = await upReq.close().timeout(const Duration(seconds: 15));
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
        'content-length',
        'content-range',
        'accept-ranges',
        'cache-control',
        'x-nox-corrected-query',
        'x-nox-lyrics-match',
      ]) {
        final v = upResp.headers.value(h);
        if (v != null && v.isNotEmpty) {
          req.response.headers.set(h, v);
        }
      }
      await upResp.pipe(req.response);
    } catch (_) {
      try {
        await req.response.close();
      } catch (_) {}
    }
  }

  Future<void> _proxyAudioStream(HttpRequest req) async {
    final rawTarget = req.uri.queryParameters['u'] ?? '';
    final target = resolveUpstreamUrl(rawTarget);
    if (target.isEmpty || !target.startsWith('http')) {
      req.response.statusCode = HttpStatus.badRequest;
      await req.response.close();
      return;
    }

    try {
      final upReq = await _http.openUrl(req.method, Uri.parse(target)).timeout(const Duration(seconds: 14));
      upReq.followRedirects = true;
      upReq.headers.set('User-Agent', _ua);
      final range = req.headers.value('range');
      if (range != null && range.isNotEmpty) {
        upReq.headers.set('Range', range);
      }
      if (target.contains('tuna.free') || target.contains('tuna.am')) {
        upReq.headers.set('X-Tuna-Skip-Browser-Warning', 'true');
      }
      if (target.contains('hitmotop') || target.contains('deliciouspeaches') || target.contains('hitmcdn')) {
        upReq.headers.set('Referer', 'https://rus.hitmotop.com/');
      }

      final upResp = await upReq.close().timeout(const Duration(seconds: 16));
      _setCors(req.response);
      req.response.statusCode = upResp.statusCode;

      final fallbackCt = req.uri.path.endsWith('.m4a') ? 'audio/mp4' : 'audio/mpeg';
      final upCt = upResp.headers.value('content-type') ?? '';
      req.response.headers.set(
        'Content-Type',
        (upCt.isNotEmpty && !upCt.contains('text/html') && !upCt.contains('octet-stream')) ? upCt : fallbackCt,
      );

      for (final h in const ['content-length', 'content-range', 'accept-ranges']) {
        final v = upResp.headers.value(h);
        if (v != null && v.isNotEmpty) {
          req.response.headers.set(h, v);
        }
      }
      await upResp.pipe(req.response);
    } catch (_) {
      try {
        req.response.statusCode = HttpStatus.badGateway;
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

      if (rel == '/index.html' && _otaFile != null && await _otaFile!.exists()) {
        final otaBytes = await _otaFile!.readAsBytes();
        if (otaBytes.length > 10000) {
          req.response.statusCode = HttpStatus.ok;
          req.response.headers.set('Content-Type', 'text/html; charset=utf-8');
          req.response.headers.set('Cache-Control', 'no-cache, no-store');
          req.response.add(otaBytes);
          await req.response.close();
          return;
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

  Future<void> stop() async {
    _http.close(force: true);
    await _server?.close(force: true);
    _server = null;
  }
}
