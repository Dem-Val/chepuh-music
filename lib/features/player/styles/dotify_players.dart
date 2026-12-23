import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/models/models.dart';
import '../../../core/services/audio_player_service.dart';
import '../../../core/services/desktop_tray_service.dart';
import '../../../core/services/local_library_service.dart';
import '../../../core/services/mpv_kit_bridge.dart' show Device;
import '../../../core/services/settings_service.dart';
import '../../../core/theme/dotify_theme.dart';
import '../../../core/utils/app_toast.dart';
import '../../lyrics/lyrics_screen.dart';
import '../../queue/queue_list.dart';
import '../../shared/artist_navigation.dart';
import '../../shared/marquee_text.dart';
import '../../shared/track_menu.dart';
import '../../shared/universal_image.dart';
import '../visualizer_screen.dart';
import '../widgets/fullscreen_chrome.dart';

String _fmtDur(Duration d) {
  final m = d.inMinutes;
  final s = d.inSeconds % 60;
  return '$m:${s.toString().padLeft(2, '0')}';
}

/// Opens a compact Speed & Pitch popover (Normal, Slowed+Chill, Nightcore, Podcast 1.5x).
Future<void> showSpeedPitchSheet(BuildContext context) async {
  final player = context.read<AudioPlayerService>();
  final settings = context.read<SettingsService>();
  await showModalBottomSheet<void>(
    context: context,
    backgroundColor: const Color(0xFF0E0E14),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (ctx) => ListenableBuilder(
      listenable: settings,
      builder: (_, __) {
        final rate = settings.playbackRate;
        final pitch = settings.playbackPitch;
        final disabled = settings.bitPerfectMode;
        return Padding(
          padding: const EdgeInsets.fromLTRB(22, 18, 22, 26),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Скорость и питч',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                ),
              ),
              if (disabled)
                const Padding(
                  padding: EdgeInsets.only(top: 6),
                  child: Text(
                    'Отключено в режиме Bit-Perfect',
                    style: TextStyle(color: Colors.amberAccent, fontSize: 12),
                  ),
                ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _presetChip('Normal 1.0x', () => player.setRateAndPitch(rate: 1.0, pitch: 1.0), disabled),
                  _presetChip('Slowed + Chill', () => player.setRateAndPitch(rate: 0.85, pitch: 0.90), disabled),
                  _presetChip('Nightcore', () => player.setRateAndPitch(rate: 1.20, pitch: 1.15), disabled),
                  _presetChip('Podcast 1.5x', () => player.setRateAndPitch(rate: 1.50, pitch: 1.0), disabled),
                ],
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  const SizedBox(width: 78, child: Text('Скорость', style: TextStyle(color: Colors.white70))),
                  Expanded(
                    child: Slider(
                      value: rate,
                      min: 0.5,
                      max: 2.0,
                      divisions: 30,
                      onChanged: disabled ? null : (v) => player.setRateAndPitch(rate: v),
                    ),
                  ),
                  SizedBox(width: 44, child: Text('${rate.toStringAsFixed(2)}x', style: const TextStyle(color: Colors.white))),
                ],
              ),
              Row(
                children: [
                  const SizedBox(width: 78, child: Text('Питч', style: TextStyle(color: Colors.white70))),
                  Expanded(
                    child: Slider(
                      value: pitch,
                      min: 0.5,
                      max: 2.0,
                      divisions: 30,
                      onChanged: disabled ? null : (v) => player.setRateAndPitch(pitch: v),
                    ),
                  ),
                  SizedBox(width: 44, child: Text('${pitch.toStringAsFixed(2)}x', style: const TextStyle(color: Colors.white))),
                ],
              ),
            ],
          ),
        );
      },
    ),
  );
}

Widget _presetChip(String label, VoidCallback onTap, bool disabled) =>
    ActionChip(
      label: Text(label, style: const TextStyle(fontSize: 12)),
      backgroundColor: DotifyTheme.bgSurfaceHover,
      side: const BorderSide(color: DotifyTheme.borderHairline),
      onPressed: disabled ? null : onTap,
    );

