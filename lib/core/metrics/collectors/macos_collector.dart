import '../collector.dart';
import '../models.dart';
import '../../util/shell.dart';
import 'macos_mach.dart';

/// macOS 采集器 v1：sysctl / vm_stat / top / netstat / iostat / df / ps。
/// 每核 CPU 占用与 GPU 占用在后续版本通过 mach FFI / SMC 补齐（当前优雅降级）。
class MacOSCollector implements ResourceCollector {
  final Shell _shell = const Shell();

  Map<String, List<int>> _prevNet = const {};
  DateTime _prevNetTime = DateTime.fromMillisecondsSinceEpoch(0);
  final Map<String, int> _netDownTotal = {};
  final Map<String, int> _netUpTotal = {};
  Map<String, List<int>> _prevDiskIo = const {};
  DateTime _prevDiskTime = DateTime.fromMillisecondsSinceEpoch(0);

  Map<String, String>? _gpuInfoCache;
  Map<String, ({int size, String model})>? _diskInfoCache;

  /// 每核占用（mach FFI）；不可用时为 null，UI 回退仅显示总占用。
  final MachCpuSampler? _mach = MachCpuSampler.tryOpen();

  static Future<String?> _sysctl(String key) async {
    return const Shell().run('sysctl', ['-n', key]);
  }

  @override
  Future<SystemInfo> info() async {
    final host = (await _sysctl('kern.hostname'))?.trim();
    final cpuName = (await _sysctl('machdep.cpu.brand_string'))?.trim();
    final log = int.tryParse((await _sysctl('hw.logicalcpu'))?.trim() ?? '');
    final phys = int.tryParse((await _sysctl('hw.physicalcpu'))?.trim() ?? '');
    DateTime? boot;
    final bootRaw = (await _sysctl('kern.boottime')) ?? '';
    final sec = RegExp(r'sec = (\d+)').firstMatch(bootRaw)?.group(1);
    if (sec != null) {
      boot = DateTime.fromMillisecondsSinceEpoch(int.parse(sec) * 1000);
    }
    return SystemInfo(
      osName: 'macOS ${_osVersion()}',
      hostname: host ?? '',
      cpuName: cpuName ?? 'Apple CPU',
      logicalCores: log ?? 1,
      physicalCores: phys,
      gpuNames: const [],
      bootTime: boot,
    );
  }

  Future<String> _osVersion() async {
    final v = (await _sysctl('kern.osproductversion'))?.trim();
    return v ?? '';
  }

  @override
  Future<CpuStat> cpu() async {
    final out = await _shell.lines(
      'top',
      ['-l', '2', '-n', '0', '-s', '1', '-F'],
      timeout: const Duration(seconds: 6),
    );
    String? usageLine;
    for (final l in out) {
      if (l.contains('CPU usage:')) usageLine = l;
    }
    if (usageLine == null) throw StateError('top cpu unavailable');
    final m = RegExp(r'([\d.]+)% user, ([\d.]+)% sys, ([\d.]+)% idle').firstMatch(usageLine);
    if (m == null) throw StateError('top cpu parse failed');
    final idle = double.parse(m.group(3)!);
    final loadRaw = (await _sysctl('vm.loadavg')) ?? '';
    final nums = RegExp(r'([\d.]+)').allMatches(loadRaw).map((e) => double.parse(e.group(1)!)).toList();
    final perCore = _mach?.sample();
    return CpuStat(
      usage: (100 - idle).clamp(0, 100),
      cores: perCore == null ? const [] : [for (final u in perCore) CoreStat(usage: u)],
      logicalCores: perCore?.length ?? 1,
      loadAvg: nums.take(3).toList(),
    );
  }

  @override
  Future<MemStat> mem() async {
    final vm = await _shell.lines('vm_stat', const []);
    if (vm.isEmpty) throw StateError('vm_stat unavailable');
    final pageMatch = RegExp(r'page size of (\d+) bytes').firstMatch(vm.first);
    final ps = int.tryParse(pageMatch?.group(1) ?? '') ?? 4096;
    Map<String, int> pages() {
      final r = <String, int>{};
      for (final line in vm.skip(1)) {
        final m = RegExp(r'^([^:]+):\s+(\d+)\.').firstMatch(line);
        if (m != null) r[m.group(1)!.trim()] = int.parse(m.group(2)!);
      }
      return r;
    }

    final p = pages();
    int mb(int pages) => pages * ps ~/ (1024 * 1024);
    final total = (int.tryParse((await _sysctl('hw.memsize'))?.trim() ?? '') ?? 0) ~/ (1024 * 1024);
    final free = mb(p['Pages free'] ?? 0);
    final inactive = mb(p['Pages inactive'] ?? 0);
    final active = mb(p['Pages active'] ?? 0);
    final wired = mb(p['Pages wired down'] ?? 0);
    final compressed = mb(p['Pages occupied by compressor'] ?? 0);
    final fileBacked = mb(p['File-backed pages'] ?? 0);
    int? swapTotal;
    int? swapUsed;
    final swapRaw = (await _sysctl('vm.swapusage')) ?? '';
    final sm = RegExp(r'total = ([\d.]+)([KMG]) .*used = ([\d.]+)([KMG])').firstMatch(swapRaw);
    if (sm != null) {
      swapTotal = _toMiB(double.parse(sm.group(1)!), sm.group(2)!);
      swapUsed = _toMiB(double.parse(sm.group(3)!), sm.group(4)!);
    }
    return MemStat(
      totalMiB: total,
      usedMiB: active + wired + compressed,
      availableMiB: free + inactive,
      cachedMiB: fileBacked,
      swapTotalMiB: swapTotal,
      swapUsedMiB: swapUsed,
    );
  }

