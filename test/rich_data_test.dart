import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resmgr/core/metrics/collector.dart';
import 'package:resmgr/core/metrics/metrics_service.dart';
import 'package:resmgr/core/metrics/models.dart';
import 'package:resmgr/ui/state/app_state.dart';
import 'package:resmgr/ui/theme/app_theme.dart';
import 'package:resmgr/ui/theme/palette.dart';
import 'package:resmgr/ui/views/overview_view.dart';
import 'package:resmgr/ui/views/processes_view.dart';
import 'package:resmgr/ui/widgets/app_dialog.dart';
import 'package:resmgr/ui/widgets/box_shell.dart';

/// 富数据假采集器：多盘（含无方向速率源的降级盘）、12 网卡、双 GPU
/// （带引擎表）、80 进程（含父子链）、电池——覆盖"数据驱动"分支：
/// 盒内滚动/均分、窄窗 FittedBox 兜底、树/分组/排序重排。
class _RichFake implements ResourceCollector {
  @override
  Future<SystemInfo> info() async => const SystemInfo(
    osName: 'test os',
    hostname: 'rich-host',
    cpuName: 'Test CPU 9900K',
    logicalCores: 16,
  );
  @override
  Future<CpuStat> cpu() async => CpuStat(
    usage: 42.5,
    cores: [for (var i = 0; i < 16; i++) CoreStat(usage: i * 3.0 % 100)],
    logicalCores: 16,
  );
  @override
  Future<MemStat> mem() async => const MemStat(
    totalMiB: 32768,
    usedMiB: 16384,
    buffersMiB: 1024,
    cachedMiB: 4096,
    availableMiB: 12288,
    swapTotalMiB: 8192,
    swapUsedMiB: 512,
  );
  @override
  Future<List<DiskStat>> disks() async => const [
    DiskStat(
      id: 'nvme0n1',
      name: 'NV1',
      readBps: 1048576,
      writeBps: 524288,
      model: 'Test SSD 990',
      sizeBytes: 1000000000000,
      freeBytes: 400000000000,
      tempC: 41,
    ),
    DiskStat(
      id: 'sda',
      name: 'S1',
      readBps: 0,
      writeBps: 0,
      sizeBytes: 2000000000000,
      freeBytes: 1000000000000,
    ),
    // 无方向速率源平台（macOS）降级盘：readBps/writeBps 为 null。
    DiskStat(id: 'disk0', name: 'D0', readBps: null, writeBps: null),
  ];
  @override
  Future<List<NetStat>> nets() async => [
    for (var i = 0; i < 12; i++)
      NetStat(
        iface: 'eth$i',
        downBps: i * 4096.0,
        upBps: i * 2048.0,
        devName: 'Test NIC $i',
        totalDownBytes: 1000000 * (i + 1),
        totalUpBytes: 500000 * (i + 1),
      ),
  ];
  @override
  Future<List<GpuStat>> gpus() async => const [
    GpuStat(
      name: 'Test GPU A',
      usage: 55,
      memUsedMiB: 4096,
      memTotalMiB: 8192,
      tempC: 62,
      powerW: 120,
      engines: {
        '3D': 60.0,
        'Copy': 5.0,
        'VideoDecode': 12.0,
        'VideoEncode': 3.0,
        'Compute': 40.0,
      },
    ),
    GpuStat(
      name: 'Test GPU B',
      usage: 12,
      memUsedMiB: 1024,
      memTotalMiB: 4096,
      tempC: 48,
      engines: {'3D': 15.0, 'Compute': 8.0},
    ),
  ];
  @override
  Future<List<ProcStat>> procs() async => [
    // 根进程链：1 → 2 → 3（树模式有深度），其余为平铺进程。
    const ProcStat(pid: 1, ppid: 0, name: 'system', cpuPct: 1),
    const ProcStat(pid: 2, ppid: 1, name: 'shell', cpuPct: 2),
    const ProcStat(pid: 3, ppid: 2, name: 'worker', cpuPct: 3),
    for (var i = 4; i <= 80; i++)
      ProcStat(
        pid: i,
        ppid: 0,
        name: 'proc$i.exe',
        cpuPct: (i % 50) * 1.0,
        user: 'user$i',
        cmdline: 'C:\\app\\proc$i.exe --flag',
        rssBytes: 1000000 * i,
        memPct: i * 0.1,
        threads: i % 32,
        diskReadBps: i.isEven ? 4096.0 : null,
        diskWriteBps: i.isEven ? 2048.0 : null,
      ),
  ];
  @override
  Future<BatteryStat?> battery() async => const BatteryStat(
    percent: 66,
    charging: false,
    status: 'Discharging',
    timeToEmptyHours: 3.5,
  );
  @override
  Future<bool> kill(int pid) async => true;
}

