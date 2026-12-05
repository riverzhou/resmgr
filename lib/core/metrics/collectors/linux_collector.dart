import 'dart:io';

import '../collector.dart';
import '../models.dart';
import '../../util/shell.dart';

/// Linux 采集器：全部读取 /proc 与 /sys 伪文件，无外部命令依赖（df 除外）。
class LinuxCollector implements ResourceCollector {
  final Shell _shell = const Shell();

  // 差分状态：label/键 -> 上次原始计数
  Map<String, List<int>> _prevCpuStat = const {};
  Map<String, List<int>> _prevDisk = const {};
  Map<String, List<int>> _prevNet = const {};
  Map<int, List<int>> _prevProc = const {};
  Map<int, List<int>> _prevProcIo = const {};
  DateTime _prevProcTime = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _prevNetTime = DateTime.fromMillisecondsSinceEpoch(0);
  final Map<String, int> _netDownTotal = {};
  final Map<String, int> _netUpTotal = {};

  int _totalMemMiB = 0;
  final int _clkTck = 100;
  Map<int, String>? _passwd;

  static Future<String?> _read(String path) async {
    try {
      return await File(path).readAsString();
    } catch (_) {
      return null;
    }
  }

  @override
  Future<SystemInfo> info() async {
    final osRelease = await _read('/etc/os-release') ?? '';
    var pretty = 'Linux';
    for (final line in osRelease.split('\n')) {
      if (line.startsWith('PRETTY_NAME=')) {
        pretty = line.substring(12).replaceAll('"', '');
        break;
      }
    }
    final hostname = (await _read('/proc/sys/kernel/hostname'))?.trim() ?? '';
    final cpuinfo = await _read('/proc/cpuinfo') ?? '';
    var cpuName = 'CPU';
    var logical = 0;
    for (final line in cpuinfo.split('\n')) {
      if (line.startsWith('processor')) logical++;
      if (line.startsWith('model name') && cpuName == 'CPU') {
        cpuName = line.split(':').length > 1
            ? line.split(':').sublist(1).join(':').trim()
            : cpuName;
      }
    }
    // 物理核心：unique (physical id, core id)
    final phys = <String>{};
    String? physId;
    String? coreId;
    for (final line in cpuinfo.split('\n')) {
      if (line.startsWith('physical id')) physId = line.split(':').last.trim();
      if (line.startsWith('core id')) {
        coreId = line.split(':').last.trim();
        phys.add('$physId:$coreId');
      }
    }
    DateTime? boot;
    final stat = await _read('/proc/stat');
    if (stat != null) {
      for (final line in stat.split('\n')) {
        if (line.startsWith('btime ')) {
          final v = int.tryParse(line.substring(6).trim());
          if (v != null) boot = DateTime.fromMillisecondsSinceEpoch(v * 1000);
        }
      }
    }
    return SystemInfo(
      osName: pretty,
      hostname: hostname,
      cpuName: cpuName,
      logicalCores: logical == 0 ? 1 : logical,
      physicalCores: phys.isEmpty ? null : phys.length,
      gpuNames: const [],
      bootTime: boot,
    );
  }

