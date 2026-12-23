import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/models/addon_models.dart';
import '../../core/models/models.dart';
import '../../core/recommendations/track_matching.dart';
import '../../core/services/addon_service.dart';
import '../../core/services/soundcloud_addon_handler.dart';
import '../../core/services/youtube_music_addon_handler.dart';
import '../../core/utils/app_toast.dart';
import 'addon_detail_screen.dart';

final RegExp _artistSplitRe = RegExp(
  r'\s*(?:,|;)\s*|\s+(?:feat\.?|ft\.?|featuring)\s+',
  caseSensitive: false,
);

final RegExp _channelDecorationSuffixRe = RegExp(
  r'\s*(?:[\-–—]\s*topic|vevo|official|music)\s*$',
  caseSensitive: false,
);

/// Splits a comma/semicolon/`feat.`-separated artist string into distinct
/// trimmed names. Deliberately does NOT split on bare `x` or `&` so artist
/// names like `xvnki` or `Simon & Garfunkel` stay intact.
List<String> splitArtists(String raw) {
  final parts = raw.split(_artistSplitRe);
  final seen = <String>{};
  final out = <String>[];
  for (final p in parts) {
    final trimmed = p.trim();
    if (trimmed.isEmpty) continue;
    if (seen.add(trimmed.toLowerCase())) {
      out.add(trimmed);
    }
  }
  return out;
}

/// Removes trailing channel suffixes like ` - Topic`, ` VEVO`, ` Official`, or
/// ` Music` before normalizing for artist comparison.
@visibleForTesting
String stripArtistChannelDecorations(String raw) {
  var cleaned = raw.trim();
  String prev;
  do {
    prev = cleaned;
    cleaned = cleaned.replaceFirst(_channelDecorationSuffixRe, '').trim();
  } while (cleaned != prev && cleaned.isNotEmpty);
  return normalizeForMatch(cleaned);
}

/// Scores how well [candidateName] matches [targetName]:
/// - `100`: exact normalized match (also normalizes `ё` → `е`).
/// - `85`: exact match after stripping channel suffixes (`- Topic`, `Official`, etc.).
/// - `70`: clean containment where shorter name is >= 4 chars and >= 65% of longer.
/// - `0`: no reliable match.
@visibleForTesting
int scoreArtistNameMatch(String candidateName, String targetName) {
  final candNorm = normalizeForMatch(candidateName);
  final targetNorm = normalizeForMatch(targetName);
  if (candNorm.isEmpty || targetNorm.isEmpty) return 0;
  if (candNorm == targetNorm) return 100;

  final candClean = stripArtistChannelDecorations(candidateName);
  final targetClean = stripArtistChannelDecorations(targetName);
  if (candClean.isNotEmpty && targetClean.isNotEmpty && candClean == targetClean) {
    return 85;
  }

  final a = candClean.isNotEmpty ? candClean : candNorm;
  final b = targetClean.isNotEmpty ? targetClean : targetNorm;
  final shorter = a.length <= b.length ? a : b;
  final longer = a.length > b.length ? a : b;
  if (shorter.length >= 4 &&
      longer.contains(shorter) &&
      (shorter.length / longer.length) >= 0.65) {
    return 70;
  }
  return 0;
}

/// Picks the best matching [AddonArtist] across one or more addon search
/// results. Prefers exact matches, then richer artist profiles (YouTube Music
/// gives structured top songs + albums + avatar over SoundCloud), unless a
/// custom non-built-in [preferredAddonId] matches.
@visibleForTesting
AddonArtist? pickBestArtistMatch(
  List<AddonArtist> artists,
  String targetName, {
  String? preferredAddonId,
}) {
  if (artists.isEmpty) return null;

  int totalScore(AddonArtist a) {
    final nameScore = scoreArtistNameMatch(a.name, targetName);
    if (nameScore < 70) return -1;

    var bonus = 0;
    final isPreferredCustom = preferredAddonId != null &&
        preferredAddonId.isNotEmpty &&
        preferredAddonId != YouTubeMusicAddonHandler.addonId &&
        preferredAddonId != SoundCloudAddonHandler.addonId &&
        a.addonId == preferredAddonId;

    if (isPreferredCustom) {
      bonus += 10;
    } else if (a.addonId == YouTubeMusicAddonHandler.addonId) {
      bonus += 15;
    } else if (a.addonId == SoundCloudAddonHandler.addonId) {
      bonus += 5;
    }

    if (a.artworkURL != null && a.artworkURL!.trim().isNotEmpty) {
      bonus += 2;
    }
    return nameScore * 100 + bonus;
  }

  AddonArtist? best;
  var bestScore = -1;
  for (final a in artists) {
    final score = totalScore(a);
    if (score > bestScore) {
      bestScore = score;
      best = a;
    }
  }
  return best;
}

