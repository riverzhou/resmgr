import 'dart:ffi';

/// macOS 每核 CPU 占用采样（mach `host_processor_info`）。
///
/// 纯 dart:ffi，无原生代码。返回的数组以 integer_t 计大小：
/// stride = words / cpu_cnt（4 = 无 cpu_type 前缀，5 = 带前缀），
/// 据此解析每核 ticks；释放使用精确尺寸。任一环节失败返回 null，
/// 上层回退为"仅总占用"。
class MachCpuSampler {
  MachCpuSampler._(this._hostSelf, this._procInfo, this._dealloc, this._malloc, this._free);

  final _HostSelf _hostSelf;
  final _HostProcInfo _procInfo;
  final _VmDealloc _dealloc;
  final _Malloc _malloc;
  final _Free _free;

  List<int>? _prev;

  static MachCpuSampler? tryOpen() {
    try {
      DynamicLibrary? lib;
      for (final name in const ['libSystem.B.dylib', '/usr/lib/libSystem.B.dylib']) {
        try {
          lib = DynamicLibrary.open(name);
          break;
        } catch (_) {}
      }
      if (lib == null) return null;
      return MachCpuSampler._(
        lib.lookupFunction<_HostSelf, int Function()>('mach_host_self'),
        lib.lookupFunction<_HostProcInfo, int Function(int, int, Pointer<Uint32>, Pointer<Pointer<Uint32>>, Pointer<Uint32>)>(
            'host_processor_info'),
        lib.lookupFunction<_VmDealloc, int Function(int, Pointer<Void>, int)>('vm_deallocate'),
        lib.lookupFunction<_Malloc, Pointer<Void> Function(int)>('malloc'),
        lib.lookupFunction<_Free, void Function(Pointer<Void>)>('free'),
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
    Pointer<Uint32>? info;
    try {
      procCount.value = 0;
      infoWords.value = 0;
      ptrPtr.value = nullptr;
      final ret = _procInfo(host, 2 /* PROCESSOR_CPU_LOAD_INFO */, procCount, ptrPtr, infoWords);
      if (ret != 0) return null;
      final n = procCount.value;
      final words = infoWords.value;
      info = ptrPtr.value;
      if (n == 0 || n > 512 || words <= 0 || info == nullptr) return null;
      final stride = words ~/ n;
      if (stride != 4 && stride != 5) return null;

      final base = info.cast<Uint32>();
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
        var sane = true;
        var total = 0;
        var ptotal = 0;
        for (var k = 0; k < 4; k++) {
          final d = ticks[i][k] - prev[i * 4 + k];
          if (d < 0 || d > (1 << 31)) {
            sane = false;
            break;
          }
          total += ticks[i][k];
          ptotal += prev[i * 4 + k];
        }
        if (!sane) return null;
        final dt = total - ptotal;
        if (dt <= 0) {
          result.add(0);
          continue;
        }
        final idle = ticks[i][3] - prev[i * 4 + 3];
        result.add(((dt - idle) / dt * 100).clamp(0, 100));
      }
      return result;
    } catch (_) {
      return null;
    } finally {
      if (info != nullptr) {
        try {
          _dealloc(host, info.cast<Void>(), words * 4);
        } catch (_) {}
      }
      _free(procCount.cast<Void>());
      _free(infoWords.cast<Void>());
      _free(ptrPtr.cast<Void>());
    }
  }
}

typedef _HostSelf = Uint64 Function();
typedef _HostProcInfo = Int32 Function(
  Uint64 host,
  Uint32 flavor,
  Pointer<Uint32> count,
  Pointer<Pointer<Uint32>> info,
  Pointer<Uint32> countOut,
);
typedef _VmDealloc = Int32 Function(Uint64 host, Pointer<Void> addr, int size);
typedef _Malloc = Pointer<Void> Function(int size);
typedef _Free = void Function(Pointer<Void> addr);