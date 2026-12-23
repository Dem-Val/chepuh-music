import 'package:flutter/foundation.dart';

import 'audio_player_service.dart';
import 'settings_service.dart';

class ObsOverlayServer extends ChangeNotifier {
  bool get isRunning => false;
  int get port => 24890;
  String get obsUrl => 'http://127.0.0.1:$port/obs';

  Future<void> init({
    required SettingsService settings,
    required AudioPlayerService player,
  }) async {}

  Future<void> start({int port = 24890}) async {}
  Future<void> stop() async {}
}
