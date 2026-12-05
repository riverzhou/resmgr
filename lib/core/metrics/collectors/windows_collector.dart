import 'dart:async';
import 'dart:io';

import '../../util/shell.dart';
import '../collector.dart';
import '../models.dart';
import 'win_proc_snapshot.dart';
import 'win_sys.dart';

/// Windows 采集器：纯 FFI / dart:io —— PDH 计数器（pdh.dll 英文计数器名 +
/// PdhEnumObjectItemsW 实例枚举，中文系统无本地化问题）、KERNEL32 进程快照、
/// GetProcessTimes/GetProcessMemoryInfo/TokenUser、注册表/版本/电源/内存/卷。
/// nvidia-smi（可选）补齐 GPU 温度/功耗/显存等字段。**全程无 PowerShell。**
class WindowsCollector implements ResourceCollector {
  final Shell _shell = const Shell();

  int _logicalCores = 1;
  int _totalMemMiB = 0;
  double? _lastFreq;
  bool _freqProbed = false;

  // 差分状态
  Map<int, double> _prevProcCpu = const {};
  DateTime _prevProcTime = DateTime.fromMillisecondsSinceEpoch(0);
  final Map<String, int> _netPrevIn = {};
  final Map<String, int> _netTotalDown = {};
  final Map<String, int> _netTotalUp = {};
  DateTime _prevNetTime = DateTime.fromMillisecondsSinceEpoch(0);

  // ---- 合并速率快照：单飞 + 短缓存（同一轮询周期内各源共享一次采样）----

  Future<PdhRate>? _rateInFlight;
  PdhRate? _rateCache;
  DateTime? _rateAt;

  Future<PdhRate> _rateCounters() {
    final now = DateTime.now();
    final cached = _rateCache;
    if (cached != null &&
        _rateAt != null &&
        now.difference(_rateAt!) < const Duration(milliseconds: 600)) {
      return Future.value(cached);
    }
    // 单飞：同一时刻只发一次采样，各源共享。whenComplete 确保失败时也
    // 复位在飞标记（否则一次瞬时失败会让该源永久坏掉）。
    return _rateInFlight ??= _fetchRate()
        .then((v) {
          _rateCache = v;
          _rateAt = DateTime.now();
          return v;
        })
        .whenComplete(() => _rateInFlight = null);
  }

  Future<PdhRate> _fetchRate() async {
    final r = await pdhFetchRates(logicalCores: _logicalCores);
    if (r == null) throw StateError('rate counters unavailable');
    return r;
  }

  @override
  Future<SystemInfo> info() async {
    final s = winSysInfo();
    if (s != null && s.logicalCores > 0) _logicalCores = s.logicalCores;
    final names = <String>[];
    // GPU 名：nvidia-smi（原生 exe；非 NVIDIA 机器返回空）。
    final nv = await _shell.run('nvidia-smi', [
      '--query-gpu=name',
      '--format=csv,noheader,nounits',
    ]);
    if (nv != null) {
      for (final line in nv.split('\n')) {
        final t = line.trim();
        if (t.isNotEmpty) names.add(t);
      }
    }
    DateTime? boot;
    if (s != null && s.uptimeMs > 0) {
      boot = DateTime.now().subtract(Duration(milliseconds: s.uptimeMs));
    }
    return SystemInfo(
      osName: s?.osName ?? 'Windows',
      hostname: Platform.localHostname,
      cpuName: s?.cpuName ?? 'CPU',
      logicalCores: _logicalCores,
      physicalCores: s?.physicalCores,
      gpuNames: names,
      bootTime: boot,
    );
  }

  @override
  Future<CpuStat> cpu() async {
    if (!_freqProbed) {
      _freqProbed = true;
      final f = winSysInfo()?.freqMhz;
      _lastFreq = f != null && f > 0 ? f.toDouble() : null;
    }
    final rate = await _rateCounters();
    final coresInOrder = <CoreStat>[
      for (var i = 0; i < rate.cpuByIndex.length; i++)
        CoreStat(usage: rate.cpuByIndex[i] ?? 0),
    ];
    return CpuStat(
      usage: rate.cpuTotal,
      cores: coresInOrder,
      logicalCores: _logicalCores,
      freqMhz: _lastFreq,
    );
  }

