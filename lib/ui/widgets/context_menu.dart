import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../theme/palette.dart';

/// 右键菜单条目：动作项或分隔线。
sealed class MenuEntry {
  const MenuEntry();
}

/// 可点击的动作项。[danger] 以危险色显示（如"结束进程"）。
class MenuAction extends MenuEntry {
  const MenuAction({
    required this.label,
    this.icon,
    this.danger = false,
    required this.onTap,
  });

  final String label;
  final IconData? icon;
  final bool danger;
  final VoidCallback onTap;
}

/// 分组分隔线（细线，紧凑间距）。
class MenuDivider extends MenuEntry {
  const MenuDivider();
}

/// 紧凑菜单的尺寸常量（测量与绘制共用）。
class ContextMenuMetrics {
  static const itemHeight = 28.0;
  static const dividerHeight = 9.0; // 分组留白（无线条，纯间距分组）
  static const fontSize = 12.0;
  static const padH = 12.0; // 行左右内边距
  static const padTail = 16.0; // 行右额外留白
  static const iconSize = 13.0;
  static const iconGap = 8.0;
  static const vPadding = 5.0; // 菜单上下内边距
  static const measureSlack = 10.0; // 测量余量（字体回退/渲染差异保险）
  static const accentBar = 2.0; // 悬停时行首强调色条宽
}

/// 紧凑右键菜单卡片：方角、表面色、28px 行高、等宽 12px、悬停强调色高亮、
/// 细边框 + 投影，入场轻微缩放淡入。替代 Material 默认 showMenu
/// （48px 行高 + 大内边距，在高密度表格上非常松垮）。
///
/// 条目文本用 Expanded + ellipsis：菜单宽度为预测量值，文本永不溢出
/// （悬停不改变字重，避免加粗增宽触发 RenderFlex 溢出警示条纹）。
class _ContextMenuCard extends StatefulWidget {
  const _ContextMenuCard({
    required this.palette,
    required this.entries,
    required this.size,
    required this.onSelect,
  });

  final ResmgrPalette palette;
  final List<MenuEntry> entries;
  final Size size;

  /// 点击某个动作项（外层负责关闭并执行）。
  final ValueChanged<MenuAction> onSelect;

  @override
  State<_ContextMenuCard> createState() => _ContextMenuCardState();
}

