// ---------------------------------------------------------------------------
// app_theme.dart
//
// One place for every colour and the Material theme.
//   • Light mode: teal accent on white / grey neutrals.
//   • Dark mode : orange accent on near-black neutrals.
// Widgets read the palette with `AppColors.of(context)` so they automatically
// follow the active brightness.
// ---------------------------------------------------------------------------
import 'package:material_ui/material_ui.dart';

/// The app's colour palette. Two fixed instances exist: [light] and [dark].
class AppColors {
  const AppColors._({
    required this.accent,
    required this.onAccent,
    required this.accentSoft,
    required this.background,
    required this.surface,
    required this.text,
    required this.muted,
    required this.line,
    required this.chip,
    required this.inverse,
    required this.onInverse,
  });

  /// Brand accent (teal in light mode, orange in dark mode).
  final Color accent;

  /// Text/icon colour used on top of [accent].
  final Color onAccent;

  /// Very light tint of the accent, used for selected chips and banners.
  final Color accentSoft;

  /// Page background (slightly off-white / off-black).
  final Color background;

  /// Card and sheet surfaces.
  final Color surface;

  /// Primary text colour.
  final Color text;

  /// Secondary text, captions, icons.
  final Color muted;

  /// Borders and dividers.
  final Color line;

  /// Neutral fill for unselected chips and segmented controls.
  final Color chip;

  /// High-contrast block colour (black in light mode) used for headers and
  /// primary buttons, mirroring the black blocks in the inspiration design.
  final Color inverse;

  /// Text on top of [inverse].
  final Color onInverse;

  // Shared status colours (same in both modes).
  static const teal = Color(0xFF0D9488);
  static const orange = Color(0xFFF97316);
  static const amber = Color(0xFFD97706);
  static const red = Color(0xFFDC2626);
  static const green = Color(0xFF16A34A);

  static const light = AppColors._(
    accent: teal,
    onAccent: Colors.white,
    accentSoft: Color(0xFFE6F6F4),
    background: Color(0xFFF6F7F8),
    surface: Colors.white,
    text: Color(0xFF0B0B0C),
    muted: Color(0xFF6B7078),
    line: Color(0xFFE7E9EC),
    chip: Color(0xFFF3F4F6),
    inverse: Color(0xFF0B0B0C),
    onInverse: Colors.white,
  );

  static const dark = AppColors._(
    accent: orange,
    onAccent: Color(0xFF111111),
    accentSoft: Color(0xFF2A1A0E),
    background: Color(0xFF0E0F11),
    surface: Color(0xFF17191C),
    text: Color(0xFFF2F3F5),
    muted: Color(0xFF8D939B),
    line: Color(0xFF26292E),
    chip: Color(0xFF202328),
    inverse: Color(0xFFF2F3F5),
    onInverse: Color(0xFF0E0F11),
  );

  /// Returns the palette that matches the current theme brightness.
  static AppColors of(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark ? dark : light;
}

/// Builds the Material [ThemeData] for each mode.
///
/// Deliberately minimal: most components are styled directly in the widgets
/// so the look stays consistent across Flutter versions.
class AppTheme {
  static ThemeData light() => _build(AppColors.light, Brightness.light);
  static ThemeData dark() => _build(AppColors.dark, Brightness.dark);

  static ThemeData _build(AppColors c, Brightness b) {
    final scheme = ColorScheme.fromSeed(seedColor: c.accent, brightness: b)
        .copyWith(
      primary: c.accent,
      onPrimary: c.onAccent,
      surface: c.surface,
      onSurface: c.text,
      outline: c.line,
    );
    return ThemeData(
      useMaterial3: true,
      brightness: b,
      colorScheme: scheme,
      scaffoldBackgroundColor: c.background,
      dividerColor: c.line,
    );
  }
}

/// Standard rounded text-field decoration used across the app.
InputDecoration appInputDecoration(
  BuildContext context, {
  required String label,
  String? hint,
  IconData? icon,
  Widget? suffix,
  String? suffixText,
}) {
  final c = AppColors.of(context);
  OutlineInputBorder border(Color color, [double width = 1.5]) =>
      OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(color: color, width: width),
      );
  return InputDecoration(
    labelText: label,
    hintText: hint,
    prefixIcon: icon == null ? null : Icon(icon, color: c.muted, size: 20),
    suffixIcon: suffix,
    suffixText: suffixText,
    filled: true,
    fillColor: c.surface,
    labelStyle: TextStyle(color: c.muted),
    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
    enabledBorder: border(c.line),
    focusedBorder: border(c.accent, 2),
    border: border(c.line),
  );
}
