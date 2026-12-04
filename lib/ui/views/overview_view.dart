import 'package:material_ui/material_ui.dart';

import '../../core/metrics/models.dart';
import '../state/app_state.dart';
import '../theme/palette.dart';
import '../util/format.dart';
import '../widgets/box_shell.dart';
import '../widgets/graph.dart';

/// 总览页：btop 式三栏布局复刻。
///
/// 布局（设计画布 1920x1080 内）：
/// - 第一行：CPU 盒（像素图 + total/gpu-totals 切换）+ CPU 信息面板（每核网格/GPU/Load）
/// - 第二行：左栏（mem 堆叠像素图 / disks 容量条 / net 像素图）+ io 像素图列 + proc 全量表
/// 所有图形为离散色块像素风（btop braille 观感），等宽字体、方角盒、纯黑底。
class OverviewView extends StatelessWidget {
  const OverviewView({super.key, required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    final p = ResmgrPalette.all[state.paletteIndex.clamp(0, ResmgrPalette.all.length - 1)];
    final snap = state.latest;
    if (snap == null) {
      return const Center(child: CircularProgressIndicator());
    }

    // 盒可见性（设置页开关）
    final showCpu = !state.isBoxHidden('cpu');
    final showGpu = !state.isBoxHidden('gpu');
    final showMem = !state.isBoxHidden('mem');
    final showDisk = !state.isBoxHidden('disk');
    final showNet = !state.isBoxHidden('net');
    final showProc = !state.isBoxHidden('proc');

    final colA = <Widget>[
      if (showMem)
        SizedBox(height: 316, child: _MemBox(palette: p, state: state, snap: snap)),
      if (showDisk)
        SizedBox(height: 202, child: _DisksBox(palette: p, state: state, snap: snap)),
      if (showNet)
        SizedBox(height: 198, child: _NetBox(palette: p, state: state, snap: snap)),
    ];

    final content = Column(
      children: [
        // 第一行：CPU + 信息面板
        SizedBox(
          height: 270,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (showCpu) ...[
                Expanded(flex: 62, child: _BtopCpuBox(palette: p, state: state, snap: snap)),
                const SizedBox(width: 8),
              ],
              Expanded(flex: showCpu ? 38 : 100, child: _CpuInfoPanel(palette: p, snap: snap, showGpu: showGpu)),
            ],
          ),
        ),
        const SizedBox(height: 8),
        // 第二行：左栏 / io / proc（设计画布固定高度，整体等比缩放不重排）
        SizedBox(
          height: 732,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                width: 880,
                child: Column(
                  children: [
                    for (var i = 0; i < colA.length; i++) ...[
                      if (i > 0) const SizedBox(height: 8),
                      colA[i],
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(
                width: 220,
                child: _IoBox(palette: p, state: state, snap: snap),
              ),
              const SizedBox(width: 8),
              if (showProc) Expanded(child: _ProcBox(palette: p, state: state, snap: snap)),
            ],
          ),
        ),
      ],
    );

    // 自适配：父约束不足设计画布（1920x1010）时整体等比缩放，不重排
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 1920 || constraints.maxHeight < 1010) {
          return FittedBox(
            fit: BoxFit.contain,
            child: SizedBox(width: 1920, height: 1010, child: content),
          );
        }
        return content;
      },
    );
  }
}

class _DimChip extends StatelessWidget {
  const _DimChip({required this.palette, required this.text});

  final ResmgrPalette palette;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: TextStyle(color: palette.textDim, fontSize: 11, fontFamily: 'monospace'),
    );
  }
}

/// CPU 盒：像素历史图 + btop 式 total/gpu-totals 切换。
class _BtopCpuBox extends StatefulWidget {
  const _BtopCpuBox({required this.palette, required this.state, required this.snap});

  final ResmgrPalette palette;
  final AppState state;
  final Snapshot snap;

  @override
  State<_BtopCpuBox> createState() => _BtopCpuBoxState();
}

