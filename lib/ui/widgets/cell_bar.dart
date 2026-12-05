import 'package:material_ui/material_ui.dart';

/// 单元格内的背景占用条（任务管理器式）：文字叠在半透明占用条上。
class CellBar extends StatelessWidget {
  const CellBar({
    super.key,
    required this.pct,
    required this.color,
    required this.child,
    this.height = 22,
  });

  /// 0..100
  final double pct;
  final Color color;
  final Widget child;
  final double height;

  @override
  Widget build(BuildContext context) {
    final frac = (pct / 100).clamp(0.0, 1.0);
    return SizedBox(
      height: height,
      child: LayoutBuilder(
        builder: (context, c) => Stack(
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 240),
              curve: Curves.easeOut,
              width: c.maxWidth * frac,
              height: height,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [
                    color.withValues(alpha: 0.38),
                    color.withValues(alpha: 0.16),
                  ],
                ),
                // 方角：与总览块条/盒壳一致
                borderRadius: BorderRadius.zero,
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Center(child: child),
            ),
          ],
        ),
      ),
    );
  }
}
