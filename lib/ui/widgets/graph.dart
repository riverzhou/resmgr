import 'package:material_ui/material_ui.dart';

/// 图形风格（btop symbols 配置项的 Flutter 对应）。
enum GraphStyle { area, line, bars }

/// 通过 InheritedWidget 全局下发图形风格，避免逐调用点传参。
class GraphStyleScope extends InheritedWidget {
  const GraphStyleScope({super.key, required this.style, required super.child});

  final GraphStyle style;

  static GraphStyle of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<GraphStyleScope>()?.style ??
      GraphStyle.area;

  @override
  bool updateShouldNotify(GraphStyleScope old) => old.style != style;
}

/// 自绘渐变面积图：平滑曲线 + 辉光描边 + 悬停十字线。
///
/// [data] 为最近 N 个采样（从旧到新）；[max] 为纵轴上限，
/// 为 null 时按数据自适应（速率类图形用）；
/// [second]/[secondColor] 可选叠加第二条序列（如上/下行速率）。
class SeriesGraph extends StatelessWidget {
  const SeriesGraph({
    super.key,
    required this.data,
    required this.color,
    this.second,
    this.secondColor,
    this.max,
    this.fill = true,
    this.grid = true,
    this.style,
    this.hoverIndex,
    this.onHover,
  });

  final List<double> data;
  final Color color;
  final List<double>? second;
  final Color? secondColor;

  /// 纵轴上限；null = 自适应。
  final double? max;
  final bool fill;
  final bool grid;

  /// 覆盖全局 [GraphStyleScope]；null = 跟随全局。
  final GraphStyle? style;

  /// 悬停点索引（父级通过 [onHover] 维护）。
  final int? hoverIndex;
  final void Function(int? index)? onHover;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onHover: (e) {
        final cb = onHover;
        if (cb == null) return;
        final box = context.findRenderObject() as RenderBox?;
        if (box == null) return;
        cb(indexAt(e.localPosition.dx, box.size.width));
      },
      onExit: (_) => onHover?.call(null),
      child: CustomPaint(
        painter: _GraphPainter(
          data: data,
          second: second,
          color: color,
          secondColor: secondColor ?? color,
          max: max,
          fill: fill,
          grid: grid,
          style: style ?? GraphStyleScope.of(context),
          hoverIndex: hoverIndex,
        ),
        size: Size.infinite,
      ),
    );
  }

  /// 像素 x → 数据索引。
  int? indexAt(double x, double width) {
    final n = data.length;
    if (n == 0 || width <= 0) return null;
    return (x / width * (n - 1)).round().clamp(0, n - 1);
  }
}

class _GraphPainter extends CustomPainter {
  _GraphPainter({
    required this.data,
    required this.second,
    required this.color,
    required this.secondColor,
    required this.max,
    required this.fill,
    required this.grid,
    required this.style,
    required this.hoverIndex,
  });

  final List<double> data;
  final List<double>? second;
  final Color color;
  final Color secondColor;
  final double? max;
  final bool fill;
  final bool grid;
  final GraphStyle style;
  final int? hoverIndex;

  /// 取尾部不超过像素宽度的采样窗口。
  List<double> _view(Size size) {
    final n = data.length;
    if (n == 0) return const [];
    final w = size.width.toInt();
    final take = w <= 1 ? n : (w < n ? w : n);
    return data.sublist(n - take);
  }

  double _resolveMax(List<double> view) {
    final m = max;
    if (m != null && m > 0) return m;
    if (view.isEmpty) return 1;
    var mx = view.first;
    for (final v in view) {
      if (v > mx) mx = v;
    }
    final scaled = mx * 1.25;
    return scaled <= 1 ? 1 : scaled;
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (grid) _paintGrid(canvas, size);
    final view = _view(size);
    if (view.isEmpty) return;
    final m = _resolveMax(view);
    if (style == GraphStyle.bars) {
      _paintBars(canvas, size, view, color, m);
      final sb = second;
      if (sb != null && sb.isNotEmpty) {
        _paintBars(canvas, size, sb.sublist(sb.length - view.length.clamp(1, sb.length)), secondColor, _resolveMax(sb));
      }
      _paintHover(canvas, size, view, m);
      return;
    }
    _paintSeries(canvas, size, view, color, m, primary: true);
    final s = second;
    if (s != null && s.isNotEmpty) {
      final sv = s.length < view.length ? s : s.sublist(s.length - view.length);
      _paintSeries(canvas, size, sv, secondColor, _resolveMax(sv), primary: false);
    }
    _paintHover(canvas, size, view, m);
  }

