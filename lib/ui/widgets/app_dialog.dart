import 'package:material_ui/material_ui.dart';

import '../theme/palette.dart';

/// 应用方角对话框：标题栏（图标 + 标题 + 关闭）+ 渐变分隔线 + 内容 + 底部动作。
///
/// 与设置弹窗同一视觉族：方角、表面色、细边框、投影；替代默认 AlertDialog
/// （其默认标题字号/内边距与应用的高密度等宽风格不搭）。
Future<T?> showResmgrDialog<T>(
  BuildContext context, {
  required ResmgrPalette palette,
  required String title,
  IconData icon = Icons.info_rounded,
  double width = 480,
  required Widget content,
  List<Widget> actions = const [],
}) {
  final p = palette;
  return showDialog<T>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: p.dark ? 0.55 : 0.35),
    builder: (context) => LayoutBuilder(
      builder: (context, c) => Center(
        child: Material(
          color: p.surface,
          child: Container(
            // 宽度受屏幕约束 clamp，极窄窗口不裁切。
            width: width.clamp(320.0, (c.maxWidth - 32).clamp(320.0, width)),
            decoration: BoxDecoration(
              border: Border.all(color: p.border),
              borderRadius: BorderRadius.zero,
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: p.dark ? 0.5 : 0.18),
                  blurRadius: 32,
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // 标题栏
                SizedBox(
                  height: 38,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Row(
                      children: [
                        Icon(icon, size: 15, color: p.accent),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            title,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: p.text,
                              fontSize: 13,
                              letterSpacing: 1.0,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        GestureDetector(
                          onTap: () => Navigator.pop(context),
                          child: MouseRegion(
                            cursor: SystemMouseCursors.click,
                            child: Icon(
                              Icons.close_rounded,
                              size: 16,
                              color: p.textDim,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                // 强调色渐隐分隔线（与盒壳一致）
                Container(
                  height: 1,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [
                        p.accent.withValues(alpha: 0.55),
                        p.border.withValues(alpha: 0.9),
                        p.border.withValues(alpha: 0.25),
                      ],
                    ),
                  ),
                ),
                // 内容：Flexible 给有界高度（非 flex 子级在 Column 中
                // 收无界高度约束，长命令行会溢出且滚动失效）。
                Flexible(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                    child: content,
                  ),
                ),
                // 动作区
                if (actions.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        for (final a in actions)
                          Padding(
                            padding: const EdgeInsets.only(left: 6),
                            child: a,
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

/// 对话框内的小方角按钮（与工具栏芯片同族）。
class DialogButton extends StatelessWidget {
  const DialogButton({
    super.key,
    required this.palette,
    required this.label,
    required this.onTap,
    this.accent,
    this.danger = false,
  });

  final ResmgrPalette palette;
  final String label;
  final VoidCallback onTap;

  /// 强调色；null 时用普通文字色。
  final Color? accent;

  /// 危险色文字（如"结束进程"）。
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final p = palette;
    final color = danger ? p.danger : accent ?? p.textDim;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: danger
              ? p.danger.withValues(alpha: 0.10)
              : accent != null
              ? accent!.withValues(alpha: 0.12)
              : p.text.withValues(alpha: 0.04),
          borderRadius: BorderRadius.zero,
          border: Border.all(
            color: danger
                ? p.danger.withValues(alpha: 0.45)
                : accent != null
                ? accent!.withValues(alpha: 0.45)
                : p.border,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(color: color, fontSize: 12, fontFamily: 'monospace'),
        ),
      ),
    );
  }
}
