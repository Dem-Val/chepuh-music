import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:socks5_proxy/socks_client.dart';

import 'proxy_config.dart';
import 'settings_service.dart';

class ProxyService extends ChangeNotifier {
  static const String _securePasswordKey = 'chepuh_proxy_password';
  static const List<({String name, String url})> _probeTargets = [
    (name: 'YouTube Music', url: 'https://music.youtube.com/'),
    (name: 'SoundCloud', url: 'https://soundcloud.com/'),
    (name: 'LRCLib', url: 'https://lrclib.net/api/search?q=test'),
    (name: 'Discord Gateway', url: 'https://discord.com/api/v10/gateway'),
  ];

  final SettingsService _settings;
  final FlutterSecureStorage _secureStorage = const FlutterSecureStorage();
  final List<VoidCallback> _refreshHooks = [];

  ProxyConfig _config = const ProxyConfig();
  InternetAddress? _resolvedSocksAddress;
  _LocalSocks5HttpBridge? _bridge;
  bool _overridesInstalled = false;

  ProxyService({required SettingsService settingsService})
      : _settings = settingsService;

  ProxyConfig get config => _config;
  bool get isSupported => true;

  /// Returns the HTTP proxy URL suitable for `mpv` `http-proxy` property.
  /// For SOCKS5 mode, this points to the local loopback HTTP-to-SOCKS5 bridge
  /// so libmpv/FFmpeg HTTPS & HLS streams work seamlessly through SOCKS5.
  String? get mpvHttpProxyUrl {
    if (!_config.isActive) return null;
    if (_config.type == ProxyType.http) {
      return _config.toHttpProxyUriString();
    }
    if (_config.type == ProxyType.socks5 && _bridge != null) {
      return 'http://127.0.0.1:${_bridge!.port}';
    }
    return null;
  }

  void addRefreshHook(VoidCallback cb) {
    if (!_refreshHooks.contains(cb)) {
      _refreshHooks.add(cb);
    }
  }

  void removeRefreshHook(VoidCallback cb) {
    _refreshHooks.remove(cb);
  }

  Future<void> init() async {
    final savedMap = _settings.proxyConfigMap;
    if (savedMap != null) {
      String password = '';
      try {
        password = (await _secureStorage.read(key: _securePasswordKey)) ?? '';
      } catch (_) {}
      _config = ProxyConfig.fromJson(savedMap, passwordOverride: password);
    }
    await _applyRuntimeConfig(_config);
    if (!_overridesInstalled) {
      HttpOverrides.global = _ChePuhProxyHttpOverrides(this);
      _overridesInstalled = true;
    }
    notifyListeners();
  }

  Future<void> updateConfig(ProxyConfig next) async {
    final cleaned = next.copyWith(host: next.host.trim());
    _config = cleaned;

    // Persist non-secret fields to Hive and password to secure storage (with
    // Hive fallback if platform keychain is unavailable).
    bool storedSecurely = false;
    try {
      if (cleaned.password.isEmpty) {
        await _secureStorage.delete(key: _securePasswordKey);
      } else {
        await _secureStorage.write(
          key: _securePasswordKey,
          value: cleaned.password,
        );
      }
      storedSecurely = true;
    } catch (_) {
      storedSecurely = false;
    }
    await _settings.setProxyConfigMap(
      cleaned.toJson(includePassword: !storedSecurely),
    );

    await _applyRuntimeConfig(cleaned);
    for (final hook in List<VoidCallback>.from(_refreshHooks)) {
      try {
        hook();
      } catch (e) {
        print('[ProxyService] Refresh hook error: $e');
      }
    }
    notifyListeners();
  }

  Future<void> _applyRuntimeConfig(ProxyConfig cfg) async {
    await _bridge?.stop();
    _bridge = null;
    _resolvedSocksAddress = null;

    if (!cfg.isActive || cfg.type != ProxyType.socks5) {
      return;
    }

    try {
      final addr = await _resolveProxyHost(cfg.host);
      _resolvedSocksAddress = addr;
      final settings = _buildSocksSettings(addr, cfg);
      final bridge = _LocalSocks5HttpBridge(settings);
      await bridge.start();
      _bridge = bridge;
      print(
        '[ProxyService] SOCKS5 bridge listening on 127.0.0.1:${bridge.port} -> ${cfg.host}:${cfg.port}',
      );
    } catch (e) {
      print('[ProxyService] Failed to start SOCKS5 bridge: $e');
    }
  }

  static Future<InternetAddress> _resolveProxyHost(String host) async {
    final clean = host.trim();
    final direct = InternetAddress.tryParse(clean);
    if (direct != null) return direct;
    final results = await InternetAddress.lookup(clean);
    if (results.isEmpty) {
      throw SocketException('Could not resolve proxy host: $clean');
    }
    return results.first;
  }

