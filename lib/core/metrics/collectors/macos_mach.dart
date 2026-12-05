import 'dart:ffi';

/// macOS 每核 CPU 占用采样（mach `host_processor_info`）。
///
/// 纯 dart:ffi，无原生代码。返回的数组以 integer_t 计大小：
/// stride = words / cpu_cnt（4 = 无 cpu_type 前缀，5 = 带前缀），
/// 据此解析每核 ticks；释放使用精确尺寸。任一环节失败返回 null，
/// 上层回退为"仅总占用"。
class MachCpuSampler {
  MachCpuSampler._(
    this._hostSelf,
    this._taskSelf,
    this._procInfo,
    this._dealloc,
    this._malloc,
    this._free,
  );

  final int Function() _hostSelf;

  /// vm_deallocate 的第一参数必须是 task right（mach_task_self()），
  /// 传 host 端口会失败并导致映射内存泄漏。
  final int Function() _taskSelf;
  final int Function(
    int,
    int,
    Pointer<Uint32>,
    Pointer<Pointer<Uint32>>,
    Pointer<Uint32>,
  )
  _procInfo;
  final int Function(int, Pointer<Void>, int) _dealloc;
  final Pointer<Void> Function(int) _malloc;
  final void Function(Pointer<Void>) _free;

  List<int>? _prev;

  static MachCpuSampler? tryOpen() {
    try {
      DynamicLibrary? lib;
      for (final name in const [
        'libSystem.B.dylib',
        '/usr/lib/libSystem.B.dylib',
      ]) {
        try {
          lib = DynamicLibrary.open(name);
          break;
        } catch (_) {}
      }
      if (lib == null) return null;
      return MachCpuSampler._(
        lib.lookupFunction<Uint64 Function(), int Function()>('mach_host_self'),
        lib.lookupFunction<Uint64 Function(), int Function()>('mach_task_self'),
        lib.lookupFunction<
          Int32 Function(
            Uint64,
            Uint32,
            Pointer<Uint32>,
            Pointer<Pointer<Uint32>>,
            Pointer<Uint32>,
          ),
          int Function(
            int,
            int,
            Pointer<Uint32>,
            Pointer<Pointer<Uint32>>,
            Pointer<Uint32>,
          )
        >('host_processor_info'),
        lib.lookupFunction<
          Int32 Function(Uint64, Pointer<Void>, Uint64),
          int Function(int, Pointer<Void>, int)
        >('vm_deallocate'),
        lib.lookupFunction<
          Pointer<Void> Function(Uint64),
          Pointer<Void> Function(int)
        >('malloc'),
        lib.lookupFunction<
          Void Function(Pointer<Void>),
          void Function(Pointer<Void>)
        >('free'),
      );
    } catch (_) {
      return null;
    }
  }

  /// 返回每核占用 0..100（需两次采样差分）；不可用时返回 null。
  List<double>? sample() {
    final host = _hostSelf();
    final procCount = _malloc(4).cast<Uint32>();
    final infoWords = _malloc(4).cast<Uint32>();
    final ptrPtr = _malloc(8).cast<Pointer<Uint32>>();
    Pointer<Uint32>? arr;
    var words = 0;
    try {
      procCount.value = 0;
      infoWords.value = 0;
      ptrPtr.value = nullptr;
      final ret = _procInfo(
        host,
        2 /* PROCESSOR_CPU_LOAD_INFO */,
        procCount,
        ptrPtr,
        infoWords,
      );
      if (ret != 0) return null;
      final n = procCount.value;
      words = infoWords.value;
      arr = ptrPtr.value;
      if (n == 0 || n > 512 || words <= 0 || arr == nullptr) return null;
      final stride = words ~/ n;
      if (stride != 4 && stride != 5) return null;

      final base = arr.cast<Uint32>();
      final offset = stride == 5 ? 1 : 0;
      final ticks = <List<int>>[
        for (var i = 0; i < n; i++)
          [
            base[i * stride + offset],
            base[i * stride + offset + 1],
            base[i * stride + offset + 2],
            base[i * stride + offset + 3],
          ],
      ];

      final prev = _prev;
      _prev = [for (final t in ticks) ...t];
      if (prev == null || prev.length != ticks.length * 4) return null;

      final result = <double>[];
      for (var i = 0; i < n; i++) {
        var total = 0;
        var ptotal = 0;
        for (var k = 0; k < 4; k++) {
          final d = ticks[i][k] - prev[i * 4 + k];
          if (d < 0 || d > (1 << 31)) return null;
          total += ticks[i][k];
          ptotal += prev[i * 4 + k];
        }
        final dt = total - ptotal;
        if (dt <= 0) {
          result.add(0);
          continue;
        }
        // cpu_ticks 按 cpu_state_t 索引：USER=0 SYSTEM=1 IDLE=2 NICE=3。
        final idle = ticks[i][2] - prev[i * 4 + 2];
        result.add(((dt - idle) / dt * 100).clamp(0, 100));
      }
      return result;
    } catch (_) {
      return null;
    } finally {
      // arr 未赋值时为 Dart null：null != nullptr 为真，须显式判空。
      if (arr != null && arr != nullptr) {
        try {
          _dealloc(_taskSelf(), arr.cast<Void>(), words * 4);
        } catch (_) {}
      }
      _free(procCount.cast<Void>());
      _free(infoWords.cast<Void>());
      _free(ptrPtr.cast<Void>());
    }
  }
}
