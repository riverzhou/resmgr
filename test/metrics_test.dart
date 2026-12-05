import 'package:flutter_test/flutter_test.dart';
import 'package:resmgr/core/metrics/collector.dart';
import 'package:resmgr/core/metrics/metrics_service.dart';
import 'package:resmgr/core/metrics/models.dart';

class FakeCollector implements ResourceCollector {
  int cpuCalls = 0;

  @override
  Future<SystemInfo> info() async => const SystemInfo(
    osName: 'test',
    hostname: 'h',
    cpuName: 'c',
    logicalCores: 2,
  );

  @override
  Future<CpuStat> cpu() async {
    cpuCalls++;
    return CpuStat(usage: 10.0 * cpuCalls, cores: const [], logicalCores: 2);
  }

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
  test('MemStat 百分比计算', () {
    const m = MemStat(
      totalMiB: 200,
      usedMiB: 100,
      availableMiB: 100,
      swapTotalMiB: 50,
      swapUsedMiB: 25,
    );
    expect(m.usedPct, 50);
    expect(m.swapPct, 50);
  });

  test('MetricsService 推送快照且失败降级', () async {
    final svc = MetricsService(collector: FakeCollector());
    final snaps = <Snapshot>[];
    final sub = svc.stream.listen(snaps.add);
    await svc.start();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await svc.pollFast();
    await Future<void>.delayed(Duration.zero); // 等待广播事件投递
    // 首份快照为骨架（启动即推送，UI 第一帧渲染布局）
    expect(snaps.first.cpu, isNull);
    expect(snaps.first.mem, isNull);
    // 各源逐源推送：带 cpu 的快照不止一份，且数值递增
    final withCpu = snaps.where((s) => s.cpu != null).toList();
    expect(withCpu.length, greaterThanOrEqualTo(2));
    expect(withCpu.last.cpu!.usage, greaterThan(withCpu.first.cpu!.usage));
    await sub.cancel();
    svc.dispose();
  });
}
