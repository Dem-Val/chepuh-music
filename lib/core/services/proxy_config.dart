enum ProxyType { none, http, socks5 }

class ProxyConfig {
  final ProxyType type;
  final String host;
  final int port;
  final String username;
  final String password;

  const ProxyConfig({
    this.type = ProxyType.none,
    this.host = '',
    this.port = 1080,
    this.username = '',
    this.password = '',
  });

  bool get isActive =>
      type != ProxyType.none &&
      host.trim().isNotEmpty &&
      port > 0 &&
      port <= 65535;

  bool get hasAuth => username.trim().isNotEmpty;

  String get displaySummary {
    if (!isActive) return '';
    final scheme = type == ProxyType.socks5 ? 'SOCKS5' : 'HTTP';
    return '$scheme · ${host.trim()}:$port';
  }

  /// Returns an `http://[user:pass@]host:port` URI string when [type] is
  /// [ProxyType.http] and config is active; otherwise returns null.
  String? toHttpProxyUriString() {
    if (!isActive || type != ProxyType.http) return null;
    final cleanHost = host.trim();
    final formattedHost =
        cleanHost.contains(':') && !cleanHost.startsWith('[')
            ? '[$cleanHost]'
            : cleanHost;
    if (hasAuth) {
      final user = Uri.encodeComponent(username);
      final pass = Uri.encodeComponent(password);
      return 'http://$user:$pass@$formattedHost:$port';
    }
    return 'http://$formattedHost:$port';
  }

  static bool isLoopbackHost(String rawHost) {
    final host = rawHost.trim().toLowerCase();
    if (host.isEmpty) return false;
    final unbracketed = host.startsWith('[') && host.endsWith(']')
        ? host.substring(1, host.length - 1)
        : host;
    return unbracketed == 'localhost' ||
        unbracketed == '127.0.0.1' ||
        unbracketed == '::1' ||
        unbracketed == '0:0:0:0:0:0:0:1' ||
        unbracketed.startsWith('127.');
  }

  /// Returns true for loopback, RFC1918 private LAN, link-local, Radmin VPN
  /// (`26.0.0.0/8`), and Tailscale/CGNAT (`100.64.0.0/10`) hosts so Direct
  /// LAN/VPN Shared Listening rooms always bypass external proxies.
  static bool isPrivateOrVpnHost(String rawHost) {
    if (isLoopbackHost(rawHost)) return true;
    final host = rawHost.trim().toLowerCase();
    final unbracketed = host.startsWith('[') && host.endsWith(']')
        ? host.substring(1, host.length - 1)
        : host;
    if (unbracketed.endsWith('.local')) return true;
    final parts = unbracketed.split('.');
    if (parts.length != 4) return false;
    final octets = <int>[];
    for (final p in parts) {
      final n = int.tryParse(p);
      if (n == null || n < 0 || n > 255) return false;
      octets.add(n);
    }
    final a = octets[0];
    final b = octets[1];
    if (a == 10) return true; // 10.0.0.0/8
    if (a == 172 && b >= 16 && b <= 31) return true; // 172.16.0.0/12
    if (a == 192 && b == 168) return true; // 192.168.0.0/16
    if (a == 169 && b == 254) return true; // link-local
    if (a == 26) return true; // Radmin VPN 26.0.0.0/8
    if (a == 100 && b >= 64 && b <= 127) return true; // Tailscale/CGNAT
    return false;
  }

  ProxyConfig copyWith({
    ProxyType? type,
    String? host,
    int? port,
    String? username,
    String? password,
  }) {
    return ProxyConfig(
      type: type ?? this.type,
      host: host ?? this.host,
      port: port ?? this.port,
      username: username ?? this.username,
      password: password ?? this.password,
    );
  }

  Map<String, dynamic> toJson({bool includePassword = false}) => {
        'type': type.name,
        'host': host.trim(),
        'port': port,
        'username': username,
        if (includePassword) 'password': password,
      };

  factory ProxyConfig.fromJson(Map<String, dynamic> json,
      {String passwordOverride = ''}) {
    final rawType = json['type']?.toString().toLowerCase() ?? 'none';
    final type = switch (rawType) {
      'http' || 'https' => ProxyType.http,
      'socks5' || 'socks' => ProxyType.socks5,
      _ => ProxyType.none,
    };
    final rawPort = json['port'];
    final parsedPort = rawPort is int
        ? rawPort
        : int.tryParse(rawPort?.toString() ?? '') ??
            (type == ProxyType.http ? 7890 : 1080);
    return ProxyConfig(
      type: type,
      host: json['host']?.toString() ?? '',
      port: parsedPort,
      username: json['username']?.toString() ?? '',
      password: passwordOverride.isNotEmpty
          ? passwordOverride
          : (json['password']?.toString() ?? ''),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ProxyConfig &&
          type == other.type &&
          host == other.host &&
          port == other.port &&
          username == other.username &&
          password == other.password;

  @override
  int get hashCode => Object.hash(type, host, port, username, password);
}

class ProxyProbeResult {
  final String serviceName;
  final String url;
  final bool ok;
  final int? statusCode;
  final int latencyMs;
  final String? error;

  const ProxyProbeResult({
    required this.serviceName,
    required this.url,
    required this.ok,
    this.statusCode,
    required this.latencyMs,
    this.error,
  });
}
