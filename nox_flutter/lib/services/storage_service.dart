import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/track.dart';

class UserPlaylist {
  final String id;
  final String name;
  final List<Track> tracks;

  const UserPlaylist({
    required this.id,
    required this.name,
    this.tracks = const [],
  });

  factory UserPlaylist.fromJson(Map<String, dynamic> j) {
    final raw = j['tracks'];
    final list = <Track>[];
    if (raw is List) {
      for (final item in raw) {
        if (item is Map<String, dynamic>) list.add(Track.fromJson(item));
      }
    }
    return UserPlaylist(
      id: (j['id'] ?? DateTime.now().millisecondsSinceEpoch.toString()).toString(),
      name: (j['name'] ?? j['n'] ?? 'Плейлист').toString(),
      tracks: list,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'tracks': tracks.map((e) => e.toJson()).toList(),
      };
}

class StorageService extends ChangeNotifier {
  static const _likesKey = 'nox_flutter_likes_v1';
  static const _historyKey = 'nox_flutter_history_v1';
  static const _recentSearchKey = 'nox_flutter_recent_search_v1';
  static const _playlistsKey = 'nox_flutter_playlists_v1';
  static const _accountKey = 'nox_flutter_account_v1';
  static const _oledKey = 'nox_flutter_oled_v1';

  SharedPreferences? _prefs;
  final List<Track> _liked = [];
  final List<Track> _history = [];
  final List<String> _recentSearches = [];
  final List<UserPlaylist> _playlists = [];
  String _accountCode = '';
  bool _oledMode = false;

  List<Track> get liked => List.unmodifiable(_liked);
  List<Track> get history => List.unmodifiable(_history);
  List<String> get recentSearches => List.unmodifiable(_recentSearches);
  List<UserPlaylist> get playlists => List.unmodifiable(_playlists);
  String get accountCode => _accountCode;
  bool get oledMode => _oledMode;

  Future<void> setOledMode(bool value) async {
    if (_oledMode == value) return;
    _oledMode = value;
    notifyListeners();
    await _prefs?.setBool(_oledKey, value);
  }

  Future<void> init() async {
    _prefs = await SharedPreferences.getInstance();
    _loadTrackList(_likesKey, _liked);
    _loadTrackList(_historyKey, _history);
    _recentSearches
      ..clear()
      ..addAll(_prefs?.getStringList(_recentSearchKey) ?? const []);
    _accountCode = _prefs?.getString(_accountKey) ?? '';
    _oledMode = _prefs?.getBool(_oledKey) ?? false;

    _playlists.clear();
    final rawPl = _prefs?.getString(_playlistsKey);
    if (rawPl != null && rawPl.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawPl);
        if (decoded is List) {
          for (final item in decoded) {
            if (item is Map<String, dynamic>) {
              _playlists.add(UserPlaylist.fromJson(item));
            }
          }
        }
      } catch (_) {}
    }
    notifyListeners();
  }

  void _loadTrackList(String key, List<Track> target) {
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

  Future<void> createPlaylist(String name) async {
    final clean = name.trim();
    if (clean.isEmpty) return;
    _playlists.insert(
      0,
      UserPlaylist(
        id: DateTime.now().millisecondsSinceEpoch.toString(),
        name: clean,
        tracks: const [],
      ),
    );
    notifyListeners();
    await _savePlaylists();
  }

  Future<void> deletePlaylist(String id) async {
    _playlists.removeWhere((p) => p.id == id);
    notifyListeners();
    await _savePlaylists();
  }

  Future<bool> toggleTrackInPlaylist(String playlistId, Track t) async {
    final idx = _playlists.indexWhere((p) => p.id == playlistId);
    if (idx < 0) return false;
    final pl = _playlists[idx];
    final list = List<Track>.from(pl.tracks);
    final tIdx = list.indexWhere((x) => x.stableKey == t.stableKey);
    bool added;
    if (tIdx >= 0) {
      list.removeAt(tIdx);
      added = false;
    } else {
      list.insert(0, t);
      added = true;
    }
    _playlists[idx] = UserPlaylist(id: pl.id, name: pl.name, tracks: list);
    notifyListeners();
    await _savePlaylists();
    return added;
  }

  Future<void> _savePlaylists() async {
    await _prefs?.setString(
      _playlistsKey,
      jsonEncode(_playlists.map((e) => e.toJson()).toList()),
    );
  }

  Future<void> setAccountCode(String code) async {
    _accountCode = code.trim();
    notifyListeners();
    await _prefs?.setString(_accountKey, _accountCode);
  }

  Future<void> mergeCloudLibrary({
    required List<Track> cloudLikes,
    required List<UserPlaylist> cloudPlaylists,
  }) async {
    final seenLikes = _liked.map((e) => e.stableKey).toSet();
    for (final tr in cloudLikes) {
      if (seenLikes.add(tr.stableKey)) {
        _liked.add(tr);
      }
    }
    final seenPlNames = _playlists.map((e) => e.name.toLowerCase()).toSet();
    for (final pl in cloudPlaylists) {
      if (seenPlNames.add(pl.name.toLowerCase())) {
        _playlists.add(pl);
      }
    }
    notifyListeners();
    await _prefs?.setString(
      _likesKey,
      jsonEncode(_liked.map((e) => e.toJson()).toList()),
    );
    await _savePlaylists();
  }
}
