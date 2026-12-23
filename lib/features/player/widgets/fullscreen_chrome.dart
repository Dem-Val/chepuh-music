import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:window_manager/window_manager.dart';

import '../../../core/services/artwork_palette_service.dart';
import '../../../core/services/audio_player_service.dart';
import '../../../core/services/settings_service.dart';
import '../../../core/utils/device_spec.dart';
import '../../../core/utils/platform_helper.dart';
import '../../shared/universal_image.dart';

/// Shared keyboard shortcut & Zen/OS-Fullscreen scope for all desktop
/// fullscreen players:
/// - `Space`: Play / Pause
/// - `ArrowRight`: Next track
/// - `ArrowLeft`: Previous track
/// - `Z`: Toggle Zen Mode (hides side chrome/controls)
/// - `F`: Toggle OS Fullscreen (desktop only)
/// - `Escape`: Exit Zen -> exit OS Fullscreen -> pop player
class FullscreenShortcutScope extends StatefulWidget {
  final Widget Function(
    BuildContext context,
    bool zenMode,
    VoidCallback toggleZen,
    VoidCallback toggleOsFullscreen,
  )? builder;
  final Widget? child;

  const FullscreenShortcutScope({
    super.key,
    this.builder,
    this.child,
  }) : assert(builder != null || child != null);

  @override
  State<FullscreenShortcutScope> createState() =>
      _FullscreenShortcutScopeState();
}

class _FullscreenShortcutScopeState extends State<FullscreenShortcutScope> {
  bool _zenMode = false;

  bool get _isDesktop =>
      !kIsWeb &&
      (PlatformHelper.isWindows ||
          PlatformHelper.isLinux ||
          PlatformHelper.isMacOS);

  void _toggleZen() {
    if (!mounted) return;
    setState(() => _zenMode = !_zenMode);
  }

  Future<void> _toggleOsFullscreen() async {
    if (!_isDesktop) return;
    try {
      final isFs = await windowManager.isFullScreen();
      await windowManager.setFullScreen(!isFs);
    } catch (_) {}
  }

  Future<void> _handleEscape() async {
    if (_zenMode) {
      setState(() => _zenMode = false);
      return;
    }
    if (_isDesktop) {
      try {
        final isFs = await windowManager.isFullScreen();
        if (isFs) {
          await windowManager.setFullScreen(false);
          return;
        }
      } catch (_) {}
    }
    if (mounted && Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final content = widget.builder != null
        ? widget.builder!(context, _zenMode, _toggleZen, _toggleOsFullscreen)
        : widget.child!;

    return Focus(
      autofocus: !DeviceSpec.isTv,
      canRequestFocus: !DeviceSpec.isTv,
      onKeyEvent: (node, event) {
        if (event is! KeyDownEvent) return KeyEventResult.ignored;
        final primaryWidget =
            FocusManager.instance.primaryFocus?.context?.widget;
        if (primaryWidget is EditableText) return KeyEventResult.ignored;

        final player = context.read<AudioPlayerService>();
        if (DeviceSpec.isTv) {
          switch (event.logicalKey) {
            case LogicalKeyboardKey.mediaPlayPause:
              player.togglePlayPause();
              return KeyEventResult.handled;
            case LogicalKeyboardKey.mediaTrackNext:
              player.nextTrack();
              return KeyEventResult.handled;
            case LogicalKeyboardKey.mediaTrackPrevious:
              player.previousTrack();
              return KeyEventResult.handled;
            case LogicalKeyboardKey.escape:
              if (mounted && Navigator.of(context).canPop()) {
                Navigator.of(context).pop();
              }
              return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        }

        switch (event.logicalKey) {
          case LogicalKeyboardKey.space:
            player.togglePlayPause();
            return KeyEventResult.handled;
          case LogicalKeyboardKey.arrowRight:
            player.nextTrack();
            return KeyEventResult.handled;
          case LogicalKeyboardKey.arrowLeft:
            player.previousTrack();
            return KeyEventResult.handled;
          case LogicalKeyboardKey.keyZ:
            _toggleZen();
            return KeyEventResult.handled;
          case LogicalKeyboardKey.keyF:
            _toggleOsFullscreen();
            return KeyEventResult.handled;
          case LogicalKeyboardKey.escape:
            _handleEscape();
            return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: content,
    );
  }
}

/// Smoothly crossfading cover backdrop with BetterPlayer-style
/// 90th-percentile luminance Auto-Blackout and end-of-track visual dim.
class SmoothArtworkBackdrop extends StatefulWidget {
  final String imageUrl;
  final int memCacheWidth;
  final BoxFit fit;

  const SmoothArtworkBackdrop({
    super.key,
    required this.imageUrl,
    this.memCacheWidth = 96,
    this.fit = BoxFit.cover,
  });

  @override
  State<SmoothArtworkBackdrop> createState() => _SmoothArtworkBackdropState();
}

class _SmoothArtworkBackdropState extends State<SmoothArtworkBackdrop> {
  double _blackoutFactor = 1.0;
  String? _loadedUrl;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _maybeLoadBlackout();
  }

  @override
  void didUpdateWidget(SmoothArtworkBackdrop oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.imageUrl != widget.imageUrl) {
      _maybeLoadBlackout();
    }
  }

  Future<void> _maybeLoadBlackout() async {
    final url = widget.imageUrl;
    if (url.isEmpty || url == _loadedUrl) return;
    _loadedUrl = url;
    try {
      final factor =
          await context.read<ArtworkPaletteService>().blackoutFactorFor(url);
      if (!mounted || widget.imageUrl != url) return;
      if ((factor - _blackoutFactor).abs() > 0.01) {
        setState(() => _blackoutFactor = factor);
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final autoBlackout = context.select<SettingsService, bool>(
      (s) => s.autoBlackoutEnabled,
    );
    final fadeNotifier = context.read<AudioPlayerService>().endFadeProgressNotifier;
    final scrimAlpha = autoBlackout ? (1.0 - _blackoutFactor).clamp(0.0, 0.60) : 0.0;

    return Stack(
      fit: StackFit.expand,
      children: [
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 520),
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          child: widget.imageUrl.isNotEmpty
              ? AppArtworkImage(
                  key: ValueKey<String>(widget.imageUrl),
                  imageUrl: widget.imageUrl,
                  fit: widget.fit,
                  width: double.infinity,
                  height: double.infinity,
                  memCacheWidth: widget.memCacheWidth,
                )
              : const SizedBox.expand(key: ValueKey<String>('__empty__')),
        ),
        ValueListenableBuilder<double>(
          valueListenable: fadeNotifier,
          builder: (_, fadeProgress, __) {
            final totalDim = (scrimAlpha + fadeProgress * 0.24).clamp(0.0, 0.78);
            return AnimatedContainer(
              duration: const Duration(milliseconds: 350),
              color: Colors.black.withValues(alpha: totalDim),
            );
          },
        ),
      ],
    );
  }
}

/// Smooth fade + gentle scale switcher for primary track cover artwork.
class SmoothCoverSwitcher extends StatelessWidget {
  final String trackKey;
  final Widget child;
  final Duration duration;

  const SmoothCoverSwitcher({
    super.key,
    required this.trackKey,
    required this.child,
    this.duration = const Duration(milliseconds: 380),
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: duration,
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      transitionBuilder: (child, anim) => FadeTransition(
        opacity: anim,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.96, end: 1.0).animate(anim),
          child: child,
        ),
      ),
      child: KeyedSubtree(
        key: ValueKey<String>(trackKey),
        child: child,
      ),
    );
  }
}