  @override
  Future<MemStat> mem() async {
    final m = winMemoryStatus();
    if (m == null) throw StateError('mem unavailable');
    _totalMemMiB = m.totalMiB;
    return MemStat(
      totalMiB: m.totalMiB,
      usedMiB: m.totalMiB - m.freeMiB,
      availableMiB: m.freeMiB,
      swapTotalMiB: null,
      swapUsedMiB: null,
    );
  }

  // 磁盘速率/型号：缓存即时读 + 后台单飞刷新（typeperf/wmic 进程不阻塞
  // 1s 轮询节奏）。
  Map<String, (double, double)> _diskRateLatest = const {};
  bool _diskRatesBusy = false;
  Future<Map<String, (double, double)>> _diskRatesCached() {
    if (!_diskRatesBusy) {
      _diskRatesBusy = true;
      unawaited(
        _diskRates()
            .then((v) => _diskRateLatest = v)
            .whenComplete(() => _diskRatesBusy = false),
      );
    }
    return Future.value(_diskRateLatest);
  }

  Map<String, String> _modelsLatest = const {};
  bool _modelsBusy = false;
  Future<Map<String, String>> _diskModelsCached() {
    if (!_modelsBusy) {
      _modelsBusy = true;
      unawaited(
        _diskModels()
            .then((v) => _modelsLatest = v)
            .whenComplete(() => _modelsBusy = false),
      );
    }
    return Future.value(_modelsLatest);
  }

  @override
  Future<List<DiskStat>> disks() async {
    // 容量/空闲来自 GetDiskFreeSpaceExW；速率来自 typeperf（原生 exe，
    // 约 2s 单飞缓存；PDH 的 LogicalDisk 计数器在部分进程里不可用）。
    final rates = await _diskRatesCached();
    final models = await _diskModelsCached();
    final list = <DiskStat>[];
    for (final v in winVolumes()) {
      final r = rates[v.letter];
      list.add(
        DiskStat(
          id: 'disk${v.letter}',
          name: '${v.letter}:',
          model: models[v.letter],
          readBps: r?.$1 ?? 0,
          writeBps: r?.$2 ?? 0,
          sizeBytes: v.size,
          freeBytes: v.free,
        ),
      );
    }
    list.sort((a, b) => a.id.compareTo(b.id));
    return list;
  }

  // 上行速率保持表（wmic 未刷新的间隙沿用）。
  final Map<String, double> _netLastUp = {};

  // NET 速率：wmic 性能类，1s 缓存 + 单飞（上行刷新源）。
  Map<String, (double, double)>? _netRateCache;
  DateTime? _netRateAt;
  bool _netRatesBusy = false;

  Future<Map<String, (double, double)>> _netRates() async {
    final now = DateTime.now();
    if (_netRateCache != null &&
        _netRateAt != null &&
        now.difference(_netRateAt!) < const Duration(seconds: 1)) {
      return _netRateCache!;
    }
    if (_netRatesBusy) return _netRateCache ?? const {};
    _netRatesBusy = true;
    {
      try {
        final res = await _shell.runResult('wmic', [
          'path',
          'Win32_PerfFormattedData_Tcpip_NetworkInterface',
          'get',
          'Name,BytesReceivedPersec,BytesSentPersec',
          '/format:csv',
        ]);
        if (res != null && res.exitCode == 0) {
          // wmic csv 首行可能为空行；取第一个非空行作表头。
          final lines = (res.stdout as String)
              .split(String.fromCharCode(10))
              .where((l) => l.trim().isNotEmpty)
              .toList();
          if (lines.isNotEmpty) {
            final header = splitWmicCsvLine(lines.first.trim());
            final ni = header.indexOf('Name');
            final ri = header.indexOf('BytesReceivedPersec');
            final si = header.indexOf('BytesSentPersec');
            if (ni >= 0 && ri >= 0 && si >= 0) {
              final map = <String, (double, double)>{};
              for (final l in lines.skip(1)) {
                final f = splitWmicCsvLine(l.trim());
                if (f.length != header.length) continue;
                final r = double.tryParse(f[ri]);
                final sn = double.tryParse(f[si]);
                if (r == null || sn == null) continue;
                // wmic csv 会把括号转成方括号（Intel[R] ...）：还原后
                // 与网卡硬件名（devName）对齐做键。
                map[f[ni].replaceAll('[', '(').replaceAll(']', ')')] = (r, sn);
              }
              if (map.isNotEmpty) {
                _netRateCache = map;
                _netRateAt = DateTime.now();
              }
            }
          }
        }
      } catch (_) {
        // 保留旧缓存。
      }
    }
    _netRatesBusy = false;
    return _netRateCache ?? const {};
  }

