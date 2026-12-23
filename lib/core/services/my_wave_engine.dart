import 'dart:math';

import 'package:flutter/foundation.dart';

import '../models/models.dart';
import '../recommendations/reccobeats_recommendation_provider.dart';
import '../recommendations/recommendation_service.dart';
import '../recommendations/track_matching.dart';
import '../theme/vibe_theme.dart';
import 'addon_service.dart';
import 'history_service.dart';
import 'local_folder_service.dart';
import 'local_library_service.dart';
import 'soundcloud_service.dart';
import 'taste_profile_service.dart';
import 'track_matcher_service.dart';
import 'ytmusic_innertube.dart';

enum WaveActivity { none, focus, workout, commute, night }

enum WaveLanguage { any, russian, foreign, instrumental }

class WaveFilter {
  final VibeMood mood;
  final WaveActivity activity;
  final WaveLanguage language;
  final String? sourcePlaylistId;
  final Track? sourceTrack;

  const WaveFilter({
    this.mood = VibeMood.all,
    this.activity = WaveActivity.none,
    this.language = WaveLanguage.any,
    this.sourcePlaylistId,
    this.sourceTrack,
  });

  WaveFilter copyWith({
    VibeMood? mood,
    WaveActivity? activity,
    WaveLanguage? language,
    String? sourcePlaylistId,
    bool clearSourcePlaylist = false,
    Track? sourceTrack,
    bool clearSourceTrack = false,
  }) {
    return WaveFilter(
      mood: mood ?? this.mood,
      activity: activity ?? this.activity,
      language: language ?? this.language,
      sourcePlaylistId: clearSourcePlaylist
          ? null
          : (sourcePlaylistId ?? this.sourcePlaylistId),
      sourceTrack: clearSourceTrack ? null : (sourceTrack ?? this.sourceTrack),
    );
  }
}

/// Smart "Моя волна" v3 queue generator modeled on Яндекс Музыка:
/// - Effective-artist attribution for SoundCloud reuploads
/// - Verified seed matching (never blind `.first`)
/// - Parallel SoundCloud `/tracks/{id}/related` + YTM `RDAMVM` Radio graphs
/// - Opportunistic ReccoBeats audio-feature mood/activity steering
/// - Official artist catalog `getArtistDetail` -> `topTracks`
/// - Log-scaled weighted artist/seed sampling without replacement
/// - Expanded RU/EN noise filter + clean `unfamiliar` discovery mode
/// - Live in-session queue re-ranking on dislike / consecutive fast skips
class MyWaveEngine extends ChangeNotifier {
  static const String _scAddonId = 'com.chepuh.soundcloud';
  static const String _ytAddonId = 'com.beatboss.ytmusic';

  static final RegExp _cyrillicRe = RegExp(r'[\u0400-\u04FF]');
  static final RegExp _latinRe = RegExp(r'[A-Za-z]');

  static const List<String> _waveNoiseKeywords = [
    '1 hour',
    '10 hour',
    '10 hours',
    'loop',
    'mashup',
    'reaction',
    'podcast',
    'type beat',
    'karaoke',
    'nightcore',
    '8d audio',
    '8d ',
    'cover',
    'full album',
    'full mix',
    'megamix',
    'compilation',
    'playlist',
    'thomas the tank',
    'sped up',
    'speed up',
    'slowed',
    'reverb',
    'tiktok',
    'tik tok',
    'hardstyle',
    'bass boosted',
    'earrape',
    'snippet',
    'сниппет',
    'leak',
    'слив',
    'demo',
    'демо',
    'live',
    'acoustic',
    'акустик',
    'remix',
    'ремикс',
    'кавер',
    'замедлен',
    'ускорен',
    'минус',
    'ai cover',
    'ai voice',
    'нейрокавер',
    'amv',
  ];

  static const List<String> _noiseArtistKeywords = [
    'type beat',
    'karaoke',
    'nightcore',
    'sped up',
    'slowed',
    '8d audio',
  ];

  final TasteProfileService _taste;
  final RecommendationService _recs;
  final AddonService _addons;
  final LocalLibraryService _localLib;
  final HistoryService _history;
  final SoundCloudService _sc;
  final YtMusicInnerTube _ytm;
  final ReccoBeatsRecommendationProvider _reccoBeats;

  WaveFilter _filter = const WaveFilter();
  bool _isWaveActive = false;
  final Set<String> _waveTrackIds = {};

  MyWaveEngine({
    required TasteProfileService tasteProfile,
    required RecommendationService recommendations,
    required AddonService addons,
    required LocalLibraryService localLibrary,
    required HistoryService history,
    SoundCloudService? soundCloud,
    YtMusicInnerTube? ytMusic,
    ReccoBeatsRecommendationProvider? reccoBeats,
  })  : _taste = tasteProfile,
        _recs = recommendations,
        _addons = addons,
        _localLib = localLibrary,
        _history = history,
        _sc = soundCloud ?? SoundCloudService(),
        _ytm = ytMusic ?? YtMusicInnerTube(),
        _reccoBeats =
            reccoBeats ?? ReccoBeatsRecommendationProvider(history: history);

