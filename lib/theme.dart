import 'package:flutter/material.dart';

/// Uygulamanın açık ve koyu teması. Renkler logodan ve günlük ekranından gelir.
class AppTheme {
  static const Color _accent = Color(0xFF5562F2);

  static final ThemeData light = _build(
    const ColorScheme.light(
      primary: Color(0xFF4150E8),
      onPrimary: Colors.white,
      secondary: Color(0xFF4150E8),
      onSecondary: Colors.white,
      secondaryContainer: Color(0xFFDFE3FD),
      onSecondaryContainer: Color(0xFF26309A),
      surface: Color(0xFFF8FAFC),
      onSurface: Color(0xFF172033),
      onSurfaceVariant: Color(0xFF5B6B82),
      surfaceContainerLow: Colors.white,
      surfaceContainer: Colors.white,
      surfaceContainerHigh: Colors.white,
      surfaceContainerHighest: Color(0xFFE8EDF4),
      outline: Color(0xFFB4C0D0),
      outlineVariant: Color(0xFFE2E8F0),
      error: Color(0xFFC62828),
    ),
  );

  static final ThemeData dark = _build(
    const ColorScheme.dark(
      primary: Color(0xFF93A0FF),
      onPrimary: Color(0xFF0B0F19),
      secondary: Color(0xFF93A0FF),
      onSecondary: Color(0xFF0B0F19),
      secondaryContainer: Color(0xFF2C3670),
      onSecondaryContainer: Color(0xFFE0E4FF),
      surface: Color(0xFF0B0F19),
      onSurface: Color(0xFFE2E8F0),
      onSurfaceVariant: Color(0xFF94A3B8),
      surfaceContainerLow: Color(0xFF101727),
      surfaceContainer: Color(0xFF131B2E),
      surfaceContainerHigh: Color(0xFF18223A),
      surfaceContainerHighest: Color(0xFF24304A),
      outline: Color(0xFF3B4A66),
      outlineVariant: Color(0xFF1E293B),
      error: Color(0xFFFF8A8A),
    ),
  );

  static ThemeData _build(ColorScheme colors) {
    final buttonShape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(8));
    const buttonPadding = EdgeInsets.symmetric(horizontal: 16);
    const buttonSize = Size(0, 40);
    const buttonText = TextStyle(fontSize: 14, fontWeight: FontWeight.w600);
    final fieldBorder = OutlineInputBorder(
      borderRadius: BorderRadius.circular(8),
      borderSide: BorderSide(color: colors.outline),
    );

    return ThemeData(
      colorScheme: colors,
      scaffoldBackgroundColor: colors.surface,
      // Masaüstünde dalga efekti yerine sade bir üzerine gelme rengi kullanılır.
      splashFactory: NoSplash.splashFactory,
      hoverColor: colors.onSurface.withValues(alpha: 0.05),
      dividerTheme: DividerThemeData(color: colors.outlineVariant, space: 1, thickness: 1),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: _accent,
          foregroundColor: Colors.white,
          minimumSize: buttonSize,
          padding: buttonPadding,
          shape: buttonShape,
          textStyle: buttonText,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: colors.onSurface,
          side: BorderSide(color: colors.outline),
          minimumSize: buttonSize,
          padding: buttonPadding,
          shape: buttonShape,
          textStyle: buttonText,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          minimumSize: buttonSize,
          padding: buttonPadding,
          shape: buttonShape,
          textStyle: buttonText,
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          shape: buttonShape,
          iconSize: 20,
          padding: const EdgeInsets.all(8),
          minimumSize: const Size.square(36),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: SegmentedButton.styleFrom(shape: buttonShape),
      ),
      inputDecorationTheme: InputDecorationTheme(
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        border: fieldBorder,
        enabledBorder: fieldBorder,
        hintStyle: TextStyle(color: colors.onSurfaceVariant),
      ),
      listTileTheme: ListTileThemeData(
        titleTextStyle: TextStyle(color: colors.onSurface, fontSize: 14),
        subtitleTextStyle: TextStyle(color: colors.onSurfaceVariant, fontSize: 13),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: colors.surfaceContainerHigh,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        titleTextStyle: TextStyle(
          color: colors.onSurface,
          fontSize: 18,
          fontWeight: FontWeight.w600,
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: colors.surfaceContainerHigh,
        elevation: 6,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(color: colors.outlineVariant),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        width: 440,
        backgroundColor: const Color(0xFF26334D),
        contentTextStyle: const TextStyle(color: Colors.white),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
      tooltipTheme: const TooltipThemeData(waitDuration: Duration(milliseconds: 400)),
    );
  }
}
