class M3uPlaylistEntry {
  final String title;
  final String artist;
  final int? durationSeconds;

  const M3uPlaylistEntry({
    required this.title,
    required this.artist,
    this.durationSeconds,
  });
}

/// Pure Dart parser for `.m3u` / `.m3u8` playlists.
class M3uPlaylistCodec {
  static final RegExp _extInfRe = RegExp(r'^#EXTINF:\s*(-?\d+)\s*,(.*)$');
  static final RegExp _dashSplitRe = RegExp(r'\s+[-–—]\s+');

  static List<M3uPlaylistEntry> parse(String content) {
    final entries = <M3uPlaylistEntry>[];
    String? pendingTitle;
    String? pendingArtist;
    int? pendingDuration;
    bool hasPendingExtInf = false;

    for (final rawLine in content.split(RegExp(r'\r?\n'))) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;

      if (line.startsWith('#EXTINF:')) {
        final match = _extInfRe.firstMatch(line);
        if (match != null) {
          final rawDur = int.tryParse(match.group(1) ?? '');
          pendingDuration = (rawDur != null && rawDur > 0) ? rawDur : null;
          final meta = (match.group(2) ?? '').trim();
          final split = _splitArtistTitle(meta);
          pendingArtist = split.artist;
          pendingTitle = split.title;
          hasPendingExtInf = true;
        }
        continue;
      }

      if (line.startsWith('#')) continue;

      // Non-comment media path/URL line finishes the entry.
      if (hasPendingExtInf &&
          pendingTitle != null &&
          pendingTitle.isNotEmpty) {
        entries.add(M3uPlaylistEntry(
          title: pendingTitle,
          artist: (pendingArtist != null && pendingArtist.isNotEmpty)
              ? pendingArtist
              : 'Unknown Artist',
          durationSeconds: pendingDuration,
        ));
      } else {
        final fromName = _titleFromPath(line);
        if (fromName.isNotEmpty) {
          final split = _splitArtistTitle(fromName);
          entries.add(M3uPlaylistEntry(
            title: split.title,
            artist: split.artist.isNotEmpty ? split.artist : 'Unknown Artist',
          ));
        }
      }

      pendingTitle = null;
      pendingArtist = null;
      pendingDuration = null;
      hasPendingExtInf = false;
    }

    // Flush trailing #EXTINF without path line if present.
    if (hasPendingExtInf &&
        pendingTitle != null &&
        pendingTitle.isNotEmpty) {
      entries.add(M3uPlaylistEntry(
        title: pendingTitle,
        artist: (pendingArtist != null && pendingArtist.isNotEmpty)
            ? pendingArtist
            : 'Unknown Artist',
        durationSeconds: pendingDuration,
      ));
    }

    return entries;
  }

  static ({String artist, String title}) _splitArtistTitle(String raw) {
    final clean = raw.trim();
    final idx = clean.indexOf(_dashSplitRe);
    if (idx != -1) {
      final m = _dashSplitRe.firstMatch(clean)!;
      final left = clean.substring(0, m.start).trim();
      final right = clean.substring(m.end).trim();
      if (left.isNotEmpty && right.isNotEmpty) {
        return (artist: left, title: right);
      }
    }
    return (artist: '', title: clean);
  }

  static String _titleFromPath(String rawPath) {
    var s = rawPath.trim();
    if (s.startsWith('http://') || s.startsWith('https://')) {
      final uri = Uri.tryParse(s);
      if (uri != null && uri.pathSegments.isNotEmpty) {
        s = Uri.decodeComponent(uri.pathSegments.last);
      }
    } else {
      final slash = s.lastIndexOf(RegExp(r'[/\\]'));
      if (slash != -1) s = s.substring(slash + 1);
    }
    final dot = s.lastIndexOf('.');
    if (dot > 0) s = s.substring(0, dot);
    return s.trim();
  }
}