  WaveFilter get filter => _filter;
  bool get isWaveActive => _isWaveActive;

  void updateFilter(WaveFilter next) {
    _filter = next;
    notifyListeners();
  }

  void setMood(VibeMood mood) =>
      updateFilter(_filter.copyWith(mood: mood, clearSourceTrack: true));

  void setActivity(WaveActivity activity) =>
      updateFilter(_filter.copyWith(activity: activity));

  void setLanguage(WaveLanguage language) =>
      updateFilter(_filter.copyWith(language: language));

  void markWaveTracks(List<Track> tracks) {
    _isWaveActive = true;
    for (final t in tracks) {
      if (t.id.isNotEmpty) _waveTrackIds.add(t.id);
    }
  }

  void clearWaveSession() {
    _isWaveActive = false;
    _waveTrackIds.clear();
  }

  bool isWaveQueue(List<Track> queue) =>
      _isWaveActive && queue.any((t) => _waveTrackIds.contains(t.id));

  /// Extracts real `(artist, title)` when SoundCloud reuploaders put
  /// `"Artist - Title"` inside the track title (e.g. `"Три дня дождя - Отпускай"`
  /// uploaded by `"DIAMOND MUSIC"`). Leaves `"Song - Sped Up"` untouched.
  static ({String artist, String title}) effectiveArtistAndTitle(Track track) =>
      effectiveArtistAndTitleStrings(track.artist, track.title);

  /// Filters out memes, mashups, 1-hour loops, covers, sped-up/slowed/reverb,
  /// snippets, remixes, karaoke, and non-song durations, and applies language
  /// preference when selected.
  static bool isCleanWaveTrack(
    Track track, {
    WaveLanguage language = WaveLanguage.any,
    bool allowVariants = false,
  }) {
    final dur = track.duration;
    if (dur != null && dur > 0 && (dur < 55 || dur > 480)) {
      return false;
    }

    final lowerTitle = track.title.toLowerCase();
    final lowerArtist = track.artist.toLowerCase();
    for (final kw in _waveNoiseKeywords) {
      if (allowVariants &&
          (kw == 'remix' ||
              kw == 'ремикс' ||
              kw == 'live' ||
              kw == 'acoustic' ||
              kw == 'акустик' ||
              kw == 'sped up' ||
              kw == 'speed up')) {
        continue;
      }
      if (lowerTitle.contains(kw)) return false;
    }
    for (final kw in _noiseArtistKeywords) {
      if (lowerArtist.contains(kw)) return false;
    }
    if (language != WaveLanguage.instrumental &&
        lowerTitle.contains('instrumental')) {
      return false;
    }

    if (language == WaveLanguage.russian) {
      final hasCyr = _cyrillicRe.hasMatch(track.title) ||
          _cyrillicRe.hasMatch(track.artist);
      if (!hasCyr) return false;
    } else if (language == WaveLanguage.foreign) {
      final text = '${track.artist} ${track.title}';
      final cyrCount = _cyrillicRe.allMatches(text).length;
      final latCount = _latinRe.allMatches(text).length;
      if (cyrCount > 0 && cyrCount >= latCount) return false;
    }

    return true;
  }

  static String _effectiveArtistKey(Track track) {
    final eff = effectiveArtistAndTitle(track);
    return normalizeForMatch(primaryArtist(eff.artist));
  }

  /// Re-ranks [upcoming] live during an active wave session after a dislike or
  /// consecutive fast skips, removing disliked tracks and pushing down
  /// [demotedArtistKey] while preserving consecutive-artist separation.
  List<Track> rerankUpcoming(
    List<Track> upcoming, {
    String? demotedArtistKey,
    Track? removedTrack,
  }) {
    final removedRaw =
        removedTrack != null ? matchKey(removedTrack.artist, removedTrack.title) : null;
    final removedEff = removedTrack != null
        ? (() {
            final e = effectiveArtistAndTitle(removedTrack);
            return matchKey(e.artist, e.title);
          })()
        : null;

    final kept = <Track>[];
    for (final t in upcoming) {
      if (_taste.isDisliked(t)) continue;
      if (removedTrack != null && t.id == removedTrack.id) continue;
      final rk = matchKey(t.artist, t.title);
      final e = effectiveArtistAndTitle(t);
      final ek = matchKey(e.artist, e.title);
      if (removedRaw != null && (rk == removedRaw || ek == removedRaw)) continue;
      if (removedEff != null && (rk == removedEff || ek == removedEff)) continue;
      kept.add(t);
    }

    if (demotedArtistKey != null && demotedArtistKey.isNotEmpty) {
      final normal = <Track>[];
      final demoted = <Track>[];
      for (final t in kept) {
        if (_effectiveArtistKey(t) == demotedArtistKey) {
          demoted.add(t);
        } else {
          normal.add(t);
        }
      }
      return [...normal, ...demoted];
    }
    return kept;
  }

