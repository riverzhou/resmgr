import 'package:material_ui/material_ui.dart';

import '../../core/metrics/models.dart';
import '../state/app_state.dart';
import '../theme/palette.dart';
import '../util/format.dart';
import '../widgets/box_shell.dart';
import '../widgets/cell_bar.dart';
import '../widgets/graph.dart';

/// 总览页：btop 式盒网格（CPU/GPU/内存/磁盘/网络/Top 进程），鼠标优先交互。
class OverviewView extends StatelessWidget {
  const OverviewView({super.key, required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    final p = ResmgrPalette.all[state.paletteIndex.clamp(0, ResmgrPalette.all.length - 1)];
    final snap = state.latest;
    if (snap == null || snap.cpu == null) {
      return const Center(child: CircularProgressIndicator());
    }

    // 盒可见性由设置驱动（btop presets 式布局自定义），按两列自动分行
    final boxes = <Widget>[
      if (!state.isBoxHidden('cpu')) _cpuBox(p, state, snap),
      if (!state.isBoxHidden('gpu')) _gpuBox(p, state, snap),
      if (!state.isBoxHidden('mem')) _memBox(p, state, snap),
      if (!state.isBoxHidden('disk')) _diskBox(p, state, snap),
      if (!state.isBoxHidden('net')) _netBox(p, state, snap),
      if (!state.isBoxHidden('proc')) _procBox(p, state, snap),
    ];
    if (boxes.isEmpty) {
      return Center(
        child: Text(
          '所有盒均已隐藏 —— 到设置页重新勾选',
          style: TextStyle(color: p.textDim, fontSize: 13),
        ),
      );
    }
    // 首帧交错入场：淡入 + 上浮
    final entered = <Widget>[
      for (var i = 0; i < boxes.length; i++)
        _Enter(delay: Duration(milliseconds: 60 * i), child: boxes[i]),
    ];
    // 窄窗（<980px）自动单列，保证盒内图形可读
    return LayoutBuilder(
      builder: (context, constraints) {
        final cols = constraints.maxWidth < 980 ? 1 : 2;
        final rows = <Widget>[];
        for (var i = 0; i < entered.length; i += cols) {
          rows.add(
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: entered[i]),
                  if (cols == 2 && i + 1 < entered.length) ...[
                    const _Gap(),
                    Expanded(child: entered[i + 1]),
                  ],
                ],
              ),
            ),
          );
        }
        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
          child: Column(children: rows),
        );
      },
    );
  }
}

/// 入场动画：延迟后淡入 + 轻微上浮，仅播放一次。
class _Enter extends StatefulWidget {
  const _Enter({required this.delay, required this.child});

  final Duration delay;
  final Widget child;

  @override
  State<_Enter> createState() => _EnterState();
}

class _EnterState extends State<_Enter> with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 260));

  @override
  void initState() {
    super.initState();
    Future.delayed(widget.delay, () {
      if (mounted) _ctrl.forward();
    });
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final curved = CurvedAnimation(parent: _ctrl, curve: Curves.easeOutCubic);
    return FadeTransition(
      opacity: curved,
      child: SlideTransition(
        position: Tween(begin: const Offset(0, 0.04), end: Offset.zero).animate(curved),
        child: widget.child,
      ),
    );
  }
}

class _Gap extends StatelessWidget {
  const _Gap();

  @override
  Widget build(BuildContext context) => const SizedBox(width: 12, height: 12);
}

class _DimChip extends StatelessWidget {
  const _DimChip({required this.palette, required this.text});

  final ResmgrPalette palette;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: palette.text.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        text,
        style: TextStyle(color: palette.textDim, fontSize: 11, fontFamily: 'monospace'),
      ),
    );
  }
}

Widget _cpuBox(ResmgrPalette p, AppState state, Snapshot snap) {
  final cpu = snap.cpu!;
  return BoxShell(
    palette: p,
    title: 'CPU',
    icon: Icons.memory_rounded,
    trailing: ValueChip(palette: p, text: formatPct(cpu.usage)),
    onTap: () => state.setView(1),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          height: 90,
          child: ReadoutGraph(
            data: state.history.get('cpu.total'),
            color: p.series[0],
            max: 100,
            formatter: (v) => '${v.toStringAsFixed(1)}%',
          ),
        ),
        const SizedBox(height: 10),
        CoreBars(
          values: [for (final c in cpu.cores) c.usage],
          colorFor: p.usageColor,
          tooltipFor: (i, v) => 'Core $i · ${formatPct(v)} · ${formatFreq(cpu.freqMhz)}',
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            _DimChip(palette: p, text: formatFreq(cpu.freqMhz)),
            _DimChip(palette: p, text: formatTemp(cpu.tempC)),
            if (cpu.loadAvg.isNotEmpty)
              _DimChip(
                palette: p,
                text: 'load ${cpu.loadAvg.map((e) => e.toStringAsFixed(2)).join(' / ')}',
              ),
            _DimChip(palette: p, text: '${cpu.logicalCores} 逻辑核'),
          ],
        ),
      ],
    ),
  );
}

