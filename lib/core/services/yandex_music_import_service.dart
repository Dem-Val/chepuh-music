import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

class YandexImportedTrack {
  final String id;
  final String title;
  final String artist;
  final String? album;
  final int? durationSeconds;
  final String? artworkUrl;
  final String? genre;

  const YandexImportedTrack({
    required this.id,
    required this.title,
    required this.artist,
    this.album,
    this.durationSeconds,
    this.artworkUrl,
    this.genre,
  });
}

class YandexPlaylistSummary {
  final String ownerUid;
  final String kind;
  final String title;
  final int trackCount;
  final String? artworkUrl;

  const YandexPlaylistSummary({
    required this.ownerUid,
    required this.kind,
    required this.title,
    required this.trackCount,
    this.artworkUrl,
  });
}

/// Client-side Yandex Music importer (no dedicated backend server required).
/// Supports public playlist URLs without login and personal "Мне нравится" /
/// playlists via official Yandex OAuth token stored locally in secure storage.
class YandexMusicImportService extends ChangeNotifier {
  static const String oauthAuthorizeUrl =
      'https://oauth.yandex.ru/authorize?response_type=token&client_id=23cabbbdc6cd418abb4b39c32c41195d';
  static const String _secureTokenKey = 'chepuh_yandex_oauth_token';
  static const String _apiBase = 'https://api.music.yandex.net';
  static const String _userAgent = 'Yandex-Music-API';

  static final RegExp _userPlaylistRe = RegExp(
    r'music\.yandex\.(?:ru|com|by|kz|uz)/users/([^/?#]+)/playlists/(\d+)',
    caseSensitive: false,
  );
  static final RegExp _uuidPlaylistRe = RegExp(
    r'music\.yandex\.(?:ru|com|by|kz|uz)/playlists/([a-zA-Z0-9._-]+)',
    caseSensitive: false,
  );

  final FlutterSecureStorage _secureStorage = const FlutterSecureStorage();
  String? _token;

  String? get token => _token;
  bool get hasToken => _token != null && _token!.trim().isNotEmpty;

  Future<void> init() async {
    try {
      _token = await _secureStorage.read(key: _secureTokenKey);
    } catch (_) {
      _token = null;
    }
  }

  Future<void> saveToken(String rawToken) async {
    final clean = rawToken.trim();
    _token = clean.isEmpty ? null : clean;
    try {
      if (_token == null) {
        await _secureStorage.delete(key: _secureTokenKey);
      } else {
        await _secureStorage.write(key: _secureTokenKey, value: _token);
      }
    } catch (_) {}
    notifyListeners();
  }

  Future<void> clearToken() => saveToken('');

  static bool isYandexPlaylistUrl(String url) =>
      parsePlaylistUrl(url) != null;

  static ({String? owner, String? kind, String? uuid})? parsePlaylistUrl(
    String rawUrl,
  ) {
    final url = rawUrl.trim();
    final userMatch = _userPlaylistRe.firstMatch(url);
    if (userMatch != null) {
      return (
        owner: Uri.decodeComponent(userMatch.group(1)!),
        kind: userMatch.group(2)!,
        uuid: null,
      );
    }
    final uuidMatch = _uuidPlaylistRe.firstMatch(url);
    if (uuidMatch != null) {
      return (
        owner: null,
        kind: null,
        uuid: uuidMatch.group(1)!,
      );
    }
    return null;
  }

  static String? extractAccessTokenFromUrl(String rawUrl) {
    final uri = Uri.tryParse(rawUrl.trim());
    if (uri == null) return null;
    if (uri.queryParameters.containsKey('access_token')) {
      final t = uri.queryParameters['access_token'];
      if (t != null && t.isNotEmpty) return t;
    }
    final frag = uri.fragment;
    if (frag.isNotEmpty && frag.contains('access_token=')) {
      final parsed = Uri.splitQueryString(frag);
      final t = parsed['access_token'];
      if (t != null && t.isNotEmpty) return t;
    }
    return null;
  }

  static String? upscaleCoverUri(String? coverUri) {
    if (coverUri == null || coverUri.trim().isEmpty) return null;
    var clean = coverUri.trim().replaceAll('%%', '400x400');
    if (!clean.startsWith('http://') && !clean.startsWith('https://')) {
      clean = 'https://$clean';
    }
    return clean;
  }