class _BtopCpuBoxState extends State<_BtopCpuBox> {
  bool _showGpu = false;

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final snap = widget.snap;
    final cpu = snap.cpu;
    final gpuKey =
        snap.gpus.isEmpty ? null : snap.gpus.first.name.replaceAll(RegExp(r'\W+'), '');
    final useGpu = _showGpu && gpuKey != null;
    final double? pct = useGpu ? snap.gpus.first.usage : cpu?.usage;
    return BoxShell(
      palette: p,
      title: 'CPU',
      icon: Icons.memory_rounded,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _MiniToggle(
            palette: p,
            label: 'total',
            active: !_showGpu,
            onTap: () => setState(() => _showGpu = false),
          ),
          const SizedBox(width: 4),
          _MiniToggle(
            palette: p,
            label: 'gpu-totals',
            active: _showGpu,
            onTap: () => setState(() => _showGpu = true),
          ),
          const SizedBox(width: 10),
          ValueChip(palette: p, text: pct == null ? '…' : formatPct(pct)),
          if (cpu?.tempC != null) ...[
            const SizedBox(width: 8),
            _DimChip(palette: p, text: formatTemp(cpu!.tempC)),
          ],
        ],
      ),
      onTap: () => widget.state.setView(1),
      child: cpu == null
          ? const Center(child: Text('采集中…', style: TextStyle(fontFamily: 'monospace')))
          : SizedBox(
              height: 200,
              child: PixelGraph(
                data: useGpu
                    ? widget.state.history.get('gpu.$gpuKey.usage')
                    : widget.state.history.get('cpu.total'),
                color: useGpu ? p.series[3] : p.series[0],
                max: 100,
              ),
            ),
    );
  }
}

class _MiniToggle extends StatelessWidget {
  const _MiniToggle({
    required this.palette,
    required this.label,
    required this.active,
    required this.onTap,
  });

  final ResmgrPalette palette;
  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: active ? palette.accent.withValues(alpha: 0.18) : Colors.transparent,
          border: Border.all(
            color: active ? palette.accent.withValues(alpha: 0.5) : palette.border,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 10.5,
            fontFamily: 'monospace',
            color: active ? palette.accent : palette.textDim,
          ),
        ),
      ),
    );
  }
}

/// CPU 信息面板（btop "M2 Pro" 式）：每核网格 + GPU + Load avg。
class _CpuInfoPanel extends StatelessWidget {
  const _CpuInfoPanel({required this.palette, required this.snap, this.showGpu = true});

  final ResmgrPalette palette;
  final Snapshot snap;
  final bool showGpu;

  @override
  Widget build(BuildContext context) {
    final p = palette;
    final cpu = snap.cpu;
    final info = snap.info;
    final gpu = snap.gpus.isEmpty ? null : snap.gpus.first;
    return BoxShell(
      palette: p,
      title: info.cpuName.length > 40 ? info.cpuName.substring(0, 40) : info.cpuName,
      icon: Icons.developer_board_rounded,
      child: cpu == null
          ? const Center(child: Text('采集中…', style: TextStyle(fontFamily: 'monospace')))
          : SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _InfoRow(
                    palette: p,
                    label: 'CPU',
                    fraction: cpu.usage / 100,
                    color: p.accent,
                    right: '${formatPct(cpu.usage, 0)}  ${formatTemp(cpu.tempC)}',
                  ),
                  const SizedBox(height: 6),
                  // 每核网格：两列
                  Wrap(
                    spacing: 12,
                    runSpacing: 2,
                    children: [
                      for (var i = 0; i < cpu.cores.length; i++)
                        SizedBox(
                          width: 330,
                          child: _InfoRow(
                            palette: p,
                            label: 'C$i',
                            fraction: cpu.cores[i].usage / 100,
                            color: p.usageColor(cpu.cores[i].usage),
                            right: formatPct(cpu.cores[i].usage, 0),
                            compact: true,
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  if (gpu != null && showGpu)
                    _InfoRow(
                      palette: p,
                      label: 'GPU',
                      fraction: (gpu.usage ?? 0) / 100,
                      color: p.series[3],
                      right: '${formatPct(gpu.usage ?? 0, 0)}  '
                          '${gpu.memUsedMiB ?? 0}G/${gpu.memTotalMiB ?? 0}G  '
                          '${formatTemp(gpu.tempC)}'
                          '${gpu.powerW == null ? '' : '  ${gpu.powerW!.toStringAsFixed(1)}W'}',
                    ),
                  if (cpu.loadAvg.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    _DimChip(
                      palette: p,
                      text: 'Load avg: ${cpu.loadAvg.map((e) => e.toStringAsFixed(2)).join('  ')}'
                          '   freq ${formatFreq(cpu.freqMhz)}',
                    ),
                  ],
                ],
              ),
            ),
    );
  }

}

class _InfoRow extends StatelessWidget {
  const _InfoRow({
    required this.palette,
    required this.label,
    required this.fraction,
    required this.color,
    required this.right,
    this.compact = false,
  });

