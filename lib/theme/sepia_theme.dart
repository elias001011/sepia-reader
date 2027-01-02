import 'package:flutter/material.dart';

import '../models/app_settings.dart';

/// The radius scale (3.0). Every rounded corner in the app picks from
/// here instead of inventing its own: small controls, fields, the top
/// bar/player card, content cards, sheets.
abstract final class SepiaRadii {
  static const small = 12.0;
  static const medium = 16.0;
  static const large = 18.0;
  static const extraLarge = 20.0;
  static const sheet = 24.0;
}

VisualDensity _densityFor(double uiScale) {
  final base = VisualDensity.adaptivePlatformDensity;
  final offset = (uiScale - 1) * 4;
  return VisualDensity(
    horizontal: (base.horizontal + offset).clamp(
      VisualDensity.minimumDensity,
      VisualDensity.maximumDensity,
    ),
    vertical: (base.vertical + offset).clamp(
      VisualDensity.minimumDensity,
      VisualDensity.maximumDensity,
    ),
  );
}

ThemeData buildSepiaTheme(AppSettings settings, Brightness brightness) {
  final requestedDark = brightness == Brightness.dark;
  final isAmoled = requestedDark && settings.amoledTheme;
  final background = isAmoled
      ? Colors.black
      : requestedDark
      ? settings.darkAppBackground
      : settings.appBackground;
  final effectiveBrightness = ThemeData.estimateBrightnessForColor(background);
  final isDark = effectiveBrightness == Brightness.dark;
  final foreground = _foregroundFor(background);
  final generated = ColorScheme.fromSeed(
    seedColor: settings.seedColor,
    brightness: effectiveBrightness,
  );
  final surfaces = _surfaceScale(background, isDark: isDark, amoled: isAmoled);
  final scheme = generated.copyWith(
    surface: background,
    onSurface: foreground,
    onSurfaceVariant: foreground.withValues(alpha: .72),
    surfaceDim: surfaces.dim,
    surfaceBright: surfaces.bright,
    surfaceContainerLowest: surfaces.lowest,
    surfaceContainerLow: surfaces.low,
    surfaceContainer: surfaces.container,
    surfaceContainerHigh: surfaces.high,
    surfaceContainerHighest: surfaces.highest,
    outline: foreground.withValues(alpha: .46),
    outlineVariant: foreground.withValues(alpha: .2),
  );
  return ThemeData(
    useMaterial3: true,
    brightness: effectiveBrightness,
    colorScheme: scheme,
    scaffoldBackgroundColor: background,
    canvasColor: background,
    fontFamily: 'Inter',
    // Controls are sized around their text, so the same scale has to reach
    // them: without this, turning the interface up grew the labels inside
    // buttons that stayed the same height.
    //
    // Offset from the platform's own default rather than from zero. On
    // desktop — and so in the web build, which is how this is mostly read —
    // that default is `compact`, and starting from zero silently loosened
    // every button, ListTile and Chip with no way to get the old spacing
    // back.
    visualDensity: _densityFor(settings.uiScale),
    // Explicit, so selection is picked against our surfaces instead of
    // the framework default.
    textSelectionTheme: TextSelectionThemeData(
      selectionColor: scheme.primary.withValues(alpha: .35),
      selectionHandleColor: scheme.primary,
      cursorColor: scheme.primary,
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: background,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
    ),
    cardTheme: CardThemeData(
      color: scheme.surfaceContainerLow,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: scheme.outlineVariant.withValues(alpha: .55)),
        borderRadius: BorderRadius.circular(SepiaRadii.extraLarge),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: scheme.surfaceContainerLow,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(SepiaRadii.medium),
        borderSide: BorderSide.none,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(SepiaRadii.medium),
        borderSide: BorderSide(
          color: scheme.outlineVariant.withValues(alpha: .6),
        ),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      // A floating bar that still clears the gesture navigation area, so a
      // notification reads as something laid over the app rather than stuck
      // to the very bottom of the screen.
      insetPadding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(SepiaRadii.small),
      ),
    ),
    dividerTheme: DividerThemeData(
      color: scheme.outlineVariant.withValues(alpha: .6),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: scheme.surfaceContainer,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        side: isAmoled
            ? BorderSide(color: scheme.outlineVariant.withValues(alpha: .65))
            : BorderSide.none,
        borderRadius: BorderRadius.circular(SepiaRadii.extraLarge),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(SepiaRadii.small),
        ),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(SepiaRadii.small),
        ),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(SepiaRadii.small),
        ),
      ),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: SegmentedButton.styleFrom(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(SepiaRadii.small),
        ),
      ),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: scheme.surfaceContainerLow,
      surfaceTintColor: Colors.transparent,
      dragHandleSize: const Size(40, 4),
      dragHandleColor: scheme.onSurfaceVariant.withValues(alpha: 0.4),
      shadowColor: Colors.transparent,
      elevation: 0,
      modalElevation: 0,
      modalBarrierColor: scheme.scrim.withValues(alpha: isAmoled ? .62 : .36),
      shape: isAmoled
          ? RoundedRectangleBorder(
              side: BorderSide(
                color: scheme.outlineVariant.withValues(alpha: .6),
              ),
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(SepiaRadii.sheet),
              ),
            )
          : null,
    ),
    floatingActionButtonTheme: const FloatingActionButtonThemeData(
      elevation: 1,
      hoverElevation: 2,
      focusElevation: 2,
      highlightElevation: 1,
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: scheme.surfaceContainerHigh,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        side: isAmoled
            ? BorderSide(color: scheme.outlineVariant.withValues(alpha: .65))
            : BorderSide.none,
        borderRadius: BorderRadius.circular(SepiaRadii.medium),
      ),
    ),
  );
}

Color _foregroundFor(Color background) =>
    ThemeData.estimateBrightnessForColor(background) == Brightness.dark
    ? const Color(0xFFF7F3EE)
    : const Color(0xFF211A16);

({
  Color dim,
  Color bright,
  Color lowest,
  Color low,
  Color container,
  Color high,
  Color highest,
})
_surfaceScale(Color background, {required bool isDark, required bool amoled}) {
  if (amoled) {
    // Keep main and card/sheet/input surfaces pure black (#000000) so OLED
    // pixels stay off; elevated borders (outlineVariant on sheets, dialogs,
    // cards, inputs and menus) provide crisp visual separation.
    return (
      dim: Colors.black,
      bright: const Color(0xFF1A1A1A),
      lowest: Colors.black,
      low: Colors.black,
      container: Colors.black,
      high: Colors.black,
      highest: const Color(0xFF141414),
    );
  }
  if (isDark) {
    return (
      dim: _blend(background, Colors.black, .16),
      bright: _blend(background, Colors.white, .14),
      lowest: _blend(background, Colors.black, .12),
      low: _blend(background, Colors.white, .035),
      container: _blend(background, Colors.white, .065),
      high: _blend(background, Colors.white, .095),
      highest: _blend(background, Colors.white, .14),
    );
  }
  return (
    dim: _blend(background, Colors.black, .08),
    bright: _blend(background, Colors.white, .55),
    lowest: _blend(background, Colors.white, .62),
    low: _blend(background, Colors.black, .018),
    container: _blend(background, Colors.black, .035),
    high: _blend(background, Colors.black, .06),
    highest: _blend(background, Colors.black, .095),
  );
}

Color _blend(Color base, Color overlay, double amount) =>
    Color.alphaBlend(overlay.withValues(alpha: amount), base);
