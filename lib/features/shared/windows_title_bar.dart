import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/services/desktop_tray_service.dart';
import '../../core/services/settings_service.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/dotify_theme.dart';
import '../../core/utils/platform_helper.dart';

/// Compact 32px submerged Windows caption bar with drag-to-move, double-click
/// maximize/restore, and native-feeling Minimize / Maximize / Close buttons.
/// In `AppUiStyle.dotify`, renders the signature floating rounded pill.
class WindowsTitleBar extends StatelessWidget {
  const WindowsTitleBar({super.key});

  @override
  Widget build(BuildContext context) {
    if (kIsWeb || !PlatformHelper.isWindows) {
      return const SizedBox.shrink();
    }
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final fg = isDark ? Colors.white70 : Colors.black87;
    final tray = context.read<DesktopTrayService>();
    final isDotify = context.select<SettingsService, bool>(
      (s) => s.uiStyle == AppUiStyle.dotify,
    );

    if (isDotify) {
      return SizedBox(
        height: 40,
        child: Row(
          children: [
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onPanStart: (_) => tray.startDragging(),
                onDoubleTap: () => tray.toggleMaximizeWindow(),
                child: const SizedBox.expand(),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(right: 10, top: 6),
              child: Container(
                height: 28,
                decoration: BoxDecoration(
                  color: isDark
                      ? DotifyTheme.bgPill.withValues(alpha: 0.92)
                      : Colors.white.withValues(alpha: 0.9),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: DotifyTheme.border(isDark)),
                ),
                clipBehavior: Clip.antiAlias,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _CaptionButton(
                      icon: Icons.remove_rounded,
                      tooltip: 'Свернуть',
                      iconSize: 15,
                      color: fg,
                      onTap: () => tray.minimizeWindow(),
                    ),
                    _CaptionButton(
                      icon: Icons.crop_square_rounded,
                      tooltip: 'Развернуть',
                      iconSize: 12.5,
                      color: fg,
                      onTap: () => tray.toggleMaximizeWindow(),
                    ),
                    _CaptionButton(
                      icon: Icons.close_rounded,
                      tooltip: 'Закрыть',
                      iconSize: 15,
                      color: fg,
                      hoverBackground: const Color(0xFFE81123),
                      hoverColor: Colors.white,
                      onTap: () => tray.closeWindow(),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      );
    }

    return SizedBox(
      height: 32,
      child: Row(
        children: [
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onPanStart: (_) => tray.startDragging(),
              onDoubleTap: () => tray.toggleMaximizeWindow(),
              child: const SizedBox.expand(),
            ),
          ),
          _CaptionButton(
            icon: Icons.remove_rounded,
            tooltip: 'Minimize',
            color: fg,
            onTap: () => tray.minimizeWindow(),
          ),
          _CaptionButton(
            icon: Icons.crop_square_rounded,
            tooltip: 'Maximize',
            iconSize: 14,
            color: fg,
            onTap: () => tray.toggleMaximizeWindow(),
          ),
          _CaptionButton(
            icon: Icons.close_rounded,
            tooltip: 'Close',
            color: fg,
            hoverBackground: const Color(0xFFE81123),
            hoverColor: Colors.white,
            onTap: () => tray.closeWindow(),
          ),
        ],
      ),
    );
  }
}

class _CaptionButton extends StatefulWidget {
  final IconData icon;
  final String tooltip;
  final Color color;
  final Color? hoverBackground;
  final Color? hoverColor;
  final double iconSize;
  final VoidCallback onTap;

  const _CaptionButton({
    required this.icon,
    required this.tooltip,
    required this.color,
    required this.onTap,
    this.hoverBackground,
    this.hoverColor,
    this.iconSize = 16,
  });

  @override
  State<_CaptionButton> createState() => _CaptionButtonState();
}

class _CaptionButtonState extends State<_CaptionButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = _hovered
        ? (widget.hoverBackground ??
            (isDark
                ? Colors.white.withValues(alpha: 0.08)
                : Colors.black.withValues(alpha: 0.06)))
        : Colors.transparent;
    final fg =
        (_hovered && widget.hoverColor != null) ? widget.hoverColor! : widget.color;

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: Container(
          width: 44,
          height: 32,
          color: bg,
          alignment: Alignment.center,
          child: Icon(widget.icon, size: widget.iconSize, color: fg),
        ),
      ),
    );
  }
}

