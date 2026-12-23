import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/l10n/app_strings.dart';
import '../../../core/models/models.dart';
import '../../../core/services/audio_player_service.dart';
import '../../../core/services/history_service.dart';
import '../../../core/services/my_wave_engine.dart';
import '../../../core/services/settings_service.dart';
import '../../../core/services/taste_profile_service.dart';
import '../../../core/theme/dotify_theme.dart';
import '../../../core/theme/vibe_theme.dart';
import '../../../core/utils/app_toast.dart';
import '../../import/playlist_import_dialog.dart';
import '../../player/visualizer_screen.dart';
import '../../shared/artist_navigation.dart';
import '../../shared/track_menu.dart';
import '../../shared/universal_image.dart';
import '../../wave/widgets/dotify_wave_canvas.dart';
import '../home_controller.dart';

/// Flagship Dotify-inspired OLED home screen on pure `#000000` canvas with
/// soft winter-panelka purple glow accents, halftone LED dot-matrix wave orb,
/// solid white `[ ▶ Слушать ]` CTA, 4 halftone mix cards (including
/// "Вкус по этому треку"), and a dense 4-column `Недавние >` grid.
class DotifyHomeView extends StatefulWidget {
  final HomeController controller;
  final List<Track> recent;
  final void Function(int tabIndex) onNavigate;

  const DotifyHomeView({
    super.key,
    required this.controller,
    required this.recent,
    required this.onNavigate,
  });

  @override
  State<DotifyHomeView> createState() => _DotifyHomeViewState();
}

class _DotifyHomeViewState extends State<DotifyHomeView> {
  VibeMood _selectedMood = VibeMood.all;
  bool _starting = false;

  String _greeting() {
    final h = DateTime.now().hour;
    if (h >= 5 && h < 12) return 'Доброе утро, это для вас';
    if (h >= 12 && h < 18) return 'Добрый день, это для вас';
    if (h >= 18 && h < 23) return 'Добрый вечер, это для вас';
    return 'Доброй ночи, это для вас';
  }

  String _moodLabel(AppStrings s, VibeMood mood) => switch (mood) {
        VibeMood.all => s.waveModeAll,
        VibeMood.favourite => s.waveModeFavourite,
        VibeMood.unfamiliar => s.waveModeUnfamiliar,
        VibeMood.energetic => s.waveModeEnergetic,
        VibeMood.calm => s.waveModeCalm,
        VibeMood.happy => s.waveModeHappy,
        VibeMood.sad => s.waveModeSad,
      };

