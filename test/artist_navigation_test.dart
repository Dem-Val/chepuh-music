import 'package:beatboss/core/models/addon_models.dart';
import 'package:beatboss/core/services/soundcloud_addon_handler.dart';
import 'package:beatboss/core/services/youtube_music_addon_handler.dart';
import 'package:beatboss/features/shared/artist_navigation.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('splitArtists', () {
    test('handles single names, commas, feat, duplicates, and preserves x/&', () {
      expect(splitArtists('Серега Пират'), ['Серега Пират']);
      expect(splitArtists('TWINKY, Мама Огра'), ['TWINKY', 'Мама Огра']);
      expect(
        splitArtists('shadowraze feat. babyswishh1'),
        ['shadowraze', 'babyswishh1'],
      );
      expect(
        splitArtists('shadowraze ft. babyswishh1, shadowraze'),
        ['shadowraze', 'babyswishh1'],
      );
      expect(splitArtists('xvnki'), ['xvnki']);
      expect(splitArtists('Simon & Garfunkel'), ['Simon & Garfunkel']);
    });
  });

  group('scoreArtistNameMatch', () {
    test('normalizes ё/е and channel suffixes cleanly', () {
      expect(scoreArtistNameMatch('Серега Пират', 'Серёга Пират'), 100);
      expect(
        scoreArtistNameMatch('Серега Пират - Topic', 'Серёга Пират'),
        85,
      );
      expect(
        scoreArtistNameMatch('Серега Пират Official', 'Серёга Пират'),
        85,
      );
      expect(scoreArtistNameMatch('Пошлая Молли', 'Серега Пират'), 0);
    });
  });

  group('pickBestArtistMatch', () {
    test('prefers YouTube Music over SoundCloud on exact tie', () {
      final sc = AddonArtist(
        id: 'sc1',
        name: 'Серега Пират',
        addonId: SoundCloudAddonHandler.addonId,
        artworkURL: 'https://example.com/sc.jpg',
      );
      final ytm = AddonArtist(
        id: 'ytm1',
        name: 'Серега Пират',
        addonId: YouTubeMusicAddonHandler.addonId,
        artworkURL: 'https://example.com/ytm.jpg',
      );

      final picked = pickBestArtistMatch([sc, ytm], 'Серёга Пират');
      expect(picked?.id, 'ytm1');
    });

    test('falls back to SoundCloud when YouTube Music has no match', () {
      final unrelated = AddonArtist(
        id: 'ytm_other',
        name: 'Моргенштерн',
        addonId: YouTubeMusicAddonHandler.addonId,
      );
      final sc = AddonArtist(
        id: 'sc_pirat',
        name: 'Серега Пират',
        addonId: SoundCloudAddonHandler.addonId,
      );

      final picked = pickBestArtistMatch([unrelated, sc], 'Серёга Пират');
      expect(picked?.id, 'sc_pirat');
    });

    test('returns null when no candidates match', () {
      final unrelated = AddonArtist(
        id: 'ytm_other',
        name: 'Пошлая Молли',
        addonId: YouTubeMusicAddonHandler.addonId,
      );
      expect(pickBestArtistMatch([unrelated], 'Серёга Пират'), isNull);
    });
  });
}
