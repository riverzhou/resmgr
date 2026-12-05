import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'core/metrics/metrics_service.dart';
import 'core/settings.dart';
import 'core/tray/tray_service.dart';
import 'ui/state/app_state.dart';
import 'ui/theme/app_theme.dart';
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
  final Map<String, ThemeData> _themes = {};
  TrayService? _tray;

  @override
  void initState() {
    super.initState();
    SettingsStore.load().then((m) {
      if (mounted) _state.applyLoaded(m);
    });
    // 环境变量 RESMGR_VIEW=0..1 可指定启动页（0 总览 / 1 进程；设置为弹窗）
    final view = int.tryParse(Platform.environment['RESMGR_VIEW'] ?? '');
    if (view != null && view >= 0 && view <= 1) _state.setView(view);
    _service.start();
    // 系统托盘：三个独立项（CPU/GPU/内存），纯 FFI 三端实现。
    _tray = TrayService(() {
      final s = _state.latest;
      return [
        s?.cpu?.usage ?? 0,
        s?.gpus.isNotEmpty == true ? (s!.gpus.first.usage ?? 0) : 0.0,
        s?.mem?.usedPct ?? 0,
      ];
    })..start();
  }

  @override
  void dispose() {
    _tray?.dispose();
    _state.dispose();
    _service.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _state,
      builder: (context, _) {
        final palette = _state.palette;
        // 缓存 ThemeData，避免每秒快照重建主题引起隐式动画抖动
        final theme = _themes.putIfAbsent(palette.name, () {
          return buildTheme(palette);
        });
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