/// Picks the search result that best fits [name]: delegates to
/// [pickBestArtistMatch] with an exact/fuzzy fallback.
AddonArtist? pickArtist(List<AddonArtist> artists, String name) {
  return pickBestArtistMatch(artists, name) ??
      (artists.isNotEmpty ? artists.first : null);
}

/// Shows a picker dialog when [artists] has multiple separated names.
Future<String?> showArtistPickerDialog(
  BuildContext context,
  List<String> artists,
) {
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(AppStrings.of(ctx).goToArtist),
      contentPadding: const EdgeInsets.symmetric(vertical: 12),
      content: SizedBox(
        width: 320,
        child: ListView.builder(
          shrinkWrap: true,
          itemCount: artists.length,
          itemBuilder: (itemCtx, index) {
            final artist = artists[index];
            return ListTile(
              leading: const Icon(Icons.person_outline_rounded),
              title: Text(
                artist,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              onTap: () => Navigator.of(ctx).pop(artist),
            );
          },
        ),
      ),
    ),
  );
}

/// Opens the page of an artist the addon knows by id.
void openArtistPage(
  BuildContext context, {
  required String id,
  required String addonId,
  required String name,
  String? artwork,
  List<Track>? initialTracks,
}) {
  Navigator.push(
    context,
    MaterialPageRoute(
      builder: (_) => AddonDetailScreen(
        id: id,
        type: AddonDetailType.artist,
        addonId: addonId,
        initialTitle: name,
        initialArtwork: artwork,
        initialTracks: initialTracks,
      ),
    ),
  );
}

/// Returns up to 3 enabled search-capable addon ids, prioritizing YouTube Music,
/// SoundCloud, [preferredAddonId], and the active addon.
List<String> _prioritizedSearchAddonIds(
  AddonService addons, {
  String? preferredAddonId,
}) {
  final enabledSearch = addons.installedAddons
      .where((a) => addons.isAddonEnabled(a.id) && a.supportsSearch)
      .map((a) => a.id)
      .toSet();
  if (enabledSearch.isEmpty) return const [];

  final ordered = <String>[];
  void addIfEnabled(String? id) {
    if (id != null &&
        id.isNotEmpty &&
        enabledSearch.contains(id) &&
        !ordered.contains(id)) {
      ordered.add(id);
    }
  }

  addIfEnabled(YouTubeMusicAddonHandler.addonId);
  addIfEnabled(SoundCloudAddonHandler.addonId);
  addIfEnabled(preferredAddonId);
  addIfEnabled(addons.activeAddonId);
  for (final id in enabledSearch) {
    addIfEnabled(id);
  }
  return ordered.take(3).toList();
}

/// Checks whether [track] belongs to [targetName] via effective artist or
/// separated artist credits.
bool trackMatchesArtist(AddonTrack track, String targetName) {
  final eff = effectiveArtistAndTitleStrings(track.artist, track.title);
  if (scoreArtistNameMatch(eff.artist, targetName) >= 70) return true;
  for (final part in splitArtists(eff.artist)) {
    if (scoreArtistNameMatch(part, targetName) >= 70) return true;
  }
  if (scoreArtistNameMatch(track.artist, targetName) >= 70) return true;
  for (final part in splitArtists(track.artist)) {
    if (scoreArtistNameMatch(part, targetName) >= 70) return true;
  }
  return false;
}

