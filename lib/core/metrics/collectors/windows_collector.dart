import 'dart:convert';

import '../collector.dart';
import '../models.dart';
import '../../util/shell.dart';

/// Windows 采集器：PowerShell（Get-Counter / Get-CimInstance / Get-Volume）
/// 与 nvidia-smi（可选）。不写任何原生代码。
class WindowsCollector implements ResourceCollector {
  final Shell _shell = const Shell();

  int? _baseClockMhz;
  int _logicalCores = 1;
  int _totalMemMiB = 0;

  // 差分状态
  Map<int, double> _prevProcCpu = const {};
  DateTime _prevProcTime = DateTime.fromMillisecondsSinceEpoch(0);
  final Map<String, int> _netDownTotal = {};
  final Map<String, int> _netUpTotal = {};
  DateTime _prevNetTime = DateTime.fromMillisecondsSinceEpoch(0);

  Future<Object?> _ps(String script) async {
    final out = await _shell.run(
      'powershell',
      ['-NoProfile', '-NonInteractive', '-Command', script],
      timeout: const Duration(seconds: 20),
    );
    if (out == null || out.trim().isEmpty) return null;
    try {
      return jsonDecode(out.trim());
    } catch (_) {
      return null;
    }
  }

  Map<String, dynamic>? _asMap(Object? o) => o is Map<String, dynamic> ? o : null;
  List<dynamic> _asList(Object? o) => o is List ? o : const [];

  static double _d(dynamic v) {
    if (v == null) return 0;
    if (v is num) return v.toDouble();
    return double.tryParse(v.toString()) ?? 0;
  }

  static int _i(dynamic v) => _d(v).round();

  @override
  Future<SystemInfo> info() async {
    final data = await _ps(r'''
$os=Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue;
$cpu=Get-CimInstance Win32_Processor -ErrorAction SilentlyContinue | Select-Object -First 1;
$gpu=@(Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue | ForEach-Object { $_.Name });
@{os=$os.Caption;host=$env:COMPUTERNAME;cpu=$cpu.Name;cores=$cpu.NumberOfCores;log=$cpu.NumberOfLogicalProcessors;max=$cpu.MaxClockSpeed;boot=$os.LastBootUpTime.ToString('o');gpu=$gpu}|ConvertTo-Json -Compress -Depth 3
''');
    final map = _asMap(data);
    _baseClockMhz = _i(map?['max']) == 0 ? null : _i(map?['max']);
    final log = _i(map?['log']);
    if (log > 0) _logicalCores = log;
    DateTime? boot;
    final bootStr = map?['boot'] as String?;
    if (bootStr != null) boot = DateTime.tryParse(bootStr);
    return SystemInfo(
      osName: (map?['os'] as String?) ?? 'Windows',
      hostname: (map?['host'] as String?) ?? '',
      cpuName: (map?['cpu'] as String?) ?? 'CPU',
      logicalCores: _logicalCores,
      physicalCores: _i(map?['cores']) == 0 ? null : _i(map?['cores']),
      gpuNames: _asList(map?['gpu']).map((e) => e.toString()).toList(),
      bootTime: boot,
    );
  }