  /// Deduplicates (by raw key, effective key, and identical normalized title
  /// across different uploaders when reasonably long), drops disliked/excluded
  /// songs, caps tracks per effective artist, and spaces consecutive artists.
  static List<Track> diversifyAndFilter(
    List<Track> candidates, {
    required Set<String> dislikedKeys,
    Set<String> excludeKeys = const {},
    int maxPerArtist = 2,
  }) {
    final seenKeys = <String>{};
    final seenTitles = <String>{};
    final artistCounts = <String, int>{};
    final filtered = <Track>[];

    for (final t in candidates) {
      final rawKey = matchKey(t.artist, t.title);
      final eff = effectiveArtistAndTitle(t);
      final effKey = matchKey(eff.artist, eff.title);
      if (dislikedKeys.contains(rawKey) ||
          dislikedKeys.contains(effKey) ||
          excludeKeys.contains(rawKey) ||
          excludeKeys.contains(effKey)) {
        continue;
      }
      if (!seenKeys.add(rawKey)) continue;
      if (effKey != rawKey && !seenKeys.add(effKey)) continue;

      final normTitle = normalizeForMatch(eff.title);
      if (normTitle.length >= 4 && !seenTitles.add(normTitle)) continue;

      final ak = normalizeForMatch(primaryArtist(eff.artist));
      final count = artistCounts[ak] ?? 0;
      if (ak.isNotEmpty && count >= maxPerArtist) continue;
      if (ak.isNotEmpty) artistCounts[ak] = count + 1;
      filtered.add(t);
    }

    if (filtered.length <= 2) return filtered;

    // Greedy pass preventing consecutive tracks from the same effective artist.
    final remaining = List<Track>.from(filtered);
    final arranged = <Track>[];
    String lastArtist = '';

    while (remaining.isNotEmpty) {
      final idx = remaining.indexWhere(
        (t) => _effectiveArtistKey(t) != lastArtist,
      );
      final chosen = remaining.removeAt(idx == -1 ? 0 : idx);
      arranged.add(chosen);
      lastArtist = _effectiveArtistKey(chosen);
    }

    return arranged;
  }

  /// Interleaves familiar favourites, unheard tracks by favourite artists, and
  /// graph-discovered tracks using intentional pacing tailored to [mood].
  static List<Track> composeWaveQueue({
    required VibeMood mood,
    required List<Track> familiar,
    required List<Track> favArtistNew,
    required List<Track> discovery,
    required Set<String> dislikedKeys,
    Set<String> excludeKeys = const {},
    int targetCount = 24,
  }) {
    final pattern = switch (mood) {
      VibeMood.favourite => const [
          'fam',
          'artist',
          'fam',
          'disc',
          'fam',
          'artist',
          'fam',
          'artist',
          'disc',
          'fam',
        ],
      VibeMood.all => const [
          'fam',
          'disc',
          'artist',
          'disc',
          'fam',
          'artist',
          'disc',
          'artist',
          'disc',
          'disc',
        ],
      VibeMood.unfamiliar => const ['disc'],
      _ => const ['disc', 'artist', 'disc', 'fam', 'disc', 'artist'],
    };

    final buckets = <String, List<Track>>{
      'fam': List<Track>.from(familiar),
      'artist': List<Track>.from(favArtistNew),
      'disc': List<Track>.from(discovery),
    };
    final usedKeys = <String>{...dislikedKeys, ...excludeKeys};
    final usedTitles = <String>{};

    Track? takeNext(String bucketName) {
      final list = buckets[bucketName]!;
      while (list.isNotEmpty) {
        final t = list.removeAt(0);
        final rawKey = matchKey(t.artist, t.title);
        final eff = effectiveArtistAndTitle(t);
        final effKey = matchKey(eff.artist, eff.title);
        final normTitle = normalizeForMatch(eff.title);
        if (usedKeys.contains(rawKey) || usedKeys.contains(effKey)) continue;
        if (normTitle.length >= 4 && usedTitles.contains(normTitle)) continue;
        usedKeys.add(rawKey);
        usedKeys.add(effKey);
        if (normTitle.length >= 4) usedTitles.add(normTitle);
        return t;
      }
      return null;
    }

    final fallbackOrder = mood == VibeMood.unfamiliar
        ? const ['disc', 'artist']
        : const ['disc', 'artist', 'fam'];

    final interleaved = <Track>[];
    var step = 0;
    final maxSteps = targetCount * 3;
    while (interleaved.length < targetCount * 2 && step < maxSteps) {
      final preferred = pattern[step % pattern.length];
      step++;
      Track? picked;
      if (mood == VibeMood.unfamiliar && preferred == 'fam') {
        picked = takeNext('disc') ?? takeNext('artist');
      } else {
        picked = takeNext(preferred);
        if (picked == null) {
          for (final fb in fallbackOrder) {
            if (fb == preferred) continue;
            picked = takeNext(fb);
            if (picked != null) break;
          }
        }
      }
      if (picked == null) break;
      interleaved.add(picked);
    }

    return diversifyAndFilter(
      interleaved,
      dislikedKeys: dislikedKeys,
      excludeKeys: excludeKeys,
      maxPerArtist: mood == VibeMood.favourite ? 3 : 2,
    ).take(targetCount).toList();
  }

