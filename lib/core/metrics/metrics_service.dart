import 'dart:async';

import 'collector.dart';
import 'models.dart';

/// 指标采样服务。
///
/// - 快组（cpu/mem/disks/nets/gpus）按 [tick] 轮询；
/// - 慢组（procs）按 [procTick] 轮询；
/// - 通过广播流推送 [Snapshot]；采集失败时保留上一次的值。
class MetricsService {
  MetricsService({
    ResourceCollector? collector,
    Duration? tick,
    Duration? procTick,
  })  : collector = collector ?? createCollector(),
        _tick = tick ?? const Duration(milliseconds: 1000),
        _procTick = procTick ?? const Duration(seconds: 3);

  final ResourceCollector collector;

  final StreamController<Snapshot> _controller = StreamController<Snapshot>.broadcast();

  /// 快照流（广播）。
  Stream<Snapshot> get stream => _controller.stream;

  Duration _tick;
  Duration _procTick;

  /// 暂停采样（UI 暂停按钮）。
  bool paused = false;

  bool _busyFast = false;
  bool _busySlow = false;

  Timer? _fastTimer;
  Timer? _slowTimer;

  final Map<String, String> _errors = {};

  /// 各采集源最近一次失败原因（key = cpu/mem/disks/...）；成功即清除。
  /// UI 据此优雅提示"降级"，而不是静默吞错。
  Map<String, String> get lastErrors => Map.unmodifiable(_errors);

  SystemInfo? _info;
  CpuStat? _cpu;
  MemStat? _mem;
  List<DiskStat> _disks = const [];
  List<NetStat> _nets = const [];
  List<GpuStat> _gpus = const [];
  List<ProcStat> _procs = const [];
  BatteryStat? _battery;

  Snapshot? get latest {
    final info = _info;
    if (info == null) return null;
    return Snapshot(
      at: DateTime.now(),
      info: info,
      cpu: _cpu,
      mem: _mem,
      disks: _disks,
      nets: _nets,
      gpus: _gpus,
      procs: _procs,
      battery: _battery,
    );
  }

  /// 启动采样循环。
  Future<void> start() async {
    _info ??= await _safe('info', collector.info);
    _fastTimer ??= Timer.periodic(_tick, (_) => pollFast());
    _slowTimer ??= Timer.periodic(_procTick, (_) => pollSlow());
    await pollFast();
    await pollSlow();
  }

  void stop() {
    _fastTimer?.cancel();
    _slowTimer?.cancel();
    _fastTimer = null;
    _slowTimer = null;
  }

  void dispose() {
    stop();
    _controller.close();
  }

  set tick(Duration value) {
    _tick = value;
    if (_fastTimer != null) {
      _fastTimer!.cancel();
      _fastTimer = Timer.periodic(value, (_) => pollFast());
    }
  }

  set procTick(Duration value) {
    _procTick = value;
    if (_slowTimer != null) {
      _slowTimer!.cancel();
      _slowTimer = Timer.periodic(value, (_) => pollSlow());
    }
  }

  /// 轮询快组指标并推送快照。
  Future<void> pollFast() async {
    if (paused || _busyFast) return;
    _busyFast = true;
    try {
      // 并行采集：首屏耗时 = 最慢单源，而非各源之和
      final results = await Future.wait([
        _safe('cpu', collector.cpu),
        _safe('mem', collector.mem),
        _safe('disks', collector.disks),
        _safe('nets', collector.nets),
        _safe('gpus', collector.gpus),
        _safe('battery', collector.battery),
      ]);
      _cpu = results[0] as CpuStat? ?? _cpu;
      _mem = results[1] as MemStat? ?? _mem;
      _disks = results[2] as List<DiskStat>? ?? _disks;
      _nets = results[3] as List<NetStat>? ?? _nets;
      _gpus = results[4] as List<GpuStat>? ?? _gpus;
      final b = results[5] as BatteryStat?;
      if (b != null) _battery = b;
      _emit();
    } finally {
      _busyFast = false;
    }
  }

  /// 轮询进程列表并推送快照。
  Future<void> pollSlow() async {
    if (paused || _busySlow) return;
    _busySlow = true;
    try {
      _procs = await _safe('procs', collector.procs) ?? _procs;
      _emit();
    } finally {
      _busySlow = false;
    }
  }

  void _emit() {
    final info = _info;
    if (info == null || _controller.isClosed) return;
    _controller.add(Snapshot(
      at: DateTime.now(),
      info: info,
      cpu: _cpu,
      mem: _mem,
      disks: _disks,
      nets: _nets,
      gpus: _gpus,
      procs: _procs,
      battery: _battery,
    ));
  }

  Future<T?> _safe<T>(String key, Future<T> Function() f) async {
    try {
      final v = await f();
      _errors.remove(key);
      return v;
    } catch (e) {
      _errors[key] = e.toString();
      return null;
    }
  }
}