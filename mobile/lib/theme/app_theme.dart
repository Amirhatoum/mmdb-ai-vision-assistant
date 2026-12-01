import 'package:flutter/material.dart';

/// One look for the phone app and the caregiver dashboard. The values are
/// the dashboard's (dashboard/src/styles.css :root): deep navy background,
/// slate panels, teal for the main action, red for danger.
abstract final class AppColors {
  static const background = Color(0xFF07111F);
  static const panel = Color(0xFF0F172A);
  static const panelRaised = Color(0xFF1E293B);
  static const line = Color(0xFF20364B);
  static const text = Color(0xFFEAF2F8);
  static const muted = Color(0xFF91A7BA);
  static const accent = Color(0xFF46E6B0);
  static const onAccent = Color(0xFF04150F);
  static const amber = Color(0xFFF3BD63);
  static const danger = Color(0xFFFF7979);
  static const dangerStrong = Color(0xFFB91C1C);
}

ThemeData buildAppTheme() {
  const scheme = ColorScheme(
    brightness: Brightness.dark,
    primary: AppColors.accent,
    onPrimary: AppColors.onAccent,
    secondary: AppColors.accent,
    onSecondary: AppColors.onAccent,
    error: AppColors.danger,
    onError: Color(0xFF2A0508),
    surface: AppColors.panel,
    onSurface: AppColors.text,
    surfaceContainerHighest: AppColors.panelRaised,
    outline: AppColors.line,
  );
  final rounded = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(14),
  );
  // Large touch targets (at least 56 dp tall) for a person who cannot see
  // the buttons, the same size as the dashboard's buttons.
  const minimum = Size(64, 56);
  const label = TextStyle(fontSize: 18, fontWeight: FontWeight.w700);
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: AppColors.background,
    canvasColor: AppColors.background,
    dividerColor: AppColors.line,
    appBarTheme: const AppBarTheme(
      backgroundColor: AppColors.background,
      foregroundColor: AppColors.text,
      elevation: 0,
      centerTitle: false,
      titleTextStyle: TextStyle(
        color: AppColors.text,
        fontSize: 22,
        fontWeight: FontWeight.w700,
      ),
    ),
    cardTheme: CardThemeData(
      color: AppColors.panel,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: const BorderSide(color: AppColors.line),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: AppColors.panelRaised,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: AppColors.panel,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: AppColors.accent,
        foregroundColor: AppColors.onAccent,
        minimumSize: minimum,
        shape: rounded,
        textStyle: label,
      ),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: AppColors.accent,
        foregroundColor: AppColors.onAccent,
        minimumSize: minimum,
        shape: rounded,
        textStyle: label,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: AppColors.text,
        minimumSize: minimum,
        shape: rounded,
        side: const BorderSide(color: AppColors.line),
        textStyle: label,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: AppColors.accent,
        minimumSize: const Size(48, 48),
        textStyle: label,
      ),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? AppColors.onAccent
            : AppColors.muted,
      ),
      trackColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? AppColors.accent
            : AppColors.panelRaised,
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: AppColors.background,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: AppColors.line),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: AppColors.line),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: AppColors.accent, width: 2),
      ),
      labelStyle: const TextStyle(color: AppColors.muted),
    ),
    snackBarTheme: const SnackBarThemeData(
      backgroundColor: AppColors.panelRaised,
      contentTextStyle: TextStyle(color: AppColors.text, fontSize: 17),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: AppColors.panel,
      indicatorColor: AppColors.accent,
      iconTheme: WidgetStateProperty.resolveWith(
        (states) => IconThemeData(
          color: states.contains(WidgetState.selected)
              ? AppColors.onAccent
              : AppColors.text,
        ),
      ),
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(
      color: AppColors.accent,
    ),
    textTheme: Typography.whiteMountainView.apply(
      bodyColor: AppColors.text,
      displayColor: AppColors.text,
    ),
  );
}
