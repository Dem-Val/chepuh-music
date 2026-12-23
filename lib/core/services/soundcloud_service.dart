import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../models/addon_models.dart';
import 'settings_service.dart';

class SoundCloudService {
  static const String _apiBase = 'https://api-v2.soundcloud.com';
  static const String _webBase = 'https://soundcloud.com';
  static const String _clientIdCacheKey = 'sc_cached_client_id';
  static const String _clientIdTsCacheKey = 'sc_cached_client_id_ts';
  static const Duration _clientIdTtl = Duration(hours: 24);
  static const Duration _streamCacheTtl = Duration(minutes: 10);
  static const String _userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36';

  static final RegExp _scriptSrcRe = RegExp(
    r'<script[^>]+src="(https://a-v2\.sndcdn\.com/assets/[^"]+\.js)"',
    caseSensitive: false,
  );
  static final RegExp _clientIdQuotedRe = RegExp(
    r'client_id\s*:\s*"([a-zA-Z0-9]{32})"',
  );
  static final RegExp _clientIdQueryRe = RegExp(
    r'client_id=([a-zA-Z0-9]{32})',
  );

  final SettingsService? _settings;
  String? _cachedClientId;
  DateTime? _cachedClientIdAt;
  final Map<String, ({AddonStreamResult result, DateTime fetchedAt})>
      _streamCache = {};

  SoundCloudService({SettingsService? settingsService})
      : _settings = settingsService;

  Map<String, String> get _headers => const {
        'User-Agent': _userAgent,
        'Accept': 'application/json',
        'Origin': _webBase,
        'Referer': '$_webBase/',
      };

  static String? extractClientIdFromJs(String jsBody) {
    final m1 = _clientIdQuotedRe.firstMatch(jsBody);
    if (m1 != null) return m1.group(1);
    final m2 = _clientIdQueryRe.firstMatch(jsBody);
    if (m2 != null) return m2.group(1);
    return null;
  }

  static String? upscaleArtwork(String? url) {
    if (url == null || url.trim().isEmpty) return null;
    return url
        .trim()
        .replaceAll('-large.', '-t500x500.')
        .replaceAll('-t200x200.', '-t500x500.')
        .replaceAll('-t120x120.', '-t500x500.')
        .replaceAll('-badge.', '-t500x500.')
        .replaceAll('-tiny.', '-t500x500.');
  }

  static AddonTrack? parseTrack(
    Map<String, dynamic> json, {
    required String addonId,
  }) {
    final id = json['id']?.toString() ?? '';
    final title = json['title']?.toString().trim() ?? '';
    if (id.isEmpty || title.isEmpty) return null;

    final user = json['user'] is Map ? json['user'] as Map : null;
    final pubMeta = json['publisher_metadata'] is Map
        ? json['publisher_metadata'] as Map
        : null;
    final artist = (pubMeta?['artist']?.toString().trim().isNotEmpty == true)
        ? pubMeta!['artist'].toString().trim()
        : (user?['username']?.toString().trim().isNotEmpty == true)
            ? user!['username'].toString().trim()
            : 'SoundCloud';

    final durationMs = (json['duration'] as num?)?.toInt();
    final fullDurationMs = (json['full_duration'] as num?)?.toInt();
    final policy = json['policy']?.toString().toUpperCase();
    final isSnipped = policy == 'SNIP' ||
        (fullDurationMs != null &&
            durationMs != null &&
            fullDurationMs - durationMs > 15000);
    final artwork = upscaleArtwork(
      json['artwork_url']?.toString() ?? user?['avatar_url']?.toString(),
    );
    final rawGenre = json['genre']?.toString().trim();
    final rawTags = json['tag_list']?.toString().trim();

    return AddonTrack(
      id: id,
      title: title,
      artist: artist,
      album: pubMeta?['album_title']?.toString(),
      duration: durationMs != null && durationMs > 0 ? durationMs ~/ 1000 : null,
      artworkURL: artwork,
      addonId: addonId,
      genre: (rawGenre != null && rawGenre.isNotEmpty) ? rawGenre : null,
      tagList: (rawTags != null && rawTags.isNotEmpty) ? rawTags : null,
      playbackCount: (json['playback_count'] as num?)?.toInt(),
      likesCount: (json['likes_count'] as num?)?.toInt(),
      isSnipped: isSnipped,
    );
  }