/// Opens the page for the artist called [name], searching all enabled addons
/// in parallel (YouTube Music + SoundCloud + active addon). If no structured
/// artist profile exists, falls back to a synthetic artist page populated with
/// matching tracks from search. Returns false when nothing could be found.
Future<bool> openArtistByName(
  BuildContext context,
  String name, {
  String? preferredAddonId,
}) async {
  final artists = splitArtists(name);
  String target = name.trim();
  if (artists.length > 1) {
    final picked = await showArtistPickerDialog(context, artists);
    if (picked == null || !context.mounted) return true;
    target = picked;
  } else if (artists.length == 1) {
    target = artists.first;
  }
  if (target.isEmpty) return false;

  final addons = context.read<AddonService>();
  final addonIds = _prioritizedSearchAddonIds(
    addons,
    preferredAddonId: preferredAddonId,
  );
  if (addonIds.isEmpty) return false;

  final results = await Future.wait<AddonSearchResult?>(
    addonIds.map(
      (id) => addons.search(target, addonId: id, limit: 10).catchError((Object e) {
        debugPrint('openArtistByName: search failed on $id for "$target": $e');
        return null;
      }),
    ),
  );

  if (!context.mounted) return false;

  final allArtists = <AddonArtist>[];
  final allTracks = <AddonTrack>[];
  for (final res in results) {
    if (res == null) continue;
    allArtists.addAll(res.artists);
    allTracks.addAll(res.tracks);
  }

  final artist = pickBestArtistMatch(
    allArtists,
    target,
    preferredAddonId: preferredAddonId,
  );
  if (artist != null) {
    openArtistPage(
      context,
      id: artist.id,
      addonId: artist.addonId,
      name: artist.name,
      artwork: artist.artworkURL,
    );
    return true;
  }

  // Fallback: synthetic artist page populated from matching search tracks.
  final seenTrackIds = <String>{};
  final matchedTracks = <AddonTrack>[];
  for (final t in allTracks) {
    if (!trackMatchesArtist(t, target)) continue;
    final key = '${t.addonId}_${t.id}';
    if (seenTrackIds.add(key)) {
      matchedTracks.add(t);
    }
  }
  if (matchedTracks.isNotEmpty) {
    matchedTracks.sort(
      (a, b) => (b.playbackCount ?? 0).compareTo(a.playbackCount ?? 0),
    );
    final first = matchedTracks.first;
    final artwork = matchedTracks
        .map((t) => t.artworkURL)
        .firstWhere((u) => u != null && u.trim().isNotEmpty, orElse: () => null);
    openArtistPage(
      context,
      id: AddonDetailScreen.syntheticArtistId,
      addonId: first.addonId,
      name: target,
      artwork: artwork,
      initialTracks: matchedTracks.map((t) => t.toTrack()).toList(),
    );
    return true;
  }

  if (artists.length > 1) {
    AppToast.show(
      context,
      AppStrings.of(context).noArtistPageFound(target),
      isError: true,
    );
    return true;
  }
  return false;
}

/// Opens the page of an album the addon knows by id.
void openAlbumPage(
  BuildContext context, {
  required String id,
  required String addonId,
  required String title,
  String? artwork,
}) {
  Navigator.push(
    context,
    MaterialPageRoute(
      builder: (_) => AddonDetailScreen(
        id: id,
        type: AddonDetailType.album,
        addonId: addonId,
        initialTitle: title,
        initialArtwork: artwork,
      ),
    ),
  );
}

