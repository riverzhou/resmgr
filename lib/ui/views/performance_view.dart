import 'package:material_ui/material_ui.dart';

import '../../core/metrics/models.dart';
import '../state/app_state.dart';
import '../theme/palette.dart';
import '../util/format.dart';
import '../widgets/graph.dart';

/// 性能页：左侧资源导航，右侧大图详情（任务管理器性能页式）。
class PerformanceView extends StatefulWidget {
  const PerformanceView({super.key, required this.state});

  final AppState state;

  @override
  State<PerformanceView> createState() => _PerformanceViewState();
}

class _PerformanceViewState extends State<PerformanceView> {
  int _selected = 0;

  static const _items = [
    (Icons.memory_rounded, 'CPU'),
    (Icons.storage_rounded, '内存'),
    (Icons.album_rounded, '磁盘'),
    (Icons.network_wifi_rounded, '网络'),
    (Icons.videogame_asset_rounded, 'GPU'),
  ];

  @override
  Widget build(BuildContext context) {
    final p = ResmgrPalette.all[widget.state.paletteIndex.clamp(0, ResmgrPalette.all.length - 1)];
    final snap = widget.state.latest;
    if (snap == null) return const Center(child: CircularProgressIndicator());

    return Row(
      children: [
        SizedBox(
          width: 150,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(10, 4, 6, 10),
            children: [
              for (var i = 0; i < _items.length; i++)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: GestureDetector(
                    onTap: () => setState(() => _selected = i),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 160),
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                      decoration: BoxDecoration(
                        gradient: _selected == i
                            ? LinearGradient(colors: [
                                p.accent.withValues(alpha: 0.20),
                                p.accent2.withValues(alpha: 0.12),
                              ])
                            : null,
                        borderRadius: BorderRadius.circular(9),
                        border: Border.all(
                          color: _selected == i ? p.accent.withValues(alpha: 0.5) : Colors.transparent,
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(_items[i].$1, size: 15, color: _selected == i ? p.accent : p.textDim),
                          const SizedBox(width: 8),
                          Text(
                            _items[i].$2,
                            style: TextStyle(
                              fontSize: 12.5,
                              color: _selected == i ? p.text : p.textDim,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const VerticalDivider(width: 1),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(14),
            child: switch (_selected) {
              0 => _cpuPane(p, widget.state, snap),
              1 => _memPane(p, widget.state, snap),
              2 => _diskPane(p, widget.state, snap),
              3 => _netPane(p, widget.state, snap),
              _ => _gpuPane(p, widget.state, snap),
            },
          ),
        ),
      ],
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle({required this.palette, required this.text, this.trailing});

  final ResmgrPalette palette;
  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8, top: 4),
      child: Row(
        children: [
          Text(
            text,
            style: TextStyle(
              fontSize: 12,
              letterSpacing: 1.2,
              fontWeight: FontWeight.w700,
              color: palette.textDim,
            ),
          ),
          const SizedBox(width: 10),
          ?trailing,
        ],
      ),
    );
  }
}

class _ChipRow extends StatelessWidget {
  const _ChipRow({required this.palette, required this.items});

  final ResmgrPalette palette;
  final List<String> items;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final t in items)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: palette.text.withValues(alpha: 0.06),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              t,
              style: TextStyle(color: palette.textDim, fontSize: 11.5, fontFamily: 'monospace'),
            ),
          ),
      ],
    );
  }
}

Widget _cpuPane(ResmgrPalette p, AppState state, Snapshot snap) {
  final cpu = snap.cpu;
  if (cpu == null) return const SizedBox.shrink();
  return Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      _SectionTitle(
        palette: p,
        text: 'CPU 总占用',
        trailing: Text(
          formatPct(cpu.usage),
          style: TextStyle(color: p.accent, fontSize: 16, fontWeight: FontWeight.w700, fontFamily: 'monospace'),
        ),
      ),
      SizedBox(
        height: 200,
        child: ReadoutGraph(
          data: state.history.get('cpu.total'),
          color: p.series[0],
          max: 100,
          formatter: (v) => '${v.toStringAsFixed(1)}%',
        ),
      ),
      const SizedBox(height: 12),
      _ChipRow(palette: p, items: [
        '频率 ${formatFreq(cpu.freqMhz)}',
        '温度 ${formatTemp(cpu.tempC)}',
        if (cpu.loadAvg.isNotEmpty) 'load ${cpu.loadAvg.map((e) => e.toStringAsFixed(2)).join(' / ')}',
        '${cpu.logicalCores} 逻辑核',
      ]),
      const SizedBox(height: 14),
      _SectionTitle(palette: p, text: '每核占用'),
      Wrap(
        spacing: 10,
        runSpacing: 10,
        children: [
          for (var i = 0; i < cpu.cores.length; i++)
            SizedBox(
              width: 130,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'C$i',
                    style: TextStyle(color: p.textDim, fontSize: 10, fontFamily: 'monospace'),
                  ),
                  SizedBox(
                    height: 44,
                    child: SeriesGraph(
                      data: state.history.get('cpu.core.$i'),
                      color: p.usageColor(cpu.cores[i].usage),
                      max: 100,
                      grid: false,
                    ),
                  ),
                  Text(
                    formatPct(cpu.cores[i].usage, 0),
                    style: TextStyle(color: p.text, fontSize: 10.5, fontFamily: 'monospace'),
                  ),
                ],
              ),
            ),
        ],
      ),
    ],
  );
}