  static ProxySettings _buildSocksSettings(
    InternetAddress addr,
    ProxyConfig cfg,
  ) {
    return ProxySettings(
      addr,
      cfg.port,
      username: cfg.hasAuth ? cfg.username : null,
      password: cfg.hasAuth ? cfg.password : null,
    );
  }

  void configureHttpClient(
    HttpClient client, {
    required ProxyConfig cfg,
    InternetAddress? resolvedSocksAddress,
    SecurityContext? securityContext,
  }) {
    if (!cfg.isActive) {
      client.findProxy = (_) => 'DIRECT';
      return;
    }

    if (cfg.type == ProxyType.http) {
      final cleanHost = cfg.host.trim();
      final proxyHost =
          cleanHost.contains(':') && !cleanHost.startsWith('[')
              ? '[$cleanHost]'
              : cleanHost;
      client.findProxy = (uri) => ProxyConfig.isPrivateOrVpnHost(uri.host)
          ? 'DIRECT'
          : 'PROXY $proxyHost:${cfg.port}';
      if (cfg.hasAuth) {
        final creds = HttpClientBasicCredentials(cfg.username, cfg.password);
        client.addProxyCredentials(cleanHost, cfg.port, '', creds);
        client.authenticateProxy = (host, port, scheme, realm) async {
          client.addProxyCredentials(host, port, realm ?? '', creds);
          return true;
        };
      }
      return;
    }

    if (cfg.type == ProxyType.socks5) {
      final addr = resolvedSocksAddress;
      if (addr == null) {
        // Fallback: resolve lazily per-connection if host wasn't resolved yet.
        _assignSocksConnectionFactory(
          client,
          cfg: cfg,
          preResolved: null,
          context: securityContext,
        );
      } else {
        _assignSocksConnectionFactory(
          client,
          cfg: cfg,
          preResolved: addr,
          context: securityContext,
        );
      }
    }
  }

  void _assignSocksConnectionFactory(
    HttpClient client, {
    required ProxyConfig cfg,
    required InternetAddress? preResolved,
    SecurityContext? context,
  }) {
    client.findProxy = (_) => 'DIRECT';
    client.connectionFactory = (uri, proxyHost, proxyPort) async {
      final isTls = uri.scheme == 'https' || uri.scheme == 'wss';
      final targetPort = uri.hasPort ? uri.port : (isTls ? 443 : 80);

      // Never route local loopback or private LAN/VPN (Radmin/Tailscale)
      // hosts through an external SOCKS5 proxy.
      if (ProxyConfig.isPrivateOrVpnHost(uri.host)) {
        if (isTls) {
          return SecureSocket.startConnect(
            uri.host,
            targetPort,
            context: context,
          );
        }
        return Socket.startConnect(uri.host, targetPort);
      }

      final proxyAddr = preResolved ?? await _resolveProxyHost(cfg.host);
      final socksFuture = SocksTCPClient.connect(
        [_buildSocksSettings(proxyAddr, cfg)],
        InternetAddress(uri.host, type: InternetAddressType.unix),
        targetPort,
      );

      if (isTls) {
        final secureFuture = socksFuture.then(
          (sock) => sock.secure(uri.host, context: context),
        );
        return ConnectionTask.fromSocket(
          secureFuture,
          () => _closeQuietly(secureFuture),
        );
      }

      return ConnectionTask.fromSocket(
        socksFuture,
        () => _closeQuietly(socksFuture),
      );
    };
  }

  static void _closeQuietly(Future<Socket> socketFuture) {
    socketFuture
        .then((sock) => sock.close().ignore(), onError: (_) {})
        .ignore();
  }

  Future<List<ProxyProbeResult>> testConnectivity({
    ProxyConfig? overrideConfig,
  }) async {
    final targetCfg = overrideConfig ?? _config;
    InternetAddress? socksAddr;
    String? resolveError;

    if (targetCfg.isActive && targetCfg.type == ProxyType.socks5) {
      try {
        socksAddr = await _resolveProxyHost(targetCfg.host);
      } catch (e) {
        resolveError = e.toString();
      }
    }

    if (resolveError != null) {
      return [
        for (final t in _probeTargets)
          ProxyProbeResult(
            serviceName: t.name,
            url: t.url,
            ok: false,
            latencyMs: 0,
            error: resolveError,
          ),
      ];
    }

    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 8)
      ..idleTimeout = const Duration(seconds: 2);
    configureHttpClient(
      client,
      cfg: targetCfg,
      resolvedSocksAddress: socksAddr,
    );

