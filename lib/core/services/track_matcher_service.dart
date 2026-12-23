import '../models/addon_models.dart';
import '../models/models.dart';
import '../recommendations/rec_models.dart';
import '../recommendations/track_matching.dart';
import 'addon_service.dart';

/// Scores and selects the best playable match for an imported track across
/// YouTube Music / SoundCloud, filtering out unwanted live/cover/sped-up noise.
class TrackMatcherService {
  static const List<String> _noiseKeywords = [
    'live',
    'cover',
    'sped up',
    'speed up',
    'slowed',
    'nightcore',
    'karaoke',
    '8d',
    'remix',
    'instrumental',
    'acoustic',
  ];

  static double scoreCandidate({
    required String targetTitle,
    required String targetArtist,
    int? targetDurationSec,
    String? targetIsrc,
    required AddonTrack candidate,
  }) {
    final rec = RecTrack(
      title: targetTitle,
      artist: targetArtist,
      isrc: targetIsrc,
    );
    var score = scoreMatch(
      rec,
      candidate.title,
      candidate.artist,
      candidateIsrc: candidate.isrc,
    );

    // Duration proximity bonus / penalty when both durations are known.
    final candDur = candidate.duration;
    if (targetDurationSec != null &&
        targetDurationSec > 0 &&
        candDur != null &&
        candDur > 0) {
      final diff = (targetDurationSec - candDur).abs();
      if (diff <= 5) {
        score += 0.15;
      } else if (diff <= 15) {
        score += 0.06;
      } else if (diff > 45) {
        score -= 0.22;
      }
    }

    // Penalize noisy alternate versions unless requested in target title.
    final targetLower = targetTitle.toLowerCase();
    final candLower = candidate.title.toLowerCase();
    for (final kw in _noiseKeywords) {
      if (candLower.contains(kw) && !targetLower.contains(kw)) {
        score -= 0.30;
        break;
      }
    }

    return score.clamp(0.0, 1.15);
  }

  /// Selects the best verified candidate matching [seed] using
  /// [scoreImportedCandidate] (handles SoundCloud reuploads & transliteration)
  /// plus duration proximity tie-breaking. Returns `null` if nothing meets
  /// [minScore].
  static AddonTrack? pickVerifiedSeed(
    Track seed,
    List<AddonTrack> candidates, {
    double minScore = 0.62,
  }) {
    if (candidates.isEmpty) return null;
    final eff = effectiveArtistAndTitleStrings(seed.artist, seed.title);
    AddonTrack? best;
    var bestScore = minScore;
    for (final c in candidates) {
      var s = scoreImportedCandidate(
        targetTitle: eff.title,
        targetArtist: eff.artist,
        candidateTitle: c.title,
        candidateArtist: c.artist,
        targetIsrc: seed.isrc,
        candidateIsrc: c.isrc,
      );
      final targetDur = seed.duration;
      final candDur = c.duration;
      if (targetDur != null &&
          targetDur > 0 &&
          candDur != null &&
          candDur > 0) {
        final diff = (targetDur - candDur).abs();
        if (diff <= 5) {
          s += 0.08;
        } else if (diff <= 15) {
          s += 0.03;
        } else if (diff > 45) {
          s -= 0.15;
        }
      }
      if (s >= bestScore) {
        bestScore = s;
        best = c;
      }
    }
    return best;
  }

  static AddonTrack? pickBestCandidate({
    required String targetTitle,
    required String targetArtist,
    int? targetDurationSec,
    String? targetIsrc,
    required List<AddonTrack> candidates,
    double minScore = 0.62,
  }) {
    AddonTrack? best;
    var bestScore = minScore;
    for (final c in candidates) {
      final s = scoreCandidate(
        targetTitle: targetTitle,
        targetArtist: targetArtist,
        targetDurationSec: targetDurationSec,
        targetIsrc: targetIsrc,
        candidate: c,
      );
      if (s >= bestScore) {
        bestScore = s;
        best = c;
      }
    }
    return best;
  }

  Future<AddonTrack?> matchTrack(
    AddonService addonService, {
    required String title,
    required String artist,
    int? durationSec,
    String? isrc,
  }) async {
    final query = '${primaryArtist(artist)} ${cleanTitleForLookup(title, [artist])}'.trim();
    if (query.isEmpty) return null;

    final candidates = <String>[];
    if (addonService.activeAddonId != null) {
      candidates.add(addonService.activeAddonId!);
    }
    for (final id in const ['com.chepuh.soundcloud', 'com.beatboss.ytmusic']) {
      if (!candidates.contains(id) &&
          addonService.installedAddons
              .any((a) => a.id == id && addonService.isAddonEnabled(id))) {
        candidates.add(id);
      }
    }

    for (final addonId in candidates) {
      try {
        final res = await addonService
            .search(query, addonId: addonId, limit: 8)
            .timeout(const Duration(seconds: 7));
        if (res == null || res.tracks.isEmpty) continue;
        final best = pickBestCandidate(
          targetTitle: title,
          targetArtist: artist,
          targetDurationSec: durationSec,
          targetIsrc: isrc,
          candidates: res.tracks,
        );
        if (best != null) return best;
      } catch (_) {}
    }
    return null;
  }
}