  static AddonArtist? parseArtist(
    Map<String, dynamic> json, {
    required String addonId,
  }) {
    final id = json['id']?.toString() ?? '';
    final name = json['username']?.toString().trim() ?? '';
    if (id.isEmpty || name.isEmpty) return null;
    return AddonArtist(
      id: id,
      name: name,
      artworkURL: upscaleArtwork(json['avatar_url']?.toString()),
      addonId: addonId,
    );
  }

  static AddonPlaylist? parsePlaylist(
    Map<String, dynamic> json, {
    required String addonId,
  }) {
    final id = json['id']?.toString() ?? '';
    final title = json['title']?.toString().trim() ?? '';
    if (id.isEmpty || title.isEmpty) return null;
    final rawArtwork = json['artwork_url']?.toString();
    String? fallbackArtwork;
    final tracks = json['tracks'];
    if ((rawArtwork == null || rawArtwork.isEmpty) &&
        tracks is List &&
        tracks.isNotEmpty) {
      for (final item in tracks) {
        if (item is Map && item['artwork_url'] is String) {
          fallbackArtwork = item['artwork_url'] as String;
          break;
        }
      }
    }
    return AddonPlaylist(
      id: id,
      title: title,
      description: json['description']?.toString(),
      artworkURL: upscaleArtwork(rawArtwork ?? fallbackArtwork),
      trackCount: (json['track_count'] as num?)?.toInt(),
      addonId: addonId,
    );
  }

  static List<Map<String, dynamic>> rankTranscodings(
    List<dynamic> transcodings, {
    bool preferHls = false,
  }) {
    final candidates = <Map<String, dynamic>>[];
    for (final raw in transcodings) {
      if (raw is! Map) continue;
      final map = Map<String, dynamic>.from(raw);
      final url = map['url']?.toString() ?? '';
      if (url.isEmpty) continue;
      final format = map['format'] is Map ? map['format'] as Map : null;
      final protocol = format?['protocol']?.toString().toLowerCase() ?? '';
      // Skip DRM-encrypted HLS streams that mpv cannot play directly.
      if (protocol.contains('encrypted')) continue;
      candidates.add(map);
    }
    if (candidates.isEmpty) return const [];

    final fullCandidates =
        candidates.where((t) => t['snipped'] != true).toList();
    final pool = fullCandidates.isNotEmpty ? fullCandidates : candidates;

    int score(Map<String, dynamic> t) {
      final format = t['format'] is Map ? t['format'] as Map : null;
      final protocol = format?['protocol']?.toString().toLowerCase() ?? '';
      final mime = format?['mime_type']?.toString().toLowerCase() ?? '';
      final quality = t['quality']?.toString().toLowerCase() ?? '';
      final url = t['url']?.toString().toLowerCase() ?? '';
      final isProgressive = protocol == 'progressive';
      final isHls = protocol == 'hls';
      // SoundCloud's ABR master playlist (`audio/mpegurl`) often returns 404
      // without OAuth, so never misclassify it as MP3 and rank it last.
      final isMpegUrl = mime.contains('mpegurl');
      final isMp3 = !isMpegUrl &&
          (mime == 'audio/mpeg' ||
              mime.startsWith('audio/mpeg;') ||
              mime.contains('mp3'));
      final isOpus = mime.contains('opus') || mime.contains('ogg');
      final isMp4 = mime.contains('mp4') || mime.contains('aac');

      var s = 0;
      if (isMpegUrl) {
        s -= 200;
      }
      if (preferHls) {
        if (isHls) s += 100;
        if (isProgressive) s += 50;
      } else {
        if (isProgressive) s += 100;
        if (isHls) s += 50;
      }
      if (isMp3) {
        s += 30;
      } else if (isMp4) {
        s += 25;
      } else if (isOpus) {
        s += 20;
      }
      if (quality == 'hq' || url.contains('160k')) {
        s += 10;
      }
      return s;
    }

    pool.sort((a, b) => score(b).compareTo(score(a)));
    return pool;
  }

