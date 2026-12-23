import 'rec_models.dart';

/// Minimum [scoreMatch] for an addon search hit to count as the recommended
/// track. A matching title with a different artist scores exactly 0.6, so the
/// threshold sits just above that: the artist has to match at least partly.
const double kMatchThreshold = 0.7;

final _brackets = RegExp(r'\([^)]*\)|\[[^\]]*\]');
final _remasterSuffix = RegExp(r'\s[-–]\s.*remaster.*$');
final _featSuffix = RegExp(r'\b(feat|ft)\.?\s.*$');
final _punctuation = RegExp(r'[^\p{L}\p{N}\s]', unicode: true);
final _spaces = RegExp(r'\s+');

/// Extracts the effective `(artist, title)` when uploaders put
/// `"Artist - Title"` inside the track title (e.g. `"Три дня дождя - Отпускай"`
/// uploaded by `"DIAMOND MUSIC"`). Leaves `"Song - Sped Up"` untouched.
final _effectiveDashSplitRe = RegExp(r'\s+[\-–—]\s+');
final _effectiveVersionOnlyRe = RegExp(
  r'^(sped\s*up|speed\s*up|slowed(\s*\+\s*reverb)?|reverb|nightcore|remix|live|acoustic|instrumental|radio\s*edit|edit|extended|demo|clean|explicit|remaster(ed)?(\s+\d{4})?|bonus(\s+track)?|version|ost|prod\..*)$',
  caseSensitive: false,
);

({String artist, String title}) effectiveArtistAndTitleStrings(
  String rawArtist,
  String rawTitle,
) {
  final t = rawTitle.trim();
  final a = rawArtist.trim();
  final match = _effectiveDashSplitRe.firstMatch(t);
  if (match != null) {
    final left = t.substring(0, match.start).trim();
    final right = t.substring(match.end).trim();
    if (left.isNotEmpty &&
        right.isNotEmpty &&
        !_effectiveVersionOnlyRe.hasMatch(right)) {
      return (artist: left, title: right);
    }
  }
  return (artist: a, title: t);
}

/// Lower-cases and strips decoration so "Song (Remastered 2011)" and
/// "Song feat. X" compare equal to "Song".
String normalizeForMatch(String s) {
  var r = s.toLowerCase();
  r = r.replaceAll('ё', 'е');
  r = r.replaceAll(_brackets, ' ');
  r = r.replaceAll(_remasterSuffix, '');
  r = r.replaceAll(_featSuffix, '');
  r = r.replaceAll(_punctuation, ' ');
  return r.replaceAll(_spaces, ' ').trim();
}

// ---- Names for looking a song up in a recommendation source ----
//
// Addons often return decorated names ("Creep (Official Video)", an artist
// called "Radiohead - Topic" or "RadioheadVEVO"). Last.fm only knows the clean
// ones, so lookups try cleaned-up variants too.

final _titleDashSuffix = RegExp(
  r'\s*[\-–—|]\s*(?:\d{4}\s+)?(official|lyrics?|audio|video|remaster(ed)?|live|hd|4k|mv|visuali[sz]er|music video)\b.*$',
  caseSensitive: false,
);
final _titleFeat =
    RegExp(r'\s+(feat\.?|ft\.?|featuring)\s+.*$', caseSensitive: false);
final _artistTopic = RegExp(r'\s*[\-–—]\s*topic$', caseSensitive: false);
final _artistVevo = RegExp(r'\s*vevo$', caseSensitive: false);
final _artistSplit = RegExp(
  r'\s*(?:,|;|&)\s*|\s+(?:feat\.?|ft\.?|featuring|x|with)\s+',
  caseSensitive: false,
);

