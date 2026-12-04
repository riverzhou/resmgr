import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resmgr/core/metrics/collector.dart';
import 'package:resmgr/core/metrics/metrics_service.dart';
import 'package:resmgr/core/metrics/models.dart';
import 'package:resmgr/ui/state/app_state.dart';
import 'package:resmgr/ui/theme/app_theme.dart';
import 'package:resmgr/ui/theme/palette.dart';
import 'package:resmgr/ui/views/shell.dart';

class _Fake implements ResourceCollector {
  @override
  Future<SystemInfo> info() async =>
      const SystemInfo(osName: 't', hostname: 'h', cpuName: 'c', logicalCores: 4);
  @override
  Future<CpuStat> cpu() async => CpuStat(
        usage: 10,
        cores: [for (var i = 0; i < 4; i++) CoreStat(usage: 5.0 * i)],
        logicalCores: 4,
      );
  @override
  Future<MemStat> mem() async =>
      const MemStat(totalMiB: 100, usedMiB: 50, availableMiB: 50);
  @override
  Future<List<DiskStat>> disks() async => const [];
  @override
  Future<List<NetStat>> nets() async => const [];
  @override
  Future<List<GpuStat>> gpus() async => const [
        GpuStat(name: 'RTX 4090', usage: 5, memUsedMiB: 100, memTotalMiB: 1000),
      ];
  @override
  Future<List<ProcStat>> procs() async => const [];
  @override
  Future<BatteryStat?> battery() async => null;
  @override
  Future<bool> kill(int pid) async => true;
}

void main() {
  testWidgets('外壳总览：CPU 与 GPU 盒左右分栏', (tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final service = MetricsService(collector: _Fake());
    final state = AppState(service);
    await service.start();
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(ResmgrPalette.all.first),
        home: ResmgrShell(state: state),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));

    // btop 布局：CPU 盒在左、信息面板（每核网格 C0）在右
    final cpu = find.text('CPU').first;
    final core = find.text('C0').first;
    expect(cpu, findsOneWidget);
    expect(core, findsOneWidget);
    final cpuRect = tester.getRect(cpu);
    final coreRect = tester.getRect(core);
    debugPrint('cpu=$cpuRect core=$coreRect');
    expect(coreRect.left, greaterThan(cpuRect.left + 400));
    state.dispose();
    service.dispose();
  });
}