  static Map<String, dynamic>? selectBestTranscoding(
    List<dynamic> transcodings, {
    bool preferHls = false,
  }) {
    final ranked = rankTranscodings(transcodings, preferHls: preferHls);
    return ranked.isEmpty ? null : ranked.first;
  }

  Future<String?> resolveClientId({
    bool forceRefresh = false,
    String? customClientId,
  }) async {
    final custom = customClientId?.trim() ?? '';
    if (custom.isNotEmpty) return custom;

    final now = DateTime.now();
    if (!forceRefresh) {
      if (_cachedClientId != null &&
          _cachedClientIdAt != null &&
          now.difference(_cachedClientIdAt!) < _clientIdTtl) {
        return _cachedClientId;
      }
      final storedId = _settings?.getString(_clientIdCacheKey);
      final storedTs = _settings?.getInt(_clientIdTsCacheKey);
      if (storedId != null && storedId.isNotEmpty && storedTs != null) {
        final age = now.difference(DateTime.fromMillisecondsSinceEpoch(storedTs));
        if (age < _clientIdTtl) {
          _cachedClientId = storedId;
          _cachedClientIdAt = DateTime.fromMillisecondsSinceEpoch(storedTs);
          return storedId;
        }
      }
    }

    try {
      final homeResp = await http
          .get(Uri.parse(_webBase), headers: {'User-Agent': _userAgent})
          .timeout(const Duration(seconds: 12));
      if (homeResp.statusCode != 200) return null;

      final scriptUrls = _scriptSrcRe
          .allMatches(homeResp.body)
          .map((m) => m.group(1)!)
          .toList()
          .reversed
          .take(8)
          .toList();

      for (final scriptUrl in scriptUrls) {
        try {
          final jsResp = await http
              .get(Uri.parse(scriptUrl), headers: {'User-Agent': _userAgent})
              .timeout(const Duration(seconds: 12));
          if (jsResp.statusCode != 200) continue;
          final found = extractClientIdFromJs(jsResp.body);
          if (found != null && found.isNotEmpty) {
            _cachedClientId = found;
            _cachedClientIdAt = now;
            await _settings?.setString(_clientIdCacheKey, found);
            await _settings?.setInt(
              _clientIdTsCacheKey,
              now.millisecondsSinceEpoch,
            );
            return found;
          }
        } catch (_) {}
      }
    } catch (e) {
      print('[SoundCloud] Failed to discover client_id: $e');
    }
    return null;
  }

  Future<dynamic> _getJson(
    Uri baseUri, {
    String? customClientId,
  }) async {
    for (var attempt = 0; attempt < 2; attempt++) {
      final clientId = await resolveClientId(
        forceRefresh: attempt == 1,
        customClientId: customClientId,
      );
      if (clientId == null || clientId.isEmpty) {
        throw Exception('Could not resolve SoundCloud client_id');
      }
      final qp = Map<String, String>.from(baseUri.queryParameters)
        ..['client_id'] = clientId;
      final uri = baseUri.replace(queryParameters: qp);
      final resp = await http
          .get(uri, headers: _headers)
          .timeout(const Duration(seconds: 12));

      if (resp.statusCode == 200) {
        return jsonDecode(resp.body);
      }
      if ((resp.statusCode == 401 || resp.statusCode == 403) &&
          attempt == 0 &&
          (customClientId?.trim().isEmpty ?? true)) {
        _cachedClientId = null;
        continue;
      }
      throw Exception('SoundCloud HTTP ${resp.statusCode} for ${baseUri.path}');
    }
    return null;
  }

