import 'package:flutter/foundation.dart';

import 'proxy_config.dart';
import 'settings_service.dart';

class ProxyService extends ChangeNotifier {
  ProxyService({required SettingsService settingsService});

  ProxyConfig get config => const ProxyConfig();
  bool get isSupported => false;
  String? get mpvHttpProxyUrl => null;

  Future<void> init() async {}

  Future<void> updateConfig(ProxyConfig config) async {}

  Future<List<ProxyProbeResult>> testConnectivity({
    ProxyConfig? overrideConfig,
  }) async =>
      const [];

  void addRefreshHook(VoidCallback cb) {}

  void removeRefreshHook(VoidCallback cb) {}
}
