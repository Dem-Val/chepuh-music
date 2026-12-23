import 'package:flutter/foundation.dart';

import 'audio_player_service.dart';
import 'local_library_service.dart';
import 'settings_service.dart';

class WindowsDesktopService extends ChangeNotifier {
  bool get isSupported => false;

  Future<void> init({
    required SettingsService settings,
    required AudioPlayerService player,
    required LocalLibraryService localLibrary,
  }) async {}

  Future<void> syncHotkeys() async {}
}
