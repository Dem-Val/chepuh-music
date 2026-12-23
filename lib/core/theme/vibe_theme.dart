import 'dart:ui';

import 'package:flutter/material.dart';

/// Flagship design tokens for ChePuh Launcher ("Яндекс Музыка × Liquid Glass").
class VibeTheme {
  static const Color bgCanvas = Color(0xFF0B0B0F);
  static const Color bgSidebar = Color(0xFF0E0E15);
  static const Color bgCard = Color(0xFF161622);

  static const Color accentGold = Color(0xFFFFCC00);
  static const Color accentViolet = Color(0xFF8B5CF6);
  static const Color accentRose = Color(0xFFFF4D7D);
  static const Color accentCyan = Color(0xFF22D3EE);

  static Color glassFill(bool isDark) => isDark
      ? const Color(0xFF14141F).withValues(alpha: 0.72)
      : Colors.white.withValues(alpha: 0.78);

  static Color glassHighlight(bool isDark) => isDark
      ? Colors.white.withValues(alpha: 0.08)
      : Colors.white.withValues(alpha: 0.65);

  static Color glassBorder(bool isDark) => isDark
      ? Colors.white.withValues(alpha: 0.10)
      : Colors.black.withValues(alpha: 0.08);
}

/// Reusable frosted-glass surface with subtle specular edge highlight.
class VibeGlassPanel extends StatelessWidget {
  final Widget child;
  final BorderRadius borderRadius;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;
  final double blur;
  final bool enableBlur;
  final Color? tint;
  final Color? borderColor;
  final List<BoxShadow>? boxShadow;

  const VibeGlassPanel({
    super.key,
    required this.child,
    this.borderRadius = const BorderRadius.all(Radius.circular(20)),
    this.padding,
    this.margin,
    this.blur = 20,
    this.enableBlur = true,
    this.tint,
    this.borderColor,
    this.boxShadow,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final fill = tint ?? VibeTheme.glassFill(isDark);
    final edge = borderColor ?? VibeTheme.glassBorder(isDark);

    final inner = DecoratedBox(
      decoration: BoxDecoration(
        color: fill,
        borderRadius: borderRadius,
        border: Border.all(color: edge, width: 1),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            fill.withValues(alpha: (fill.a + 0.06).clamp(0.0, 1.0)),
            fill,
          ],
        ),
        boxShadow: boxShadow,
      ),
      child: padding != null ? Padding(padding: padding!, child: child) : child,
    );

    final clipped = ClipRRect(
      borderRadius: borderRadius,
      child: enableBlur && blur > 0
          ? BackdropFilter(
              filter: ImageFilter.blur(sigmaX: blur, sigmaY: blur),
              child: inner,
            )
          : inner,
    );

    return margin != null ? Padding(padding: margin!, child: clipped) : clipped;
  }
}

enum VibeMood {
  all,
  favourite,
  unfamiliar,
  energetic,
  calm,
  happy,
  sad,
}

class VibeMoodPreset {
  final VibeMood mood;
  final String id;
  final IconData icon;
  final List<Color> colors;

  const VibeMoodPreset({
    required this.mood,
    required this.id,
    required this.icon,
    required this.colors,
  });

  static const List<VibeMoodPreset> presets = [
    VibeMoodPreset(
      mood: VibeMood.all,
      id: 'all',
      icon: Icons.auto_awesome_rounded,
      colors: [
        Color(0xFFFFCC00),
        Color(0xFF8B5CF6),
        Color(0xFFFF4D7D),
      ],
    ),
    VibeMoodPreset(
      mood: VibeMood.favourite,
      id: 'favourite',
      icon: Icons.favorite_rounded,
      colors: [
        Color(0xFFFF4D7D),
        Color(0xFFFF9F1C),
        Color(0xFFC026D3),
      ],
    ),
    VibeMoodPreset(
      mood: VibeMood.unfamiliar,
      id: 'unfamiliar',
      icon: Icons.explore_rounded,
      colors: [
        Color(0xFF22D3EE),
        Color(0xFF6366F1),
        Color(0xFFA855F7),
      ],
    ),
    VibeMoodPreset(
      mood: VibeMood.energetic,
      id: 'energetic',
      icon: Icons.bolt_rounded,
      colors: [
        Color(0xFFFF512F),
        Color(0xFFFFCC00),
        Color(0xFFDD2476),
      ],
    ),
    VibeMoodPreset(
      mood: VibeMood.calm,
      id: 'calm',
      icon: Icons.spa_rounded,
      colors: [
        Color(0xFF0EA5E9),
        Color(0xFF2DD4BF),
        Color(0xFF4F46E5),
      ],
    ),
    VibeMoodPreset(
      mood: VibeMood.happy,
      id: 'happy',
      icon: Icons.wb_sunny_rounded,
      colors: [
        Color(0xFFFFD60A),
        Color(0xFFFF7A59),
        Color(0xFFF472B6),
      ],
    ),
    VibeMoodPreset(
      mood: VibeMood.sad,
      id: 'sad',
      icon: Icons.nightlight_round,
      colors: [
        Color(0xFF3B82F6),
        Color(0xFF6D28D9),
        Color(0xFF1E293B),
      ],
    ),
  ];

  static VibeMoodPreset forMood(VibeMood mood) =>
      presets.firstWhere((p) => p.mood == mood, orElse: () => presets.first);
}
