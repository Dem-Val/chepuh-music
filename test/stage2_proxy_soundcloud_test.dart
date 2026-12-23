import 'package:beatboss/core/recommendations/recommendation_provider.dart';
import 'package:beatboss/core/recommendations/soundcloud_recommendation_provider.dart';
import 'package:beatboss/core/services/proxy_config.dart';
import 'package:beatboss/core/services/soundcloud_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('ProxyConfig', () {
    test('inactive when type is none or host/port invalid', () {
      expect(const ProxyConfig().isActive, isFalse);
      expect(
        const ProxyConfig(type: ProxyType.socks5, host: '', port: 1080)
            .isActive,
        isFalse,
      );
      expect(
        const ProxyConfig(type: ProxyType.http, host: '127.0.0.1', port: 0)
            .isActive,
        isFalse,
      );
      expect(
        const ProxyConfig(type: ProxyType.http, host: '127.0.0.1', port: 70000)
            .isActive,
        isFalse,
      );
    });

    test('builds HTTP proxy URI with and without credentials', () {
      const noAuth = ProxyConfig(
        type: ProxyType.http,
        host: '127.0.0.1',
        port: 7890,
      );
      expect(noAuth.isActive, isTrue);
      expect(noAuth.toHttpProxyUriString(), 'http://127.0.0.1:7890');

      const withAuth = ProxyConfig(
        type: ProxyType.http,
        host: 'proxy.example.com',
        port: 8080,
        username: 'user@a',
        password: 'p:w/d',
      );
      expect(
        withAuth.toHttpProxyUriString(),
        'http://user%40a:p%3Aw%2Fd@proxy.example.com:8080',
      );

      const socks = ProxyConfig(
        type: ProxyType.socks5,
        host: '127.0.0.1',
        port: 1080,
      );
      expect(socks.toHttpProxyUriString(), isNull);
    });

    test('JSON round-trip respects includePassword flag', () {
      const cfg = ProxyConfig(
        type: ProxyType.socks5,
        host: '127.0.0.1',
        port: 1080,
        username: 'chepuh',
        password: 'secret',
      );
      final withoutPass = cfg.toJson(includePassword: false);
      expect(withoutPass.containsKey('password'), isFalse);

      final restored = ProxyConfig.fromJson(
        withoutPass,
        passwordOverride: 'secret',
      );
      expect(restored, equals(cfg));
    });

    test('detects loopback hosts accurately', () {
      expect(ProxyConfig.isLoopbackHost('localhost'), isTrue);
      expect(ProxyConfig.isLoopbackHost('127.0.0.1'), isTrue);
      expect(ProxyConfig.isLoopbackHost('127.0.0.42'), isTrue);
      expect(ProxyConfig.isLoopbackHost('::1'), isTrue);
      expect(ProxyConfig.isLoopbackHost('[::1]'), isTrue);
      expect(ProxyConfig.isLoopbackHost('music.youtube.com'), isFalse);
      expect(ProxyConfig.isLoopbackHost('soundcloud.com'), isFalse);
    });
  });

  group('SoundCloudService helpers', () {
    test('extractClientIdFromJs matches quoted and query forms', () {
      const sampleId = 'a1b2c3d4e5f6g7h8i9j0k1l2m3n4o5p6';
      expect(
        SoundCloudService.extractClientIdFromJs(
          'var x={client_id:"$sampleId",other:1};',
        ),
        sampleId,
      );
      expect(
        SoundCloudService.extractClientIdFromJs(
          'fetch("https://api-v2.soundcloud.com/tracks?client_id=$sampleId")',
        ),
        sampleId,
      );
      expect(SoundCloudService.extractClientIdFromJs('no id here'), isNull);
    });

    test('upscaleArtwork promotes thumbnails to t500x500', () {
      expect(
        SoundCloudService.upscaleArtwork(
          'https://i1.sndcdn.com/artworks-abc-large.jpg',
        ),
        'https://i1.sndcdn.com/artworks-abc-t500x500.jpg',
      );
      expect(
        SoundCloudService.upscaleArtwork(
          'https://i1.sndcdn.com/artworks-abc-t200x200.png',
        ),
        'https://i1.sndcdn.com/artworks-abc-t500x500.png',
      );
      expect(SoundCloudService.upscaleArtwork(null), isNull);
    });

    test('parseTrack, parseArtist, parsePlaylist map fields cleanly', () {
      final track = SoundCloudService.parseTrack(
        {
          'id': 12345,
          'title': 'Night Drive',
          'duration': 215400,
          'artwork_url': 'https://i1.sndcdn.com/artworks-1-large.jpg',
          'user': {'username': 'DJ Test'},
        },
        addonId: 'com.chepuh.soundcloud',
      );
      expect(track, isNotNull);
      expect(track!.id, '12345');
      expect(track.title, 'Night Drive');
      expect(track.artist, 'DJ Test');
      expect(track.duration, 215);
      expect(track.artworkURL, 'https://i1.sndcdn.com/artworks-1-t500x500.jpg');

      final artist = SoundCloudService.parseArtist(
        {
          'id': 99,
          'username': 'SynthWave',
          'avatar_url': 'https://i1.sndcdn.com/avatars-99-large.jpg',
        },
        addonId: 'com.chepuh.soundcloud',
      );
      expect(artist?.name, 'SynthWave');
      expect(artist?.artworkURL, 'https://i1.sndcdn.com/avatars-99-t500x500.jpg');

      final playlist = SoundCloudService.parsePlaylist(
        {
          'id': 555,
          'title': 'Late Night',
          'track_count': 12,
          'tracks': [
            {'artwork_url': 'https://i1.sndcdn.com/artworks-pl-large.jpg'},
          ],
        },
        addonId: 'com.chepuh.soundcloud',
      );
      expect(playlist?.title, 'Late Night');
      expect(playlist?.trackCount, 12);
      expect(
        playlist?.artworkURL,
        'https://i1.sndcdn.com/artworks-pl-t500x500.jpg',
      );
    });

    test('selectBestTranscoding prefers progressive full streams and skips encrypted', () {
      final list = [
        {
          'url': 'https://example.com/enc',
          'snipped': false,
          'format': {'protocol': 'hls-encrypted', 'mime_type': 'audio/mpeg'},
        },
        {
          'url': 'https://example.com/hls-mp3',
          'snipped': false,
          'format': {'protocol': 'hls', 'mime_type': 'audio/mpeg'},
        },
        {
          'url': 'https://example.com/prog-preview',
          'snipped': true,
          'format': {'protocol': 'progressive', 'mime_type': 'audio/mpeg'},
        },
        {
          'url': 'https://example.com/prog-full',
          'snipped': false,
          'format': {'protocol': 'progressive', 'mime_type': 'audio/mpeg'},
        },
      ];

      expect(
        SoundCloudService.selectBestTranscoding(list)?['url'],
        'https://example.com/prog-full',
      );
      expect(
        SoundCloudService.selectBestTranscoding(list, preferHls: true)?['url'],
        'https://example.com/hls-mp3',
      );

      final onlyEncrypted = [
        {
          'url': 'https://example.com/enc',
          'snipped': false,
          'format': {'protocol': 'hls-encrypted', 'mime_type': 'audio/mpeg'},
        },
      ];
      expect(SoundCloudService.selectBestTranscoding(onlyEncrypted), isNull);
    });

    test('does not misclassify audio/mpegurl as MP3 and prefers 160k/hq AAC', () {
      final list = [
        {
          'url': 'https://api-v2.soundcloud.com/media/1/stream/hls',
          'snipped': false,
          'quality': 'sq',
          'format': {'protocol': 'hls', 'mime_type': 'audio/mpegurl'},
        },
        {
          'url': 'https://api-v2.soundcloud.com/media/1/aac_96k/stream/hls',
          'snipped': false,
          'quality': 'sq',
          'format': {
            'protocol': 'hls',
            'mime_type': 'audio/mp4; codecs="mp4a.40.2"',
          },
        },
        {
          'url': 'https://api-v2.soundcloud.com/media/1/aac_160k/stream/hls',
          'snipped': false,
          'quality': 'hq',
          'format': {
            'protocol': 'hls',
            'mime_type': 'audio/mp4; codecs="mp4a.40.2"',
          },
        },
      ];

      final ranked = SoundCloudService.rankTranscodings(list);
      expect(ranked.length, 3);
      expect(
        ranked[0]['url'],
        'https://api-v2.soundcloud.com/media/1/aac_160k/stream/hls',
      );
      expect(
        ranked[1]['url'],
        'https://api-v2.soundcloud.com/media/1/aac_96k/stream/hls',
      );
      expect(
        ranked[2]['url'],
        'https://api-v2.soundcloud.com/media/1/stream/hls',
      );
      expect(
        SoundCloudService.selectBestTranscoding(list)?['url'],
        'https://api-v2.soundcloud.com/media/1/aac_160k/stream/hls',
      );
    });

    test('orderPlayableTracks skips DRM-only and BLOCK tracks', () {
      final raw = [
        {
          'id': 1,
          'title': 'Blocked Song',
          'policy': 'BLOCK',
          'user': {'username': 'Artist'},
        },
        {
          'id': 2,
          'title': 'Ледяное сердце',
          'policy': 'MONETIZE',
          'duration': 151000,
          'full_duration': 151000,
          'user': {'username': 'Twinky'},
          'media': {
            'transcodings': [
              {
                'url': 'https://api-v2.soundcloud.com/media/2/cbcs',
                'format': {
                  'protocol': 'cbc-encrypted-hls',
                  'mime_type': 'audio/mp4; codecs="mp4a.40.2"',
                },
              },
              {
                'url': 'https://api-v2.soundcloud.com/media/2/cenc',
                'format': {
                  'protocol': 'ctr-encrypted-hls',
                  'mime_type': 'audio/mp4; codecs="mp4a.40.2"',
                },
              },
            ],
          },
        },
        {
          'id': 3,
          'title': 'Preview Track',
          'policy': 'SNIP',
          'duration': 30000,
          'full_duration': 180000,
          'user': {'username': 'Artist'},
          'media': {
            'transcodings': [
              {
                'url': 'https://api-v2.soundcloud.com/media/3/aac',
                'format': {
                  'protocol': 'hls',
                  'mime_type': 'audio/mp4; codecs="mp4a.40.2"',
                },
              },
            ],
          },
        },
        {
          'id': 4,
          'title': 'Full Track',
          'policy': 'MONETIZE',
          'duration': 180000,
          'full_duration': 180000,
          'user': {'username': 'Artist'},
          'media': {
            'transcodings': [
              {
                'url': 'https://api-v2.soundcloud.com/media/4/aac',
                'format': {
                  'protocol': 'hls',
                  'mime_type': 'audio/mp4; codecs="mp4a.40.2"',
                },
              },
            ],
          },
        },
      ];

      final out = SoundCloudService.orderPlayableTracks(
        raw,
        addonId: 'com.chepuh.soundcloud',
      );
      expect(out.map((t) => t.id).toList(), ['4', '3']);
    });
  });

  group('SoundCloudRecommendationProvider', () {
    test('exposes SoundCloud metadata, capabilities, and empty pagination',
        () async {
      final provider = SoundCloudRecommendationProvider();
      expect(provider.id, 'soundcloud');
      expect(provider.displayName, 'SoundCloud');
      expect(provider.needsLogin, isFalse);
      expect(provider.isLoggedIn, isTrue);
      expect(
        provider.capabilities,
        containsAll([
          RecCapability.charts,
          RecCapability.similarTracks,
          RecCapability.personalStations,
        ]),
      );
      expect(await provider.artistTopTracks('Test', page: 2), isEmpty);
      expect(await provider.tagTopTracks('rock', page: 2), isEmpty);
      expect(await provider.chartTopTracks(page: 2), isEmpty);
    });
  });
}
