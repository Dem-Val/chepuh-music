import '../models/addon_models.dart';
import 'settings_service.dart';
import 'soundcloud_service.dart';
import 'user_addon_handler.dart';

/// Built-in SoundCloud addon using SoundCloud public web API v2 with
/// automatic `client_id` discovery and 401/403 refresh.
class SoundCloudAddonHandler extends UserAddonHandler {
  static const String addonId = 'com.chepuh.soundcloud';

  final SettingsService _settings;
  final SoundCloudService _service;

  SoundCloudAddonHandler({
    required SettingsService settingsService,
    SoundCloudService? soundCloudService,
  })  : _settings = settingsService,
        _service = soundCloudService ??
            SoundCloudService(settingsService: settingsService);

  String? get _customClientId {
    final stored = _settings.getAddonSettings(addonId);
    final val = stored['customClientId']?.toString().trim() ?? '';
    return val.isEmpty ? null : val;
  }

  bool get _preferHls {
    final stored = _settings.getAddonSettings(addonId);
    return stored['preferHls'] == true ||
        stored['preferHls']?.toString() == 'true';
  }

  @override
  AddonManifest get manifest => AddonManifest(
        id: addonId,
        name: 'SoundCloud',
        version: '1.0.0',
        description:
            'Built-in SoundCloud search (tracks, artists, playlists) and audio playback.',
        resources: const [
          AddonResource.search,
          AddonResource.stream,
          AddonResource.catalog,
          AddonResource.settings,
        ],
        types: const ['track', 'artist', 'playlist'],
        contentType: AddonContentType.music,
        addonType: AddonType.user,
        installedAt: DateTime.now(),
        isBuiltIn: true,
        settings: const [
          AddonSettingField(
            key: 'preferHls',
            type: 'toggle',
            label: 'Prefer HLS stream',
            help:
                'Use HLS instead of progressive MP3 when both streams are available.',
            defaultValue: false,
          ),
          AddonSettingField(
            key: 'customClientId',
            type: 'text',
            label: 'Custom Client ID (optional)',
            help: 'Leave empty for automatic client_id discovery.',
            defaultValue: '',
            placeholder: 'Optional 32-char SoundCloud client_id',
          ),
        ],
      );

  @override
  Future<AddonSearchResult?> search(String query) async {
    try {
      return await _service.search(
        query,
        addonId: addonId,
        customClientId: _customClientId,
      );
    } catch (e) {
      print('[SoundCloudAddon] Search error: $e');
      return null;
    }
  }

  @override
  Future<AddonStreamResult?> getStreamResult(String trackId) async {
    try {
      return await _service.resolveStream(
        trackId,
        customClientId: _customClientId,
        preferHls: _preferHls,
      );
    } catch (e) {
      print('[SoundCloudAddon] Stream resolve error for $trackId: $e');
      return null;
    }
  }

  @override
  Future<AddonArtist?> getArtistDetail(String artistId) async {
    try {
      return await _service.getArtistDetail(
        artistId,
        addonId: addonId,
        customClientId: _customClientId,
      );
    } catch (e) {
      print('[SoundCloudAddon] Artist detail error for $artistId: $e');
      return null;
    }
  }

  @override
  Future<AddonPlaylist?> getPlaylistDetail(String playlistId) async {
    try {
      return await _service.getPlaylistDetail(
        playlistId,
        addonId: addonId,
        customClientId: _customClientId,
      );
    } catch (e) {
      print('[SoundCloudAddon] Playlist detail error for $playlistId: $e');
      return null;
    }
  }

  @override
  Future<String?> getTrackArtwork(String trackId) => _service.getTrackArtwork(
        trackId,
        customClientId: _customClientId,
      );
}
