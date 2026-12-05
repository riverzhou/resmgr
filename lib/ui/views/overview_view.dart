import 'package:material_ui/material_ui.dart';

import '../../core/metrics/models.dart';
import '../state/app_state.dart';
import '../theme/palette.dart';
import '../util/format.dart';
import '../widgets/box_shell.dart';
import '../widgets/fade_in.dart';
import '../widgets/graph.dart';

/// 总览页：btop 式盒网格布局复刻。
///
/// 布局（流式铺满窗口；小于 1200x820 时等比缩放兜底）：
/// - 第一行：GPU 盒 + CPU 盒 + CPU 信息面板（每核网格/Load），三等分等宽
/// - 第二行：左栏 mem / disks / net / io（均为 flex 子级获得有界高度，
///   盒内"均分铺满 / 滚动兜底"二分支），右栏 proc 全量进程表独占整块
/// 所有图形为离散色块像素风（btop braille 观感），等宽字体、方角盒。
///
/// 启动即渲染：快照未就绪时以空骨架渲染同一布局，各盒显示"采集中…"。
class OverviewView extends StatelessWidget {
  const OverviewView({super.key, required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    final p = state.palette;
    // 首帧兜底：服务尚未推送任何快照时，用空快照渲染布局骨架
    final snap = state.latest ?? Snapshot(at: DateTime.now(), info: null);

    // 盒可见性（设置页开关）
    final showCpu = !state.isBoxHidden('cpu');
    final showGpu = !state.isBoxHidden('gpu');
    final showMem = !state.isBoxHidden('mem');
    final showDisk = !state.isBoxHidden('disk');
    final showNet = !state.isBoxHidden('net');
    final showProc = !state.isBoxHidden('proc');

    // 左栏四盒均为 flex 子级（获得有界高度，盒内"均分铺满 / 滚动兜底"
    // 两分支才成立）；盒壳一律 fill:true（fill:false 的 Column 非 flex
    // 子级恒收无界主约束，分支判定永不成立）。
    final colA = <Widget>[
      if (showMem)
        Expanded(
          flex: 150,
          child: FadeIn(
            delay: 210,
            child: _MemBox(palette: p, state: state, snap: snap),
          ),
        ),
      // disks 为 flex 子级（有界约束）：盘数多时盒内滚动兜底，
      // 不挤瘪 mem/net/io、不溢出 colA。
      if (showDisk)
        Expanded(
          flex: 120,
          child: FadeIn(
            delay: 270,
            child: _DisksBox(palette: p, state: state, snap: snap),
          ),
        ),
      if (showNet)
        Expanded(
          flex: 80,
          child: FadeIn(
            delay: 330,
            child: _NetBox(palette: p, state: state, snap: snap),
          ),
        ),
      Expanded(
        flex: 150,
        child: FadeIn(
          delay: 390,
          child: _IoBox(palette: p, state: state, snap: snap),
        ),
      ),
    ];

    // 左栏堆叠（盒间 8px 间隙）
    Widget stack(List<Widget> children) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < children.length; i++) ...[
          if (i > 0) const SizedBox(height: 6),
          children[i],
        ],
      ],
    );

    final content = Column(
      children: [
        // 第一行：GPU 盒 + CPU 盒 + 信息面板（三等分等宽，flex 高度）
        Expanded(
          flex: 210,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (showGpu) ...[
                Expanded(
                  child: FadeIn(
                    delay: 0,
                    child: _GpuBox(palette: p, state: state, snap: snap),
                  ),
                ),
                const SizedBox(width: 6),
              ],
              if (showCpu) ...[
                Expanded(
                  child: FadeIn(
                    delay: 70,
                    child: _BtopCpuBox(palette: p, state: state, snap: snap),
                  ),
                ),
                const SizedBox(width: 6),
              ],
              Expanded(
                child: FadeIn(
                  delay: 140,
                  child: _CpuInfoPanel(palette: p, snap: snap),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        // 第二行：左栏（mem/disks/net/io）+ 右栏 proc 独占整块；
        // proc 隐藏时左栏扩展为全宽。宽度按 46:54 流式分配。
        Expanded(
          flex: 641,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (showProc) ...[
                Expanded(flex: 46, child: stack(colA)),
                const SizedBox(width: 6),
                Expanded(
                  flex: 54,
                  child: FadeIn(
                    delay: 450,
                    child: _ProcBox(palette: p, state: state, snap: snap),
                  ),
                ),
              ] else
                Expanded(flex: 641, child: stack(colA)),
            ],
          ),
        ),
      ],
    );

    // 流式布局：直接铺满父约束（外壳已无缩放画布），无留白空带；
    // 小于最小设计尺寸（1200x820）时整体等比缩放兜底，极小窗口不溢出。
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 1200 || constraints.maxHeight < 820) {
          return FittedBox(
            fit: BoxFit.contain,
            child: SizedBox(width: 1200, height: 820, child: content),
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
      style: TextStyle(
        color: palette.textDim,
        fontSize: 11,
        fontFamily: 'monospace',
      ),
    );
  }
}