  // 物理盘型号：60s 缓存（IOCTL 链，毫秒级但无需频繁读）。
  Map<String, String>? _modelsCache;
  DateTime? _modelsAt;

  Future<Map<String, String>> _diskModels() async {
    final now = DateTime.now();
    if (_modelsCache != null &&
        _modelsAt != null &&
        now.difference(_modelsAt!) < const Duration(seconds: 60)) {
      return _modelsCache!;
    }
    final m = await winDiskModels();
    _modelsCache = m;
    _modelsAt = now;
    return m;
  }

  // typeperf 速率：单飞 + 短缓存。
  Future<Map<String, (double, double)>>? _diskInFlight;
  Map<String, (double, double)> _diskCache = const {};
  DateTime? _diskAt;

  Future<Map<String, (double, double)>> _diskRates() {
    final now = DateTime.now();
    if (_diskAt != null &&
        now.difference(_diskAt!) < const Duration(milliseconds: 2500)) {
      return Future.value(_diskCache);
    }
    return _diskInFlight ??= typeperfDiskRates()
        .then((v) {
          // 采样偶发失败（系统 PDH 状态不稳）时保留上一次好值。
          if (v.isNotEmpty) _diskCache = v;
          _diskAt = DateTime.now();
          return _diskCache;
        })
        .whenComplete(() => _diskInFlight = null);
  }

  @override
  Future<List<NetStat>> nets() async {
    // 纯 FFI：GetIfEntry 字节计数差分（PDH 实例枚举在本机不可用）。
    await winConnectedGuids();
    final stats = winNetStats();
    if (stats.isEmpty) return const [];
    final now = DateTime.now();
    final dt = _prevNetTime.millisecondsSinceEpoch == 0
        ? 0.0
        : now.difference(_prevNetTime).inMilliseconds / 1000.0;
    // 速率源：wmic 性能计数（收发双向，与任务管理器同源）。本机 MIB
    // 的 OutOctets 不随流量变化，仅 InOctets 可用于 Σ/兜底。
    // 速率缓存即时读 + 后台单飞刷新：tick 路径不等待 wmic 进程，
    // 保证 1s 轮询节奏均衡（值按 wmic 自身节奏更新）。
    final rates = _netRateCache ?? const {};
    unawaited(_netRates());
    final result = <NetStat>[];
    for (final s in stats) {
      double down = 0;
      double up = 0;
      // 首见网卡：Σ 下行以开机以来的 MIB 计数为底，空闲也有数据。
      if (!_netPrevIn.containsKey(s.iface)) {
        _netTotalDown[s.iface] = s.inOctets;
      }
      // 下行：MIB InOctets 逐 tick 差值（FFI 即时，1s 粒度，与 CPU 同频）。
      if (dt > 0) {
        final pi = _netPrevIn[s.iface];
        if (pi != null) {
          final dIn = s.inOctets - pi;
          if (dIn >= 0) {
            down = dIn / dt;
            _netTotalDown[s.iface] = (_netTotalDown[s.iface] ?? 0) + dIn;
          }
        }
      }
      // 上行：wmic 性能计数为准（MIB OutOctets 本机不变化）；wmic 未刷新
      // 的间隙保持上一次速率（窗口仍逐 tick 左移），Σ 按保持值累计。
      final r = s.devName.isEmpty ? null : rates[s.devName];
      if (r != null) {
        _netLastUp[s.iface] = r.$2;
        up = r.$2;
      } else {
        up = _netLastUp[s.iface] ?? 0;
      }
      if (dt > 0 && up > 0) {
        _netTotalUp[s.iface] = (_netTotalUp[s.iface] ?? 0) + (up * dt).round();
      }
      _netPrevIn[s.iface] = s.inOctets;
      result.add(
        NetStat(
          iface: s.iface,
          devName: s.devName.isEmpty ? null : s.devName,
          downBps: down,
          upBps: up,
          totalDownBytes: _netTotalDown[s.iface],
          totalUpBytes: _netTotalUp[s.iface],
        ),
      );
    }
    // 清理不在本轮在册接口中的状态（拔插/虚拟网卡轮换）：速率与 Σ 表
    // 随接口消失即回收，防长跑无界增长。
    final seen = {for (final s in stats) s.iface};
    _netPrevIn.removeWhere((k, _) => !seen.contains(k));
    _netLastUp.removeWhere((k, _) => !seen.contains(k));
    _netTotalDown.removeWhere((k, _) => !seen.contains(k));
    _netTotalUp.removeWhere((k, _) => !seen.contains(k));
    // 无条件推进采样时刻：否则首轮 dt=0 不记录，之后 dt 永远为 0，
    // 速率永远算不出（本轮 NET「没实时数据」的根因）。
    _prevNetTime = now;
    return result;
  }

