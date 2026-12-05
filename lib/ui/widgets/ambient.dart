import 'package:material_ui/material_ui.dart';

import '../theme/palette.dart';

/// 环境光背景：两团低透明度径向辉光，给界面增加空间层次。
/// 深色主题明显一些；浅色主题用更淡的冷色晕染，保持纸面干净。
class AmbientBackground extends StatelessWidget {
  const AmbientBackground({super.key, required this.palette});

  final ResmgrPalette palette;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: CustomPaint(
        painter: _AmbientPainter(palette),
        size: Size.infinite,
      ),
    );
  }
}

class _AmbientPainter extends CustomPainter {
  _AmbientPainter(this.palette);

  final ResmgrPalette palette;

  @override
  void paint(Canvas canvas, Size size) {
    void glow(Offset center, double radius, Color color) {
      canvas.drawCircle(
        center,
        radius,
        Paint()
          ..shader = RadialGradient(colors: [color, color.withValues(alpha: 0)])
              .createShader(Rect.fromCircle(center: center, radius: radius)),
      );
    }

    glow(
      Offset(size.width * 0.18, -size.height * 0.1),
      size.width * 0.55,
      palette.accent.withValues(alpha: palette.dark ? 0.07 : 0.05),
    );
    glow(
      Offset(size.width * 0.92, size.height * 1.05),
      size.width * 0.5,
      palette.accent2.withValues(alpha: palette.dark ? 0.06 : 0.045),
    );
  }

  @override
  bool shouldRepaint(_AmbientPainter old) => old.palette != palette;
}