  static int _toMiB(double v, String suffix) {
    switch (suffix) {
      case 'K':
        return (v / 1024).round();
      case 'G':
        return (v * 1024).round();
      default:
        return v.round();
    }
  }

  @override
  Future<List<DiskStat>> disks() async {
    final out = await _shell.lines(
      'iostat',
      ['-d', '-w', '1', '-c', '2'],
      timeout: const Duration(seconds: 6),
    );
    final now = DateTime.now();
    final dt = _prevDiskTime.millisecondsSinceEpoch == 0 ? 0.0 : now.difference(_prevDiskTime).inMilliseconds / 1000.0;
    final cur = <String, List<int>>{};
    for (final line in out) {
      final parts = line.trim().split(RegExp(r'\s+'));
      if (parts.isEmpty || !RegExp(r'^disk\d+$').hasMatch(parts.first)) continue;
      // 第二份报告才有稳态值：取每盘最后一次出现
      final r = double.tryParse(parts.length > 1 ? parts[1] : '') ?? 0;
      final w = double.tryParse(parts.length > 2 ? parts[2] : '') ?? 0;
      cur[parts.first] = [(r * 1024).round(), (w * 1024).round()];
    }
    _prevDiskTime = now;
    final prev = _prevDiskIo;
    _prevDiskIo = cur;

    // 容量/型号缓存（diskutil 较慢，只跑一次）
    final info = _diskInfoCache ??= await _loadDiskInfo(cur.keys.toList());

    final result = <DiskStat>[];
    for (final e in cur.entries) {
      final p = prev[e.key];
      final meta = info[e.key];
      result.add(DiskStat(
        id: e.key,
        name: meta?.model ?? e.key,
        readBps: p != null && dt > 0 ? (e.value[0] - p[0]) / dt : 0,
        writeBps: p != null && dt > 0 ? (e.value[1] - p[1]) / dt : 0,
        model: meta?.model,
        sizeBytes: meta?.size,
      ));
    }
    result.sort((a, b) => a.id.compareTo(b.id));
    return result;
  }

  Future<Map<String, ({int size, String model})>> _loadDiskInfo(List<String> disks) async {
    final map = <String, ({int size, String model})>{};
    for (final d in disks) {
      final out = await _shell.lines('diskutil', ['info', d], timeout: const Duration(seconds: 6));
      String? size;
      String? model;
      for (final line in out) {
        final sm = RegExp(r'Disk Size \(B\):\s+(\d+)').firstMatch(line);
        if (sm != null) size = sm.group(1);
        final mm = RegExp(r'(Media Name|Device Model|Product):\s+(.+)').firstMatch(line);
        if (mm != null) model ??= mm.group(2)!.trim();
      }
      if (size != null) {
        map[d] = (size: int.parse(size), model: model ?? d);
      }
    }
    return map;
  }

  @override
  Future<List<NetStat>> nets() async {
    final out = await _shell.lines('netstat', ['-ib']);
    final now = DateTime.now();
    final dt = now.difference(_prevNetTime).inMilliseconds / 1000.0;
    final cur = <String, List<int>>{};
    for (final line in out.skip(1)) {
      final parts = line.trim().split(RegExp(r'\s+'));
      if (parts.length < 10) continue;
      final iface = parts.first;
      if (iface == 'lo0') continue;
      cur[iface] = [
        int.tryParse(parts[5]) ?? 0,
        int.tryParse(parts[9]) ?? 0,
      ];
    }
    final prev = _prevNet;
    final result = <NetStat>[];
    for (final e in cur.entries) {
      final p = prev[e.key];
      double d = 0, u = 0;
      if (p != null && dt > 0) {
        d = (e.value[0] - p[0]) / dt;
        u = (e.value[1] - p[1]) / dt;
        _netDownTotal[e.key] = (_netDownTotal[e.key] ?? 0) + (d * dt).round();
        _netUpTotal[e.key] = (_netUpTotal[e.key] ?? 0) + (u * dt).round();
      }
      result.add(NetStat(
        iface: e.key,
        downBps: d,
        upBps: u,
        totalDownBytes: _netDownTotal[e.key],
        totalUpBytes: _netUpTotal[e.key],
      ));
    }
    _prevNet = cur;
    if (dt > 0) _prevNetTime = now;
    result.sort((a, b) => a.iface.compareTo(b.iface));
    return result;
  }

