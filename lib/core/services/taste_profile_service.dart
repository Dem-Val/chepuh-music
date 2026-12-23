import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../models/models.dart';
import '../recommendations/track_matching.dart';
import '../utils/hive/hive_provider.dart';

/// Persistent local taste profile powering "Моя волна" without a cold start.
/// Tracks imported favourites/playlists, likes, dislikes, completed listens,
/// and fast skips strictly on-device with effective-artist attribution,
/// log-scaled sampling without replacement, and gentle time-based decay.
class TasteProfileService extends ChangeNotifier {
  static const String _boxName = 'chepuh_taste_profile';
  static const int _maxSeeds = 200;
  static const int _maxRecentDisliked = 10;

  final bool _inMemory;
  Box? _box;

  final Map<String, double> _artistWeights = {};
  final Map<String, String> _artistDisplayNames = {};
  final Map<String, double> _genreWeights = {};
  final List<Track> _seedTracks = [];
  final Set<String> _dislikedKeys = {};
  final List<Track> _recentDislikedTracks = [];
  int _lastDecayMs = 0;

  TasteProfileService() : _inMemory = false;

  @visibleForTesting
  TasteProfileService.inMemory() : _inMemory = true;

  int get seedCount => _seedTracks.length;
  int get dislikedCount => _dislikedKeys.length;
  Set<String> get dislikedKeys => Set.unmodifiable(_dislikedKeys);
  List<Track> get seedTracks => List.unmodifiable(_seedTracks);
  List<Track> get recentDislikedTracks =>
      List.unmodifiable(_recentDislikedTracks);

  Future<void> init() async {
    if (_inMemory) return;
    _box = await Hive.openBox(_boxName);
    _loadFromBox();
    if (applyDecayIfNeeded(DateTime.now())) {
      await _saveToBox();
    }
    notifyListeners();
  }

  void _loadFromBox() {
    final box = _box;
    if (box == null) return;
    try {
      final raw = box.get('profile_json');
      if (raw is String && raw.isNotEmpty) {
        final decoded = jsonDecode(raw) as Map<String, dynamic>;
        _applyJson(decoded);
      }
    } catch (e) {
      print('[TasteProfile] Load error: $e');
    }
  }

  Future<void> _saveToBox() async {
    final box = _box;
    if (box == null || _inMemory) return;
    try {
      await box.put('profile_json', jsonEncode(exportJson()));
    } catch (e) {
      print('[TasteProfile] Save error: $e');
    }
  }

  /// Applies gentle time-based decay (~1.5%/day, half-life ~45 days) only when
  /// at least one full day has passed since the last decay timestamp.
  bool applyDecayIfNeeded(DateTime now) {
    final nowMs = now.millisecondsSinceEpoch;
    if (_lastDecayMs <= 0) {
      _lastDecayMs = nowMs;
      return false;
    }
    final elapsedDays = (nowMs - _lastDecayMs) / Duration.millisecondsPerDay;
    if (elapsedDays < 1.0) return false;
    final factor = pow(0.985, elapsedDays.clamp(1.0, 365.0)).toDouble();
    _artistWeights.updateAll((k, v) => v > 0 ? v * factor : v);
    _genreWeights.updateAll((k, v) => v > 0 ? v * factor : v);
    _lastDecayMs = nowMs;
    return true;
  }

  String _effArtist(Track track) =>
      effectiveArtistAndTitleStrings(track.artist, track.title).artist;

  String _artistKey(String artist) => normalizeForMatch(primaryArtist(artist));

  String _rawKey(Track track) => matchKey(track.artist, track.title);

  String _effKey(Track track) {
    final eff = effectiveArtistAndTitleStrings(track.artist, track.title);
    return matchKey(eff.artist, eff.title);
  }

  void _bumpArtist(String artist, double delta) {
    final primary = primaryArtist(artist).trim();
    final key = normalizeForMatch(primary);
    if (key.isEmpty) return;
    final next = ((_artistWeights[key] ?? 0.0) + delta).clamp(-20.0, 40.0);
    _artistWeights[key] = next;
    _artistDisplayNames.putIfAbsent(key, () => primary);
  }

