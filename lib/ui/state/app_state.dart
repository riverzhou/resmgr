import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart' show ThemeMode;

import '../../core/host_theme.dart';
import '../../core/metrics/metrics_service.dart';
import '../../core/metrics/models.dart';
import '../../core/settings.dart';
import '../theme/palette.dart';

/// 历史环形缓冲：key -> 最近 [cap] 个采样。
class HistoryStore {
  static const cap = 900;
  final Map<String, List<double>> _h = {};

  void push(String key, double v) {
    final l = _h.putIfAbsent(key, () => []);
    l.add(v);
    if (l.length > cap) l.removeAt(0);
  }

  /// 返回只读视图：缓冲为原地变更的活列表，调用方不得改动。
  List<double> get(String key) {
    final l = _h[key];
    return l == null ? const [] : UnmodifiableListView(l);
  }

  void clear() => _h.clear();
}

/// 全局 UI 状态：设置、暂停、页签、选中进程、历史缓冲。
class AppState extends ChangeNotifier {
  AppState(this.service) {
    _sub = service.stream.listen(_onSnapshot);
    service.paused = paused;
    _startHistTimer();
  }

  final MetricsService service;
  final HistoryStore history = HistoryStore();
  StreamSubscription<Snapshot>? _sub;

  Snapshot? latest;

  // 设置
  bool paused = false;

  /// 主题模式：深色 / 浅色 / 跟随桌面。默认深色（btop 气质）。
  ThemeMode themeMode = ThemeMode.dark;
  double tickMs = 1000;
  double procTickMs = 3000;

  /// 当前生效的配色（主题模式 + 桌面明暗解析结果）。
  ResmgrPalette get palette {
    switch (themeMode) {
      case ThemeMode.dark:
        return ResmgrPalette.darkTheme;
      case ThemeMode.light:
        return ResmgrPalette.lightTheme;
      case ThemeMode.system:
        return _hostDark ? ResmgrPalette.darkTheme : ResmgrPalette.lightTheme;
    }
  }

  // 桌面主题探测（仅 themeMode == system 时轮询）
  final HostThemeDetector _hostDetector = const HostThemeDetector();
  Timer? _hostTimer;
  bool _hostDark = true;

  void setThemeMode(ThemeMode mode) {
    themeMode = mode;
    _persist();
    _syncHostWatch();
    notifyListeners();
  }

  void _syncHostWatch() {
    if (themeMode == ThemeMode.system) {
      _hostTimer ??= Timer.periodic(
        const Duration(seconds: 3),
        (_) => _refreshHostTheme(),
      );
      if (_hostTheme == null) unawaited(_refreshHostTheme());
    } else {
      _hostTimer?.cancel();
      _hostTimer = null;
    }
  }

  HostTheme? _hostTheme;

  bool _disposed = false;

  Future<void> _refreshHostTheme() async {
    final t = await _hostDetector.detect();
    // await 期间可能已 dispose：notifyListeners 会触发断言。
    if (t == null || _disposed) return;
    if (_hostTheme == t) return;
    _hostTheme = t;
    _hostDark = t == HostTheme.dark;
    if (themeMode == ThemeMode.system) notifyListeners();
  }

  // 导航
  int viewIndex = 0;

  // 进程页
  String processFilter = '';
  int sortColumn = 0; // 0=pid 1=name 2=cpu 3=mem 4=user
  bool sortAsc = false;
  int? selectedPid;
  bool treeMode = true;

  /// 按镜像名聚合（任务管理器"应用"式分组）。
  bool groupByName = false;
  final Set<String> _groupCollapsed = {};

  /// 总览页隐藏的盒（btop presets 式的布局自定义）。
  final Set<String> hiddenBoxes = {};

  static const allBoxes = ['cpu', 'gpu', 'mem', 'disk', 'net', 'proc'];

  bool isBoxHidden(String key) => hiddenBoxes.contains(key);

  void toggleBox(String key) {
    if (!hiddenBoxes.remove(key)) hiddenBoxes.add(key);
    _persist();
    notifyListeners();
  }

  final Set<int> _collapsed = {};

  /// 历史图推样定时器：固定 1s（跟随 tick 设置），与快照 emit 节奏
  /// 解耦——emit 抖动不再影响柱子移动节奏；所有卡片同一帧重画。
  Timer? _histTimer;

  void _onSnapshot(Snapshot s) {
    latest = s;
    notifyListeners();
  }

  void _startHistTimer() {
    _histTimer?.cancel();
    _histTimer = Timer.periodic(Duration(milliseconds: tickMs.round()), (_) {
      if (paused) return;
      final s = latest;
      if (s == null) return;
      _pushHistory(s);
      notifyListeners();
    });
  }

