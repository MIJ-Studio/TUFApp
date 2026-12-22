import 'package:material_ui/material_ui.dart';

import 'widgets/smooth_scroll.dart';

/// Material 3 dark theme seeded with the TUF purple.
ThemeData buildAppTheme() => ThemeData(
  colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF8D70FF), brightness: Brightness.dark),
  // Same font as the website (bundled Roboto).
  fontFamily: 'Roboto',
  // Like the website, characters missing from Roboto (Korean/Chinese/Japanese song names, ...) use these system fonts
  // in order.
  fontFamilyFallback: const ['Malgun Gothic', 'Microsoft YaHei UI', 'Yu Gothic UI', 'Segoe UI'],
  // Wide windows would stretch messages over the whole page.
  snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating, width: 560),
  // Covers every menu and dropdown.
  menuButtonTheme: MenuButtonThemeData(
    style: ButtonStyle(backgroundBuilder: (context, _, child) => SmoothWheel(child: child ?? const SizedBox.shrink())),
  ),
);

/// Corner radii (the small, medium and large shapes of Material 3).
abstract final class Corners {
  /// Chips, thumbnails and other small parts.
  static const small = BorderRadius.all(Radius.circular(8));

  /// Cards, tiles and floating boxes.
  static const medium = BorderRadius.all(Radius.circular(12));

  /// Large pictures and page headers.
  static const large = BorderRadius.all(Radius.circular(16));
}

/// Colors with a meaning that the color scheme has no role for.
abstract final class SignalColors {
  static const good = Color(0xFF6BD68A);
  static const gold = Color(0xFFF2D06B);
  static const silver = Color(0xFFDADADA);
  static const orange = Color(0xFFF4A259);
  static const bad = Color(0xFFF2545B);
  static const purple = Color(0xFFC4B5FD);

  /// Gold, silver and bronze for the first three ranks, otherwise null (default text color).
  static Color? medal(int rank) => switch (rank) {
    1 => gold,
    2 => silver,
    3 => orange,
    _ => null,
  };
}

/// "#613E8C" → Color, or null if malformed.
Color? parseHexColor(String? hex) {
  if (hex == null) return null;
  var value = hex.trim().replaceFirst('#', '');
  if (value.length == 3) value = value.split('').map((c) => '$c$c').join();
  if (value.length == 6) value = 'FF$value';
  if (value.length == 8 && hex.trim().length == 9) {
    // CSS #RRGGBBAA → AARRGGBB
    value = value.substring(6) + value.substring(0, 6);
  }
  final parsed = int.tryParse(value, radix: 16);
  return value.length == 8 && parsed != null ? Color(parsed) : null;
}
