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

  Map<String, String>? _gpuInfoCache;
  Map<String, ({int size, String model})>? _diskInfoCache;

  /// 每核占用（mach FFI）；不可用时为 null，UI 回退仅显示总占用。
  final MachCpuSampler? _mach = MachCpuSampler.tryOpen();

  /// 逻辑核数缓存（sysctl hw.logicalcpu，只查一次）。
  int? _logicalCoresCache;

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
    // top 的 -n 是"最多显示进程数"：cpu() 只需 "CPU usage:" 摘要行，
    // -n 0（不输出进程行）省开销；procs() 则必须缺省（全部进程）。
    final out = await _shell.lines('top', [
      '-l',
      '2',
      '-n',
      '0',
      '-s',
      '1',
      '-F',
    ], timeout: const Duration(seconds: 6));
    String? usageLine;
    for (final l in out) {
      if (l.contains('CPU usage:')) usageLine = l;
    }
    if (usageLine == null) throw StateError('top cpu unavailable');
    final m = RegExp(r'([\d.]+)% user, ([\d.]+)% sys, ([\d.]+)% idle')
        .firstMatch(usageLine);
    if (m == null) throw StateError('top cpu parse failed');
    final idle = double.parse(m.group(3)!);
    final loadRaw = (await _sysctl('vm.loadavg')) ?? '';
    final nums = RegExp(r'([\d.]+)')
        .allMatches(loadRaw)
        .map((e) => double.parse(e.group(1)!))
        .toList();
    final perCore = _mach?.sample();
    // mach 不可用时逻辑核数取 sysctl 真实值（不得恒 1，与 info() 矛盾）。
    final logical = _logicalCoresCache ??=
        int.tryParse((await _sysctl('hw.logicalcpu'))?.trim() ?? '') ?? 1;
    return CpuStat(
      usage: (100 - idle).clamp(0, 100),
      cores: perCore == null
          ? const []
          : [for (final u in perCore) CoreStat(usage: u)],
      logicalCores: perCore?.length ?? logical,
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
    final total =
        (int.tryParse((await _sysctl('hw.memsize'))?.trim() ?? '') ?? 0) ~/
        (1024 * 1024);
    final free = mb(p['Pages free'] ?? 0);
    final inactive = mb(p['Pages inactive'] ?? 0);
    final active = mb(p['Pages active'] ?? 0);
    final wired = mb(p['Pages wired down'] ?? 0);
    final compressed = mb(p['Pages occupied by compressor'] ?? 0);
    final fileBacked = mb(p['File-backed pages'] ?? 0);
    int? swapTotal;
    int? swapUsed;
    final swapRaw = (await _sysctl('vm.swapusage')) ?? '';
    final sm = RegExp(r'total = ([\d.]+)([KMG]) .*used = ([\d.]+)([KMG])')
        .firstMatch(swapRaw);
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
    // macOS `iostat -d` 每盘仅输出 KB/t、tps、MB/s 三个总量列，
    // 没有按方向的读/写速率列（man iostat 确认）；因此速率置 null
    // （UI 优雅隐藏），iostat 仅用于枚举磁盘，容量/型号走 diskutil。
    final out = await _shell.lines('iostat', [
      '-d',
      '-w',
      '1',
      '-c',
      '2',
    ], timeout: const Duration(seconds: 6));
    final ids = <String>[];
    for (final line in out) {
      final parts = line.trim().split(RegExp(r'\s+'));
      if (parts.isEmpty || !RegExp(r'^disk\d+$').hasMatch(parts.first)) {
        continue;
      }
      if (!ids.contains(parts.first)) ids.add(parts.first);
    }
    if (ids.isEmpty) return const [];

    // 容量/型号缓存（diskutil 较慢，只跑一次）
    final info = _diskInfoCache ??= await _loadDiskInfo(ids);

    final result = <DiskStat>[];
    for (final id in ids) {
      final meta = info[id];
      result.add(
        DiskStat(
          id: id,
          name: meta?.model ?? id,
          readBps: null,
          writeBps: null,
          model: meta?.model,
          sizeBytes: meta?.size,
        ),
      );
    }
    result.sort((a, b) => a.id.compareTo(b.id));
    return result;
  }

  Future<Map<String, ({int size, String model})>> _loadDiskInfo(
    List<String> disks,
  ) async {
    final map = <String, ({int size, String model})>{};
    for (final d in disks) {
      final out = await _shell.lines('diskutil', [
        'info',
        d,
      ], timeout: const Duration(seconds: 6));
      String? size;
      String? model;
      for (final line in out) {
        final sm = RegExp(r'Disk Size \(B\):\s+(\d+)').firstMatch(line);
        if (sm != null) size = sm.group(1);
        final mm = RegExp(r'(Media Name|Device Model|Product):\s+(.+)')
            .firstMatch(line);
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
    // 仅展示链路启用的网卡：禁用/未插线/未关联的接口（ifconfig 无 RUNNING
    // 且非 status: active）隐藏；ifconfig 不可用时降级不过滤。
    final active = parseIfconfigActive(
      await _shell.lines('ifconfig', const []),
    );
    final out = await _shell.lines('netstat', ['-ib']);
    final now = DateTime.now();
    final dt = now.difference(_prevNetTime).inMilliseconds / 1000.0;
    // netstat -ib 列序随版本变化（Idrop/Odrop 列可有可无），
    // 按表头行动态定位 Ibytes/Obytes 列，避免硬编码索引读错列。
    var inIdx = -1;
    var outIdx = -1;
    var headCols = 0;
    for (final line in out) {
      final head = line.trim().split(RegExp(r'\s+'));
      if (head.isNotEmpty && head.first == 'Name') {
        inIdx = head.indexOf('Ibytes');
        outIdx = head.indexOf('Obytes');
        headCols = head.length;
        break;
      }
    }
    final cur = <String, List<int>>{};
    if (inIdx >= 0 && outIdx >= 0) {
      final maxIdx = inIdx > outIdx ? inIdx : outIdx;
      for (final line in out) {
        final parts = line.trim().split(RegExp(r'\s+'));
        // 空列（如隧道接口无链路地址）会被 \s+ 塌缩致列左移：行列数
        // 与表头不一致即跳过，防读到错列整数值。
        if (parts.length <= maxIdx || parts.first == 'Name') continue;
        if (headCols > 0 && parts.length != headCols) continue;
        final iface = parts.first;
        if (iface == 'lo0') continue;
        if (active != null && !active.contains(iface)) continue;
        final ib = int.tryParse(parts[inIdx]);
        final ob = int.tryParse(parts[outIdx]);
        if (ib == null || ob == null) continue;
        cur[iface] = [ib, ob];
      }
    }
    final prev = _prevNet;
    final result = <NetStat>[];
    for (final e in cur.entries) {
      final p = prev[e.key];
      double d = 0, u = 0;
      if (p != null && dt > 0) {
        // 计数器回绕/接口重建负值守卫（与 Windows dIn>=0、Linux 同口径）：
        // 负值按 0 计，且不累计进 Σ。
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
    // 缓存含失败结果（空 map）：system_profiler 慢（最长 15s），
    // 不得每 tick 重跑；GPU 名称/显存为静态信息，无需重试。
    final cache = _gpuInfoCache ??=
        (await _loadGpuInfo()) ?? <String, String>{};
    if (cache.isEmpty) return const [];
    return [
      GpuStat(
        name: cache['name'] ?? 'GPU',
        memTotalMiB: cache['vramMiB'] == null
            ? null
            : int.tryParse(cache['vramMiB']!),
        // v1：macOS GPU 占用/温度待 SMC/Metal 补齐
      ),
    ];
  }

  Future<Map<String, String>?> _loadGpuInfo() async {
    final out = await _shell.lines('system_profiler', [
      'SPDisplaysDataType',
    ], timeout: const Duration(seconds: 15));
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
    // 不传 -n：缺省显示全部进程（-n 0 会使进程行恒空，macOS 进程页全灭）。
    final out = await _shell.lines('top', [
      '-l',
      '2',
      '-s',
      '1',
      '-stats',
      'pid,cpu,thcount,user,mem,command',
      '-o',
      'cpu',
    ], timeout: const Duration(seconds: 8));
    // top -l 2 输出两轮完整报告（各带表头）：第一轮 CPU 值无效，
    // 见第二个表头时清空第一轮数据，只保留最后一轮。
    final list = <ProcStat>[];
    var seenHeader = 0;
    for (final line in out) {
      if (line.trim().isEmpty) continue;
      if (line.startsWith('PID') || line.contains('COMMAND')) {
        seenHeader++;
        if (seenHeader == 2) list.clear();
        continue;
      }
      if (seenHeader < 1) continue;
      final pm = RegExp(r'^\s*(\d+)\s+([\d.]+)\s+(\d+)\s+(\S+)\s+(\S+)\s+(.*)$')
          .firstMatch(line);
      if (pm == null) continue;
      final pid = int.tryParse(pm.group(1)!);
      if (pid == null) continue;
      final cpu = double.tryParse(pm.group(2)!) ?? 0;
      final th = int.tryParse(pm.group(3)!) ?? 0;
      final user = pm.group(4)!;
      final mem = _parseSize(pm.group(5)!);
      final cmd = pm.group(6)!.trim();
      list.add(
        ProcStat(
          pid: pid,
          ppid: 0,
          name: cmd.split(RegExp(r'\s+')).first.split('/').last,
          cpuPct: cpu,
          user: user,
          cmdline: cmd,
          rssBytes: mem,
          threads: th == 0 ? null : th,
        ),
      );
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
      final m = RegExp(
        r'(\d+)%;\s*([^;!]+)(?:;\s*([\d:]+)\s*(remaining|until full))?',
      ).firstMatch(line);
      if (m == null) continue;
      final status = m.group(2)!.trim();
      // 'discharging' 子串包含 'charging'，必须锚定行首判断充电态；
      // 'charged'（充满）不算充电。
      final charging = RegExp(r'^\s*charging').hasMatch(status);
      final hms = m.group(3);
      double? hours;
      if (hms != null) {
        final parts = hms.split(':');
        if (parts.length == 2) {
          hours = (int.parse(parts[0]) + int.parse(parts[1]) / 60.0);
        }
      }
      return BatteryStat(
        percent: (int.parse(m.group(1)!)).clamp(0, 100),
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

/// 解析 ifconfig 输出：返回链路激活（flags 含 RUNNING 或块内 status: active）
/// 的接口名集合；输出为空（命令失败）返回 null，调用方降级为不过滤。
Set<String>? parseIfconfigActive(List<String> lines) {
  final set = <String>{};
  String? cur;
  var curActive = false;
  void flush() {
    if (cur != null && curActive) set.add(cur!);
    cur = null;
    curActive = false;
  }

  for (final l in lines) {
    final m = RegExp(r'^([A-Za-z0-9._/-]+):\s+flags=\d+<([^>]*)>')
        .firstMatch(l);
    if (m != null) {
      flush();
      cur = m.group(1);
      curActive = m.group(2)!.split(',').contains('RUNNING');
      continue;
    }
    final t = l.trim();
    // 精确令牌匹配：'status: inactive' 含子串 active，不能用 contains。
    final toks = t.split(RegExp(r'\s+'));
    if (cur != null &&
        toks.first == 'status:' &&
        toks.length > 1 &&
        toks.last == 'active') {
      curActive = true;
    }
  }
  flush();
  return set.isEmpty ? null : set;
}
