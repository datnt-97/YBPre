import 'package:flutter/material.dart';

class AppTheme {
  static const Color primaryAccent = Color(0xFFFF3B5C);
  static const Color secondaryAccent = Color(0xFF8B5CF6);

  static ThemeData dark({bool amoled = false}) {
    final bg = amoled ? Colors.black : const Color(0xFF0E0F14);
    final surface = amoled ? const Color(0xFF0A0A0D) : const Color(0xFF171923);
    final card = amoled ? const Color(0xFF121216) : const Color(0xFF1E202C);

    final colorScheme = ColorScheme.dark(
      primary: primaryAccent,
      secondary: secondaryAccent,
      surface: surface,
      surfaceContainerHighest: card,
      onPrimary: Colors.white,
      onSurface: const Color(0xFFF4F5F7),
      onSurfaceVariant: const Color(0xFF9CA3AF),
    );

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: bg,
      appBarTheme: AppBarTheme(
        backgroundColor: bg,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: const TextStyle(
          fontSize: 22,
          fontWeight: FontWeight.w700,
          color: Color(0xFFF4F5F7),
          letterSpacing: -0.3,
        ),
      ),
      cardTheme: CardThemeData(
        color: card,
        elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: amoled ? Colors.black : const Color(0xFF13151E),
        indicatorColor: primaryAccent.withValues(alpha: 0.18),
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        height: 66,
      ),
      sliderTheme: SliderThemeData(
        activeTrackColor: primaryAccent,
        inactiveTrackColor: Colors.white.withValues(alpha: 0.16),
        thumbColor: Colors.white,
        overlayColor: primaryAccent.withValues(alpha: 0.2),
        trackHeight: 3,
        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: const Color(0xFF252836),
        contentTextStyle: const TextStyle(color: Colors.white),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    );
  }
}

String formatDuration(Duration d) {
  final hours = d.inHours;
  final minutes = d.inMinutes.remainder(60).toString().padLeft(2, '0');
  final seconds = d.inSeconds.remainder(60).toString().padLeft(2, '0');
  if (hours > 0) {
    return '$hours:$minutes:$seconds';
  }
  return '${d.inMinutes}:$seconds';
}
