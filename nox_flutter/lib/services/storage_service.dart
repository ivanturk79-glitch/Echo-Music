import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/track.dart';

class StorageService extends ChangeNotifier {
  static const _likesKey = 'nox_flutter_likes_v1';
  static const _historyKey = 'nox_flutter_history_v1';
  static const _recentSearchKey = 'nox_flutter_recent_search_v1';

  SharedPreferences? _prefs;
  final List<Track> _liked = [];
  final List<Track> _history = [];
  final List<String> _recentSearches = [];

  List<Track> get liked => List.unmodifiable(_liked);
  List<Track> get history => List.unmodifiable(_history);
  List<String> get recentSearches => List.unmodifiable(_recentSearches);

  Future<void> init() async {
    _prefs = await SharedPreferences.getInstance();
    _loadList(_likesKey, _liked);
    _loadList(_historyKey, _history);
    _recentSearches.clear();
    _recentSearches.addAll(_prefs?.getStringList(_recentSearchKey) ?? const []);
    notifyListeners();
  }

  void _loadList(String key, List<Track> target) {
    target.clear();
    final raw = _prefs?.getString(key);
    if (raw == null || raw.isEmpty) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        for (final item in decoded) {
          if (item is Map<String, dynamic>) {
            target.add(Track.fromJson(item));
          }
        }
      }
    } catch (_) {}
  }

  bool isLiked(Track t) => _liked.any((x) => x.stableKey == t.stableKey);

  Future<void> toggleLike(Track t) async {
    final idx = _liked.indexWhere((x) => x.stableKey == t.stableKey);
    if (idx >= 0) {
      _liked.removeAt(idx);
    } else {
      _liked.insert(0, t);
    }
    notifyListeners();
    await _prefs?.setString(
      _likesKey,
      jsonEncode(_liked.map((e) => e.toJson()).toList()),
    );
  }

  Future<void> addHistory(Track t) async {
    _history.removeWhere((x) => x.stableKey == t.stableKey);
    _history.insert(0, t);
    if (_history.length > 50) {
      _history.removeRange(50, _history.length);
    }
    notifyListeners();
    await _prefs?.setString(
      _historyKey,
      jsonEncode(_history.map((e) => e.toJson()).toList()),
    );
  }

  Future<void> addRecentSearch(String q) async {
    final clean = q.trim();
    if (clean.isEmpty) return;
    _recentSearches.removeWhere((x) => x.toLowerCase() == clean.toLowerCase());
    _recentSearches.insert(0, clean);
    if (_recentSearches.length > 10) {
      _recentSearches.removeRange(10, _recentSearches.length);
    }
    notifyListeners();
    await _prefs?.setStringList(_recentSearchKey, _recentSearches);
  }
}
