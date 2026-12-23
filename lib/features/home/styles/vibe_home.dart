import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:silky_scroll/silky_scroll.dart';

import '../../../core/l10n/app_strings.dart';
import '../../../core/models/models.dart';
import '../../../core/theme/vibe_theme.dart';
import '../../wave/widgets/my_wave_hero.dart';
import '../home_controller.dart';
import '../widgets/home_header.dart';
import '../widgets/home_sections.dart';
import '../widgets/shelf_cards.dart';

const _gap = SizedBox(height: 28);

/// Flagship Home screen ("Яндекс Музыка × Liquid Glass"): greeting + quick
/// glass search bar, live FFT-reactive "Моя волна" hero, and recommendation shelves.
class VibeHomeView extends StatelessWidget {
  final HomeController controller;
  final List<Track> recent;
  final void Function(int) onNavigate;

  const VibeHomeView({
    super.key,
    required this.controller,
    required this.recent,
    required this.onNavigate,
  });

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isMobile = MediaQuery.sizeOf(context).width < 700;

    return RefreshIndicator(
      onRefresh: () => controller.refresh(force: true),
      child: ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          final c = controller;
          final loggedOut = !c.personal;

          return SilkyScroll(
            builder: (context, scrollController, physics, _) =>
                CustomScrollView(
              controller: scrollController,
              cacheExtent: 400,
              physics: AlwaysScrollableScrollPhysics(parent: physics),
              slivers: [
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(
                    isMobile ? 16 : 24,
                    isMobile ? 12 : 18,
                    isMobile ? 16 : 24,
                    112,
                  ),
                  sliver: SliverList(
                    delegate: SliverChildListDelegate([
                      // Greeting + frosted quick-search pill
                      Row(
                        children: [
                          const Expanded(child: HomeHeader()),
                          if (!isMobile) ...[
                            const SizedBox(width: 16),
                            GestureDetector(
                              onTap: () => onNavigate(3),
                              child: VibeGlassPanel(
                                borderRadius: BorderRadius.circular(999),
                                blur: 16,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                  vertical: 10,
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.search_rounded,
                                      size: 18,
                                      color: isDark
                                          ? Colors.white70
                                          : Colors.black54,
                                    ),
                                    const SizedBox(width: 8),
                                    Text(
                                      s.searchHint,
                                      style: TextStyle(
                                        fontSize: 13,
                                        color: isDark
                                            ? Colors.white54
                                            : Colors.black45,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 18),

                      // Centerpiece: live FFT-reactive GLSL "Моя волна"
                      MyWaveHero(
                        controller: c,
                        onNavigate: onNavigate,
                      ),
                      _gap,

                      QuickPicksSection(controller: c, recent: recent),
                      if (c.sourceEnabled) ...[
                        _gap,
                        if (loggedOut) ...[
                          ChartsSection(controller: c),
                          _gap,
                        ],
                        MadeForYouSection(controller: c),
                        _gap,
                        for (final shelf in c.because) ...[
                          TrackShelfSection(shelf: shelf, loading: false),
                          _gap,
                        ],
                        if (c.fans case final fans? when !fans.isEmpty) ...[
                          FansSection(shelf: fans, artist: c.fansArtist),
                          _gap,
                        ],
                      ],
                      RecentlyPlayedSection(recent: recent),
                      if (recent.isNotEmpty) _gap,
                      AddonCatalogSection(controller: c),
                      if (c.sourceEnabled && !loggedOut)
                        ChartsSection(controller: c),
                      TagSections(controller: c),
                      if (!c.hasAnyContent && recent.isEmpty && !c.loading)
                        _VibeEmptyState(sourceEnabled: c.sourceEnabled),
                    ]),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _VibeEmptyState extends StatelessWidget {
  final bool sourceEnabled;
  const _VibeEmptyState({required this.sourceEnabled});

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 36),
      child: Column(
        children: [
          Icon(
            Icons.auto_awesome_rounded,
            size: 56,
            color: VibeTheme.accentGold.withValues(alpha: 0.7),
          ),
          const SizedBox(height: 14),
          Text(
            s.waveNoTracksHint,
            textAlign: TextAlign.center,
            style: TextStyle(color: muted, fontSize: 14.5),
          ),
          if (!kIsWeb && !sourceEnabled) ...[
            const SizedBox(height: 6),
            Text(
              s.recSourceDisabledError,
              textAlign: TextAlign.center,
              style: TextStyle(color: muted.withValues(alpha: 0.75), fontSize: 12.5),
            ),
          ],
        ],
      ),
    );
  }
}
