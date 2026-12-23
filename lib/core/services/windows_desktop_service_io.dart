import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:image/image.dart' as img;

import 'audio_player_service.dart';
import 'local_library_service.dart';
import 'settings_service.dart';

/// Bridges Dart playback/settings to the native Windows runner channel
/// `com.chepuh.desktop` for:
/// - `ITaskbarList3` Taskbar Thumbbar buttons (`Prev`, `Play/Pause`, `Next`)
/// - `DwmSetIconicThumbnail` cover-as-taskbar-thumbnail
/// - Global system-wide hotkeys (`RegisterHotKey` / `WM_HOTKEY`)
class WindowsDesktopService extends ChangeNotifier {
  static const MethodChannel _channel = MethodChannel('com.chepuh.desktop');

  SettingsService? _settings;
  AudioPlayerService? _player;
  LocalLibraryService? _localLibrary;
  bool _initialized = false;
  bool _lastPlaying = false;
  String? _lastCoverUrl;
  String _lastHotkeySig = '';
  bool _lastThumbbar = true;
  bool _lastThumbnail = true;

  bool get isSupported => !kIsWeb && Platform.isWindows;

  Future<void> init({
    required SettingsService settings,
    required AudioPlayerService player,
    required LocalLibraryService localLibrary,
  }) async {
    if (!isSupported || _initialized) return;
    _settings = settings;
    _player = player;
    _localLibrary = localLibrary;
    _initialized = true;

    _channel.setMethodCallHandler(_onNativeCall);
    settings.addListener(_onSettingsChanged);
    player.addListener(_onPlayerChanged);

    _lastHotkeySig = _hotkeySig(settings);
    _lastThumbbar = settings.taskbarThumbbarEnabled;
    _lastThumbnail = settings.taskbarThumbnailEnabled;

    await syncHotkeys();
    await _syncThumbbar(player.isPlaying);
    await _syncThumbnailEnabled(_lastThumbnail);
  }

  Future<dynamic> _onNativeCall(MethodCall call) async {
    final player = _player;
    final lib = _localLibrary;
    if (player == null) return null;
    switch (call.method) {
      case 'action':
        final name = call.arguments?.toString();
        switch (name) {
          case 'playPause':
            unawaited(player.togglePlayPause());
            break;
          case 'nextTrack':
            unawaited(player.nextTrack());
            break;
          case 'prevTrack':
            unawaited(player.previousTrack());
            break;
          case 'likeTrack':
            final cur = player.currentTrack;
            if (cur != null && lib != null) {
              unawaited(lib.toggleFavourite(cur));
            }
            break;
        }
        break;
    }
    return null;
  }

  String _hotkeySig(SettingsService s) =>
      '${s.globalHotkeysEnabled}|${s.globalHotkeys.entries.map((e) => '${e.key}=${e.value}').join(',')}';

  void _onSettingsChanged() {
    final s = _settings;
    if (s == null) return;
    final hkSig = _hotkeySig(s);
    if (hkSig != _lastHotkeySig) {
      _lastHotkeySig = hkSig;
      unawaited(syncHotkeys());
    }
    if (s.taskbarThumbbarEnabled != _lastThumbbar) {
      _lastThumbbar = s.taskbarThumbbarEnabled;
      unawaited(_syncThumbbar(_player?.isPlaying ?? false));
    }
    if (s.taskbarThumbnailEnabled != _lastThumbnail) {
      _lastThumbnail = s.taskbarThumbnailEnabled;
      unawaited(_syncThumbnailEnabled(_lastThumbnail));
      if (_lastThumbnail) {
        _lastCoverUrl = null;
        _onPlayerChanged();
      }
    }
  }

  void _onPlayerChanged() {
    final p = _player;
    if (p == null) return;
    if (p.isPlaying != _lastPlaying) {
      _lastPlaying = p.isPlaying;
      unawaited(_syncThumbbar(_lastPlaying));
    }
    if (_settings?.taskbarThumbnailEnabled ?? false) {
      final url = p.currentTrack?.displayImage;
      if (url != _lastCoverUrl) {
        _lastCoverUrl = url;
        unawaited(_updateCoverThumbnail(url));
      }
    }
  }