  final ResmgrPalette palette;
  final String label;
  final double fraction;
  final Color color;
  final String right;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: compact ? 17 : 20,
      child: Row(
        children: [
          SizedBox(
            width: compact ? 30 : 40,
            child: Text(
              label,
              style: TextStyle(
                color: palette.textDim,
                fontSize: compact ? 10.5 : 11.5,
                fontFamily: 'monospace',
              ),
            ),
          ),
          Expanded(
            child: BlockBar(
              fraction: fraction,
              color: color,
              blocks: compact ? 16 : 28,
              height: compact ? 7 : 9,
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: compact ? 46 : 150,
            child: Text(
              right,
              textAlign: TextAlign.right,
              style: TextStyle(
                color: palette.text,
                fontSize: compact ? 10.5 : 11.5,
                fontFamily: 'monospace',
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// mem 盒：像素堆叠历史 + 标签行。
class _MemBox extends StatelessWidget {
  const _MemBox({required this.palette, required this.state, required this.snap});

  final ResmgrPalette palette;
  final AppState state;
  final Snapshot snap;

  @override
  Widget build(BuildContext context) {
    final p = palette;
    final mem = snap.mem;
    return BoxShell(
      palette: p,
      title: 'mem',
      icon: Icons.storage_rounded,
      trailing: mem == null
          ? null
          : _DimChip(
              palette: p,
              text: 'Used: ${formatBytes(mem.usedMiB * 1024 * 1024)} / '
                  '${formatBytes(mem.totalMiB * 1024 * 1024)}  ${formatPct(mem.usedPct, 0)}',
            ),
      onTap: () => state.setView(1),
      child: mem == null
          ? const Center(child: Text('采集中…', style: TextStyle(fontFamily: 'monospace')))
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  height: 150,
                  child: PixelStacked(
                    layers: [
                      (values: state.history.get('mem.used'), color: const Color(0xFFE5534B)),
                      (values: state.history.get('mem.buffers'), color: p.series[5]),
                      (values: state.history.get('mem.cached'), color: p.series[1]),
                      (
                        values: state.history.get('mem.avail'),
                        color: p.series[0].withValues(alpha: 0.45),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 6),
                _MemLabel(palette: p, label: 'Available', value: mem.availableMiB, total: mem.totalMiB),
                _MemLabel(palette: p, label: 'Cached', value: mem.cachedMiB ?? 0, total: mem.totalMiB),
                _MemLabel(palette: p, label: 'Buffers', value: mem.buffersMiB ?? 0, total: mem.totalMiB),
                if (mem.swapTotalMiB != null && mem.swapTotalMiB! > 0)
                  _MemLabel(
                    palette: p,
                    label: 'Swap',
                    value: mem.swapUsedMiB ?? 0,
                    total: mem.swapTotalMiB!,
                  ),
              ],
            ),
    );
  }
}

class _MemLabel extends StatelessWidget {
  const _MemLabel({
    required this.palette,
    required this.label,
    required this.value,
    required this.total,
  });

  final ResmgrPalette palette;
  final String label;
  final int value;
  final int total;

  @override
  Widget build(BuildContext context) {
    final pct = total == 0 ? 0 : value / total * 100;
    return SizedBox(
      height: 16,
      child: Row(
        children: [
          SizedBox(
            width: 90,
            child: Text(
              '$label:',
              style: TextStyle(color: palette.textDim, fontSize: 11, fontFamily: 'monospace'),
            ),
          ),
          Expanded(
            child: Text(
              '${formatBytes(value * 1024 * 1024)}  ${pct.toStringAsFixed(0)}%',
              style: TextStyle(color: palette.text, fontSize: 11, fontFamily: 'monospace'),
            ),
          ),
        ],
      ),
    );
  }
}

/// disks 盒：容量条行。
class _DisksBox extends StatelessWidget {
  const _DisksBox({required this.palette, required this.state, required this.snap});

  final ResmgrPalette palette;
  final AppState state;
  final Snapshot snap;

  @override
  Widget build(BuildContext context) {
    final p = palette;
    return BoxShell(
      palette: p,
      title: 'disks',
      icon: Icons.album_rounded,
      trailing: _DimChip(
        palette: p,
        text: snap.disks.isEmpty
            ? ''
            : formatBytes(
                    snap.disks.fold<int>(0, (a, d) => a + (d.sizeBytes ?? 0)),
                  ),
      ),
      onTap: () => state.setView(1),
      child: snap.disks.isEmpty
          ? const Center(child: Text('未检测到磁盘', style: TextStyle(fontFamily: 'monospace')))
          : SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final d in snap.disks)
                    SizedBox(
                      height: 26,
                      child: Row(
                        children: [
                          SizedBox(
                            width: 170,
                            child: Text(
                              d.name,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: p.text, fontSize: 11, fontFamily: 'monospace'),
                            ),
                          ),
                          Expanded(
                            child: BlockBar(
                              fraction: d.usedPct / 100,
                              color: p.accent,
                              blocks: 22,
                              height: 8,
                            ),
                          ),
                          const SizedBox(width: 8),
                          SizedBox(
                            width: 70,
                            child: Text(
                              '${d.usedPct.toStringAsFixed(0)}%',
                              textAlign: TextAlign.right,
                              style: TextStyle(color: p.text, fontSize: 10.5, fontFamily: 'monospace'),
                            ),
                          ),
                          const SizedBox(width: 8),
                          SizedBox(
                            width: 150,
                            child: Text(
                              '${formatBytes(d.sizeBytes! - (d.freeBytes ?? 0))}/${formatBytes(d.sizeBytes ?? 0)}',
                              textAlign: TextAlign.right,
                              style: TextStyle(color: p.textDim, fontSize: 10.5, fontFamily: 'monospace'),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
    );
  }
}

/// net 盒：每接口像素堆叠图（下/上）+ 累计面板。
class _NetBox extends StatelessWidget {
  const _NetBox({required this.palette, required this.state, required this.snap});

  final ResmgrPalette palette;
  final AppState state;
  final Snapshot snap;

  @override
  Widget build(BuildContext context) {
    final p = palette;
    return BoxShell(
      palette: p,
      title: 'net',
      icon: Icons.network_wifi_rounded,
      onTap: () => state.setView(1),
      child: snap.nets.isEmpty
          ? const Center(child: Text('未检测到网络接口', style: TextStyle(fontFamily: 'monospace')))
          : SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final n in snap.nets)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SizedBox(
                            width: 150,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  n.iface,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(color: p.text, fontSize: 11, fontFamily: 'monospace'),
                                ),
                                Text(
                                  '↓ ${formatBps(n.downBps)}',
                                  style: TextStyle(color: p.series[0], fontSize: 10.5, fontFamily: 'monospace'),
                                ),
                                Text(
                                  '↑ ${formatBps(n.upBps)}',
                                  style: TextStyle(color: p.series[4], fontSize: 10.5, fontFamily: 'monospace'),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: SizedBox(
                              height: 56,
                              child: PixelStacked(
                                layers: [
                                  (values: state.history.get('net.${n.iface}.d'), color: p.series[0]),
                                  (values: state.history.get('net.${n.iface}.u'), color: p.series[4]),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          SizedBox(
                            width: 150,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Text(
                                  'download',
                                  style: TextStyle(color: p.textDim, fontSize: 10, fontFamily: 'monospace'),
                                ),
                                Text(
                                  'Total: ${formatBytes(n.totalDownBytes)}',
                                  style: TextStyle(color: p.text, fontSize: 10, fontFamily: 'monospace'),
                                ),
                                Text(
                                  'upload',
                                  style: TextStyle(color: p.textDim, fontSize: 10, fontFamily: 'monospace'),
                                ),
                                Text(
                                  'Total: ${formatBytes(n.totalUpBytes)}',
                                  style: TextStyle(color: p.text, fontSize: 10, fontFamily: 'monospace'),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
    );
  }
}

/// io 盒：每盘读/写像素图。
class _IoBox extends StatelessWidget {
  const _IoBox({required this.palette, required this.state, required this.snap});

  final ResmgrPalette palette;
  final AppState state;
  final Snapshot snap;

  @override
  Widget build(BuildContext context) {
    final p = palette;
    return BoxShell(
      palette: p,
      title: 'io',
      icon: Icons.swap_vert_rounded,
      child: snap.disks.isEmpty
          ? const Center(child: Text('-', style: TextStyle(fontFamily: 'monospace')))
          : SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final d in snap.disks)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            d.name.length > 24 ? d.name.substring(0, 24) : d.name,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: p.textDim, fontSize: 10, fontFamily: 'monospace'),
                          ),
                          SizedBox(
                            height: 30,
                            child: PixelGraph(
                              data: state.history.get('disk.${d.id}.r'),
                              color: p.series[2],
                            ),
                          ),
                          SizedBox(
                            height: 30,
                            child: PixelGraph(
                              data: state.history.get('disk.${d.id}.w'),
                              color: p.series[6],
                            ),
                          ),
                          Text(
                            '▲${formatBps(d.readBps)} ▼${formatBps(d.writeBps)}',
                            style: TextStyle(color: p.textDim, fontSize: 9.5, fontFamily: 'monospace'),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
    );
  }
}

/// proc 盒：btop 式全量进程表（表头可点排序，行点击跳进程页）。
class _ProcBox extends StatefulWidget {
  const _ProcBox({required this.palette, required this.state, required this.snap});

  final ResmgrPalette palette;
  final AppState state;
  final Snapshot snap;

  @override
  State<_ProcBox> createState() => _ProcBoxState();
}

class _ProcBoxState extends State<_ProcBox> {
  bool _reverse = false;
  int _sortCol = 0; // 0 cpu / 1 mem / 2 pid

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final snap = widget.snap;
    var procs = [...snap.procs];
    procs.sort((a, b) {
      final c = switch (_sortCol) {
        0 => a.cpuPct.compareTo(b.cpuPct),
        1 => (a.memPct ?? 0).compareTo(b.memPct ?? 0),
        _ => a.pid.compareTo(b.pid),
      };
      return _reverse ? -c : c;
    });
    final shown = procs.take(40).toList();

    return BoxShell(
      palette: p,
      title: 'proc',
      icon: Icons.list_alt_rounded,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _MiniToggle(
            palette: p,
            label: widget.state.paused ? 'paused' : 'pause',
            active: widget.state.paused,
            onTap: widget.state.togglePaused,
          ),
          const SizedBox(width: 4),
          _MiniToggle(
            palette: p,
            label: 'reverse',
            active: _reverse,
            onTap: () => setState(() => _reverse = !_reverse),
          ),
          const SizedBox(width: 4),
          _MiniToggle(
            palette: p,
            label: 'sort:${switch (_sortCol) { 0 => 'cpu', 1 => 'mem', _ => 'pid' }}',
            active: false,
            onTap: () => setState(() => _sortCol = (_sortCol + 1) % 3),
          ),
          const SizedBox(width: 10),
          _DimChip(palette: p, text: '${shown.length}/${procs.length}'),
        ],
      ),
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 表头
          SizedBox(
            height: 16,
            child: Row(
              children: [
                _h('Pid', 50),
                _h('Program', 0, flex: 3),
                _h('Threads', 52),
                _h('User', 0, flex: 2),
                _h('Mem%', 56),
                _h('Cpu%', 56),
              ],
            ),
          ),
          const Divider(height: 1),
          SizedBox(
            height: 652,
            child: ListView.builder(
              padding: EdgeInsets.zero,
              itemCount: shown.length,
              itemBuilder: (context, i) {
                final pr = shown[i];
                return GestureDetector(
                  onTap: () {
                    widget.state.selectPid(pr.pid);
                    widget.state.setView(2);
                  },
                  child: MouseRegion(
                    cursor: SystemMouseCursors.click,
                    child: SizedBox(
                      height: 17,
                      child: Row(
                        children: [
                          _cell('${pr.pid}', 50, p.textDim),
                          _cell(pr.name, 0, p.text, flex: 3),
                          _cell('${pr.threads ?? '-'}', 52, p.textDim),
                          _cell(pr.user ?? '-', 0, p.textDim, flex: 2),
                          _cell(
                            pr.memPct == null ? '-' : pr.memPct!.toStringAsFixed(1),
                            56,
                            p.text,
                          ),
                          _cell(
                            pr.cpuPct.toStringAsFixed(1),
                            56,
                            p.usageColor(pr.cpuPct),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _h(String text, double width, {int flex = 0}) {
    final w = Text(
      text,
      style: TextStyle(color: widget.palette.textDim, fontSize: 10.5, fontFamily: 'monospace'),
    );
    return flex > 0
        ? Expanded(flex: flex, child: w)
        : SizedBox(width: width, child: w);
  }

  Widget _cell(String text, double width, Color color, {int flex = 0}) {
    final w = Text(
      text,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(color: color, fontSize: 10.5, fontFamily: 'monospace'),
    );
    return flex > 0
        ? Expanded(flex: flex, child: w)
        : SizedBox(width: width, child: w);
  }
}