/// CPU 盒：像素历史图（总占用）。GPU 有独立盒，此处不再切换。
class _BtopCpuBox extends StatelessWidget {
  const _BtopCpuBox({
    required this.palette,
    required this.state,
    required this.snap,
  });

  final ResmgrPalette palette;
  final AppState state;
  final Snapshot snap;

  @override
  Widget build(BuildContext context) {
    final p = palette;
    final cpu = snap.cpu;
    return BoxShell(
      palette: p,
      title: 'CPU',
      icon: Icons.memory_rounded,
      fill: true,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ValueChip(palette: p, text: cpu == null ? '…' : formatPct(cpu.usage)),
          if (cpu?.tempC != null) ...[
            const SizedBox(width: 8),
            _DimChip(palette: p, text: formatTemp(cpu!.tempC)),
          ],
        ],
      ),
      // 图区占满盒高（fill 盒壳自动 Expanded），高度随顶行压缩自适应。
      child: cpu == null
          ? const Center(
              child: Text('采集中…', style: TextStyle(fontFamily: 'monospace')),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: PixelGraph(
                    data: state.history.get('cpu.total'),
                    color: p.series[0],
                    max: 100,
                    dark: p.dark,
                  ),
                ),
              ],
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
          color: active
              ? palette.accent.withValues(alpha: 0.18)
              : Colors.transparent,
          border: Border.all(
            color: active
                ? palette.accent.withValues(alpha: 0.5)
                : palette.border,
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

/// CPU 信息面板（btop "M2 Pro" 式）：每核网格 + Load avg。
class _CpuInfoPanel extends StatelessWidget {
  const _CpuInfoPanel({required this.palette, required this.snap});

  final ResmgrPalette palette;
  final Snapshot snap;

  @override
  Widget build(BuildContext context) {
    final p = palette;
    final cpu = snap.cpu;
    final info = snap.info;
    final name = info?.cpuName ?? 'CPU';
    return BoxShell(
      palette: p,
      title: name.length > 40 ? name.substring(0, 40) : name,
      icon: Icons.developer_board_rounded,
      fill: true,
      child: cpu == null
          ? const Center(
              child: Text('采集中…', style: TextStyle(fontFamily: 'monospace')),
            )
          : SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _InfoRow(
                    palette: p,
                    label: 'CPU',
                    fraction: cpu.usage / 100,
                    color: p.accent,
                    right: [
                      formatPct(cpu.usage, 0),
                      if (cpu.tempC != null) formatTemp(cpu.tempC),
                    ].join('  '),
                  ),
                  const SizedBox(height: 6),
                  // 每核网格：固定档位 4 列 / 6 列 / 8 列（对应 4x4 / 6x4 /
                  // 6x6 / 8x6 / 8x8 容量），按核数取最小可容纳档；
                  // 8 列档用双行单元格（标签+百分比 / 块条），保证可读。
                  LayoutBuilder(
                    builder: (context, c) {
                      const gap = 6.0;
                      final n = cpu.cores.length;
                      final cols = switch (n) {
                        <= 16 => 4,
                        <= 36 => 6,
                        _ => 8,
                      };
                      final safeCols = n <= 1 ? 1 : cols;
                      final w = (c.maxWidth - gap * (safeCols - 1)) / safeCols;
                      final twoLine = safeCols == 8;
                      return Wrap(
                        spacing: gap,
                        runSpacing: 2,
                        children: [
                          for (var i = 0; i < n; i++)
                            SizedBox(
                              width: w,
                              child: twoLine
                                  ? _CoreCell2(
                                      palette: p,
                                      label: 'C$i',
                                      usage: cpu.cores[i].usage,
                                    )
                                  : _InfoRow(
                                      palette: p,
                                      label: 'C$i',
                                      fraction: cpu.cores[i].usage / 100,
                                      color: p.usageColor(cpu.cores[i].usage),
                                      right: formatPct(cpu.cores[i].usage, 0),
                                      compact: true,
                                    ),
                            ),
                        ],
                      );
                    },
                  ),
                  // 页脚：频率/线程/负载/系统一行（负载仅类 Unix 平台有值）
                  const SizedBox(height: 8),
                  _DimChip(
                    palette: p,
                    text: [
                      'freq ${formatFreq(cpu.freqMhz)}',
                      '${cpu.logicalCores} 线程',
                      if (cpu.loadAvg.isNotEmpty)
                        'load ${cpu.loadAvg.map((e) => e.toStringAsFixed(2)).join('/')}',
                      if (snap.info?.osName != null) snap.info!.osName,
                    ].join('  ·  '),
                  ),
                ],
              ),
            ),
    );
  }
}

