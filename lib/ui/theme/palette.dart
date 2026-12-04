import 'package:material_ui/material_ui.dart';

/// resmgr 配色方案。深色为默认；每套方案提供背景/表面/边框/文字/强调色
/// 与一组数据系列色，图形与盒壳全部由此取色，保证整体协调。
class ResmgrPalette {
  const ResmgrPalette({
    required this.name,
    required this.dark,
    required this.bg,
    required this.surface,
    required this.surfaceAlt,
    required this.border,
    required this.text,
    required this.textDim,
    required this.accent,
    required this.accent2,
  });

  final String name;
  final bool dark;
  final Color bg;
  final Color surface;
  final Color surfaceAlt;
  final Color border;
  final Color text;
  final Color textDim;
  final Color accent;
  final Color accent2;

  /// 数据系列色（CPU/内存/磁盘/网络/GPU/引擎…按序取用）。
  List<Color> get series => const [
        Color(0xFF4FC3F7),
        Color(0xFF7EE787),
        Color(0xFFFFD166),
        Color(0xFFC792EA),
        Color(0xFFFF6B6B),
        Color(0xFF5CCFE6),
        Color(0xFFF78C6C),
        Color(0xFF82AAFF),
      ];

  /// 占用率着色：绿 → 黄 → 红。
  Color usageColor(double pct) {
    const green = Color(0xFF2ECC8F);
    const yellow = Color(0xFFFFC53D);
    const red = Color(0xFFFF5C5C);
    if (pct <= 50) return Color.lerp(green, yellow, pct / 50)!;
    return Color.lerp(yellow, red, ((pct - 50) / 50).clamp(0, 1))!;
  }

  static const List<ResmgrPalette> all = [
    // btop 同款纯黑底 + 灰细边框（默认主题）
    ResmgrPalette(
      name: 'Obsidian',
      dark: true,
      bg: Color(0xFF000000),
      surface: Color(0xFF0B0D10),
      surfaceAlt: Color(0xFF07090B),
      border: Color(0xFF343A40),
      text: Color(0xFFE8EAED),
      textDim: Color(0xFF8B949E),
      accent: Color(0xFF4FC3F7),
      accent2: Color(0xFF9C7CFF),
    ),
    ResmgrPalette(
      name: 'Aurora',
      dark: true,
      bg: Color(0xFF07120E),
      surface: Color(0xFF0E1F18),
      surfaceAlt: Color(0xFF0A1813),
      border: Color(0x14FFFFFF),
      text: Color(0xFFDDF3E7),
      textDim: Color(0xFF7FA896),
      accent: Color(0xFF2ECC8F),
      accent2: Color(0xFF38E1C6),
    ),
    ResmgrPalette(
      name: 'Nebula',
      dark: true,
      bg: Color(0xFF100A18),
      surface: Color(0xFF1A1226),
      surfaceAlt: Color(0xFF140D1E),
      border: Color(0x14FFFFFF),
      text: Color(0xFFEFE6FA),
      textDim: Color(0xFF9C8AAE),
      accent: Color(0xFFB388FF),
      accent2: Color(0xFFFF8AE2),
    ),
    ResmgrPalette(
      name: 'Solarized',
      dark: true,
      bg: Color(0xFF002B36),
      surface: Color(0xFF073642),
      surfaceAlt: Color(0xFF00212B),
      border: Color(0x14FFFFFF),
      text: Color(0xFFEEE8D5),
      textDim: Color(0xFF93A1A1),
      accent: Color(0xFF268BD2),
      accent2: Color(0xFF2AA198),
    ),
    ResmgrPalette(
      name: 'Contrast',
      dark: true,
      bg: Color(0xFF000000),
      surface: Color(0xFF101010),
      surfaceAlt: Color(0xFF080808),
      border: Color(0x2AFFFFFF),
      text: Color(0xFFFFFFFF),
      textDim: Color(0xFFB0B0B0),
      accent: Color(0xFF00E5FF),
      accent2: Color(0xFFFFAB00),
    ),
    ResmgrPalette(
      name: 'Paper',
      dark: false,
      bg: Color(0xFFF4F6FA),
      surface: Color(0xFFFFFFFF),
      surfaceAlt: Color(0xFFEDF1F7),
      border: Color(0x1A000000),
      text: Color(0xFF1A2233),
      textDim: Color(0xFF5A6B85),
      accent: Color(0xFF1E88E5),
      accent2: Color(0xFF7C4DFF),
    ),
  ];
}