  void _paintGrid(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.white.withValues(alpha: 0.06)
      ..strokeWidth = 1;
    for (final f in [0.25, 0.5, 0.75]) {
      final y = size.height * f;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
  }

  void _paintSeries(
    Canvas canvas,
    Size size,
    List<double> view,
    Color color,
    double m, {
    required bool primary,
  }) {
    final take = view.length;
    final step = take == 1 ? 0.0 : size.width / (take - 1);
    double yOf(double v) => size.height * (1 - (v / m).clamp(0, 1));

    final path = Path()..moveTo(0, yOf(view.first));
    for (var i = 1; i < take; i++) {
      final x0 = (i - 1) * step, x1 = i * step;
      final y0 = yOf(view[i - 1]), y1 = yOf(view[i]);
      path.quadraticBezierTo(x0, y0, (x0 + x1) / 2, (y0 + y1) / 2);
    }
    path.lineTo((take - 1) * step, yOf(view.last));

    if (fill && style == GraphStyle.area) {
      final fillPath = Path.from(path)
        ..lineTo((take - 1) * step, size.height)
        ..lineTo(0, size.height)
        ..close();
      canvas.drawPath(
        fillPath,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [color.withValues(alpha: 0.32), color.withValues(alpha: 0.02)],
          ).createShader(Offset.zero & size),
      );
    }

    // 辉光 + 主线
    canvas.drawPath(
      path,
      Paint()
        ..color = color.withValues(alpha: primary ? 0.5 : 0.3)
        ..strokeWidth = 3.2
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
    );
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..strokeWidth = primary ? 1.8 : 1.4
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round,
    );

    // 末端亮点
    final lastX = (take - 1) * step;
    final lastY = yOf(view.last);
    canvas.drawCircle(Offset(lastX, lastY), 2.6, Paint()..color = color);
    canvas.drawCircle(
      Offset(lastX, lastY),
      5.5,
      Paint()
        ..color = color.withValues(alpha: 0.25)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3),
    );
  }

  /// 柱状风格：每个采样一根圆角竖条。
  void _paintBars(Canvas canvas, Size size, List<double> view, Color color, double m) {
    final take = view.length;
    final step = take == 1 ? size.width : size.width / (take - 1);
    final barW = (step * 0.7).clamp(1.0, 6.0);
    final paint = Paint()..color = color.withValues(alpha: 0.8);
    for (var i = 0; i < take; i++) {
      final x = take == 1 ? size.width / 2 : i * step;
      final y = size.height * (1 - (view[i] / m).clamp(0, 1));
      final h = size.height - y;
      if (h <= 0.5) continue;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(x - barW / 2, y, barW, h),
          Radius.circular(barW / 2.5),
        ),
        paint,
      );
    }
  }

  void _paintHover(Canvas canvas, Size size, List<double> view, double m) {
    final i = hoverIndex;
    final n = data.length;
    if (i == null || n == 0 || view.isEmpty) return;
    final idx = i - (n - view.length);
    if (idx < 0 || idx >= view.length) return;
    final take = view.length;
    final step = take == 1 ? 0.0 : size.width / (take - 1);
    final x = idx * step;
    canvas.drawLine(
      Offset(x, 0),
      Offset(x, size.height),
      Paint()
        ..color = Colors.white.withValues(alpha: 0.25)
        ..strokeWidth = 1,
    );
    final y = size.height * (1 - (view[idx] / m).clamp(0, 1));
    canvas.drawCircle(Offset(x, y), 3.5, Paint()..color = Colors.white);
    canvas.drawCircle(
      Offset(x, y),
      7,
      Paint()
        ..color = color.withValues(alpha: 0.35)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3),
    );
  }

  @override
  bool shouldRepaint(_GraphPainter old) =>
      old.data != data ||
      old.second != second ||
      old.color != color ||
      old.max != max ||
      old.style != style ||
      old.hoverIndex != hoverIndex;
}

/// 带悬停读数的大图：十字线 + 右上角数值读出（悬停时显示该点，否则显示最新值）。
class ReadoutGraph extends StatefulWidget {
  const ReadoutGraph({
    super.key,
    required this.data,
    required this.color,
    this.second,
    this.secondColor,
    this.max,
    this.formatter,
  });

  final List<double> data;
  final Color color;
  final List<double>? second;
  final Color? secondColor;
  final double? max;
  final String Function(double value)? formatter;

  @override
  State<ReadoutGraph> createState() => _ReadoutGraphState();
}

class _ReadoutGraphState extends State<ReadoutGraph> {
  int? _hover;

