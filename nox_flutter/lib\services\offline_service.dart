import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/track.dart';
import 'nox_api.dart';

class OfflineTrackEntry {
  final Track track;
  final String filePath;
  final int sizeBytes;

  const OfflineTrackEntry({
    required this.track,
    required this.filePath,
    required this.sizeBytes,
  });

  factory OfflineTrackEntry.fromJson(Map<String, dynamic> j) => OfflineTrackEntry(
        track: Track.fromJson(j['track'] as Map<String, dynamic>),
        filePath: (j['filePath'] ?? '').toString(),
        sizeBytes: (j['sizeBytes'] is num ? (j['sizeBytes'] as num).toInt() : 0),
      );

  Map<String, dynamic> toJson() => {
        'track': track.toJson(),
        'filePath': filePath,
        'sizeBytes': sizeBytes,
      };
}

class OfflineService extends ChangeNotifier {
  static const _storeKey = 'nox_flutter_offline_v1';

  final NoxApi api;
  SharedPreferences? _prefs;
  final Map<String, OfflineTrackEntry> _entries = {};
  final Map<String, double> _progress = {}; // stableKey -> 0..1

  OfflineService({required this.api});

  List<OfflineTrackEntry> get downloads => _entries.values.toList().reversed.toList();
  int get totalBytes => _entries.values.fold(0, (s, e) => s + e.sizeBytes);

  bool isDownloaded(Track t) => _entries.containsKey(t.stableKey);
  bool isDownloading(Track t) => _progress.containsKey(t.stableKey);
  double? progressOf(Track t) => _progress[t.stableKey];

  String? localPathFor(Track t) {
    final e = _entries[t.stableKey];
    if (e == null) return null;
    if (File(e.filePath).existsSync()) return e.filePath;
    return null;
  }

  Future<void> init() async {
    _prefs = await SharedPreferences.getInstance();
    final raw = _prefs?.getString(_storeKey);
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          for (final item in decoded) {
            if (item is Map<String, dynamic>) {
              final e = OfflineTrackEntry.fromJson(item);
              if (e.filePath.isNotEmpty && File(e.filePath).existsSync()) {
                _entries[e.track.stableKey] = e;
              }
            }
          }
        }
      } catch (_) {}
    }
    notifyListeners();
  }

  Future<void> _persist() async {
    await _prefs?.setString(
      _storeKey,
      jsonEncode(_entries.values.map((e) => e.toJson()).toList()),
    );
  }

  /// Возвращает статус-сообщение для SnackBar.
  Future<String> downloadTrack(Track t) async {
    final key = t.stableKey;
    if (isDownloading(t)) {
      return 'Этот трек уже скачивается';
    }
    if (isDownloaded(t)) {
      return 'Трек уже скачан оффлайн';
    }

    _progress[key] = 0.02;
    notifyListeners();

    try {
      await api.ensureSession();
      var tr = t;
      var url = api.buildStreamUrl(tr);
      if (url.isEmpty) {
        final resolved = await api.resolveTrack(tr);
        if (resolved != null) {
          tr = resolved;
          url = api.buildStreamUrl(tr);
        }
      }
      if (url.isEmpty) {
        _progress.remove(key);
        notifyListeners();
        return 'Не удалось получить ссылку для скачивания';
      }

      final dir = await getApplicationDocumentsDirectory();
      final offDir = Directory('${dir.path}/nox_offline');
      if (!offDir.existsSync()) {
        offDir.createSync(recursive: true);
      }

      final req = http.Request('GET', Uri.parse(url));
      req.headers.addAll(api.streamHeaders);
      final client = http.Client();
      try {
        final res = await client.send(req).timeout(const Duration(seconds: 25));
        if (res.statusCode != 200 && res.statusCode != 206) {
          throw Exception('HTTP ${res.statusCode}');
        }
        final ct = (res.headers['content-type'] ?? '').toLowerCase();
        final ext = ct.contains('mp4') || ct.contains('m4a') ? 'm4a' : 'mp3';
        final safeHash = key.hashCode.abs().toRadixString(36);
        final finalPath = '${offDir.path}/nox_$safeHash.$ext';
        final tmpFile = File('$finalPath.part');
        final sink = tmpFile.openWrite();

        final total = res.contentLength ?? 0;
        int received = 0;
        int lastNotify = 0;

        await for (final chunk in res.stream) {
          sink.add(chunk);
          received += chunk.length;
          if (total > 0 && received - lastNotify > 65536) {
            lastNotify = received;
            _progress[key] = (received / total).clamp(0.05, 0.99);
            notifyListeners();
          }
        }
        await sink.flush();
        await sink.close();

        if (received < 16384) {
          if (tmpFile.existsSync()) tmpFile.deleteSync();
          throw Exception('Файл слишком маленький');
        }
        final finalFile = File(finalPath);
        if (finalFile.existsSync()) finalFile.deleteSync();
        await tmpFile.rename(finalPath);

        _entries[key] = OfflineTrackEntry(
          track: tr,
          filePath: finalPath,
          sizeBytes: received,
        );
        _progress.remove(key);
        await _persist();
        notifyListeners();
        return 'Скачано оффлайн: ${tr.title}';
      } finally {
        client.close();
      }
    } catch (_) {
      _progress.remove(key);
      notifyListeners();
      return 'Ошибка скачивания — попробуй ещё раз';
    }
  }

  Future<void> deleteDownload(Track t) async {
    final e = _entries.remove(t.stableKey);
    if (e != null) {
      try {
        final f = File(e.filePath);
        if (f.existsSync()) await f.delete();
      } catch (_) {}
      await _persist();
      notifyListeners();
    }
  }
}
