import 'dart:convert';
import 'dart:io';

import 'package:beatboss/core/services/obs_overlay_server.dart';
import 'package:beatboss/core/services/windows_desktop_service.dart';
import 'package:beatboss/core/theme/app_theme.dart';
import 'package:beatboss/core/theme/dotify_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Dotify OLED Theme', () {
    test('AppUiStyle.dotify is default and uses pure OLED #000000 background', () {
      expect(uiStyleFromString(null), AppUiStyle.dotify);
      expect(uiStyleFromString('dotify'), AppUiStyle.dotify);
      expect(uiStyleFromString('unknown'), AppUiStyle.dotify);
      expect(
        AppTheme.shellBackground(true, AppUiStyle.dotify),
        DotifyTheme.bgOled,
      );
      expect(DotifyTheme.bgOled, const Color(0xFF000000));

      final theme = AppTheme.buildDarkTheme(uiStyle: AppUiStyle.dotify);
      expect(theme.scaffoldBackgroundColor, const Color(0xFF000000));
      expect(theme.colorScheme.primary, Colors.white);
      expect(theme.colorScheme.secondary, DotifyTheme.purpleGlow);
    });
  });

  group('ObsOverlayServer', () {
    test('buildPayload clamps progress cleanly', () {
      final p = ObsOverlayServer.buildPayload(
        title: 'Группа крови',
        artist: 'Кино',
        album: 'Группа крови',
        artwork: 'https://example.com/a.jpg',
        isPlaying: true,
        positionMs: 90000,
        durationMs: 180000,
      );
      expect(p['title'], 'Группа крови');
      expect(p['progress'], closeTo(0.5, 1e-6));

      final empty = ObsOverlayServer.buildPayload(
        title: null,
        artist: null,
        album: null,
        artwork: null,
        isPlaying: false,
        positionMs: 5000,
        durationMs: 0,
      );
      expect(empty['progress'], 0.0);
    });

    test('serves /now-playing JSON and /obs HTML on loopback', () async {
      final server = ObsOverlayServer();
      await server.start(port: 0);
      // Use ephemeral free port bound check via a dedicated test server port
      await server.stop();

      final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final freePort = probe.port;
      await probe.close();

      await server.start(port: freePort);
      try {
        expect(server.isRunning, isTrue);
        final client = HttpClient();
        final req = await client.getUrl(Uri.parse(server.jsonUrl));
        final resp = await req.close();
        expect(resp.statusCode, 200);
        final body = await resp.transform(utf8.decoder).join();
        final decoded = jsonDecode(body) as Map<String, dynamic>;
        expect(decoded.containsKey('isPlaying'), isTrue);

        final reqObs = await client.getUrl(Uri.parse(server.obsUrl));
        final respObs = await reqObs.close();
        expect(respObs.statusCode, 200);
        final html = await respObs.transform(utf8.decoder).join();
        expect(html, contains('ChePuh Music'));
        client.close();
      } finally {
        await server.stop();
      }
    });
  });

  group('WindowsDesktopService.parseHotkey', () {
    test('parses modifiers and virtual keys accurately', () {
      final p = WindowsDesktopService.parseHotkey('Ctrl+Alt+P');
      expect(p, isNotNull);
      expect(p!.mods & 0x0002, isNonZero); // MOD_CONTROL
      expect(p.mods & 0x0001, isNonZero); // MOD_ALT
      expect(p.vk, 0x50); // 'P'

      final next = WindowsDesktopService.parseHotkey('Ctrl+Shift+Right');
      expect(next?.vk, 0x27); // VK_RIGHT

      final f9 = WindowsDesktopService.parseHotkey('Alt+F9');
      expect(f9?.vk, 0x70 + 8); // VK_F9

      expect(WindowsDesktopService.parseHotkey('Ctrl+Alt'), isNull);
    });
  });
}
