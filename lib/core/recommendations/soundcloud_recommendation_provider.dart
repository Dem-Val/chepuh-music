import '../models/models.dart';
import '../services/history_service.dart';
import '../services/local_library_service.dart';
import '../services/soundcloud_service.dart';
import '../services/track_matcher_service.dart';
import 'rec_models.dart';
import 'recommendation_provider.dart';

/// Recommendations, trending charts, autoplay radio, and artist mixes powered
/// by SoundCloud API v2 plus local listening history and Favourites.
/// Requires no login or API key.
class SoundCloudRecommendationProvider implements RecommendationProvider {
  static const String _addonId = 'com.chepuh.soundcloud';

  final SoundCloudService _sc;
  final HistoryService? _history;
  final LocalLibraryService? _localLibrary;

  SoundCloudRecommendationProvider({
    SoundCloudService? service,
    HistoryService? history,
    LocalLibraryService? localLibrary,
  })  : _sc = service ?? SoundCloudService(),
        _history = history,
        _localLibrary = localLibrary;

  @override
  String get id => 'soundcloud';

  @override
  String get displayName => 'SoundCloud';

  @override
  Set<RecCapability> get capabilities => const {
        RecCapability.personalStations,
        RecCapability.similarTracks,
        RecCapability.similarArtists,
        RecCapability.artistTopTracks,
        RecCapability.userTopArtists,
        RecCapability.tagTopTracks,
        RecCapability.charts,
      };

  @override
  bool get needsLogin => false;

  @override
  bool get isLoggedIn => true;

  RecTrack _toRecTrack(dynamic t) => RecTrack(
        title: t.title as String,
        artist: t.artist as String,
        album: t.album as String?,
        imageUrl: t.artworkURL as String?,
      );

  RecTrack _modelToRecTrack(Track t) => RecTrack(
        title: t.title,
        artist: t.artist,
        album: t.albumTitle,
        imageUrl: t.albumCover,
        isrc: t.isrc,
      );

  List<Track> get _seedPool {
    final seen = <String>{};
    final out = <Track>[];
    void addAll(List<Track> list) {
      for (final t in list) {
        final key = '${t.artist.trim().toLowerCase()}|${t.title.trim().toLowerCase()}';
        if (t.title.trim().isEmpty || !seen.add(key)) continue;
        out.add(t);
      }
    }

    final hist = _history;
    if (hist != null) {
      addAll(hist.recentlyPlayed);
    }
    final lib = _localLibrary;
    if (lib != null) {
      addAll(lib.getFavourites());
    }
    return out;
  }

  @override
  Future<List<RecTrack>> station(StationKind kind) async {
    try {
      final seeds = _seedPool;
      if (kind == StationKind.library) {
        return seeds.take(30).map(_modelToRecTrack).toList();
      }

      if (seeds.isNotEmpty) {
        final seed = seeds.first;
        final related = await similarTracks(seed.artist, seed.title, limit: 30);
        if (related.isNotEmpty) {
          if (kind == StationKind.mix) {
            final mixed = <RecTrack>[];
            final seedRecs = seeds.take(10).map(_modelToRecTrack).toList();
            final maxLen =
                related.length > seedRecs.length ? related.length : seedRecs.length;
            for (var i = 0; i < maxLen; i++) {
              if (i < related.length) mixed.add(related[i]);
              if (i < seedRecs.length) mixed.add(seedRecs[i]);
            }
            return mixed.take(30).toList();
          }
          return related;
        }
      }
      return await chartTopTracks(limit: 30);
    } catch (_) {
      return const [];
    }
  }

  @override
  Future<List<RecTrack>> similarTracks(
    String artist,
    String title, {
    int limit = 50,
  }) async {
    try {
      final q = '$artist $title'.trim();
      if (q.isEmpty) return const [];
      final search = await _sc.search(q, addonId: _addonId);
      if (search.tracks.isEmpty) return const [];
      final verified = TrackMatcherService.pickVerifiedSeed(
        Track(id: '', artist: artist, title: title),
        search.tracks,
      );
      if (verified == null) return const [];
      final related = await _sc.getRelatedTracks(
        verified.id,
        addonId: _addonId,
        limit: limit,
      );
      if (related.isNotEmpty) {
        return related.take(limit).map(_toRecTrack).toList();
      }
      return search.tracks
          .where((t) => t.id != verified.id)
          .take(limit)
          .map(_toRecTrack)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  @override
  Future<List<RecArtist>> similarArtists(String artist, {int limit = 20}) async {
    try {
      final target = artist.trim().toLowerCase();
      if (target.isEmpty) return const [];
      final search = await _sc.search(artist, addonId: _addonId);
      if (search.tracks.isEmpty) return const [];
      final related = await _sc.getRelatedTracks(
        search.tracks.first.id,
        addonId: _addonId,
        limit: limit * 2,
      );
      final seen = <String>{target};
      final out = <RecArtist>[];
      for (final t in related) {
        final name = t.artist.trim();
        final key = name.toLowerCase();
        if (name.isEmpty || !seen.add(key)) continue;
        out.add(RecArtist(name: name, imageUrl: t.artworkURL));
        if (out.length >= limit) break;
      }
      return out;
    } catch (_) {
      return const [];
    }
  }

  @override
  Future<List<RecTrack>> artistTopTracks(
    String artist, {
    int limit = 30,
    int page = 1,
  }) async {
    if (page > 1) return const [];
    try {
      final search = await _sc.search(artist, addonId: _addonId);
      if (search.artists.isNotEmpty) {
        final detail = await _sc.getArtistDetail(
          search.artists.first.id,
          addonId: _addonId,
        );
        final topTracks = detail?.topTracks;
        if (topTracks != null && topTracks.isNotEmpty) {
          return topTracks.take(limit).map(_toRecTrack).toList();
        }
      }
      return search.tracks.take(limit).map(_toRecTrack).toList();
    } catch (_) {
      return const [];
    }
  }

  @override
  Future<List<RecArtist>> userTopArtists({
    String period = '3month',
    int limit = 10,
  }) async {
    try {
      final counts = <String, ({String name, String? art, int count})>{};
      for (final t in _seedPool) {
        final key = t.artist.trim().toLowerCase();
        if (key.isEmpty) continue;
        final prev = counts[key];
        counts[key] = (
          name: prev?.name ?? t.artist,
          art: prev?.art ?? t.albumCover,
          count: (prev?.count ?? 0) + 1,
        );
      }
      final sorted = counts.values.toList()
        ..sort((a, b) => b.count.compareTo(a.count));
      return sorted
          .take(limit)
          .map((e) => RecArtist(name: e.name, imageUrl: e.art))
          .toList();
    } catch (_) {
      return const [];
    }
  }

  @override
  Future<List<RecTrack>> tagTopTracks(
    String tag, {
    int limit = 30,
    int page = 1,
  }) async {
    if (page > 1) return const [];
    try {
      final res = await _sc.search(tag, addonId: _addonId);
      return res.tracks.take(limit).map(_toRecTrack).toList();
    } catch (_) {
      return const [];
    }
  }

  @override
  Future<List<RecTrack>> chartTopTracks({
    int limit = 50,
    int page = 1,
  }) async {
    if (page > 1) return const [];
    try {
      final trending = await _sc.getTrendingTracks(
        addonId: _addonId,
        limit: limit,
      );
      return trending.take(limit).map(_toRecTrack).toList();
    } catch (_) {
      return const [];
    }
  }
}
