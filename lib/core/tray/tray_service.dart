import 'dart:async';

import 'tray_backend.dart';
import 'tray_create.dart';
import 'tray_icon.dart';

/// 系统托盘服务：三个独立托盘项（CPU / GPU / 内存），
/// 每项一个水位柱图标 + 悬停提示，固定 1s 刷新（与总览柱子同节奏）。
///
/// 三端实现均为纯 FFI（Windows Shell_NotifyIconW / macOS NSStatusItem /
/// Linux D-Bus SNI），见 [tray_create.dart] 条件导入；不支持的平台静默跳过。
class TrayService {
  TrayService(this._read);

  /// 读取三项占用率（0-100）：顺序 CPU / GPU / 内存。
  final List<double> Function() _read;

  final TrayIconRenderer _renderer = const TrayIconRenderer();
  final List<TrayBackend> _backends = <TrayBackend>[];
  Timer? _timer;
  bool _disposed = false;

  static const List<String> _labels = <String>['CPU', 'GPU', 'MEM'];

  /// 启动三个托盘项；返回成功注册的数量。
  Future<int> start() async {
    var n = 0;
    for (var id = 0; id < 3; id++) {
      TrayBackend? b;
      try {
        b = createTrayBackend(id);
      } catch (_) {
        b = null;
      }
      if (b == null) continue;
      try {
        if (!await b.start()) continue;
      } catch (_) {
        continue;
      }
      b.setOnClick(_toggleWindow);
      _backends.add(b);
      n++;
    }
    if (_backends.isNotEmpty && !_disposed) {
      _push();
      _timer = Timer.periodic(const Duration(seconds: 1), (_) => _push());
    }
    return n;
  }

  void _push() {
    if (_disposed) return;
    final values = _read();
    for (var i = 0; i < _backends.length; i++) {
      final b = _backends[i];
      final v = values[i].isFinite
          ? values[i].clamp(0.0, 100.0).toDouble()
          : 0.0;
      b.updateIcon(
        _renderer.render(value: v, colorIndex: i),
        TrayIconRenderer.defaultSize,
        TrayIconRenderer.defaultSize,
      );
      b.setTooltip('${_labels[i]} ${v.toStringAsFixed(0)}%');
    }
  }

  /// 左键：切换主窗口显示/最小化（平台后端各自实现）。
  void _toggleWindow() {
    // Windows 后端内部处理（FindWindowW + ShowWindow）；
    // macOS/Linux 盲实现暂为 no-op。
  }

  Future<void> dispose() async {
    _disposed = true;
    _timer?.cancel();
    _timer = null;
    for (final b in _backends) {
      try {
        await b.dispose();
      } catch (_) {
        // 忽略注销失败。
      }
    }
    _backends.clear();
  }
}