  Future<AddonSearchResult> search(
    String query, {
    required String addonId,
    String? customClientId,
  }) async {
    final cleanQuery = query.trim();
    if (cleanQuery.isEmpty) {
      return AddonSearchResult();
    }

    final tracksUri = Uri.parse('$_apiBase/search/tracks').replace(
      queryParameters: {'q': cleanQuery, 'limit': '25'},
    );
    final playlistsUri =
        Uri.parse('$_apiBase/search/playlists_without_albums').replace(
      queryParameters: {'q': cleanQuery, 'limit': '10'},
    );
    final usersUri = Uri.parse('$_apiBase/search/users').replace(
      queryParameters: {'q': cleanQuery, 'limit': '10'},
    );

    final results = await Future.wait([
      _getJson(tracksUri, customClientId: customClientId)
          .catchError((_) => null),
      _getJson(playlistsUri, customClientId: customClientId)
          .catchError((_) => null),
      _getJson(usersUri, customClientId: customClientId)
          .catchError((_) => null),
    ]);

    final tracks = orderPlayableTracks(
      results[0] is Map ? (results[0]['collection'] as List? ?? const []) : const [],
      addonId: addonId,
    );

    final playlists = <AddonPlaylist>[];
    final plCollection = results[1] is Map ? results[1]['collection'] : null;
    if (plCollection is List) {
      for (final raw in plCollection) {
        if (raw is! Map) continue;
        final parsed = parsePlaylist(
          Map<String, dynamic>.from(raw),
          addonId: addonId,
        );
        if (parsed != null) playlists.add(parsed);
      }
    }

    final artists = <AddonArtist>[];
    final userCollection = results[2] is Map ? results[2]['collection'] : null;
    if (userCollection is List) {
      for (final raw in userCollection) {
        if (raw is! Map) continue;
        final parsed = parseArtist(
          Map<String, dynamic>.from(raw),
          addonId: addonId,
        );
        if (parsed != null) artists.add(parsed);
      }
    }

    return AddonSearchResult(
      tracks: tracks,
      playlists: playlists,
      artists: artists,
    );
  }

  Future<AddonStreamResult?> resolveStream(
    String trackId, {
    String? customClientId,
    bool preferHls = false,
  }) async {
    final cacheKey = '$trackId|$preferHls';
    final cached = _streamCache[cacheKey];
    if (cached != null &&
        DateTime.now().difference(cached.fetchedAt) < _streamCacheTtl) {
      return cached.result;
    }

    final trackJson = await _getJson(
      Uri.parse('$_apiBase/tracks/$trackId'),
      customClientId: customClientId,
    );
    if (trackJson is! Map) return null;

    final media = trackJson['media'] is Map ? trackJson['media'] as Map : null;
    final transcodings = media?['transcodings'];
    if (transcodings is! List || transcodings.isEmpty) return null;

    final ranked = rankTranscodings(transcodings, preferHls: preferHls);
    if (ranked.isEmpty) return null;

    final trackAuth = trackJson['track_authorization']?.toString();
    for (final selected in ranked) {
      final transcodingUrl = selected['url']?.toString() ?? '';
      if (transcodingUrl.isEmpty) continue;

      final resolverUri = Uri.parse(transcodingUrl).replace(
        queryParameters: {
          ...Uri.parse(transcodingUrl).queryParameters,
          if (trackAuth != null && trackAuth.isNotEmpty)
            'track_authorization': trackAuth,
        },
      );

      dynamic streamData;
      try {
        streamData = await _getJson(
          resolverUri,
          customClientId: customClientId,
        );
      } catch (_) {
        continue;
      }
      final streamUrl =
          streamData is Map ? streamData['url']?.toString() ?? '' : '';
      if (streamUrl.isEmpty) continue;

      final formatMap =
          selected['format'] is Map ? selected['format'] as Map : null;
      final protocol = formatMap?['protocol']?.toString().toLowerCase() ?? '';
      final mime = formatMap?['mime_type']?.toString().toLowerCase() ?? '';
      final isOpus = mime.contains('opus') || mime.contains('ogg');
      final isMp4 = mime.contains('mp4') || mime.contains('aac');

      final format = isOpus
          ? 'opus'
          : isMp4
              ? 'm4a'
              : 'mp3';
      final quality = isOpus
          ? 'Opus'
          : isMp4
              ? 'AAC'
              : '128kbps';

      final res = AddonStreamResult(
        url: streamUrl,
        format: format,
        codec: isOpus
            ? 'opus'
            : isMp4
                ? 'aac'
                : 'mp3',
        quality: quality,
        container: protocol == 'hls' ? 'hls' : format,
        manifest: protocol == 'hls' ? 'hls' : 'none',
        headers: const {'User-Agent': _userAgent},
      );
      _streamCache[cacheKey] = (result: res, fetchedAt: DateTime.now());
      return res;
    }
    return null;
  }

