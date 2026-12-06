import 'package:flutter/material.dart';

/// Brand colors. The three "tab" colors come straight from the logo.
class Palette {
  static const ink = Color(0xFF1B2432);
  static const teal = Color(0xFF0E9F8E);
  static const amber = Color(0xFFF2A33A);
  static const coral = Color(0xFFE8604C);
  static const indigo = Color(0xFF5B6CE0);
}

const _categoryColors = [
  Palette.teal,
  Palette.amber,
  Palette.coral,
  Palette.indigo,
  Color(0xFF8E5BD9),
  Color(0xFF3F9BD6),
  Color(0xFF7BAE3E),
  Color(0xFFC9568E),
];

/// Stable color per category name, so "Images" is always the same color.
Color categoryColor(String name) {
  var hash = 0;
  for (final unit in name.toLowerCase().codeUnits) {
    hash = (hash * 31 + unit) & 0x7fffffff;
  }
  return _categoryColors[hash % _categoryColors.length];
}

ThemeData buildTheme(Brightness brightness) {
  final scheme = ColorScheme.fromSeed(
    seedColor: Palette.teal,
    brightness: brightness,
  );
  final dark = brightness == Brightness.dark;
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor:
        dark ? const Color(0xFF121821) : const Color(0xFFF4F6F9),
    visualDensity: VisualDensity.adaptivePlatformDensity,
    inputDecorationTheme: InputDecorationTheme(
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(0, 44),
        shape:
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, 44),
        shape:
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    ),
  );
}