/// [title] without brackets, "- Official Video" style suffixes, "feat." parts
/// and a leading "Artist - " (for any of [artists]). Falls back to [title]
/// when nothing is left.
String cleanTitleForLookup(String title, [List<String> artists = const []]) {
  var t = title.replaceAll(_brackets, ' ');
  t = t.replaceAll(_titleDashSuffix, '');
  t = t.replaceAll(_titleFeat, '');
  for (final artist in artists) {
    if (artist.trim().isEmpty) continue;
    t = t.replaceFirst(
      RegExp('^\\s*${RegExp.escape(artist.trim())}\\s*[\\-–—:]\\s*',
          caseSensitive: false),
      '',
    );
  }
  t = t.replaceAll(_spaces, ' ').trim();
  return t.isEmpty ? title.trim() : t;
}

/// The first artist of a credit like "A, B", "A & B" or "A feat. B", without
/// "- Topic" or "VEVO" channel suffixes.
String primaryArtist(String artist) {
  final a =
      artist.replaceAll(_artistTopic, '').replaceAll(_artistVevo, '').trim();
  final first = a.split(_artistSplit).first.trim();
  return first.isEmpty ? artist.trim() : first;
}

/// Artist names to try for an artist-level lookup, original first.
List<String> artistVariants(String artist) {
  final result = <String>[];
  for (final a in [artist.trim(), primaryArtist(artist)]) {
    if (a.isNotEmpty && !result.contains(a)) result.add(a);
  }
  return result;
}

/// (artist, title) pairs to try for a song lookup, the original first. A clean
/// name gives exactly one pair, so well-named songs cost a single request.
List<({String artist, String title})> lookupVariants(
    String artist, String title) {
  final primary = primaryArtist(artist);
  final cleaned = cleanTitleForLookup(title, [artist, primary]);
  final seen = <String>{};
  final result = <({String artist, String title})>[];
  for (final a in artistVariants(artist)) {
    for (final t in [title.trim(), cleaned]) {
      if (t.isNotEmpty && seen.add('$a|$t')) {
        result.add((artist: a, title: t));
      }
    }
  }
  return result;
}

/// Identity of a song for "have I already got this one" checks. Unlike
/// `RecTrack.key` it ignores decoration, so "Song (Remastered)" and "Song"
/// count as the same song.
String matchKey(String artist, String title) =>
    '${normalizeForMatch(artist)}|${normalizeForMatch(title)}';

final _versionLabel = RegExp(
  r'^(radio edit|edit|remix|mix|extended|acoustic|version|deluxe|instrumental|mono|stereo|live|clean|explicit|dub|session|demo|bonus|re recorded|orchestral)(\b|\s|$)',
  caseSensitive: false,
);

final _artistSeparators = RegExp(
  r'\s*(?:,|&|\/|;|\bfeat\.?|\bft\.?|\band\b|\bwith\b|\bx\b|\bvs\.?)\s*',
  caseSensitive: false,
);

/// 1.0 for equal. 0.8 when the shorter title is a prefix followed by a recognized
/// version label (e.g. "Song" vs "Song (Radio Edit)" or "Song Radio Edit").
double _titleSimilarity(String a, String b) {
  if (a.isEmpty || b.isEmpty) return 0.0;
  if (a == b) return 1.0;
  final shorter = a.length <= b.length ? a : b;
  final longer = identical(shorter, a) ? b : a;
  if (longer.startsWith('$shorter ')) {
    final remainder = longer.substring(shorter.length + 1).trim();
    if (_versionLabel.hasMatch(remainder)) return 0.8;
  }
  return 0.0;
}

/// 1.0 for equal. 0.8 when complete artist names match across credits
/// (e.g. "Queen" matching "Queen, David Bowie"). Character substrings do not
/// match. Takes the raw credits: the separators are punctuation, which
/// [normalizeForMatch] would strip.
double _artistSimilarity(String a, String b) {
  final na = normalizeForMatch(a);
  final nb = normalizeForMatch(b);
  if (na.isEmpty || nb.isEmpty) return 0.0;
  if (na == nb) return 1.0;
  List<String> names(String credit) => credit
      .toLowerCase()
      .split(_artistSeparators)
      .map(normalizeForMatch)
      .where((s) => s.isNotEmpty)
      .toList();
  final namesB = names(b);
  for (final partA in names(a)) {
    if (namesB.contains(partA)) return 0.8;
  }
  return 0.0;
}

