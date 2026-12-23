import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/l10n/app_strings.dart';
import '../../../core/models/models.dart';
import '../../../core/services/audio_player_service.dart';
import '../../../core/services/my_wave_engine.dart';
import '../../../core/services/taste_profile_service.dart';
import '../../../core/theme/vibe_theme.dart';
import '../../../core/utils/app_toast.dart';
import '../../home/home_controller.dart';
import '../../import/playlist_import_dialog.dart';
import '../../player/artwork_theme.dart';
import '../../player/visualizer_screen.dart';
import 'my_wave_canvas.dart';

/// Flagship "Моя волна" hero banner powered by the live FFT GLSL shader.
class MyWaveHero extends StatefulWidget {
  final HomeController controller;
  final void Function(int tabIndex) onNavigate;

  const MyWaveHero({
    super.key,
    required this.controller,
    required this.onNavigate,
  });

  @override
  State<MyWaveHero> createState() => _MyWaveHeroState();
}

class _MyWaveHeroState extends State<MyWaveHero> {
  VibeMood _selectedMood = VibeMood.all;
  VibeMood? _activeWaveMood;
  bool _starting = false;

  String _moodLabel(AppStrings s, VibeMood mood) => switch (mood) {
        VibeMood.all => s.waveModeAll,
        VibeMood.favourite => s.waveModeFavourite,
        VibeMood.unfamiliar => s.waveModeUnfamiliar,
        VibeMood.energetic => s.waveModeEnergetic,
        VibeMood.calm => s.waveModeCalm,
        VibeMood.happy => s.waveModeHappy,
        VibeMood.sad => s.waveModeSad,
      };

  String _activityLabel(AppStrings s, WaveActivity a) => switch (a) {
        WaveActivity.none => s.waveActivityNone,
        WaveActivity.focus => s.waveActivityFocus,
        WaveActivity.workout => s.waveActivityWorkout,
        WaveActivity.commute => s.waveActivityCommute,
        WaveActivity.night => s.waveActivityNight,
      };

  String _langLabel(AppStrings s, WaveLanguage l) => switch (l) {
        WaveLanguage.any => s.waveLangAny,
        WaveLanguage.russian => s.waveLangRussian,
        WaveLanguage.foreign => s.waveLangForeign,
        WaveLanguage.instrumental => s.waveLangInstrumental,
      };

