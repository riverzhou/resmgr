import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resmgr/core/metrics/collector.dart';
import 'package:resmgr/core/metrics/metrics_service.dart';
import 'package:resmgr/core/metrics/models.dart';
import 'package:resmgr/ui/state/app_state.dart';
import 'package:resmgr/ui/theme/palette.dart';
import 'package:resmgr/ui/widgets/context_menu.dart';

class _MenuFake implements ResourceCollector {
  @override
  Future<SystemInfo> info() async => const SystemInfo(
    osName: 't',
    hostname: 'h',
    cpuName: 'c',
    logicalCores: 2,
  );
  @override
  Future<CpuStat> cpu() async =>
      const CpuStat(usage: 1, cores: [], logicalCores: 2);
  @override
  Future<MemStat> mem() async =>
      const MemStat(totalMiB: 100, usedMiB: 50, availableMiB: 50);
  @override
  Future<List<DiskStat>> disks() async => const [];
  @override
  Future<List<NetStat>> nets() async => const [];
  @override
  Future<List<GpuStat>> gpus() async => const [];
  @override
  Future<List<ProcStat>> procs() async => const [];
  @override
  Future<BatteryStat?> battery() async => null;
  @override
  Future<bool> kill(int pid) async => true;
}

void main() {
  testWidgets('紧凑右键菜单：紧凑行距、点击动作并关闭', (tester) async {
    var tapped = '';
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {},
              child: const Center(child: Text('row')),
            ),
          ),
        ),
      ),
    );

    unawaited(
      showResmgrContextMenu(
        tester.element(find.text('row')),
        const Offset(200, 150),
        ResmgrPalette.darkTheme,
        [
          MenuAction(
            label: '展开',
            icon: Icons.unfold_more_rounded,
            onTap: () => tapped = 'tree',
          ),
          MenuAction(label: '详细信息', onTap: () => tapped = 'details'),
          const MenuDivider(),
          MenuAction(label: '结束进程', danger: true, onTap: () => tapped = 'kill'),
        ],
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('展开'), findsOneWidget);
    expect(find.text('结束进程'), findsOneWidget);

    // 行距紧凑：相邻动作项行高 28px（Material 默认为 48px）
    final r1 = tester.getRect(find.text('展开'));
    final r2 = tester.getRect(find.text('详细信息'));
    expect(r2.top - r1.top, closeTo(28, 1.5));

    await tester.tap(find.text('结束进程'));
    await tester.pumpAndSettle();
    expect(tapped, 'kill');
    // 选中后菜单关闭
    expect(find.text('结束进程'), findsNothing);
  });

  testWidgets('悬停每个菜单项不产生溢出（无警示条纹）', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {},
              child: const Center(child: Text('row')),
            ),
          ),
        ),
      ),
    );

    unawaited(
      showResmgrContextMenu(
        tester.element(find.text('row')),
        const Offset(200, 150),
        ResmgrPalette.darkTheme,
        [
          MenuAction(
            label: '展开',
            icon: Icons.unfold_more_rounded,
            onTap: () {},
          ),
          MenuAction(label: '详细信息', onTap: () {}),
          const MenuDivider(),
          MenuAction(label: '结束进程', danger: true, onTap: () {}),
        ],
      ),
    );
    await tester.pumpAndSettle();

    // 鼠标逐项悬停：旧实现悬停加粗会增宽文本触发 RenderFlex 溢出
    // （黄黑警示条纹）。现在文本 Expanded + ellipsis，悬停只改底色。
    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: const Offset(200, 150));
    for (final label in ['展开', '详细信息', '结束进程']) {
      final center = tester.getCenter(find.text(label));
      await gesture.moveTo(center);
      await tester.pump();
      await gesture.moveTo(center + const Offset(3, 0));
      await tester.pump();
    }
    await gesture.removePointer();
    await tester.pump();

    expect(tester.takeException(), isNull);
  });

  testWidgets('点击菜单外关闭', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {},
              child: const Center(child: Text('row')),
            ),
          ),
        ),
      ),
    );
    unawaited(
      showResmgrContextMenu(
        tester.element(find.text('row')),
        const Offset(200, 150),
        ResmgrPalette.lightTheme,
        [MenuAction(label: '复制 PID', onTap: () {})],
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('复制 PID'), findsOneWidget);

    // 点击菜单外（远离菜单的位置）
    await tester.tapAt(const Offset(700, 550));
    await tester.pumpAndSettle();
    expect(find.text('复制 PID'), findsNothing);
  });

  testWidgets('主题模式：深色/浅色切换即时生效', (tester) async {
    final service = MetricsService(collector: _MenuFake());
    final state = AppState(service);
    addTearDown(state.dispose);
    addTearDown(service.dispose);

    expect(state.themeMode, ThemeMode.dark);
    expect(state.palette.dark, isTrue);

    state.setThemeMode(ThemeMode.light);
    expect(state.palette.dark, isFalse);
    expect(state.palette.name, ResmgrPalette.lightTheme.name);

    state.setThemeMode(ThemeMode.dark);
    expect(state.palette.dark, isTrue);
  });
}