/// GPU 盒：独立一栏 —— 占用像素历史 + 显存块条 + 温度/功耗 + 引擎占用。
class _GpuBox extends StatelessWidget {
  const _GpuBox({
    required this.palette,
    required this.state,
    required this.snap,
  });

  final ResmgrPalette palette;
  final AppState state;
  final Snapshot snap;

  @override
  Widget build(BuildContext context) {
    final p = palette;
    final gpus = snap.gpus;
    return BoxShell(
      palette: p,
      title: 'GPU',
      icon: Icons.videogame_asset_rounded,
      fill: true,
      trailing: gpus.isEmpty
          ? null
          : ValueChip(
              palette: p,
              text: formatPct(gpus.first.usage ?? 0, 0),
              color: p.series[3],
            ),
      child: gpus.isEmpty
          ? Center(
              child: Text(
                state.service.hasPolled('gpus') ? '未检测到 GPU' : '采集中…',
                style: TextStyle(color: p.textDim, fontFamily: 'monospace'),
              ),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, k) {
                      // 高度充足：卡片 Expanded 铺满（历史图随之拉伸）；
                      // 不足：滚动兜底。估算按**所有** GPU 求和（多卡时
                      // 只看第一卡会低估 → 拉伸溢出）。
                      final contentH =
                          gpus.fold<int>(
                            0,
                            (a, g) => a + 140 + g.engines.length * 16,
                          ) +
                          8 * (gpus.length - 1);
                      if (k.maxHeight >= contentH) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (var i = 0; i < gpus.length; i++) ...[
                              if (i > 0) const SizedBox(height: 8),
                              Expanded(
                                child: _GpuCard(
                                  palette: p,
                                  state: state,
                                  gpu: gpus[i],
                                  stretch: true,
                                ),
                              ),
                            ],
                          ],
                        );
                      }
                      // 高度不足时压缩卡片高度适配（下限 minCard，默认
                      // 分辨率不出现滚动轴）；连下限都放不下才滚动兜底。
                      const minCard = 120.0;
                      final h =
                          (k.maxHeight - 8 * (gpus.length - 1)) / gpus.length;
                      if (h >= minCard) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (var i = 0; i < gpus.length; i++) ...[
                              if (i > 0) const SizedBox(height: 8),
                              SizedBox(
                                height: h,
                                child: _GpuCard(
                                  palette: p,
                                  state: state,
                                  gpu: gpus[i],
                                ),
                              ),
                            ],
                          ],
                        );
                      }
                      return SingleChildScrollView(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (var i = 0; i < gpus.length; i++) ...[
                              if (i > 0) const SizedBox(height: 8),
                              _GpuCard(palette: p, state: state, gpu: gpus[i]),
                            ],
                          ],
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
    );
  }
}

class _GpuCard extends StatelessWidget {
  const _GpuCard({
    required this.palette,
    required this.state,
    required this.gpu,
    this.stretch = false,
  });

  final ResmgrPalette palette;
  final AppState state;
  final GpuStat gpu;

  /// 高度充足时历史图 Expanded 占余高（卡片随盒拉伸）。
  final bool stretch;