  @override
  Future<CpuStat> cpu() async {
    final stat = await _read('/proc/stat');
    if (stat == null) throw StateError('/proc/stat unavailable');
    final cur = <String, List<int>>{};
    for (final line in stat.split('\n')) {
      if (line.startsWith('cpu')) {
        final parts = line.split(RegExp(r'\s+'));
        final label = parts[0];
        final nums = parts.sublist(1).map((e) => int.tryParse(e) ?? 0).toList();
        if (nums.length >= 5) cur[label] = nums;
      }
    }
    final prev = _prevCpuStat;
    _prevCpuStat = cur;
    double usageOf(String label) {
      final c = cur[label]!;
      final p = prev[label];
      if (p == null) return 0;
      final dTotal = _sum(c) - _sum(p);
      if (dTotal <= 0) return 0;
      final idle =
          (c[3] + (c.length > 4 ? c[4] : 0)) -
          (p[3] + (p.length > 4 ? p[4] : 0));
      return ((dTotal - idle) / dTotal * 100).clamp(0, 100);
    }

    double? temp;
    List<FileSystemEntity> zones = const [];
    try {
      zones = Directory('/sys/class/thermal').listSync();
    } catch (_) {}
    for (final z in zones.whereType<Directory>()) {
      final type = (await _read('${z.path}/type'))?.trim() ?? '';
      if (type.contains('acpi') || type.contains('BAT')) continue;
      final t = int.tryParse(((await _read('${z.path}/temp')) ?? '').trim());
      if (t == null) continue;
      final c = t / 1000.0;
      if (type.contains('pkg') ||
          type.contains('cpu') ||
          type.contains('core') ||
          type.contains('x86')) {
        temp = c;
        break;
      }
      temp ??= c;
    }

    final load =
        (await _read('/proc/loadavg'))?.split(RegExp(r'\s+')) ?? const [];
    final loadAvg = [
      double.tryParse(load.isNotEmpty ? load[0] : '') ?? 0,
      double.tryParse(load.length > 1 ? load[1] : '') ?? 0,
      double.tryParse(load.length > 2 ? load[2] : '') ?? 0,
    ];

    final cpuinfo = await _read('/proc/cpuinfo') ?? '';
    final mhz = <double>[];
    for (final line in cpuinfo.split('\n')) {
      if (line.startsWith('cpu MHz')) {
        final v = double.tryParse(line.split(':').last.trim());
        if (v != null) mhz.add(v);
      }
    }

    final totalLabel = 'cpu';
    final cores = <CoreStat>[];
    final labels = cur.keys.where((k) => k != totalLabel).toList()
      ..sort(
        (a, b) =>
            int.parse(a.substring(3)).compareTo(int.parse(b.substring(3))),
      );
    for (final l in labels) {
      cores.add(CoreStat(usage: usageOf(l)));
    }
    return CpuStat(
      usage: usageOf(totalLabel),
      cores: cores,
      logicalCores: cores.isEmpty ? 1 : cores.length,
      freqMhz: mhz.isEmpty ? null : mhz.reduce((a, b) => a + b) / mhz.length,
      tempC: temp,
      loadAvg: loadAvg,
    );
  }

  static int _sum(List<int> l) => l.fold(0, (a, b) => a + b);

  @override
  Future<MemStat> mem() async {
    final txt = await _read('/proc/meminfo');
    if (txt == null) throw StateError('/proc/meminfo unavailable');
    final kv = <String, int>{};
    for (final line in txt.split('\n')) {
      final m = RegExp(r'^(\w+):\s+(\d+) kB').firstMatch(line);
      if (m != null) kv[m.group(1)!] = int.parse(m.group(2)!);
    }
    final total = (kv['MemTotal'] ?? 0) ~/ 1024;
    final avail = kv['MemAvailable'] ?? kv['MemFree'] ?? 0;
    _totalMemMiB = total;
    return MemStat(
      totalMiB: total,
      usedMiB: total - (avail ~/ 1024),
      availableMiB: avail ~/ 1024,
      cachedMiB: (kv['Cached'] ?? 0) ~/ 1024,
      buffersMiB: (kv['Buffers'] ?? 0) ~/ 1024,
      swapTotalMiB: (kv['SwapTotal'] ?? 0) ~/ 1024,
      swapUsedMiB: ((kv['SwapTotal'] ?? 0) - (kv['SwapFree'] ?? 0)) ~/ 1024,
    );
  }

