import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';

import '../../core/metrics/models.dart';
import '../state/app_state.dart';
import '../theme/palette.dart';
import '../util/format.dart';
import '../widgets/app_dialog.dart';
import '../widgets/box_shell.dart';
import '../widgets/cell_bar.dart';
import '../widgets/context_menu.dart';

/// 进程页：任务管理器/活动监视器式表格。
///
/// 视觉与总览页统一：整表置于方角盒壳 [BoxShell] 内，等宽字体、方角控件。
/// 鼠标优先：点表头排序、搜索框过滤、行选中、右键菜单（结束进程/树/详情）、
/// 树模式下折叠箭头。
class ProcessesView extends StatefulWidget {
  const ProcessesView({super.key, required this.state});

  final AppState state;

  @override
  State<ProcessesView> createState() => _ProcessesViewState();
}

class _ProcessesViewState extends State<ProcessesView> {
  late final TextEditingController _filterCtrl = TextEditingController(
    text: widget.state.processFilter,
  );

  @override
  void dispose() {
    _filterCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.state.palette;
    final snap = widget.state.latest;
    final procs = snap?.procs ?? const <ProcStat>[];

    final filtered = _applyFilter(procs, widget.state.processFilter);
    final rows = widget.state.groupByName
        ? _grouped(filtered)
        : (widget.state.treeMode ? _flattenTree(filtered) : _sorted(filtered));
    // 磁盘 I/O 列仅在平台可采集时出现（Linux /proc/[pid]/io）
    final hasDisk = procs.any(
      (p) => p.diskReadBps != null || p.diskWriteBps != null,
    );

    final content = BoxShell(
      palette: p,
      title: 'processes',
      icon: Icons.list_alt_rounded,
      trailing: Text(
        '${rows.length} 个进程',
        style: TextStyle(
          color: p.textDim,
          fontSize: 11,
          fontFamily: 'monospace',
        ),
      ),
      padding: EdgeInsets.zero,
      fill: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Toolbar(palette: p, state: widget.state, controller: _filterCtrl),
          _HeaderRow(palette: p, state: widget.state, hasDisk: hasDisk),
          const Divider(height: 1),
          Expanded(
            child: rows.isEmpty
                ? Center(
                    child: Text(
                      widget.state.processFilter.isNotEmpty
                          ? '无匹配进程'
                          : widget.state.service.hasPolled('procs')
                          ? '无进程'
                          : '采集中…',
                      style: TextStyle(
                        color: p.textDim,
                        fontFamily: 'monospace',
                      ),
                    ),
                  )
                : ListView.builder(
                    padding: EdgeInsets.zero,
                    itemCount: rows.length,
                    itemBuilder: (context, i) => _ProcessRow(
                      // 行按 pid 归属语义状态（悬停/展开），重排不错挂。
                      key: ValueKey(rows[i].pr.pid),
                      palette: p,
                      state: widget.state,
                      row: rows[i],
                      hasDisk: hasDisk,
                    ),
                  ),
          ),
        ],
      ),
    );

    // 窄窗兜底（与总览页同策略）：小于最小设计尺寸时整体等比缩放，
    // 固定列宽/树缩进在窄窗下不溢出。画布尺寸按"最宽内容"实测取值
    // （工具栏芯片行 + 含磁盘列的表头行），富数据下也不溢出。
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 860 || constraints.maxHeight < 600) {
          return FittedBox(
            fit: BoxFit.contain,
            child: SizedBox(width: 860, height: 600, child: content),
          );
        }
        return content;
      },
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

  /// 当前表头排序比较器（平铺/分组/树三种模式共用，排序箭头与实际
  /// 顺序一致）。
  int _cmpProc(ProcStat a, ProcStat b) {
    final c = switch (widget.state.sortColumn) {
      0 => a.pid.compareTo(b.pid),
      1 => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
      2 => a.cpuPct.compareTo(b.cpuPct),
      3 => (a.rssBytes ?? 0).compareTo(b.rssBytes ?? 0),
      _ => (a.user ?? '').compareTo(b.user ?? ''),
    };
    return widget.state.sortAsc ? c : -c;
  }

  /// 分组聚合行的排序键（与表头列对应：pid 取最小、名称取组名、
  /// 其余列取成员合计/首成员用户）。
  Comparable<Object> _groupKey(String name, List<ProcStat> ms) {
    return switch (widget.state.sortColumn) {
      0 => ms.map((m) => m.pid).reduce((a, b) => a < b ? a : b),
      1 => name.toLowerCase(),
      2 => ms.fold<double>(0, (a, m) => a + m.cpuPct),
      3 => ms.fold<int>(0, (a, m) => a + (m.rssBytes ?? 0)),
      _ => (ms.first.user ?? ''),
    };
  }

  List<_ProcRow> _sorted(List<ProcStat> procs) {
    final list = [...procs]..sort(_cmpProc);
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
      final members = [...e.value]..sort(_cmpProc);
      groups.add((key: e.key, members: members));
    }
    double sum(List<ProcStat> ms) => ms.fold(0, (a, m) => a + m.cpuPct);
    groups.sort((a, b) {
      final ka = _groupKey(a.key, a.members);
      final kb = _groupKey(b.key, b.members);
      final c = ka.compareTo(kb);
      return widget.state.sortAsc ? c : -c;
    });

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
      out.add(
        _ProcRow(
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
        ),
      );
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
      l.sort(_cmpProc);
    }
    roots.sort(_cmpProc);
    final out = <_ProcRow>[];
    // ppid 互指环（PID 回绕理论场景）防护：已访问不再下钻，避免无限递归。
    final visited = <int>{};
    void walk(ProcStat pr, int depth) {
      if (!visited.add(pr.pid)) return;
      out.add(
        _ProcRow(
          pr: pr,
          depth: depth,
          hasChildren: (children[pr.pid]?.isNotEmpty) ?? false,
        ),
      );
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
  });

  final ResmgrPalette palette;
  final AppState state;
  final TextEditingController controller;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 46,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 7, 12, 7),
        child: Row(
          children: [
            SizedBox(
              width: 280,
              child: TextField(
                controller: controller,
                onChanged: state.setProcessFilter,
                style: const TextStyle(fontSize: 12.5, fontFamily: 'monospace'),
                decoration: InputDecoration(
                  isDense: true,
                  hintText: '搜索进程名 / PID / 命令行…',
                  hintStyle: TextStyle(color: palette.textDim, fontSize: 12),
                  prefixIcon: Icon(
                    Icons.search_rounded,
                    size: 17,
                    color: palette.textDim,
                  ),
                  filled: true,
                  fillColor: palette.surface,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.zero,
                    borderSide: BorderSide(color: palette.border),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.zero,
                    borderSide: BorderSide(color: palette.border),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.zero,
                    borderSide: BorderSide(color: palette.accent),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            _ToolButton(
              palette: palette,
              icon: Icons.account_tree_rounded,
              label: '树视图',
              active: state.treeMode,
              onTap: state.toggleTree,
            ),
            const SizedBox(width: 8),
            _ToolButton(
              palette: palette,
              icon: Icons.folder_copy_rounded,
              label: '按名分组',
              active: state.groupByName,
              onTap: state.toggleGroupByName,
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
          color: active
              ? palette.accent.withValues(alpha: 0.16)
              : palette.surface,
          // 方角：与总览盒壳/芯片一致
          borderRadius: BorderRadius.zero,
          border: Border.all(
            color: active
                ? palette.accent.withValues(alpha: 0.5)
                : palette.border,
          ),
        ),
        child: Row(
          children: [
            Icon(
              icon,
              size: 14,
              color: active ? palette.accent : palette.textDim,
            ),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: 11.5,
                fontFamily: 'monospace',
                color: active ? palette.text : palette.textDim,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _HeaderRow extends StatelessWidget {
  const _HeaderRow({
    required this.palette,
    required this.state,
    required this.hasDisk,
  });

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
            letterSpacing: 1.2,
            fontWeight: FontWeight.w600,
            fontFamily: 'monospace',
            color: active ? palette.accent : palette.textDim,
          ),
        ),
        if (active)
          Icon(
            state.sortAsc
                ? Icons.arrow_upward_rounded
                : Icons.arrow_downward_rounded,
            size: 12,
            color: palette.accent,
          ),
      ],
    );
    final wrapped = column < 0
        ? child
        : GestureDetector(onTap: () => state.sortBy(column), child: child);
    if (flex > 0) return Expanded(flex: flex, child: wrapped);
    return SizedBox(width: width, child: wrapped);
  }
}

class _ProcessRow extends StatefulWidget {
  const _ProcessRow({
    super.key,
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
        onSecondaryTapDown: (d) => _showMenu(context, d.globalPosition),
        onDoubleTap: () => _showDetails(context),
        child: Container(
          height: 30,
          decoration: BoxDecoration(
            color: selected
                ? palette.accent.withValues(alpha: 0.14)
                : _hover
                ? palette.text.withValues(alpha: 0.05)
                : (pr.pid.isEven
                      ? Colors.transparent
                      : palette.text.withValues(alpha: 0.025)),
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
                            fontWeight: selected || row.groupKey != null
                                ? FontWeight.w600
                                : FontWeight.w400,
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
                      style: const TextStyle(
                        fontSize: 10.5,
                        fontFamily: 'monospace',
                      ),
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
                      style: const TextStyle(
                        fontSize: 10.5,
                        fontFamily: 'monospace',
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  width: 84,
                  child: Text(
                    formatBytes(pr.rssBytes),
                    style: TextStyle(
                      fontSize: 11,
                      fontFamily: 'monospace',
                      color: palette.textDim,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  width: 52,
                  child: Text(
                    '${pr.threads ?? '?'}',
                    style: TextStyle(
                      fontSize: 11,
                      fontFamily: 'monospace',
                      color: palette.textDim,
                    ),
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
                      style: TextStyle(
                        fontSize: 10.5,
                        fontFamily: 'monospace',
                        color: palette.textDim,
                      ),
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

  Future<void> _showMenu(BuildContext context, Offset globalPos) async {
    final state = widget.state;
    final row = widget.row;
    final pr = row.pr;
    final collapsed = row.groupKey != null
        ? state.isGroupCollapsed(row.groupKey!)
        : state.isCollapsed(pr.pid);
    await showResmgrContextMenu(context, globalPos, widget.state.palette, [
      if (row.hasChildren)
        MenuAction(
          label: collapsed ? '展开' : '折叠',
          icon: collapsed
              ? Icons.unfold_more_rounded
              : Icons.unfold_less_rounded,
          onTap: () {
            if (row.groupKey != null) {
              state.toggleGroupCollapsed(row.groupKey!);
            } else {
              state.toggleCollapsed(pr.pid);
            }
          },
        ),
      MenuAction(
        label: '详细信息',
        icon: Icons.info_rounded,
        onTap: () {
          if (!context.mounted) return;
          _showDetails(context);
        },
      ),
      MenuAction(
        label: '复制 PID',
        icon: Icons.content_copy_rounded,
        onTap: () => Clipboard.setData(ClipboardData(text: '${pr.pid}')),
      ),
      const MenuDivider(),
      MenuAction(
        label: '结束进程',
        icon: Icons.close_rounded,
        danger: true,
        onTap: () {
          if (!context.mounted) return;
          _confirmKill(context, pr);
        },
      ),
    ]);
  }

  Future<void> _confirmKill(BuildContext context, ProcStat pr) async {
    final state = widget.state;
    final ok = await showResmgrDialog<bool>(
      context,
      palette: widget.state.palette,
      title: '结束进程',
      icon: Icons.warning_amber_rounded,
      width: 420,
      content: Text(
        '确定要结束 ${pr.name} (PID ${pr.pid}) 吗？\n未保存的数据可能丢失。',
        style: TextStyle(
          color: widget.state.palette.textDim,
          fontSize: 12.5,
          height: 1.5,
        ),
      ),
      actions: [
        DialogButton(
          palette: widget.state.palette,
          label: '取消',
          onTap: () => Navigator.pop(context, false),
        ),
        DialogButton(
          palette: widget.state.palette,
          label: '结束进程',
          danger: true,
          onTap: () => Navigator.pop(context, true),
        ),
      ],
    );
    if (ok == true) {
      final done = await state.service.collector.kill(pr.pid);
      // 失败（权限不足/进程已消失）必须反馈，不能静默。
      if (!done && context.mounted) {
        await showResmgrDialog<void>(
          context,
          palette: widget.state.palette,
          title: '结束进程失败',
          icon: Icons.error_rounded,
          width: 420,
          content: Text(
            '无法结束 ${pr.name}（PID ${pr.pid}）：权限不足或进程已不存在。',
            style: TextStyle(
              color: widget.state.palette.textDim,
              fontSize: 12.5,
              height: 1.5,
            ),
          ),
          actions: [
            DialogButton(
              palette: widget.state.palette,
              label: '关闭',
              onTap: () => Navigator.pop(context),
            ),
          ],
        );
      }
      await state.service.pollSlow();
    }
  }

  void _showDetails(BuildContext context) {
    final pr = widget.row.pr;
    showResmgrDialog<void>(
      context,
      palette: widget.state.palette,
      title: pr.name,
      icon: Icons.memory_rounded,
      width: 560,
      content: SingleChildScrollView(
        child: Text(
          'PID: ${pr.pid}\nPPID: ${pr.ppid}\n'
          'CPU: ${formatPct(pr.cpuPct)}\n'
          '内存: ${formatBytes(pr.rssBytes)}'
          '${pr.memPct == null ? '' : ' (${formatPct(pr.memPct!)})'}\n'
          '线程: ${pr.threads ?? '?'}\n'
          '用户: ${pr.user ?? '?'}\n\n'
          '命令行:\n${pr.cmdline ?? '?'}',
          style: TextStyle(
            color: widget.state.palette.textDim,
            fontSize: 12,
            fontFamily: 'monospace',
            height: 1.5,
          ),
        ),
      ),
      actions: [
        DialogButton(
          palette: widget.state.palette,
          label: '关闭',
          accent: widget.state.palette.accent,
          onTap: () => Navigator.pop(context),
        ),
      ],
    );
  }
}