Widget _memPane(ResmgrPalette p, AppState state, Snapshot snap) {
  final mem = snap.mem;
  if (mem == null) return const SizedBox.shrink();
  return Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      _SectionTitle(
        palette: p,
        text: '内存占用',
        trailing: Text(
          '${mem.usedMiB} / ${mem.totalMiB} MiB',
          style: TextStyle(color: p.accent, fontSize: 15, fontWeight: FontWeight.w700, fontFamily: 'monospace'),
        ),
      ),
      StackedBar(
        height: 14,
        segments: [
          (value: mem.usedMiB.toDouble(), color: const Color(0xFFFF6B6B), label: '已用'),
          if ((mem.cachedMiB ?? 0) > 0)
            (value: mem.cachedMiB!.toDouble(), color: p.series[1], label: '缓存'),
          if ((mem.buffersMiB ?? 0) > 0)
            (value: mem.buffersMiB!.toDouble(), color: p.series[5], label: '缓冲'),
          (value: mem.availableMiB.toDouble(), color: p.series[0].withValues(alpha: 0.45), label: '可用'),
        ],
      ),
      const SizedBox(height: 12),
      SizedBox(
        height: 160,
        child: ReadoutGraph(
          data: state.history.get('mem.used.pct'),
          color: p.series[4],
          max: 100,
          formatter: (v) => '${v.toStringAsFixed(1)}%',
        ),
      ),
      const SizedBox(height: 12),
      _ChipRow(palette: p, items: [
        'avail ${mem.availableMiB} MiB',
        if (mem.cachedMiB != null) 'cache ${mem.cachedMiB} MiB',
        if (mem.buffersMiB != null) 'buffers ${mem.buffersMiB} MiB',
      ]),
      if (mem.swapTotalMiB != null && mem.swapTotalMiB! > 0) ...[
        const SizedBox(height: 14),
        _SectionTitle(
          palette: p,
          text: 'Swap',
          trailing: Text(
            '${mem.swapUsedMiB} / ${mem.swapTotalMiB} MiB',
            style: TextStyle(color: p.series[2], fontSize: 13, fontFamily: 'monospace'),
          ),
        ),
        SizedBox(
          height: 90,
          child: SeriesGraph(data: state.history.get('mem.swap.pct'), color: p.series[2], max: 100),
        ),
      ],
    ],
  );
}

Widget _diskPane(ResmgrPalette p, AppState state, Snapshot snap) {
  if (snap.disks.isEmpty) {
    return Text('未检测到磁盘', style: TextStyle(color: p.textDim));
  }
  return Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      for (final d in snap.disks) ...[
        _SectionTitle(
          palette: p,
          text: d.name,
          trailing: Text(
            'R ${formatBps(d.readBps)}   W ${formatBps(d.writeBps)}'
            '${d.tempC == null ? '' : '   ${formatTemp(d.tempC)}'}',
            style: TextStyle(color: p.textDim, fontSize: 12, fontFamily: 'monospace'),
          ),
        ),
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('读取', style: TextStyle(color: p.series[2], fontSize: 10.5)),
                  SizedBox(
                    height: 80,
                    child: SeriesGraph(data: state.history.get('disk.${d.id}.r'), color: p.series[2]),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('写入', style: TextStyle(color: p.series[6], fontSize: 10.5)),
                  SizedBox(
                    height: 80,
                    child: SeriesGraph(data: state.history.get('disk.${d.id}.w'), color: p.series[6]),
                  ),
                ],
              ),
            ),
          ],
        ),
        if (d.sizeBytes != null) ...[
          const SizedBox(height: 6),
          StackedBar(
            height: 8,
            segments: [
              (value: (d.sizeBytes! - (d.freeBytes ?? 0)).toDouble(), color: p.accent, label: '已用'),
              (value: (d.freeBytes ?? 0).toDouble(), color: p.textDim.withValues(alpha: 0.3), label: '空闲'),
            ],
          ),
          const SizedBox(height: 3),
          Text(
            '${formatBytes(d.sizeBytes! - (d.freeBytes ?? 0))} / ${formatBytes(d.sizeBytes!)}',
            style: TextStyle(color: p.textDim, fontSize: 10.5, fontFamily: 'monospace'),
          ),
        ],
        const SizedBox(height: 16),
      ],
    ],
  );
}