  @override
  Future<CpuStat> cpu() async {
    final data = await _ps(r'''
$c=Get-Counter -Counter @('\Processor(_Total)\% Processor Time','\Processor(*)\% Processor Time') -SampleInterval 1 -MaxSamples 2 -ErrorAction SilentlyContinue | Select-Object -Last 1;
$f=Get-Counter -Counter '\Processor Information(_Total)\% Processor Performance' -SampleInterval 1 -MaxSamples 2 -ErrorAction SilentlyContinue | Select-Object -Last 1;
$t=@();
try { $t=@(Get-CimInstance -ClassName MSAcpi_ThermalZoneTemperature -ErrorAction Stop | ForEach-Object { $_.CurrentTemperature }) } catch {}
@{cpu=@($c.CounterSamples|Select-Object InstanceName,CookedValue);perf=@($f.CounterSamples|Select-Object CookedValue);temp=$t}|ConvertTo-Json -Compress -Depth 4
''');
    final map = _asMap(data);
    if (map == null) throw StateError('cpu counters unavailable');
    final samples = _asList(map['cpu']).map((e) => e as Map<String, dynamic>).toList();
    double total = 0;
    final byIndex = <int, CoreStat>{};
    for (final s in samples) {
      final name = s['InstanceName'] as String? ?? '';
      // 中文系统上实例名为小写 "_total"
      if (name.toLowerCase() == '_total') {
        total = _d(s['CookedValue']);
        continue;
      }
      final n = int.tryParse(name);
      if (n != null) byIndex[n] = CoreStat(usage: _d(s['CookedValue']));
    }
    final coresInOrder = <CoreStat>[
      for (var i = 0; i < byIndex.length; i++)
        byIndex[i] ?? CoreStat(usage: 0),
    ];
    final perfList = _asList(map['perf']);
    double? freq;
    if (perfList.isNotEmpty && _baseClockMhz != null) {
      freq = _baseClockMhz! * _d((perfList.first as Map)['CookedValue']) / 100.0;
    }
    double? temp;
    final tempList = _asList(map['temp']);
    if (tempList.isNotEmpty) {
      final c = _d(tempList.first) / 10.0 - 273.15;
      if (c > 0 && c < 150) temp = c;
    }
    return CpuStat(
      usage: total,
      cores: coresInOrder,
      logicalCores: _logicalCores,
      freqMhz: freq,
      tempC: temp,
    );
  }

  @override
  Future<MemStat> mem() async {
    final data = await _ps(r'''
$os=Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue;
$pf=@(Get-CimInstance Win32_PageFileUsage -ErrorAction SilentlyContinue | Select-Object AllocatedBaseSize,CurrentUsage);
@{tot=$os.TotalVisibleMemorySize;free=$os.FreePhysicalMemory;pf=$pf}|ConvertTo-Json -Compress -Depth 3
''');
    final map = _asMap(data);
    if (map == null) throw StateError('mem unavailable');
    final totMiB = _i(map['tot']) ~/ 1024;
    final freeMiB = _i(map['free']) ~/ 1024;
    _totalMemMiB = totMiB;
    int? swapTotal;
    int? swapUsed;
    final pf = _asList(map['pf']);
    if (pf.isNotEmpty) {
      var t = 0, u = 0;
      for (final e in pf) {
        final m = e as Map<String, dynamic>;
        t += _i(m['AllocatedBaseSize']);
        u += _i(m['CurrentUsage']);
      }
      swapTotal = t;
      swapUsed = u;
    }
    return MemStat(
      totalMiB: totMiB,
      usedMiB: totMiB - freeMiB,
      availableMiB: freeMiB,
      swapTotalMiB: swapTotal,
      swapUsedMiB: swapUsed,
    );
  }