  @override
  Widget build(BuildContext context) {
    final p = palette;
    final key = gpu.name.replaceAll(RegExp(r'\W+'), '');
    final usage = gpu.usage;
    final memTotal = gpu.memTotalMiB;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          gpu.name,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: p.text,
            fontSize: 11,
            fontFamily: 'monospace',
          ),
        ),
        const SizedBox(height: 4),
        // 占用历史（像素风，紫 = GPU 系列色）
        stretch
            ? Expanded(
                child: PixelGraph(
                  data: state.history.get('gpu.$key.usage'),
                  color: p.series[3],
                  max: 100,
                  dark: p.dark,
                ),
              )
            : SizedBox(
                height: 44,
                child: PixelGraph(
                  data: state.history.get('gpu.$key.usage'),
                  color: p.series[3],
                  max: 100,
                  dark: p.dark,
                ),
              ),
        const SizedBox(height: 3),
        // 实时读数行
        Text(
          '${usage == null ? '?' : formatPct(usage, 0)}'
          '  ${formatTemp(gpu.tempC)}'
          '${gpu.powerW == null ? '' : '  ${gpu.powerW!.toStringAsFixed(1)}W'}'
          '${gpu.memUtilPct == null ? '' : '  Mem ${gpu.memUtilPct!.toStringAsFixed(0)}%'}'
          '${gpu.fanPct == null ? '' : '  Fan ${gpu.fanPct!.toStringAsFixed(0)}%'}'
          '${gpu.clockMhz == null ? '' : '  ${gpu.clockMhz!.toStringAsFixed(0)}MHz'}',
          style: TextStyle(
            color: p.textDim,
            fontSize: 10.5,
            fontFamily: 'monospace',
          ),
        ),
        if (memTotal != null && memTotal > 0) ...[
          const SizedBox(height: 4),
          BlockBar(
            fraction: gpu.memPct / 100,
            color: p.series[3],
            blocks: 28,
            height: 7,
            dark: p.dark,
          ),
          const SizedBox(height: 3),
          Text(
            'VRAM ${formatBytes((gpu.memUsedMiB ?? 0) * 1024 * 1024)} / '
            '${formatBytes(memTotal * 1024 * 1024)}  ${formatPct(gpu.memPct, 0)}',
            style: TextStyle(
              color: p.textDim,
              fontSize: 10.5,
              fontFamily: 'monospace',
            ),
          ),
        ],
        if (gpu.engines.isNotEmpty) ...[
          const SizedBox(height: 4),
          for (final e in gpu.engines.entries)
            SizedBox(
              height: 13,
              child: Row(
                children: [
                  SizedBox(
                    width: 82,
                    child: Text(
                      e.key,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: p.textDim,
                        fontSize: 10,
                        fontFamily: 'monospace',
                      ),
                    ),
                  ),
                  Expanded(
                    child: BlockBar(
                      fraction: (e.value / 100).clamp(0, 1),
                      color: p.usageColor(e.value),
                      blocks: 18,
                      height: 6,
                      dark: p.dark,
                    ),
                  ),
                  const SizedBox(width: 6),
                  SizedBox(
                    width: 34,
                    child: Text(
                      formatPct(e.value, 0),
                      textAlign: TextAlign.right,
                      style: TextStyle(
                        color: p.text,
                        fontSize: 10,
                        fontFamily: 'monospace',
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ],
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
            width: compact ? 28 : 40,
            child: Text(
              label,
              style: TextStyle(
                color: palette.textDim,
                fontSize: compact ? 10 : 11.5,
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
              dark: palette.dark,
            ),
          ),
          const SizedBox(width: 6),
          SizedBox(
            width: compact ? 40 : 150,
            child: Text(
              right,
              textAlign: TextAlign.right,
              style: TextStyle(
                color: palette.text,
                fontSize: compact ? 10 : 11.5,
                fontFamily: 'monospace',
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 8 列档每核单元格（双行）：首行 C## + 百分比，次行整宽块条。
class _CoreCell2 extends StatelessWidget {
  const _CoreCell2({
    required this.palette,
    required this.label,
    required this.usage,
  });

  final ResmgrPalette palette;
  final String label;
  final double usage;

  @override
  Widget build(BuildContext context) {
    final p = palette;
    return SizedBox(
      height: 28,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              SizedBox(
                width: 26,
                child: Text(
                  label,
                  style: TextStyle(
                    color: p.textDim,
                    fontSize: 9.5,
                    fontFamily: 'monospace',
                  ),
                ),
              ),
              Expanded(
                child: Text(
                  formatPct(usage, 0),
                  textAlign: TextAlign.right,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: p.text,
                    fontSize: 9.5,
                    fontFamily: 'monospace',
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 2),
          BlockBar(
            fraction: usage / 100,
            color: p.usageColor(usage),
            blocks: 14,
            height: 6,
            dark: p.dark,
          ),
        ],
      ),
    );
  }
}

/// mem 盒：像素堆叠历史 + 标签行。
class _MemBox extends StatelessWidget {
  const _MemBox({
    required this.palette,
    required this.state,
    required this.snap,
  });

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
      // fill：内容区占满盒高（内部图区用 Expanded 吸收余高，
      // 且 swap 行出现/消失时不溢出）。非 fill 时 Column 的非 flex
      // 子级会收到无界高度约束，内部 Expanded 将无法布局。
      fill: true,
      trailing: mem == null
          ? null
          : _DimChip(
              palette: p,
              text:
                  'Used: ${formatBytes(mem.usedMiB * 1024 * 1024)} / '
                  '${formatBytes(mem.totalMiB * 1024 * 1024)}  ${formatPct(mem.usedPct, 0)}',
            ),
      child: mem == null
          ? const Center(
              child: Text('采集中…', style: TextStyle(fontFamily: 'monospace')),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // 图区 Expanded 占余高：盒高任意时最小内容仅 chrome+标签+轴，
                // 不会溢出（极矮时图区自然缩至最小）。
                Expanded(
                  child: PixelStacked(
                    dark: p.dark,
                    layers: [
                      (
                        values: state.history.get('mem.used'),
                        color: p.series[4],
                      ),
                      (
                        values: state.history.get('mem.buffers'),
                        color: p.series[5],
                      ),
                      (
                        values: state.history.get('mem.cached'),
                        color: p.series[1],
                      ),
                      (
                        values: state.history.get('mem.avail'),
                        color: p.series[0].withValues(alpha: 0.45),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 6),
                _MemLabel(
                  palette: p,
                  label: 'Available',
                  value: mem.availableMiB,
                  total: mem.totalMiB,
                ),
                _MemLabel(
                  palette: p,
                  label: 'Cached',
                  value: mem.cachedMiB ?? 0,
                  total: mem.totalMiB,
                ),
                _MemLabel(
                  palette: p,
                  label: 'Buffers',
                  value: mem.buffersMiB ?? 0,
                  total: mem.totalMiB,
                ),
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
              style: TextStyle(
                color: palette.textDim,
                fontSize: 11,
                fontFamily: 'monospace',
              ),
            ),
          ),
          Expanded(
            child: Text(
              '${formatBytes(value * 1024 * 1024)}  ${pct.toStringAsFixed(0)}%',
              style: TextStyle(
                color: palette.text,
                fontSize: 11,
                fontFamily: 'monospace',
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// disks 盒：容量条行。高度充足时行均分铺满（无空白），
/// 不足时滚动兜底 —— 默认窗口下不出现滚动条。
class _DisksBox extends StatelessWidget {
  const _DisksBox({
    required this.palette,
    required this.state,
    required this.snap,
  });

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
      fill: true,
      trailing: _DimChip(
        palette: p,
        text: snap.disks.isEmpty
            ? ''
            : formatBytes(
                snap.disks.fold<int>(0, (a, d) => a + (d.sizeBytes ?? 0)),
              ),
      ),
      child: snap.disks.isEmpty
          ? Center(
              child: Text(
                state.service.hasPolled('disks') ? '未检测到磁盘' : '采集中…',
                style: TextStyle(color: p.textDim, fontFamily: 'monospace'),
              ),
            )
          // 紧凑盒：高度充足时行均分铺满，不足时滚动兜底（colA
          // Expanded flex 子级 + BoxShell fill:true 保证有界约束）。
          : LayoutBuilder(
              builder: (context, k) {
                const rowH = 28.0;
                const gap = 3.0;
                const minRow = 22.0;
                final n = snap.disks.length;
                final rows = [
                  for (final d in snap.disks) _DiskRow(palette: p, disk: d),
                ];
                // 三档高度自适应：高度充足均分铺满；不足时压缩行高适配
                // （下限 minRow，保证默认分辨率不出现滚动轴）；连下限都
                // 放不下才退盒内滚动兜底。
                if (k.maxHeight.isFinite) {
                  final avail = k.maxHeight;
                  if (avail >= n * rowH + (n - 1) * gap) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (var i = 0; i < n; i++) ...[
                          if (i > 0) const SizedBox(height: gap),
                          Expanded(child: rows[i]),
                        ],
                      ],
                    );
                  }
                  final h = (avail - (n - 1) * gap) / n;
                  if (h >= minRow) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (var i = 0; i < n; i++) ...[
                          if (i > 0) const SizedBox(height: gap),
                          SizedBox(height: h, child: rows[i]),
                        ],
                      ],
                    );
                  }
                }
                return SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (var i = 0; i < n; i++) ...[
                        if (i > 0) const SizedBox(height: gap),
                        SizedBox(height: rowH, child: rows[i]),
                      ],
                    ],
                  ),
                );
              },
            ),
    );
  }
}

/// 单盘行：盘名 | 容量块条 | 使用率。
class _DiskRow extends StatelessWidget {
  const _DiskRow({required this.palette, required this.disk});

  final ResmgrPalette palette;
  final DiskStat disk;

  @override
  Widget build(BuildContext context) {
    final p = palette;
    final d = disk;
    return Row(
      children: [
        SizedBox(
          width: 150,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                d.name,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: p.text,
                  fontSize: 11,
                  fontFamily: 'monospace',
                ),
              ),
              // 第二行：物理盘型号（设备名）。
              if (d.model != null && d.model!.isNotEmpty)
                Text(
                  d.model!,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: p.textDim,
                    fontSize: 9,
                    fontFamily: 'monospace',
                  ),
                ),
            ],
          ),
        ),
        Expanded(
          child: BlockBar(
            fraction: d.usedPct / 100,
            color: p.accent,
            blocks: 22,
            height: 8,
            dark: p.dark,
          ),
        ),
        const SizedBox(width: 8),
        SizedBox(
          width: 46,
          child: Text(
            '${d.usedPct.toStringAsFixed(0)}%',
            textAlign: TextAlign.right,
            style: TextStyle(
              color: p.text,
              fontSize: 10.5,
              fontFamily: 'monospace',
            ),
          ),
        ),
      ],
    );
  }
}