  String _moodModifier(VibeMood mood) => switch (mood) {
        VibeMood.all => '',
        VibeMood.favourite => '',
        VibeMood.unfamiliar => 'indie discovery',
        VibeMood.energetic => 'energetic electronic dance workout',
        VibeMood.calm => 'chill lofi ambient relax',
        VibeMood.happy => 'upbeat feel good pop',
        VibeMood.sad => 'melancholic sad acoustic',
      };

  String _activityModifier(WaveActivity a) => switch (a) {
        WaveActivity.none => '',
        WaveActivity.focus => 'focus study',
        WaveActivity.workout => 'gym workout',
        WaveActivity.commute => 'driving road trip',
        WaveActivity.night => 'late night atmospheric',
      };

  String _languageModifier(WaveLanguage l) => switch (l) {
        WaveLanguage.any => '',
        WaveLanguage.russian => 'russian русская музыка',
        WaveLanguage.foreign => 'english international',
        WaveLanguage.instrumental => 'instrumental',
      };

  ({double? energy, double? valence, double? tempo}) _audioFeatureTargets(
    WaveFilter f,
  ) {
    double? energy;
    double? valence;
    double? tempo;
    switch (f.mood) {
      case VibeMood.energetic:
        energy = 0.85;
        valence = 0.65;
        tempo = 132;
        break;
      case VibeMood.calm:
        energy = 0.25;
        valence = 0.45;
        tempo = 85;
        break;
      case VibeMood.happy:
        energy = 0.72;
        valence = 0.88;
        tempo = 120;
        break;
      case VibeMood.sad:
        energy = 0.30;
        valence = 0.18;
        tempo = 80;
        break;
      default:
        break;
    }
    switch (f.activity) {
      case WaveActivity.workout:
        energy = energy ?? 0.90;
        tempo = tempo ?? 138;
        break;
      case WaveActivity.focus:
        energy = energy ?? 0.32;
        tempo = tempo ?? 92;
        break;
      case WaveActivity.night:
        energy = energy ?? 0.30;
        valence = valence ?? 0.32;
        tempo = tempo ?? 88;
        break;
      case WaveActivity.commute:
        energy = energy ?? 0.68;
        tempo = tempo ?? 116;
        break;
      case WaveActivity.none:
        break;
    }
    return (energy: energy, valence: valence, tempo: tempo);
  }

  bool _isAddonAvailable(String addonId) => _addons.installedAddons
      .any((a) => a.id == addonId && _addons.isAddonEnabled(addonId));

  Future<List<Track>> _searchOnline(String query, {int limit = 16}) async {
    final clean = query.trim();
    if (clean.isEmpty) return const [];

    final candidates = <String>[];
    if (_addons.activeAddonId != null) {
      candidates.add(_addons.activeAddonId!);
    }
    for (final id in const [_scAddonId, _ytAddonId]) {
      if (!candidates.contains(id) && _isAddonAvailable(id)) {
        candidates.add(id);
      }
    }
    for (final a in _addons.installedAddons) {
      if (!candidates.contains(a.id) &&
          _addons.isAddonEnabled(a.id) &&
          a.supportsSearch) {
        candidates.add(a.id);
      }
    }

    for (final addonId in candidates) {
      try {
        final res = await _addons
            .search(clean, addonId: addonId, limit: limit)
            .timeout(const Duration(seconds: 7));
        if (res != null && res.tracks.isNotEmpty) {
          return res.tracks.map((t) => t.toTrack()).toList();
        }
      } catch (e) {
        print('[MyWaveEngine] Online search failed ($addonId, "$clean"): $e');
      }
    }
    return const [];
  }