Widget _gpuBox(ResmgrPalette p, AppState state, Snapshot snap) {
  if (snap.gpus.isEmpty) {
    return BoxShell(
      palette: p,
      title: 'GPU',
      icon: Icons.videogame_asset_rounded,
      child: Text(
        '未检测到 GPU 数据（该平台/设备暂不支持）',
        style: TextStyle(color: p.textDim, fontSize: 12),
      ),
    );
  }
  final g = snap.gpus.first;
  final key = g.name.replaceAll(RegExp(r'\W+'), '');
  return BoxShell(
    palette: p,
    title: 'GPU · ${g.name}',
    icon: Icons.videogame_asset_rounded,
    trailing: ValueChip(palette: p, text: g.usage == null ? '?' : formatPct(g.usage!)),
    onTap: () => state.setView(1),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          height: 56,
          child: ReadoutGraph(
            data: state.history.get('gpu.$key.usage'),
            color: p.series[3],
            max: 100,
            formatter: (v) => '${v.toStringAsFixed(1)}%',
          ),
        ),
        const SizedBox(height: 8),
        if (g.memTotalMiB != null) ...[
          StackedBar(
            segments: [
              (value: (g.memUsedMiB ?? 0).toDouble(), color: p.series[3], label: '显存已用'),
              (
                value: (g.memTotalMiB! - (g.memUsedMiB ?? 0)).toDouble(),
                color: p.textDim.withValues(alpha: 0.35),
                label: '显存空闲',
              ),
            ],
            height: 8,
          ),
          const SizedBox(height: 4),
          Text(
            '显存 ${g.memUsedMiB ?? 0}/${g.memTotalMiB} MiB',
            style: TextStyle(color: p.textDim, fontSize: 11, fontFamily: 'monospace'),
          ),
          const SizedBox(height: 8),
        ],
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final e in g.engines.entries)
              ValueChip(palette: p, text: '${e.key} ${formatPct(e.value)}'),
            _DimChip(palette: p, text: formatTemp(g.tempC)),
            if (g.powerW != null)
              _DimChip(palette: p, text: '${g.powerW!.toStringAsFixed(0)} W'),
          ],
        ),
      ],
    ),
  );
}