/// net 盒：一张网卡一行（竖排）——名称 + 下/上行速率 + 迷你历史图 + 累计。
/// 有界约束下高度充足时行均分铺满，不足时滚动兜底（colA flex 子级保证有界）。
class _NetBox extends StatelessWidget {
  const _NetBox({
    required this.palette,
    required this.state,
    required this.snap,
  });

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
      fill: true,
      child: snap.nets.isEmpty
          ? Center(
              child: Text(
                state.service.hasPolled('nets') ? '未检测到网络接口' : '采集中…',
                style: TextStyle(color: p.textDim, fontFamily: 'monospace'),
              ),
            )
          : LayoutBuilder(
              builder: (context, k) {
                const rowH = 38.0;
                const gap = 4.0;
                const minRow = 30.0;
                final n = snap.nets.length;
                final rows = [
                  for (final t in snap.nets)
                    _NetRow(palette: p, state: state, net: t),
                ];
                // 三档高度自适应：高度充足均分铺满；不足时压缩行高适配
                // （下限 minRow，保证默认分辨率不出现滚动轴）；连下限都
                // 放不下才退盒内滚动兜底。
                if (k.maxHeight.isFinite) {
                  final avail = k.maxHeight;
                  if (avail >= n * rowH + (n - 1) * gap) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (var i = 0; i < n; i++) ...[
                          if (i > 0) const SizedBox(height: gap),
                          Expanded(child: rows[i]),
                        ],
                      ],
                    );
                  }
                  final h = (avail - (n - 1) * gap) / n;
                  if (h >= minRow) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (var i = 0; i < n; i++) ...[
                          if (i > 0) const SizedBox(height: gap),
                          SizedBox(height: h, child: rows[i]),
                        ],
                      ],
                    );
                  }
                }
                return SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (var i = 0; i < n; i++) ...[
                        if (i > 0) const SizedBox(height: gap),
                        SizedBox(height: rowH, child: rows[i]),
                      ],
                    ],
                  ),
                );
              },
            ),
    );
  }
}

