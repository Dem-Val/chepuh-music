import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/recommendations/recommendation_service.dart';
import '../../core/services/addon_service.dart';
import '../../core/services/history_service.dart';
import '../../core/services/last_fm_service.dart';
import '../../core/services/listenbrainz_service.dart';
import '../../core/services/settings_service.dart';
import '../../core/theme/app_theme.dart';
import 'home_controller.dart';
import 'styles/aurora_home.dart';
import 'styles/dotify_home.dart';
import 'styles/liquid_home.dart';
import 'styles/monolith_home.dart';
import 'styles/mornye_home.dart';
import 'styles/vibe_home.dart';

/// Home: quick picks, personal mixes and shelves of recommendations, all
/// shown from the cache first and refreshed in the background.
class HomeScreen extends StatefulWidget {
  final Function(int)? onNavigate;

  const HomeScreen({super.key, this.onNavigate});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen>
    with AutomaticKeepAliveClientMixin {
  late final HomeController _controller;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _controller = HomeController(
      recs: context.read<RecommendationService>(),
      settings: context.read<SettingsService>(),
      lastFm: context.read<LastFmService>(),
      listenBrainz: context.read<ListenBrainzService>(),
      addons: context.read<AddonService>(),
      history: context.read<HistoryService>(),
    );
    // Show cached shelves right away; the refresh runs after the first frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _controller.start();
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _goTo(int tab) => widget.onNavigate?.call(tab);

  @override
  Widget build(BuildContext context) {
    super.build(context); // Required for AutomaticKeepAliveClientMixin
    final history = context.watch<HistoryService>();
    context.watch<LastFmService>();
    context.watch<ListenBrainzService>();
    final recent = history.recentlyPlayed.take(10).toList();
    final uiStyle =
        context.select<SettingsService, AppUiStyle>((s) => s.uiStyle);

    if (uiStyle == AppUiStyle.dotify) {
      return DotifyHomeView(
        controller: _controller,
        recent: recent,
        onNavigate: _goTo,
      );
    }
    if (uiStyle == AppUiStyle.aurora) {
      return AuroraHomeView(
        controller: _controller,
        recent: recent,
        onNavigate: _goTo,
      );
    }
    if (uiStyle == AppUiStyle.mornye) {
      return MornyeHomeView(
        controller: _controller,
        recent: recent,
        onNavigate: _goTo,
      );
    }
    if (uiStyle == AppUiStyle.monolith) {
      return MonolithHomeView(
        controller: _controller,
        recent: recent,
        onNavigate: _goTo,
      );
    }
    if (uiStyle == AppUiStyle.liquid) {
      return LiquidHomeView(
        controller: _controller,
        recent: recent,
        onNavigate: _goTo,
      );
    }

    return VibeHomeView(
      controller: _controller,
      recent: recent,
      onNavigate: _goTo,
    );
  }
}