  Future<void> _syncThumbbar(bool isPlaying) async {
    try {
      await _channel.invokeMethod<void>('updateThumbbar', {
        'enabled': _settings?.taskbarThumbbarEnabled ?? true,
        'isPlaying': isPlaying,
      });
    } catch (_) {}
  }

  Future<void> _syncThumbnailEnabled(bool enabled) async {
    try {
      await _channel.invokeMethod<void>('setThumbnailEnabled', {
        'enabled': enabled,
      });
    } catch (_) {}
  }

  Future<void> _updateCoverThumbnail(String? url) async {
    if (url == null || url.isEmpty) {
      try {
        await _channel.invokeMethod<void>('clearCoverThumbnail');
      } catch (_) {}
      return;
    }
    try {
      Uint8List? rawBytes;
      if (url.startsWith('http://') || url.startsWith('https://')) {
        final resp =
            await http.get(Uri.parse(url)).timeout(const Duration(seconds: 6));
        if (resp.statusCode == 200) rawBytes = resp.bodyBytes;
      } else {
        final f = File(url.startsWith('file://') ? Uri.parse(url).toFilePath() : url);
        if (await f.exists()) rawBytes = await f.readAsBytes();
      }
      if (rawBytes == null || rawBytes.isEmpty) return;

      final decoded = img.decodeImage(rawBytes);
      if (decoded == null) return;
      final resized = img.copyResizeCropSquare(decoded, size: 200);
      final bgra = Uint8List(resized.width * resized.height * 4);
      var i = 0;
      for (var y = 0; y < resized.height; y++) {
        for (var x = 0; x < resized.width; x++) {
          final px = resized.getPixel(x, y);
          bgra[i++] = px.b.toInt();
          bgra[i++] = px.g.toInt();
          bgra[i++] = px.r.toInt();
          bgra[i++] = 255;
        }
      }
      await _channel.invokeMethod<void>('setCoverThumbnail', {
        'width': resized.width,
        'height': resized.height,
        'bgra': bgra,
      });
    } catch (_) {}
  }

  Future<void> syncHotkeys() async {
    final s = _settings;
    if (s == null || !isSupported) return;
    try {
      await _channel.invokeMethod<void>('setHotkeys', {
        'enabled': s.globalHotkeysEnabled,
        'bindings': s.globalHotkeys,
      });
    } catch (_) {}
  }

  /// Parses a combo string like `"Ctrl+Alt+P"` into `{mods, vk}` for Win32
  /// `RegisterHotKey`. Exposed for unit testing.
  @visibleForTesting
  static ({int mods, int vk})? parseHotkey(String combo) {
    final parts = combo
        .split('+')
        .map((p) => p.trim().toUpperCase())
        .where((p) => p.isNotEmpty)
        .toList();
    if (parts.isEmpty) return null;
    var mods = 0x4000; // MOD_NOREPEAT
    int? vk;
    for (final p in parts) {
      switch (p) {
        case 'CTRL':
        case 'CONTROL':
          mods |= 0x0002; // MOD_CONTROL
          break;
        case 'ALT':
          mods |= 0x0001; // MOD_ALT
          break;
        case 'SHIFT':
          mods |= 0x0004; // MOD_SHIFT
          break;
        case 'WIN':
        case 'META':
          mods |= 0x0008; // MOD_WIN
          break;
        case 'LEFT':
          vk = 0x25;
          break;
        case 'UP':
          vk = 0x26;
          break;
        case 'RIGHT':
          vk = 0x27;
          break;
        case 'DOWN':
          vk = 0x28;
          break;
        case 'SPACE':
          vk = 0x20;
          break;
        default:
          if (p.length == 1) {
            final c = p.codeUnitAt(0);
            if ((c >= 0x41 && c <= 0x5A) || (c >= 0x30 && c <= 0x39)) {
              vk = c;
            }
          } else if (p.startsWith('F')) {
            final n = int.tryParse(p.substring(1));
            if (n != null && n >= 1 && n <= 12) vk = 0x70 + (n - 1);
          }
      }
    }
    if (vk == null) return null;
    return (mods: mods, vk: vk);
  }

  @override
  void dispose() {
    _settings?.removeListener(_onSettingsChanged);
    _player?.removeListener(_onPlayerChanged);
    super.dispose();
  }
}
