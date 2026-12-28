import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import '../models/track.dart';
import 'storage_service.dart';

class NoxApi extends ChangeNotifier {
  static const String localTermuxUrl = 'http://127.0.0.1:8000';
  static const String cloudPubUrl = 'https://jointly-endorsing-grison.cloudpub.ru';
  static const String tunaUrl = 'https://silent-lynx-9669.a.tuna.free';

  String _baseUrl = cloudPubUrl;
  String _sessionToken = '';
  int _sessionExpiresAt = 0;
  bool _connected = false;
  int _latencyMs = 0;
  String _connectionLabel = 'Подключение...';

  final http.Client _client = http.Client();

  String get baseUrl => _baseUrl;
  bool get isConnected => _connected;
  bool get isLocal => _baseUrl == localTermuxUrl;
  int get latencyMs => _latencyMs;
  String get connectionLabel => _connectionLabel;

  Map<String, String> get streamHeaders {
    final h = <String, String>{
      'User-Agent': 'NoxFlutter/1.0',
      'tuna-skip-browser-warning': '1',
    };
    if (_sessionToken.isNotEmpty) {
      h['X-Nox-Session'] = _sessionToken;
    }
    return h;
  }

  Future<void> init() async {
    await detectBestServer();
  }

  Future<bool> detectBestServer() async {
    final candidates = <String>[
      if (!kIsWeb && Platform.isAndroid) localTermuxUrl,
      cloudPubUrl,
      tunaUrl,
    ];

    for (final url in candidates) {
      final sw = Stopwatch()..start();
      try {
        final timeout = url == localTermuxUrl
            ? const Duration(milliseconds: 450)
            : const Duration(milliseconds: 3000);
        final res = await _client
            .get(Uri.parse('$url/api/health'), headers: {
              'User-Agent': 'NoxFlutter/1.0',
              'tuna-skip-browser-warning': '1',
            })
            .timeout(timeout);
        if (res.statusCode == 200) {
          sw.stop();
          _baseUrl = url;
          _connected = true;
          _latencyMs = sw.elapsedMilliseconds;
          if (url == localTermuxUrl) {
            _connectionLabel = 'Локальный Termux • ${_latencyMs} мс';
          } else if (url == cloudPubUrl) {
            _connectionLabel = 'CloudPub RU • ${_latencyMs} мс';
          } else {
            _connectionLabel = 'Tuna RU • ${_latencyMs} мс';
          }
          await ensureSession();
          notifyListeners();
          return true;
        }
      } catch (_) {}
    }

    _connected = false;
    _connectionLabel = 'Нет связи с сервером';
    notifyListeners();
    return false;
  }

