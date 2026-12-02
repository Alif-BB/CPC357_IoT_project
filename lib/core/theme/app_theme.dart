import 'package:material_ui/material_ui.dart';

/// Material 3 theme matching the purple/indigo visual identity in SRD
/// Figures 19, 20, and 21.
abstract final class AppTheme {
  static const Color primaryPurple = Color(0xFF5B21B6);
  static const Color lightPurple = Color(0xFFEDE9FE);
  static const Color liveGreen = Color(0xFF16A34A);
  static const Color walkGreen = Color(0xFF15803D);
  static const Color warningAmber = Color(0xFFD97706);
  static const Color errorRed = Color(0xFFDC2626);
  static const Color surfaceBackground = Color(0xFFF8FAFC);

  static ThemeData get lightTheme {
    final colorScheme = ColorScheme.fromSeed(
      seedColor: primaryPurple,
      brightness: Brightness.light,
      surface: Colors.white,
    );

    return ThemeData(
      useMaterial3: true,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: surfaceBackground,
      cardTheme: CardThemeData(
        color: Colors.white,
        elevation: 2,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: Colors.white,
        indicatorColor: lightPurple,
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final isSelected = states.contains(WidgetState.selected);
          return TextStyle(
            fontSize: 12,
            fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
            color: isSelected ? primaryPurple : const Color(0xFF64748B),
          );
        }),
      ),
    );
  }
}
