import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';

import '../../core/metrics/models.dart';
import '../state/app_state.dart';
import '../theme/palette.dart';
import '../util/format.dart';
import '../widgets/cell_bar.dart';

/// 进程页：任务管理器/活动监视器式表格。
/// 鼠标优先：点表头排序、搜索框过滤、行选中、右键菜单（结束进程/树/详情）、
/// 树模式下折叠箭头。
class ProcessesView extends StatefulWidget {
  const ProcessesView({super.key, required this.state});

  final AppState state;

  @override
  State<ProcessesView> createState() => _ProcessesViewState();
}

class _ProcessesViewState extends State<ProcessesView> {
  late final TextEditingController _filterCtrl =
      TextEditingController(text: widget.state.processFilter);

  @override
  void dispose() {
    _filterCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = ResmgrPalette.all[widget.state.paletteIndex.clamp(0, ResmgrPalette.all.length - 1)];
    final snap = widget.state.latest;
    final procs = snap?.procs ?? const <ProcStat>[];

    final filtered = _applyFilter(procs, widget.state.processFilter);
    final rows = widget.state.groupByName
        ? _grouped(filtered)
        : (widget.state.treeMode ? _flattenTree(filtered) : _sorted(filtered));
    // 磁盘 I/O 列仅在平台可采集时出现（Linux /proc/[pid]/io）
    final hasDisk = procs.any((p) => p.diskReadBps != null || p.diskWriteBps != null);

    return Column(
      children: [
        _Toolbar(palette: p, state: widget.state, controller: _filterCtrl, count: rows.length),
        Expanded(
          child: Column(
            children: [
              _HeaderRow(palette: p, state: widget.state, hasDisk: hasDisk),
              const Divider(height: 1),
              Expanded(
                child: ListView.builder(
                  padding: EdgeInsets.zero,
                  itemCount: rows.length,
                  itemBuilder: (context, i) => _ProcessRow(
                    palette: p,
                    state: widget.state,
                    row: rows[i],
                    hasDisk: hasDisk,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  static List<ProcStat> _applyFilter(List<ProcStat> procs, String filter) {
    if (filter.isEmpty) return procs;
    final f = filter.toLowerCase();
    return [
      for (final pr in procs)
        if (pr.name.toLowerCase().contains(f) ||
            (pr.cmdline?.toLowerCase().contains(f) ?? false) ||
            pr.pid.toString().contains(f))
          pr,
    ];
  }

  List<_ProcRow> _sorted(List<ProcStat> procs) {
    final list = [...procs];
    final column = widget.state.sortColumn;
    final asc = widget.state.sortAsc;
    list.sort((a, b) {
      final c = switch (column) {
        0 => a.pid.compareTo(b.pid),
        1 => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
        2 => a.cpuPct.compareTo(b.cpuPct),
        3 => (a.rssBytes ?? 0).compareTo(b.rssBytes ?? 0),
        _ => (a.user ?? '').compareTo(b.user ?? ''),
      };
      return asc ? c : -c;
    });
    return [
      for (final pr in list) _ProcRow(pr: pr, depth: 0, hasChildren: false),
    ];
  }

  /// 按镜像名聚合（任务管理器"应用"式）：聚合行 + 可展开成员。
  List<_ProcRow> _grouped(List<ProcStat> procs) {
    final map = <String, List<ProcStat>>{};
    for (final p in procs) {
      map.putIfAbsent(p.name, () => []).add(p);
    }
    final groups = <({String key, List<ProcStat> members})>[];
    for (final e in map.entries) {
      final members = [...e.value]..sort((a, b) => b.cpuPct.compareTo(a.cpuPct));
      groups.add((key: e.key, members: members));
    }
    double sum(List<ProcStat> ms) => ms.fold(0, (a, m) => a + m.cpuPct);
    groups.sort((a, b) => sum(b.members).compareTo(sum(a.members)));

    final out = <_ProcRow>[];
    for (final g in groups) {
      final ms = g.members;
      var rss = 0;
      var th = 0;
      for (final m in ms) {
        rss += m.rssBytes ?? 0;
        th += m.threads ?? 0;
      }
      final collapsed = widget.state.isGroupCollapsed(g.key);
      out.add(_ProcRow(
        pr: ProcStat(
          pid: ms.first.pid,
          ppid: 0,
          name: g.key,
          cpuPct: sum(ms),
          rssBytes: rss,
          threads: th,
        ),
        depth: 0,
        hasChildren: ms.length > 1,
        groupKey: g.key,
        members: ms,
      ));
      if (!collapsed) {
        for (final m in ms.skip(1)) {
          out.add(_ProcRow(pr: m, depth: 1, hasChildren: false));
        }
      }
    }
    return out;
  }

  List<_ProcRow> _flattenTree(List<ProcStat> procs) {
    final byPid = {for (final pr in procs) pr.pid: pr};
    final children = <int, List<ProcStat>>{};
    final roots = <ProcStat>[];
    for (final pr in procs) {
      if (byPid.containsKey(pr.ppid) && pr.ppid != pr.pid) {
        children.putIfAbsent(pr.ppid, () => []).add(pr);
      } else {
        roots.add(pr);
      }
    }
    for (final l in children.values) {
      l.sort((a, b) => b.cpuPct.compareTo(a.cpuPct));
    }
    roots.sort((a, b) => b.cpuPct.compareTo(a.cpuPct));
    final out = <_ProcRow>[];
    void walk(ProcStat pr, int depth) {
      out.add(_ProcRow(pr: pr, depth: depth, hasChildren: (children[pr.pid]?.isNotEmpty) ?? false));
      if (!widget.state.isCollapsed(pr.pid)) {
        for (final c in children[pr.pid] ?? const <ProcStat>[]) {
          walk(c, depth + 1);
        }
      }
    }

    for (final r in roots) {
      walk(r, 0);
    }
    return out;
  }
}

class _ProcRow {
  const _ProcRow({
    required this.pr,
    required this.depth,
    required this.hasChildren,
    this.groupKey,
    this.members = const [],
  });
  final ProcStat pr;
  final int depth;
  final bool hasChildren;

  /// 非 null 表示这是"按名称分组"的聚合行。
  final String? groupKey;
  final List<ProcStat> members;
}

class _Toolbar extends StatelessWidget {
  const _Toolbar({
    required this.palette,
    required this.state,
    required this.controller,
    required this.count,
  });

  final ResmgrPalette palette;
  final AppState state;
  final TextEditingController controller;
  final int count;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 44,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Row(
          children: [
            SizedBox(
              width: 260,
              child: TextField(
                controller: controller,
                onChanged: state.setProcessFilter,
                style: const TextStyle(fontSize: 12.5),
                decoration: InputDecoration(
                  isDense: true,
                  hintText: '搜索进程名 / PID / 命令行…',
                  hintStyle: TextStyle(color: palette.textDim, fontSize: 12),
                  prefixIcon: Icon(Icons.search_rounded, size: 17, color: palette.textDim),
                  filled: true,
                  fillColor: palette.surface,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(9),
                    borderSide: BorderSide(color: palette.border),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(9),
                    borderSide: BorderSide(color: palette.border),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(9),
                    borderSide: BorderSide(color: palette.accent),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            _ToolButton(
              palette: palette,
              icon: Icons.account_tree_rounded,
              label: state.treeMode ? '树视图：开' : '树视图：关',
              active: state.treeMode,
              onTap: state.toggleTree,
            ),
            const SizedBox(width: 8),
            _ToolButton(
              palette: palette,
              icon: Icons.folder_copy_rounded,
              label: state.groupByName ? '按名分组：开' : '按名分组：关',
              active: state.groupByName,
              onTap: state.toggleGroupByName,
            ),
            const SizedBox(width: 8),
            Text(
              '$count 个进程',
              style: TextStyle(color: palette.textDim, fontSize: 11.5, fontFamily: 'monospace'),
            ),
          ],
        ),
      ),
    );
  }
}

class _ToolButton extends StatelessWidget {
  const _ToolButton({
    required this.palette,
    required this.icon,
    required this.label,
    required this.onTap,
    this.active = false,
  });

  final ResmgrPalette palette;
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool active;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: active ? palette.accent.withValues(alpha: 0.16) : palette.surface,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: active ? palette.accent.withValues(alpha: 0.5) : palette.border),
        ),
        child: Row(
          children: [
            Icon(icon, size: 14, color: active ? palette.accent : palette.textDim),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(fontSize: 11.5, color: active ? palette.text : palette.textDim),
            ),
          ],
        ),
      ),
    );
  }
}

class _HeaderRow extends StatelessWidget {
  const _HeaderRow({required this.palette, required this.state, required this.hasDisk});

  final ResmgrPalette palette;
  final AppState state;
  final bool hasDisk;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 30,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Row(
          children: [
            _hcell(0, 'PID', 64, flex: 0),
            _hcell(1, '名称', 0, flex: 3),
            _hcell(2, 'CPU', 110),
            _hcell(3, '内存', 110),
            _hcell(-1, '工作集', 84),
            _hcell(-1, '线程', 52),
            if (hasDisk) _hcell(-1, '磁盘 I/O', 150),
            _hcell(4, '用户', 130),
            _hcell(-1, '命令行', 0, flex: 4),
          ],
        ),
      ),
    );
  }

