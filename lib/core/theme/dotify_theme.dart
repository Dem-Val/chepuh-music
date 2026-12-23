import 'package:flutter/material.dart';

/// Flagship Dotify-inspired OLED dark theme with soft purple twilight accents
/// harmonizing with the ChePuh Music winter panelka frog avatar.
class DotifyTheme {
  static const Color bgOled = Color(0xFF000000);
  static const Color bgRail = Color(0xFF050507);
  static const Color bgSurface = Color(0xFF0E0E12);
  static const Color bgSurfaceHover = Color(0xFF17171E);
  static const Color bgPill = Color(0xFF14141A);

  /// Soft winter-panelka purple glow accents.
  static const Color purpleGlow = Color(0xFFA855F7);
  static const Color purpleDeep = Color(0xFF6D28D9);
  static const Color purpleSoft = Color(0xFFC084FC);

  static const Color inkPrimary = Color(0xFFFFFFFF);
  static const Color inkSecondary = Color(0xFFA1A1AA);
  static const Color inkMuted = Color(0xFF6B6B75);

  static const Color borderHairline = Color(0x18FFFFFF);
  static const Color borderHover = Color(0x30FFFFFF);

  static Color scaffoldBackground(bool isDark) =>
      isDark ? bgOled : const Color(0xFFF5F5F7);

  static Color sidebarBackground(bool isDark) =>
      isDark ? bgRail : const Color(0xFFECECF0);

  static Color cardBackground(bool isDark) =>
      isDark ? bgSurface : const Color(0xFFFFFFFF);

  static Color border(bool isDark) =>
      isDark ? borderHairline : const Color(0x14000000);

  static ThemeData buildTheme({
    required bool isDark,
    required Color accent,
    String? fontFamily,
  }) {
    final bg = scaffoldBackground(isDark);
    final surface = cardBackground(isDark);
    final fg = isDark ? inkPrimary : const Color(0xFF0A0A0D);
    final effectiveAccent = isDark ? purpleSoft : purpleDeep;

    final colorScheme = isDark
        ? ColorScheme.dark(
            primary: Colors.white,
            onPrimary: Colors.black,
            secondary: purpleGlow,
            onSecondary: Colors.white,
            surface: surface,
            onSurface: fg,
            primaryContainer: purpleDeep.withValues(alpha: 0.42),
            onPrimaryContainer: Colors.white,
          )
        : ColorScheme.light(
            primary: Colors.black,
            onPrimary: Colors.white,
            secondary: purpleDeep,
            onSecondary: Colors.white,
            surface: surface,
            onSurface: fg,
          );

    final base = isDark ? ThemeData.dark() : ThemeData.light();
    return base.copyWith(
      brightness: isDark ? Brightness.dark : Brightness.light,
      scaffoldBackgroundColor: bg,
      canvasColor: bg,
      colorScheme: colorScheme,
      primaryColor: effectiveAccent,
      cardColor: surface,
      dividerColor: border(isDark),
      textTheme: base.textTheme.apply(
        fontFamily: (fontFamily != null && fontFamily.trim().isNotEmpty)
            ? fontFamily.trim()
            : 'Inter',
        bodyColor: fg,
        displayColor: fg,
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: Colors.transparent,
        elevation: 0,
        foregroundColor: fg,
        surfaceTintColor: Colors.transparent,
      ),
      cardTheme: CardThemeData(
        color: surface,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(color: border(isDark)),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: isDark ? const Color(0xFF101016) : Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24),
          side: BorderSide(color: border(isDark)),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: isDark ? const Color(0xFF181820) : const Color(0xFF18181B),
        contentTextStyle: const TextStyle(color: Colors.white),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: isDark ? const Color(0xFF14141B) : Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: border(isDark)),
        ),
      ),
      sliderTheme: SliderThemeData(
        activeTrackColor: isDark ? Colors.white : Colors.black,
        inactiveTrackColor:
            isDark ? Colors.white.withValues(alpha: 0.16) : Colors.black12,
        thumbColor: isDark ? Colors.white : Colors.black,
        overlayColor: purpleGlow.withValues(alpha: 0.18),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: isDark ? const Color(0xFF0E0E14) : Colors.white,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
        ),
      ),
    );
  }
}