  @override
  Future<List<GpuStat>> gpus() async {
    final cache = _gpuInfoCache ??= await _loadGpuInfo();
    if (cache == null || cache.isEmpty) return const [];
    return [
      GpuStat(
        name: cache['name'] ?? 'GPU',
        memTotalMiB: cache['vramMiB'] == null ? null : int.tryParse(cache['vramMiB']!),
        // v1：macOS GPU 占用/温度待 SMC/Metal 补齐
      ),
    ];
  }

  Future<Map<String, String>?> _loadGpuInfo() async {
    final out = await _shell.lines(
      'system_profiler',
      ['SPDisplaysDataType'],
      timeout: const Duration(seconds: 15),
    );
    if (out.isEmpty) return null;
    final map = <String, String>{};
    for (final line in out) {
      final nm = RegExp(r'Chipset Model:\s*(.+)').firstMatch(line);
      if (nm != null) map['name'] = nm.group(1)!.trim();
      final vm = RegExp(r'Total:\s*(\d+)\s*MB').firstMatch(line);
      if (vm != null) map['vramMiB'] = vm.group(1)!;
    }
    return map;
  }

  @override
  Future<List<ProcStat>> procs() async {
    final out = await _shell.lines(
      'top',
      ['-l', '2', '-n', '0', '-s', '1', '-stats', 'pid,cpu,thcount,user,mem,command', '-o', 'cpu'],
      timeout: const Duration(seconds: 8),
    );
    // top 批处理输出：跳过表头两行与空行
    final list = <ProcStat>[];
    var seenHeader = 0;
    for (final line in out) {
      if (line.trim().isEmpty) continue;
      if (line.startsWith('PID') || line.contains('COMMAND')) {
        seenHeader++;
        continue;
      }
      if (seenHeader < 1) continue;
      final pm = RegExp(r'^\s*(\d+)\s+([\d.]+)\s+(\d+)\s+(\S+)\s+(\S+)\s+(.*)$').firstMatch(line);
      if (pm == null) continue;
      final pid = int.tryParse(pm.group(1)!);
      if (pid == null) continue;
      final cpu = double.tryParse(pm.group(2)!) ?? 0;
      final th = int.tryParse(pm.group(3)!) ?? 0;
      final user = pm.group(4)!;
      final mem = _parseSize(pm.group(5)!);
      final cmd = pm.group(6)!.trim();
      list.add(ProcStat(
        pid: pid,
        ppid: 0,
        name: cmd.split(RegExp(r'\s+')).first.split('/').last,
        cpuPct: cpu,
        user: user,
        cmdline: cmd,
        rssBytes: mem,
        threads: th == 0 ? null : th,
      ));
    }
    return list;
  }

  static int? _parseSize(String s) {
    final m = RegExp(r'^([\d.]+)([KMG]?)\+?$').firstMatch(s.trim());
    if (m == null) return null;
    final v = double.parse(m.group(1)!);
    switch (m.group(2)) {
      case 'K':
        return (v * 1024).round();
      case 'M':
        return (v * 1024 * 1024).round();
      case 'G':
        return (v * 1024 * 1024 * 1024).round();
      default:
        return v.round();
    }
  }

  @override
  Future<BatteryStat?> battery() async {
    final out = await _shell.lines('pmset', ['-g', 'batt']);
    if (out.isEmpty) return null;
    for (final line in out) {
      final m = RegExp(r'(\d+)%;\s*([^;!]+)(?:;\s*([\d:]+)\s*(remaining|until full))?').firstMatch(line);
      if (m == null) continue;
      final status = m.group(2)!.trim();
      final charging = status.contains('charging');
      final hms = m.group(3);
      double? hours;
      if (hms != null) {
        final parts = hms.split(':');
        if (parts.length == 2) {
          hours = (int.parse(parts[0]) + int.parse(parts[1]) / 60.0);
        }
      }
      return BatteryStat(
        percent: (int.parse(m.group(1)!) ).clamp(0, 100),
        charging: charging,
        status: status,
        timeToEmptyHours: m.group(4) == 'remaining' ? hours : null,
        timeToFullHours: m.group(4) == 'until full' ? hours : null,
      );
    }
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