/// Scores how well a candidate (an addon search hit) matches [rec]:
/// an exact ISRC match wins outright (1.0); otherwise 0.6 x title + 0.4 x artist.
double scoreMatch(
  RecTrack rec,
  String candidateTitle,
  String candidateArtist, {
  String? candidateIsrc,
}) {
  final recIsrc = rec.isrc?.trim().toUpperCase();
  final candIsrc = candidateIsrc?.trim().toUpperCase();
  if (recIsrc != null &&
      recIsrc.isNotEmpty &&
      candIsrc != null &&
      candIsrc.isNotEmpty &&
      recIsrc == candIsrc) {
    return 1.0;
  }
  final title = _titleSimilarity(
      normalizeForMatch(rec.title), normalizeForMatch(candidateTitle));
  final artist = _artistSimilarity(rec.artist, candidateArtist);
  return 0.6 * title + 0.4 * artist;
}

const List<String> _importedNoiseKeywords = [
  'cover',
  'karaoke',
  'nightcore',
  'slowed',
  '8d',
  'instrumental',
  'live',
  'acoustic',
  'remix',
  'sped up',
  'speed up',
];

const Map<String, String> _cyrToLat = {
  'а': 'a',
  'б': 'b',
  'в': 'v',
  'г': 'g',
  'д': 'd',
  'е': 'e',
  'ё': 'e',
  'ж': 'zh',
  'з': 'z',
  'и': 'i',
  'й': 'y',
  'к': 'k',
  'л': 'l',
  'м': 'm',
  'н': 'n',
  'о': 'o',
  'п': 'p',
  'р': 'r',
  'с': 's',
  'т': 't',
  'у': 'u',
  'ф': 'f',
  'х': 'h',
  'ц': 'ts',
  'ч': 'ch',
  'ш': 'sh',
  'щ': 'sch',
  'ъ': '',
  'ы': 'y',
  'ь': '',
  'э': 'e',
  'ю': 'yu',
  'я': 'ya',
};

/// Transliterates Russian Cyrillic letters to lowercase Latin equivalents
/// for cross-script matching (e.g. `"Катя Лель"` <-> `"Katya Lel"`).
String transliterateCyrillic(String s) {
  final lower = s.toLowerCase();
  final buf = StringBuffer();
  for (var i = 0; i < lower.length; i++) {
    final ch = lower[i];
    buf.write(_cyrToLat[ch] ?? ch);
  }
  return buf.toString();
}