    try {
      final results = await Future.wait(
        _probeTargets.map((target) => _probeOne(client, target)),
      );
      return results;
    } finally {
      client.close(force: true);
    }
  }

  Future<ProxyProbeResult> _probeOne(
    HttpClient client,
    ({String name, String url}) target,
  ) async {
    final sw = Stopwatch()..start();
    try {
      final uri = Uri.parse(target.url);
      final req = await client.getUrl(uri).timeout(const Duration(seconds: 8));
      req.headers.set(
        HttpHeaders.userAgentHeader,
        'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36',
      );
      final resp = await req.close().timeout(const Duration(seconds: 8));
      await resp.drain<void>().timeout(const Duration(seconds: 4));
      sw.stop();
      final ok = resp.statusCode >= 200 && resp.statusCode < 500;
      return ProxyProbeResult(
        serviceName: target.name,
        url: target.url,
        ok: ok,
        statusCode: resp.statusCode,
        latencyMs: sw.elapsedMilliseconds,
        error: ok ? null : 'HTTP ${resp.statusCode}',
      );
    } on TimeoutException {
      sw.stop();
      return ProxyProbeResult(
        serviceName: target.name,
        url: target.url,
        ok: false,
        latencyMs: sw.elapsedMilliseconds,
        error: 'Timeout',
      );
    } catch (e) {
      sw.stop();
      return ProxyProbeResult(
        serviceName: target.name,
        url: target.url,
        ok: false,
        latencyMs: sw.elapsedMilliseconds,
        error: _shortError(e),
      );
    }
  }

  static String _shortError(Object error) {
    final text = error.toString().replaceAll('\n', ' ').trim();
    return text.length > 90 ? '${text.substring(0, 90)}...' : text;
  }

  @override
  void dispose() {
    unawaited(_bridge?.stop());
    _bridge = null;
    super.dispose();
  }
}

class _ChePuhProxyHttpOverrides extends HttpOverrides {
  final ProxyService _service;

  _ChePuhProxyHttpOverrides(this._service);

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final client = super.createHttpClient(context);
    _service.configureHttpClient(
      client,
      cfg: _service.config,
      resolvedSocksAddress: _service._resolvedSocksAddress,
      securityContext: context,
    );
    return client;
  }
}

/// Minimal loopback HTTP proxy that tunnels both HTTPS (`CONNECT`) and plain
/// HTTP requests over an upstream SOCKS5 server. Used for `mpv`'s `http-proxy`
/// property because libmpv/FFmpeg do not speak SOCKS5 natively.
class _LocalSocks5HttpBridge {
  final ProxySettings _upstream;
  ServerSocket? _server;

  _LocalSocks5HttpBridge(this._upstream);

  int get port => _server?.port ?? 0;

  Future<void> start() async {
    _server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    _server!.listen(
      _handleClient,
      onError: (_) {},
      cancelOnError: false,
    );
  }

  Future<void> stop() async {
    final server = _server;
    _server = null;
    try {
      await server?.close();
    } catch (_) {}
  }

  void _handleClient(Socket client) {
    unawaited(_processClient(client));
  }