  @override
  Future<List<DiskStat>> disks() async {
    final data = await _ps(r'''
$d=Get-Counter -Counter @('\LogicalDisk(*)\Disk Read Bytes/sec','\LogicalDisk(*)\Disk Write Bytes/sec') -SampleInterval 1 -MaxSamples 2 -ErrorAction SilentlyContinue | Select-Object -Last 1;
$v=@(Get-Volume -ErrorAction SilentlyContinue | Select-Object DriveLetter,Size,SizeRemaining);
$p=@(Get-Partition -ErrorAction SilentlyContinue | Select-Object DiskNumber,DriveLetter);
$m=@(Get-CimInstance Win32_DiskDrive -ErrorAction SilentlyContinue | Select-Object Model,DeviceID);
@{io=@($d.CounterSamples|Select-Object InstanceName,CookedValue);vol=$v;part=$p;disk=$m}|ConvertTo-Json -Compress -Depth 4
''');
    final map = _asMap(data);
    if (map == null) return const [];
    // 卷字母 -> IO（用 PathName 区分读/写方向）
    final read = <String, double>{};
    final write = <String, double>{};
    for (final e in _asList(map['io'])) {
      final m = e as Map<String, dynamic>;
      final inst = (m['InstanceName'] as String? ?? '');
      final path = m['PathName'] as String? ?? '';
      if (inst.endsWith(':')) {
        final letter = inst.substring(0, inst.length - 1);
        if (path.contains('Read')) {
          read[letter] = _d(m['CookedValue']);
        } else {
          write[letter] = _d(m['CookedValue']);
        }
      }
    }
    // 卷字母 -> 物理盘号
    final letterToDisk = <String, int>{};
    for (final e in _asList(map['part'])) {
      final m = e as Map<String, dynamic>;
      final letter = m['DriveLetter'] as String?;
      final num = m['DiskNumber'];
      if (letter != null && num != null) letterToDisk[letter] = _i(num);
    }
    // 盘号 -> 型号
    final modelByDisk = <int, String>{};
    for (final e in _asList(map['disk'])) {
      final m = e as Map<String, dynamic>;
      final dev = (m['DeviceID'] as String? ?? '');
      final n = int.tryParse(dev.replaceAll(RegExp(r'\D'), ''));
      if (n != null) modelByDisk[n] = (m['Model'] as String?)?.trim() ?? '';
    }
    // 按物理盘聚合卷
    final agg = <int, DiskStat>{};
    final volRead = <String, double>{};
    final volWrite = <String, double>{};
    final volSize = <String, int>{};
    final volFree = <String, int>{};
    for (final e in _asList(map['vol'])) {
      final m = e as Map<String, dynamic>;
      final letter = m['DriveLetter'] as String?;
      final size = _i(m['Size']);
      if (letter == null || size <= 0) continue;
      volSize[letter] = size;
      volFree[letter] = _i(m['SizeRemaining']);
      volRead[letter] = read[letter] ?? 0;
      volWrite[letter] = write[letter] ?? 0;
      final disk = letterToDisk[letter] ?? -1;
      final cur = agg[disk];
      agg[disk] = DiskStat(
        id: 'disk$disk',
        name: modelByDisk[disk]?.isNotEmpty == true ? modelByDisk[disk]! : 'Disk $disk',
        readBps: (cur?.readBps ?? 0) + (volRead[letter] ?? 0),
        writeBps: (cur?.writeBps ?? 0) + (volWrite[letter] ?? 0),
        model: modelByDisk[disk],
        sizeBytes: (cur?.sizeBytes ?? 0) + size,
        freeBytes: (cur?.freeBytes ?? 0) + (volFree[letter] ?? 0),
      );
    }
    final list = agg.values.toList()..sort((a, b) => a.id.compareTo(b.id));
    return list;
  }

  @override
  Future<List<NetStat>> nets() async {
    final data = await _ps(r'''
$n=Get-Counter -Counter @('\Network Interface(*)\Bytes Received/sec','\Network Interface(*)\Bytes Sent/sec') -SampleInterval 1 -MaxSamples 2 -ErrorAction SilentlyContinue | Select-Object -Last 1;
@{io=@($n.CounterSamples|Select-Object InstanceName,CookedValue)}|ConvertTo-Json -Compress -Depth 3
''');
    final map = _asMap(data);
    if (map == null) return const [];
    final now = DateTime.now();
    final dt = _prevNetTime.millisecondsSinceEpoch == 0
        ? 0.0
        : now.difference(_prevNetTime).inMilliseconds / 1000.0;
    final down = <String, double>{};
    final up = <String, double>{};
    for (final e in _asList(map['io'])) {
      final m = e as Map<String, dynamic>;
      final inst = m['InstanceName'] as String? ?? '';
      if (inst.toLowerCase().contains('loopback')) continue;
      final v = _d(m['CookedValue']);
      final path = m['PathName'] as String? ?? '';
      if (path.contains('Received')) {
        down[inst] = v;
      } else {
        up[inst] = v;
      }
    }
    final ifaces = {...down.keys, ...up.keys}.toList()..sort();
    final result = <NetStat>[];
    for (final iface in ifaces) {
      final d = down[iface] ?? 0;
      final u = up[iface] ?? 0;
      if (_prevNetTime.millisecondsSinceEpoch != 0 && dt > 0) {
        _netDownTotal[iface] = (_netDownTotal[iface] ?? 0) + (d * dt).round();
        _netUpTotal[iface] = (_netUpTotal[iface] ?? 0) + (u * dt).round();
      }
      result.add(NetStat(
        iface: iface,
        downBps: d,
        upBps: u,
        totalDownBytes: _netDownTotal[iface],
        totalUpBytes: _netUpTotal[iface],
      ));
    }
    if (dt > 0) _prevNetTime = now;
    return result;
  }

