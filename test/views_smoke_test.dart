import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resmgr/core/metrics/metrics_service.dart';
import 'package:resmgr/ui/state/app_state.dart';
import 'package:resmgr/ui/theme/app_theme.dart';
import 'package:resmgr/ui/theme/palette.dart';
import 'package:resmgr/ui/views/overview_view.dart';
import 'package:resmgr/ui/views/performance_view.dart';
import 'package:resmgr/ui/views/processes_view.dart';
import 'package:resmgr/ui/views/settings_view.dart';

import 'metrics_test.dart' show FakeCollector;

/// 视图冒烟测试：四个页面在 fake 采集数据下应能正常构建与重建。
void main() {
  testWidgets('四个视图渲染无异常', (tester) async {
    final service = MetricsService(
      collector: FakeCollector(),
      tick: const Duration(milliseconds: 50),
    );
    final state = AppState(service);
    await service.start();
    await tester.pump();

    Future<void> pumpView(Widget Function(AppState) builder) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildTheme(ResmgrPalette.all.first),
          home: Scaffold(body: builder(state)),
        ),
      );
      await tester.pump(const Duration(milliseconds: 120));
      await tester.pump(const Duration(milliseconds: 120));
    }

    await pumpView((s) => OverviewView(state: s));
    await pumpView((s) => PerformanceView(state: s));
    await pumpView((s) => ProcessesView(state: s));

    // 进程页交互冒烟：排序、树切换、搜索
    await tester.tap(find.text('CPU').first);
    await tester.pump();
    state.toggleTree();
    await tester.pump();
    state.setProcessFilter('');
    await tester.pump();
    state.toggleGroupByName();
    await tester.pump();
    state.toggleGroupByName();
    await tester.pump();

    // 盒可见性：隐藏 CPU 盒后其图标应消失（信息面板图标不同）
    state.toggleBox('cpu');
    await pumpView((s) => OverviewView(state: s));
    expect(find.byIcon(Icons.memory_rounded), findsNothing);
    state.toggleBox('cpu');
    await pumpView((s) => OverviewView(state: s));
    expect(find.byIcon(Icons.memory_rounded), findsOneWidget);

    await pumpView((s) => SettingsView(state: s));

    state.dispose();
    service.dispose();
  });
}