  void _bumpGenre(String genre, double delta) {
    final key = genre.trim().toLowerCase();
    if (key.isEmpty) return;
    _genreWeights[key] = ((_genreWeights[key] ?? 0.0) + delta).clamp(0.0, 40.0);
  }

  void _prependSeed(Track track) {
    final mk = _effKey(track);
    _seedTracks.removeWhere((t) => _effKey(t) == mk);
    _seedTracks.insert(0, track);
    if (_seedTracks.length > _maxSeeds) {
      _seedTracks.removeRange(_maxSeeds, _seedTracks.length);
    }
  }

  /// Seeds the taste profile from an imported playlist or "Мне нравится".
  /// Favourites carry stronger affinity weight so "Моя волна" immediately
  /// reflects the user's taste on the very next press of Play.
  Future<void> seedFromImport(
    List<Track> tracks, {
    bool isFavourites = false,
    Map<String, String> trackGenres = const {},
  }) async {
    if (tracks.isEmpty) return;
    final artistDelta = isFavourites ? 3.0 : 1.5;
    final genreDelta = isFavourites ? 2.0 : 1.0;

    for (final t in tracks.reversed) {
      final rawK = _rawKey(t);
      final effK = _effKey(t);
      _dislikedKeys.remove(rawK);
      _dislikedKeys.remove(effK);
      _bumpArtist(_effArtist(t), artistDelta);
      _prependSeed(t);
      final genre = trackGenres[t.id] ?? trackGenres[t.title];
      if (genre != null && genre.trim().isNotEmpty) {
        _bumpGenre(genre, genreDelta);
      }
    }
    await _saveToBox();
    notifyListeners();
  }

  Future<void> recordLike(Track track) async {
    final rawK = _rawKey(track);
    final effK = _effKey(track);
    _dislikedKeys.remove(rawK);
    _dislikedKeys.remove(effK);
    _recentDislikedTracks.removeWhere((t) => _effKey(t) == effK);
    _bumpArtist(_effArtist(track), 3.0);
    _prependSeed(track);
    await _saveToBox();
    notifyListeners();
  }

  Future<void> recordUnlike(Track track) async {
    _bumpArtist(_effArtist(track), -1.5);
    await _saveToBox();
    notifyListeners();
  }

  Future<void> recordDislike(Track track) async {
    final rawK = _rawKey(track);
    final effK = _effKey(track);
    _dislikedKeys.add(rawK);
    _dislikedKeys.add(effK);
    _seedTracks.removeWhere((t) => _rawKey(t) == rawK || _effKey(t) == effK);
    _recentDislikedTracks.removeWhere((t) => _effKey(t) == effK);
    _recentDislikedTracks.insert(0, track);
    if (_recentDislikedTracks.length > _maxRecentDisliked) {
      _recentDislikedTracks.removeRange(
        _maxRecentDisliked,
        _recentDislikedTracks.length,
      );
    }
    _bumpArtist(_effArtist(track), -2.5);
    await _saveToBox();
    notifyListeners();
  }

  Future<void> recordCompleteListen(Track track) async {
    if (isDisliked(track)) return;
    _bumpArtist(_effArtist(track), 1.0);
    _prependSeed(track);
    await _saveToBox();
  }

  Future<void> recordFastSkip(Track track) async {
    _bumpArtist(_effArtist(track), -0.8);
    await _saveToBox();
  }

  bool isDisliked(Track track) {
    final rawK = _rawKey(track);
    final effK = _effKey(track);
    return _dislikedKeys.contains(rawK) || _dislikedKeys.contains(effK);
  }

  double artistWeight(String artist) => _artistWeights[_artistKey(artist)] ?? 0.0;

  double scoreTrack(Track track) {
    if (isDisliked(track)) return -100.0;
    return artistWeight(_effArtist(track));
  }

  List<String> topArtists({int limit = 10}) {
    final entries = _artistWeights.entries
        .where((e) => e.value > 0)
        .toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return entries
        .take(limit)
        .map((e) => _artistDisplayNames[e.key] ?? e.key)
        .toList();
  }