  @override
  Future<List<DiskStat>> disks() async {
    final txt = await _read('/proc/diskstats');
    if (txt == null) return const [];
    final wholeDisk = RegExp(
      r'^(sd[a-z]+|nvme\d+n\d+|vd[a-z]+|xvd[a-z]+|mmcblk\d+)$',
    );
    final now = DateTime.now();
    final dt = _prevDisk.isEmpty
        ? 0.0
        : now.difference(_lastDiskTime).inMilliseconds / 1000.0;
    final cur = <String, List<int>>{};
    for (final line in txt.split('\n')) {
      final parts = line.trim().split(RegExp(r'\s+'));
      if (parts.length < 10) continue;
      final name = parts[2];
      if (!wholeDisk.hasMatch(name)) continue;
      // [5]=读扇区 [9]=写扇区
      cur[name] = [int.parse(parts[5]), int.parse(parts[9])];
    }
    _lastDiskTime = now;
    final prev = _prevDisk;
    _prevDisk = cur;

    // 容量：df -P -k，分区名归并到整盘
    final dfLines = await _shell.lines('df', ['-P', '-k']);
    final size = <String, int>{};
    final free = <String, int>{};
    for (final line in dfLines.skip(1)) {
      final parts = line.split(RegExp(r'\s+'));
      if (parts.length < 6) continue;
      final dev = parts[0];
      if (!dev.startsWith('/dev/')) continue;
      final disk = _toDiskName(dev.substring(5));
      if (disk == null) continue;
      final sz = int.tryParse(parts[1]) ?? 0;
      final fr = int.tryParse(parts[3]) ?? 0;
      size[disk] = (size[disk] ?? 0) + sz * 1024;
      free[disk] = (free[disk] ?? 0) + fr * 1024;
    }

    // 温度：hwmon 中 name 为 nvme 的传感器
    final diskTemp = <String, double>{};
    for (final h in Directory('/sys/class/hwmon').listSyncSyncSafe()) {
      if (h is! Directory) continue;
      final name = (await _read('${h.path}/name'))?.trim() ?? '';
      if (!name.startsWith('nvme')) continue;
      final t = int.tryParse(
        ((await _read('${h.path}/temp1_input')) ?? '').trim(),
      );
      if (t != null) {
        // 经 device 符号链接定位对应 nvme 控制器（如 nvme0），
        // 避免把同一传感器温度串给所有 nvme 盘；ctrl 匹配需带 n
        // （nvme1 不能匹配 nvme10n1）。
        String? ctrl;
        try {
          ctrl = (await Link(
            '${h.path}/device',
          ).resolveSymbolicLinks()).split('/').last;
        } catch (_) {}
        if (ctrl == null) continue;
        for (final d in cur.keys.where((k) => k.startsWith('${ctrl}n'))) {
          diskTemp.putIfAbsent(d, () => t / 1000.0);
        }
      }
    }

    final result = <DiskStat>[];
    for (final entry in cur.entries) {
      final p = prev[entry.key];
      double r = 0, w = 0;
      if (p != null && dt > 0) {
        r = (entry.value[0] - p[0]) * 512 / dt;
        w = (entry.value[1] - p[1]) * 512 / dt;
      }
      result.add(
        DiskStat(
          id: entry.key,
          name: entry.key,
          readBps: r,
          writeBps: w,
          sizeBytes: size[entry.key],
          freeBytes: free[entry.key],
          tempC: diskTemp[entry.key],
        ),
      );
    }
    result.sort((a, b) => a.id.compareTo(b.id));
    return result;
  }

  DateTime _lastDiskTime = DateTime.fromMillisecondsSinceEpoch(0);

  static String? _toDiskName(String dev) {
    // nvme0n1p2 -> nvme0n1 ; sda1 -> sda ; mmcblk0p1 -> mmcblk0
    final m = RegExp(
      r'^(nvme\d+n\d+|mmcblk\d+|sd[a-z]|vd[a-z]|xvd[a-z])(p?\d+)?$',
    ).firstMatch(dev);
    return m?.group(1);
  }

  @override
  Future<List<NetStat>> nets() async {
    final txt = await _read('/proc/net/dev');
    if (txt == null) return const [];
    final now = DateTime.now();
    final dt = now.difference(_prevNetTime).inMilliseconds / 1000.0;
    final cur = <String, List<int>>{};
    for (final line in txt.split('\n').skip(2)) {
      final idx = line.indexOf(':');
      if (idx < 0) continue;
      final iface = line.substring(0, idx).trim();
      if (iface == 'lo') continue; // 回环彻底排除（非网卡）。
      final parts = line.substring(idx + 1).trim().split(RegExp(r'\s+'));
      if (parts.length < 10) continue;
      final st = await _read('/sys/class/net/$iface/operstate');
      if (st != null && !linuxKeepOperState(st.trim())) continue;
      cur[iface] = [int.tryParse(parts[0]) ?? 0, int.tryParse(parts[8]) ?? 0];
    }
    final prev = _prevNet;
    final result = <NetStat>[];
    for (final e in cur.entries) {
      final p = prev[e.key];
      double d = 0, u = 0;
      if (p != null && dt > 0) {
        // 计数器重置（接口重建）时差值可能为负：钳 0 且不计入累计，
        // 与 Windows 侧 dIn >= 0 守卫口径一致。
        final dd = e.value[0] - p[0];
        final du = e.value[1] - p[1];
        d = dd > 0 ? dd / dt : 0;
        u = du > 0 ? du / dt : 0;
        _netDownTotal[e.key] = (_netDownTotal[e.key] ?? 0) + (d * dt).round();
        _netUpTotal[e.key] = (_netUpTotal[e.key] ?? 0) + (u * dt).round();
      }
      result.add(
        NetStat(
          iface: e.key,
          downBps: d,
          upBps: u,
          totalDownBytes: _netDownTotal[e.key],
          totalUpBytes: _netUpTotal[e.key],
        ),
      );
    }
    _prevNet = cur;
    if (dt > 0) _prevNetTime = now;
    result.sort((a, b) => a.iface.compareTo(b.iface));
    return result;
  }