/// Opens an Audio Output Device picker powered by `mpv_audio_kit`.
Future<void> showAudioDevicePicker(BuildContext context) async {
  final player = context.read<AudioPlayerService>();
  final devices = player.audioDevices;
  final active = player.activeAudioDevice;
  await showModalBottomSheet<void>(
    context: context,
    backgroundColor: const Color(0xFF0E0E14),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (ctx) => Padding(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Устройство вывода звука',
            style: TextStyle(
              color: Colors.white,
              fontSize: 18,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 10),
          if (devices.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 16),
              child: Text(
                'Системное устройство по умолчанию (auto). Начните воспроизведение для списка устройств.',
                style: TextStyle(color: DotifyTheme.inkSecondary, fontSize: 13),
              ),
            )
          else
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final Device d in devices)
                    ListTile(
                      leading: Icon(
                        active?.name == d.name
                            ? Icons.check_circle_rounded
                            : Icons.speaker_outlined,
                        color: active?.name == d.name
                            ? DotifyTheme.purpleSoft
                            : Colors.white54,
                      ),
                      title: Text(
                        d.description.isNotEmpty ? d.description : d.name,
                        style: const TextStyle(color: Colors.white),
                      ),
                      subtitle: Text(
                        d.name,
                        style: const TextStyle(
                          color: DotifyTheme.inkMuted,
                          fontSize: 11,
                        ),
                      ),
                      onTap: () async {
                        await player.setAudioDevice(d);
                        if (ctx.mounted) Navigator.pop(ctx);
                      },
                    ),
                ],
              ),
            ),
        ],
      ),
    ),
  );
}

/// Floating OLED Dotify bottom player dock with purple rim glow, Like +
/// broken-heart Dislike, Speed/Pitch pill, Audio Device picker, and Mini-Player.
class DotifyFloatingPlayerBar extends StatelessWidget {
  final VoidCallback onExpand;
  final VoidCallback? onOpenRooms;
  final VoidCallback? onToggleLyrics;
  final bool inRoom;

  const DotifyFloatingPlayerBar({
    super.key,
    required this.onExpand,
    this.onOpenRooms,
    this.onToggleLyrics,
    this.inRoom = false,
  });

