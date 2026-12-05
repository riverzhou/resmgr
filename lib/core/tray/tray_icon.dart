import 'dart:typed_data';

/// 托盘动态水位柱图标：仿 Windows 任务管理器的小柱状图。
///
/// 三个独立托盘项（CPU / GPU / 内存）各用一张单柱水位图：
/// 占用率从底向上填充水位，顶格提亮；未填充部分为淡灰轨道。
/// 纯 Dart 渲染：输出 8-bit RGBA、自上而下、行优先像素缓冲，
/// 由各平台托盘后端转成原生位图。不依赖任何图形库。
class TrayIconRenderer {
  const TrayIconRenderer();

  /// 默认画布边长（正方形）。
  static const int defaultSize = 32;

  /// 三项指标语义色：0=CPU 青蓝、1=GPU 紫、2=内存 绿。
  static const List<(int, int, int)> seriesColors = <(int, int, int)>[
    (0x4F, 0xC3, 0xF7),
    (0xB3, 0x88, 0xFF),
    (0x69, 0xF0, 0xAE),
  ];

  /// 渲染单柱水位图标。
  ///
  /// [value] 为 0-100 的占用率（越界自动 clamp）；[colorIndex] 取
  /// [seriesColors] 下标（0/1/2）；[size] 画布边长（正方形）。
  Uint8List render({
    required double value,
    required int colorIndex,
    int size = defaultSize,
  }) {
    final buf = Uint8List(size * size * 4); // 全透明背景
    final (r, g, b) = seriesColors[colorIndex.clamp(0, 2)];
    // 布局：任务管理器托盘观感 —— 深色实底小方块 + 细网格背景 +
    // 1px 稍亮外缘（兼作细框）+ 自底向上的实色水位。
    final margin = (size * 0.12).round();
    final bx0 = margin;
    final by0 = margin;
    final bx1 = size - margin - 1;
    final by1 = size - margin - 1;
    if (bx1 - bx0 < 4 || by1 - by0 < 4) return buf;
    void put(int x, int y, int rr, int gg, int bb, int aa) {
      final o = y * size * 4 + x * 4;
      buf[o] = rr;
      buf[o + 1] = gg;
      buf[o + 2] = bb;
      buf[o + 3] = aa;
    }

    // 1px 外缘（稍亮灰，兼作细框）。
    for (var x = bx0; x <= bx1; x++) {
      put(x, by0, 0x55, 0x55, 0x55, 0xFF);
      put(x, by1, 0x55, 0x55, 0x55, 0xFF);
    }
    for (var y = by0; y <= by1; y++) {
      put(bx0, y, 0x55, 0x55, 0x55, 0xFF);
      put(bx1, y, 0x55, 0x55, 0x55, 0xFF);
    }
    // 内部：深色实底 + 每 4px 细网格（任务管理器网格观感）。
    const tile = 0x24, grid = 0x3A;
    for (var y = by0 + 1; y <= by1 - 1; y++) {
      for (var x = bx0 + 1; x <= bx1 - 1; x++) {
        final onGrid = (x - bx0) % 4 == 0 || (y - by0) % 4 == 0;
        put(
          x,
          y,
          onGrid ? grid : tile,
          onGrid ? grid : tile,
          onGrid ? grid : tile,
          0xFF,
        );
      }
    }
    // 水位（自底向上，覆盖网格）。
    final iy0 = by0 + 1, iy1 = by1 - 1;
    final innerH = iy1 - iy0 + 1;
    final v = value.isNaN ? 0.0 : value.clamp(0, 100);
    final filled = (innerH * v / 100).round();
    for (var y = iy0; y <= iy1; y++) {
      final fromBottom = iy1 - y + 1; // 1..innerH
      if (filled <= 0 || fromBottom > filled) continue;
      final isTop = fromBottom == filled; // 水位顶一格提亮
      final rr = isTop ? _mix(r, 0xFF, 0.35) : r;
      final gg = isTop ? _mix(g, 0xFF, 0.35) : g;
      final bb = isTop ? _mix(b, 0xFF, 0.35) : b;
      for (var x = bx0 + 1; x <= bx1 - 1; x++) {
        put(x, y, rr, gg, bb, 0xFF);
      }
    }
    return buf;
  }

  static int _mix(int a, int b, double t) =>
      (a + (b - a) * t).round().clamp(0, 255);
}
