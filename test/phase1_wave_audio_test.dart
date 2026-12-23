import 'dart:math' as math;

import 'package:beatboss/core/models/models.dart';
import 'package:beatboss/core/recommendations/track_matching.dart';
import 'package:beatboss/core/services/artwork_palette_service.dart';
import 'package:beatboss/core/services/history_service.dart';
import 'package:beatboss/core/services/my_wave_engine.dart';
import 'package:beatboss/core/services/soundcloud_service.dart';
import 'package:beatboss/core/services/taste_profile_service.dart';
import 'package:beatboss/core/theme/vibe_theme.dart';
import 'package:beatboss/core/utils/audio_fade_math.dart';
import 'package:flutter_test/flutter_test.dart';

Track _t(String id, String artist, String title, {int? dur = 180}) => Track(
      id: id,
      artist: artist,
      title: title,
      duration: dur,
      addonId: 'com.chepuh.soundcloud',
    );

void main() {
  group('Audio fade math (mpv cubic compensation)', () {
    test('gainToMpvVolume compensates cubic curve accurately', () {
      expect(gainToMpvVolume(1.0, 0.0), 0.0);
      expect(gainToMpvVolume(1.0, 1.0), closeTo(100.0, 1e-6));
      expect(gainToMpvVolume(0.5, 1.0), closeTo(50.0, 1e-6));

      final volHalf = gainToMpvVolume(1.0, 0.5);
      // (volHalf / 100)^3 should recover linear gain 0.5 (no -6 dB hole!).
      expect(math.pow(volHalf / 100.0, 3.0), closeTo(0.5, 1e-4));
      expect(volHalf, greaterThan(79.0));
    });

    test('equalPower maintains constant acoustic power out^2 + in^2 == 1', () {
      for (final x in [0.0, 0.25, 0.5, 0.75, 1.0]) {
        final o = fadeOutGain(x, TransitionCurve.equalPower);
        final i = fadeInGain(x, TransitionCurve.equalPower);
        expect(o * o + i * i, closeTo(1.0, 1e-6));
      }
      expect(fadeOutGain(0.5, TransitionCurve.linear), closeTo(0.5, 1e-6));
      expect(fadeInGain(0.5, TransitionCurve.linear), closeTo(0.5, 1e-6));
      expect(fadeOutGain(0.0, TransitionCurve.smoothstep), closeTo(1.0, 1e-6));
      expect(fadeOutGain(1.0, TransitionCurve.smoothstep), closeTo(0.0, 1e-6));
    });
  });

  group('ArtworkPaletteService.computeBlackoutFactor', () {
    test('leaves dark covers untouched and dims bright covers safely', () {
      expect(
        ArtworkPaletteService.computeBlackoutFactor([0.1, 0.15, 0.2, 0.25]),
        1.0,
      );
      expect(
        ArtworkPaletteService.computeBlackoutFactor(List.filled(10, 0.95)),
        closeTo(0.40, 1e-6),
      );
      expect(
        ArtworkPaletteService.computeBlackoutFactor(List.filled(10, 0.60)),
        closeTo(0.50, 1e-6),
      );
      expect(ArtworkPaletteService.computeBlackoutFactor(const []), 1.0);
    });
  });

  group('HistoryService v3 cap', () {
    test('retains up to 150 recently played tracks', () {
      expect(HistoryService.maxRecentlyPlayed, greaterThanOrEqualTo(150));
      expect(HistoryService.maxRecentSearches, greaterThanOrEqualTo(20));
    });
  });

  group('TasteProfileService v3', () {
    test('attributes SoundCloud reuploads to effective artist', () async {
      final profile = TasteProfileService.inMemory();
      final reupload = _t('sc1', 'DIAMOND MUSIC', 'Три дня дождя - Отпускай');
      await profile.recordLike(reupload);
      expect(profile.artistWeight('Три дня дождя'), 3.0);
      expect(profile.artistWeight('DIAMOND MUSIC'), 0.0);

      await profile.recordDislike(reupload);
      expect(profile.isDisliked(_t('yt1', 'Три дня дождя', 'Отпускай')), isTrue);
    });

    test('log-scaled weighted sampling avoids deterministic top-artist lock-in', () async {
      final profile = TasteProfileService.inMemory();
      // Give Artist Heavy 40.0 weight vs others 3.0.
      for (var i = 0; i < 15; i++) {
        await profile.recordLike(_t('h$i', 'Heavy', 'Song $i'));
      }
      await profile.recordLike(_t('a1', 'AltA', 'Track A'));
      await profile.recordLike(_t('b1', 'AltB', 'Track B'));
      await profile.recordLike(_t('c1', 'AltC', 'Track C'));

      final rng = math.Random(7);
      var altPickedFirst = 0;
      for (var run = 0; run < 40; run++) {
        final sampled = profile.sampleWeightedArtists(count: 1, random: rng);
        if (sampled.isNotEmpty && sampled.first != 'Heavy') {
          altPickedFirst++;
        }
      }
      expect(altPickedFirst, greaterThan(5));
    });
  });

  group('MyWaveEngine v3 noise & unfamiliar filtering', () {
    test('filters expanded RU/EN noise keywords', () {
      expect(MyWaveEngine.isCleanWaveTrack(_t('1', 'A', 'Track - Sped Up')), isFalse);
      expect(MyWaveEngine.isCleanWaveTrack(_t('2', 'A', 'Track (Slowed + Reverb)')), isFalse);
      expect(MyWaveEngine.isCleanWaveTrack(_t('3', 'A', 'Сниппет нового трека')), isFalse);
      expect(MyWaveEngine.isCleanWaveTrack(_t('4', 'A', 'Песня (кавер)')), isFalse);
      expect(MyWaveEngine.isCleanWaveTrack(_t('5', 'A', 'Песня замедленная')), isFalse);
      expect(MyWaveEngine.isCleanWaveTrack(_t('6', 'A', 'Хит (ремикс)')), isFalse);
      expect(MyWaveEngine.isCleanWaveTrack(_t('7', 'A', 'Минусовка')), isFalse);
      expect(MyWaveEngine.isCleanWaveTrack(_t('8', 'A', 'AI Cover Song')), isFalse);
      expect(MyWaveEngine.isCleanWaveTrack(_t('9', 'A', 'Чистый оригинал')), isTrue);
      // User-saved variants allowed when allowVariants: true
      expect(
        MyWaveEngine.isCleanWaveTrack(
          _t('10', 'A', 'Track - Sped Up'),
          allowVariants: true,
        ),
        isTrue,
      );
    });

    test('unfamiliar mode yields pure discovery when discovery is available', () {
      final fam = [_t('f1', 'Fam', 'Song F1')];
      final artistNew = [_t('a1', 'Fam', 'New Song F2')];
      final disc = [
        _t('d1', 'New1', 'D1'),
        _t('d2', 'New2', 'D2'),
        _t('d3', 'New3', 'D3'),
      ];
      final out = MyWaveEngine.composeWaveQueue(
        mood: VibeMood.unfamiliar,
        familiar: fam,
        favArtistNew: artistNew,
        discovery: disc,
        dislikedKeys: const {},
        targetCount: 3,
      );
      expect(out.length, 3);
      expect(out.every((t) => t.id.startsWith('d')), isTrue);
    });

    test('effectiveArtistAndTitleStrings matches track_matching helper', () {
      final res = effectiveArtistAndTitleStrings('Uploader', 'Кино - Группа крови');
      expect(res.artist, 'Кино');
      expect(res.title, 'Группа крови');
    });
  });

  group('SoundCloudService.orderPlayableTracks excludeSnipped', () {
    test('drops 30s Go+ SNIP previews when excludeSnipped is true', () {
      final raw = [
        {
          'id': 1,
          'title': 'Full Track',
          'duration': 200000,
          'full_duration': 200000,
          'policy': 'ALLOW',
          'user': {'username': 'Artist A'},
        },
        {
          'id': 2,
          'title': 'Preview Track',
          'duration': 30000,
          'full_duration': 210000,
          'policy': 'SNIP',
          'user': {'username': 'Artist B'},
        },
      ];
      final withSnip = SoundCloudService.orderPlayableTracks(
        raw,
        addonId: 'com.chepuh.soundcloud',
        excludeSnipped: false,
      );
      final noSnip = SoundCloudService.orderPlayableTracks(
        raw,
        addonId: 'com.chepuh.soundcloud',
        excludeSnipped: true,
      );
      expect(withSnip.length, 2);
      expect(withSnip.last.isSnipped, isTrue);
      expect(noSnip.length, 1);
      expect(noSnip.first.id, '1');
    });
  });
}