  @override
  Widget build(BuildContext context) {
    final player = context.read<AudioPlayerService>();
    final localLib = context.watch<LocalLibraryService>();
    final settings = context.watch<SettingsService>();
    final snap = context.select<
        AudioPlayerService,
        ({
          Track? track,
          bool isPlaying,
          bool isBuffering,
          Duration duration,
          double volume,
          bool shuffle,
          LoopMode loop,
        })>(
      (p) => (
        track: p.currentTrack,
        isPlaying: p.isPlaying,
        isBuffering: p.isBuffering,
        duration: p.duration,
        volume: p.volume,
        shuffle: p.shuffleEnabled,
        loop: p.loopMode,
      ),
    );
    final track = snap.track;
    final isFav = track != null && localLib.isFavourite(track.id);
    final isWide = MediaQuery.sizeOf(context).width >= 820;

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
      child: Container(
        height: 74,
        decoration: BoxDecoration(
          color: const Color(0xEC0B0B10),
          borderRadius: BorderRadius.circular(22),
          border: Border.all(
            color: DotifyTheme.purpleGlow.withValues(alpha: 0.22),
            width: 1,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.65),
              blurRadius: 28,
              offset: const Offset(0, 8),
            ),
            BoxShadow(
              color: DotifyTheme.purpleDeep.withValues(alpha: 0.14),
              blurRadius: 24,
              spreadRadius: -6,
            ),
          ],
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          children: [
            // Slim interactive progress hairline across top edge
            ValueListenableBuilder<Duration>(
              valueListenable: player.positionNotifier,
              builder: (_, pos, __) {
                final frac = snap.duration.inMilliseconds > 0
                    ? (pos.inMilliseconds / snap.duration.inMilliseconds)
                        .clamp(0.0, 1.0)
                    : 0.0;
                return GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapDown: (d) {
                    if (snap.duration.inMilliseconds <= 0) return;
                    final w = context.size?.width ?? 1;
                    final target = (d.localPosition.dx / w).clamp(0.0, 1.0);
                    player.seekTo(Duration(
                      milliseconds: (target * snap.duration.inMilliseconds).round(),
                    ));
                  },
                  child: SizedBox(
                    height: 3.5,
                    width: double.infinity,
                    child: Stack(
                      children: [
                        Container(color: Colors.white.withValues(alpha: 0.08)),
                        FractionallySizedBox(
                          widthFactor: frac,
                          child: Container(
                            decoration: const BoxDecoration(
                              gradient: LinearGradient(
                                colors: [DotifyTheme.purpleSoft, Colors.white],
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Row(
                  children: [
                    // Left: Track Info + Like / Broken-Heart Dislike
                    Expanded(
                      flex: 3,
                      child: Row(
                        children: [
                          MouseRegion(
                            cursor: SystemMouseCursors.click,
                            child: GestureDetector(
                              onTap: track != null ? onExpand : null,
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(11),
                                child: track != null && track.displayImage.isNotEmpty
                                    ? AppArtworkImage(
                                        imageUrl: track.displayImage,
                                        width: 46,
                                        height: 46,
                                        fit: BoxFit.cover,
                                        memCacheWidth: 96,
                                      )
                                    : Container(
                                        width: 46,
                                        height: 46,
                                        color: const Color(0xFF1A1A24),
                                        child: const Icon(
                                          Icons.music_note_rounded,
                                          color: Colors.white38,
                                          size: 20,
                                        ),
                                      ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onTap: track != null ? onExpand : null,
                                  child: MarqueeText(
                                    track?.title ?? 'ChePuh Music',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                if (track != null)
                                  ClickableArtistText(
                                    track.artist,
                                    maxLines: 1,
                                    preferredAddonId: track.addonId,
                                    style: const TextStyle(
                                      color: DotifyTheme.inkSecondary,
                                      fontSize: 11.5,
                                    ),
                                  )
                                else
                                  GestureDetector(
                                    behavior: HitTestBehavior.opaque,
                                    onTap: null,
                                    child: const Text(
                                      'Включи Мою волну',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: DotifyTheme.inkSecondary,
                                        fontSize: 11.5,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          if (track != null) ...[
                            IconButton(
                              icon: Icon(
                                isFav
                                    ? Icons.favorite_rounded
                                    : Icons.favorite_border_rounded,
                                size: 19,
                                color: isFav
                                    ? DotifyTheme.purpleSoft
                                    : Colors.white60,
                              ),
                              tooltip: 'Нравится',
                              onPressed: () => localLib.toggleFavourite(track),
                            ),
                            IconButton(
                              icon: const Icon(
                                Icons.heart_broken_outlined,
                                size: 19,
                                color: Colors.white54,
                              ),
                              tooltip: 'Не нравится (подстроить волну)',
                              onPressed: () {
                                player.dislikeTrack(track);
                                AppToast.show(context, 'Скрыли «${track.title}»');
                              },
                            ),
                          ],
                        ],
                      ),
                    ),

                    // Center: Transport Controls
                    Expanded(
                      flex: 3,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          if (isWide)
                            IconButton(
                              icon: Icon(
                                Icons.shuffle_rounded,
                                size: 18,
                                color: snap.shuffle
                                    ? DotifyTheme.purpleSoft
                                    : Colors.white54,
                              ),
                              onPressed: player.toggleShuffle,
                            ),
                          IconButton(
                            icon: const Icon(
                              Icons.skip_previous_rounded,
                              size: 26,
                              color: Colors.white,
                            ),
                            onPressed: player.previousTrack,
                          ),
                          const SizedBox(width: 4),
                          MouseRegion(
                            cursor: SystemMouseCursors.click,
                            child: GestureDetector(
                              onTap: player.togglePlayPause,
                              child: Container(
                                width: 42,
                                height: 42,
                                decoration: const BoxDecoration(
                                  color: Colors.white,
                                  shape: BoxShape.circle,
                                ),
                                child: Center(
                                  child: snap.isBuffering
                                      ? const SizedBox(
                                          width: 18,
                                          height: 18,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                            color: Colors.black,
                                          ),
                                        )
                                      : Icon(
                                          snap.isPlaying
                                              ? Icons.pause_rounded
                                              : Icons.play_arrow_rounded,
                                          color: Colors.black,
                                          size: 26,
                                        ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 4),
                          IconButton(
                            icon: const Icon(
                              Icons.skip_next_rounded,
                              size: 26,
                              color: Colors.white,
                            ),
                            onPressed: player.nextTrack,
                          ),
                          if (isWide)
                            IconButton(
                              icon: Icon(
                                snap.loop == LoopMode.one
                                    ? Icons.repeat_one_rounded
                                    : Icons.repeat_rounded,
                                size: 18,
                                color: snap.loop != LoopMode.off
                                    ? DotifyTheme.purpleSoft
                                    : Colors.white54,
                              ),
                              onPressed: player.toggleLoop,
                            ),
                        ],
                      ),
                    ),

                    // Right: Speed/Pitch, Device, Room, Lyrics, Volume, Mini-Player
                    Expanded(
                      flex: 3,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          if (isWide)
                            InkWell(
                              borderRadius: BorderRadius.circular(999),
                              onTap: () => showSpeedPitchSheet(context),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: (settings.playbackRate - 1.0).abs() > 0.02 ||
                                          (settings.playbackPitch - 1.0).abs() > 0.02
                                      ? DotifyTheme.purpleGlow.withValues(alpha: 0.25)
                                      : Colors.white.withValues(alpha: 0.07),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  '${settings.playbackRate.toStringAsFixed(settings.playbackRate == 1.0 ? 0 : 2)}x',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ),
                          if (isWide)
                            IconButton(
                              icon: const Icon(
                                Icons.speaker_outlined,
                                size: 18,
                                color: Colors.white70,
                              ),
                              tooltip: 'Устройство вывода',
                              onPressed: () => showAudioDevicePicker(context),
                            ),
                          if (onOpenRooms != null)
                            IconButton(
                              icon: Icon(
                                Icons.group_outlined,
                                size: 19,
                                color: inRoom
                                    ? DotifyTheme.purpleSoft
                                    : Colors.white70,
                              ),
                              tooltip: 'Совместное прослушивание',
                              onPressed: onOpenRooms,
                            ),
                          if (onToggleLyrics != null)
                            IconButton(
                              icon: const Icon(
                                Icons.lyrics_outlined,
                                size: 18,
                                color: Colors.white70,
                              ),
                              tooltip: 'Текст песни',
                              onPressed: onToggleLyrics,
                            ),
                          if (isWide)
                            SizedBox(
                              width: 88,
                              child: SliderTheme(
                                data: SliderTheme.of(context).copyWith(
                                  trackHeight: 2.5,
                                  thumbShape: const RoundSliderThumbShape(
                                    enabledThumbRadius: 5,
                                  ),
                                ),
                                child: Slider(
                                  value: snap.volume.clamp(0.0, 1.0),
                                  onChanged: player.setVolume,
                                ),
                              ),
                            ),
                          IconButton(
                            icon: const Icon(
                              Icons.picture_in_picture_alt_rounded,
                              size: 18,
                              color: Colors.white70,
                            ),
                            tooltip: 'Мини-плеер',
                            onPressed: () =>
                                context.read<DesktopTrayService>().enterMiniPlayer(),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Flagship Dotify OLED Desktop Fullscreen Player with smooth artwork crossfade,
/// Auto-Blackout, `"Далее:"` next-track preview pill, broken-heart Dislike,
/// Zen Mode (`Z`), and OS Fullscreen (`F`).
class DotifyDesktopFullscreenPlayer extends StatefulWidget {
  const DotifyDesktopFullscreenPlayer({super.key});

  @override
  State<DotifyDesktopFullscreenPlayer> createState() =>
      _DotifyDesktopFullscreenPlayerState();
}

class _DotifyDesktopFullscreenPlayerState
    extends State<DotifyDesktopFullscreenPlayer> {
  int _rightTab = 0; // 0 = Lyrics, 1 = Queue

  @override
  Widget build(BuildContext context) {
    final player = context.read<AudioPlayerService>();
    final localLib = context.watch<LocalLibraryService>();
    final snap = context.select<
        AudioPlayerService,
        ({
          Track? track,
          bool isPlaying,
          Duration duration,
          List<Track> queue,
          int idx,
        })>(
      (p) => (
        track: p.currentTrack,
        isPlaying: p.isPlaying,
        duration: p.duration,
        queue: p.queue,
        idx: p.currentIndex,
      ),
    );

    final track = snap.track;
    if (track == null) {
      return Scaffold(
        backgroundColor: Colors.black,
        body: Center(
          child: TextButton.icon(
            onPressed: () => Navigator.of(context).maybePop(),
            icon: const Icon(Icons.keyboard_arrow_down_rounded),
            label: const Text('Назад'),
          ),
        ),
      );
    }

    final nextTrack = (snap.idx >= 0 && snap.idx + 1 < snap.queue.length)
        ? snap.queue[snap.idx + 1]
        : null;
    final isFav = localLib.isFavourite(track.id);

    return FullscreenShortcutScope(
      builder: (context, zenMode, toggleZen, toggleOsFullscreen) {
        return Scaffold(
          backgroundColor: DotifyTheme.bgOled,
          body: Stack(
            fit: StackFit.expand,
            children: [
              // Crossfading Auto-Blackout backdrop
              Opacity(
                opacity: 0.42,
                child: SmoothArtworkBackdrop(
                  imageUrl: track.displayImage,
                  memCacheWidth: 160,
                ),
              ),
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    center: const Alignment(-0.35, -0.2),
                    radius: 1.2,
                    colors: [
                      DotifyTheme.purpleDeep.withValues(alpha: 0.24),
                      Colors.black.withValues(alpha: 0.88),
                    ],
                  ),
                ),
              ),
              SafeArea(
                child: Column(
                  children: [
                    // Top bar (fades gently in Zen mode)
                    AnimatedOpacity(
                      duration: const Duration(milliseconds: 240),
                      opacity: zenMode ? 0.0 : 1.0,
                      child: IgnorePointer(
                        ignoring: zenMode,
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(20, 14, 20, 6),
                          child: Row(
                            children: [
                              IconButton(
                                icon: const Icon(
                                  Icons.keyboard_arrow_down_rounded,
                                  color: Colors.white,
                                  size: 28,
                                ),
                                onPressed: () => Navigator.of(context).maybePop(),
                              ),
                              const SizedBox(width: 8),
                              if (nextTrack != null)
                                MouseRegion(
                                  cursor: SystemMouseCursors.click,
                                  child: GestureDetector(
                                    onTap: () => player.nextTrack(),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 12,
                                        vertical: 6,
                                      ),
                                      decoration: BoxDecoration(
                                        color: Colors.white.withValues(alpha: 0.08),
                                        borderRadius: BorderRadius.circular(999),
                                        border: Border.all(
                                          color: Colors.white.withValues(alpha: 0.14),
                                        ),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          const Text(
                                            'Далее: ',
                                            style: TextStyle(
                                              color: DotifyTheme.purpleSoft,
                                              fontSize: 12,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                          ConstrainedBox(
                                            constraints:
                                                const BoxConstraints(maxWidth: 260),
                                            child: Text(
                                              '${nextTrack.title} — ${nextTrack.artist}',
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                color: Colors.white,
                                                fontSize: 12,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              const Spacer(),
                              IconButton(
                                tooltip: 'Визуалайзер (NCS Ring)',
                                icon: const Icon(
                                  Icons.graphic_eq_rounded,
                                  color: Colors.white70,
                                ),
                                onPressed: () => Navigator.of(context).push(
                                  MaterialPageRoute<void>(
                                    builder: (_) => const VisualizerScreen(),
                                  ),
                                ),
                              ),
                              IconButton(
                                tooltip: 'Zen режим (Z)',
                                icon: Icon(
                                  zenMode
                                      ? Icons.visibility_rounded
                                      : Icons.visibility_off_outlined,
                                  color: Colors.white70,
                                ),
                                onPressed: toggleZen,
                              ),
                              IconButton(
                                tooltip: 'На весь экран (F)',
                                icon: const Icon(
                                  Icons.fullscreen_rounded,
                                  color: Colors.white70,
                                ),
                                onPressed: toggleOsFullscreen,
                              ),
                              TrackMenuButton(
                                track: track,
                                icon: const Icon(
                                  Icons.more_horiz_rounded,
                                  color: Colors.white70,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),

                    // Main split content
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 36,
                          vertical: 14,
                        ),
                        child: Row(
                          children: [
                            // Left: Cover + Meta + Controls
                            Expanded(
                              flex: zenMode ? 1 : 5,
                              child: Center(
                                child: ConstrainedBox(
                                  constraints: const BoxConstraints(maxWidth: 440),
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      SmoothCoverSwitcher(
                                        trackKey: track.id,
                                        child: Container(
                                          width: zenMode ? 400 : 340,
                                          height: zenMode ? 400 : 340,
                                          decoration: BoxDecoration(
                                            borderRadius: BorderRadius.circular(28),
                                            boxShadow: [
                                              BoxShadow(
                                                color: Colors.black.withValues(alpha: 0.65),
                                                blurRadius: 48,
                                                offset: const Offset(0, 22),
                                              ),
                                              BoxShadow(
                                                color: DotifyTheme.purpleDeep
                                                    .withValues(alpha: 0.25),
                                                blurRadius: 44,
                                                spreadRadius: -8,
                                              ),
                                            ],
                                          ),
                                          clipBehavior: Clip.antiAlias,
                                          child: track.displayImage.isNotEmpty
                                              ? AppArtworkImage(
                                                  imageUrl: track.displayImage,
                                                  fit: BoxFit.cover,
                                                )
                                              : Container(
                                                  color: const Color(0xFF15151E),
                                                  child: const Icon(
                                                    Icons.music_note_rounded,
                                                    color: Colors.white30,
                                                    size: 72,
                                                  ),
                                                ),
                                        ),
                                      ),
                                      const SizedBox(height: 26),
                                      Text(
                                        track.title,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        textAlign: TextAlign.center,
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 26,
                                          fontWeight: FontWeight.w900,
                                          letterSpacing: -0.6,
                                        ),
                                      ),
                                      const SizedBox(height: 4),
                                      ClickableArtistText(
                                        track.artist,
                                        maxLines: 1,
                                        textAlign: TextAlign.center,
                                        preferredAddonId: track.addonId,
                                        style: const TextStyle(
                                          color: DotifyTheme.inkSecondary,
                                          fontSize: 15,
                                        ),
                                      ),
                                      const SizedBox(height: 20),
                                      // Seekbar
                                      ValueListenableBuilder<Duration>(
                                        valueListenable: player.positionNotifier,
                                        builder: (_, pos, __) {
                                          final maxMs = snap.duration.inMilliseconds
                                              .toDouble()
                                              .clamp(1.0, double.infinity);
                                          final curMs = pos.inMilliseconds
                                              .toDouble()
                                              .clamp(0.0, maxMs);
                                          return Column(
                                            children: [
                                              Slider(
                                                value: curMs,
                                                min: 0,
                                                max: maxMs,
                                                onChanged: (v) => player.seekTo(
                                                  Duration(milliseconds: v.round()),
                                                ),
                                              ),
                                              Padding(
                                                padding: const EdgeInsets.symmetric(
                                                  horizontal: 10,
                                                ),
                                                child: Row(
                                                  mainAxisAlignment:
                                                      MainAxisAlignment.spaceBetween,
                                                  children: [
                                                    Text(
                                                      _fmtDur(pos),
                                                      style: const TextStyle(
                                                        color: DotifyTheme.inkMuted,
                                                        fontSize: 12,
                                                      ),
                                                    ),
                                                    Text(
                                                      _fmtDur(snap.duration),
                                                      style: const TextStyle(
                                                        color: DotifyTheme.inkMuted,
                                                        fontSize: 12,
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            ],
                                          );
                                        },
                                      ),
                                      const SizedBox(height: 10),
                                      // Transport row
                                      Row(
                                        mainAxisAlignment: MainAxisAlignment.center,
                                        children: [
                                          IconButton(
                                            icon: const Icon(
                                              Icons.heart_broken_outlined,
                                              color: Colors.white60,
                                              size: 24,
                                            ),
                                            tooltip: 'Не нравится',
                                            onPressed: () {
                                              player.dislikeTrack(track);
                                              AppToast.show(
                                                context,
                                                'Скрыли «${track.title}»',
                                              );
                                            },
                                          ),
                                          const SizedBox(width: 8),
                                          IconButton(
                                            icon: const Icon(
                                              Icons.skip_previous_rounded,
                                              color: Colors.white,
                                              size: 36,
                                            ),
                                            onPressed: player.previousTrack,
                                          ),
                                          const SizedBox(width: 12),
                                          MouseRegion(
                                            cursor: SystemMouseCursors.click,
                                            child: GestureDetector(
                                              onTap: player.togglePlayPause,
                                              child: Container(
                                                width: 62,
                                                height: 62,
                                                decoration: const BoxDecoration(
                                                  color: Colors.white,
                                                  shape: BoxShape.circle,
                                                ),
                                                child: Icon(
                                                  snap.isPlaying
                                                      ? Icons.pause_rounded
                                                      : Icons.play_arrow_rounded,
                                                  color: Colors.black,
                                                  size: 38,
                                                ),
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 12),
                                          IconButton(
                                            icon: const Icon(
                                              Icons.skip_next_rounded,
                                              color: Colors.white,
                                              size: 36,
                                            ),
                                            onPressed: player.nextTrack,
                                          ),
                                          const SizedBox(width: 8),
                                          IconButton(
                                            icon: Icon(
                                              isFav
                                                  ? Icons.favorite_rounded
                                                  : Icons.favorite_border_rounded,
                                              color: isFav
                                                  ? DotifyTheme.purpleSoft
                                                  : Colors.white60,
                                              size: 24,
                                            ),
                                            tooltip: 'Нравится',
                                            onPressed: () =>
                                                localLib.toggleFavourite(track),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),

                            // Right: Lyrics / Queue (hidden in Zen mode)
                            if (!zenMode) ...[
                              const SizedBox(width: 28),
                              Expanded(
                                flex: 5,
                                child: Column(
                                  children: [
                                    Row(
                                      children: [
                                        _tabPill('Текст', _rightTab == 0,
                                            () => setState(() => _rightTab = 0)),
                                        const SizedBox(width: 8),
                                        _tabPill('Очередь', _rightTab == 1,
                                            () => setState(() => _rightTab = 1)),
                                      ],
                                    ),
                                    const SizedBox(height: 12),
                                    Expanded(
                                      child: Container(
                                        decoration: BoxDecoration(
                                          color: Colors.white
                                              .withValues(alpha: 0.04),
                                          borderRadius:
                                              BorderRadius.circular(24),
                                          border: Border.all(
                                            color: DotifyTheme.borderHairline,
                                          ),
                                        ),
                                        clipBehavior: Clip.antiAlias,
                                        child: _rightTab == 0
                                            ? const LyricsList(
                                                isDark: true,
                                                showHeader: false,
                                              )
                                            : const QueueList(),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                    if (zenMode)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 14),
                        child: Text(
                          'Zen режим · Нажмите Z или Esc для выхода',
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.35),
                            fontSize: 11.5,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _tabPill(String label, bool active, VoidCallback onTap) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
          decoration: BoxDecoration(
            color: active
                ? Colors.white
                : Colors.white.withValues(alpha: 0.07),
            borderRadius: BorderRadius.circular(999),
          ),
          child: Text(
            label,
            style: TextStyle(
              color: active ? Colors.black : Colors.white70,
              fontSize: 13,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ),
    );
  }
}
