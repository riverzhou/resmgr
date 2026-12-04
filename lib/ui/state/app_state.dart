import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../core/metrics/metrics_service.dart';
import '../../core/metrics/models.dart';
import '../../core/settings.dart';

/// 历史环形缓冲：key -> 最近 [cap] 个采样。
class HistoryStore {
  static const cap = 900;
  final Map<String, List<double>> _h = {};

  void push(String key, double v) {
    final l = _h.putIfAbsent(key, () => []);
    l.add(v);
    if (l.length > cap) l.removeAt(0);
  }

  List<double> get(String key) => _h[key] ?? const [];

  void clear() => _h.clear();
}

/// 全局 UI 状态：设置、暂停、页签、选中进程、历史缓冲。
class AppState extends ChangeNotifier {
  AppState(this.service) {
    _sub = service.stream.listen(_onSnapshot);
    service.paused = paused;
  }

  final MetricsService service;
  final HistoryStore history = HistoryStore();
  StreamSubscription<Snapshot>? _sub;

  Snapshot? latest;

  // 设置
  bool paused = false;
  int paletteIndex = 0;
  double tickMs = 1000;
  double procTickMs = 3000;

  /// 图形风格：0 面积 / 1 线 / 2 柱（btop symbols 配置对应）。
  int graphStyle = 0;

  void setGraphStyle(int v) {
    graphStyle = v;
    _persist();
    notifyListeners();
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

  void _onSnapshot(Snapshot s) {
    latest = s;
    _pushHistory(s);
    notifyListeners();
  }

  void _pushHistory(Snapshot s) {
    final cpu = s.cpu;
    if (cpu != null) {
      history.push('cpu.total', cpu.usage);
      for (var i = 0; i < cpu.cores.length; i++) {
        history.push('cpu.core.$i', cpu.cores[i].usage);
      }
    }
    final mem = s.mem;
    if (mem != null) {
      history.push('mem.used.pct', mem.usedPct);
      // 堆叠历史图（btop mem 盒式）：已用/缓冲/缓存/可用 分段
      history.push('mem.used', mem.usedMiB.toDouble());
      history.push('mem.buffers', (mem.buffersMiB ?? 0).toDouble());
      history.push('mem.cached', (mem.cachedMiB ?? 0).toDouble());
      history.push('mem.avail', mem.availableMiB.toDouble());
      if (mem.swapTotalMiB != null && mem.swapTotalMiB! > 0) {
        history.push('mem.swap.pct', mem.swapPct);
      }
    }
    for (final d in s.disks) {
      history.push('disk.${d.id}.r', d.readBps);
      history.push('disk.${d.id}.w', d.writeBps);
    }
    for (final n in s.nets) {
      history.push('net.${n.iface}.d', n.downBps);
      history.push('net.${n.iface}.u', n.upBps);
    }
    for (final g in s.gpus) {
      final k = g.name.replaceAll(RegExp(r'\W+'), '');
      final usage = g.usage;
      if (usage != null) history.push('gpu.$k.usage', usage);
      if (g.memUsedMiB != null) history.push('gpu.$k.mem', g.memPct);
      for (final e in g.engines.entries) {
        history.push('gpu.$k.e.${e.key}', e.value);
      }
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
    notifyListeners();
  }

  void setProcTickMs(double v) {
    procTickMs = v;
    service.procTick = Duration(milliseconds: v.round());
    _persist();
    notifyListeners();
  }

  void setPaletteIndex(int i) {
    paletteIndex = i;
    _persist();
    notifyListeners();
  }

  /// 应用启动时读取的持久化设置。
  void applyLoaded(Map<String, dynamic> m) {
    final pi = m['paletteIndex'];
    if (pi is int && pi >= 0 && pi < 6) paletteIndex = pi;
    final t = m['tickMs'];
    if (t is num && t > 0) {
      tickMs = t.toDouble();
      service.tick = Duration(milliseconds: t.toInt());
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
    final gs = m['graphStyle'];
    if (gs is int && gs >= 0 && gs <= 2) graphStyle = gs;
    final hb = m['hiddenBoxes'];
    if (hb is List) {
      hiddenBoxes
        ..clear()
        ..addAll(hb.whereType<String>().where(allBoxes.contains));
    }
    notifyListeners();
  }

  void _persist() {
    SettingsStore.save({
      'paletteIndex': paletteIndex,
      'tickMs': tickMs,
      'procTickMs': procTickMs,
      'treeMode': treeMode,
      'groupByName': groupByName,
      'hiddenBoxes': hiddenBoxes.toList(),
      'graphStyle': graphStyle,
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
    _sub?.cancel();
    super.dispose();
  }
}

