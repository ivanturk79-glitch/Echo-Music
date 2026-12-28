import 'dart:convert';
import 'package:http/http.dart' as http;
import '../models/track.dart';
import 'nox_api.dart';

class LyricLine {
  final Duration time;
  final String text;
  const LyricLine(this.time, this.text);
}

class LyricsResult {
  final List<LyricLine> synced;
  final String plain;
  const LyricsResult({this.synced = const [], this.plain = ''});
  bool get hasSynced => synced.isNotEmpty;
  bool get isEmpty => synced.isEmpty && plain.trim().isEmpty;
}

class LyricsService {
  final NoxApi api;
  final Map<String, LyricsResult> _cache = {};
  final Map<String, List<String>> _translationCache = {};

  LyricsService({required this.api});

  Future<LyricsResult> fetchLyrics(Track t) async {
    final key = t.stableKey;
    if (_cache.containsKey(key)) return _cache[key]!;

    final cleanTitle = t.title
        .replaceAll(RegExp(r'\s*[\(\[].*?[\)\]]'), '')
        .replaceAll(RegExp(r'\s*(?:feat\.?|ft\.?)\s+.*', caseSensitive: false), '')
        .trim();
    final mainArtist = t.artist
        .split(RegExp(r'[,&]|feat\.?|ft\.?', caseSensitive: false))
        .first
        .trim();

    try {
      final uri = Uri.parse('https://lrclib.net/api/search').replace(queryParameters: {
        'q': '$mainArtist $cleanTitle',
      });
      final res = await http
          .get(uri, headers: {'User-Agent': 'NoxFlutter/2.0'})
          .timeout(const Duration(seconds: 6));
      if (res.statusCode == 200) {
        final list = jsonDecode(res.body);
        if (list is List && list.isNotEmpty) {
          Map<String, dynamic>? best;
          for (final item in list) {
            if (item is Map<String, dynamic>) {
              final syncedStr = (item['syncedLyrics'] ?? '').toString().trim();
              if (syncedStr.isNotEmpty) {
                best = item;
                break;
              }
              best ??= item;
            }
          }
          if (best != null) {
            final syncedRaw = (best['syncedLyrics'] ?? '').toString();
            final plainRaw = (best['plainLyrics'] ?? '').toString();
            final parsed = _parseLrc(syncedRaw);
            final result = LyricsResult(synced: parsed, plain: plainRaw);
            _cache[key] = result;
            return result;
          }
        }
      }
    } catch (_) {}

    const empty = LyricsResult();
    _cache[key] = empty;
    return empty;
  }

  List<LyricLine> _parseLrc(String lrc) {
    if (lrc.trim().isEmpty) return const [];
    final re = RegExp(r'\[(\d{1,2}):(\d{2})(?:\.(\d{1,3}))?\](.*)');
    final out = <LyricLine>[];
    for (final rawLine in lrc.split('\n')) {
      final m = re.firstMatch(rawLine.trim());
      if (m == null) continue;
      final min = int.tryParse(m.group(1) ?? '0') ?? 0;
      final sec = int.tryParse(m.group(2) ?? '0') ?? 0;
      final fracStr = (m.group(3) ?? '0').padRight(3, '0').substring(0, 3);
      final ms = int.tryParse(fracStr) ?? 0;
      final txt = (m.group(4) ?? '').trim();
      if (txt.isEmpty) continue;
      out.add(LyricLine(Duration(minutes: min, seconds: sec, milliseconds: ms), txt));
    }
    out.sort((a, b) => a.time.compareTo(b.time));
    return out;
  }

  Future<List<String>> translateLines(String cacheKey, List<String> lines) async {
    if (_translationCache.containsKey(cacheKey)) {
      return _translationCache[cacheKey]!;
    }
    final translated = await api.translateLyrics(lines);
    if (translated.length == lines.length) {
      _translationCache[cacheKey] = translated;
      return translated;
    }
    return const [];
  }
}
