import 'dart:convert';

import 'package:http/http.dart' as http;

/// Serverless Spotify public playlist & album parser.
/// Fetches `https://open.spotify.com/embed/...` directly from the client
/// (no external proxy/Cloudflare worker required).
class SpotifyService {
  static const String _userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36';

  static final RegExp _playlistIdRe = RegExp(
    r'open\.spotify\.com/(?:intl-[a-z-]+/)?(playlist|album)/([a-zA-Z0-9]+)',
    caseSensitive: false,
  );
  static final RegExp _nextDataRe = RegExp(
    r'<script[^>]*id="__NEXT_DATA__"[^>]*>(.*?)</script>',
    dotAll: true,
    caseSensitive: false,
  );

  bool isValidPlaylistUrl(String url) {
    return _playlistIdRe.hasMatch(url.trim());
  }

  static dynamic _dig(dynamic root, List<String> keys) {
    dynamic cur = root;
    for (final k in keys) {
      if (cur is Map) {
        cur = cur[k];
      } else {
        return null;
      }
    }
    return cur;
  }

  /// Parses the `__NEXT_DATA__` JSON payload embedded in Spotify's public
  /// `/embed/playlist/<id>` or `/embed/album/<id>` HTML page.
  static List<SpotifyPlaylistItem> parseEmbedNextDataJson(String jsonStr) {
    final results = <SpotifyPlaylistItem>[];
    final dynamic decoded = jsonDecode(jsonStr);
    if (decoded is! Map) return results;

    final entity = _dig(decoded, const ['props', 'pageProps', 'state', 'data', 'entity']);
    if (entity is! Map) return results;

    String? coverUrl;
    final visual = entity['visualIdentity'] ?? entity['coverArt'];
    if (visual is Map) {
      final images = visual['image'] ?? visual['sources'];
      if (images is List && images.isNotEmpty) {
        final first = images.first;
        if (first is Map && first['url'] is String) {
          coverUrl = first['url'] as String;
        }
      }
    }

    final albumTitle = entity['type']?.toString() == 'album'
        ? (entity['name'] ?? entity['title'])?.toString()
        : null;

    final rawList = entity['trackList'];
    if (rawList is! List) return results;

    for (final item in rawList) {
      if (item is! Map) continue;
      final title = item['title']?.toString().trim() ?? '';
      final subtitle = (item['subtitle'] ?? item['artists'])?.toString().trim() ?? '';
      if (title.isEmpty) continue;

      final durRaw = item['duration'];
      int? durationSec;
      if (durRaw is num && durRaw > 0) {
        // Spotify embed returns milliseconds.
        durationSec = durRaw > 1000 ? (durRaw / 1000).round() : durRaw.round();
      }

      results.add(SpotifyPlaylistItem(
        title: title,
        artist: subtitle.isNotEmpty ? subtitle : 'Unknown Artist',
        album: albumTitle,
        artworkUrl: (coverUrl != null && coverUrl.isNotEmpty) ? coverUrl : null,
        durationSeconds: durationSec,
      ));
    }
    return results;
  }

  Future<List<SpotifyPlaylistItem>> getPlaylistTracks(String url) async {
    final match = _playlistIdRe.firstMatch(url.trim());
    if (match == null) {
      print('[Spotify] Invalid playlist/album URL');
      return const [];
    }

    final kind = match.group(1)!.toLowerCase(); // playlist | album
    final id = match.group(2)!;
    final embedUrl = 'https://open.spotify.com/embed/$kind/$id';

    try {
      final resp = await http.get(
        Uri.parse(embedUrl),
        headers: const {
          'User-Agent': _userAgent,
          'Accept': 'text/html,application/xhtml+xml',
          'Accept-Language': 'ru-RU,ru;q=0.9,en-US;q=0.8,en;q=0.7',
        },
      ).timeout(const Duration(seconds: 15));

      if (resp.statusCode != 200) {
        print('[Spotify] Embed HTTP ${resp.statusCode} for $embedUrl');
        return const [];
      }

      final nextDataMatch = _nextDataRe.firstMatch(resp.body);
      if (nextDataMatch == null) {
        print('[Spotify] __NEXT_DATA__ script not found in embed page');
        return const [];
      }
      return parseEmbedNextDataJson(nextDataMatch.group(1)!);
    } catch (e) {
      print('[Spotify] Local embed parse error: $e');
      return const [];
    }
  }
}

class SpotifyPlaylistItem {
  final String title;
  final String artist;
  final String? album;
  final String? artworkUrl;
  final int? durationSeconds;
  final String? isrc;

  SpotifyPlaylistItem({
    required this.title,
    required this.artist,
    this.album,
    this.artworkUrl,
    this.durationSeconds,
    this.isrc,
  });
}
