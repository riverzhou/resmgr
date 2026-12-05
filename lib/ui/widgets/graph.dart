import 'package:material_ui/material_ui.dart';

/// btop 式像素历史图：离散色块自底向上填充（braille 观感）。
class PixelGraph extends StatelessWidget {
  const PixelGraph({
    super.key,
    required this.data,
    required this.color,
    this.max,
    this.dark = true,
  });

  final List<double> data;
  final Color color;

  /// 纵轴上限；null 自适应。
  final double? max;

  /// 深色主题：影响底线/图块高光的取色（浅色主题改用暗色混合）。
  final bool dark;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _PixelPainter(data: data, color: color, max: max, dark: dark),
      size: Size.infinite,
    );
  }
}

class _PixelPainter extends CustomPainter {
  _PixelPainter({
    required this.data,
    required this.color,
    required this.max,
    required this.dark,
  });

  static const block = 3.0;
  static const cell = 4.0; // block + gap

  final List<double> data;
  final Color color;
  final double? max;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    final n = data.length;
    if (n == 0) {
      // 无数据时画一条暗底线，避免空图显得"死白"
      canvas.drawRect(
        Rect.fromLTWH(0, size.height - 1, size.width, 1),
        Paint()
          ..color = dark
              ? Colors.white.withValues(alpha: 0.10)
              : Colors.black.withValues(alpha: 0.12),
      );
      return;
    }
    final cols = (size.width / cell).floor();
    if (cols <= 0) return;
    final take = n < cols ? n : cols;
    var m = max;
    if (m == null || m <= 0) {
      m = data.sublist(n - take).reduce((a, b) => a > b ? a : b) * 1.15;
      if (m <= 1) m = 1;
    }
    final rows = (size.height / cell).floor();
    final paint = Paint()..color = color.withValues(alpha: 0.92);
    // 图块顶端高光：深色提亮、浅色压暗，保持"发丝边"观感
    final top = Paint()
      ..color = dark
          ? Color.alphaBlend(Colors.white.withValues(alpha: 0.35), color)
          : Color.alphaBlend(Colors.black.withValues(alpha: 0.22), color);
    // 零/微采样画暗底线块：空闲时图形仍在滚动（时间一直走），
    // 不会显得「冻住」或断档。底线亮度按绝对采样索引微变化：
    // 窗口左移时图案可见地滚动（空闲也有每秒移动观感）。
    for (var i = 0; i < take; i++) {
      final v = data[n - take + i];
      var blocks = (v / m * rows).round();
      // 最新采样靠右
      final x = size.width - (i + 1) * cell;
      if (blocks <= 0) {
        final idx = n - take + i;
        final a = 0.07 + 0.05 * (((idx * 2654435761) >> 8) % 7) / 7.0;
        canvas.drawRect(
          Rect.fromLTWH(x, size.height - cell, block, block),
          Paint()
            ..color = dark
                ? Colors.white.withValues(alpha: a)
                : Colors.black.withValues(alpha: a + 0.02),
        );
        continue;
      }
      if (blocks > rows) blocks = rows;
      for (var k = 0; k < blocks; k++) {
        final y = size.height - (k + 1) * cell;
        canvas.drawRect(
          Rect.fromLTWH(x, y, block, block),
          k == blocks - 1 ? top : paint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_PixelPainter old) => true; // 历史缓冲原地变更：恒重画
}

/// btop mem 盒式像素堆叠图：多层色块按时间堆叠。
class PixelStacked extends StatelessWidget {
  const PixelStacked({super.key, required this.layers, this.dark = true});

  /// 自底向上：(values, color)。
  final List<({List<double> values, Color color})> layers;

  /// 深色主题：影响空图底线取色。
  final bool dark;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _PixelStackedPainter(layers: layers, dark: dark),
      size: Size.infinite,
    );
  }
}

class _PixelStackedPainter extends CustomPainter {
  _PixelStackedPainter({required this.layers, required this.dark});

  static const block = 3.0;
  static const cell = 4.0;

  final List<({List<double> values, Color color})> layers;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    if (layers.isEmpty) return;
    var n = layers.first.values.length;
    for (final l in layers) {
      if (l.values.length < n) n = l.values.length;
    }
    final cols = (size.width / cell).floor();
    if (n == 0 || cols <= 0) {
      if (n == 0) {
        canvas.drawRect(
          Rect.fromLTWH(0, size.height - 1, size.width, 1),
          Paint()
            ..color = dark
                ? Colors.white.withValues(alpha: 0.10)
                : Colors.black.withValues(alpha: 0.12),
        );
      }
      return;
    }
    final take = n < cols ? n : cols;
    var maxTotal = 0.0;
    for (var i = 0; i < take; i++) {
      var running = 0.0;
      for (final l in layers) {
        running += l.values[l.values.length - take + i];
      }
      if (running > maxTotal) maxTotal = running;
    }
    if (maxTotal <= 0) maxTotal = 1;
    final rows = (size.height / cell).floor();
    // 零采样列画暗底线块：空闲/突发间隙图形仍滚动，不断档；
    // 亮度按绝对采样索引微变化，空闲时窗口左移可见。
    for (var i = 0; i < take; i++) {
      final x = size.width - (i + 1) * cell;
      var running = 0.0;
      var drew = false;
      for (final l in layers) {
        final v = l.values[l.values.length - take + i];
        var lo = (running / maxTotal * rows).round();
        var hi = ((running + v) / maxTotal * rows).round();
        if (v > 0 && hi <= lo) hi = lo + 1; // 微值至少一格
        final paint = Paint()..color = l.color.withValues(alpha: 0.9);
        for (var k = lo; k < hi && k < rows; k++) {
          canvas.drawRect(
            Rect.fromLTWH(x, size.height - (k + 1) * cell, block, block),
            paint,
          );
        }
        if (hi > lo) drew = true;
        running += v;
      }
      if (!drew) {
        final idx = n - take + i;
        final a = 0.07 + 0.05 * (((idx * 2654435761) >> 8) % 7) / 7.0;
        canvas.drawRect(
          Rect.fromLTWH(x, size.height - cell, block, block),
          Paint()
            ..color = dark
                ? Colors.white.withValues(alpha: a)
                : Colors.black.withValues(alpha: a + 0.02),
        );
      }
    }
  }

  @override
  bool shouldRepaint(_PixelStackedPainter old) => true; // 历史缓冲原地变更：恒重画，空闲也滚动
}

/// btop 式块状进度条。
class BlockBar extends StatelessWidget {
  const BlockBar({
    super.key,
    required this.fraction,
    required this.color,
    this.blocks = 24,
    this.height = 8,
    this.dark = true,
  });

  /// 0..1
  final double fraction;
  final Color color;
  final int blocks;
  final double height;

  /// 深色主题：影响空格取色（浅色主题用暗色空格）。
  final bool dark;

  @override
  Widget build(BuildContext context) {
    final filled = (fraction.clamp(0, 1) * blocks).round();
    final empty = dark
        ? Colors.white.withValues(alpha: 0.08)
        : Colors.black.withValues(alpha: 0.08);
    return SizedBox(
      height: height,
      child: Row(
        children: [
          for (var i = 0; i < blocks; i++)
            Expanded(
              child: Container(
                margin: const EdgeInsets.symmetric(horizontal: 0.5),
                color: i < filled ? color : empty,
              ),
            ),
        ],
      ),
    );
  }
}