void main() {
  Future<(AppState, MetricsService)> pump(
    WidgetTester tester,
    Size size,
  ) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final service = MetricsService(
      collector: _RichFake(),
      tick: const Duration(milliseconds: 50),
    );
    final state = AppState(service);
    await service.start();
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(ResmgrPalette.all.first),
        home: Scaffold(body: const SizedBox.shrink()),
      ),
    );
    return (state, service);
  }

  testWidgets('总览页：富数据（3 盘/12 网卡/双 GPU/电池）渲染无异常', (tester) async {
    final (state, service) = await pump(tester, const Size(1440, 900));
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(ResmgrPalette.all.first),
        home: Scaffold(
          body: ListenableBuilder(
            listenable: state,
            builder: (ctx, _) => OverviewView(state: state),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump(const Duration(milliseconds: 1200));

    // 数据确实到位（否则分支没被覆盖，测试等于空跑）。
    expect(state.latest!.disks.length, 3);
    expect(state.latest!.nets.length, 12);
    expect(state.latest!.gpus.length, 2);
    expect(find.text('eth0'), findsOneWidget);
    expect(find.text('eth11'), findsWidgets); // 滚动兜底内仍可达
    expect(tester.takeException(), isNull);

    // 排序/树/分组切换后仍无异常（重排路径）。
    state.toggleTree();
    await tester.pump();
    state.toggleGroupByName();
    await tester.pump();
    expect(tester.takeException(), isNull);

    state.dispose();
    service.dispose();
  });

  testWidgets('进程页：80 进程 + 树/分组/搜索无异常', (tester) async {
    final (state, service) = await pump(tester, const Size(1440, 900));
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(ResmgrPalette.all.first),
        home: Scaffold(
          body: ListenableBuilder(
            listenable: state,
            builder: (ctx, _) => ProcessesView(state: state),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump(const Duration(milliseconds: 1200));
    expect(state.latest!.procs.length, 80);
    expect(tester.takeException(), isNull);

    // 树模式（父子链展开）→ 分组模式 → 搜索过滤 → 清空。
    state.toggleTree();
    await tester.pump();
    expect(tester.takeException(), isNull);
    state.toggleTree();
    state.toggleGroupByName();
    await tester.pump();
    expect(tester.takeException(), isNull);
    state.toggleGroupByName();
    state.setProcessFilter('proc7');
    await tester.pump();
    // 'proc7' 为子串匹配：proc7.exe 与 proc70~79 均命中。
    expect(find.text('proc7.exe'), findsWidgets);
    expect(find.text('proc8.exe'), findsNothing);
    state.setProcessFilter('');
    await tester.pump();
    expect(tester.takeException(), isNull);

    state.dispose();
    service.dispose();
  });

  testWidgets('窄窗兜底：700x560 下两页 FittedBox 缩放不溢出', (tester) async {
    final (state, service) = await pump(tester, const Size(700, 560));
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(ResmgrPalette.all.first),
        home: Scaffold(
          body: ListenableBuilder(
            listenable: state,
            builder: (ctx, _) => OverviewView(state: state),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 1200));
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(ResmgrPalette.all.first),
        home: Scaffold(
          body: ListenableBuilder(
            listenable: state,
            builder: (ctx, _) => ProcessesView(state: state),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 1200));
    expect(tester.takeException(), isNull);

    state.dispose();
    service.dispose();
  });

  testWidgets('高窗口单 GPU/双网卡：各盒走均分铺满分支（无滚动容器）', (tester) async {
    tester.view.physicalSize = const Size(1600, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final service = MetricsService(
      collector: _StretchFake(),
      tick: const Duration(milliseconds: 50),
    );
    final state = AppState(service);
    await service.start();
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(ResmgrPalette.all.first),
        home: Scaffold(
          body: ListenableBuilder(
            listenable: state,
            builder: (ctx, _) => OverviewView(state: state),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 1200));
    // 高度充足：GPU/disks/net/io 盒均走 stretch 分支——盒域内不应出现
    // 滚动容器（CPU 信息面板设计上始终滚动，不在断言范围）。
    for (final t in ['GPU', 'DISKS', 'NET', 'IO']) {
      // 盒标题经 toUpperCase 渲染
      final box = find.ancestor(
        of: find.text(t).first,
        matching: find.byType(BoxShell),
      );
      expect(
        find.descendant(of: box, matching: find.byType(SingleChildScrollView)),
        findsNothing,
        reason: '盒 $t 应走均分铺满分支',
      );
    }
    expect(tester.takeException(), isNull);
    state.dispose();
    service.dispose();
  });

  testWidgets('默认 1440x900：各度量盒不出现滚动容器（无滚动轴）', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final service = MetricsService(
      collector: _StretchFake(),
      tick: const Duration(milliseconds: 50),
    );
    final state = AppState(service);
    await service.start();
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(ResmgrPalette.all.first),
        home: Scaffold(
          body: ListenableBuilder(
            listenable: state,
            builder: (ctx, _) => OverviewView(state: state),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 1200));
    // 用户要求：默认分辨率下所有度量盒不滚屏、无滚动轴（压缩行高档
    // 适配；CPU 信息面板与进程列表设计内滚动，不在断言范围）。
    for (final t in ['GPU', 'MEM', 'DISKS', 'NET', 'IO']) {
      final box = find.ancestor(
        of: find.text(t).first,
        matching: find.byType(BoxShell),
      );
      expect(
        find.descendant(of: box, matching: find.byType(SingleChildScrollView)),
        findsNothing,
        reason: '盒 $t 在 1440x900 不应出现滚动容器',
      );
    }
    expect(tester.takeException(), isNull);
    state.dispose();
    service.dispose();
  });
  testWidgets('详细信息弹窗：超长命令行（>1500 字符）可滚动不溢出', (tester) async {
    tester.view.physicalSize = const Size(1000, 700);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final long = 'C:/Program Files/Long/path/' * 120;
    expect(long.length, greaterThan(1500));
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(ResmgrPalette.all.first),
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: TextButton(
                onPressed: () => showResmgrDialog<void>(
                  context,
                  palette: ResmgrPalette.all.first,
                  title: '详情',
                  content: SingleChildScrollView(child: Text(long)),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    // M1 回归：内容区 Flexible 有界 → 滚动容器生效且无溢出。
    expect(tester.takeException(), isNull);
    expect(find.byType(SingleChildScrollView), findsOneWidget);
    await tester.drag(
      find.byType(SingleChildScrollView),
      const Offset(0, -300),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}

/// 单 GPU + 双网卡 + 三盘：高窗口下各盒走"均分铺满"分支
/// （无 SingleChildScrollView），验证 stretch 路径不溢出。
class _StretchFake implements ResourceCollector {
  @override
  Future<SystemInfo> info() async => const SystemInfo(
    osName: 'test os',
    hostname: 'stretch-host',
    cpuName: 'Test CPU',
    logicalCores: 8,
  );
  @override
  Future<CpuStat> cpu() async => CpuStat(
    usage: 20,
    cores: [for (var i = 0; i < 8; i++) CoreStat(usage: 10.0)],
    logicalCores: 8,
  );
  @override
  Future<MemStat> mem() async =>
      const MemStat(totalMiB: 100, usedMiB: 50, availableMiB: 50);
  @override
  Future<List<DiskStat>> disks() async => const [
    DiskStat(id: 'a', name: 'A', readBps: 1, writeBps: 2),
    DiskStat(id: 'b', name: 'B', readBps: 3, writeBps: 4),
    DiskStat(id: 'c', name: 'C', readBps: 5, writeBps: 6),
  ];
  @override
  Future<List<NetStat>> nets() async => const [
    NetStat(iface: 'eth0', downBps: 1, upBps: 2),
  ];
  @override
  Future<List<GpuStat>> gpus() async => const [
    GpuStat(
      name: 'Test GPU',
      usage: 30,
      memUsedMiB: 100,
      memTotalMiB: 1000,
      engines: {'3D': 30.0, 'Copy': 5.0},
    ),
  ];
  @override
  Future<List<ProcStat>> procs() async => const [
    ProcStat(pid: 1, ppid: 0, name: 'init', cpuPct: 0),
  ];
  @override
  Future<BatteryStat?> battery() async => null;
  @override
  Future<bool> kill(int pid) async => true;
}
