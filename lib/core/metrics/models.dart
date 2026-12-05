// resmgr 指标数据模型（全部为不可变快照）。
//
// 约定：
// - 百分比一律 0..100 的 double（进程 CPU% 为单核基准，可 >100）；
// - 速率一律 "每秒" 单位（B/s、Bytes/s）；
// - 容量一律字节（bytes）；
// - 可空字段表示该平台/设备不支持，UI 需优雅隐藏。

class CoreStat {
  const CoreStat({required this.usage, this.freqMhz});

  final double usage;
  final double? freqMhz;
}

class CpuStat {
  const CpuStat({
    required this.usage,
    required this.cores,
    required this.logicalCores,
    this.freqMhz,
    this.tempC,
    this.loadAvg = const [],
  });

  final double usage;
  final List<CoreStat> cores;
  final int logicalCores;
  final double? freqMhz;
  final double? tempC;

  /// 1 / 5 / 15 分钟负载。
  final List<double> loadAvg;

  @override
  String toString() =>
      'CPU ${usage.toStringAsFixed(1)}% | ${cores.length} cores | '
      'freq=${freqMhz?.toStringAsFixed(0) ?? '?'}MHz temp=${tempC?.toStringAsFixed(1) ?? '?'}C '
      'load=${loadAvg.join('/')}';
}

class MemStat {
  const MemStat({
    required this.totalMiB,
    required this.usedMiB,
    required this.availableMiB,
    this.cachedMiB,
    this.buffersMiB,
    this.swapTotalMiB,
    this.swapUsedMiB,
  });

  final int totalMiB;
  final int usedMiB;
  final int availableMiB;
  final int? cachedMiB;
  final int? buffersMiB;
  final int? swapTotalMiB;
  final int? swapUsedMiB;

  double get usedPct => totalMiB == 0 ? 0 : usedMiB / totalMiB * 100;
  double get swapPct =>
      (swapTotalMiB ?? 0) == 0 ? 0 : (swapUsedMiB ?? 0) / swapTotalMiB! * 100;

  @override
  String toString() =>
      'MEM $usedMiB/$totalMiB MiB (${usedPct.toStringAsFixed(0)}%) avail=$availableMiB MiB '
      'cache=${cachedMiB ?? '?'} MiB swap=${swapUsedMiB ?? 0}/${swapTotalMiB ?? 0} MiB';
}

class DiskStat {
  const DiskStat({
    required this.id,
    required this.name,
    required this.readBps,
    required this.writeBps,
    this.model,
    this.sizeBytes,
    this.freeBytes,
    this.tempC,
  });

  final String id;
  final String name;

  /// 读/写速率（B/s）。平台无方向速率源时为 null（如 macOS iostat
  /// 仅有 KB/t、tps、MB/s 总量列），UI 优雅隐藏，绝不显示假数据。
  final double? readBps;
  final double? writeBps;
  final String? model;
  final int? sizeBytes;
  final int? freeBytes;
  final double? tempC;

  double get usedPct => (sizeBytes ?? 0) == 0
      ? 0
      : (sizeBytes! - (freeBytes ?? 0)) / sizeBytes! * 100;

  @override
  String toString() =>
      'DISK $name R=${readBps?.toStringAsFixed(0) ?? '?'}B/s W=${writeBps?.toStringAsFixed(0) ?? '?'}B/s '
      'used=${usedPct.toStringAsFixed(0)}%${tempC == null ? '' : ' temp=${tempC!.toStringAsFixed(0)}C'}';
}

class NetStat {
  const NetStat({
    required this.iface,
    required this.downBps,
    required this.upBps,
    this.devName,
    this.totalDownBytes,
    this.totalUpBytes,
  });

  final String iface;

  /// 网卡硬件设备名（DriverDesc），与连接友好名并列展示。
  final String? devName;
  final double downBps;
  final double upBps;
  final int? totalDownBytes;
  final int? totalUpBytes;

  @override
  String toString() =>
      'NET $iface down=${downBps.toStringAsFixed(0)}B/s up=${upBps.toStringAsFixed(0)}B/s '
      'total=${totalDownBytes ?? 0}/${totalUpBytes ?? 0}B';
}

class GpuStat {
  const GpuStat({
    required this.name,
    this.usage,
    this.memUsedMiB,
    this.memTotalMiB,
    this.tempC,
    this.powerW,
    this.memUtilPct,
    this.fanPct,
    this.clockMhz,
    this.engines = const {},
  });

