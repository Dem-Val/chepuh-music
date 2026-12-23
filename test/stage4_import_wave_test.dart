import 'dart:convert';
import 'dart:math';

import 'package:beatboss/core/models/addon_models.dart';
import 'package:beatboss/core/models/models.dart';
import 'package:beatboss/core/recommendations/track_matching.dart';
import 'package:beatboss/core/services/discord_rpc_payload.dart';
import 'package:beatboss/core/services/discord_rpc_service.dart';
import 'package:beatboss/core/services/import_service.dart';
import 'package:beatboss/core/services/my_wave_engine.dart';
import 'package:beatboss/core/services/spotify_service.dart';
import 'package:beatboss/core/services/taste_profile_service.dart';
import 'package:beatboss/core/services/track_matcher_service.dart';
import 'package:beatboss/core/services/yandex_music_import_service.dart';
import 'package:beatboss/core/theme/vibe_theme.dart';
import 'package:beatboss/core/utils/m3u_playlist_codec.dart';
import 'package:beatboss/features/import/playlist_import_dialog.dart';
import 'package:flutter_test/flutter_test.dart';

Track _track(String id, String artist, String title) => Track(
      id: id,
      artist: artist,
      title: title,
      addonId: 'com.beatboss.ytmusic',
    );

void main() {
  group('M3uPlaylistCodec', () {
    test('parses EXTINF and path fallback entries', () {
      const m3u = '''
#EXTM3U
#EXTINF:215,Кино - Группа крови
C:\\Music\\kino.mp3
#EXTINF:180,Daft Punk — Harder, Better, Faster, Stronger
https://example.com/song.mp3
D:\\Music\\Arctic Monkeys - Do I Wanna Know.flac
''';
      final parsed = M3uPlaylistCodec.parse(m3u);
      expect(parsed.length, 3);
      expect(parsed[0].artist, 'Кино');
      expect(parsed[0].title, 'Группа крови');
      expect(parsed[0].durationSeconds, 215);
      expect(parsed[1].artist, 'Daft Punk');
      expect(parsed[1].title, 'Harder, Better, Faster, Stronger');
      expect(parsed[2].artist, 'Arctic Monkeys');
      expect(parsed[2].title, 'Do I Wanna Know');
    });
  });

  group('SpotifyService.parseEmbedNextDataJson', () {
    test('extracts tracks from __NEXT_DATA__ payload', () {
      final jsonStr = jsonEncode({
        'props': {
          'pageProps': {
            'state': {
              'data': {
                'entity': {
                  'type': 'playlist',
                  'visualIdentity': {
                    'image': [
                      {'url': 'https://i.scdn.co/image/cover123'},
                    ],
                  },
                  'trackList': [
                    {
                      'title': 'Blinding Lights',
                      'subtitle': 'The Weeknd',
                      'duration': 200040,
                    },
                    {
                      'title': 'Starboy',
                      'subtitle': 'The Weeknd, Daft Punk',
                      'duration': 230000,
                    },
                  ],
                },
              },
            },
          },
        },
      });
      final tracks = SpotifyService.parseEmbedNextDataJson(jsonStr);
      expect(tracks.length, 2);
      expect(tracks[0].title, 'Blinding Lights');
      expect(tracks[0].artist, 'The Weeknd');
      expect(tracks[0].durationSeconds, 200);
      expect(tracks[0].artworkUrl, 'https://i.scdn.co/image/cover123');
      expect(tracks[1].durationSeconds, 230);
    });
  });

  group('YandexMusicImportService helpers', () {
    test('parses user and UUID playlist URLs', () {
      final u = YandexMusicImportService.parsePlaylistUrl(
        'https://music.yandex.ru/users/test.user/playlists/1042?utm_source=web',
      );
      expect(u?.owner, 'test.user');
      expect(u?.kind, '1042');
      expect(u?.uuid, isNull);

      final uuid = YandexMusicImportService.parsePlaylistUrl(
        'https://music.yandex.ru/playlists/lk.abcdef-1234',
      );
      expect(uuid?.uuid, 'lk.abcdef-1234');
      expect(YandexMusicImportService.isYandexPlaylistUrl('https://google.com'), isFalse);
    });

    test('extracts access_token from OAuth fragment and query', () {
      expect(
        YandexMusicImportService.extractAccessTokenFromUrl(
          'https://music.yandex.ru/#access_token=y0_abc123&token_type=bearer',
        ),
        'y0_abc123',
      );
      expect(
        YandexMusicImportService.extractAccessTokenFromUrl(
          'https://oauth.yandex.ru/callback?access_token=y0_xyz',
        ),
        'y0_xyz',
      );
    });

    test('parseTrackJson maps artist, album, duration, cover and genre', () {
      final t = YandexMusicImportService.parseTrackJson({
        'id': '777',
        'title': 'Перемен',
        'durationMs': 295000,
        'artists': [
          {'name': 'Кино'},
        ],
        'albums': [
          {
            'title': 'Последний герой',
            'genre': 'rusrock',
            'coverUri': 'avatars.yandex.net/get-music-content/1/%%'
          },
        ],
      });
      expect(t, isNotNull);
      expect(t!.artist, 'Кино');
      expect(t.album, 'Последний герой');
      expect(t.durationSeconds, 295);
      expect(t.genre, 'rusrock');
      expect(t.artworkUrl, 'https://avatars.yandex.net/get-music-content/1/400x400');
    });
  });

  group('TrackMatcherService', () {
    test('prefers clean duration-matched version over live/sped-up/cover', () {
      final best = TrackMatcherService.pickBestCandidate(
        targetTitle: 'Blinding Lights',
        targetArtist: 'The Weeknd',
        targetDurationSec: 200,
        candidates: [
          AddonTrack(
            id: '1',
            title: 'Blinding Lights (Live)',
            artist: 'The Weeknd',
            duration: 202,
            addonId: 'com.beatboss.ytmusic',
          ),
          AddonTrack(
            id: '2',
            title: 'Blinding Lights (Sped Up)',
            artist: 'The Weeknd',
            duration: 165,
            addonId: 'com.beatboss.ytmusic',
          ),
          AddonTrack(
            id: '3',
            title: 'Blinding Lights',
            artist: 'The Weeknd',
            duration: 201,
            addonId: 'com.beatboss.ytmusic',
          ),
        ],
      );
      expect(best?.id, '3');
    });
  });

  group('TasteProfileService', () {
    test('seeds favourites, handles like/dislike/skip, and round-trips JSON',
        () async {
      final profile = TasteProfileService.inMemory();
      final t1 = _track('1', 'Кино', 'Группа крови');
      final t2 = _track('2', 'Daft Punk', 'Instant Crush');

      await profile.seedFromImport(
        [t1, t2],
        isFavourites: true,
        trackGenres: {'1': 'rock', '2': 'electronic'},
      );
      expect(profile.seedCount, 2);
      expect(profile.artistWeight('Кино'), 3.0);
      expect(profile.topGenres(), containsAll(['rock', 'electronic']));

      await profile.recordLike(t1);
      expect(profile.artistWeight('Кино'), 6.0);

      await profile.recordDislike(t2);
      expect(profile.isDisliked(t2), isTrue);
      expect(profile.scoreTrack(t2), -100.0);

      final seeds = profile.pickSeeds(count: 2, random: Random(42));
      expect(seeds.map((e) => e.id), contains('1'));
      expect(seeds.map((e) => e.id), isNot(contains('2')));

      final exported = profile.exportJson();
      final restored = TasteProfileService.inMemory();
      await restored.importJson(exported);
      expect(restored.seedCount, 1);
      expect(restored.isDisliked(t2), isTrue);
      expect(restored.artistWeight('Кино'), 6.0);
    });
  });

  group('MyWaveEngine.diversifyAndFilter', () {
    test('removes dislikes/dupes, caps per artist, avoids consecutive repeats',
        () {
      final list = [
        _track('1', 'Artist A', 'Song 1'),
        _track('2', 'Artist A', 'Song 2'),
        _track('3', 'Artist A', 'Song 3'), // capped (maxPerArtist = 2)
        _track('4', 'Artist B', 'Song 4'),
        _track('5', 'Artist B', 'Song 4'), // duplicate key
        _track('6', 'Artist C', 'Disliked Song'),
        _track('7', 'Artist C', 'Song 7'),
      ];

      final out = MyWaveEngine.diversifyAndFilter(
        list,
        dislikedKeys: {'artist c|disliked song'},
        maxPerArtist: 2,
      );

      expect(out.length, 4);
      expect(out.any((t) => t.id == '3'), isFalse);
      expect(out.any((t) => t.id == '6'), isFalse);
      for (var i = 1; i < out.length; i++) {
        expect(out[i].artist, isNot(equals(out[i - 1].artist)));
      }
    });
  });

  group('ImportService.mapImportItem', () {
    test('produces deterministic imported IDs and preserves addon IDs', () {
      final ym1 = ImportService.mapImportItem(ImportItem(
        id: 'ym_0_123',
        title: 'Группа крови (Remastered)',
        subtitle: 'Кино',
        durationSeconds: 280,
      ));
      final ym2 = ImportService.mapImportItem(ImportItem(
        id: 'ym_99_456',
        title: 'Группа крови',
        subtitle: 'кино',
        durationSeconds: 280,
      ));
      expect(ym1.addonId, 'imported');
      expect(ym1.id, startsWith('imp_'));
      expect(ym1.id, ym2.id);

      final yt = ImportService.mapImportItem(ImportItem(
        id: 'dQw4w9WgXcQ',
        title: 'Never Gonna Give You Up',
        subtitle: 'Rick Astley',
        addonId: 'com.beatboss.ytmusic',
      ));
      expect(yt.id, 'dQw4w9WgXcQ');
      expect(yt.addonId, 'com.beatboss.ytmusic');
      expect(yt.addonTrackId, 'dQw4w9WgXcQ');

      final sc = ImportService.mapImportItem(ImportItem(
        id: '987654',
        title: 'Track',
        subtitle: 'Artist',
        addonId: 'com.chepuh.soundcloud',
      ));
      expect(sc.id, 'com.chepuh.soundcloud_987654');
      expect(sc.addonId, 'com.chepuh.soundcloud');
    });
  });

  group('track_matching imported helpers', () {
    test('normalizeForMatch folds ё into е', () {
      expect(normalizeForMatch('Ёлка — Прованс'), 'елка прованс');
      expect(normalizeForMatch('Все ещё'), 'все еще');
    });

    test('scoreImportedCandidate matches SoundCloud reuploads and penalizes noise',
        () {
      final reupload = scoreImportedCandidate(
        targetTitle: 'Мой мармеладный (Speed Up)',
        targetArtist: 'Катя Лель',
        candidateTitle: 'Катя Лель - Мой мармеладный',
        candidateArtist: 'Orkhan Karim',
      );
      expect(reupload, greaterThanOrEqualTo(0.70));

      final nightcore = scoreImportedCandidate(
        targetTitle: 'Мой мармеладный',
        targetArtist: 'Катя Лель',
        candidateTitle: 'Катя Лель Мой мармеладный (Nightcore)',
        candidateArtist: 'dj pulldog',
      );
      final clean = scoreImportedCandidate(
        targetTitle: 'Мой мармеладный',
        targetArtist: 'Катя Лель',
        candidateTitle: 'Катя Лель - Мой мармеладный',
        candidateArtist: 'Orkhan Karim',
      );
      expect(clean, greaterThan(nightcore));
      expect(clean, greaterThanOrEqualTo(0.70));

      final wrongArtistSameTitle = scoreImportedCandidate(
        targetTitle: 'Ледяное сердце',
        targetArtist: 'TWINKY, Мама Огра',
        candidateTitle: 'Ледяное сердце',
        candidateArtist: 'Татьяна Буланова',
      );
      expect(wrongArtistSameTitle, lessThan(0.65));

      final rightMultiArtist = scoreImportedCandidate(
        targetTitle: 'Ледяное сердце',
        targetArtist: 'TWINKY, Мама Огра',
        candidateTitle: 'Ледяное сердце',
        candidateArtist: 'Twinky & Мама Огра',
      );
      expect(rightMultiArtist, greaterThanOrEqualTo(0.90));

      final translitArtist = scoreImportedCandidate(
        targetTitle: 'Мой мармеладный',
        targetArtist: 'Катя Лель',
        candidateTitle: 'Мой мармеладный',
        candidateArtist: 'Katya Lel',
      );
      expect(translitArtist, greaterThanOrEqualTo(0.70));

      final translitBoth = scoreImportedCandidate(
        targetTitle: 'Группа крови',
        targetArtist: 'Кино',
        candidateTitle: 'Gruppa krovi',
        candidateArtist: 'Kino',
      );
      expect(translitBoth, greaterThanOrEqualTo(0.70));

      final cover = scoreImportedCandidate(
        targetTitle: 'Let Me Down Slowly',
        targetArtist: 'Alec Benjamin',
        candidateTitle: 'Let Me Down Slowly (Cover)',
        candidateArtist: 'Random Singer',
      );
      final exact1 = scoreImportedCandidate(
        targetTitle: 'Let Me Down Slowly',
        targetArtist: 'Alec Benjamin',
        candidateTitle: 'Let Me Down Slowly',
        candidateArtist: 'Alec Benjamin',
      );
      expect(exact1, greaterThanOrEqualTo(0.99));
      expect(exact1, greaterThan(cover));

      final exact2 = scoreImportedCandidate(
        targetTitle: 'Level Up!',
        targetArtist: 'N!GHT',
        candidateTitle: 'Level Up!',
        candidateArtist: 'N!GHT',
      );
      expect(exact2, greaterThanOrEqualTo(0.99));

      final unrelated = scoreImportedCandidate(
        targetTitle: 'Let Me Down Slowly',
        targetArtist: 'Alec Benjamin',
        candidateTitle: 'Completely Different Song',
        candidateArtist: 'Other Artist',
      );
      expect(unrelated, lessThan(0.36));
    });
  });

  group('MyWaveEngine smart helpers', () {
    test('effectiveArtistAndTitle extracts Artist - Title from reuploads', () {
      final reupload = Track(
        id: 'sc_1',
        artist: 'DIAMOND MUSIC',
        title: 'Три дня дождя - Отпускай',
        addonId: 'com.chepuh.soundcloud',
      );
      final eff = MyWaveEngine.effectiveArtistAndTitle(reupload);
      expect(eff.artist, 'Три дня дождя');
      expect(eff.title, 'Отпускай');

      final speedUp = Track(
        id: 'sc_2',
        artist: 'Shy Smith',
        title: 'Soaked - Sped Up',
        addonId: 'com.chepuh.soundcloud',
      );
      final eff2 = MyWaveEngine.effectiveArtistAndTitle(speedUp);
      expect(eff2.artist, 'Shy Smith');
      expect(eff2.title, 'Soaked - Sped Up');
    });

    test('isCleanWaveTrack filters noise, durations, and respects language', () {
      Track make(String title, {String artist = 'Artist', int? dur = 180}) =>
          Track(id: title, title: title, artist: artist, duration: dur);

      expect(MyWaveEngine.isCleanWaveTrack(make('Группа крови')), isTrue);
      expect(MyWaveEngine.isCleanWaveTrack(make('Short skit', dur: 40)), isFalse);
      expect(MyWaveEngine.isCleanWaveTrack(make('1 Hour Mix', dur: 3600)), isFalse);
      expect(MyWaveEngine.isCleanWaveTrack(make('Track (Nightcore)')), isFalse);
      expect(MyWaveEngine.isCleanWaveTrack(make('Mashup x Song')), isFalse);
      expect(MyWaveEngine.isCleanWaveTrack(make('Song (Cover)')), isFalse);
      expect(
        MyWaveEngine.isCleanWaveTrack(make('Beat (Instrumental)')),
        isFalse,
      );
      expect(
        MyWaveEngine.isCleanWaveTrack(
          make('Beat (Instrumental)'),
          language: WaveLanguage.instrumental,
        ),
        isTrue,
      );
      expect(
        MyWaveEngine.isCleanWaveTrack(
          make('Ярче звёзд', artist: 'плм'),
          language: WaveLanguage.russian,
        ),
        isTrue,
      );
      expect(
        MyWaveEngine.isCleanWaveTrack(
          make('Blinding Lights', artist: 'The Weeknd'),
          language: WaveLanguage.russian,
        ),
        isFalse,
      );
    });

    test('composeWaveQueue blends buckets per mood and spaces artists', () {
      final fam = [
        _track('f1', 'Artist F1', 'Fav Song 1'),
        _track('f2', 'Artist F2', 'Fav Song 2'),
        _track('f3', 'Artist F3', 'Fav Song 3'),
        _track('f4', 'Artist F4', 'Fav Song 4'),
      ];
      final artistNew = [
        _track('a1', 'Artist F1', 'Unheard Song 1'),
        _track('a2', 'Artist F2', 'Unheard Song 2'),
        _track('a3', 'Artist F3', 'Unheard Song 3'),
      ];
      final disc = [
        _track('d1', 'New Artist 1', 'Disc Song 1'),
        _track('d2', 'New Artist 2', 'Disc Song 2'),
        _track('d3', 'New Artist 3', 'Disc Song 3'),
        _track('d4', 'New Artist 4', 'Disc Song 4'),
      ];

      final favQueue = MyWaveEngine.composeWaveQueue(
        mood: VibeMood.favourite,
        familiar: fam,
        favArtistNew: artistNew,
        discovery: disc,
        dislikedKeys: const {},
        targetCount: 10,
      );
      expect(favQueue.any((t) => t.id.startsWith('f')), isTrue);
      expect(favQueue.any((t) => t.id.startsWith('a')), isTrue);
      expect(favQueue.any((t) => t.id.startsWith('d')), isTrue);
      for (var i = 1; i < favQueue.length; i++) {
        expect(
          favQueue[i].artist,
          isNot(equals(favQueue[i - 1].artist)),
        );
      }

      final unfavQueue = MyWaveEngine.composeWaveQueue(
        mood: VibeMood.unfamiliar,
        familiar: fam,
        favArtistNew: artistNew,
        discovery: disc,
        dislikedKeys: const {},
        targetCount: 10,
      );
      expect(unfavQueue.any((t) => t.id.startsWith('f')), isFalse);
      expect(unfavQueue.any((t) => t.id.startsWith('d')), isTrue);
    });
  });

  group('Discord RPC branding', () {
    test('uses ChePuh Music without addon suffix or Visit BeatBoss button', () {
      final trackNoAlbum = _track('t1', 'Пошлая Молли', 'Буду твоим пёсиком');
      final act1 = buildDiscordActivity(
        track: trackNoAlbum,
        isPlaying: true,
        options: const DiscordRpcOptions(
          enabled: true,
          showAddonName: true,
          addonName: 'SoundCloud',
          showButtons: true,
        ),
      );
      expect(act1, isNotNull);
      expect(act1!['name'], 'ChePuh Music');
      expect((act1['assets'] as Map)['large_text'], 'ChePuh Music');
      expect(act1.containsKey('buttons'), isFalse);

      final trackWithAlbum = Track(
        id: 't2',
        artist: 'Кино',
        title: 'Группа крови',
        albumTitle: 'Группа крови',
        addonId: 'com.beatboss.ytmusic',
      );
      final act2 = buildDiscordActivity(
        track: trackWithAlbum,
        isPlaying: true,
        options: const DiscordRpcOptions(
          enabled: true,
          showAddonName: true,
          addonName: 'YouTube Music',
          showAlbum: true,
          showButtons: true,
        ),
      );
      expect(act2, isNotNull);
      expect(act2!['name'], 'ChePuh Music');
      expect((act2['assets'] as Map)['large_text'], 'Группа крови');
      expect(act2.containsKey('buttons'), isFalse);
    });
  });
}