  Future<AddonArtist?> getArtistDetail(
    String artistId, {
    required String addonId,
    String? customClientId,
  }) async {
    final results = await Future.wait([
      _getJson(
        Uri.parse('$_apiBase/users/$artistId'),
        customClientId: customClientId,
      ).catchError((_) => null),
      _getJson(
        Uri.parse('$_apiBase/users/$artistId/toptracks')
            .replace(queryParameters: {'limit': '30'}),
        customClientId: customClientId,
      ).catchError((_) => null),
      _getJson(
        Uri.parse('$_apiBase/users/$artistId/tracks')
            .replace(queryParameters: {'limit': '30'}),
        customClientId: customClientId,
      ).catchError((_) => null),
      _getJson(
        Uri.parse('$_apiBase/users/$artistId/albums')
            .replace(queryParameters: {'limit': '15'}),
        customClientId: customClientId,
      ).catchError((_) => null),
      _getJson(
        Uri.parse('$_apiBase/users/$artistId/playlists_without_albums')
            .replace(queryParameters: {'limit': '15'}),
        customClientId: customClientId,
      ).catchError((_) => null),
    ]);

    if (results[0] is! Map) return null;
    final user = Map<String, dynamic>.from(results[0] as Map);
    final base = parseArtist(user, addonId: addonId);
    if (base == null) return null;

    final seenTrackIds = <String>{};
    final topTracks = <AddonTrack>[];

    // Prefer SoundCloud's official /toptracks ordering first.
    final topCol = results[1] is Map ? results[1]['collection'] : null;
    if (topCol is List) {
      for (final t in orderPlayableTracks(topCol, addonId: addonId, excludeSnipped: false)) {
        if (seenTrackIds.add(t.id)) {
          topTracks.add(t);
        }
      }
    }

    // Append any additional tracks sorted by playback count descending.
    final trackCol = results[2] is Map ? results[2]['collection'] : null;
    if (trackCol is List) {
      final extra = orderPlayableTracks(trackCol, addonId: addonId, excludeSnipped: false)
        ..sort((a, b) => (b.playbackCount ?? 0).compareTo(a.playbackCount ?? 0));
      for (final t in extra) {
        if (seenTrackIds.add(t.id)) {
          topTracks.add(t);
        }
      }
    }

    // Keep non-snipped playable tracks ahead of snipped previews while
    // preserving popularity order inside each group.
    final orderedTopTracks = <AddonTrack>[
      ...topTracks.where((t) => !t.isSnipped),
      ...topTracks.where((t) => t.isSnipped),
    ];

    final albums = <AddonAlbum>[];
    final albumCol = results[3] is Map ? results[3]['collection'] : null;
    if (albumCol is List) {
      for (final raw in albumCol) {
        if (raw is! Map) continue;
        final map = Map<String, dynamic>.from(raw);
        final id = map['id']?.toString() ?? '';
        final title = map['title']?.toString().trim() ?? '';
        if (id.isEmpty || title.isEmpty) continue;
        final rawArtwork = map['artwork_url']?.toString();
        String? fallbackArt;
        final tracks = map['tracks'];
        if ((rawArtwork == null || rawArtwork.isEmpty) && tracks is List) {
          for (final item in tracks) {
            if (item is Map && item['artwork_url'] is String) {
              fallbackArt = item['artwork_url'] as String;
              break;
            }
          }
        }
        final dateStr = (map['release_date'] ?? map['created_at'])?.toString();
        final year = (dateStr != null && dateStr.length >= 4)
            ? dateStr.substring(0, 4)
            : null;
        albums.add(
          AddonAlbum(
            id: id,
            title: title,
            artist: base.name,
            artworkURL: upscaleArtwork(rawArtwork ?? fallbackArt),
            trackCount: (map['track_count'] as num?)?.toInt(),
            year: year,
            addonId: addonId,
          ),
        );
      }
    }

    final playlists = <AddonPlaylist>[];
    final plCol = results[4] is Map ? results[4]['collection'] : null;
    if (plCol is List) {
      for (final raw in plCol) {
        if (raw is! Map) continue;
        final p = parsePlaylist(
          Map<String, dynamic>.from(raw),
          addonId: addonId,
        );
        if (p != null) playlists.add(p);
      }
    }

    final bio = user['description']?.toString().trim();

    return AddonArtist(
      id: base.id,
      name: base.name,
      artworkURL: base.artworkURL,
      bio: (bio != null && bio.isNotEmpty) ? bio : null,
      addonId: addonId,
      topTracks: orderedTopTracks,
      albums: albums,
      playlists: playlists,
    );
  }