  @override
  Widget build(BuildContext context) {
    final n = widget.data.length;
    final idx = _hover != null && _hover! < n ? _hover : null;
    final value = idx != null ? widget.data[idx] : (n == 0 ? null : widget.data.last);
    final fmt = widget.formatter ?? ((v) => v.toStringAsFixed(1));
    return Stack(
      children: [
        SeriesGraph(
          data: widget.data,
          second: widget.second,
          secondColor: widget.secondColor,
          color: widget.color,
          max: widget.max,
          hoverIndex: idx,
          onHover: (i) {
            if (i != _hover) setState(() => _hover = i);
          },
        ),
        if (value != null)
          Positioned(
            top: 2,
            right: 4,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.35),
                borderRadius: BorderRadius.circular(5),
              ),
              child: Text(
                idx == null ? fmt(value) : '${fmt(value)}  @#${n - 1 - idx}',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 10.5,
                  fontFamily: 'monospace',
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// btop 式像素历史图：离散色块自底向上填充（braille 观感）。
class PixelGraph extends StatelessWidget {
  const PixelGraph({super.key, required this.data, required this.color, this.max});

  final List<double> data;
  final Color color;

  /// 纵轴上限；null 自适应。
  final double? max;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _PixelPainter(data: data, color: color, max: max),
      size: Size.infinite,
    );
  }
}

class _PixelPainter extends CustomPainter {
  _PixelPainter({required this.data, required this.color, required this.max});

  static const block = 3.0;
  static const cell = 4.0; // block + gap

  final List<double> data;
  final Color color;
  final double? max;

  @override
  void paint(Canvas canvas, Size size) {
    final n = data.length;
    if (n == 0) return;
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
    final top = Paint()..color = Color.alphaBlend(Colors.white.withValues(alpha: 0.35), color);
    for (var i = 0; i < take; i++) {
      final v = data[n - take + i];
      final blocks = (v / m * rows).round();
      // 最新采样靠右
      final x = size.width - (i + 1) * cell;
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
  bool shouldRepaint(_PixelPainter old) =>
      old.data != data || old.color != color || old.max != max;
}

/// btop mem 盒式像素堆叠图：多层色块按时间堆叠。
class PixelStacked extends StatelessWidget {
  const PixelStacked({super.key, required this.layers});

  /// 自底向上：(values, color)。
  final List<({List<double> values, Color color})> layers;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _PixelStackedPainter(layers: layers),
      size: Size.infinite,
    );
  }
}

class _PixelStackedPainter extends CustomPainter {
  _PixelStackedPainter({required this.layers});

  static const block = 3.0;
  static const cell = 4.0;

  final List<({List<double> values, Color color})> layers;

  @override
  void paint(Canvas canvas, Size size) {
    if (layers.isEmpty) return;
    var n = layers.first.values.length;
    for (final l in layers) {
      if (l.values.length < n) n = l.values.length;
    }
    final cols = (size.width / cell).floor();
    if (n == 0 || cols <= 0) return;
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
    for (var i = 0; i < take; i++) {
      final x = size.width - (i + 1) * cell;
      var running = 0.0;
      for (final l in layers) {
        final v = l.values[l.values.length - take + i];
        final lo = (running / maxTotal * rows).round();
        final hi = ((running + v) / maxTotal * rows).round();
        final paint = Paint()..color = l.color.withValues(alpha: 0.9);
        for (var k = lo; k < hi && k < rows; k++) {
          canvas.drawRect(
            Rect.fromLTWH(x, size.height - (k + 1) * cell, block, block),
            paint,
          );
        }
        running += v;
      }
    }
  }

  @override
  bool shouldRepaint(_PixelStackedPainter old) => old.layers != layers;
}

/// btop 式块状进度条。
class BlockBar extends StatelessWidget {
  const BlockBar({
    super.key,
    required this.fraction,
    required this.color,
    this.blocks = 24,
    this.height = 8,
  });

  /// 0..1
  final double fraction;
  final Color color;
  final int blocks;
  final double height;

  @override
  Widget build(BuildContext context) {
    final filled = (fraction.clamp(0, 1) * blocks).round();
    return SizedBox(
      height: height,
      child: Row(
        children: [
          for (var i = 0; i < blocks; i++)
            Expanded(
              child: Container(
                margin: const EdgeInsets.symmetric(horizontal: 0.5),
                color: i < filled
                    ? color
                    : Colors.white.withValues(alpha: 0.08),
              ),
            ),
        ],
      ),
    );
  }
}

/// 堆叠历史图（btop mem 盒式）：多层色带按时间堆叠填充。
///
/// [layers] 自底向上；各层 [values] 长度应一致（不一致时按最短对齐）。
class StackedHistoryGraph extends StatelessWidget {
  const StackedHistoryGraph({
    super.key,
    required this.layers,
    this.max,
    this.grid = true,
  });

  final List<({List<double> values, Color color, String label})> layers;
  final double? max;
  final bool grid;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _StackedPainter(layers: layers, max: max, grid: grid),
      size: Size.infinite,
    );
  }
}

class _StackedPainter extends CustomPainter {
  _StackedPainter({required this.layers, required this.max, required this.grid});

  final List<({List<double> values, Color color, String label})> layers;
  final double? max;
  final bool grid;