  List<String> topGenres({int limit = 6}) {
    final entries = _genreWeights.entries
        .where((e) => e.value > 0)
        .toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return entries.take(limit).map((e) => e.key).toList();
  }

  double _logSamplingKey(double weight, Random rng) {
    final w = 1.0 + log(1.0 + weight.clamp(0.0, 40.0));
    final u = rng.nextDouble().clamp(1e-9, 1.0);
    return pow(u, 1.0 / w).toDouble();
  }

  /// Log-scaled Efraimidis-Spirakis weighted sampling without replacement so
  /// heavy top artists don't deterministically lock out the rest of the library.
  List<String> sampleWeightedArtists({
    int count = 3,
    int poolLimit = 24,
    Random? random,
  }) {
    final candidates = topArtists(limit: poolLimit);
    if (candidates.isEmpty) return const [];
    final rng = random ?? Random();
    final scored = [
      for (final name in candidates)
        (name: name, key: _logSamplingKey(artistWeight(name), rng)),
    ]..sort((a, b) => b.key.compareTo(a.key));
    return scored.take(count).map((e) => e.name).toList();
  }

  /// Picks up to [count] diverse seed tracks using log-scaled weighted sampling
  /// without replacement, prioritizing unique effective artists.
  List<Track> pickSeeds({int count = 6, Random? random}) {
    if (_seedTracks.isEmpty) return const [];
    final rng = random ?? Random();
    final scored = [
      for (final t in _seedTracks)
        (track: t, key: _logSamplingKey(artistWeight(_effArtist(t)), rng)),
    ]..sort((a, b) => b.key.compareTo(a.key));

    final picked = <Track>[];
    final seenArtists = <String>{};
    for (final entry in scored) {
      final ak = _artistKey(_effArtist(entry.track));
      if (ak.isNotEmpty && seenArtists.add(ak)) {
        picked.add(entry.track);
        if (picked.length >= count) return picked;
      }
    }
    for (final entry in scored) {
      if (picked.length >= count) break;
      if (!picked.any((p) => p.id == entry.track.id)) {
        picked.add(entry.track);
      }
    }
    return picked;
  }

  Map<String, dynamic> exportJson() => {
        'version': 2,
        'lastDecayMs': _lastDecayMs,
        'artistWeights': _artistWeights,
        'artistDisplayNames': _artistDisplayNames,
        'genreWeights': _genreWeights,
        'dislikedKeys': _dislikedKeys.toList(),
        'seedTracks': _seedTracks.map((t) => t.toJson()).toList(),
      };

  Future<void> importJson(Map<String, dynamic> data) async {
    _applyJson(data);
    await _saveToBox();
    notifyListeners();
  }

  void _applyJson(Map<String, dynamic> data) {
    _artistWeights.clear();
    _artistDisplayNames.clear();
    _genreWeights.clear();
    _dislikedKeys.clear();
    _seedTracks.clear();
    _recentDislikedTracks.clear();

    final ldm = data['lastDecayMs'];
    _lastDecayMs = ldm is num ? ldm.toInt() : 0;

    final aw = data['artistWeights'];
    if (aw is Map) {
      aw.forEach((k, v) {
        if (v is num) _artistWeights[k.toString()] = v.toDouble();
      });
    }
    final adn = data['artistDisplayNames'];
    if (adn is Map) {
      adn.forEach((k, v) => _artistDisplayNames[k.toString()] = v.toString());
    }
    final gw = data['genreWeights'];
    if (gw is Map) {
      gw.forEach((k, v) {
        if (v is num) _genreWeights[k.toString()] = v.toDouble();
      });
    }
    final dk = data['dislikedKeys'];
    if (dk is List) {
      for (final item in dk) {
        _dislikedKeys.add(item.toString());
      }
    }
    final st = data['seedTracks'];
    if (st is List) {
      for (final item in st) {
        if (item is Map) {
          try {
            _seedTracks.add(
              Track.fromJson(Map<String, dynamic>.from(item)),
            );
          } catch (_) {}
        }
      }
    }
  }
}