/// 单张网卡一行：名称 | ↓下行 | ↑上行 | 迷你堆叠历史 | Σ累计。
/// 行高由父级决定（均分或固定），历史图填满行内余高。
class _NetRow extends StatelessWidget {
  const _NetRow({
    required this.palette,
    required this.state,
    required this.net,
  });

  final ResmgrPalette palette;
  final AppState state;
  final NetStat net;

  @override
  Widget build(BuildContext context) {
    final p = palette;
    final n = net;
    final hasTotal = n.totalDownBytes != null || n.totalUpBytes != null;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        // Two-line name column (name + up/down rates, same style as IO card's name column):
        // gives the mini trend graph more horizontal space
        SizedBox(
          width: 150,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                n.iface,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: p.text,
                  fontSize: 11,
                  fontFamily: 'monospace',
                ),
              ),
              Text(
                // 第二行：硬件设备名（DriverDesc）；缺失时回退速率行。
                n.devName == null || n.devName!.isEmpty
                    ? '↓ ${formatBps(n.downBps)}  ↑ ${formatBps(n.upBps)}'
                    : n.devName!,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: p.textDim,
                  fontSize: 9.5,
                  fontFamily: 'monospace',
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: PixelStacked(
              dark: p.dark,
              layers: [
                (
                  values: state.history.get('net.${n.iface}.d'),
                  color: p.series[0],
                ),
                (
                  values: state.history.get('net.${n.iface}.u'),
                  color: p.series[4],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 8),
        SizedBox(
          width: 150,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                '↓ ${formatBps(n.downBps)}  ↑ ${formatBps(n.upBps)}',
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: p.textDim,
                  fontSize: 9.5,
                  fontFamily: 'monospace',
                ),
              ),
              if (hasTotal)
                Text(
                  'Σ ↓${formatBytes(n.totalDownBytes)}  ↑${formatBytes(n.totalUpBytes)}',
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: p.textDim,
                    fontSize: 9.5,
                    fontFamily: 'monospace',
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// io 盒：每盘读/写像素图。有界约束下高度充足时行均分铺满（图随盒高
/// 伸缩，无空白无滚动），不足时滚动兜底（colA flex 子级保证有界）。
class _IoBox extends StatelessWidget {
  const _IoBox({
    required this.palette,
    required this.state,
    required this.snap,
  });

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
      fill: true,
      child: snap.disks.isEmpty
          ? Center(
              child: Text(
                state.service.hasPolled('disks') ? '-' : '采集中…',
                style: TextStyle(color: p.textDim, fontFamily: 'monospace'),
              ),
            )
          : LayoutBuilder(
              builder: (context, k) {
                const rowH = 38.0;
                const gap = 4.0;
                const minRow = 30.0;
                final n = snap.disks.length;
                final rows = [
                  for (final d in snap.disks)
                    _IoRow(palette: p, state: state, disk: d),
                ];
                // 三档高度自适应：高度充足均分铺满；不足时压缩行高适配
                // （下限 minRow，保证默认分辨率不出现滚动轴）；连下限都
                // 放不下才退盒内滚动兜底。
                if (k.maxHeight.isFinite) {
                  final avail = k.maxHeight;
                  if (avail >= n * rowH + (n - 1) * gap) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (var i = 0; i < n; i++) ...[
                          if (i > 0) const SizedBox(height: gap),
                          Expanded(child: rows[i]),
                        ],
                      ],
                    );
                  }
                  final h = (avail - (n - 1) * gap) / n;
                  if (h >= minRow) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (var i = 0; i < n; i++) ...[
                          if (i > 0) const SizedBox(height: gap),
                          SizedBox(height: h, child: rows[i]),
                        ],
                      ],
                    );
                  }
                }
                return SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (var i = 0; i < n; i++) ...[
                        if (i > 0) const SizedBox(height: gap),
                        SizedBox(height: rowH, child: rows[i]),
                      ],
                    ],
                  ),
                );
              },
            ),
    );
  }
}