  @override
  Future<List<GpuStat>> gpus() async {
    final result = <GpuStat>[];
    final drm = Directory('/sys/class/drm');
    try {
      for (final card in drm.listSync()) {
        if (!RegExp(r'card\d+$').hasMatch(card.path)) continue;
        final dev = Directory('${card.path}/device');
        if (!dev.existsSync()) continue;
        final busy = (await _read('${dev.path}/gpu_busy_percent'))?.trim();
        final vramUsed = (await _read('${dev.path}/mem_info_vram_used'))
            ?.trim();
        final vramTotal = (await _read('${dev.path}/mem_info_vram_total'))
            ?.trim();
        if (busy == null && vramUsed == null) continue;
        result.add(
          GpuStat(
            name: 'GPU',
            usage: busy == null ? null : double.tryParse(busy),
            memUsedMiB: vramUsed == null
                ? null
                : (int.tryParse(vramUsed) ?? 0) ~/ (1024 * 1024),
            memTotalMiB: vramTotal == null
                ? null
                : (int.tryParse(vramTotal) ?? 0) ~/ (1024 * 1024),
          ),
        );
      }
    } catch (_) {}
    if (result.isEmpty) {
      final nv = await _shell.run('nvidia-smi', [
        '--query-gpu=name,utilization.gpu,memory.used,memory.total,temperature.gpu,power.draw',
        '--format=csv,noheader,nounits',
      ]);
      if (nv != null) {
        for (final line in nv.split('\n')) {
          final parts = line.split(',').map((e) => e.trim()).toList();
          if (parts.length < 6) continue;
          result.add(
            GpuStat(
              name: parts[0],
              usage: double.tryParse(parts[1]),
              memUsedMiB: int.tryParse(parts[2]),
              memTotalMiB: int.tryParse(parts[3]),
              tempC: double.tryParse(parts[4]),
              powerW: double.tryParse(parts[5]),
            ),
          );
        }
      }
    }
    return result;
  }

  @override
  Future<List<ProcStat>> procs() async {
    final now = DateTime.now();
    final dt = now.difference(_prevProcTime).inMilliseconds / 1000.0;
    final cur = <int, List<int>>{};
    final names = <int, String>{};
    final ppids = <int, int>{};
    final users = <int, String>{};
    final cmds = <int, String>{};
    final rss = <int, int>{};
    final threads = <int, int>{};
    final io = <int, List<int>>{};

    final passwd = _passwd ??= await _loadPasswd();
    final procDir = Directory('/proc');
    try {
      for (final ent in procDir.listSync()) {
        final pid = int.tryParse(ent.path.split('/').last);
        if (pid == null) continue;
        final statTxt = await _read('${ent.path}/stat');
        if (statTxt == null) continue;
        final close = statTxt.lastIndexOf(')');
        if (close < 0) continue;
        final comm = statTxt.substring(statTxt.indexOf('(') + 1, close);
        final rest = statTxt.substring(close + 1).trim().split(RegExp(r'\s+'));
        if (rest.length < 20) continue;
        cur[pid] = [
          int.tryParse(rest[11]) ?? 0, // utime
          int.tryParse(rest[12]) ?? 0, // stime
        ];
        names[pid] = comm;
        ppids[pid] = int.tryParse(rest[1]) ?? 0;
        threads[pid] = int.tryParse(rest[17]) ?? 0;
        final status = await _read('${ent.path}/status') ?? '';
        for (final line in status.split('\n')) {
          if (line.startsWith('Uid:')) {
            final uid = int.tryParse(line.split(RegExp(r'\s+'))[1]) ?? 0;
            users[pid] = passwd[uid] ?? '$uid';
          } else if (line.startsWith('VmRSS:')) {
            final v = int.tryParse(line.split(RegExp(r'\s+'))[1]) ?? 0;
            rss[pid] = v * 1024;
          }
        }
        final cmd = await _read('${ent.path}/cmdline');
        if (cmd != null) {
          cmds[pid] = cmd.replaceAll('\x00', ' ').trim();
        }
        // /proc/[pid]/io: read_bytes / write_bytes（真实存储字节）
        final ioTxt = await _read('${ent.path}/io');
        if (ioTxt != null) {
          int r = 0, w = 0;
          for (final l in ioTxt.split('\n')) {
            if (l.startsWith('read_bytes:')) {
              r = int.tryParse(l.substring(12).trim()) ?? 0;
            } else if (l.startsWith('write_bytes:')) {
              w = int.tryParse(l.substring(13).trim()) ?? 0;
            }
          }
          io[pid] = [r, w];
        }
      }
    } catch (_) {}

    final prev = _prevProc;
    final list = <ProcStat>[];
    for (final e in cur.entries) {
      final ticks = e.value[0] + e.value[1];
      double cpuPct = 0;
      final p = prev[e.key];
      if (p != null && dt > 0) {
        cpuPct = ((ticks - p[0] - p[1]) / _clkTck / dt * 100).clamp(0, 100000);
      }
      final r = rss[e.key];
      final pio = _prevProcIo[e.key];
      final cio = io[e.key];
      double? dRead, dWrite;
      if (pio != null && cio != null && dt > 0) {
        dRead = (cio[0] - pio[0]) / dt;
        dWrite = (cio[1] - pio[1]) / dt;
        if (dRead < 0) dRead = 0;
        if (dWrite < 0) dWrite = 0;
      }
      list.add(
        ProcStat(
          pid: e.key,
          ppid: ppids[e.key] ?? 0,
          name: names[e.key] ?? 'unknown',
          cpuPct: cpuPct,
          user: users[e.key],
          cmdline: (cmds[e.key]?.isEmpty ?? true) ? null : cmds[e.key],
          rssBytes: r == null || r == 0 ? null : r,
          memPct: _totalMemMiB == 0 || r == null
              ? null
              : r / 1024 / 1024 / _totalMemMiB * 100,
          threads: threads[e.key] == null || threads[e.key] == 0
              ? null
              : threads[e.key],
          diskReadBps: dRead,
          diskWriteBps: dWrite,
        ),
      );
    }
    _prevProc = cur;
    _prevProcIo = io;
    _prevProcTime = now;
    return list;
  }

