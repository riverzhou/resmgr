import 'dart:async';

import 'collector.dart';
import 'models.dart';

/// 指标采样服务。
///
/// - 快组（cpu/mem/disks/nets/gpus）按 [tick] 轮询；
/// - 慢组（procs）按 [procTick] 轮询；
/// - 通过广播流推送 [Snapshot]；采集失败时保留上一次的值。
///
/// 推送策略（刷新同步）：
/// - **首屏预热期**（第一次 pollFast 完成前）逐源推送——最快的源先显示；
/// - **稳态**改为批量推送——快组全部源完成后一次 emit，
///   所有盒在**同一帧**刷新，不再各自为政。
class MetricsService {
  MetricsService({
    ResourceCollector? collector,
    Duration? tick,
    Duration? procTick,
  }) : collector = collector ?? createCollector(),
       _tick = tick ?? const Duration(milliseconds: 1000),
       _procTick = procTick ?? const Duration(seconds: 1);

  final ResourceCollector collector;

  final StreamController<Snapshot> _controller =
      StreamController<Snapshot>.broadcast();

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

  /// 慢组启动延迟定时器（避免与首屏采集争抢资源；stop 时取消）。
  Timer? _slowBootTimer;

  final Map<String, String> _errors = {};

  /// 各采集源最近一次失败原因（key = cpu/mem/disks/...）；成功即清除。
  /// UI 据此优雅提示"降级"，而不是静默吞错。
  Map<String, String> get lastErrors => Map.unmodifiable(_errors);

  final Set<String> _polled = {};

  /// 该采集源是否已成功完成过一次轮询。
  /// UI 据此区分"采集中…"（尚未有结果）与"未检测到"（确实没有）。
  bool hasPolled(String key) => _polled.contains(key);

  SystemInfo? _info;
  CpuStat? _cpu;
  MemStat? _mem;
  List<DiskStat> _disks = const [];
  List<NetStat> _nets = const [];
  List<GpuStat> _gpus = const [];
  List<ProcStat> _procs = const [];
  BatteryStat? _battery;

  Snapshot? get latest {
    return Snapshot(
      at: DateTime.now(),
      info: _info,
      cpu: _cpu,
      mem: _mem,
      disks: _disks,
      nets: _nets,
      gpus: _gpus,
      procs: _procs,
      battery: _battery,
    );
  }

  /// 启动采样循环（首屏 < 1s 策略）：
  ///
  /// 1. 立即推送一份空快照 —— UI 第一帧即渲染完整布局骨架；
  /// 2. 系统信息（info，较慢的 CIM 查询）转后台加载，不阻塞首屏；
  /// 3. 首屏预热期快组逐源完成逐源推送 —— 最快的源先显示；
  /// 4. 进程列表（慢组）延迟 250ms 启动，避免与首屏采集争抢资源。
  Future<void> start() async {
    _stopped = false;
    _fastTimer ??= Timer.periodic(_tick, (_) => pollFast());
    _slowTimer ??= Timer.periodic(_procTick, (_) => pollSlow());
    _emit(); // 骨架快照：所有字段为 null，UI 显示"采集中…"占位
    unawaited(_loadInfo());
    await pollFast();
    // await 期间可能已 stop()/重复 start()：复位旧定时器并尊重停止态。
    _slowBootTimer?.cancel();
    _slowBootTimer = _stopped
        ? null
        : Timer(const Duration(milliseconds: 250), pollSlow);
  }

  Future<void> _loadInfo() async {
    final info = await _safe('info', collector.info);
    if (info != null) {
      _info = info;
      _emit();
    }
  }

  void stop() {
    _stopped = true;
    _fastTimer?.cancel();
    _slowTimer?.cancel();
    _fastTimer = null;
    _slowTimer = null;
    _slowBootTimer?.cancel();
    _slowBootTimer = null;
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
  ///
  /// 各源并行采集；首屏预热期逐源推送（最快源先显示），
  /// 预热期结束后改为**批量推送**：全部源完成后一次 emit，
  /// 保证各盒刷新时刻一致（同步观感）。
  Future<void> pollFast() async {
    if (paused || _busyFast) return;
    _busyFast = true;
    try {
      final warmup = _warmup;
      await Future.wait([
        _source<CpuStat>('cpu', collector.cpu, (v) => _cpu = v, emit: warmup),
        _source<MemStat>('mem', collector.mem, (v) => _mem = v, emit: warmup),
        _source<List<DiskStat>>(
          'disks',
          collector.disks,
          (v) => _disks = v,
          emit: warmup,
        ),
        _source<List<NetStat>>(
          'nets',
          collector.nets,
          (v) => _nets = v,
          emit: warmup,
        ),
        _source<List<GpuStat>>(
          'gpus',
          collector.gpus,
          (v) => _gpus = v,
          emit: warmup,
        ),
        // 成功即应用（含 null：电池移除后清除旧值）；异常由 _source
        // 捕获保留旧值。
        _source<BatteryStat?>('battery', collector.battery, (v) {
          _battery = v;
        }, emit: warmup),
      ]);
      if (warmup) _warmup = false;
      _emit();
    } finally {
      _busyFast = false;
    }
  }

  /// 首屏预热期标记：第一次 pollFast 完成前逐源推送，之后批量推送。
  bool _warmup = true;

  /// stop() 后置位：start() 的 await 期间被停止时不再创建慢组定时器。
  bool _stopped = false;

  /// 单源采集：成功则应用结果（[emit] 为 true 时立即推送快照）；
  /// 失败记录错误、保留旧值。
  Future<void> _source<T>(
    String key,
    Future<T> Function() f,
    void Function(T value) apply, {
    bool emit = true,
  }) async {
    try {
      final v = await f();
      _errors.remove(key);
      _polled.add(key);
      apply(v);
      if (emit) _emit();
    } catch (e) {
      _errors[key] = e.toString();
    }
  }

  /// 轮询进程列表并推送快照。
  Future<void> pollSlow() async {
    if (paused || _busySlow) return;
    _busySlow = true;
    try {
      _procs = await _safe('procs', collector.procs) ?? _procs;
      _emit(slow: true);
    } finally {
      _busySlow = false;
    }
  }

  void _emit({bool slow = false}) {
    if (_controller.isClosed) return;
    _controller.add(
      Snapshot(
        slow: slow,
        at: DateTime.now(),
        info: _info,
        cpu: _cpu,
        mem: _mem,
        disks: _disks,
        nets: _nets,
        gpus: _gpus,
        procs: _procs,
        battery: _battery,
      ),
    );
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