  @override
  void paint(Canvas canvas, Size size) {
    if (layers.isEmpty) return;
    var n = layers.first.values.length;
    for (final l in layers) {
      if (l.values.length < n) n = l.values.length;
    }
    if (n == 0) return;
    final take = n.clamp(1, size.width.toInt().clamp(1, n));
    final step = take == 1 ? 0.0 : size.width / (take - 1);

    // 各层累计上界
    final cum = List<List<double>>.generate(
      layers.length,
      (_) => List<double>.filled(take, 0),
    );
    var maxTotal = 0.0;
    for (var i = 0; i < take; i++) {
      var running = 0.0;
      for (var li = 0; li < layers.length; li++) {
        final src = layers[li].values;
        running += src[src.length - take + i];
        cum[li][i] = running;
      }
      if (running > maxTotal) maxTotal = running;
    }
    final m = (max != null && max! > 0)
        ? max!
        : (maxTotal * 1.15 <= 1 ? 1 : maxTotal * 1.15);

    if (grid) {
      final gp = Paint()
        ..color = Colors.white.withValues(alpha: 0.06)
        ..strokeWidth = 1;
      for (final f in [0.25, 0.5, 0.75]) {
        final y = size.height * f;
        canvas.drawLine(Offset(0, y), Offset(size.width, y), gp);
      }
    }

    for (var li = 0; li < layers.length; li++) {
      final path = Path();
      for (var i = 0; i < take; i++) {
        final x = i * step;
        final y = size.height * (1 - (cum[li][i] / m).clamp(0, 1));
        if (i == 0) {
          path.moveTo(x, y);
        } else {
          path.lineTo(x, y);
        }
      }
      for (var i = take - 1; i >= 0; i--) {
        final x = i * step;
        final lower = li == 0 ? 0.0 : cum[li - 1][i];
        final y = size.height * (1 - (lower / m).clamp(0, 1));
        path.lineTo(x, y);
      }
      path.close();
      canvas.drawPath(path, Paint()..color = layers[li].color.withValues(alpha: 0.8));
    }
  }

  @override
  bool shouldRepaint(_StackedPainter old) =>
      old.layers != layers || old.max != max;
}

/// btop 风格的每核竖条网格（悬停显示核号/占用/频率）。
class CoreBars extends StatelessWidget {
  const CoreBars({super.key, required this.values, required this.colorFor, this.tooltipFor});

  final List<double> values;
  final Color Function(double pct) colorFor;
  final String Function(int index, double pct)? tooltipFor;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 4,
      runSpacing: 4,
      children: [
        for (var i = 0; i < values.length; i++)
          Tooltip(
            message: tooltipFor?.call(i, values[i]) ?? '#$i',
            child: _CoreBar(pct: values[i], color: colorFor(values[i])),
          ),
      ],
    );
  }
}

class _CoreBar extends StatelessWidget {
  const _CoreBar({required this.pct, required this.color});

  final double pct;
  final Color color;

  @override
  Widget build(BuildContext context) {
    const h = 44.0;
    const w = 9.0;
    final frac = (pct / 100).clamp(0.0, 1.0);
    return SizedBox(
      width: w,
      height: h,
      child: Stack(
        children: [
          Container(
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.07),
              borderRadius: BorderRadius.circular(3),
            ),
          ),
          Align(
            alignment: Alignment.bottomCenter,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 240),
              curve: Curves.easeOut,
              height: h * frac,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.bottomCenter,
                  end: Alignment.topCenter,
                  colors: [color.withValues(alpha: 0.65), color],
                ),
                borderRadius: BorderRadius.circular(3),
                boxShadow: frac > 0.02
                    ? [BoxShadow(color: color.withValues(alpha: 0.45), blurRadius: 6)]
                    : null,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 水平分段堆叠条（内存 used/cached/available 等）。
class StackedBar extends StatelessWidget {
  const StackedBar({super.key, required this.segments, this.height = 10});

  /// (值, 颜色, 标签) 列表，按总长归一化。
  final List<({double value, Color color, String label})> segments;
  final double height;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final total = segments.fold<double>(0, (a, s) => a + s.value);
        if (total <= 0) {
          return Container(
            height: height,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.06),
              borderRadius: BorderRadius.circular(5),
            ),
          );
        }
        return ClipRRect(
          borderRadius: BorderRadius.circular(5),
          child: SizedBox(
            height: height,
            child: Row(
              children: [
                for (final s in segments)
                  if (s.value > 0)
                    Tooltip(
                      message: '${s.label} ${(s.value / total * 100).toStringAsFixed(0)}%',
                      child: Container(
                        width: constraints.maxWidth * s.value / total,
                        color: s.color,
                      ),
                    ),
              ],
            ),
          ),
        );
      },
    );
  }
}