  Future<AddonPlaylist?> getPlaylistDetail(
    String playlistId, {
    required String addonId,
    String? customClientId,
  }) async {
    final json = await _getJson(
      Uri.parse('$_apiBase/playlists/$playlistId'),
      customClientId: customClientId,
    );
    if (json is! Map) return null;
    final map = Map<String, dynamic>.from(json);
    final base = parsePlaylist(map, addonId: addonId);
    if (base == null) return null;

    final rawTracks = map['tracks'];
    final tracks = <AddonTrack>[];
    final missingIds = <String>[];

    if (rawTracks is List) {
      for (final item in rawTracks) {
        if (item is! Map) continue;
        final tMap = Map<String, dynamic>.from(item);
        if (tMap['title'] != null && tMap['title'].toString().isNotEmpty) {
          final parsed = parseTrack(tMap, addonId: addonId);
          if (parsed != null) tracks.add(parsed);
        } else if (tMap['id'] != null) {
          missingIds.add(tMap['id'].toString());
        }
      }
    }

    // Hydrate stub track entries returned by SoundCloud in batches of 50.
    for (var i = 0; i < missingIds.length; i += 50) {
      final batch = missingIds.sublist(
        i,
        i + 50 > missingIds.length ? missingIds.length : i + 50,
      );
      try {
        final hydrated = await _getJson(
          Uri.parse('$_apiBase/tracks').replace(
            queryParameters: {'ids': batch.join(',')},
          ),
          customClientId: customClientId,
        );
        if (hydrated is List) {
          for (final raw in hydrated) {
            if (raw is! Map) continue;
            final t = parseTrack(
              Map<String, dynamic>.from(raw),
              addonId: addonId,
            );
            if (t != null) tracks.add(t);
          }
        }
      } catch (e) {
        print('[SoundCloud] Hydrate tracks batch error: $e');
      }
    }

    return AddonPlaylist(
      id: base.id,
      title: base.title,
      description: base.description,
      artworkURL: base.artworkURL,
      trackCount: tracks.length,
      addonId: addonId,
      tracks: tracks,
    );
  }

