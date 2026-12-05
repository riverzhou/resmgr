import 'dart:io';

import 'collectors/linux_collector.dart';
import 'collectors/macos_collector.dart';
import 'collectors/windows_collector.dart';
import 'models.dart';

/// 平台资源采集器接口。
///
/// 每个实现只负责"取一次当前值"，需要差分（速率/百分比）的指标在实现内部
/// 保存上一次采样状态。任何一项采集失败应抛出异常，由 [MetricsService]
/// 捕获并保留上一次的值（优雅降级）。
abstract interface class ResourceCollector {
  /// 静态系统信息（操作系统、CPU 型号、核心数、GPU 名称、开机时间）。
  Future<SystemInfo> info();

  Future<CpuStat> cpu();
  Future<MemStat> mem();
  Future<List<DiskStat>> disks();
  Future<List<NetStat>> nets();
  Future<List<GpuStat>> gpus();
  Future<List<ProcStat>> procs();

  /// 电池信息；无电池（台式机）返回 null。
  Future<BatteryStat?> battery();

  /// 结束进程（先温和请求，失败再强杀）。返回是否成功发出终止。
  Future<bool> kill(int pid);
}

/// 按当前平台创建采集器。
ResourceCollector createCollector() {
  if (Platform.isWindows) return WindowsCollector();
  if (Platform.isLinux) return LinuxCollector();
  if (Platform.isMacOS) return MacOSCollector();
  throw UnsupportedError('resmgr 不支持当前平台: ${Platform.operatingSystem}');
}