  Future<void> _openTuneSheet() async {
    final engine = context.read<MyWaveEngine>();
    final s = AppStrings.of(context);
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: VibeTheme.bgCard,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetCtx) => ListenableBuilder(
        listenable: engine,
        builder: (ctx, _) {
          final f = engine.filter;
          return Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 26),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  s.waveTuneButton,
                  style: const TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  s.waveActivityTitle,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: Colors.white60,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: WaveActivity.values.map((a) {
                    final active = f.activity == a;
                    return ChoiceChip(
                      label: Text(_activityLabel(s, a)),
                      selected: active,
                      selectedColor: VibeTheme.accentGold.withValues(alpha: 0.28),
                      onSelected: (_) {
                        engine.setActivity(a);
                      },
                    );
                  }).toList(),
                ),
                const SizedBox(height: 16),
                Text(
                  s.waveLanguageTitle,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: Colors.white60,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: WaveLanguage.values.map((l) {
                    final active = f.language == l;
                    return ChoiceChip(
                      label: Text(_langLabel(s, l)),
                      selected: active,
                      selectedColor: VibeTheme.accentViolet.withValues(alpha: 0.34),
                      onSelected: (_) {
                        engine.setLanguage(l);
                      },
                    );
                  }).toList(),
                ),
                const SizedBox(height: 18),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: () {
                      Navigator.pop(sheetCtx);
                      unawaited(_onPlayPressed(forceRestart: true));
                    },
                    child: Text(s.apply),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Future<void> _onPlayPressed({bool forceRestart = false}) async {
    if (_starting) return;
    final player = context.read<AudioPlayerService>();
    final strings = AppStrings.of(context);
    final engine = context.read<MyWaveEngine>();

    if (!forceRestart &&
        player.currentTrack != null &&
        _activeWaveMood == _selectedMood) {
      await player.togglePlayPause();
      return;
    }

    setState(() => _starting = true);
    try {
      engine.setMood(_selectedMood);
      final c = widget.controller;
      final fallbackPool = <Track>[
        ...c.mix.playable,
        ...c.recommended.playable,
        ...c.charts.playable,
        ...c.catalogTracks,
        for (final shelf in c.tags.values) ...shelf.playable,
      ];

      final pool = await engine.generateBatch(
        fallbackPool: fallbackPool,
        targetCount: 24,
      );

      if (pool.isEmpty) {
        if (!mounted) return;
        AppToast.show(context, strings.waveLoadFailedHint);
        return;
      }

      _activeWaveMood = _selectedMood;
      engine.markWaveTracks(pool);
      await player.playWave(pool);
      if (pool.length <= 2) {
        final active = player.currentTrack;
        if (active != null) {
          player.startRadio(active).ignore();
        }
      }
    } catch (e) {
      print('[MyWaveHero] Failed to start wave: $e');
      if (mounted) {
        AppToast.show(context, strings.waveLoadFailedHint);
      }
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final isMobile = MediaQuery.sizeOf(context).width < 700;
    final snap = context.select<AudioPlayerService,
        ({Track? track, bool isPlaying})>(
      (p) => (track: p.currentTrack, isPlaying: p.isPlaying),
    );
    final seedCount =
        context.select<TasteProfileService, int>((t) => t.seedCount);

    final preset = VibeMoodPreset.forMood(_selectedMood);
    final height = isMobile ? 276.0 : 326.0;

    return ArtworkTheme(
      imageUrl: snap.track?.displayImage,
      enabled: snap.track != null && _selectedMood == VibeMood.all,
      builder: (context, scheme) {
        final waveColors =
            _selectedMood == VibeMood.all && snap.track != null
                ? [
                    Color.lerp(preset.colors[0], scheme.primary, 0.45) ??
                        preset.colors[0],
                    Color.lerp(preset.colors[1], scheme.secondary, 0.45) ??
                        preset.colors[1],
                    preset.colors[2],
                  ]
                : preset.colors;

        final accent = waveColors.first;

        return Container(
          height: height,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(28),
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.10),
              width: 1,
            ),
            boxShadow: [
              BoxShadow(
                color: accent.withValues(alpha: snap.isPlaying ? 0.24 : 0.12),
                blurRadius: 36,
                offset: const Offset(0, 14),
              ),
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.45),
                blurRadius: 24,
                offset: const Offset(0, 10),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(28),
            child: Stack(
              fit: StackFit.expand,
              children: [
                // Live FFT-reactive GLSL shader aura
                MyWaveCanvas(
                  colors: waveColors,
                  reactToAudio: true,
                  intensity: snap.isPlaying ? 1.15 : 0.85,
                ),

                // Subtle contrast gradient for bottom chips and text legibility
                const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Color(0x330B0B0F),
                        Color(0x140B0B0F),
                        Color(0x880B0B0F),
                      ],
                      stops: [0.0, 0.45, 1.0],
                    ),
                  ),
                ),

                // Foreground content
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    isMobile ? 16 : 24,
                    isMobile ? 14 : 20,
                    isMobile ? 16 : 24,
                    isMobile ? 14 : 18,
                  ),
                  child: Column(
                    children: [
                      // Top row: Live pill + Quick actions
                      Row(
                        children: [
                          VibeGlassPanel(
                            borderRadius: BorderRadius.circular(999),
                            blur: 14,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 6,
                            ),
                            tint: Colors.black.withValues(alpha: 0.28),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                AnimatedContainer(
                                  duration: const Duration(milliseconds: 300),
                                  width: 8,
                                  height: 8,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: snap.isPlaying
                                        ? accent
                                        : Colors.white54,
                                    boxShadow: snap.isPlaying
                                        ? [
                                            BoxShadow(
                                              color: accent.withValues(
                                                alpha: 0.85,
                                              ),
                                              blurRadius: 8,
                                            ),
                                          ]
                                        : null,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  s.myWave.toUpperCase(),
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 11,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 1.2,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const Spacer(),
                          if (snap.track != null)
                            _HeroActionPill(
                              icon: Icons.graphic_eq_rounded,
                              label: isMobile ? '' : s.waveOpenVisualizer,
                              onTap: () {
                                Navigator.of(context).push(
                                  MaterialPageRoute<void>(
                                    builder: (_) => const VisualizerScreen(),
                                  ),
                                );
                              },
                            ),
                          const SizedBox(width: 8),
                          _HeroActionPill(
                            icon: Icons.tune_rounded,
                            label: isMobile ? '' : s.waveTuneButton,
                            onTap: _openTuneSheet,
                          ),
                          const SizedBox(width: 8),
                          _HeroActionPill(
                            icon: Icons.file_download_outlined,
                            label: isMobile ? '' : s.importLabel,
                            onTap: () => PlaylistImportDialog.show(context),
                          ),
                        ],
                      ),

                      // Centerpiece: glowing button + title
                      Expanded(
                        child: Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              MouseRegion(
                                cursor: SystemMouseCursors.click,
                                child: GestureDetector(
                                onTap: _onPlayPressed,
                                child: AnimatedScale(
                                  duration: const Duration(milliseconds: 220),
                                  scale: (snap.isPlaying && _activeWaveMood == _selectedMood) ? 1.04 : 1.0,
                                  child: Container(
                                    width: isMobile ? 66 : 76,
                                    height: isMobile ? 66 : 76,
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      gradient: LinearGradient(
                                        begin: Alignment.topLeft,
                                        end: Alignment.bottomRight,
                                        colors: [
                                          accent,
                                          waveColors[1],
                                        ],
                                      ),
                                      boxShadow: [
                                        BoxShadow(
                                          color: accent.withValues(alpha: 0.45),
                                          blurRadius: 28,
                                          spreadRadius: 2,
                                        ),
                                      ],
                                      border: Border.all(
                                        color: Colors.white.withValues(
                                          alpha: 0.35,
                                        ),
                                        width: 1.2,
                                      ),
                                    ),
                                    child: Center(
                                      child: _starting
                                          ? const SizedBox(
                                              width: 24,
                                              height: 24,
                                              child: CircularProgressIndicator(
                                                strokeWidth: 2.5,
                                                color: Colors.black,
                                              ),
                                            )
                                          : Icon(
                                              (snap.isPlaying && _activeWaveMood == _selectedMood)
                                                  ? Icons.pause_rounded
                                                  : Icons.play_arrow_rounded,
                                              size: isMobile ? 38 : 44,
                                              color: const Color(0xFF0B0B0F),
                                            ),
                                    ),
                                  ),
                                ),
                              ),
                              ),
                              SizedBox(height: isMobile ? 12 : 16),
                              Text(
                                s.myWave,
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: isMobile ? 28 : 38,
                                  fontWeight: FontWeight.w900,
                                  letterSpacing: -0.8,
                                  shadows: const [
                                    Shadow(
                                      color: Colors.black45,
                                      blurRadius: 16,
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                snap.track != null
                                    ? '${_moodLabel(s, _selectedMood)} · ${snap.track!.title} — ${snap.track!.artist}'
                                    : (seedCount > 0
                                        ? s.waveTunedToN(seedCount)
                                        : s.myWaveTapToStart),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: Colors.white.withValues(alpha: 0.80),
                                  fontSize: isMobile ? 12.5 : 14,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),

                      // Bottom mood chips
                      SizedBox(
                        height: 36,
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          itemCount: VibeMoodPreset.presets.length,
                          separatorBuilder: (_, __) =>
                              const SizedBox(width: 8),
                          itemBuilder: (context, index) {
                            final item = VibeMoodPreset.presets[index];
                            final selected = item.mood == _selectedMood;
                            return _MoodChip(
                              icon: item.icon,
                              label: _moodLabel(s, item.mood),
                              selected: selected,
                              accent: item.colors.first,
                              onTap: () {
                                final prev = _selectedMood;
                                setState(() => _selectedMood = item.mood);
                                if (item.mood != prev &&
                                    (snap.isPlaying || _activeWaveMood != null)) {
                                  unawaited(_onPlayPressed(forceRestart: true));
                                }
                              },
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _HeroActionPill extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  const _HeroActionPill({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
      onTap: onTap,
      child: VibeGlassPanel(
        borderRadius: BorderRadius.circular(999),
        blur: 12,
        padding: EdgeInsets.symmetric(
          horizontal: label.isEmpty ? 9 : 12,
          vertical: 6,
        ),
        tint: Colors.black.withValues(alpha: 0.28),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: Colors.white),
            if (label.isNotEmpty) ...[
              const SizedBox(width: 6),
              Text(
                label,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ],
        ),
      ),
      ),
    );
  }
}

class _MoodChip extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool selected;
  final Color accent;
  final VoidCallback onTap;

  const _MoodChip({
    required this.icon,
    required this.label,
    required this.selected,
    required this.accent,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(999),
          color: selected
              ? accent.withValues(alpha: 0.26)
              : Colors.white.withValues(alpha: 0.08),
          border: Border.all(
            color: selected
                ? accent.withValues(alpha: 0.85)
                : Colors.white.withValues(alpha: 0.14),
            width: 1,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 14,
              color: selected ? accent : Colors.white70,
            ),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                color: selected ? Colors.white : Colors.white70,
                fontSize: 12.5,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
      ),
    );
  }
}
