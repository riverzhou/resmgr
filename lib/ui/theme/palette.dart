import 'package:material_ui/material_ui.dart';

/// resmgr 配色方案：深色 / 浅色两套精选主题。
///
/// 每套提供背景/表面/边框/文字/强调色、语义色（危险/警告/正常）与一组
/// 数据系列色，图形与盒壳全部由此取色，保证深浅两套都协调统一。
/// 主题模式（深色/浅色/跟随系统）的解析在 [AppState.palette]。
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
    required this.series,
    required this.danger,
    required this.warn,
    required this.ok,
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

  /// 语义色：危险（结束进程等）/ 警告（暂停、降级）/ 正常（充电、健康）。
  final Color danger;
  final Color warn;
  final Color ok;

  /// 数据系列色（按序取用）：
  /// 0 CPU/下载蓝 · 1 内存绿 · 2 磁盘读琥珀 · 3 GPU 紫 · 4 上行红
  /// 5 缓冲青 · 6 磁盘写橙 · 7 辅助靛蓝。深浅两套各自调校过对比度。
  final List<Color> series;

  /// 占用率着色：绿 → 黄 → 红（按主题取对应色阶，保证两可读性）。
  Color usageColor(double pct) {
    final (Color lo, Color mid, Color hi) = dark
        ? (
            const Color(0xFF2ECC8F),
            const Color(0xFFFF8A3D),
            const Color(0xFFFF5C5C),
          )
        : (
            const Color(0xFF1A7F37),
            const Color(0xFFC2410C),
            const Color(0xFFDC2626),
          );
    if (pct <= 50) return Color.lerp(lo, mid, (pct / 50).clamp(0, 1))!;
    return Color.lerp(mid, hi, ((pct - 50) / 50).clamp(0, 1))!;
  }

  /// 深色主题（默认）：深蓝黑底 + 钢青边框 + azure 强调，btop 气质的精致化。
  static const ResmgrPalette darkTheme = ResmgrPalette(
    name: 'Obsidian',
    dark: true,
    bg: Color(0xFF0B0F16),
    surface: Color(0xFF151B26),
    surfaceAlt: Color(0xFF10151F),
    border: Color(0xFF273040),
    text: Color(0xFFE8EDF5),
    textDim: Color(0xFF8B96AB),
    accent: Color(0xFF4DA8FF),
    accent2: Color(0xFFA78BFA),
    series: [
      Color(0xFF58A6FF), // CPU / 下载
      Color(0xFF3FB950), // 内存
      Color(0xFFE3B341), // 磁盘读
      Color(0xFFB083F0), // GPU
      Color(0xFFF47067), // 上行
      Color(0xFF39C5CF), // 缓冲
      Color(0xFFFFA657), // 磁盘写
      Color(0xFF6CB6FF), // 辅助
    ],
    danger: Color(0xFFFF5C5C),
    warn: Color(0xFFFFC53D),
    ok: Color(0xFF2ECC8F),
  );

  /// 浅色主题：冷灰纸面 + 白卡片 + GitHub 蓝强调，文字/图表均满足对比度。
  static const ResmgrPalette lightTheme = ResmgrPalette(
    name: 'Paper',
    dark: false,
    bg: Color(0xFFF2F5F9),
    surface: Color(0xFFFFFFFF),
    surfaceAlt: Color(0xFFEBEFF5),
    border: Color(0xFFD2DAE6),
    text: Color(0xFF1F2328),
    textDim: Color(0xFF59636E),
    accent: Color(0xFF0969DA),
    accent2: Color(0xFF6639BA),
    series: [
      Color(0xFF0969DA), // CPU / 下载
      Color(0xFF1A7F37), // 内存
      Color(0xFFCA8A04), // 磁盘读
      Color(0xFF6639BA), // GPU
      Color(0xFFCF222E), // 上行
      Color(0xFF0891B2), // 缓冲
      Color(0xFFC2410C), // 磁盘写
      Color(0xFF0550AE), // 辅助
    ],
    danger: Color(0xFFD1242F),
    warn: Color(0xFFB26B00),
    ok: Color(0xFF1A7F37),
  );

  /// 兼容旧 API：[darkTheme, lightTheme] 有序列表。
  static List<ResmgrPalette> get all => const [darkTheme, lightTheme];
}