  Widget _hcell(int column, String label, double width, {int flex = 0}) {
    final active = state.sortColumn == column;
    final child = Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 11,
            letterSpacing: 0.6,
            fontWeight: FontWeight.w600,
            color: active ? palette.accent : palette.textDim,
          ),
        ),
        if (active)
          Icon(
            state.sortAsc ? Icons.arrow_upward_rounded : Icons.arrow_downward_rounded,
            size: 12,
            color: palette.accent,
          ),
      ],
    );
    final wrapped = column < 0
        ? child
        : GestureDetector(
            onTap: () => state.sortBy(column),
            child: child,
          );
    if (flex > 0) return Expanded(flex: flex, child: wrapped);
    return SizedBox(width: width, child: wrapped);
  }
}

class _ProcessRow extends StatefulWidget {
  const _ProcessRow({
    required this.palette,
    required this.state,
    required this.row,
    required this.hasDisk,
  });

  final ResmgrPalette palette;
  final AppState state;
  final _ProcRow row;
  final bool hasDisk;

  @override
  State<_ProcessRow> createState() => _ProcessRowState();
}

class _ProcessRowState extends State<_ProcessRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final palette = widget.palette;
    final state = widget.state;
    final row = widget.row;
    final hasDisk = widget.hasDisk;
    final pr = row.pr;
    final selected = state.selectedPid == pr.pid;
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
      onTap: () => state.selectPid(pr.pid),
      onSecondaryTap: () => _showMenu(context),
      onDoubleTap: () => _showDetails(context),
      child: Container(
        height: 30,
        decoration: BoxDecoration(
          color: selected
              ? palette.accent.withValues(alpha: 0.14)
              : _hover
                  ? palette.text.withValues(alpha: 0.05)
                  : (pr.pid.isEven ? Colors.transparent : palette.text.withValues(alpha: 0.025)),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            children: [
              SizedBox(
                width: 64,
                child: Text(
                  '${pr.pid}',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontFamily: 'monospace',
                    color: palette.textDim,
                  ),
                ),
              ),
              Expanded(
                flex: 3,
                child: Row(
                  children: [
                    SizedBox(
                      width: row.depth * 14.0 + (row.depth > 0 ? 6 : 0),
                    ),
                    if (row.hasChildren)
                      GestureDetector(
                        onTap: () => row.groupKey != null
                            ? state.toggleGroupCollapsed(row.groupKey!)
                            : state.toggleCollapsed(pr.pid),
                        child: Icon(
                          (row.groupKey != null
                                  ? state.isGroupCollapsed(row.groupKey!)
                                  : state.isCollapsed(pr.pid))
                              ? Icons.chevron_right_rounded
                              : Icons.expand_more_rounded,
                          size: 14,
                          color: palette.textDim,
                        ),
                      )
                    else
                      const SizedBox(width: 14),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(
                        row.groupKey != null
                            ? '${pr.name}  ×${row.members.length}'
                            : pr.name,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: palette.text,
                          fontWeight:
                              selected || row.groupKey != null ? FontWeight.w600 : FontWeight.w400,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              SizedBox(
                width: 110,
                child: CellBar(
                  pct: pr.cpuPct.clamp(0, 100),
                  color: palette.usageColor(pr.cpuPct),
                  height: 20,
                  child: Text(
                    formatPct(pr.cpuPct),
                    style: const TextStyle(fontSize: 10.5, fontFamily: 'monospace'),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(
                width: 110,
                child: CellBar(
                  pct: (pr.memPct ?? 0).clamp(0, 100),
                  color: palette.series[1],
                  height: 20,
                  child: Text(
                    pr.memPct == null ? '?' : formatPct(pr.memPct!),
                    style: const TextStyle(fontSize: 10.5, fontFamily: 'monospace'),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(
                width: 84,
                child: Text(
                  formatBytes(pr.rssBytes),
                  style: TextStyle(fontSize: 11, fontFamily: 'monospace', color: palette.textDim),
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(
                width: 52,
                child: Text(
                  '${pr.threads ?? '?'}',
                  style: TextStyle(fontSize: 11, fontFamily: 'monospace', color: palette.textDim),
                ),
              ),
              const SizedBox(width: 8),
              if (hasDisk)
                SizedBox(
                  width: 150,
                  child: Text(
                    pr.diskReadBps == null
                        ? '-'
                        : '↓${formatBps(pr.diskReadBps!)} ↑${formatBps(pr.diskWriteBps ?? 0)}',
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 10.5, fontFamily: 'monospace', color: palette.textDim),
                  ),
                ),
              if (hasDisk) const SizedBox(width: 8),
              SizedBox(
                width: 130,
                child: Text(
                  pr.user ?? '-',
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11, color: palette.textDim),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 4,
                child: Text(
                  pr.cmdline ?? '',
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11, color: palette.textDim),
                ),
              ),
            ],
          ),
        ),
      ),
      ),
    );
  }

  Future<void> _showMenu(BuildContext context) async {
    final palette = widget.palette;
    final state = widget.state;
    final row = widget.row;
    final pr = row.pr;
    final box = context.findRenderObject() as RenderBox?;
    final overlay = Overlay.maybeOf(context);
    if (box == null || overlay == null) return;
    final overlayBox = overlay.context.findRenderObject() as RenderBox?;
    if (overlayBox == null) return;
    final origin = box.localToGlobal(Offset.zero, ancestor: overlayBox);
    final position = RelativeRect.fromRect(
      origin & box.size,
      Offset.zero & overlayBox.size,
    );
    final choice = await showMenu<String>(
      context: context,
      position: position,
      color: palette.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: palette.border),
      ),
      items: [
        if (row.hasChildren)
          PopupMenuItem(
            value: 'tree',
            child: Text(
              (row.groupKey != null
                      ? state.isGroupCollapsed(row.groupKey!)
                      : state.isCollapsed(pr.pid))
                  ? '展开'
                  : '折叠',
              style: TextStyle(color: palette.text, fontSize: 12.5),
            ),
          ),
        PopupMenuItem(
          value: 'details',
          child: Text('详细信息', style: TextStyle(color: palette.text, fontSize: 12.5)),
        ),
        PopupMenuItem(
          value: 'copy',
          child: Text('复制 PID', style: TextStyle(color: palette.text, fontSize: 12.5)),
        ),
        const PopupMenuDivider(),
        PopupMenuItem(
          value: 'kill',
          child: Text('结束进程', style: TextStyle(color: const Color(0xFFFF5C5C), fontSize: 12.5)),
        ),
      ],
    );
    switch (choice) {
      case 'tree':
        if (row.groupKey != null) {
          state.toggleGroupCollapsed(row.groupKey!);
        } else {
          state.toggleCollapsed(pr.pid);
        }
      case 'details':
        if (!context.mounted) return;
        _showDetails(context);
      case 'copy':
        Clipboard.setData(ClipboardData(text: '${pr.pid}'));
      case 'kill':
        if (!context.mounted) return;
        _confirmKill(context, pr);
    }
  }

  Future<void> _confirmKill(BuildContext context, ProcStat pr) async {
    final palette = widget.palette;
    final state = widget.state;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: palette.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: palette.border),
        ),
        title: Text('结束进程', style: TextStyle(color: palette.text)),
        content: Text(
          '确定要结束 ${pr.name} (PID ${pr.pid}) 吗？\n未保存的数据可能丢失。',
          style: TextStyle(color: palette.textDim, fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text('取消', style: TextStyle(color: palette.textDim)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('结束进程', style: TextStyle(color: Color(0xFFFF5C5C))),
          ),
        ],
      ),
    );
    if (ok == true) {
      await state.service.collector.kill(pr.pid);
      await state.service.pollSlow();
    }
  }

  void _showDetails(BuildContext context) {
    final palette = widget.palette;
    final row = widget.row;
    final pr = row.pr;
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: palette.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: palette.border),
        ),
        title: Text(pr.name, style: TextStyle(color: palette.text)),
        content: SizedBox(
          width: 560,
          child: SingleChildScrollView(
            child: Text(
              'PID: ${pr.pid}\nPPID: ${pr.ppid}\n'
              'CPU: ${formatPct(pr.cpuPct)}\n'
              '内存: ${formatBytes(pr.rssBytes)}'
              '${pr.memPct == null ? '' : ' (${formatPct(pr.memPct!)})'}\n'
              '线程: ${pr.threads ?? '?'}\n'
              '用户: ${pr.user ?? '?'}\n\n'
              '命令行:\n${pr.cmdline ?? '?'}',
              style: TextStyle(
                color: palette.textDim,
                fontSize: 12,
                fontFamily: 'monospace',
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text('关闭', style: TextStyle(color: palette.accent)),
          ),
        ],
      ),
    );
  }
}