import 'package:material_ui/material_ui.dart';

import '../theme/palette.dart';

/// 总览盒壳：圆角渐变表面 + 悬停辉光 + 头部（图标/标题/右侧值）+ 内容区。
/// 鼠标优先：左键点击 [onTap]，右键 [onSecondaryTap]。
class BoxShell extends StatefulWidget {
  const BoxShell({
    super.key,
    required this.palette,
    required this.title,
    required this.icon,
    this.trailing,
    this.child,
    this.onTap,
    this.onSecondaryTap,
    this.padding = const EdgeInsets.fromLTRB(14, 10, 14, 12),
  });

  final ResmgrPalette palette;
  final String title;
  final IconData icon;
  final Widget? trailing;
  final Widget? child;
  final VoidCallback? onTap;
  final VoidCallback? onSecondaryTap;
  final EdgeInsets padding;

  @override
  State<BoxShell> createState() => _BoxShellState();
}

class _BoxShellState extends State<BoxShell> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        onSecondaryTap: widget.onSecondaryTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
          padding: widget.padding,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [p.surface, p.surfaceAlt],
            ),
            // btop 方角盒
            borderRadius: BorderRadius.zero,
            border: Border.all(
              color: _hover ? p.accent.withValues(alpha: 0.55) : p.border,
            ),
            boxShadow: [
              if (_hover)
                BoxShadow(
                  color: p.accent.withValues(alpha: 0.18),
                  blurRadius: 18,
                  spreadRadius: 1,
                )
              else
                BoxShadow(
                  color: Colors.black.withValues(alpha: p.dark ? 0.35 : 0.08),
                  blurRadius: 10,
                  offset: const Offset(0, 3),
                ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Icon(widget.icon, size: 15, color: p.accent),
                  const SizedBox(width: 7),
                  Text(
                    widget.title.toUpperCase(),
                    style: TextStyle(
                      color: p.textDim,
                      fontSize: 11,
                      letterSpacing: 1.4,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const Spacer(),
                  if (widget.trailing != null) widget.trailing!,
                ],
              ),
              const SizedBox(height: 8),
              Container(height: 1, color: p.border),
              const SizedBox(height: 8),
              if (widget.child != null) widget.child!,
            ],
          ),
        ),
      ),
    );
  }
}

/// 表格外观的"头部芯片"：小圆角标签显示实时值。
class ValueChip extends StatelessWidget {
  const ValueChip({super.key, required this.palette, required this.text, this.color});

  final ResmgrPalette palette;
  final String text;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final c = color ?? palette.accent;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(7),
        border: Border.all(color: c.withValues(alpha: 0.35)),
      ),
      child: Text(
        text,
        style: TextStyle(
          color: c,
          fontSize: 12,
          fontWeight: FontWeight.w600,
          fontFamily: 'monospace',
        ),
      ),
    );
  }
}