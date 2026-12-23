import 'dart:convert';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/models/models.dart';
import '../../core/services/addon_service.dart';
import '../../core/services/import_service.dart';
import '../../core/services/local_library_service.dart';
import '../../core/services/settings_service.dart';
import '../../core/services/spotify_service.dart';
import '../../core/services/taste_profile_service.dart';
import '../../core/services/yandex_music_import_service.dart';
import '../../core/services/youtube_service.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/vibe_theme.dart';
import '../../core/utils/csv_playlist_codec.dart';
import '../../core/utils/m3u_playlist_codec.dart';
import '../../core/utils/platform_helper.dart';
import 'yandex_auth_dialog.dart';

class ImportItem {
  final String id;
  final String title;
  final String subtitle;
  final String? album;
  final String? artworkUrl;
  final int? durationSeconds;
  final String? isrc;
  final String? addonId;
  final String? genre;

  ImportItem({
    required this.id,
    required this.title,
    required this.subtitle,
    this.album,
    this.artworkUrl,
    this.durationSeconds,
    this.isrc,
    this.addonId,
    this.genre,
  });
}

/// Upgraded serverless Playlist Import Dialog:
/// - Yandex Music ("Мне нравится" / personal playlists via OAuth or public URL)
/// - Spotify public playlists/albums (parsed locally from embed HTML)
/// - YouTube playlists
/// - CSV / M3U / M3U8 local playlist files
/// - Target "Мне нравится" + automatic taste seeding into "Моя волна"
class PlaylistImportDialog extends StatefulWidget {
  const PlaylistImportDialog({super.key});

  static Future<void> show(BuildContext context) {
    return showDialog(
      context: context,
      builder: (_) => const PlaylistImportDialog(),
    );
  }

  @override
  State<PlaylistImportDialog> createState() => _PlaylistImportDialogState();
}

class _PlaylistImportDialogState extends State<PlaylistImportDialog> {
  final TextEditingController _urlController = TextEditingController();

  // 0: Source, 1: Select Tracks, 2: Select Target, 3: Importing, 4: Yandex Account Picker
  int _step = 0;
  List<ImportItem> _playlistItems = [];
  Map<String, bool> _selectedItems = {};
  List<YandexPlaylistSummary> _yandexPlaylists = [];
  bool _seedToMyWave = true;
  bool _isLoading = false;
  String? _error;

  List<ImportItem> _fromYandexTracks(List<YandexImportedTrack> list) {
    return list
        .asMap()
        .entries
        .map((e) => ImportItem(
              id: 'ym_${e.key}_${e.value.id}',
              title: e.value.title,
              subtitle: e.value.artist,
              album: e.value.album,
              artworkUrl: e.value.artworkUrl,
              durationSeconds: e.value.durationSeconds,
              genre: e.value.genre,
            ))
        .toList();
  }

  Future<void> _fetchPlaylist() async {
    final url = _urlController.text.trim();
    if (url.isEmpty) return;

    final ytService = context.read<YouTubeService>();
    final spotifyService = context.read<SpotifyService>();
    final yandexService = context.read<YandexMusicImportService>();

    setState(() {
      _isLoading = true;
      _error = null;
    });

    List<ImportItem> items = [];
    try {
      if (YandexMusicImportService.isYandexPlaylistUrl(url)) {
        final ymItems = await yandexService.fetchPublicPlaylist(url);
        items = _fromYandexTracks(ymItems);
      } else if (ytService.isValidPlaylistUrl(url)) {
        final ytItems = await ytService.getPlaylistTracks(url);
        items = ytItems
            .map((e) => ImportItem(
                  id: e.videoId,
                  title: e.title,
                  subtitle: e.channel,
                  artworkUrl: 'https://i.ytimg.com/vi/${e.videoId}/hqdefault.jpg',
                  addonId: 'com.beatboss.ytmusic',
                ))
            .toList();
      } else if (spotifyService.isValidPlaylistUrl(url)) {
        final spItems = await spotifyService.getPlaylistTracks(url);
        items = spItems
            .asMap()
            .entries
            .map((e) => ImportItem(
                  id: 'sp_${e.key}_${e.value.title}',
                  title: e.value.title,
                  subtitle: e.value.artist,
                  album: e.value.album,
                  artworkUrl: e.value.artworkUrl,
                  durationSeconds: e.value.durationSeconds,
                  isrc: e.value.isrc,
                ))
            .toList();
      } else {
        throw Exception(
          'Поддерживаются ссылки YouTube, Spotify и Яндекс Музыки, а также файлы CSV / M3U / M3U8.',
        );
      }

      if (items.isEmpty) {
        throw Exception(
          'Треки не найдены (плейлист пустой, приватный или недоступен без прокси).',
        );
      }

      if (!mounted) return;
      setState(() {
        _playlistItems = items;
        _selectedItems = {for (final item in items) item.id: true};
        _isLoading = false;
        _step = 1;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceAll('Exception:', '').trim();
        _isLoading = false;
      });
    }
  }