  final String name;

  /// 总体占用 0..100。
  final double? usage;
  final int? memUsedMiB;
  final int? memTotalMiB;
  final double? tempC;
  final double? powerW;

  /// 显存控制器占用 0..100（nvidia-smi utilization.memory）。
  final double? memUtilPct;

  /// 风扇转速百分比（无风扇设备为 null）。
  final double? fanPct;

  /// 当前核心频率 MHz。
  final double? clockMhz;

  /// 每引擎占用（键如 3D / Copy / VideoDecode / VideoEncode / Compute）。
  final Map<String, double> engines;

  double get memPct =>
      (memTotalMiB ?? 0) == 0 ? 0 : (memUsedMiB ?? 0) / memTotalMiB! * 100;

  @override
  String toString() =>
      'GPU $name ${usage?.toStringAsFixed(0) ?? '?'}% '
      'vram=${memUsedMiB ?? '?'}/${memTotalMiB ?? '?'}MiB '
      'temp=${tempC?.toStringAsFixed(0) ?? '?'}C engines=$engines';
}

class ProcStat {
  const ProcStat({
    required this.pid,
    required this.ppid,
    required this.name,
    required this.cpuPct,
    this.user,
    this.cmdline,
    this.rssBytes,
    this.memPct,
    this.threads,
    this.diskReadBps,
    this.diskWriteBps,
  });

  final int pid;
  final int ppid;
  final String name;
  final double cpuPct;
  final String? user;
  final String? cmdline;
  final int? rssBytes;
  final double? memPct;
  final int? threads;

  /// 每进程存储读写速率（Linux /proc/[pid]/io；其他平台为 null）。
  final double? diskReadBps;
  final double? diskWriteBps;

  @override
  String toString() =>
      'PID $pid $name cpu=${cpuPct.toStringAsFixed(1)}% '
      'mem=${rssBytes == null ? '?' : (rssBytes! / 1024 / 1024).toStringAsFixed(0)}MiB '
      'th=${threads ?? '?'} user=${user ?? '?'}';
}

class BatteryStat {
  const BatteryStat({
    required this.percent,
    required this.charging,
    this.status,
    this.timeToEmptyHours,
    this.timeToFullHours,
  });

  /// 0..100
  final int percent;

  /// 是否正在充电（含 "已充满/接通电源" 归一为 false 充电态由 status 区分）。
  final bool charging;

  /// 原始状态描述（如 Discharging / Charging / Full）。
  final String? status;
  final double? timeToEmptyHours;
  final double? timeToFullHours;

  @override
  String toString() =>
      'BAT $percent% ${charging ? '充电中' : '放电/接通'}${status == null ? '' : ' ($status)'}'
      '${timeToEmptyHours == null ? '' : ' 余 ${timeToEmptyHours!.toStringAsFixed(1)}h'}';
}

class SystemInfo {
  const SystemInfo({
    required this.osName,
    required this.hostname,
    required this.cpuName,
    required this.logicalCores,
    this.physicalCores,
    this.gpuNames = const [],
    this.bootTime,
  });

  final String osName;
  final String hostname;
  final String cpuName;
  final int logicalCores;
  final int? physicalCores;
  final List<String> gpuNames;
  final DateTime? bootTime;

  @override
  String toString() =>
      '$osName @ $hostname | $cpuName (${logicalCores}C) | gpu=${gpuNames.join(', ')}';
}

/// 一次完整采样快照。
///
/// [info] 可空：启动初期系统信息（静态 WMID 查询）尚未返回时，
/// 服务会先推送一份"骨架快照"让 UI 立即渲染布局，随后逐步填充数据。
class Snapshot {
  const Snapshot({
    required this.at,
    this.info,
    this.cpu,
    this.mem,
    this.disks = const [],
    this.nets = const [],
    this.gpus = const [],
    this.procs = const [],
    this.battery,
    this.slow = false,
  });

  final DateTime at;
  final SystemInfo? info;
  final CpuStat? cpu;
  final MemStat? mem;
  final List<DiskStat> disks;
  final List<NetStat> nets;
  final List<GpuStat> gpus;
  final List<ProcStat> procs;

  /// 慢组（procs）快照标志：仅用于区分推送来源；UI 历史缓冲由
  /// 自身 1s 定时器按 tick 设置采样（与快照推送节奏解耦），不据此过滤。
  final bool slow;

  /// 笔记本电池；台式机为 null。
  final BatteryStat? battery;
}
