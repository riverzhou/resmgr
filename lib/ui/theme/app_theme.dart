import 'package:material_ui/material_ui.dart';

import 'palette.dart';

/// 由 [ResmgrPalette] 生成 [ThemeData]。
ThemeData buildTheme(ResmgrPalette p) {
  return ThemeData(
    useMaterial3: true,
    brightness: p.dark ? Brightness.dark : Brightness.light,
    scaffoldBackgroundColor: p.bg,
    colorScheme: ColorScheme(
      brightness: p.dark ? Brightness.dark : Brightness.light,
      primary: p.accent,
      onPrimary: p.dark ? const Color(0xFF04121C) : Colors.white,
      secondary: p.accent2,
      onSecondary: p.dark ? const Color(0xFF120A24) : Colors.white,
      surface: p.surface,
      onSurface: p.text,
      error: p.danger,
      onError: Colors.white,
    ),
    dividerTheme: DividerThemeData(color: p.border, thickness: 1, space: 1),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: p.surfaceAlt,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: p.border),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.35),
            blurRadius: 12,
          ),
        ],
      ),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      textStyle: TextStyle(
        color: p.text,
        fontSize: 12,
        fontFamily: 'monospace',
      ),
      waitDuration: const Duration(milliseconds: 150),
    ),
    textTheme: TextTheme(
      bodySmall: TextStyle(color: p.textDim, fontSize: 12),
      bodyMedium: TextStyle(color: p.text, fontSize: 13),
    ),
  );
}
