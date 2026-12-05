import 'dart:async';

import 'package:material_ui/material_ui.dart';

/// 入场动画：延迟 [delay] 毫秒后淡入 + 轻微上浮（仅挂载时播放一次）。
///
/// 用于总览页各盒的交错入场，给静态界面一点"上电"的仪式感。
class FadeIn extends StatefulWidget {
  const FadeIn({super.key, required this.delay, required this.child});

  final int delay;
  final Widget child;

  @override
  State<FadeIn> createState() => _FadeInState();
}

class _FadeInState extends State<FadeIn> {
  bool _shown = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer(Duration(milliseconds: widget.delay), () {
      if (mounted) setState(() => _shown = true);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: _shown ? 1 : 0),
      duration: const Duration(milliseconds: 340),
      curve: Curves.easeOutCubic,
      builder: (context, v, child) => Opacity(
        opacity: v,
        child: Transform.translate(
          offset: Offset(0, (1 - v) * 10),
          child: child,
        ),
      ),
      child: widget.child,
    );
  }
}
