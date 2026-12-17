import 'package:material_ui/material_ui.dart';

/// Neutral surfaces, so that the photos supply the colour, and one green.
ThemeData recallTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final scheme =
      ColorScheme.fromSeed(
        seedColor: const Color(0xFF12644F),
        brightness: brightness,
      ).copyWith(
        primary: dark ? const Color(0xFF8AD6BE) : const Color(0xFF12644F),
        onPrimary: dark ? const Color(0xFF00382A) : Colors.white,
        primaryContainer: dark ? const Color(0xFF1F4A3D) : const Color(0xFFD5EAE1),
        onPrimaryContainer: dark ? const Color(0xFFC6EEDF) : const Color(0xFF0B3D30),
        surface: dark ? const Color(0xFF121413) : const Color(0xFFFBFBF9),
        surfaceContainerLow: dark ? const Color(0xFF1A1D1B) : const Color(0xFFF4F5F2),
        surfaceContainer: dark ? const Color(0xFF1F2321) : const Color(0xFFEEF0EC),
        surfaceContainerHigh: dark ? const Color(0xFF292E2B) : const Color(0xFFE6E9E4),
        onSurface: dark ? const Color(0xFFE5E8E5) : const Color(0xFF171A18),
        onSurfaceVariant: dark ? const Color(0xFFA9B1AC) : const Color(0xFF59615C),
        outlineVariant: dark ? const Color(0xFF353B37) : const Color(0xFFDADED8),
      );
  final base = ThemeData(colorScheme: scheme);
  final text = base.textTheme;
  return base.copyWith(
    scaffoldBackgroundColor: scheme.surface,
    textTheme: text.copyWith(
      displaySmall: text.displaySmall?.copyWith(
        fontWeight: FontWeight.w700,
        letterSpacing: -0.8,
        height: 1.1,
      ),
      headlineSmall: text.headlineSmall?.copyWith(
        fontWeight: FontWeight.w700,
        letterSpacing: -0.3,
      ),
      titleMedium: text.titleMedium?.copyWith(fontWeight: FontWeight.w600),
      titleSmall: text.titleSmall?.copyWith(fontWeight: FontWeight.w600),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: scheme.surface,
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
      centerTitle: false,
    ),
    chipTheme: base.chipTheme.copyWith(
      shape: const StadiumBorder(),
      side: BorderSide(color: scheme.outlineVariant),
      backgroundColor: scheme.surface,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(minimumSize: const Size(64, 52)),
    ),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
  );
}