  void _pushHistory(Snapshot s) {
    // 只推 UI 实际消费的键（cpu.total / mem.* / disk.* / net.* /
    // gpu.*.usage）；写而不读的键（每核/swap/显存/引擎）不再推样。
    final cpu = s.cpu;
    if (cpu != null) {
      history.push('cpu.total', cpu.usage);
    }
    final mem = s.mem;
    if (mem != null) {
      // 堆叠历史图（btop mem 盒式）：已用/缓冲/缓存/可用 分段
      history.push('mem.used', mem.usedMiB.toDouble());
      history.push('mem.buffers', (mem.buffersMiB ?? 0).toDouble());
      history.push('mem.cached', (mem.cachedMiB ?? 0).toDouble());
      history.push('mem.avail', mem.availableMiB.toDouble());
    }
    for (final d in s.disks) {
      // 无方向速率源的平台（macOS）为 null：推 0 保持零底线走时。
      history.push('disk.${d.id}.r', d.readBps ?? 0);
      history.push('disk.${d.id}.w', d.writeBps ?? 0);
    }
    for (final n in s.nets) {
      history.push('net.${n.iface}.d', n.downBps);
      history.push('net.${n.iface}.u', n.upBps);
    }
    for (final g in s.gpus) {
      final k = g.name.replaceAll(RegExp(r'\W+'), '');
      final usage = g.usage;
      if (usage != null) history.push('gpu.$k.usage', usage);
    }
  }

  void togglePaused() {
    paused = !paused;
    service.paused = paused;
    notifyListeners();
  }

  void setTickMs(double v) {
    tickMs = v;
    service.tick = Duration(milliseconds: v.round());
    _persist();
    _startHistTimer();
    notifyListeners();
  }

  void setProcTickMs(double v) {
    procTickMs = v;
    service.procTick = Duration(milliseconds: v.round());
    _persist();
    notifyListeners();
  }

  /// 应用启动时读取的持久化设置。
  void applyLoaded(Map<String, dynamic> m) {
    final modeStr = m['themeMode'];
    if (modeStr is String) {
      themeMode = switch (modeStr) {
        'system' => ThemeMode.system,
        'light' => ThemeMode.light,
        _ => ThemeMode.dark,
      };
    } else {
      // 旧版设置迁移：paletteIndex 5 = Paper（浅色），其余深色方案 → 深色。
      final pi = m['paletteIndex'];
      if (pi is int && pi == 5) themeMode = ThemeMode.light;
    }
    final t = m['tickMs'];
    if (t is num && t > 0) {
      tickMs = t.toDouble();
      service.tick = Duration(milliseconds: t.toInt());
      // 历史推样定时器按 tick 重启：否则重启后仍以默认 1s 推样，
      // 与采样节奏脱节（重复柱/漏采）。
      _startHistTimer();
    }
    final pt = m['procTickMs'];
    if (pt is num && pt > 0) {
      procTickMs = pt.toDouble();
      service.procTick = Duration(milliseconds: pt.toInt());
    }
    final tm = m['treeMode'];
    if (tm is bool) treeMode = tm;
    final gb = m['groupByName'];
    if (gb is bool) groupByName = gb;
    final hb = m['hiddenBoxes'];
    if (hb is List) {
      hiddenBoxes
        ..clear()
        ..addAll(hb.whereType<String>().where(allBoxes.contains));
    }
    _syncHostWatch();
    notifyListeners();
  }

  void _persist() {
    SettingsStore.save({
      'themeMode': themeMode.name,
      'tickMs': tickMs,
      'procTickMs': procTickMs,
      'treeMode': treeMode,
      'groupByName': groupByName,
      'hiddenBoxes': hiddenBoxes.toList(),
    });
  }

  void setView(int i) {
    viewIndex = i;
    notifyListeners();
  }

  void setProcessFilter(String v) {
    processFilter = v;
    notifyListeners();
  }

  void sortBy(int column) {
    if (sortColumn == column) {
      sortAsc = !sortAsc;
    } else {
      sortColumn = column;
      sortAsc = false; // 默认降序（热点在前）
    }
    notifyListeners();
  }

  void selectPid(int? pid) {
    selectedPid = pid;
    notifyListeners();
  }

  void toggleTree() {
    treeMode = !treeMode;
    _persist();
    notifyListeners();
  }

  void toggleGroupByName() {
    groupByName = !groupByName;
    _persist();
    notifyListeners();
  }

  void toggleGroupCollapsed(String key) {
    if (!_groupCollapsed.remove(key)) _groupCollapsed.add(key);
    notifyListeners();
  }

  bool isGroupCollapsed(String key) => _groupCollapsed.contains(key);

  void toggleCollapsed(int pid) {
    if (!_collapsed.remove(pid)) _collapsed.add(pid);
    notifyListeners();
  }

  bool isCollapsed(int pid) => _collapsed.contains(pid);

  @override
  void dispose() {
    _disposed = true;
    _histTimer?.cancel();
    _hostTimer?.cancel();
    _sub?.cancel();
    super.dispose();
  }
}
