import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'audio_player_service.dart';
import 'settings_service.dart';

/// Built-in loopback HTTP + WebSocket "Now Playing" server strictly bound to
/// `127.0.0.1:<port>` for OBS Browser Source widgets and local integrations.
class ObsOverlayServer extends ChangeNotifier {
  SettingsService? _settings;
  AudioPlayerService? _player;
  HttpServer? _server;
  final Set<WebSocket> _clients = {};
  Timer? _tick;
  int _port = 24890;
  bool _lastEnabled = false;

  bool get isRunning => _server != null;
  int get port => _port;
  String get obsUrl => 'http://127.0.0.1:$_port/obs';
  String get jsonUrl => 'http://127.0.0.1:$_port/now-playing';

  static Map<String, dynamic> buildPayload({
    required String? title,
    required String? artist,
    required String? album,
    required String? artwork,
    required bool isPlaying,
    required int positionMs,
    required int durationMs,
  }) {
    final progress =
        durationMs > 0 ? (positionMs / durationMs).clamp(0.0, 1.0) : 0.0;
    return {
      'title': title ?? '',
      'artist': artist ?? '',
      'album': album ?? '',
      'artwork': artwork ?? '',
      'isPlaying': isPlaying,
      'positionMs': positionMs,
      'durationMs': durationMs,
      'progress': progress,
    };
  }

  Map<String, dynamic> currentPayload() {
    final p = _player;
    final t = p?.currentTrack;
    return buildPayload(
      title: t?.title,
      artist: t?.artist,
      album: t?.albumTitle,
      artwork: t?.displayImage,
      isPlaying: p?.isPlaying ?? false,
      positionMs: p?.position.inMilliseconds ?? 0,
      durationMs: p?.duration.inMilliseconds ?? 0,
    );
  }

  Future<void> init({
    required SettingsService settings,
    required AudioPlayerService player,
  }) async {
    _settings = settings;
    _player = player;
    _port = settings.obsServerPort;
    _lastEnabled = settings.obsServerEnabled;
    settings.addListener(_onSettingsChanged);
    player.addListener(_broadcast);
    if (_lastEnabled) {
      await start(port: _port);
    }
  }

  void _onSettingsChanged() {
    final s = _settings;
    if (s == null) return;
    final wantEnabled = s.obsServerEnabled;
    final wantPort = s.obsServerPort;
    if (wantEnabled != _lastEnabled || (wantEnabled && wantPort != _port)) {
      _lastEnabled = wantEnabled;
      if (wantEnabled) {
        unawaited(start(port: wantPort));
      } else {
        unawaited(stop());
      }
    }
  }

  Future<void> start({int port = 24890}) async {
    await stop();
    try {
      _port = port;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
      _server = server;
      server.listen(_handleRequest, onError: (_) {});
      _tick = Timer.periodic(
        const Duration(milliseconds: 500),
        (_) => _broadcast(),
      );
      print('[ObsOverlay] Listening at $obsUrl');
      notifyListeners();
    } catch (e) {
      print('[ObsOverlay] Failed to start on port $port: $e');
      _server = null;
      notifyListeners();
    }
  }

  Future<void> stop() async {
    _tick?.cancel();
    _tick = null;
    for (final ws in List<WebSocket>.from(_clients)) {
      try {
        await ws.close();
      } catch (_) {}
    }
    _clients.clear();
    final srv = _server;
    _server = null;
    if (srv != null) {
      try {
        await srv.close(force: true);
      } catch (_) {}
    }
    notifyListeners();
  }

  void _broadcast() {
    if (_clients.isEmpty) return;
    final data = jsonEncode(currentPayload());
    for (final ws in List<WebSocket>.from(_clients)) {
      try {
        ws.add(data);
      } catch (_) {
        _clients.remove(ws);
      }
    }
  }

  Future<void> _handleRequest(HttpRequest req) async {
    req.response.headers.set('Access-Control-Allow-Origin', '*');
    final path = req.uri.path;
    if (path == '/ws') {
      try {
        final ws = await WebSocketTransformer.upgrade(req);
        _clients.add(ws);
        ws.add(jsonEncode(currentPayload()));
        ws.listen(
          (_) {},
          onDone: () => _clients.remove(ws),
          onError: (_) => _clients.remove(ws),
        );
      } catch (_) {
        req.response.statusCode = HttpStatus.badRequest;
        await req.response.close();
      }
      return;
    }

    if (path == '/now-playing') {
      req.response.headers.contentType = ContentType.json;
      req.response.write(jsonEncode(currentPayload()));
      await req.response.close();
      return;
    }

    req.response.headers.contentType = ContentType.html;
    req.response.write(_obsHtml(_port));
    await req.response.close();
  }

  static String _obsHtml(int port) => '''<!doctype html>
<html lang="ru">
<head>
<meta charset="utf-8" />
<title>ChePuh Music — OBS Overlay</title>
<style>
  * { box-sizing: border-box; margin: 0; padding: 0; }
  html, body { background: transparent; overflow: hidden; font-family: "Inter", "Segoe UI", sans-serif; }
  .card {
    display: inline-flex; align-items: center; gap: 14px;
    padding: 10px 16px 10px 10px;
    border-radius: 18px;
    background: rgba(10, 10, 16, 0.86);
    border: 1px solid rgba(192, 132, 252, 0.28);
    box-shadow: 0 12px 36px rgba(0,0,0,0.55), 0 0 24px rgba(168,85,247,0.18);
    color: #fff; min-width: 280px; max-width: 420px;
    transition: opacity .35s ease, transform .35s cubic-bezier(.22,1,.36,1);
  }
  .card.hidden { opacity: 0; transform: translateY(14px); }
  .cover { width: 54px; height: 54px; border-radius: 12px; object-fit: cover; background: #181822; flex-shrink: 0; }
  .meta { flex: 1; min-width: 0; }
  .title { font-size: 15px; font-weight: 800; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
  .artist { font-size: 12.5px; color: rgba(255,255,255,0.68); margin-top: 2px; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
  .bar { height: 3px; border-radius: 99px; background: rgba(255,255,255,0.14); margin-top: 8px; overflow: hidden; }
  .fill { height: 100%; width: 0%; background: linear-gradient(90deg, #a855f7, #ffffff); transition: width .3s linear; }
</style>
</head>
<body>
<div id="card" class="card hidden">
  <img id="cover" class="cover" alt="" />
  <div class="meta">
    <div id="title" class="title"></div>
    <div id="artist" class="artist"></div>
    <div class="bar"><div id="fill" class="fill"></div></div>
  </div>
</div>
<script>
const card = document.getElementById('card');
const cover = document.getElementById('cover');
const titleEl = document.getElementById('title');
const artistEl = document.getElementById('artist');
const fill = document.getElementById('fill');
function render(d) {
  if (!d || !d.title || !d.isPlaying) { card.classList.add('hidden'); return; }
  titleEl.textContent = d.title;
  artistEl.textContent = d.artist || '';
  if (d.artwork && cover.src !== d.artwork) cover.src = d.artwork;
  fill.style.width = ((d.progress || 0) * 100).toFixed(1) + '%';
  card.classList.remove('hidden');
}
function connect() {
  const ws = new WebSocket('ws://127.0.0.1:$port/ws');
  ws.onmessage = e => { try { render(JSON.parse(e.data)); } catch {} };
  ws.onclose = () => setTimeout(connect, 2000);
}
connect();
</script>
</body>
</html>''';

  @override
  void dispose() {
    _settings?.removeListener(_onSettingsChanged);
    _player?.removeListener(_broadcast);
    unawaited(stop());
    super.dispose();
  }
}