Widget _netPane(ResmgrPalette p, AppState state, Snapshot snap) {
  if (snap.nets.isEmpty) {
    return Text('未检测到网络接口', style: TextStyle(color: p.textDim));
  }
  return Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      for (final n in snap.nets) ...[
        _SectionTitle(
          palette: p,
          text: n.iface,
          trailing: Text(
            '↓ ${formatBps(n.downBps)}   ↑ ${formatBps(n.upBps)}'
            '   累计 ↓${formatBytes(n.totalDownBytes)} ↑${formatBytes(n.totalUpBytes)}',
            style: TextStyle(color: p.textDim, fontSize: 12, fontFamily: 'monospace'),
          ),
        ),
        SizedBox(
          height: 110,
          child: SeriesGraph(
            data: state.history.get('net.${n.iface}.d'),
            second: state.history.get('net.${n.iface}.u'),
            color: p.series[0],
            secondColor: p.series[2],
          ),
        ),
        const SizedBox(height: 14),
      ],
    ],
  );
}

Widget _gpuPane(ResmgrPalette p, AppState state, Snapshot snap) {
  if (snap.gpus.isEmpty) {
    return Text('未检测到 GPU 数据', style: TextStyle(color: p.textDim));
  }
  return Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      for (final g in snap.gpus) ...[
        _SectionTitle(
          palette: p,
          text: g.name,
          trailing: Text(
            '${g.usage == null ? '?' : formatPct(g.usage!)}'
            '${g.tempC == null ? '' : '   ${formatTemp(g.tempC)}'}'
            '${g.powerW == null ? '' : '   ${g.powerW!.toStringAsFixed(0)} W'}',
            style: TextStyle(color: p.textDim, fontSize: 12, fontFamily: 'monospace'),
          ),
        ),
        SizedBox(
          height: 120,
          child: ReadoutGraph(
            data: state.history.get('gpu.${g.name.replaceAll(RegExp(r'\W+'), '')}.usage'),
            color: p.series[3],
            max: 100,
            formatter: (v) => '${v.toStringAsFixed(1)}%',
          ),
        ),
        const SizedBox(height: 10),
        if (g.memTotalMiB != null) ...[
          _SectionTitle(
            palette: p,
            text: '显存',
            trailing: Text(
              '${g.memUsedMiB ?? 0} / ${g.memTotalMiB} MiB',
              style: TextStyle(color: p.textDim, fontSize: 12, fontFamily: 'monospace'),
            ),
          ),
          StackedBar(
            height: 10,
            segments: [
              (value: (g.memUsedMiB ?? 0).toDouble(), color: p.series[3], label: '已用'),
              (
                value: (g.memTotalMiB! - (g.memUsedMiB ?? 0)).toDouble(),
                color: p.textDim.withValues(alpha: 0.3),
                label: '空闲',
              ),
            ],
          ),
          const SizedBox(height: 10),
        ],
        if (g.engines.isNotEmpty) ...[
          _SectionTitle(palette: p, text: '引擎占用'),
          Wrap(
            spacing: 14,
            runSpacing: 10,
            children: [
              for (final e in g.engines.entries)
                SizedBox(
                  width: 150,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        e.key,
                        style: TextStyle(color: p.textDim, fontSize: 10.5),
                      ),
                      SizedBox(
                        height: 50,
                        child: SeriesGraph(
                          data: state.history.get(
                            'gpu.${g.name.replaceAll(RegExp(r'\W+'), '')}.e.${e.key}',
                          ),
                          color: p.series[(e.key.hashCode % 5).abs() % 6],
                          grid: false,
                        ),
                      ),
                      Text(
                        formatPct(e.value, 0),
                        style: TextStyle(color: p.text, fontSize: 10.5, fontFamily: 'monospace'),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ],
      ],
    ],
  );
}