Widget _memBox(ResmgrPalette p, AppState state, Snapshot snap) {
  final mem = snap.mem;
  if (mem == null) {
    return BoxShell(palette: p, title: '内存', icon: Icons.storage_rounded, child: const SizedBox.shrink());
  }
  return BoxShell(
    palette: p,
    title: '内存',
    icon: Icons.storage_rounded,
    trailing: ValueChip(palette: p, text: '${mem.usedMiB}/${mem.totalMiB} MiB'),
    onTap: () => state.setView(1),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        StackedBar(
          segments: [
            (value: mem.usedMiB.toDouble(), color: const Color(0xFFFF6B6B), label: '已用'),
            if ((mem.cachedMiB ?? 0) > 0)
              (value: mem.cachedMiB!.toDouble(), color: p.series[1], label: '缓存'),
            if ((mem.buffersMiB ?? 0) > 0)
              (value: mem.buffersMiB!.toDouble(), color: p.series[5], label: '缓冲'),
            (value: mem.availableMiB.toDouble(), color: p.series[0].withValues(alpha: 0.45), label: '可用'),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: SizedBox(
                height: 46,
                child: ReadoutGraph(
                  data: state.history.get('mem.used.pct'),
                  color: p.series[4],
                  max: 100,
                  formatter: (v) => '${v.toStringAsFixed(1)}%',
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: SizedBox(
                height: 46,
                child: ReadoutGraph(
                  data: state.history.get('mem.swap.pct'),
                  color: p.series[2],
                  max: 100,
                  formatter: (v) => '${v.toStringAsFixed(1)}%',
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            _DimChip(palette: p, text: 'avail ${mem.availableMiB} MiB'),
            if (mem.cachedMiB != null) _DimChip(palette: p, text: 'cache ${mem.cachedMiB} MiB'),
            if (mem.swapTotalMiB != null && mem.swapTotalMiB! > 0)
              _DimChip(palette: p, text: 'swap ${mem.swapUsedMiB}/${mem.swapTotalMiB} MiB'),
          ],
        ),
      ],
    ),
  );
}

Widget _diskBox(ResmgrPalette p, AppState state, Snapshot snap) {
  return BoxShell(
    palette: p,
    title: '磁盘',
    icon: Icons.album_rounded,
    onTap: () => state.setView(1),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final d in snap.disks)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        d.name,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                      ),
                    ),
                    _DimChip(palette: p, text: 'R ${formatBps(d.readBps)}'),
                    const SizedBox(width: 6),
                    _DimChip(palette: p, text: 'W ${formatBps(d.writeBps)}'),
                  ],
                ),
                const SizedBox(height: 4),
                Row(
                  children: [
                    Expanded(
                      child: SizedBox(
                        height: 26,
                        child: ReadoutGraph(
                          data: state.history.get('disk.${d.id}.r'),
                          color: p.series[2],
                          formatter: formatBps,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: SizedBox(
                        height: 26,
                        child: ReadoutGraph(
                          data: state.history.get('disk.${d.id}.w'),
                          color: p.series[6],
                          formatter: formatBps,
                        ),
                      ),
                    ),
                  ],
                ),
                if (d.sizeBytes != null) ...[
                  const SizedBox(height: 4),
                  StackedBar(
                    segments: [
                      (
                        value: (d.sizeBytes! - (d.freeBytes ?? 0)).toDouble(),
                        color: p.accent,
                        label: '已用',
                      ),
                      (value: (d.freeBytes ?? 0).toDouble(), color: p.textDim.withValues(alpha: 0.3), label: '空闲'),
                    ],
                    height: 5,
                  ),
                  const SizedBox(height: 3),
                  Text(
                    '${formatBytes(d.sizeBytes! - (d.freeBytes ?? 0))} / ${formatBytes(d.sizeBytes!)}'
                    '${d.tempC == null ? '' : ' · ${formatTemp(d.tempC)}'}',
                    style: TextStyle(color: p.textDim, fontSize: 10.5, fontFamily: 'monospace'),
                  ),
                ],
              ],
            ),
          ),
      ],
    ),
  );
}

Widget _netBox(ResmgrPalette p, AppState state, Snapshot snap) {
  return BoxShell(
    palette: p,
    title: '网络',
    icon: Icons.network_wifi_rounded,
    onTap: () => state.setView(1),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final n in snap.nets)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        n.iface,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                      ),
                    ),
                    _DimChip(palette: p, text: '↓ ${formatBps(n.downBps)}'),
                    const SizedBox(width: 6),
                    _DimChip(palette: p, text: '↑ ${formatBps(n.upBps)}'),
                  ],
                ),
                const SizedBox(height: 4),
                SizedBox(
                  height: 30,
                  child: SeriesGraph(
                    data: state.history.get('net.${n.iface}.d'),
                    second: state.history.get('net.${n.iface}.u'),
                    color: p.series[0],
                    secondColor: p.series[2],
                  ),
                ),
                Text(
                  '累计 ↓${formatBytes(n.totalDownBytes)} ↑${formatBytes(n.totalUpBytes)}',
                  style: TextStyle(color: p.textDim, fontSize: 10.5, fontFamily: 'monospace'),
                ),
              ],
            ),
          ),
      ],
    ),
  );
}

Widget _procBox(ResmgrPalette p, AppState state, Snapshot snap) {
  final procs = [...snap.procs]..sort((a, b) => b.cpuPct.compareTo(a.cpuPct));
  return BoxShell(
    palette: p,
    title: '进程 TOP',
    icon: Icons.list_alt_rounded,
    trailing: Text(
      '${snap.procs.length}',
      style: TextStyle(color: p.textDim, fontSize: 11, fontFamily: 'monospace'),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final pr in procs.take(8))
          Padding(
            padding: const EdgeInsets.only(bottom: 5),
            child: GestureDetector(
              onTap: () {
                state.selectPid(pr.pid);
                state.setView(2);
              },
              child: Row(
                children: [
                  SizedBox(
                    width: 170,
                    child: Text(
                      pr.name,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                  Expanded(
                    child: CellBar(
                      pct: pr.cpuPct.clamp(0, 100),
                      color: p.usageColor(pr.cpuPct),
                      child: Text(
                        formatPct(pr.cpuPct),
                        style: const TextStyle(fontSize: 10.5, fontFamily: 'monospace'),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 74,
                    child: Text(
                      formatBytes(pr.rssBytes),
                      textAlign: TextAlign.right,
                      style: TextStyle(color: p.textDim, fontSize: 10.5, fontFamily: 'monospace'),
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    ),
  );
}