  /// Queries **SoundCloud `/related`** AND **YouTube Music `RDAMVM` Radio**
  /// **in parallel** for a verified [seed] (no blind `.first` seed lookup).
  Future<List<Track>> _fetchRelatedGraphForSeed(Track seed) async {
    final eff = effectiveArtistAndTitle(seed);
    final query =
        '${primaryArtist(eff.artist)} ${cleanTitleForLookup(eff.title, [eff.artist])}'
            .trim();

    Future<List<Track>> fetchSc() async {
      if (!_isAddonAvailable(_scAddonId)) return const [];
      try {
        String? scTrackId =
            seed.addonId == _scAddonId ? (seed.addonTrackId ?? seed.id) : null;
        if ((scTrackId == null || scTrackId.isEmpty) && query.isNotEmpty) {
          final hit = await _sc
              .search(query, addonId: _scAddonId)
              .timeout(const Duration(seconds: 5));
          final verified = TrackMatcherService.pickVerifiedSeed(
            seed,
            hit.tracks,
            minScore: 0.62,
          );
          scTrackId = verified?.id;
        }
        if (scTrackId == null || scTrackId.isEmpty) return const [];
        final related = await _sc
            .getRelatedTracks(
              scTrackId,
              addonId: _scAddonId,
              limit: 16,
              excludeSnipped: true,
            )
            .timeout(const Duration(seconds: 5));
        return related.map((t) => t.toTrack()).toList();
      } catch (e) {
        print('[MyWaveEngine] SC related failed for "${seed.title}": $e');
        return const [];
      }
    }

    Future<List<Track>> fetchYtm() async {
      if (!_isAddonAvailable(_ytAddonId) || query.isEmpty) return const [];
      try {
        String? ytTrackId =
            seed.addonId == _ytAddonId ? (seed.addonTrackId ?? seed.id) : null;
        if (ytTrackId == null || ytTrackId.isEmpty) {
          final search = await _ytm
              .search(query, addonId: _ytAddonId)
              .timeout(const Duration(seconds: 5));
          final verified = TrackMatcherService.pickVerifiedSeed(
            seed,
            search.tracks,
            minScore: 0.62,
          );
          ytTrackId = verified?.id;
        }
        if (ytTrackId == null || ytTrackId.isEmpty) return const [];
        final radio = await _ytm
            .getRadioTracks(ytTrackId, addonId: _ytAddonId)
            .timeout(const Duration(seconds: 5));
        return radio.map((t) => t.toTrack()).toList();
      } catch (e) {
        print('[MyWaveEngine] YTM radio failed for "${seed.title}": $e');
        return const [];
      }
    }

    final results = await Future.wait([fetchSc(), fetchYtm()]);
    final scTracks = results[0];
    final ytmTracks = results[1];
    // Interleave SC and YTM results so both graphs contribute evenly.
    final merged = <Track>[];
    final maxLen = scTracks.length > ytmTracks.length
        ? scTracks.length
        : ytmTracks.length;
    for (var i = 0; i < maxLen; i++) {
      if (i < scTracks.length) merged.add(scTracks[i]);
      if (i < ytmTracks.length) merged.add(ytmTracks[i]);
    }
    return merged;
  }

  /// Fetches **unheard** tracks from the user's favourite [artists] preferring
  /// official artist catalog `getArtistDetail` -> `topTracks` over raw search.
  Future<List<Track>> _fetchMoreFromFavArtists(
    List<String> artists,
    Set<String> knownKeys, {
    required WaveLanguage language,
  }) async {
    if (artists.isEmpty) return const [];

    Future<List<Track>> forArtist(String artist) async {
      final normTarget = normalizeForMatch(primaryArtist(artist));
      if (normTarget.isEmpty) return const [];
      try {
        List<Track> raw = const [];
        if (_isAddonAvailable(_scAddonId)) {
          final res = await _sc
              .search(artist, addonId: _scAddonId)
              .timeout(const Duration(seconds: 5));
          final matchedArtist = res.artists.where((a) {
            final na = normalizeForMatch(a.name);
            return na == normTarget ||
                (normTarget.length >= 4 && na.contains(normTarget));
          }).firstOrNull;
          if (matchedArtist != null) {
            final detail = await _sc
                .getArtistDetail(matchedArtist.id, addonId: _scAddonId)
                .timeout(const Duration(seconds: 5));
            final top = detail?.topTracks;
            if (top != null && top.isNotEmpty) {
              raw = top
                  .where((t) => !t.isSnipped)
                  .map((t) => t.toTrack())
                  .toList();
            }
          }
          if (raw.isEmpty) {
            raw = res.tracks.map((t) => t.toTrack()).toList();
          }
        }
        if (raw.isEmpty && _isAddonAvailable(_ytAddonId)) {
          final res = await _ytm
              .search(artist, addonId: _ytAddonId)
              .timeout(const Duration(seconds: 5));
          final matchedArtist = res.artists.where((a) {
            final na = normalizeForMatch(a.name);
            return na == normTarget ||
                (normTarget.length >= 4 && na.contains(normTarget));
          }).firstOrNull;
          if (matchedArtist != null) {
            final detail = await _ytm
                .getArtistDetail(matchedArtist.id, addonId: _ytAddonId)
                .timeout(const Duration(seconds: 5));
            final top = detail?.topTracks;
            if (top != null && top.isNotEmpty) {
              raw = top.map((t) => t.toTrack()).toList();
            }
          }
          if (raw.isEmpty) {
            raw = res.tracks.map((t) => t.toTrack()).toList();
          }
        }
        if (raw.isEmpty) {
          raw = await _searchOnline(artist, limit: 12);
        }

        final kept = <Track>[];
        for (final t in raw) {
          if (!isCleanWaveTrack(t, language: language)) continue;
          final rawKey = matchKey(t.artist, t.title);
          final eff = effectiveArtistAndTitle(t);
          final effKey = matchKey(eff.artist, eff.title);
          if (knownKeys.contains(rawKey) || knownKeys.contains(effKey)) {
            continue;
          }
          final normEffArtist = normalizeForMatch(primaryArtist(eff.artist));
          final normRawArtist = normalizeForMatch(primaryArtist(t.artist));
          final normTitle = normalizeForMatch(t.title);
          final matchesArtist = normEffArtist == normTarget ||
              normRawArtist == normTarget ||
              normEffArtist.contains(normTarget) ||
              normTitle.startsWith('$normTarget ');
          if (matchesArtist) {
            kept.add(t);
            if (kept.length >= 8) break;
          }
        }
        return kept;
      } catch (e) {
        print('[MyWaveEngine] Fav-artist fetch failed for "$artist": $e');
        return const [];
      }
    }

    final batches = await Future.wait(artists.map(forArtist));
    return [for (final b in batches) ...b];
  }