  Future<Map<int, String>> _loadPasswd() async {
    final txt = await _read('/etc/passwd') ?? '';
    final map = <int, String>{};
    for (final line in txt.split('\n')) {
      final parts = line.split(':');
      if (parts.length < 3) continue;
      final uid = int.tryParse(parts[2]);
      if (uid != null) map[uid] = parts[0];
    }
    return map;
  }

  @override
  Future<BatteryStat?> battery() async {
    try {
      final ps = Directory('/sys/class/power_supply');
      if (!ps.existsSync()) return null;
      for (final e in ps.listSync()) {
        final name = e.path.split('/').last;
        if (!name.startsWith('BAT') &&
            !name.startsWith('battery') &&
            !name.startsWith('batt')) {
          continue;
        }
        if (e is! Directory) continue;
        final cap = (await _read('${e.path}/capacity'))?.trim();
        if (cap == null) continue;
        final status = (await _read('${e.path}/status'))?.trim() ?? '';
        final te = int.tryParse(
          (await _read('${e.path}/time_to_empty_now'))?.trim() ?? '',
        );
        final tf = int.tryParse(
          (await _read('${e.path}/time_to_full_now'))?.trim() ?? '',
        );
        return BatteryStat(
          percent: (int.tryParse(cap) ?? 0).clamp(0, 100),
          charging: status == 'Charging',
          status: status.isEmpty ? null : status,
          timeToEmptyHours: te != null && te > 0 ? te / 3600000000.0 : null,
          timeToFullHours: tf != null && tf > 0 ? tf / 3600000000.0 : null,
        );
      }
    } catch (_) {}
    return null;
  }

  @override
  Future<bool> kill(int pid) async {
    var r = await _shell.run('kill', ['-TERM', '$pid']);
    if (r != null) return true;
    r = await _shell.run('kill', ['-KILL', '$pid']);
    return r != null;
  }
}

extension _ListSyncSafe on Directory {
  List<FileSystemEntity> listSyncSyncSafe() {
    try {
      return listSync();
    } catch (_) {
      return const [];
    }
  }
}

/// `/sys/class/net/<iface>/operstate` 展示判定（纯函数，便于测试）：
/// up（链路通）/ dormant（已启用待转发，如 802.1X 认证中）/ unknown（虚拟
/// 接口无载波信息）保留；down / lowerlayerdown（禁用或无载波）隐藏。
bool linuxKeepOperState(String s) =>
    s == 'up' || s == 'dormant' || s == 'unknown';