  @override
  Future<List<GpuStat>> gpus() async {
    final data = await _ps(r'''
$eng=@();
try { $e=Get-Counter -Counter '\GPU Engine(*)\Utilization Percentage' -SampleInterval 1 -MaxSamples 2 -ErrorAction Stop | Select-Object -Last 1; $eng=@($e.CounterSamples|Select-Object InstanceName,CookedValue) } catch {}
$mem=@();
try { $m=Get-Counter -Counter '\GPU Adapter Memory(*)\Dedicated Usage' -SampleInterval 1 -MaxSamples 2 -ErrorAction Stop | Select-Object -Last 1; $mem=@($m.CounterSamples|Select-Object InstanceName,CookedValue) } catch {}
@{eng=$eng;mem=$mem}|ConvertTo-Json -Compress -Depth 4
''');
    final map = _asMap(data);
    final byAdapter = <String, GpuStatBuilder>{};
    const engKeys = {
      'engtype_3d': '3D',
      'engtype_copy': 'Copy',
      'engtype_video_decode': 'VideoDecode',
      'engtype_video_encode': 'VideoEncode',
      'engtype_compute': 'Compute',
    };
    if (map != null) {
      for (final e in _asList(map['eng'])) {
        final m = e as Map<String, dynamic>;
        final inst = m['InstanceName'] as String? ?? '';
        final adapter = _adapterFromInstance(inst);
        final builder = byAdapter.putIfAbsent(adapter, () => GpuStatBuilder(adapter));
        for (final entry in engKeys.entries) {
          if (inst.toLowerCase().contains(entry.key)) {
            builder.accum(entry.value, _d(m['CookedValue']));
          }
        }
      }
      for (final e in _asList(map['mem'])) {
        final m = e as Map<String, dynamic>;
        final inst = m['InstanceName'] as String? ?? '';
        final adapter = _adapterFromInstance(inst);
        final builder = byAdapter.putIfAbsent(adapter, () => GpuStatBuilder(adapter));
        builder.memUsedMiB = _i(m['CookedValue']) ~/ (1024 * 1024);
      }
    }
    var result = byAdapter.values.map((b) => b.build()).toList();
    if (result.isEmpty) {
      // nvidia-smi 兜底
      final nv = await _shell.run('nvidia-smi', [
        '--query-gpu=name,utilization.gpu,memory.used,memory.total,temperature.gpu,power.draw',
        '--format=csv,noheader,nounits',
      ]);
      if (nv != null) {
        for (final line in nv.split('\n')) {
          final parts = line.split(',').map((e) => e.trim()).toList();
          if (parts.length < 6) continue;
          result.add(GpuStat(
            name: parts[0],
            usage: double.tryParse(parts[1]),
            memUsedMiB: int.tryParse(parts[2]),
            memTotalMiB: int.tryParse(parts[3]),
            tempC: double.tryParse(parts[4]),
            powerW: double.tryParse(parts[5]),
          ));
        }
      }
    } else {
      // 有 PDH 数据时，用 nvidia-smi 补齐缺失字段（温度/功耗/显存总量等）
      final nv = await _shell.run('nvidia-smi', [
        '--query-gpu=name,utilization.gpu,memory.used,memory.total,temperature.gpu,power.draw',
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
                usage: g.usage ?? double.tryParse(r[1]),
                // PDH 读数为 0 时视为缺失，用 nvidia-smi 兜底
                memUsedMiB: pdhUsed == 0 ? int.tryParse(r[2]) : pdhUsed,
                memTotalMiB: g.memTotalMiB ?? int.tryParse(r[3]),
                tempC: double.tryParse(r[4]),
                powerW: double.tryParse(r[5]),
                engines: g.engines,
              );
            }
          }
          return g;
        }).toList();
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
    final data = await _ps(r'''
$gp=@(Get-Process -ErrorAction SilentlyContinue | Select-Object Id,Name,@{n='cpu';e={$_.CPU}},@{n='ws';e={$_.WorkingSet64}},@{n='th';e={try{$_.Threads.Count}catch{0}}});
$wmi=@(Get-CimInstance Win32_Process -ErrorAction SilentlyContinue | Select-Object ProcessId,ParentProcessId,CommandLine);
$wh=@{}; foreach($x in $wmi){$wh[[int]$x.ProcessId]=$x};
$u=@{};
try { foreach($l in (tasklist /v /fo csv /nh 2>$null)){ $f=$l -split '","'; if($f.Count -ge 7){ $id=0; if([int]::TryParse($f[1].Replace('"',''),[ref]$id)){ $u[$id]=$f[6].Replace('"','') } } } } catch {}
$out=@();
foreach($p in $gp){ $w=$wh[[int]$p.Id]; $out+=[pscustomobject]@{pid=[int]$p.Id;ppid=if($w){[int]$w.ParentProcessId}else{0};name=$p.Name;cpu=$p.cpu;ws=$p.ws;th=$p.th;cmd=$w.CommandLine;user=if($u.ContainsKey([int]$p.Id)){$u[[int]$p.Id]}} };
$out|ConvertTo-Json -Compress -Depth 3
''');
    final rows = _asList(data);
    if (rows.isEmpty && data == null) throw StateError('procs unavailable');
    final list = <ProcStat>[];
    final now = DateTime.now();
    final dt = now.difference(_prevProcTime).inMilliseconds / 1000.0;
    final next = <int, double>{};
    for (final e in rows) {
      final m = e as Map<String, dynamic>;
      final pid = _i(m['pid']);
      if (pid <= 0) continue;
      final cpuSec = _d(m['cpu']);
      next[pid] = cpuSec;
      double cpuPct = 0;
      if (dt > 0 && _prevProcTime.millisecondsSinceEpoch != 0) {
        final prev = _prevProcCpu[pid];
        if (prev != null) {
          cpuPct = ((cpuSec - prev) / dt * 100).clamp(0, 100000);
        }
      }
      final rss = _i(m['ws']);
      list.add(ProcStat(
        pid: pid,
        ppid: _i(m['ppid']),
        name: (m['name'] as String?)?.trim() ?? 'unknown',
        cpuPct: cpuPct,
        user: (m['user'] as String?)?.trim(),
        cmdline: (m['cmd'] as String?)?.trim(),
        rssBytes: rss == 0 ? null : rss,
        memPct: _totalMemMiB == 0 ? null : rss / 1024 / 1024 / _totalMemMiB * 100,
        threads: _i(m['th']) == 0 ? null : _i(m['th']),
      ));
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

  @override
  Future<BatteryStat?> battery() async {
    final data = await _ps(r'''
$b=Get-CimInstance Win32_Battery -ErrorAction SilentlyContinue | Select-Object -First 1;
if($null -eq $b){ '' } else { @{p=$b.EstimatedChargeRemaining;s=$b.BatteryStatus;t=$b.EstimatedRunTime}|ConvertTo-Json -Compress }
''');
    final m = _asMap(data);
    if (m == null) return null;
    final p = _i(m['p']);
    final s = _i(m['s']);
    final t = _i(m['t']);
    // Win32_Battery.BatteryStatus: 1放电 2接通 3充满 4低 5危急 6-8充电 10部分 11充电未知
    const statusNames = {
      1: 'Discharging',
      2: 'AC power',
      3: 'Full',
      4: 'Low',
      5: 'Critical',
      6: 'Charging',
      7: 'Charging',
      8: 'Charging',
      10: 'Partially charged',
      11: 'Charging',
    };
    final charging = s == 6 || s == 7 || s == 8 || s == 11;
    return BatteryStat(
      percent: p.clamp(0, 100),
      charging: charging,
      status: statusNames[s],
      timeToEmptyHours: !charging && t > 0 ? t / 60.0 : null,
    );
  }

  @override
  Future<bool> kill(int pid) async {
    var r = await _shell.run('taskkill', ['/PID', '$pid']);
    if (r != null) return true;
    r = await _shell.run('taskkill', ['/PID', '$pid', '/F']);
    return r != null;
  }
}

/// GPU 多引擎采样累加器（同一适配器多个引擎实例求均值）。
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
      engines[e.key] = e.value.reduce((a, b) => a + b) / e.value.length;
    }
    final usage = engines['3D'] ??
        (engines.isEmpty
            ? null
            : engines.values.reduce((a, b) => a + b) / engines.length);
    return GpuStat(
      name: name,
      usage: usage,
      memUsedMiB: memUsedMiB,
      engines: engines,
    );
  }
}