  List<GpuStat> _gpusLatest = const [];
  bool _gpusBusy = false;

  @override
  Future<List<GpuStat>> gpus() {
    // nvidia-smi/PDH 进程不阻塞 1s 轮询：缓存即时返回 + 后台刷新。
    if (!_gpusBusy) {
      _gpusBusy = true;
      unawaited(
        _collectGpus()
            .then((v) => _gpusLatest = v)
            .whenComplete(() => _gpusBusy = false),
      );
    }
    return Future.value(_gpusLatest);
  }

  Future<List<GpuStat>> _collectGpus() async {
    // 引擎/显存样本来自 PDH 采样窗口（与 CPU/磁盘/网络同一时刻）。
    final rate = await _rateCounters();
    final byAdapter = <String, GpuStatBuilder>{};
    const engKeys = {
      'engtype_3d': '3D',
      'engtype_copy': 'Copy',
      'engtype_video_decode': 'VideoDecode',
      'engtype_video_encode': 'VideoEncode',
      'engtype_compute': 'Compute',
    };
    for (final s in rate.gpuEngines) {
      final adapter = _adapterFromInstance(s.instance);
      final builder = byAdapter.putIfAbsent(
        adapter,
        () => GpuStatBuilder(adapter),
      );
      for (final entry in engKeys.entries) {
        if (s.instance.toLowerCase().contains(entry.key)) {
          builder.accum(entry.value, s.value);
        }
      }
    }
    for (final s in rate.gpuMem) {
      final adapter = _adapterFromInstance(s.instance);
      final builder = byAdapter.putIfAbsent(
        adapter,
        () => GpuStatBuilder(adapter),
      );
      builder.memUsedMiB = s.value.round() ~/ (1024 * 1024);
    }
    var result = byAdapter.values.map((b) => b.build()).toList();
    if (result.isEmpty) {
      // nvidia-smi 兜底
      final nv = await _shell.run('nvidia-smi', [
        '--query-gpu=name,utilization.gpu,memory.used,memory.total,temperature.gpu,power.draw,utilization.memory,fan.speed,clocks.current.graphics',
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
              memUtilPct: _optDouble(parts, 6),
              fanPct: _optDouble(parts, 7),
              clockMhz: _optDouble(parts, 8),
            ),
          );
        }
      }
    } else {
      // 有 PDH 数据时，用 nvidia-smi 补齐缺失字段（温度/功耗/显存总量等）
      final nv = await _shell.run('nvidia-smi', [
        '--query-gpu=name,utilization.gpu,memory.used,memory.total,temperature.gpu,power.draw,utilization.memory,fan.speed,clocks.current.graphics',
        '--format=csv,noheader,nounits',
      ]);
      if (nv != null) {
        final rows = nv
            .split('\n')
            .map((l) => l.split(',').map((e) => e.trim()).toList())
            .where((r) => r.length >= 6)
            .toList();
        result = result.map((g) {
          for (final r in rows) {
            if (r[0].split(' ').first == g.name.split(' ').first ||
                g.name == 'GPU' ||
                g.name.contains(r[0])) {
              final pdhUsed = g.memUsedMiB ?? 0;
              return GpuStat(
                name: g.name == 'GPU' ? r[0] : g.name,
                usage: double.tryParse(r[1]) ?? g.usage,
                // PDH 读数为 0 时视为缺失，用 nvidia-smi 兜底
                memUsedMiB: pdhUsed == 0 ? int.tryParse(r[2]) : pdhUsed,
                memTotalMiB: g.memTotalMiB ?? int.tryParse(r[3]),
                tempC: double.tryParse(r[4]),
                powerW: double.tryParse(r[5]),
                memUtilPct: _optDouble(r, 6),
                fanPct: _optDouble(r, 7),
                clockMhz: _optDouble(r, 8),
                engines: g.engines,
              );
            }
          }
          return g;
        }).toList();
      }
    }
    if (result.isEmpty) {
      // AMD / Intel 等非 NVIDIA：nvidia-smi 不存在时，用 Win32_VideoController
      // （原生 wmic）拿显卡名与显存总量；占用/温度等无源则优雅隐藏。
      final w = await _shell.run('wmic', [
        'path',
        'Win32_VideoController',
        'get',
        'Name,AdapterRAM',
        '/format:csv',
      ]);
      if (w != null) {
        for (final l in w.split('\n')) {
          final f = l.trim().split(',');
          if (f.length < 3 || f[0] == 'Node') continue;
          final name = f[2];
          if (name.isEmpty) continue;
          final ramMiB = int.tryParse(f[1]);
          result.add(
            GpuStat(
              name: name,
              memTotalMiB: (ramMiB != null && ramMiB > 0)
                  ? ramMiB ~/ (1024 * 1024)
                  : null,
            ),
          );
        }
      }
    }
    return result;
  }

  static String _adapterFromInstance(String inst) {
    // 形如 "0 - NVIDIA GeForce RTX 4070" 或引擎实例 "\engtype_3d_lvid_0_..."
    final dash = inst.indexOf(' - ');
    if (dash > 0) return inst.substring(0, dash);
    return 'GPU';
  }

  @override
  Future<List<ProcStat>> procs() async {
    // 主路径：纯 FFI 明细（快照+Times+MemoryInfo+TokenUser+镜像路径）；
    // 次路径：快照 + 原生 tasklist；两者皆失败时抛错由 UI 降级提示。
    final det = winProcessDetails();
    if (det != null) {
      return _buildProcsFFI(det);
    }
    final snap = winProcessSnapshot();
    final tl = await _tasklistRows();
    if (snap != null && tl != null) {
      return _buildProcs(snap, tl);
    }
    throw StateError('procs unavailable');
  }

  List<ProcStat> _buildProcsFFI(Map<int, ProcDetail> det) {
    final now = DateTime.now();
    final dt = now.difference(_prevProcTime).inMilliseconds / 1000.0;
    final next = <int, double>{};
    final list = <ProcStat>[];
    for (final e in det.entries) {
      final cpuSec = e.value.cpuSec;
      next[e.key] = cpuSec;
      double cpuPct = 0;
      if (dt > 0 && _prevProcTime.millisecondsSinceEpoch != 0) {
        final prev = _prevProcCpu[e.key];
        if (prev != null) {
          cpuPct = ((cpuSec - prev) / dt * 100).clamp(0, 100000);
        }
      }
      var rss = e.value.memBytes;
      var user = e.value.user;
      final extra = _tlExtra[e.key];
      if (extra != null) {
        if (rss == 0) rss = extra.memKb * 1024;
        user ??= extra.user;
      }
      final th = e.value.threads;
      final cmd = e.value.image.isEmpty ? null : e.value.image;
      list.add(
        ProcStat(
          pid: e.key,
          ppid: e.value.ppid,
          name: e.value.name,
          cpuPct: cpuPct,
          user: user,
          cmdline: cmd,
          rssBytes: rss == 0 ? null : rss,
          memPct: _totalMemMiB == 0
              ? null
              : rss / 1024 / 1024 / _totalMemMiB * 100,
          threads: th == 0 ? null : th,
        ),
      );
    }
    if (dt > 0) {
      _prevProcCpu = next;
      _prevProcTime = now;
    } else if (_prevProcTime.millisecondsSinceEpoch == 0) {
      _prevProcCpu = next;
      _prevProcTime = now;
    }
    _maybeEnrichTl();
    return list;
  }

  List<ProcStat> _buildProcs(
    Map<int, ({int ppid, int threads})> snap,
    Map<int, ({String name, int memKb, int cpuSec, String user})> tl,
  ) {
    final now = DateTime.now();
    final dt = now.difference(_prevProcTime).inMilliseconds / 1000.0;
    final next = <int, double>{};
    final list = <ProcStat>[];
    for (final e in tl.entries) {
      final cpuSec = e.value.cpuSec.toDouble();
      next[e.key] = cpuSec;
      double cpuPct = 0;
      if (dt > 0 && _prevProcTime.millisecondsSinceEpoch != 0) {
        final prev = _prevProcCpu[e.key];
        if (prev != null) {
          cpuPct = ((cpuSec - prev) / dt * 100).clamp(0, 100000);
        }
      }
      final rss = e.value.memKb * 1024;
      final th = snap[e.key]?.threads ?? 0;
      list.add(
        ProcStat(
          pid: e.key,
          ppid: snap[e.key]?.ppid ?? 0,
          name: e.value.name,
          cpuPct: cpuPct,
          user: e.value.user,
          cmdline: null,
          rssBytes: rss == 0 ? null : rss,
          memPct: _totalMemMiB == 0
              ? null
              : rss / 1024 / 1024 / _totalMemMiB * 100,
          threads: th == 0 ? null : th,
        ),
      );
    }
    if (dt > 0) {
      _prevProcCpu = next;
      _prevProcTime = now;
    } else if (_prevProcTime.millisecondsSinceEpoch == 0) {
      _prevProcCpu = next;
      _prevProcTime = now;
    }
    return list;
  }

  // 后台 tasklist /v 补采（保护进程/服务的 user+mem）：FFI 打不开的进程
  // 首屏缺这些字段，后台原生 tasklist（约 10s）补齐，不阻塞首屏。
  static const _bgInterval = Duration(seconds: 30);
  Map<int, ({String name, int memKb, int cpuSec, String user})> _tlExtra =
      const {};
  Future<void>? _tlInFlight;
  DateTime _tlTime = DateTime.fromMillisecondsSinceEpoch(0);

  void _maybeEnrichTl() {
    if (_tlInFlight != null) return;
    if (DateTime.now().difference(_tlTime) < _bgInterval) return;
    _tlInFlight = _enrichTl().whenComplete(() {
      _tlInFlight = null;
    });
  }

  Future<void> _enrichTl() async {
    try {
      final tl = await _tasklistRows();
      if (tl != null) _tlExtra = tl;
      _tlTime = DateTime.now();
    } catch (_) {
      _tlTime = DateTime.now();
    }
  }

  /// tasklist /v /fo csv /nh：原生 exe，一次调用给出
  /// 名称/内存占用/用户/CPU 时间，按 pid 键控。
  Future<Map<int, ({String name, int memKb, int cpuSec, String user})>?>
  _tasklistRows() async {
    if (!Platform.isWindows) return null;
    try {
      final lines = await _shell.lines('tasklist', const [
        '/v',
        '/fo',
        'csv',
        '/nh',
      ], timeout: const Duration(seconds: 20));
      if (lines.isEmpty) return null;
      final map = <int, ({String name, int memKb, int cpuSec, String user})>{};
      for (final l in lines) {
        final t = l.trim();
        if (!t.startsWith('"')) continue;
        final body = t.endsWith('"')
            ? t.substring(1, t.length - 1)
            : t.substring(1);
        final f = body.split('","');
        if (f.length < 8) continue;
        final pid = int.tryParse(f[1]);
        if (pid == null || pid <= 0) continue;
        final img = f[0];
        map[pid] = (
          name: img.endsWith('.exe') ? img.substring(0, img.length - 4) : img,
          memKb: int.tryParse(f[4].replaceAll(RegExp(r'[^0-9]'), '')) ?? 0,
          cpuSec: _parseCpuTime(f[7]),
          user: f[6],
        );
      }
      return map.isEmpty ? null : map;
    } catch (_) {
      return null;
    }
  }

  /// CPU 时间列：H:MM:SS / MM:SS / SS（随 locale 变化）。
  static int _parseCpuTime(String s) {
    final parts = s.trim().split(':');
    int h = 0, m = 0, sec = 0;
    try {
      if (parts.length == 3) {
        h = int.parse(parts[0]);
        m = int.parse(parts[1]);
        sec = int.parse(parts[2].split('.')[0]);
      } else if (parts.length == 2) {
        m = int.parse(parts[0]);
        sec = int.parse(parts[1].split('.')[0]);
      } else if (parts.length == 1) {
        sec = int.parse(parts[0].split('.')[0]);
      }
    } catch (_) {
      return 0;
    }
    return h * 3600 + m * 60 + sec;
  }

  @override
  Future<bool> kill(int pid) async {
    var r = await _shell.run('taskkill', ['/PID', '$pid']);
    if (r != null) return true;
    r = await _shell.run('taskkill', ['/PID', '$pid', '/F']);
    return r != null;
  }

  @override
  Future<BatteryStat?> battery() async {
    final p = winPowerStatus();
    if (p == null) return null;
    // BatteryFlag 位定义（winnt.h）：HIGH=0x1 / LOW=0x2 / CRITICAL=0x4 /
    // CHARGING=0x8 / NO_SYSTEM_BATTERY=0x80。0x80 表示台式机无电池。
    if ((p.flag & 0x80) != 0) return null;
    // 255 = 电量未知（无估计值），不做假数据。
    if (p.percent == 255) return null;
    final charging = (p.flag & 0x8) != 0;
    final full = !charging && p.percent >= 100;
    final String status;
    if (charging) {
      status = 'Charging';
    } else if (full) {
      status = 'Full';
    } else {
      status = 'Discharging';
    }
    return BatteryStat(
      percent: p.percent.clamp(0, 100),
      charging: charging,
      status: status,
      // 0xFFFFFFFF 表示未知/无估计值。
      timeToEmptyHours: !charging && p.lifeSec > 0 && p.lifeSec < 0x7ffffff0
          ? p.lifeSec / 3600.0
          : null,
      timeToFullHours: charging && p.fullSec > 0 && p.fullSec < 0x7ffffff0
          ? p.fullSec / 3600.0
          : null,
    );
  }
}

/// GPU 引擎/显存样本聚合：跨进程 SUM（clamp 0..100），usage 优先 3D。
double? _optDouble(List<String> parts, int i) =>
    i < parts.length ? double.tryParse(parts[i]) : null;

class GpuStatBuilder {
  GpuStatBuilder(this.name);

  final String name;
  final Map<String, List<double>> _eng = {};
  int? memUsedMiB;

  void accum(String engine, double value) {
    _eng.putIfAbsent(engine, () => []).add(value);
  }

  GpuStat build() {
    final engines = <String, double>{};
    for (final e in _eng.entries) {
      engines[e.key] = e.value.reduce((a, b) => a + b).clamp(0, 100);
    }
    final usage =
        engines['3D'] ??
        (engines.isEmpty
            ? null
            : engines.values.reduce((a, b) => a + b).clamp(0, 100));
    return GpuStat(
      name: name,
      usage: usage,
      memUsedMiB: memUsedMiB,
      engines: engines,
    );
  }
}
