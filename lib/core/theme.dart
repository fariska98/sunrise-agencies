import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// Sunrise Agencies brand palette (see docs/FRD.md §6.1).
abstract final class Brand {
  static const navy = Color(0xFF0F2A44);
  static const navyLight = Color(0xFF1E4470);
  static const orange = Color(0xFFFF7A1A);
  static const gold = Color(0xFFFFC23D);
  static const cream = Color(0xFFFFF4E0);
  static const slate = Color(0xFF5B6B7C);
  static const darkBg = Color(0xFF0B1622);
  static const darkSurface = Color(0xFF122133);
}

ThemeData buildTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final base = ColorScheme.fromSeed(seedColor: Brand.navy, brightness: brightness);
  final scheme = base.copyWith(
    primary: dark ? const Color(0xFF9CC3F0) : Brand.navy,
    onPrimary: dark ? Brand.navy : Colors.white,
    secondary: Brand.orange,
    onSecondary: Colors.white,
    tertiary: Brand.gold,
    surface: dark ? Brand.darkSurface : Colors.white,
    surfaceContainerLowest: dark ? Brand.darkBg : const Color(0xFFF5F7FA),
    surfaceContainerLow: dark ? const Color(0xFF15263A) : const Color(0xFFF1F4F8),
    surfaceContainer: dark ? const Color(0xFF182B41) : const Color(0xFFEDF1F6),
    outlineVariant: dark ? const Color(0xFF263B53) : const Color(0xFFE1E6ED),
  );

  final textTheme = GoogleFonts.interTextTheme(
    ThemeData(brightness: brightness).textTheme,
  );

  final radius = BorderRadius.circular(10);

  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    brightness: brightness,
    textTheme: textTheme,
    scaffoldBackgroundColor: scheme.surfaceContainerLowest,
    appBarTheme: AppBarTheme(
      backgroundColor: scheme.surface,
      foregroundColor: scheme.onSurface,
      elevation: 0,
      scrolledUnderElevation: 0,
      surfaceTintColor: Colors.transparent,
      shape: Border(bottom: BorderSide(color: scheme.outlineVariant)),
      titleTextStyle: textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      color: scheme.surface,
      surfaceTintColor: Colors.transparent,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: scheme.outlineVariant),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: dark ? Brand.darkBg : const Color(0xFFF7F9FB),
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      border: OutlineInputBorder(borderRadius: radius, borderSide: BorderSide(color: scheme.outlineVariant)),
      enabledBorder: OutlineInputBorder(borderRadius: radius, borderSide: BorderSide(color: scheme.outlineVariant)),
      focusedBorder: OutlineInputBorder(borderRadius: radius, borderSide: BorderSide(color: scheme.primary, width: 1.6)),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(0, 46),
        padding: const EdgeInsets.symmetric(horizontal: 20),
        shape: RoundedRectangleBorder(borderRadius: radius),
        textStyle: const TextStyle(fontWeight: FontWeight.w600),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, 46),
        padding: const EdgeInsets.symmetric(horizontal: 18),
        shape: RoundedRectangleBorder(borderRadius: radius),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: scheme.surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    ),
    dividerTheme: DividerThemeData(color: scheme.outlineVariant, space: 1),
    chipTheme: ChipThemeData(shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8))),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
  );
}
