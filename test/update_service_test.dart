import 'package:beatboss/core/services/update_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('UpdateService.compareSemver', () {
    test('compares standard and v-prefixed versions accurately', () {
      expect(UpdateService.compareSemver('2.1.0', '2.0.8'), greaterThan(0));
      expect(UpdateService.compareSemver('v2.1.1', '2.1.0'), greaterThan(0));
      expect(UpdateService.compareSemver('2.1.0+1', '2.1.0'), equals(0));
      expect(UpdateService.compareSemver('2.0.9', '2.1.0'), lessThan(0));
    });
  });

  group('UpdateService.parseGitHubReleaseJson', () {
    test('extracts version, notes, and Windows exe / Android apk assets', () {
      final info = UpdateService.parseGitHubReleaseJson({
        'tag_name': 'v2.2.0',
        'body': 'Исправлены баги и улучшена волна',
        'published_at': '2026-12-23T18:00:00Z',
        'assets': [
          {
            'name': 'ChePuhMusic-Setup.exe',
            'browser_download_url':
                'https://github.com/user/chepuh-music/releases/download/v2.2.0/ChePuhMusic-Setup.exe',
          },
          {
            'name': 'update.json',
            'browser_download_url':
                'https://github.com/user/chepuh-music/releases/download/v2.2.0/update.json',
          },
          {
            'name': 'ChePuhMusic.apk',
            'browser_download_url':
                'https://github.com/user/chepuh-music/releases/download/v2.2.0/ChePuhMusic.apk',
          },
        ],
      });

      expect(info, isNotNull);
      expect(info!.version, '2.2.0');
      expect(info.notes, 'Исправлены баги и улучшена волна');
      expect(info.publishedAt, '2026-12-23T18:00:00Z');
      expect(info.targets.length, 2);

      final winTarget =
          info.targets.firstWhere((t) => t.platform == 'windows');
      expect(winTarget.autoInstall, isTrue);
      expect(winTarget.url, endsWith('ChePuhMusic-Setup.exe'));

      final androidTarget =
          info.targets.firstWhere((t) => t.platform == 'android');
      expect(androidTarget.autoInstall, isTrue);
      expect(androidTarget.url, endsWith('ChePuhMusic.apk'));
    });

    test('returns null when tag_name and name are missing', () {
      expect(UpdateService.parseGitHubReleaseJson({}), isNull);
      expect(UpdateService.parseGitHubReleaseJson({'tag_name': 'v'}), isNull);
    });
  });

  group('UpdateService URL getters', () {
    test('manifestUrl and githubLatestReleaseApi stay consistent with githubRepo',
        () {
      if (UpdateService.githubRepo.trim().isEmpty) {
        expect(UpdateService.manifestUrl, isEmpty);
        expect(UpdateService.githubLatestReleaseApi, isEmpty);
      } else {
        expect(
          UpdateService.manifestUrl,
          'https://github.com/${UpdateService.githubRepo}/releases/latest/download/update.json',
        );
        expect(
          UpdateService.githubLatestReleaseApi,
          'https://api.github.com/repos/${UpdateService.githubRepo}/releases/latest',
        );
      }
    });
  });
}