  Future<void> _startWave(VibeMood mood) async {
    if (_starting) return;
    setState(() {
      _selectedMood = mood;
      _starting = true;
    });
    final player = context.read<AudioPlayerService>();
    final engine = context.read<MyWaveEngine>();
    final s = AppStrings.of(context);
    try {
      engine.setMood(mood);
      final c = widget.controller;
      final fallbackPool = <Track>[
        ...c.mix.playable,
        ...c.recommended.playable,
        ...c.charts.playable,
        ...c.catalogTracks,
      ];
      final pool = await engine.generateBatch(
        fallbackPool: fallbackPool,
        targetCount: 24,
      );
      if (pool.isEmpty) {
        if (mounted) AppToast.show(context, s.waveLoadFailedHint, isError: true);
        return;
      }
      await player.playWave(pool);
    } catch (_) {
      if (mounted) AppToast.show(context, s.waveLoadFailedHint, isError: true);
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  Future<void> _startTrackWave(Track? seed) async {
    if (_starting) return;
    if (seed == null) {
      await _startWave(VibeMood.all);
      return;
    }
    setState(() => _starting = true);
    final player = context.read<AudioPlayerService>();
    final s = AppStrings.of(context);
    try {
      final count = await player.startWaveForTrack(seed);
      if (count == 0 && mounted) {
        AppToast.show(context, s.waveLoadFailedHint, isError: true);
      }
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  String _fmtDuration(int? seconds) {
    if (seconds == null || seconds <= 0) return '';
    final m = seconds ~/ 60;
    final s = seconds % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final isDark = context.select<SettingsService, bool>((st) => st.isDarkMode);
    final playerSnap = context.select<AudioPlayerService,
        ({Track? track, bool isPlaying, bool isWave})>(
      (p) => (
        track: p.currentTrack,
        isPlaying: p.isPlaying,
        isWave: p.isWaveSessionActive,
      ),
    );
    final seedCount = context.select<TasteProfileService, int>((t) => t.seedCount);
    final allRecent = context.select<HistoryService, List<Track>>(
      (h) => h.recentlyPlayed,
    );
    final recentItems = allRecent.take(16).toList();
    final tasteSeed = playerSnap.track ?? (recentItems.isNotEmpty ? recentItems.first : null);
    final bg = DotifyTheme.scaffoldBackground(isDark);
    final fg = isDark ? Colors.white : Colors.black;
    final muted = isDark ? DotifyTheme.inkSecondary : Colors.black54;

    return Container(
      color: bg,
      child: Stack(
        children: [
          // Subtle purple twilight spotlight at top center echoing frog avatar
          if (isDark)
            Positioned(
              top: -120,
              left: 0,
              right: 0,
              height: 440,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: RadialGradient(
                      center: const Alignment(0, -0.3),
                      radius: 0.9,
                      colors: [
                        DotifyTheme.purpleDeep.withValues(alpha: 0.24),
                        DotifyTheme.purpleGlow.withValues(alpha: 0.06),
                        Colors.transparent,
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ListenableBuilder(
            listenable: widget.controller,
            builder: (context, _) {
              final width = MediaQuery.sizeOf(context).width;
              final hPad = width < 700 ? 16.0 : 28.0;
              final recentCols = width >= 1200
                  ? 4
                  : width >= 860
                      ? 3
                      : width >= 540
                          ? 2
                          : 1;

              return CustomScrollView(
                slivers: [
                  // Top Dotify Wave Hero
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(hPad, 18, hPad, 22),
                      child: _buildHero(
                        s: s,
                        isDark: isDark,
                        fg: fg,
                        muted: muted,
                        isPlaying: playerSnap.isPlaying,
                        isWave: playerSnap.isWave,
                        currentTrack: playerSnap.track,
                        seedCount: seedCount,
                      ),
                    ),
                  ),

                  // 4 Halftone Mix Cards Row
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.symmetric(horizontal: hPad),
                      child: _buildMixCardsRow(
                        context: context,
                        isDark: isDark,
                        tasteSeed: tasteSeed,
                      ),
                    ),
                  ),

                  // Dense 4-Column Recent > Grid
                  if (recentItems.isNotEmpty) ...[
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(hPad, 28, hPad, 12),
                        child: Row(
                          children: [
                            Text(
                              'Недавние',
                              style: TextStyle(
                                color: fg,
                                fontSize: 20,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.4,
                              ),
                            ),
                            const SizedBox(width: 4),
                            Icon(Icons.chevron_right_rounded, color: muted, size: 22),
                            const Spacer(),
                            Text(
                              '${allRecent.length} треков',
                              style: TextStyle(color: muted, fontSize: 12),
                            ),
                          ],
                        ),
                      ),
                    ),
                    SliverPadding(
                      padding: EdgeInsets.symmetric(horizontal: hPad),
                      sliver: SliverGrid(
                        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: recentCols,
                          mainAxisSpacing: 8,
                          crossAxisSpacing: 10,
                          mainAxisExtent: 64,
                        ),
                        delegate: SliverChildBuilderDelegate(
                          (ctx, i) {
                            final t = recentItems[i];
                            return _DotifyRecentTile(
                              track: t,
                              durationText: _fmtDuration(t.duration),
                              isDark: isDark,
                              onTap: () => context
                                  .read<AudioPlayerService>()
                                  .playAll(recentItems, startIndex: i),
                            );
                          },
                          childCount: recentItems.length,
                        ),
                      ),
                    ),
                  ],

                  // Recommended Tracks Shelf from HomeController
                  if (widget.controller.recommended.playable.isNotEmpty) ...[
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(hPad, 30, hPad, 12),
                        child: Text(
                          'Подборки для тебя',
                          style: TextStyle(
                            color: fg,
                            fontSize: 20,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.4,
                          ),
                        ),
                      ),
                    ),
                    SliverToBoxAdapter(
                      child: SizedBox(
                        height: 214,
                        child: ListView.separated(
                          padding: EdgeInsets.symmetric(horizontal: hPad),
                          scrollDirection: Axis.horizontal,
                          itemCount: math.min(
                            18,
                            widget.controller.recommended.playable.length,
                          ),
                          separatorBuilder: (_, __) => const SizedBox(width: 12),
                          itemBuilder: (ctx, i) {
                            final list = widget.controller.recommended.playable;
                            final track = list[i];
                            return _DotifyShelfCard(
                              track: track,
                              isDark: isDark,
                              onTap: () => context
                                  .read<AudioPlayerService>()
                                  .playAll(list, startIndex: i),
                            );
                          },
                        ),
                      ),
                    ),
                  ],

                  // Trending / Charts Shelf
                  if (widget.controller.charts.playable.isNotEmpty) ...[
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(hPad, 28, hPad, 12),
                        child: Text(
                          'Популярное сейчас',
                          style: TextStyle(
                            color: fg,
                            fontSize: 20,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.4,
                          ),
                        ),
                      ),
                    ),
                    SliverToBoxAdapter(
                      child: SizedBox(
                        height: 214,
                        child: ListView.separated(
                          padding: EdgeInsets.symmetric(horizontal: hPad),
                          scrollDirection: Axis.horizontal,
                          itemCount: math.min(
                            18,
                            widget.controller.charts.playable.length,
                          ),
                          separatorBuilder: (_, __) => const SizedBox(width: 12),
                          itemBuilder: (ctx, i) {
                            final list = widget.controller.charts.playable;
                            final track = list[i];
                            return _DotifyShelfCard(
                              track: track,
                              isDark: isDark,
                              onTap: () => context
                                  .read<AudioPlayerService>()
                                  .playAll(list, startIndex: i),
                            );
                          },
                        ),
                      ),
                    ),
                  ],

                  const SliverToBoxAdapter(child: SizedBox(height: 112)),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildHero({
    required AppStrings s,
    required bool isDark,
    required Color fg,
    required Color muted,
    required bool isPlaying,
    required bool isWave,
    required Track? currentTrack,
    required int seedCount,
  }) {
    final isWide = MediaQuery.sizeOf(context).width >= 780;
    return Container(
      height: isWide ? 290 : 264,
      decoration: BoxDecoration(
        color: isDark ? DotifyTheme.bgOled : const Color(0xFF0A0A10),
        borderRadius: BorderRadius.circular(28),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.08),
          width: 1,
        ),
        boxShadow: [
          BoxShadow(
            color: DotifyTheme.purpleDeep.withValues(alpha: 0.18),
            blurRadius: 48,
            spreadRadius: -12,
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: [
          const DotifyWaveCanvas(
            accentColor: DotifyTheme.purpleSoft,
            reactToAudio: true,
          ),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.black.withValues(alpha: 0.18),
                  Colors.black.withValues(alpha: 0.25),
                  Colors.black.withValues(alpha: 0.72),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(26, 20, 26, 18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Top pills
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 11,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.12),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 7,
                            height: 7,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: isPlaying && isWave
                                  ? DotifyTheme.purpleSoft
                                  : Colors.white54,
                            ),
                          ),
                          const SizedBox(width: 7),
                          const Text(
                            'МОЯ ВОЛНА',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 10.5,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 1.3,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Spacer(),
                    _PillActionButton(
                      icon: Icons.graphic_eq_rounded,
                      label: isWide ? 'Визуалайзер' : '',
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const VisualizerScreen(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    _PillActionButton(
                      icon: Icons.file_download_outlined,
                      label: isWide ? s.importLabel : '',
                      onTap: () => PlaylistImportDialog.show(context),
                    ),
                  ],
                ),
                const Spacer(),
                // Center-left hero title + solid white Listen CTA
                Text(
                  _greeting(),
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: isWide ? 36 : 26,
                    fontWeight: FontWeight.w900,
                    letterSpacing: -1.0,
                    height: 1.05,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  currentTrack != null
                      ? '${currentTrack.title} — ${currentTrack.artist}'
                      : (seedCount > 0
                          ? s.waveTunedToN(seedCount)
                          : 'Персональный поток ChePuh Music'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.72),
                    fontSize: 13.5,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    // Solid white Dotify CTA
                    MouseRegion(
                      cursor: SystemMouseCursors.click,
                      child: GestureDetector(
                        onTap: () {
                          final player = context.read<AudioPlayerService>();
                          if (isWave && currentTrack != null) {
                            player.togglePlayPause();
                          } else {
                            unawaited(_startWave(_selectedMood));
                          }
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 22,
                            vertical: 11,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(999),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.white.withValues(alpha: 0.20),
                                blurRadius: 20,
                                spreadRadius: -2,
                              ),
                            ],
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (_starting)
                                const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.black,
                                  ),
                                )
                              else
                                Icon(
                                  (isWave && isPlaying)
                                      ? Icons.pause_rounded
                                      : Icons.play_arrow_rounded,
                                  color: Colors.black,
                                  size: 20,
                                ),
                              const SizedBox(width: 6),
                              Text(
                                (isWave && isPlaying) ? 'Пауза' : 'Слушать',
                                style: const TextStyle(
                                  color: Colors.black,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: SizedBox(
                        height: 34,
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          itemCount: VibeMoodPreset.presets.length,
                          separatorBuilder: (_, __) => const SizedBox(width: 7),
                          itemBuilder: (_, i) {
                            final item = VibeMoodPreset.presets[i];
                            final selected = item.mood == _selectedMood;
                            return MouseRegion(
                              cursor: SystemMouseCursors.click,
                              child: GestureDetector(
                                onTap: () => unawaited(_startWave(item.mood)),
                                child: AnimatedContainer(
                                  duration: const Duration(milliseconds: 200),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 13,
                                    vertical: 7,
                                  ),
                                  decoration: BoxDecoration(
                                    color: selected
                                        ? Colors.white.withValues(alpha: 0.20)
                                        : Colors.white.withValues(alpha: 0.07),
                                    borderRadius: BorderRadius.circular(999),
                                    border: Border.all(
                                      color: selected
                                          ? Colors.white.withValues(alpha: 0.55)
                                          : Colors.white.withValues(alpha: 0.12),
                                    ),
                                  ),
                                  child: Text(
                                    _moodLabel(s, item.mood),
                                    style: TextStyle(
                                      color: selected
                                          ? Colors.white
                                          : Colors.white70,
                                      fontSize: 12,
                                      fontWeight: selected
                                          ? FontWeight.w700
                                          : FontWeight.w500,
                                    ),
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMixCardsRow({
    required BuildContext context,
    required bool isDark,
    required Track? tasteSeed,
  }) {
    final cards = [
      (
        title: 'Для тебя',
        subtitle: 'Микс по твоему вкусу',
        icon: Icons.auto_awesome_rounded,
        tint: DotifyTheme.purpleGlow,
        onTap: () => unawaited(_startWave(VibeMood.all)),
      ),
      (
        title: 'Открытия',
        subtitle: 'Новые треки без повторов',
        icon: Icons.explore_rounded,
        tint: const Color(0xFF38BDF8),
        onTap: () => unawaited(_startWave(VibeMood.unfamiliar)),
      ),
      (
        title: 'Новые имена',
        subtitle: 'Незнакомые исполнители',
        icon: Icons.bolt_rounded,
        tint: const Color(0xFF34D399),
        onTap: () => unawaited(_startWave(VibeMood.energetic)),
      ),
      (
        title: 'Вкус по треку',
        subtitle: tasteSeed != null ? tasteSeed.title : 'Запусти любой трек',
        icon: Icons.graphic_eq_rounded,
        tint: const Color(0xFFF472B6),
        onTap: () => unawaited(_startTrackWave(tasteSeed)),
      ),
    ];

    return LayoutBuilder(
      builder: (_, constraints) {
        final cols = constraints.maxWidth >= 900
            ? 4
            : constraints.maxWidth >= 520
                ? 2
                : 1;
        final spacing = 12.0;
        final itemW =
            (constraints.maxWidth - spacing * (cols - 1)) / cols;
        return Wrap(
          spacing: spacing,
          runSpacing: spacing,
          children: [
            for (final c in cards)
              SizedBox(
                width: itemW,
                child: _HalftoneMixCard(
                  title: c.title,
                  subtitle: c.subtitle,
                  icon: c.icon,
                  tint: c.tint,
                  isDark: isDark,
                  onTap: c.onTap,
                ),
              ),
          ],
        );
      },
    );
  }
}

class _PillActionButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  const _PillActionButton({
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
        child: Container(
          padding: EdgeInsets.symmetric(
            horizontal: label.isEmpty ? 10 : 13,
            vertical: 7,
          ),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
          ),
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

class _HalftoneMixCard extends StatefulWidget {
  final String title;
  final String subtitle;
  final IconData icon;
  final Color tint;
  final bool isDark;
  final VoidCallback onTap;

  const _HalftoneMixCard({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.tint,
    required this.isDark,
    required this.onTap,
  });

  @override
  State<_HalftoneMixCard> createState() => _HalftoneMixCardState();
}

class _HalftoneMixCardState extends State<_HalftoneMixCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          height: 112,
          decoration: BoxDecoration(
            color: widget.isDark ? DotifyTheme.bgSurface : Colors.white,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: _hovered
                  ? widget.tint.withValues(alpha: 0.55)
                  : DotifyTheme.border(widget.isDark),
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: Stack(
            children: [
              // Halftone dots pattern backdrop
              Positioned.fill(
                child: CustomPaint(
                  painter: _HalftoneDotsPainter(
                    color: widget.tint.withValues(alpha: _hovered ? 0.34 : 0.20),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 34,
                          height: 34,
                          decoration: BoxDecoration(
                            color: widget.tint.withValues(alpha: 0.18),
                            borderRadius: BorderRadius.circular(11),
                          ),
                          child: Icon(widget.icon, size: 18, color: widget.tint),
                        ),
                        const Spacer(),
                        AnimatedOpacity(
                          opacity: _hovered ? 1.0 : 0.55,
                          duration: const Duration(milliseconds: 180),
                          child: Container(
                            width: 30,
                            height: 30,
                            decoration: const BoxDecoration(
                              color: Colors.white,
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(
                              Icons.play_arrow_rounded,
                              size: 18,
                              color: Colors.black,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const Spacer(),
                    Text(
                      widget.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: widget.isDark ? Colors.white : Colors.black,
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      widget.subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: widget.isDark
                            ? DotifyTheme.inkSecondary
                            : Colors.black54,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _HalftoneDotsPainter extends CustomPainter {
  final Color color;
  const _HalftoneDotsPainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    const step = 12.0;
    for (var y = step / 2; y < size.height; y += step) {
      for (var x = size.width * 0.42; x < size.width; x += step) {
        final fadeX = ((x - size.width * 0.42) / (size.width * 0.58)).clamp(0.0, 1.0);
        final fadeY = 1.0 - (y / size.height).clamp(0.0, 1.0) * 0.45;
        final r = 0.8 + fadeX * fadeY * 2.2;
        canvas.drawCircle(Offset(x, y), r, paint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _HalftoneDotsPainter oldDelegate) =>
      oldDelegate.color != color;
}

class _DotifyRecentTile extends StatefulWidget {
  final Track track;
  final String durationText;
  final bool isDark;
  final VoidCallback onTap;

  const _DotifyRecentTile({
    required this.track,
    required this.durationText,
    required this.isDark,
    required this.onTap,
  });

  @override
  State<_DotifyRecentTile> createState() => _DotifyRecentTileState();
}

class _DotifyRecentTileState extends State<_DotifyRecentTile> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final fg = widget.isDark ? Colors.white : Colors.black;
    final muted = widget.isDark ? DotifyTheme.inkSecondary : Colors.black54;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          decoration: BoxDecoration(
            color: _hovered
                ? (widget.isDark
                    ? DotifyTheme.bgSurfaceHover
                    : const Color(0xFFEBEBF0))
                : (widget.isDark ? DotifyTheme.bgSurface : Colors.white),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: _hovered
                  ? DotifyTheme.borderHover
                  : DotifyTheme.border(widget.isDark),
            ),
          ),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(9),
                child: widget.track.displayImage.isNotEmpty
                    ? AppArtworkImage(
                        imageUrl: widget.track.displayImage,
                        width: 48,
                        height: 48,
                        fit: BoxFit.cover,
                        memCacheWidth: 96,
                      )
                    : Container(
                        width: 48,
                        height: 48,
                        color: const Color(0xFF1F1F28),
                        child: const Icon(
                          Icons.music_note_rounded,
                          color: Colors.white38,
                          size: 20,
                        ),
                      ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ShaderMask(
                      shaderCallback: (bounds) => const LinearGradient(
                        stops: [0.0, 0.82, 1.0],
                        colors: [Colors.white, Colors.white, Colors.transparent],
                      ).createShader(bounds),
                      blendMode: BlendMode.dstIn,
                      child: Text(
                        widget.track.title,
                        maxLines: 1,
                        softWrap: false,
                        style: TextStyle(
                          color: fg,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    const SizedBox(height: 2),
                    ClickableArtistText(
                      widget.track.artist,
                      preferredAddonId: widget.track.addonId,
                      maxLines: 1,
                      style: TextStyle(color: muted, fontSize: 11.5),
                    ),
                  ],
                ),
              ),
              if (widget.durationText.isNotEmpty && !_hovered)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.07),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    widget.durationText,
                    style: TextStyle(color: muted, fontSize: 10.5),
                  ),
                )
              else if (_hovered)
                TrackMenuButton(
                  track: widget.track,
                  icon: Icon(Icons.more_horiz_rounded, size: 18, color: muted),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DotifyShelfCard extends StatefulWidget {
  final Track track;
  final bool isDark;
  final VoidCallback onTap;

  const _DotifyShelfCard({
    required this.track,
    required this.isDark,
    required this.onTap,
  });

  @override
  State<_DotifyShelfCard> createState() => _DotifyShelfCardState();
}

class _DotifyShelfCardState extends State<_DotifyShelfCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: SizedBox(
          width: 156,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Stack(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(16),
                    child: widget.track.displayImage.isNotEmpty
                        ? AppArtworkImage(
                            imageUrl: widget.track.displayImage,
                            width: 156,
                            height: 156,
                            fit: BoxFit.cover,
                            memCacheWidth: 320,
                          )
                        : Container(
                            width: 156,
                            height: 156,
                            color: const Color(0xFF16161D),
                            child: const Icon(
                              Icons.music_note_rounded,
                              color: Colors.white30,
                              size: 40,
                            ),
                          ),
                  ),
                  if (_hovered)
                    Positioned(
                      right: 10,
                      bottom: 10,
                      child: Container(
                        width: 36,
                        height: 36,
                        decoration: const BoxDecoration(
                          color: Colors.white,
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.play_arrow_rounded,
                          color: Colors.black,
                          size: 22,
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                widget.track.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: widget.isDark ? Colors.white : Colors.black,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
              ClickableArtistText(
                widget.track.artist,
                preferredAddonId: widget.track.addonId,
                maxLines: 1,
                style: TextStyle(
                  color: widget.isDark
                      ? DotifyTheme.inkSecondary
                      : Colors.black54,
                  fontSize: 12,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