  /// Filters out blocked and DRM-only (`cbc-encrypted-hls` /
  /// `ctr-encrypted-hls`) tracks and orders full-length streams ahead of
  /// 30-second Go+ previews.
  @visibleForTesting
  static List<AddonTrack> orderPlayableTracks(
    List<dynamic> rawTracks, {
    required String addonId,
    bool excludeSnipped = false,
  }) {
    final fullTracks = <AddonTrack>[];
    final snippedTracks = <AddonTrack>[];
    for (final raw in rawTracks) {
      if (raw is! Map) continue;
      final map = Map<String, dynamic>.from(raw);
      final policy = map['policy']?.toString().toUpperCase();
      if (policy == 'BLOCK') continue;

      final media = map['media'];
      final transcodings = media is Map ? media['transcodings'] : null;
      if (transcodings is List && transcodings.isNotEmpty) {
        if (rankTranscodings(transcodings).isEmpty) {
          // All transcodings are DRM-encrypted or empty; skip so playback
          // falls back cleanly to another provider (e.g. YouTube Music).
          continue;
        }
      }

      final parsed = parseTrack(map, addonId: addonId);
      if (parsed == null) continue;
      final dur = (map['duration'] as num?)?.toInt();
      final fullDur = (map['full_duration'] as num?)?.toInt();
      final isSnipped = parsed.isSnipped ||
          policy == 'SNIP' ||
          (fullDur != null && dur != null && fullDur - dur > 15000);
      if (isSnipped) {
        if (!excludeSnipped) snippedTracks.add(parsed);
      } else {
        fullTracks.add(parsed);
      }
    }
    return excludeSnipped
        ? fullTracks
        : <AddonTrack>[...fullTracks, ...snippedTracks];
  }

  Future<List<AddonTrack>> getRelatedTracks(
    String trackId, {
    String addonId = 'com.chepuh.soundcloud',
    int limit = 25,
    String? customClientId,
    bool excludeSnipped = true,
  }) async {
    final cleanId = trackId.trim();
    if (cleanId.isEmpty) return const [];
    final uri = Uri.parse('$_apiBase/tracks/$cleanId/related').replace(
      queryParameters: {'limit': '$limit'},
    );
    final data = await _getJson(uri, customClientId: customClientId);
    final col = data is Map ? data['collection'] : null;
    if (col is! List) return const [];
    return orderPlayableTracks(
      col,
      addonId: addonId,
      excludeSnipped: excludeSnipped,
    );
  }

  Future<List<AddonTrack>> getTrendingTracks({
    String addonId = 'com.chepuh.soundcloud',
    int limit = 30,
    String? customClientId,
  }) async {
    try {
      final uri = Uri.parse('$_apiBase/mixed-selections').replace(
        queryParameters: {'limit': '5'},
      );
      final data = await _getJson(uri, customClientId: customClientId);
      final selections = data is Map ? data['collection'] : null;
      if (selections is List) {
        for (final sel in selections) {
          if (sel is! Map) continue;
          final items = sel['items'];
          final col = items is Map ? items['collection'] : null;
          if (col is! List) continue;
          for (final item in col) {
            if (item is! Map) continue;
            final plId = item['id']?.toString() ?? '';
            if (plId.isEmpty) continue;
            final pl = await getPlaylistDetail(
              plId,
              addonId: addonId,
              customClientId: customClientId,
            );
            final plTracks = pl?.tracks;
            if (plTracks != null && plTracks.isNotEmpty) {
              return plTracks.take(limit).toList();
            }
          }
        }
      }
    } catch (_) {}

    final fallback = await search(
      'trending hits electronic pop hip hop',
      addonId: addonId,
      customClientId: customClientId,
    );
    return fallback.tracks.take(limit).toList();
  }

  Future<String?> getTrackArtwork(
    String trackId, {
    String? customClientId,
  }) async {
    try {
      final json = await _getJson(
        Uri.parse('$_apiBase/tracks/$trackId'),
        customClientId: customClientId,
      );
      if (json is! Map) return null;
      final user = json['user'] is Map ? json['user'] as Map : null;
      return upscaleArtwork(
        json['artwork_url']?.toString() ?? user?['avatar_url']?.toString(),
      );
    } catch (_) {
      return null;
    }
  }
}
