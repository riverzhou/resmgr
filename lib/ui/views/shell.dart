import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/metrics/models.dart';
import '../state/app_state.dart';
import '../theme/palette.dart';
import '../util/format.dart';
import '../widgets/ambient.dart';
import '../widgets/graph.dart';
import 'overview_view.dart';
import 'performance_view.dart';
import 'processes_view.dart';
import 'settings_view.dart';

/// 应用外壳：顶栏（时钟/暂停/主题）、页签导航、内容区、底部状态栏。
class ResmgrShell extends StatefulWidget {
  const ResmgrShell({super.key, required this.state});

  final AppState state;

  @override
  State<ResmgrShell> createState() => _ResmgrShellState();
}

class _ResmgrShellState extends State<ResmgrShell> {
  late final Timer _clock;
  DateTime _now = DateTime.now();

  @override
  void initState() {
    super.initState();
    _clock = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() => _now = DateTime.now());
    });
  }

  @override
  void dispose() {
    _clock.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final palette = ResmgrPalette.all[state.paletteIndex.clamp(0, ResmgrPalette.all.length - 1)];
    final snap = state.latest;
    final info = snap?.info;

    return Scaffold(
      body: Stack(
        children: [
          Positioned.fill(child: AmbientBackground(palette: palette)),
          Column(
        children: [
          _TopBar(
            palette: palette,
            state: state,
            now: _now,
            infoLine: info == null
                ? 'connecting…'
                : '${info.hostname} · ${info.cpuName}',
            uptime: info?.bootTime == null ? null : _now.difference(info!.bootTime!),
            battery: snap?.battery,
          ),
          _TabBar(palette: palette, state: state),
          Expanded(
            child: GraphStyleScope(
              style: GraphStyle.values[state.graphStyle.clamp(0, GraphStyle.values.length - 1)],
              child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 220),
              switchInCurve: Curves.easeOut,
              // 默认居中会让内容短时上下留白，这里顶对齐
              layoutBuilder: (current, previous) => Stack(
                alignment: Alignment.topCenter,
                children: [
                  ...previous,
                  ?current,
                ],
              ),
              child: switch (state.viewIndex) {
                1 => PerformanceView(key: const ValueKey(1), state: state),
                2 => ProcessesView(key: const ValueKey(2), state: state),
                3 => SettingsView(key: const ValueKey(3), state: state),
                _ => OverviewView(key: const ValueKey(0), state: state),
              },
              ),
            ),
          ),
          _StatusBar(palette: palette, state: state, snap: snap),
        ],
      ),
        ],
      ),
    );
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.palette,
    required this.state,
    required this.now,
    required this.infoLine,
    required this.uptime,
    this.battery,
  });

  final ResmgrPalette palette;
  final AppState state;
  final DateTime now;
  final String infoLine;
  final Duration? uptime;
  final BatteryStat? battery;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 46,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14),
        child: Row(
          children: [
            Container(
              width: 14,
              height: 14,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [palette.accent, palette.accent2],
                ),
                borderRadius: BorderRadius.circular(4),
                boxShadow: [
                  BoxShadow(color: palette.accent.withValues(alpha: 0.5), blurRadius: 8),
                ],
              ),
            ),
            const SizedBox(width: 9),
            const Text(
              'resmgr',
              style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15, letterSpacing: 0.5),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                infoLine,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: palette.textDim, fontSize: 12),
              ),
            ),
            if (battery != null) _BatteryChip(palette: palette, battery: battery!),
            if (uptime != null)
              Padding(
                padding: const EdgeInsets.only(right: 10),
                child: Text(
                  '↑ ${formatUptime(uptime!)}',
                  style: TextStyle(color: palette.textDim, fontSize: 12, fontFamily: 'monospace'),
                ),
              ),
            Text(
              '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}:${now.second.toString().padLeft(2, '0')}',
              style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
            ),
            const SizedBox(width: 10),
            IconButton(
              tooltip: state.paused ? '继续采样' : '暂停采样',
              onPressed: state.togglePaused,
              icon: Icon(
                state.paused ? Icons.play_arrow_rounded : Icons.pause_rounded,
                size: 20,
                color: state.paused ? const Color(0xFFFFC53D) : palette.text,
              ),
            ),
            PopupMenuButton<int>(
              tooltip: '配色方案',
              icon: Icon(Icons.palette_outlined, size: 20, color: palette.text),
              onSelected: state.setPaletteIndex,
              itemBuilder: (context) => [
                for (var i = 0; i < ResmgrPalette.all.length; i++)
                  PopupMenuItem(
                    value: i,
                    child: Row(
                      children: [
                        Container(
                          width: 10,
                          height: 10,
                          decoration: BoxDecoration(
                            color: ResmgrPalette.all[i].accent,
                            borderRadius: BorderRadius.circular(3),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(ResmgrPalette.all[i].name),
                      ],
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// 顶栏电池芯片（笔记本才有）。
class _BatteryChip extends StatelessWidget {
  const _BatteryChip({required this.palette, required this.battery});

  final ResmgrPalette palette;
  final BatteryStat battery;

  @override
  Widget build(BuildContext context) {
    final p = battery.percent;
    final color = battery.charging
        ? const Color(0xFF2ECC8F)
        : p <= 20
            ? const Color(0xFFFF5C5C)
            : p <= 40
                ? const Color(0xFFFFC53D)
                : palette.textDim;
    final icon = battery.charging
        ? Icons.battery_charging_full_rounded
        : p >= 75
            ? Icons.battery_full_rounded
            : p >= 40
                ? Icons.battery_std_rounded
                : Icons.battery_alert_rounded;
    final hint = '${battery.status ?? ''} '
        '${battery.timeToEmptyHours == null ? '' : ' · 余 ${battery.timeToEmptyHours!.toStringAsFixed(1)}h'}'
        '${battery.timeToFullHours == null ? '' : ' · 充满 ${battery.timeToFullHours!.toStringAsFixed(1)}h'}';
    return Padding(
      padding: const EdgeInsets.only(right: 10),
      child: Tooltip(
        message: hint.trim().isEmpty ? '$p%' : hint.trim(),
        child: Row(
          children: [
            Icon(icon, size: 16, color: color),
            const SizedBox(width: 4),
            Text(
              '$p%',
              style: TextStyle(color: color, fontSize: 12, fontFamily: 'monospace'),
            ),
          ],
        ),
      ),
    );
  }
}

class _TabBar extends StatelessWidget {
  const _TabBar({required this.palette, required this.state});

  final ResmgrPalette palette;
  final AppState state;

  static const _tabs = [
    (Icons.dashboard_rounded, '总览'),
    (Icons.insights_rounded, '性能'),
    (Icons.memory_rounded, '进程'),
    (Icons.settings_rounded, '设置'),
  ];

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 40,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Row(
          children: [
            for (var i = 0; i < _tabs.length; i++)
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: GestureDetector(
                  onTap: () => state.setView(i),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                    decoration: BoxDecoration(
                      gradient: state.viewIndex == i
                          ? LinearGradient(colors: [
                              palette.accent.withValues(alpha: 0.22),
                              palette.accent2.withValues(alpha: 0.16),
                            ])
                          : null,
                      borderRadius: BorderRadius.circular(9),
                      border: Border.all(
                        color: state.viewIndex == i
                            ? palette.accent.withValues(alpha: 0.5)
                            : Colors.transparent,
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          _tabs[i].$1,
                          size: 15,
                          color: state.viewIndex == i ? palette.accent : palette.textDim,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          _tabs[i].$2,
                          style: TextStyle(
                            fontSize: 12.5,
                            color: state.viewIndex == i ? palette.text : palette.textDim,
                            fontWeight: state.viewIndex == i ? FontWeight.w600 : FontWeight.w400,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            const Spacer(),
          ],
        ),
      ),
    );
  }
}

class _StatusBar extends StatelessWidget {
  const _StatusBar({required this.palette, required this.state, required this.snap});

  final ResmgrPalette palette;
  final AppState state;
  final dynamic snap;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 26,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14),
        child: Row(
          children: [
            Text(
              '采样 ${state.tickMs.round()}ms · 进程刷新 ${state.procTickMs.round()}ms',
              style: TextStyle(color: palette.textDim, fontSize: 11, fontFamily: 'monospace'),
            ),
            const SizedBox(width: 14),
            Text(
              '进程 ${snap?.procs?.length ?? 0}',
              style: TextStyle(color: palette.textDim, fontSize: 11, fontFamily: 'monospace'),
            ),
            const Spacer(),
            if (state.service.lastErrors.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(right: 10),
                child: Tooltip(
                  message: state.service.lastErrors.entries
                      .map((e) => '${e.key}: ${e.value}')
                      .join('\n'),
                  child: Row(
                    children: [
                      Icon(
                        Icons.warning_amber_rounded,
                        size: 14,
                        color: const Color(0xFFFFC53D),
                      ),
                      const SizedBox(width: 4),
                      Text(
                        '${state.service.lastErrors.length} 源降级',
                        style: const TextStyle(
                          color: Color(0xFFFFC53D),
                          fontSize: 11,
                          fontFamily: 'monospace',
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            Text(
              state.paused ? '已暂停' : '运行中',
              style: TextStyle(
                color: state.paused ? const Color(0xFFFFC53D) : palette.textDim,
                fontSize: 11,
                fontFamily: 'monospace',
              ),
            ),
          ],
        ),
      ),
    );
  }
}