/// Relaxed cross-addon matcher for imported tracks (Yandex Music, Spotify,
/// CSV/M3U) where uploaders may put `"Artist - Title"` in the title or use an
/// unrelated SoundCloud uploader username. Preserves strict [scoreMatch]
/// behavior when called separately, while strictly rejecting wrong-artist or
/// wrong-title matches so playback falls back to the next provider.
double scoreImportedCandidate({
  required String targetTitle,
  required String targetArtist,
  required String candidateTitle,
  required String candidateArtist,
  String? targetIsrc,
  String? candidateIsrc,
}) {
  final strict = scoreMatch(
    RecTrack(title: targetTitle, artist: targetArtist, isrc: targetIsrc),
    candidateTitle,
    candidateArtist,
    candidateIsrc: candidateIsrc,
  );
  if (strict >= 0.99) return strict;

  final normTargetTitle = normalizeForMatch(targetTitle);
  final primaryTargetArtist = primaryArtist(targetArtist);
  final cleanedCandTitle = normalizeForMatch(
    cleanTitleForLookup(
      candidateTitle,
      [targetArtist, primaryTargetArtist, candidateArtist],
    ),
  );
  final combinedCand = normalizeForMatch('$candidateArtist $candidateTitle');

  final titleTokens =
      normTargetTitle.split(' ').where((t) => t.isNotEmpty).toList();
  final combinedTokens =
      combinedCand.split(' ').where((t) => t.isNotEmpty).toSet();
  final candTitleTokens =
      cleanedCandTitle.split(' ').where((t) => t.isNotEmpty).toSet();

  final latTargetTitle = transliterateCyrillic(normTargetTitle);
  final latCombinedCand = transliterateCyrillic(combinedCand);
  final latCombinedTokens =
      latCombinedCand.split(' ').where((t) => t.isNotEmpty).toSet();
  final latTitleTokens =
      latTargetTitle.split(' ').where((t) => t.isNotEmpty).toList();

  double relaxedTitle = 0.0;
  if (normTargetTitle.isNotEmpty) {
    if (cleanedCandTitle == normTargetTitle) {
      relaxedTitle = 1.0;
    } else if (normTargetTitle.length >= 4 &&
        combinedCand.contains(normTargetTitle)) {
      relaxedTitle = 0.85;
    } else if (titleTokens.isNotEmpty) {
      var matched = 0;
      for (final tok in titleTokens) {
        if (candTitleTokens.contains(tok) || combinedTokens.contains(tok)) {
          matched++;
        }
      }
      relaxedTitle = (matched / titleTokens.length) * 0.8;
    }

    if (relaxedTitle == 0.0 && latTargetTitle.isNotEmpty) {
      if (latTargetTitle.length >= 4 &&
          latCombinedCand.contains(latTargetTitle)) {
        relaxedTitle = 0.85;
      } else if (latTitleTokens.isNotEmpty &&
          latTitleTokens.every(latCombinedTokens.contains)) {
        relaxedTitle = 0.85;
      }
    }
  }

  double relaxedArtist = _artistSimilarity(targetArtist, candidateArtist);
  if (relaxedArtist == 0.0 && targetArtist.trim().isNotEmpty) {
    final artistParts = targetArtist
        .toLowerCase()
        .split(_artistSeparators)
        .map(normalizeForMatch)
        .where((s) => s.isNotEmpty)
        .toList();

    for (final part in artistParts) {
      final partTokens = part.split(' ').where((t) => t.isNotEmpty).toList();
      if (partTokens.isNotEmpty &&
          partTokens.every(combinedTokens.contains)) {
        relaxedArtist = 0.85;
        break;
      }
    }

    if (relaxedArtist == 0.0) {
      for (final part in artistParts) {
        final latPartTokens = transliterateCyrillic(part)
            .split(' ')
            .where((t) => t.isNotEmpty)
            .toList();
        if (latPartTokens.isNotEmpty &&
            latPartTokens.every(latCombinedTokens.contains)) {
          relaxedArtist = 0.75;
          break;
        }
      }
    }
  }

  var relaxed = 0.62 * relaxedTitle + 0.38 * relaxedArtist;

  final targetLower = targetTitle.toLowerCase();
  final candLower = candidateTitle.toLowerCase();
  for (final kw in _importedNoiseKeywords) {
    if (candLower.contains(kw) && !targetLower.contains(kw)) {
      relaxed -= 0.25;
      break;
    }
  }

  var best = strict > relaxed ? strict : relaxed;
  // Guard against matching a same-title song by a completely different artist
  // (e.g. Татьяна Буланова vs TWINKY) or an unrelated song by the same artist.
  if (targetArtist.trim().isNotEmpty && relaxedArtist == 0.0) {
    if (best > 0.35) best = 0.35;
  }
  if (normTargetTitle.isNotEmpty && relaxedTitle < 0.4) {
    if (best > 0.35) best = 0.35;
  }
  return best.clamp(0.0, 1.0);
}
