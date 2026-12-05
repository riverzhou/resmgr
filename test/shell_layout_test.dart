import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resmgr/core/metrics/collector.dart';
import 'package:resmgr/core/metrics/metrics_service.dart';
import 'package:resmgr/core/metrics/models.dart';
import 'package:resmgr/ui/state/app_state.dart';
import 'package:resmgr/ui/theme/app_theme.dart';
import 'package:resmgr/ui/theme/palette.dart';
import 'package:resmgr/ui/views/overview_view.dart';
import 'package:resmgr/ui/views/shell.dart';

class _Fake implements ResourceCollector {
  @override
  Future<SystemInfo> info() async => const SystemInfo(
    osName: 't',
    hostname: 'h',
    cpuName: 'c',
    logicalCores: 4,
  );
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

/// 双网卡 fake：验证 net 盒竖排（一张网卡一行）。
class _NetFake implements ResourceCollector {
  @override
  Future<SystemInfo> info() async => const SystemInfo(
    osName: 't',
    hostname: 'h',
    cpuName: 'c',
    logicalCores: 4,
  );
  @override
  Future<CpuStat> cpu() async =>
      const CpuStat(usage: 1, cores: [], logicalCores: 4);
  @override
  Future<MemStat> mem() async =>
      const MemStat(totalMiB: 100, usedMiB: 50, availableMiB: 50);
  @override
  Future<List<DiskStat>> disks() async => const [];
  @override
  Future<List<NetStat>> nets() async => const [
    NetStat(
      iface: 'eth0',
      downBps: 1024,
      upBps: 512,
      totalDownBytes: 1048576,
      totalUpBytes: 524288,
    ),
    NetStat(iface: 'wlan0', downBps: 2048, upBps: 1024),
  ];
  @override
  Future<List<GpuStat>> gpus() async => const [];
  @override
  Future<List<ProcStat>> procs() async => const [];
  @override
  Future<BatteryStat?> battery() async => null;
  @override
  Future<bool> kill(int pid) async => true;
}

/// 64 核 fake：验证超多核心时每核网格正确显示。
class _Core64Fake implements ResourceCollector {
  @override
  Future<SystemInfo> info() async => const SystemInfo(
    osName: 't',
    hostname: 'h',
    cpuName: 'c',
    logicalCores: 64,
  );
  @override
  Future<CpuStat> cpu() async => CpuStat(
    usage: 10,
    cores: [for (var i = 0; i < 64; i++) CoreStat(usage: 1.0 * i)],
    logicalCores: 64,
  );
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
  testWidgets('外壳总览：CPU 盒与信息面板左右分栏', (tester) async {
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
    expect(coreRect.left, greaterThan(cpuRect.left + 300));
    state.dispose();
    service.dispose();
  });

  testWidgets('设置弹窗：页签行齿轮按钮打开对话框', (tester) async {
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
    // 页签行右侧齿轮 → 设置弹窗
    await tester.tap(find.byIcon(Icons.settings_rounded));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('设置'), findsOneWidget);
    expect(find.text('主题'), findsOneWidget);
    expect(find.text('跟随系统'), findsOneWidget);
    expect(find.text('总览盒（布局预设）'), findsOneWidget);
    state.dispose();
    service.dispose();
  });

  testWidgets('net 盒：一张网卡一行竖排（不并列）', (tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final service = MetricsService(collector: _NetFake());
    final state = AppState(service);
    await service.start();
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(ResmgrPalette.all.first),
        home: ResmgrShell(state: state),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));

    final a = find.text('eth0').first;
    final b = find.text('wlan0').first;
    expect(a, findsOneWidget);
    expect(b, findsOneWidget);
    final ra = tester.getRect(a);
    final rb = tester.getRect(b);
    // 竖排：第二行在第一行下方，且左缘对齐（同一列）
    expect(rb.top, greaterThan(ra.bottom));
    expect(rb.left, closeTo(ra.left, 2));
    state.dispose();
    service.dispose();
  });

  testWidgets('CPU 信息面板：64 核网格正确显示不溢出', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final service = MetricsService(collector: _Core64Fake());
    final state = AppState(service);
    await service.start();
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(ResmgrPalette.all.first),
        home: Scaffold(body: OverviewView(state: state)),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));

    // 首核与末核都在网格中（固定档位：64 核 → 8 列档双行单元格，
    // 面板内滚动，不溢出）
    expect(find.text('C0'), findsOneWidget);
    expect(find.text('C63'), findsOneWidget);
    expect(tester.takeException(), isNull);
    state.dispose();
    service.dispose();
  });
}