  Future<void> _ensureSeededFromFavourites() async {
    if (_taste.seedCount > 0) return;
    final favs = _localLib.getFavourites();
    if (favs.isNotEmpty) {
      await _taste.seedFromImport(favs.take(60).toList(), isFavourites: true);
    }
  }

  /// Generates a fresh "Волна по треку" queue anchored on [seed].
  Future<List<Track>> startWaveForTrack(
    Track seed, {
    int targetCount = 24,
  }) async {
    final nextFilter = WaveFilter(
      mood: VibeMood.all,
      activity: _filter.activity,
      language: _filter.language,
      sourceTrack: seed,
    );
    updateFilter(nextFilter);
    final batch = await generateBatch(
      overrideFilter: nextFilter,
      excludeKeys: {
        matchKey(seed.artist, seed.title),
        matchKey(
          effectiveArtistAndTitle(seed).artist,
          effectiveArtistAndTitle(seed).title,
        ),
      },
      targetCount: targetCount,
    );
    final queue = <Track>[seed, ...batch.where((t) => t.id != seed.id)];
    markWaveTracks(queue);
    return queue;
  }

  Future<List<Track>> generateBatch({
    WaveFilter? overrideFilter,
    Set<String> excludeKeys = const {},
    List<Track> fallbackPool = const [],
    int targetCount = 24,
  }) async {
    final f = overrideFilter ?? _filter;
    final rng = Random();
    await _ensureSeededFromFavourites();

    final favs = _localLib.getFavourites();
    final recentHistory = _history.recentlyPlayed;
    final recentKeys = <String>{
      for (final t in recentHistory.take(40)) matchKey(t.artist, t.title),
      for (final t in recentHistory.take(40))
        matchKey(
          effectiveArtistAndTitle(t).artist,
          effectiveArtistAndTitle(t).title,
        ),
    };
    final knownKeys = <String>{
      for (final t in favs) matchKey(t.artist, t.title),
      for (final t in favs)
        matchKey(
          effectiveArtistAndTitle(t).artist,
          effectiveArtistAndTitle(t).title,
        ),
      for (final t in _taste.seedTracks) matchKey(t.artist, t.title),
    };
    final knownArtistKeys = <String>{
      for (final a in _taste.topArtists(limit: 40))
        normalizeForMatch(primaryArtist(a)),
      for (final t in favs) _effectiveArtistKey(t),
    }..removeWhere((e) => e.isEmpty);

    // Build 3 diverse clean seeds (sourceTrack -> playlist -> taste -> favs -> history).
    final rawSeeds = <Track>[];
    if (f.sourceTrack != null) {
      rawSeeds.add(f.sourceTrack!);
    }
    if (f.sourcePlaylistId != null && f.sourcePlaylistId!.isNotEmpty) {
      final plTracks = List<Track>.from(
        _localLib.getLibraryTracks(f.sourcePlaylistId!),
      )..shuffle(rng);
      rawSeeds.addAll(plTracks.take(6));
    }
    if (rawSeeds.length < 3) {
      rawSeeds.addAll(_taste.pickSeeds(count: 8, random: rng));
    }
    if (rawSeeds.isEmpty) {
      final shuffledFavs = List<Track>.from(favs)..shuffle(rng);
      rawSeeds.addAll(shuffledFavs.take(6));
    }
    if (rawSeeds.isEmpty) {
      rawSeeds.addAll(recentHistory.take(6));
    }
    final cleanSeeds = rawSeeds
        .where((t) =>
            t.id == f.sourceTrack?.id ||
            isCleanWaveTrack(t, language: f.language))
        .toList();
    final seeds =
        (cleanSeeds.isNotEmpty ? cleanSeeds : rawSeeds).take(3).toList();

    // Log-scaled weighted sampling without replacement (no top-3 artist lock-in!).
    final favArtists = f.sourceTrack != null
        ? <String>[
            primaryArtist(effectiveArtistAndTitle(f.sourceTrack!).artist),
            ..._taste
                .sampleWeightedArtists(count: 2, poolLimit: 24, random: rng)
                .where(
                  (a) =>
                      normalizeForMatch(a) !=
                      normalizeForMatch(
                        primaryArtist(
                          effectiveArtistAndTitle(f.sourceTrack!).artist,
                        ),
                      ),
                ),
          ].where((a) => a.isNotEmpty).take(3).toList()
        : _taste.sampleWeightedArtists(count: 3, poolLimit: 24, random: rng);

    final modifier = [
      _moodModifier(f.mood),
      _activityModifier(f.activity),
      _languageModifier(f.language),
    ].where((s) => s.isNotEmpty).join(' ').trim();

    final features = _audioFeatureTargets(f);
    final useReccoBeats = f.mood != VibeMood.all &&
            f.mood != VibeMood.favourite &&
            f.mood != VibeMood.unfamiliar ||
        f.activity != WaveActivity.none;

    // Parallel multi-graph expansion:
    //  1) SC `/related` + YTM `RDAMVM` Radio in parallel per verified seed
    //  2) Official artist catalog tracks for sampled favourite artists
    //  3) Optional mood/activity/language targeted search queries
    //  4) Opportunistic ReccoBeats audio-feature mood steering
    //  5) External rec provider (only when user picked Deezer/Last.fm/LB/ReccoBeats)
    final relatedFutures = seeds.map(_fetchRelatedGraphForSeed).toList();
    final favArtistFuture = f.mood == VibeMood.unfamiliar
        ? Future.value(const <Track>[])
        : _fetchMoreFromFavArtists(
            favArtists,
            {...knownKeys, ...excludeKeys},
            language: f.language,
          );

    final moodFuture = modifier.isNotEmpty
        ? (() async {
            final queries = <String>[];
            if (f.mood != VibeMood.unfamiliar && favArtists.isNotEmpty) {
              queries.add('${favArtists.first} $modifier');
            }
            final topGenres = _taste.topGenres(limit: 2);
            if (topGenres.isNotEmpty) {
              queries.add('${topGenres.first} $modifier');
            }
            queries.add(modifier);
            final batches = await Future.wait(
              queries.take(2).map((q) => _searchOnline(q, limit: 14)),
            );
            return [for (final b in batches) ...b];
          })()
        : Future.value(const <Track>[]);

    final reccoFuture = useReccoBeats && seeds.isNotEmpty
        ? (() async {
            try {
              final recs = await _reccoBeats
                  .moodRecommendations(
                    seeds: seeds,
                    negativeSeeds: _taste.recentDislikedTracks,
                    energy: features.energy,
                    valence: features.valence,
                    tempo: features.tempo,
                    limit: 12,
                  )
                  .timeout(const Duration(milliseconds: 3800));
              final resolved = <Track>[];
              for (final r in recs.take(6)) {
                final hit = await _recs.resolver.resolve(r);
                if (hit != null) resolved.add(hit);
              }
              return resolved;
            } catch (_) {
              return const <Track>[];
            }
          })()
        : Future.value(const <Track>[]);

    final activeRecId = _recs.active.id;
    final recProviderFuture = seeds.isNotEmpty &&
            activeRecId != 'soundcloud' &&
            activeRecId != 'ytmusic'
        ? (() async {
            try {
              final recs = await _recs
                  .similarTo(seeds.first, limit: 10)
                  .timeout(const Duration(seconds: 6));
              final resolved = <Track>[];
              for (final r in recs.take(4)) {
                final hit = await _recs.resolver.resolve(r);
                if (hit != null) resolved.add(hit);
              }
              return resolved;
            } catch (_) {
              return const <Track>[];
            }
          })()
        : Future.value(const <Track>[]);

    final relatedBatches = await Future.wait(relatedFutures);
    final favArtistTracks = await favArtistFuture;
    final moodTracks = await moodFuture;
    final reccoTracks = await reccoFuture;
    final recTracks = await recProviderFuture;

    // Score discovered tracks by multi-seed co-occurrence + taste affinity
    // (or novelty bonus in `unfamiliar` mode).
    final coOccur = <String, int>{};
    final discoveryByKey = <String, Track>{};

    void recordCandidate(Track t, {required bool fromSeedGraph}) {
      if (!isCleanWaveTrack(t, language: f.language)) return;
      final eff = effectiveArtistAndTitle(t);
      final key = matchKey(eff.artist, eff.title);
      if (_taste.isDisliked(t) ||
          _taste.dislikedKeys.contains(key) ||
          excludeKeys.contains(key)) {
        return;
      }
      if (knownKeys.contains(key)) return;
      discoveryByKey.putIfAbsent(key, () => t);
      if (fromSeedGraph) {
        coOccur[key] = (coOccur[key] ?? 0) + 1;
      }
    }

    for (final batch in relatedBatches) {
      final seenInSeed = <String>{};
      for (final t in batch) {
        final eff = effectiveArtistAndTitle(t);
        final key = matchKey(eff.artist, eff.title);
        if (seenInSeed.add(key)) {
          recordCandidate(t, fromSeedGraph: true);
        }
      }
    }
    for (final t in reccoTracks) {
      recordCandidate(t, fromSeedGraph: true);
    }
    for (final t in recTracks) {
      recordCandidate(t, fromSeedGraph: true);
    }
    for (final t in moodTracks) {
      recordCandidate(t, fromSeedGraph: false);
    }

    final scoredDiscovery = discoveryByKey.entries.toList()
      ..sort((a, b) {
        double scoreEntry(MapEntry<String, Track> e) {
          final eff = effectiveArtistAndTitle(e.value);
          final ak = normalizeForMatch(primaryArtist(eff.artist));
          final coBonus = ((coOccur[e.key] ?? 1) - 1) * 3.5;
          final tasteBonus = f.mood == VibeMood.unfamiliar
              ? (knownArtistKeys.contains(ak) ? -3.0 : 2.0)
              : log(1.0 + _taste.artistWeight(eff.artist).clamp(0.0, 40.0)) *
                  1.5;
          final recentPenalty = recentKeys.contains(e.key) ? -4.0 : 0.0;
          return coBonus + tasteBonus + recentPenalty + rng.nextDouble() * 1.8;
        }

        return scoreEntry(b).compareTo(scoreEntry(a));
      });
    final discoveryPool = scoredDiscovery.map((e) => e.value).toList();

    // Rank unheard fav-artist tracks with log-scaled affinity + jitter.
    final rankedFavArtist = List<Track>.from(favArtistTracks)
      ..sort((a, b) {
        final ea = effectiveArtistAndTitle(a);
        final eb = effectiveArtistAndTitle(b);
        final sa =
            log(1.0 + _taste.artistWeight(ea.artist).clamp(0.0, 40.0)) +
                rng.nextDouble() * 1.6;
        final sb =
            log(1.0 + _taste.artistWeight(eb.artist).clamp(0.0, 40.0)) +
                rng.nextDouble() * 1.6;
        return sb.compareTo(sa);
      });

    // Build familiar pool with log-scaled affinity, allowing user's own
    // variants (remixes/sped-up/acoustic they explicitly saved) in familiar.
    final famSource = <Track>[...favs, ..._taste.seedTracks];
    if (f.mood == VibeMood.favourite) {
      for (final lib in _localLib.getLibraries()) {
        famSource.addAll(_localLib.getLibraryTracks(lib.id));
      }
      famSource.addAll(LocalFolderService.instance.getAllLocalTracks());
    }
    final cleanFam = famSource
        .where((t) => isCleanWaveTrack(
              t,
              language: f.language,
              allowVariants: true,
            ))
        .toList();
    final famBase = cleanFam.length >= 4 ? cleanFam : famSource;
    final nonRecentFam = famBase.where((t) {
      final rawKey = matchKey(t.artist, t.title);
      final eff = effectiveArtistAndTitle(t);
      return !recentKeys.contains(rawKey) &&
          !recentKeys.contains(matchKey(eff.artist, eff.title));
    }).toList();
    final familiarPool = List<Track>.from(
      nonRecentFam.length >= 6 ? nonRecentFam : famBase,
    )..sort((a, b) {
        final ea = effectiveArtistAndTitle(a);
        final eb = effectiveArtistAndTitle(b);
        final sa =
            log(1.0 + _taste.artistWeight(ea.artist).clamp(0.0, 40.0)) +
                rng.nextDouble() * 2.2;
        final sb =
            log(1.0 + _taste.artistWeight(eb.artist).clamp(0.0, 40.0)) +
                rng.nextDouble() * 2.2;
        return sb.compareTo(sa);
      });

    if (discoveryPool.length + rankedFavArtist.length < 4) {
      for (final t in fallbackPool) {
        if (isCleanWaveTrack(t, language: f.language) &&
            !knownKeys.contains(matchKey(t.artist, t.title))) {
          discoveryPool.add(t);
        }
      }
      if (discoveryPool.length < 4) {
        final q = modifier.isNotEmpty
            ? modifier
            : (favArtists.isNotEmpty
                ? favArtists.first
                : 'popular music hits');
        final extra = await _searchOnline(q, limit: 16);
        for (final t in extra) {
          if (isCleanWaveTrack(t, language: f.language)) {
            discoveryPool.add(t);
          }
        }
      }
    }

    final composed = composeWaveQueue(
      mood: f.mood,
      familiar: familiarPool,
      favArtistNew: rankedFavArtist,
      discovery: discoveryPool,
      dislikedKeys: _taste.dislikedKeys,
      excludeKeys: excludeKeys,
      targetCount: targetCount,
    );

    if (composed.isNotEmpty) return composed;

    return diversifyAndFilter(
      [...familiarPool, ...discoveryPool, ...fallbackPool],
      dislikedKeys: _taste.dislikedKeys,
      excludeKeys: excludeKeys,
      maxPerArtist: 3,
    ).take(targetCount).toList();
  }

  /// Seamless infinite top-up called by `AppAudioHandler.autoplaySupplier`
  /// when an active wave session runs low.
  Future<List<Track>> nextWaveAutoplayBatch(List<Track> currentQueue) async {
    final exclude = <String>{
      for (final t in currentQueue) matchKey(t.artist, t.title),
      for (final t in currentQueue)
        matchKey(
          effectiveArtistAndTitle(t).artist,
          effectiveArtistAndTitle(t).title,
        ),
    };
    final batch = await generateBatch(
      excludeKeys: exclude,
      targetCount: 14,
    );
    markWaveTracks(batch);
    return batch;
  }
}