  Future<String> ensureSession() async {
    final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    if (_sessionToken.isNotEmpty && _sessionExpiresAt > nowSec + 120) {
      return _sessionToken;
    }
    try {
      final res = await _client
          .post(
            Uri.parse('$_baseUrl/api/session'),
            headers: {
              'Content-Type': 'application/json',
              'User-Agent': 'NoxFlutter/1.0',
              'tuna-skip-browser-warning': '1',
            },
            body: jsonEncode({'install_id': 'nox-flutter-client-v1'}),
          )
          .timeout(const Duration(seconds: 6));
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        final tok = (data['token'] ?? '').toString();
        if (tok.isNotEmpty) {
          _sessionToken = tok;
          _sessionExpiresAt =
              (data['expires_at'] is num ? (data['expires_at'] as num).toInt() : nowSec + 3600);
          return _sessionToken;
        }
      }
    } catch (_) {}
    return _sessionToken;
  }

  String buildStreamUrl(Track t) {
    final tokParam = _sessionToken.isNotEmpty
        ? '&tok=${Uri.encodeQueryComponent(_sessionToken)}'
        : '';

    // 1. Приоритет — быстрый студийный MP3 320 kbps (~0.4с, без yt-dlp/deno!)
    if (t.mp3Url.isNotEmpty) {
      return '$_baseUrl/api/stream?src=mp3&url=${Uri.encodeQueryComponent(t.mp3Url)}&proxy=1$tokParam';
    }
    // 2. YouTube Music
    if (t.vid.isNotEmpty) {
      return '$_baseUrl/api/stream?src=yt&id=${Uri.encodeQueryComponent(t.vid)}$tokParam';
    }
    // 3. SoundCloud (через прокси сервера + ciadpi для РФ без VPN)
    if (t.scUrl.isNotEmpty) {
      return '$_baseUrl/api/stream?src=sc&url=${Uri.encodeQueryComponent(t.scUrl)}&proxy=1$tokParam';
    }
    // 4. Готовый URL от сервера
    if (t.rawUrl.startsWith('/api/stream')) {
      final sep = t.rawUrl.contains('?') ? '&' : '?';
      return '$_baseUrl${t.rawUrl}${tokParam.isNotEmpty ? '$sep${tokParam.substring(1)}' : ''}';
    }
    if (t.rawUrl.startsWith('http://') || t.rawUrl.startsWith('https://')) {
      final uri = Uri.tryParse(t.rawUrl);
      if (uri != null && uri.path.contains('/api/stream')) {
        final q = uri.query;
        final hasTok = uri.queryParameters.containsKey('tok');
        return '$_baseUrl${uri.path}?$q${(!hasTok && tokParam.isNotEmpty) ? tokParam : ''}';
      }
      return t.rawUrl;
    }
    return '';
  }

  String buildCoverUrl(String rawCover) {
    final s = rawCover.trim();
    if (s.isEmpty || !s.startsWith('http')) return '';
    final lower = s.toLowerCase();
    // Проксируем заблокированные/замедленные в РФ хосты через /api/img (+ ciadpi + дисковый кэш!)
    if (lower.contains('sndcdn.com') ||
        lower.contains('googleusercontent.com') ||
        lower.contains('ggpht.com') ||
        lower.contains('ytimg.com')) {
      return '$_baseUrl/api/img?u=${Uri.encodeQueryComponent(s)}';
    }
    return s;
  }

  Future<List<Track>> search(String query, {String src = 'all'}) async {
    final q = query.trim();
    if (q.isEmpty) return [];
    await ensureSession();
    try {
      final uri = Uri.parse('$_baseUrl/api/search').replace(queryParameters: {
        'q': q,
        'src': src,
        'sc_proxy': '1',
      });
      final res = await _client
          .get(uri, headers: streamHeaders)
          .timeout(const Duration(seconds: 10));
      if (res.statusCode == 200) {
        final body = jsonDecode(res.body);
        final list = body is List
            ? body
            : (body is Map<String, dynamic> && body['tracks'] is List
                ? body['tracks'] as List
                : const []);
        return list
            .whereType<Map<String, dynamic>>()
            .map(Track.fromJson)
            .toList();
      }
    } catch (_) {}
    return [];
  }

  Future<List<String>> suggest(String query) async {
    final q = query.trim();
    if (q.length < 2) return [];
    try {
      final uri = Uri.parse('$_baseUrl/api/search/suggest')
          .replace(queryParameters: {'q': q});
      final res = await _client
          .get(uri, headers: streamHeaders)
          .timeout(const Duration(seconds: 3));
      if (res.statusCode == 200) {
        final body = jsonDecode(res.body);
        final items = body is List
            ? body
            : (body is Map<String, dynamic>
                ? (body['items'] ?? body['suggestions'] ?? const [])
                : const []);
        if (items is List) {
          return items.map((e) => e.toString()).where((s) => s.isNotEmpty).take(6).toList();
        }
      }
    } catch (_) {}
    return [];
  }

  Future<Track?> resolveTrack(Track t, {String prefer = ''}) async {
    await ensureSession();
    try {
      final params = <String, String>{
        'artist': t.artist,
        'title': t.title,
        'sc_proxy': '1',
      };
      if (t.duration > 30) params['dur'] = '${t.duration}';
      if (prefer.isNotEmpty) params['prefer'] = prefer;
      final uri = Uri.parse('$_baseUrl/api/resolve_track')
          .replace(queryParameters: params);
      final res = await _client
          .get(uri, headers: streamHeaders)
          .timeout(const Duration(seconds: 8));
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        if (data['ok'] == true && data['track'] is Map<String, dynamic>) {
          final resolved = Track.fromJson(data['track'] as Map<String, dynamic>);
          return t.copyWith(
            src: resolved.src,
            vid: resolved.vid.isNotEmpty ? resolved.vid : t.vid,
            mp3Url: resolved.mp3Url.isNotEmpty ? resolved.mp3Url : t.mp3Url,
            scUrl: resolved.scUrl.isNotEmpty ? resolved.scUrl : t.scUrl,
            rawUrl: resolved.rawUrl.isNotEmpty ? resolved.rawUrl : t.rawUrl,
            cover: resolved.cover.isNotEmpty ? resolved.cover : t.cover,
            duration: resolved.duration > 0 ? resolved.duration : t.duration,
          );
        }
      }
    } catch (_) {}
    return null;
  }

  Future<void> preresolve(Track t) async {
    try {
      Map<String, String>? params;
      if (t.mp3Url.isNotEmpty) {
        params = {'src': 'mp3', 'url': t.mp3Url};
      } else if (t.vid.isNotEmpty) {
        params = {'src': 'yt', 'id': t.vid};
      } else if (t.scUrl.isNotEmpty) {
        params = {'src': 'sc', 'url': t.scUrl};
      }
      if (params == null) return;
      final uri = Uri.parse('$_baseUrl/api/preresolve')
          .replace(queryParameters: params);
      await _client
          .get(uri, headers: streamHeaders)
          .timeout(const Duration(seconds: 4));
    } catch (_) {}
  }

  Future<List<Track>> loadWaveTracks({String mood = 'Все'}) async {
    const moodQueries = <String, List<String>>{
      'Все': ['MACAN', 'Скриптонит', 'Miyagi', 'Баста'],
      'Заряд': ['Big Baby Tape', 'Aarne', 'Travis Scott'],
      'Фокус': ['Miyagi', 'The Weeknd', 'Lofi beats'],
      'Ночь': ['Скриптонит', 'Markul', 'Joji'],
      'Грусть': ['Три дня дождя', 'Пицца', 'Монеточка'],
    };
    final queries = List<String>.from(moodQueries[mood] ?? moodQueries['Все']!);
    queries.shuffle();
    final futures = queries.take(3).map((q) => search(q, src: 'all'));
    final batches = await Future.wait(futures);
    final seen = <String>{};
    final out = <Track>[];
    for (final list in batches) {
      for (final tr in list) {
        if (seen.add(tr.stableKey)) {
          out.add(tr);
        }
      }
    }
    out.shuffle();
    return out.take(24).toList();
  }

  final Map<String, Color> _accentCache = {};

  Future<Color> extractAccentColor(String rawCover) async {
    final url = buildCoverUrl(rawCover);
    if (url.isEmpty) return const Color(0xFF4C3B6E);
    if (_accentCache.containsKey(url)) return _accentCache[url]!;
    try {
      final res = await _client
          .get(Uri.parse(url), headers: streamHeaders)
          .timeout(const Duration(seconds: 4));
      if (res.statusCode == 200 && res.bodyBytes.isNotEmpty) {
        final codec = await ui.instantiateImageCodec(
          res.bodyBytes,
          targetWidth: 10,
          targetHeight: 10,
        );
        final frame = await codec.getNextFrame();
        final data = await frame.image.toByteData(format: ui.ImageByteFormat.rawRgba);
        frame.image.dispose();
        codec.dispose();
        if (data != null) {
          int rSum = 0, gSum = 0, bSum = 0, cnt = 0;
          final bytes = data.buffer.asUint8List();
          for (int i = 0; i + 3 < bytes.length; i += 4) {
            final r = bytes[i], g = bytes[i + 1], b = bytes[i + 2];
            if (r + g + b < 45 || r + g + b > 710) continue;
            rSum += r;
            gSum += g;
            bSum += b;
            cnt++;
          }
          if (cnt > 0) {
            final col = Color.fromARGB(
              255,
              (rSum ~/ cnt).clamp(45, 220),
              (gSum ~/ cnt).clamp(45, 220),
              (bSum ~/ cnt).clamp(45, 220),
            );
            _accentCache[url] = col;
            return col;
          }
        }
      }
    } catch (_) {}
    return const Color(0xFF4C3B6E);
  }

  Future<List<String>> translateLyrics(List<String> lines) async {
    if (lines.isEmpty) return const [];
    await ensureSession();
    try {
      final res = await _client
          .post(
            Uri.parse('$_baseUrl/api/translate_lyrics'),
            headers: {...streamHeaders, 'Content-Type': 'application/json'},
            body: jsonEncode({'lines': lines, 'to': 'ru'}),
          )
          .timeout(const Duration(seconds: 10));
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        final tr = data['translated'];
        if (tr is List) {
          return tr.map((e) => e.toString()).toList();
        }
      }
    } catch (_) {}
    return const [];
  }

  Future<String> syncNoxAccount(String code, StorageService storage) async {
    final clean = code.trim();
    if (clean.length < 3) return 'Введите код аккаунта Nox';
    await ensureSession();
    try {
      final res = await _client
          .post(
            Uri.parse('$_baseUrl/api/account'),
            headers: {...streamHeaders, 'Content-Type': 'application/json'},
            body: jsonEncode({
              'action': 'login',
              'login': clean,
              'name': clean,
            }),
          )
          .timeout(const Duration(seconds: 8));
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        final favsRaw = data['favs'] ?? data['liked'];
        final plsRaw = data['playlists'] ?? data['pls'];
        final likes = <Track>[];
        if (favsRaw is List) {
          for (final item in favsRaw) {
            if (item is Map<String, dynamic>) likes.add(Track.fromJson(item));
          }
        }
        final pls = <UserPlaylist>[];
        if (plsRaw is List) {
          for (final item in plsRaw) {
            if (item is Map<String, dynamic>) pls.add(UserPlaylist.fromJson(item));
          }
        }
        await storage.setAccountCode(clean);
        await storage.mergeCloudLibrary(cloudLikes: likes, cloudPlaylists: pls);
        return 'Синхронизировано: ${likes.length} любимых, ${pls.length} плейлистов';
      }
      return 'Аккаунт не найден (HTTP ${res.statusCode})';
    } catch (_) {
      return 'Ошибка сети при синхронизации';
    }
  }
}
