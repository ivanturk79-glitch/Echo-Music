import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

/// Лёгкий локальный HTTP-сервер на 127.0.0.1:random для раздачи
/// оригинального index.html (с поддержкой встроенных OTA-обновлений) и шрифтов Onest/Unbounded.
class LocalWwwServer {
  HttpServer? _server;
  int _port = 0;
  File? _otaFile;

  String get indexUrl => 'http://127.0.0.1:$_port/index.html';

  Future<void> start() async {
    if (_server != null) return;
    try {
      final dir = await getApplicationDocumentsDirectory();
      _otaFile = File('${dir.path}/nox_ota_index.html');
    } catch (_) {}
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _port = _server!.port;
    _server!.listen(_handleRequest);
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
    await _server?.close(force: true);
    _server = null;
  }
}