class _IoRow extends StatelessWidget {
  const _IoRow({
    required this.palette,
    required this.state,
    required this.disk,
  });

  final ResmgrPalette palette;
  final AppState state;
  final DiskStat disk;

  @override
  Widget build(BuildContext context) {
    final p = palette;
    final d = disk;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          width: 150,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                d.name,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: p.text,
                  fontSize: 10.5,
                  fontFamily: 'monospace',
                ),
              ),
              Text(
                // 第二行：物理盘型号（设备名）；缺失时回退速率；
                // 两者皆无（平台无方向速率源）时留空。
                d.model != null && d.model!.isNotEmpty
                    ? d.model!
                    : d.readBps == null && d.writeBps == null
                    ? ''
                    : '▲${formatBps(d.readBps)} ▼${formatBps(d.writeBps)}',
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: p.textDim,
                  fontSize: 9,
                  fontFamily: 'monospace',
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Stack(
            children: [
              PixelGraph(
                data: state.history.get('disk.${d.id}.r'),
                color: p.series[2],
                dark: p.dark,
              ),
              Positioned(
                top: 0,
                left: 0,
                child: Text(
                  'R',
                  style: TextStyle(
                    color: p.series[2],
                    fontSize: 9,
                    fontFamily: 'monospace',
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Stack(
            children: [
              PixelGraph(
                data: state.history.get('disk.${d.id}.w'),
                color: p.series[6],
                dark: p.dark,
              ),
              Positioned(
                top: 0,
                left: 0,
                child: Text(
                  'W',
                  style: TextStyle(
                    color: p.series[6],
                    fontSize: 9,
                    fontFamily: 'monospace',
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        SizedBox(
          width: 92,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                '▲${formatBps(d.readBps)}',
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: p.textDim,
                  fontSize: 9.5,
                  fontFamily: 'monospace',
                ),
              ),
              Text(
                '▼${formatBps(d.writeBps)}',
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: p.textDim,
                  fontSize: 9.5,
                  fontFamily: 'monospace',
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// proc 盒：btop 式全量进程表（表头可点排序，行点击跳进程页）。
class _ProcBox extends StatefulWidget {
  const _ProcBox({
    required this.palette,
    required this.state,
    required this.snap,
  });

  final ResmgrPalette palette;
  final AppState state;
  final Snapshot snap;

  @override
  State<_ProcBox> createState() => _ProcBoxState();
}

class _ProcBoxState extends State<_ProcBox> {
  bool _reverse = false;
  int _sortCol = 1; // 0 cpu / 1 mem / 2 pid（默认按内存降序）
  int _hover = -1; // 悬停行 pid

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final snap = widget.snap;
    var procs = [...snap.procs];
    procs.sort((a, b) {
      final c = switch (_sortCol) {
        0 => b.cpuPct.compareTo(a.cpuPct),
        1 => (b.memPct ?? 0).compareTo(a.memPct ?? 0),
        _ => a.pid.compareTo(b.pid),
      };
      return _reverse ? -c : c;
    });
    final shown = procs.take(80).toList();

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
            label:
                'sort:${switch (_sortCol) {
                  0 => 'cpu',
                  1 => 'mem',
                  _ => 'pid',
                }}',
            active: false,
            onTap: () => setState(() => _sortCol = (_sortCol + 1) % 3),
          ),
          const SizedBox(width: 10),
          _DimChip(palette: p, text: '${procs.length}'),
        ],
      ),
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
      fill: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 表头
          SizedBox(
            height: 16,
            child: Row(
              children: [
                const SizedBox(width: 7), // 对齐行首负载色条
                _h('Pid', 46),
                _h('Program', 0, flex: 3),
                _h('Threads', 48),
                _h('User', 0, flex: 2),
                _h('Mem%', 92),
                _h('Cpu%', 92),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: shown.isEmpty
                ? Center(
                    child: Text(
                      widget.state.service.hasPolled('procs') ? '无进程' : '采集中…',
                      style: TextStyle(
                        color: p.textDim,
                        fontFamily: 'monospace',
                      ),
                    ),
                  )
                : LayoutBuilder(
                    builder: (context, k) => ListView.builder(
                      padding: EdgeInsets.zero,
                      // btop-style snapshot: render only rows that fit the viewport, never scroll
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: ((k.maxHeight / 18).floor()).clamp(
                        0,
                        shown.length,
                      ),
                      itemBuilder: (context, i) {
                        final pr = shown[i];
                        final hovered = _hover == pr.pid;
                        return GestureDetector(
                          onTap: () {
                            widget.state.selectPid(pr.pid);
                            widget.state.setView(1);
                          },
                          child: MouseRegion(
                            cursor: SystemMouseCursors.click,
                            onEnter: (_) => setState(() => _hover = pr.pid),
                            onExit: (_) => setState(() => _hover = -1),
                            // 彩色化：斑马纹（按 pid 奇偶，排序时稳定）+ 悬停高亮；
                            // 列语义色：用户=紫、内存=绿、CPU=占用色阶（高占用加粗）。
                            child: Container(
                              height: 18,
                              color: hovered
                                  ? p.accent.withValues(alpha: 0.10)
                                  : pr.pid.isEven
                                  ? p.text.withValues(alpha: 0.03)
                                  : null,
                              child: Row(
                                children: [
                                  // 行首负载色条（占用色阶）：整列的彩色节奏
                                  Container(
                                    width: 2,
                                    color: p
                                        .usageColor(pr.cpuPct)
                                        .withValues(alpha: 0.85),
                                  ),
                                  const SizedBox(width: 5),
                                  _cell('${pr.pid}', 46, p.textDim),
                                  _cell(pr.name, 0, p.text, flex: 3),
                                  _cell('${pr.threads ?? '-'}', 48, p.textDim),
                                  _cell(pr.user ?? '-', 0, p.accent2, flex: 2),
                                  _barCell(pr.memPct, 92, p.series[1]),
                                  _barCell(pr.cpuPct, 92, null),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _h(String text, double width, {int flex = 0}) {
    final w = Text(
      text,
      style: TextStyle(
        color: widget.palette.textDim,
        fontSize: 10.5,
        fontFamily: 'monospace',
      ),
    );
    return flex > 0
        ? Expanded(flex: flex, child: w)
        : SizedBox(width: width, child: w);
  }

  /// 数值 + 内联迷你块条的列（内存/ CPU）：图形化彩色，行更"活"。
  Widget _barCell(double? pct, double width, Color? color) {
    final p = widget.palette;
    final v = pct ?? 0;
    final c = color ?? p.usageColor(v);
    return SizedBox(
      width: width,
      child: Row(
        children: [
          SizedBox(
            width: 36,
            child: Text(
              pct?.toStringAsFixed(1) ?? '-',
              textAlign: TextAlign.right,
              style: TextStyle(
                color: pct == null ? p.textDim : c,
                fontSize: 10.5,
                fontFamily: 'monospace',
                fontWeight: color == null && v >= 50
                    ? FontWeight.w600
                    : FontWeight.w400,
              ),
            ),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: BlockBar(
              fraction: (v / 100).clamp(0, 1),
              color: c,
              blocks: 10,
              height: 6,
              dark: p.dark,
            ),
          ),
        ],
      ),
    );
  }

  Widget _cell(
    String text,
    double width,
    Color color, {
    int flex = 0,
    bool bold = false,
  }) {
    final w = Text(
      text,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        color: color,
        fontSize: 10.5,
        fontFamily: 'monospace',
        fontWeight: bold ? FontWeight.w600 : FontWeight.w400,
      ),
    );
    return flex > 0
        ? Expanded(flex: flex, child: w)
        : SizedBox(width: width, child: w);
  }
}