  static YandexImportedTrack? parseTrackJson(Map<String, dynamic> raw) {
    final map = raw['track'] is Map
        ? Map<String, dynamic>.from(raw['track'] as Map)
        : raw;
    final id = map['id']?.toString() ?? '';
    final title = map['title']?.toString().trim() ?? '';
    if (id.isEmpty || title.isEmpty) return null;

    final artistNames = <String>[];
    final artists = map['artists'];
    if (artists is List) {
      for (final a in artists) {
        if (a is Map) {
          final name = a['name']?.toString().trim() ?? '';
          if (name.isNotEmpty) artistNames.add(name);
        }
      }
    }

    String? albumTitle;
    String? genre;
    String? coverUri = map['coverUri']?.toString();
    final albums = map['albums'];
    if (albums is List && albums.isNotEmpty && albums.first is Map) {
      final firstAlbum = albums.first as Map;
      albumTitle = firstAlbum['title']?.toString();
      genre = firstAlbum['genre']?.toString();
      coverUri ??= firstAlbum['coverUri']?.toString();
    }

    final durMs = (map['durationMs'] as num?)?.toInt();
    final durationSec = durMs != null && durMs > 0 ? (durMs / 1000).round() : null;

    return YandexImportedTrack(
      id: id,
      title: title,
      artist: artistNames.isNotEmpty ? artistNames.join(', ') : 'Unknown Artist',
      album: albumTitle,
      durationSeconds: durationSec,
      artworkUrl: upscaleCoverUri(coverUri),
      genre: genre,
    );
  }

  Map<String, String> _headers({String? authToken}) => {
        'User-Agent': _userAgent,
        'Accept': 'application/json',
        'X-Yandex-Music-Client': 'YandexMusicAndroid/24023621',
        if (authToken != null && authToken.trim().isNotEmpty)
          'Authorization': 'OAuth ${authToken.trim()}',
      };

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

  Future<String?> fetchAccountUid(String authToken) async {
    final resp = await http
        .get(
          Uri.parse('$_apiBase/account/status'),
          headers: _headers(authToken: authToken),
        )
        .timeout(const Duration(seconds: 12));
    if (resp.statusCode != 200) {
      throw Exception('Yandex Music auth HTTP ${resp.statusCode}');
    }
    final json = jsonDecode(resp.body);
    final uid = _dig(json, const ['result', 'account', 'uid']);
    return uid?.toString();
  }

  Future<List<YandexImportedTrack>> fetchLikedTracks(String authToken) async {
    final uid = await fetchAccountUid(authToken);
    if (uid == null || uid.isEmpty) {
      throw Exception('Could not fetch Yandex Music account UID');
    }
    final likesResp = await http
        .get(
          Uri.parse('$_apiBase/users/$uid/likes/tracks'),
          headers: _headers(authToken: authToken),
        )
        .timeout(const Duration(seconds: 15));
    if (likesResp.statusCode != 200) {
      throw Exception('Yandex Music likes HTTP ${likesResp.statusCode}');
    }
    final decoded = jsonDecode(likesResp.body);
    final rawItems = _dig(decoded, const ['result', 'library', 'tracks']);
    if (rawItems is! List || rawItems.isEmpty) return const [];

    final ids = <String>[];
    for (final item in rawItems) {
      if (item is Map && item['id'] != null) {
        ids.add(item['id'].toString());
      }
    }
    return _hydrateTrackIds(ids, authToken: authToken);
  }

  Future<List<YandexPlaylistSummary>> fetchUserPlaylists(
    String authToken,
  ) async {
    final uid = await fetchAccountUid(authToken);
    if (uid == null || uid.isEmpty) return const [];
    final resp = await http
        .get(
          Uri.parse('$_apiBase/users/$uid/playlists/list'),
          headers: _headers(authToken: authToken),
        )
        .timeout(const Duration(seconds: 15));
    if (resp.statusCode != 200) {
      throw Exception('Yandex Music playlists HTTP ${resp.statusCode}');
    }
    final decoded = jsonDecode(resp.body);
    final list = decoded is Map ? decoded['result'] : null;
    if (list is! List) return const [];

    final result = <YandexPlaylistSummary>[];
    for (final item in list) {
      if (item is! Map) continue;
      final kind = item['kind']?.toString() ?? '';
      final ownerUid = (item['uid'] ?? _dig(item, const ['owner', 'uid']) ?? uid).toString();
      final title = item['title']?.toString() ?? 'Playlist';
      final trackCount = (item['trackCount'] as num?)?.toInt() ?? 0;
      String? coverUri;
      final cover = item['cover'];
      if (cover is Map) {
        coverUri = cover['uri']?.toString();
        final itemsUri = cover['itemsUri'];
        if (coverUri == null && itemsUri is List && itemsUri.isNotEmpty) {
          coverUri = itemsUri.first?.toString();
        }
      }
      if (kind.isNotEmpty) {
        result.add(YandexPlaylistSummary(
          ownerUid: ownerUid,
          kind: kind,
          title: title,
          trackCount: trackCount,
          artworkUrl: upscaleCoverUri(coverUri),
        ));
      }
    }
    return result;
  }

