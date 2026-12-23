import 'package:flutter/foundation.dart';
import '../../features/import/playlist_import_dialog.dart'; // For ImportItem class
import '../models/models.dart';
import '../recommendations/track_matching.dart';
import 'addon_service.dart';
import 'local_library_service.dart';
import 'taste_profile_service.dart';

const String kFavouritesTargetId = '__favourites__';

class ImportService extends ChangeNotifier {
  bool _isImporting = false;
  bool _isBackgrounded = false;
  bool _shouldStop = false;

  int _totalTracks = 0;
  int _importedCount = 0;
  int _skippedCount = 0;
  String _statusMessage = '';

  bool get isImporting => _isImporting;
  bool get isBackgrounded => _isBackgrounded;
  int get totalTracks => _totalTracks;
  int get importedCount => _importedCount;
  int get skippedCount => _skippedCount;
  String get statusMessage => _statusMessage;

  double get progress =>
      _totalTracks == 0 ? 0 : (_importedCount + _skippedCount) / _totalTracks;

  void setBackground(bool value) {
    _isBackgrounded = value;
    notifyListeners();
  }

  void stopImport() {
    _shouldStop = true;
    _statusMessage = 'Stopping import...';
    notifyListeners();
  }

  void _reset() {
    _isImporting = false;
    _isBackgrounded = false;
    _shouldStop = false;
    _totalTracks = 0;
    _importedCount = 0;
    _skippedCount = 0;
    _statusMessage = '';
    notifyListeners();
  }

  static int _stableHash(String input) {
    var hash = 0x811c9dc5;
    for (final codeUnit in input.codeUnits) {
      hash ^= codeUnit;
      hash = (hash * 0x01000193) & 0x7fffffff;
    }
    return hash;
  }

  /// Builds a deterministic playable/importable [Track] synchronously without
  /// blocking on remote search. Tracks saved with `addonId: 'imported'` are
  /// resolved and played on demand by `AppAudioHandler`.
  @visibleForTesting
  static Track mapImportItem(ImportItem item) {
    final isYt = item.addonId == 'com.beatboss.ytmusic';
    final isSc = item.addonId == 'com.chepuh.soundcloud';
    if (isYt || isSc) {
      return Track(
        id: isYt ? item.id : '${item.addonId}_${item.id}',
        title: item.title,
        artist: item.subtitle,
        albumTitle: item.album,
        albumCover: item.artworkUrl,
        duration: item.durationSeconds,
        isrc: item.isrc,
        addonId: item.addonId,
        addonTrackId: item.id,
      );
    }

    final key = matchKey(item.subtitle, item.title);
    final rawKey = key == '|' ? item.id : key;
    return Track(
      id: 'imp_${_stableHash(rawKey)}',
      title: item.title,
      artist: item.subtitle,
      albumTitle: item.album,
      albumCover: item.artworkUrl,
      duration: item.durationSeconds,
      isrc: item.isrc,
      addonId: item.addonId ?? 'imported',
    );
  }

  Future<void> startImport({
    required AddonService addonService,
    LocalLibraryService? localLibraryService,
    TasteProfileService? tasteProfileService,
    bool seedToMyWave = true,
    required String libraryId,
    required List<ImportItem> tracks,
  }) async {
    if (_isImporting) return;

    _reset();
    _isImporting = true;
    _totalTracks = tracks.length;
    _statusMessage = 'Importing ${tracks.length} tracks...';
    notifyListeners();

    final isFavTarget = libraryId == kFavouritesTargetId;
    final mapped = <Track>[];
    final genresById = <String, String>{};
    Object? importError;

    try {
      for (final item in tracks) {
        if (_shouldStop) break;
        final resolvedTrack = mapImportItem(item);
        mapped.add(resolvedTrack);
        if (item.genre != null && item.genre!.trim().isNotEmpty) {
          genresById[resolvedTrack.id] = item.genre!;
        }
      }

      if (!_shouldStop && mapped.isNotEmpty) {
        if (isFavTarget && localLibraryService != null) {
          final added = await localLibraryService.addFavouritesBatch(
            mapped,
            addonService: addonService,
          );
          _importedCount = added;
          _skippedCount = mapped.length - added;
        } else if (libraryId.startsWith('local_') &&
            localLibraryService != null) {
          final added = await localLibraryService.addTracksToLibraryBatch(
            libraryId,
            mapped,
          );
          _importedCount = added;
          _skippedCount = mapped.length - added;
        } else if (!isFavTarget && !libraryId.startsWith('local_')) {
          final ok = await addonService.addTracksToLibrary(libraryId, mapped);
          if (ok) {
            _importedCount = mapped.length;
          } else {
            importError = 'Cloud library import failed';
          }
        }
      }

      // Automatically seed "Моя волна" taste profile so imported "Любимое"
      // immediately drives recommendations with zero cold start!
      if (!_shouldStop &&
          importError == null &&
          seedToMyWave &&
          tasteProfileService != null &&
          mapped.isNotEmpty) {
        await tasteProfileService.seedFromImport(
          mapped,
          isFavourites: isFavTarget,
          trackGenres: genresById,
        );
      }
    } catch (e) {
      importError = e;
      print('[ImportService] Import error: $e');
    } finally {
      _statusMessage = _shouldStop
          ? 'Import Stopped'
          : (importError != null ? 'Import Error: $importError' : 'Done!');
      _isImporting = false;
      notifyListeners();
    }

    if (!_shouldStop && importError == null) {
      await Future.delayed(const Duration(seconds: 3));
      _isBackgrounded = false;
      notifyListeners();
    }
  }
}
