import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'core/metrics/metrics_service.dart';
import 'core/settings.dart';
import 'ui/state/app_state.dart';
import 'ui/theme/app_theme.dart';
import 'ui/theme/palette.dart';
import 'ui/views/shell.dart';

/// resmgr 入口。
void main() {
  runApp(const ResmgrApp());
}

class ResmgrApp extends StatefulWidget {
  const ResmgrApp({super.key});

  @override
  State<ResmgrApp> createState() => _ResmgrAppState();
}

class _ResmgrAppState extends State<ResmgrApp> {
  final MetricsService _service = MetricsService();
  late final AppState _state = AppState(_service);
  final Map<int, ThemeData> _themes = {};

  @override
  void initState() {
    super.initState();
    SettingsStore.load().then((m) {
      if (mounted) _state.applyLoaded(m);
    });
    // 环境变量 RESMGR_VIEW=0..3 可指定启动页（调试/用户直达）
    final view = int.tryParse(Platform.environment['RESMGR_VIEW'] ?? '');
    if (view != null && view >= 0 && view <= 3) _state.setView(view);
    _service.start();
  }

  @override
  void dispose() {
    _state.dispose();
    _service.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _state,
      builder: (context, _) {
        final index = _state.paletteIndex.clamp(0, ResmgrPalette.all.length - 1);
        // 缓存 ThemeData，避免每秒快照重建主题引起隐式动画抖动
        final theme = _themes.putIfAbsent(index, () => buildTheme(ResmgrPalette.all[index]));
        return MaterialApp(
          title: 'resmgr',
          debugShowCheckedModeBanner: false,
          theme: theme,
          home: ResmgrShell(state: _state),
        );
      },
    );
  }
}