  Future<List<YandexImportedTrack>> fetchUserPlaylistTracks(
    String authToken,
    String ownerUid,
    String kind,
  ) async {
    final resp = await http
        .get(
          Uri.parse('$_apiBase/users/$ownerUid/playlists/$kind'),
          headers: _headers(authToken: authToken),
        )
        .timeout(const Duration(seconds: 15));
    if (resp.statusCode != 200) {
      throw Exception('Yandex Music playlist HTTP ${resp.statusCode}');
    }
    final decoded = jsonDecode(resp.body);
    return _extractTracksFromPlaylistResult(decoded, authToken: authToken);
  }

  Future<List<YandexImportedTrack>> fetchPublicPlaylist(String rawUrl) async {
    final parsed = parsePlaylistUrl(rawUrl);
    if (parsed == null) {
      throw Exception('Invalid Yandex Music playlist URL');
    }

    if (parsed.uuid != null) {
      final resp = await http
          .get(
            Uri.parse('$_apiBase/playlist/${parsed.uuid}'),
            headers: _headers(authToken: _token),
          )
          .timeout(const Duration(seconds: 15));
      if (resp.statusCode == 200) {
        final decoded = jsonDecode(resp.body);
        return _extractTracksFromPlaylistResult(decoded, authToken: _token);
      }
      throw Exception('Yandex Music playlist HTTP ${resp.statusCode}');
    }

    final owner = parsed.owner!;
    final kind = parsed.kind!;
    // Primary: official mobile API endpoint.
    try {
      final resp = await http
          .get(
            Uri.parse('$_apiBase/users/$owner/playlists/$kind'),
            headers: _headers(authToken: _token),
          )
          .timeout(const Duration(seconds: 15));
      if (resp.statusCode == 200) {
        final decoded = jsonDecode(resp.body);
        final list =
            await _extractTracksFromPlaylistResult(decoded, authToken: _token);
        if (list.isNotEmpty) return list;
      }
    } catch (_) {}

    // Fallback: public web handler.
    final fallbackResp = await http
        .get(
          Uri.parse(
            'https://music.yandex.ru/handlers/playlist.jsx?owner=$owner&kinds=$kind',
          ),
          headers: const {
            'User-Agent':
                'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36',
            'Referer': 'https://music.yandex.ru/',
          },
        )
        .timeout(const Duration(seconds: 15));
    if (fallbackResp.statusCode == 200) {
      final decoded = jsonDecode(fallbackResp.body);
      final rawTracks = _dig(decoded, const ['playlist', 'tracks']);
      if (rawTracks is List) {
        final out = <YandexImportedTrack>[];
        for (final item in rawTracks) {
          if (item is Map) {
            final t = parseTrackJson(Map<String, dynamic>.from(item));
            if (t != null) out.add(t);
          }
        }
        return out;
      }
    }
    throw Exception('Could not load Yandex Music playlist (HTTP ${fallbackResp.statusCode})');
  }

  Future<List<YandexImportedTrack>> _extractTracksFromPlaylistResult(
    dynamic decoded, {
    String? authToken,
  }) async {
    final rawTracks = _dig(decoded, const ['result', 'tracks']);
    if (rawTracks is! List) return const [];

    final parsed = <YandexImportedTrack>[];
    final missingIds = <String>[];
    for (final item in rawTracks) {
      if (item is! Map) continue;
      final map = Map<String, dynamic>.from(item);
      if (map['track'] is Map) {
        final t = parseTrackJson(map);
        if (t != null) parsed.add(t);
      } else if (map['title'] != null) {
        final t = parseTrackJson(map);
        if (t != null) parsed.add(t);
      } else if (map['id'] != null) {
        missingIds.add(map['id'].toString());
      }
    }
    if (missingIds.isNotEmpty) {
      final hydrated = await _hydrateTrackIds(missingIds, authToken: authToken);
      parsed.addAll(hydrated);
    }
    return parsed;
  }

  Future<List<YandexImportedTrack>> _hydrateTrackIds(
    List<String> ids, {
    String? authToken,
  }) async {
    final out = <YandexImportedTrack>[];
    for (var i = 0; i < ids.length; i += 100) {
      final batch = ids.sublist(
        i,
        i + 100 > ids.length ? ids.length : i + 100,
      );
      final resp = await http
          .post(
            Uri.parse('$_apiBase/tracks'),
            headers: {
              ..._headers(authToken: authToken),
              'Content-Type': 'application/x-www-form-urlencoded',
            },
            body: {'track-ids': batch.join(',')},
          )
          .timeout(const Duration(seconds: 15));
      if (resp.statusCode != 200) continue;
      final decoded = jsonDecode(resp.body);
      final list = decoded is Map ? decoded['result'] : null;
      if (list is! List) continue;
      for (final item in list) {
        if (item is Map) {
          final t = parseTrackJson(Map<String, dynamic>.from(item));
          if (t != null) out.add(t);
        }
      }
    }
    return out;
  }
}