/// Opens the page for the album called [albumTitle], looking it up in the
/// active addon. Returns false when no matching album is found.
Future<bool> openAlbumByName(
  BuildContext context,
  String albumTitle, {
  String? artistName,
}) async {
  final target = albumTitle.trim();
  if (target.isEmpty) return false;
  final addons = context.read<AddonService>();
  AddonSearchResult? result;
  try {
    result = await addons.search(target, limit: 15);
  } catch (e) {
    debugPrint('openAlbumByName: search failed for "$target": $e');
  }
  final albums = result?.albums ?? const <AddonAlbum>[];
  if (albums.isEmpty || !context.mounted) return false;
  final wantedAlbum = normalizeForMatch(target);
  final wantedArtist =
      artistName != null ? normalizeForMatch(artistName) : '';
  AddonAlbum? match;
  for (final a in albums) {
    if (normalizeForMatch(a.title) == wantedAlbum) {
      if (wantedArtist.isEmpty ||
          normalizeForMatch(a.artist).contains(wantedArtist) ||
          wantedArtist.contains(normalizeForMatch(a.artist))) {
        match = a;
        break;
      }
      match ??= a;
    }
  }
  match ??= albums.firstWhere(
    (a) => normalizeForMatch(a.title) == wantedAlbum,
    orElse: () => albums.first,
  );
  if (normalizeForMatch(match.title) != wantedAlbum || !context.mounted) {
    return false;
  }
  openAlbumPage(
    context,
    id: match.id,
    addonId: match.addonId,
    title: match.title,
    artwork: match.artworkURL,
  );
  return true;
}

/// Renders artist names where each artist is individually tappable to open
/// that specific artist's page, with desktop hover cursor & underline feedback.
class ClickableArtistText extends StatefulWidget {
  final String artist;
  final TextStyle? style;
  final TextAlign textAlign;
  final int maxLines;
  final String? preferredAddonId;

  const ClickableArtistText(
    this.artist, {
    super.key,
    this.style,
    this.textAlign = TextAlign.start,
    this.maxLines = 1,
    this.preferredAddonId,
  });

  @override
  State<ClickableArtistText> createState() => _ClickableArtistTextState();
}

class _ClickableArtistTextState extends State<ClickableArtistText> {
  final List<TapGestureRecognizer> _recognizers = [];
  bool _hovered = false;
  bool _loading = false;

  void _disposeRecognizers() {
    for (final r in _recognizers) {
      r.dispose();
    }
    _recognizers.clear();
  }

  @override
  void dispose() {
    _disposeRecognizers();
    super.dispose();
  }

  Future<void> _openSingle(String name) async {
    if (_loading) return;
    final clean = name.trim();
    if (clean.isEmpty) return;
    setState(() => _loading = true);
    try {
      final opened = await openArtistByName(
        context,
        clean,
        preferredAddonId: widget.preferredAddonId,
      );
      if (!opened && mounted) {
        AppToast.show(
          context,
          AppStrings.of(context).noArtistPageFound(clean),
          isError: true,
        );
      }
    } finally {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  TextStyle _effectiveStyle(BuildContext context) {
    final base = widget.style ?? DefaultTextStyle.of(context).style;
    if (!_hovered) return base;
    final baseColor = base.color;
    return base.copyWith(
      decoration: TextDecoration.underline,
      decorationColor: baseColor?.withValues(alpha: 0.7),
      color: baseColor != null ? baseColor.withValues(alpha: 1.0) : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    _disposeRecognizers();
    final parts = splitArtists(widget.artist);
    final style = _effectiveStyle(context);

    Widget content;
    if (parts.length <= 1) {
      final single = parts.isEmpty ? widget.artist : parts.first;
      content = GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _openSingle(single),
        child: Text(
          widget.artist,
          maxLines: widget.maxLines,
          overflow: TextOverflow.ellipsis,
          textAlign: widget.textAlign,
          style: style,
        ),
      );
    } else {
      final spans = <InlineSpan>[];
      for (var i = 0; i < parts.length; i++) {
        final name = parts[i];
        final rec = TapGestureRecognizer()..onTap = () => _openSingle(name);
        _recognizers.add(rec);
        spans.add(TextSpan(text: name, recognizer: rec));
        if (i < parts.length - 1) {
          spans.add(const TextSpan(text: ', '));
        }
      }

      content = Text.rich(
        TextSpan(children: spans, style: style),
        maxLines: widget.maxLines,
        overflow: TextOverflow.ellipsis,
        textAlign: widget.textAlign,
      );
    }

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) {
        if (!_hovered && mounted) setState(() => _hovered = true);
      },
      onExit: (_) {
        if (_hovered && mounted) setState(() => _hovered = false);
      },
      child: Opacity(
        opacity: _loading ? 0.6 : 1.0,
        child: content,
      ),
    );
  }
}