  Future<void> _openYandexAccountImport() async {
    final ym = context.read<YandexMusicImportService>();
    String? token = ym.token;

    if (token == null || token.isEmpty) {
      token = await YandexAuthDialog.show(context);
      if (token == null || token.isEmpty || !mounted) return;
      await ym.saveToken(token);
    }

    setState(() {
      _isLoading = true;
      _error = null;
    });

    try {
      final playlists = await ym.fetchUserPlaylists(token);
      if (!mounted) return;
      setState(() {
        _yandexPlaylists = playlists;
        _isLoading = false;
        _step = 4;
      });
    } catch (e) {
      await ym.clearToken();
      if (!mounted) return;
      setState(() {
        _error = 'Ошибка входа в Яндекс Музыку: ${e.toString().replaceAll('Exception:', '').trim()}';
        _isLoading = false;
        _step = 0;
      });
    }
  }

  Future<void> _loadYandexLiked() async {
    final ym = context.read<YandexMusicImportService>();
    final token = ym.token;
    if (token == null || token.isEmpty) return;

    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final liked = await ym.fetchLikedTracks(token);
      final items = _fromYandexTracks(liked);
      if (items.isEmpty) {
        throw Exception('В «Мне нравится» на Яндекс Музыке нет треков.');
      }
      if (!mounted) return;
      setState(() {
        _playlistItems = items;
        _selectedItems = {for (final item in items) item.id: true};
        _isLoading = false;
        _step = 1;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceAll('Exception:', '').trim();
        _isLoading = false;
      });
    }
  }

  Future<void> _loadYandexPlaylist(YandexPlaylistSummary pl) async {
    final ym = context.read<YandexMusicImportService>();
    final token = ym.token;
    if (token == null || token.isEmpty) return;

    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final tracks =
          await ym.fetchUserPlaylistTracks(token, pl.ownerUid, pl.kind);
      final items = _fromYandexTracks(tracks);
      if (items.isEmpty) {
        throw Exception('В плейлисте «${pl.title}» нет треков.');
      }
      if (!mounted) return;
      setState(() {
        _playlistItems = items;
        _selectedItems = {for (final item in items) item.id: true};
        _isLoading = false;
        _step = 1;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceAll('Exception:', '').trim();
        _isLoading = false;
      });
    }
  }

  Future<void> _pickPlaylistFile() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final result = await FilePicker.platform.pickFiles(
        dialogTitle: 'Select playlist file (CSV / M3U / M3U8)',
        type: FileType.custom,
        allowedExtensions: const ['csv', 'm3u', 'm3u8'],
        withData: kIsWeb,
      );
      if (result == null || result.files.isEmpty) {
        if (mounted) setState(() => _isLoading = false);
        return;
      }
      final file = result.files.single;
      String? content;
      if (file.bytes != null) {
        content = utf8.decode(file.bytes!, allowMalformed: true);
      } else if (file.path != null) {
        content = await PlatformHelper.readFile(file.path!);
      }
      if (content == null || content.trim().isEmpty) {
        throw Exception('Не удалось прочитать файл плейлиста.');
      }

      final ext = (file.extension ?? '').toLowerCase();
      final List<ImportItem> items;
      if (ext == 'm3u' || ext == 'm3u8') {
        final parsed = M3uPlaylistCodec.parse(content);
        if (parsed.isEmpty) {
          throw Exception('В M3U-файле не найдено треков.');
        }
        items = parsed
            .asMap()
            .entries
            .map((e) => ImportItem(
                  id: 'm3u_${e.key}_${e.value.title}',
                  title: e.value.title,
                  subtitle: e.value.artist,
                  durationSeconds: e.value.durationSeconds,
                ))
            .toList();
      } else {
        final parsed = CsvPlaylistCodec.parse(content);
        if (parsed.isEmpty) {
          throw Exception('В CSV-файле не найдено треков.');
        }
        items = parsed
            .asMap()
            .entries
            .map((e) => ImportItem(
                  id: 'csv_${e.key}_${e.value.title}',
                  title: e.value.title,
                  subtitle: e.value.artist,
                ))
            .toList();
      }

      if (!mounted) return;
      setState(() {
        _playlistItems = items;
        _selectedItems = {for (final item in items) item.id: true};
        _isLoading = false;
        _step = 1;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceAll('Exception:', '').trim();
        _isLoading = false;
      });
    }
  }

  void _goToLibrarySelection() {
    final selectedCount = _selectedItems.values.where((e) => e).length;
    if (selectedCount == 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(AppStrings.of(context).noTracksSelected)),
      );
      return;
    }
    setState(() => _step = 2);
  }

  void _startImport(String libraryId) {
    final selectedTracks =
        _playlistItems.where((i) => _selectedItems[i.id] == true).toList();

    setState(() {
      _step = 3;
    });

    final addonService = context.read<AddonService>();
    final importService = context.read<ImportService>();
    final localLibraryService = context.read<LocalLibraryService>();
    final tasteProfileService = context.read<TasteProfileService>();

    importService
        .startImport(
      addonService: addonService,
      localLibraryService: localLibraryService,
      tasteProfileService: tasteProfileService,
      seedToMyWave: _seedToMyWave,
      libraryId: libraryId,
      tracks: selectedTracks,
    )
        .then((_) {
      if (mounted &&
          importService.statusMessage == 'Done!' &&
          !importService.isBackgrounded) {
        Future.delayed(const Duration(seconds: 1), () {
          if (mounted) {
            final messenger = ScaffoldMessenger.of(context);
            final dupMsg = importService.skippedCount > 0
                ? ' (уже было: ${importService.skippedCount})'
                : '';
            final seedMsg = _seedToMyWave ? ' · Моя волна обновлена' : '';
            Navigator.pop(context);
            messenger.showSnackBar(
              SnackBar(
                content: Text(
                  'Импорт завершён: ${importService.importedCount} / ${importService.totalTracks}$dupMsg$seedMsg',
                ),
              ),
            );
          }
        });
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsService>();
    final isDark = settings.isDarkMode;
    final s = AppStrings.of(context);

    return AlertDialog(
      title: Row(
        children: [
          Icon(Icons.playlist_play_rounded, color: AppTheme.primaryGreen),
          const SizedBox(width: 10),
          Text(s.playlistImportTitle),
        ],
      ),
      content: SizedBox(
        width: 600,
        height: 430,
        child: _buildContent(isDark, s),
      ),
      actions: _buildActions(s),
    );
  }

  Widget _buildContent(bool isDark, AppStrings s) {
    if (_isLoading) {
      return Center(
        child: CircularProgressIndicator(color: AppTheme.primaryGreen),
      );
    }

    switch (_step) {
      case 0: // Source Picker
        final ym = context.watch<YandexMusicImportService>();
        return SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Featured Yandex Music personal import button
              InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: _openYandexAccountImport,
                child: Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    gradient: LinearGradient(
                      colors: [
                        VibeTheme.accentGold.withValues(alpha: 0.22),
                        VibeTheme.accentRose.withValues(alpha: 0.14),
                      ],
                    ),
                    border: Border.all(
                      color: VibeTheme.accentGold.withValues(alpha: 0.45),
                    ),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.favorite_rounded,
                        color: VibeTheme.accentGold,
                        size: 26,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              s.importYandexMusic,
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 14.5,
                              ),
                            ),
                            Text(
                              ym.hasToken
                                  ? 'Аккаунт подключён — открыть «Мне нравится» и плейлисты'
                                  : 'Вход через Yandex OAuth (токен хранится только локально)',
                              style: TextStyle(
                                fontSize: 12,
                                color: isDark ? Colors.white60 : Colors.black54,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const Icon(Icons.chevron_right_rounded),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'Или вставьте ссылку на публичный плейлист (Яндекс Музыка, Spotify, YouTube):',
                style: TextStyle(
                  fontSize: 12.5,
                  color: isDark ? Colors.white70 : Colors.black87,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _urlController,
                decoration: const InputDecoration(
                  hintText: 'https://music.yandex.ru/... | open.spotify.com/... | youtube.com/...',
                  border: OutlineInputBorder(),
                ),
                onSubmitted: (_) => _fetchPlaylist(),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  const Expanded(child: Divider()),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    child: Text(
                      s.orLabel,
                      style: TextStyle(
                        fontSize: 11,
                        color: isDark ? Colors.white54 : Colors.black54,
                      ),
                    ),
                  ),
                  const Expanded(child: Divider()),
                ],
              ),
              const SizedBox(height: 10),
              Center(
                child: OutlinedButton.icon(
                  onPressed: _pickPlaylistFile,
                  icon: const Icon(Icons.table_chart_outlined, size: 17),
                  label: Text(s.importFromFileCsvM3u),
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(
                  _error!,
                  style: const TextStyle(color: Colors.redAccent, fontSize: 12.5),
                ),
              ],
            ],
          ),
        );

      case 4: // Yandex Account Picker
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ListTile(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
              tileColor: VibeTheme.accentRose.withValues(alpha: 0.14),
              leading: const Icon(
                Icons.favorite_rounded,
                color: VibeTheme.accentRose,
              ),
              title: Text(
                s.likedSongs,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              subtitle: const Text('Импортировать любимые треки Яндекс Музыки'),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: _loadYandexLiked,
            ),
            const SizedBox(height: 10),
            const Divider(),
            Expanded(
              child: _yandexPlaylists.isEmpty
                  ? const Center(child: Text('Другие плейлисты не найдены'))
                  : ListView.builder(
                      itemCount: _yandexPlaylists.length,
                      itemBuilder: (context, index) {
                        final pl = _yandexPlaylists[index];
                        return ListTile(
                          leading: const Icon(Icons.queue_music_rounded),
                          title: Text(pl.title),
                          subtitle: Text(s.nTracksLabel(pl.trackCount)),
                          trailing: const Icon(Icons.chevron_right_rounded),
                          onTap: () => _loadYandexPlaylist(pl),
                        );
                      },
                    ),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(_error!, style: const TextStyle(color: Colors.redAccent)),
              ),
          ],
        );

      case 1: // Track Selection
        return Column(
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(s.foundNTracks(_playlistItems.length)),
                TextButton(
                  onPressed: () {
                    setState(() {
                      final allSelected = _selectedItems.values.every((e) => e);
                      _selectedItems.updateAll((key, val) => !allSelected);
                    });
                  },
                  child: Text(s.toggleAll),
                ),
              ],
            ),
            Expanded(
              child: ListView.builder(
                itemCount: _playlistItems.length,
                itemBuilder: (context, index) {
                  final item = _playlistItems[index];
                  return CheckboxListTile(
                    value: _selectedItems[item.id] ?? false,
                    onChanged: (val) =>
                        setState(() => _selectedItems[item.id] = val ?? false),
                    title: Text(
                      item.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      item.subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    activeColor: AppTheme.primaryGreen,
                  );
                },
              ),
            ),
          ],
        );

      case 2: // Target Selection + Seed to My Wave checkbox
        return FutureBuilder<List<MusicLibrary>>(
          future: context.read<AddonService>().getLibraries(),
          builder: (context, snapshot) {
            if (snapshot.connectionState == ConnectionState.waiting) {
              return const Center(child: CircularProgressIndicator());
            }

            final cloudLibs = snapshot.data ?? [];
            final localLibs = context.read<LocalLibraryService>().getLibraries();

            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                CheckboxListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 6),
                  value: _seedToMyWave,
                  onChanged: (v) => setState(() => _seedToMyWave = v ?? true),
                  activeColor: VibeTheme.accentGold,
                  title: Text(
                    s.importSeedToWave,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  subtitle: Text(
                    s.importSeedToWaveSub,
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
                const Divider(),
                Expanded(
                  child: ListView(
                    children: [
                      ListTile(
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                        tileColor: VibeTheme.accentRose.withValues(alpha: 0.12),
                        leading: const Icon(
                          Icons.favorite_rounded,
                          color: VibeTheme.accentRose,
                        ),
                        title: Text(
                          s.importToFavourites,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        onTap: () => _startImport(kFavouritesTargetId),
                        trailing: const Icon(Icons.arrow_forward_ios, size: 16),
                      ),
                      if (localLibs.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16.0,
                            vertical: 6.0,
                          ),
                          child: Text(
                            s.localLibrariesHeader,
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                              color: Colors.grey,
                            ),
                          ),
                        ),
                        ...localLibs.map(
                          (lib) => ListTile(
                            leading: Icon(
                              Icons.folder,
                              color: AppTheme.primaryGreen,
                            ),
                            title: Text(lib.name),
                            onTap: () => _startImport(lib.id),
                            trailing: const Icon(Icons.arrow_forward_ios, size: 16),
                          ),
                        ),
                      ],
                      if (cloudLibs.isNotEmpty) ...[
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16.0,
                            vertical: 6.0,
                          ),
                          child: Text(
                            s.cloudLibrariesHeader,
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                              color: Colors.grey,
                            ),
                          ),
                        ),
                        ...cloudLibs.map(
                          (lib) => ListTile(
                            leading: Icon(
                              Icons.cloud,
                              color: AppTheme.primaryGreen,
                            ),
                            title: Text(lib.name),
                            onTap: () => _startImport(lib.id),
                            trailing: const Icon(Icons.arrow_forward_ios, size: 16),
                          ),
                        ),
                      ],
                      const Divider(),
                      ListTile(
                        leading: Icon(
                          Icons.add_circle_outline,
                          color: AppTheme.primaryGreen,
                        ),
                        title: Text(s.createNewLocalLibrary),
                        onTap: () async {
                          final localLibService =
                              context.read<LocalLibraryService>();
                          final nameController = TextEditingController();
                          final name = await showDialog<String>(
                            context: context,
                            builder: (dialogContext) => AlertDialog(
                              title: Text(s.newLibraryName),
                              content: TextField(
                                controller: nameController,
                                autofocus: true,
                              ),
                              actions: [
                                TextButton(
                                  onPressed: () => Navigator.pop(dialogContext),
                                  child: Text(s.cancel),
                                ),
                                TextButton(
                                  onPressed: () => Navigator.pop(
                                    dialogContext,
                                    nameController.text,
                                  ),
                                  child: Text(s.createLabel),
                                ),
                              ],
                            ),
                          );
                          final cleanName = name?.trim() ?? '';
                          if (cleanName.isNotEmpty && mounted) {
                            final newLib =
                                await localLibService.createLibrary(cleanName);
                            if (mounted) _startImport(newLib.id);
                          }
                        },
                      ),
                    ],
                  ),
                ),
              ],
            );
          },
        );

      case 3: // Importing Progress
        return Consumer<ImportService>(
          builder: (context, importService, _) {
            return Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  s.importingTracksTitle,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 20),
                LinearProgressIndicator(
                  value: importService.progress,
                  backgroundColor: Colors.grey[800],
                  color: AppTheme.primaryGreen,
                  minHeight: 10,
                ),
                const SizedBox(height: 10),
                Text(
                  s.matchedOfTotal(
                    importService.importedCount,
                    importService.totalTracks,
                  ),
                ),
                const SizedBox(height: 20),
                if (importService.statusMessage == 'Done!') ...[
                  Icon(
                    Icons.check_circle,
                    color: AppTheme.primaryGreen,
                    size: 48,
                  ),
                  const SizedBox(height: 10),
                  Text(
                    s.importComplete,
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ] else
                  Text(
                    importService.statusMessage,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
              ],
            );
          },
        );

      default:
        return const SizedBox.shrink();
    }
  }

  List<Widget> _buildActions(AppStrings s) {
    if (_step == 3) {
      final importService = context.watch<ImportService>();
      return [
        TextButton(
          onPressed: importService.stopImport,
          child: Text(s.stopLabel, style: const TextStyle(color: Colors.red)),
        ),
        ElevatedButton(
          onPressed: () {
            importService.setBackground(true);
            Navigator.pop(context);
          },
          child: Text(s.runInBackground),
        ),
      ];
    }

    return [
      if (_step == 4)
        TextButton(
          onPressed: () => setState(() => _step = 0),
          child: Text(s.backLabel),
        )
      else if (_step > 0)
        TextButton(
          onPressed: () => setState(() => _step--),
          child: Text(s.backLabel),
        )
      else
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(s.cancel),
        ),
      if (_step == 0)
        ElevatedButton(
          onPressed: _fetchPlaylist,
          child: Text(s.nextLabel),
        ),
      if (_step == 1)
        ElevatedButton(
          onPressed: _goToLibrarySelection,
          child: Text(s.nextLabel),
        ),
    ];
  }
}