  Future<void> _processClient(Socket client) async {
    Socket? remote;
    try {
      final headerBytes = <int>[];
      int headerEnd = -1;
      final broadcast = client.asBroadcastStream();
      final sub = broadcast.listen(null);
      final completer = Completer<void>();

      sub.onData((chunk) {
        if (headerEnd != -1) return;
        headerBytes.addAll(chunk);
        final idx = _findHeaderEnd(headerBytes);
        if (idx != -1) {
          headerEnd = idx;
          if (!completer.isCompleted) completer.complete();
        } else if (headerBytes.length > 65536) {
          if (!completer.isCompleted) {
            completer.completeError(const FormatException('Header too large'));
          }
        }
      });
      sub.onError((Object e) {
        if (!completer.isCompleted) completer.completeError(e);
      });
      sub.onDone(() {
        if (!completer.isCompleted) {
          completer.completeError(const SocketException('Client closed'));
        }
      });

      await completer.future.timeout(const Duration(seconds: 15));

      final rawHead = latin1.decode(headerBytes.sublist(0, headerEnd));
      final leftover = headerBytes.sublist(headerEnd + 4);
      final lines = rawHead.split('\r\n');
      if (lines.isEmpty) {
        await sub.cancel();
        client.destroy();
        return;
      }

      final requestParts = lines.first.split(' ');
      if (requestParts.length < 3) {
        await sub.cancel();
        client.write('HTTP/1.1 400 Bad Request\r\n\r\n');
        await client.close();
        return;
      }

      final method = requestParts[0].toUpperCase();
      final target = requestParts[1];
      final version = requestParts[2];

      if (method == 'CONNECT') {
        final hp = _parseHostPort(target, 443);
        remote = await SocksTCPClient.connect(
          [_upstream],
          InternetAddress(hp.host, type: InternetAddressType.unix),
          hp.port,
        ).timeout(const Duration(seconds: 15));

        client.write('HTTP/1.1 200 Connection Established\r\n\r\n');
        await client.flush();

        if (leftover.isNotEmpty) {
          remote.add(leftover);
        }

        final remoteSock = remote;
        final done = Completer<void>();
        sub.onData((chunk) {
          try {
            remoteSock.add(chunk);
          } catch (_) {}
        });
        sub.onDone(() {
          remoteSock.destroy();
          if (!done.isCompleted) done.complete();
        });
        sub.onError((_) {
          remoteSock.destroy();
          if (!done.isCompleted) done.complete();
        });

        remoteSock.listen(
          (data) {
            try {
              client.add(data);
            } catch (_) {}
          },
          onDone: () {
            client.destroy();
            if (!done.isCompleted) done.complete();
          },
          onError: (_) {
            client.destroy();
            if (!done.isCompleted) done.complete();
          },
          cancelOnError: true,
        );

        await done.future;
        await sub.cancel();
      } else {
        // Plain HTTP proxy request (e.g. GET http://host/path HTTP/1.1)
        final uri = Uri.tryParse(target);
        if (uri == null || uri.host.isEmpty) {
          await sub.cancel();
          client.write('HTTP/1.1 400 Bad Request\r\n\r\n');
          await client.close();
          return;
        }
        final targetPort = uri.hasPort ? uri.port : 80;
        remote = await SocksTCPClient.connect(
          [_upstream],
          InternetAddress(uri.host, type: InternetAddressType.unix),
          targetPort,
        ).timeout(const Duration(seconds: 15));

        final path = uri.hasQuery ? '${uri.path}?${uri.query}' : uri.path;
        final out = StringBuffer()
          ..write('$method ${path.isEmpty ? '/' : path} $version\r\n');
        for (var i = 1; i < lines.length; i++) {
          final line = lines[i];
          if (line.toLowerCase().startsWith('proxy-connection:')) continue;
          if (line.toLowerCase().startsWith('proxy-authorization:')) continue;
          out.write('$line\r\n');
        }
        out.write('\r\n');
        remote.add(latin1.encode(out.toString()));
        if (leftover.isNotEmpty) remote.add(leftover);

        final remoteSock = remote;
        final done = Completer<void>();
        sub.onData((chunk) {
          try {
            remoteSock.add(chunk);
          } catch (_) {}
        });
        sub.onDone(() {
          remoteSock.destroy();
          if (!done.isCompleted) done.complete();
        });
        sub.onError((_) {
          remoteSock.destroy();
          if (!done.isCompleted) done.complete();
        });

        remoteSock.listen(
          (data) {
            try {
              client.add(data);
            } catch (_) {}
          },
          onDone: () {
            client.destroy();
            if (!done.isCompleted) done.complete();
          },
          onError: (_) {
            client.destroy();
            if (!done.isCompleted) done.complete();
          },
          cancelOnError: true,
        );

        await done.future;
        await sub.cancel();
      }
    } catch (_) {
      try {
        client.write('HTTP/1.1 502 Bad Gateway\r\n\r\n');
      } catch (_) {}
      try {
        remote?.destroy();
      } catch (_) {}
      try {
        client.destroy();
      } catch (_) {}
    }
  }

  static int _findHeaderEnd(List<int> bytes) {
    for (var i = 0; i <= bytes.length - 4; i++) {
      if (bytes[i] == 13 &&
          bytes[i + 1] == 10 &&
          bytes[i + 2] == 13 &&
          bytes[i + 3] == 10) {
        return i;
      }
    }
    return -1;
  }

  static ({String host, int port}) _parseHostPort(
    String target,
    int defaultPort,
  ) {
    if (target.startsWith('[')) {
      final end = target.indexOf(']');
      if (end != -1) {
        final host = target.substring(1, end);
        final rest = target.substring(end + 1);
        final port = rest.startsWith(':')
            ? int.tryParse(rest.substring(1)) ?? defaultPort
            : defaultPort;
        return (host: host, port: port);
      }
    }
    final colon = target.lastIndexOf(':');
    if (colon != -1) {
      final host = target.substring(0, colon);
      final port = int.tryParse(target.substring(colon + 1)) ?? defaultPort;
      return (host: host, port: port);
    }
    return (host: target, port: defaultPort);
  }
}