class _ContextMenuCardState extends State<_ContextMenuCard> {
  int _hover = -1;

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 110),
      curve: Curves.easeOut,
      builder: (context, t, child) => Opacity(
        opacity: t,
        child: Transform.scale(scale: 0.96 + 0.04 * t, child: child),
      ),
      child: Container(
        width: widget.size.width,
        decoration: BoxDecoration(
          color: p.surface,
          borderRadius: BorderRadius.zero,
          border: Border.all(color: p.border),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: p.dark ? 0.5 : 0.18),
              blurRadius: 18,
              offset: const Offset(0, 5),
            ),
          ],
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            vertical: ContextMenuMetrics.vPadding,
          ),
          // Overlay 层没有 Material 提供 DefaultTextStyle：不显式覆盖的话，
          // MaterialApp 的兜底 error 样式（黄色双下划线）会渗进菜单文字。
          child: DefaultTextStyle(
            style: TextStyle(
              color: p.text,
              fontSize: ContextMenuMetrics.fontSize,
              fontFamily: 'monospace',
              decoration: TextDecoration.none,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < widget.entries.length; i++) ...[
                  // 分组用纯间距（无线条）：视觉更干净
                  if (widget.entries[i] is MenuDivider)
                    SizedBox(height: ContextMenuMetrics.dividerHeight)
                  else
                    _item(i, widget.entries[i] as MenuAction),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _item(int index, MenuAction action) {
    final p = widget.palette;
    final hovered = _hover == index;
    final highlight = action.danger ? p.danger : p.accent;
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = index),
      onExit: (_) => setState(() => _hover = -1),
      child: GestureDetector(
        onTap: () => widget.onSelect(action),
        behavior: HitTestBehavior.opaque,
        child: Container(
          height: ContextMenuMetrics.itemHeight,
          padding: const EdgeInsets.symmetric(
            horizontal: ContextMenuMetrics.padH,
          ),
          decoration: BoxDecoration(
            color: hovered ? highlight.withValues(alpha: 0.13) : null,
            borderRadius: BorderRadius.zero,
            // 悬停行首强调色条（未悬停时透明占位，避免跳动）
            border: Border(
              left: BorderSide(
                width: ContextMenuMetrics.accentBar,
                color: hovered ? highlight : Colors.transparent,
              ),
            ),
          ),
          child: Row(
            children: [
              if (action.icon != null) ...[
                Icon(
                  action.icon,
                  size: ContextMenuMetrics.iconSize,
                  color: action.danger
                      ? p.danger
                      : hovered
                      ? p.accent
                      : p.textDim,
                ),
                const SizedBox(width: ContextMenuMetrics.iconGap),
              ],
              // Expanded + ellipsis：预测量宽度万一偏小也只省略，绝不溢出
              Expanded(
                child: Text(
                  action.label,
                  maxLines: 1, // 单行硬约束：任何字体/缩放下都不换行不溢出
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: action.danger ? p.danger : p.text,
                    fontSize: ContextMenuMetrics.fontSize,
                    fontFamily: 'monospace',
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 在 [globalPosition]（全局坐标）处弹出紧凑右键菜单。
///
/// 菜单自动避让屏幕边缘；点击菜单外任意位置关闭；选中动作后关闭并执行。
Future<void> showResmgrContextMenu(
  BuildContext context,
  Offset globalPosition,
  ResmgrPalette palette,
  List<MenuEntry> entries,
) async {
  final overlay = Overlay.maybeOf(context);
  if (overlay == null || entries.isEmpty) return;
  final overlayBox = overlay.context.findRenderObject() as RenderBox?;
  if (overlayBox == null) return;

  // 精确测量菜单尺寸：等宽字体行宽用 TextPainter 量取，避免弹层尺寸跳动。
  final style = const TextStyle(
    fontSize: ContextMenuMetrics.fontSize,
    fontFamily: 'monospace',
  );
  var maxWidth = 0.0;
  var height = ContextMenuMetrics.vPadding * 2 + 2; // 内边距 + 边框
  for (final entry in entries) {
    switch (entry) {
      case MenuDivider():
        height += ContextMenuMetrics.dividerHeight;
      case MenuAction():
        height += ContextMenuMetrics.itemHeight;
        final tp = TextPainter(
          text: TextSpan(text: entry.label, style: style),
          textDirection: TextDirection.ltr,
        )..layout();
        var w =
            ContextMenuMetrics.padH +
            tp.width +
            ContextMenuMetrics.padTail +
            ContextMenuMetrics.measureSlack;
        if (entry.icon != null) {
          w += ContextMenuMetrics.iconSize + ContextMenuMetrics.iconGap;
        }
        if (w > maxWidth) maxWidth = w;
    }
  }
  maxWidth = maxWidth.clamp(112.0, 320.0) + 2; // +边框
  final size = Size(maxWidth, height);

  final local = overlayBox.globalToLocal(globalPosition);
  final maxX = math.max(6.0, overlayBox.size.width - size.width - 6);
  final maxY = math.max(6.0, overlayBox.size.height - size.height - 6);
  final x = local.dx.clamp(6.0, maxX);
  final y = local.dy.clamp(6.0, maxY);

  late OverlayEntry entry;
  final completer = Completer<void>();

  void close([MenuAction? action]) {
    if (entry.mounted) entry.remove();
    if (!completer.isCompleted) completer.complete();
    action?.onTap();
  }

  entry = OverlayEntry(
    builder: (context) => Stack(
      children: [
        // 透明遮罩：点击菜单外任意处关闭（含再次右键）
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => close(),
            onSecondaryTapDown: (_) => close(),
            child: const SizedBox.expand(),
          ),
        ),
        Positioned(
          left: x,
          top: y,
          child: RepaintBoundary(
            key: const ValueKey('ctx-menu'), // test pixel capture anchor
            child: _ContextMenuCard(
              palette: palette,
              entries: entries,
              size: size,
              onSelect: close,
            ),
          ),
        ),
      ],
    ),
  );
  overlay.insert(entry);
  return completer.future;
}
