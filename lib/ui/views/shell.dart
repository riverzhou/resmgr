import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/metrics/models.dart';
import '../state/app_state.dart';
import '../theme/palette.dart';
import '../widgets/ambient.dart';
import 'overview_view.dart';
import 'processes_view.dart';
import 'settings_view.dart';

/// 应用外壳：页签导航（中段系统信息 + 右侧告警/暂停/电池/设置图标）、内容区。
///
/// 原顶栏文本行与底部状态栏均按用户反馈移除：页签行中段空白以
/// 「主机 · CPU · 时钟」细字填充（不浪费空间），降级告警收为页签行图标。
class ResmgrShell extends StatelessWidget {
  const ResmgrShell({super.key, required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    final palette = state.palette;
    final snap = state.latest;

    return Scaffold(
      body: Stack(
        children: [
          Positioned.fill(child: AmbientBackground(palette: palette)),
          // 流式画布：直接铺满窗口，不做等比缩放留白
          // （FittedBox 缩放会在非 16:9 窗口两侧/上下留下空带）。
          Column(
            children: [
              _TabBar(
                palette: palette,
                state: state,
                snap: snap,
                battery: snap?.battery,
              ),
              Expanded(
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 220),
                  switchInCurve: Curves.easeOut,
                  // 默认居中会让内容短时上下留白，这里顶对齐
                  layoutBuilder: (current, previous) => Stack(
                    alignment: Alignment.topCenter,
                    children: [...previous, ?current],
                  ),
                  child: switch (state.viewIndex) {
                    1 => ProcessesView(key: const ValueKey(1), state: state),
                    _ => OverviewView(key: const ValueKey(0), state: state),
                  },
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 页签行右侧图标方块按钮（方角、与盒壳边框同族）。
class _IconSquare extends StatelessWidget {
  const _IconSquare({
    required this.palette,
    required this.icon,
    required this.onTap,
    this.tooltip = '',
    this.color,
  });

  final ResmgrPalette palette;
  final IconData icon;
  final VoidCallback onTap;
  final String tooltip;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Tooltip(
        message: tooltip,
        child: Container(
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(
            color: palette.surface,
            border: Border.all(color: palette.border),
            borderRadius: BorderRadius.zero,
          ),
          child: Icon(icon, size: 16, color: color ?? palette.textDim),
        ),
      ),
    );
  }
}

/// 电池状态图标（笔记本才有）；电量/状态放在 tooltip。
class _BatteryIcon extends StatelessWidget {
  const _BatteryIcon({required this.palette, required this.battery});

  final ResmgrPalette palette;
  final BatteryStat battery;

  @override
  Widget build(BuildContext context) {
    final p = battery.percent;
    final color = battery.charging
        ? palette.ok
        : p <= 20
        ? palette.danger
        : p <= 40
        ? palette.warn
        : palette.textDim;
    final icon = battery.charging
        ? Icons.battery_charging_full_rounded
        : p >= 75
        ? Icons.battery_full_rounded
        : p >= 40
        ? Icons.battery_std_rounded
        : Icons.battery_alert_rounded;
    final hint =
        '${battery.status ?? ''} '
        '${battery.timeToEmptyHours == null ? '' : ' · 余 ${battery.timeToEmptyHours!.toStringAsFixed(1)}h'}'
        '${battery.timeToFullHours == null ? '' : ' · 充满 ${battery.timeToFullHours!.toStringAsFixed(1)}h'}';
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: Tooltip(
        message: '$p% ${hint.trim()}',
        child: Icon(icon, size: 18, color: color),
      ),
    );
  }
}

class _TabBar extends StatelessWidget {
  const _TabBar({
    required this.palette,
    required this.state,
    this.snap,
    this.battery,
  });

  final ResmgrPalette palette;
  final AppState state;
  final Snapshot? snap;
  final BatteryStat? battery;

  static const _tabs = [
    (Icons.dashboard_rounded, '总览'),
    (Icons.memory_rounded, '进程'),
  ];

  @override
  Widget build(BuildContext context) {
    final p = palette;
    // 页签行中段：主机 · CPU · 时钟（填充原顶栏文本行移除后的空带）。
    // 时钟独立 1s 定时器驱动（暂停采样时仍走时），不搭快照推送节奏。
    final info = snap?.info;
    final cpuName = info?.cpuName;
    final parts = <String>[
      if (info?.hostname != null) info!.hostname,
      if (cpuName != null && cpuName.isNotEmpty)
        cpuName.length > 46 ? cpuName.substring(0, 46) : cpuName,
    ];
    return SizedBox(
      height: 30,
      child: Padding(
        padding: const EdgeInsets.only(right: 10),
        child: Row(
          children: [
            for (var i = 0; i < _tabs.length; i++)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: GestureDetector(
                  onTap: () => state.setView(i),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      gradient: state.viewIndex == i
                          ? LinearGradient(
                              colors: [
                                palette.accent.withValues(alpha: 0.22),
                                palette.accent2.withValues(alpha: 0.16),
                              ],
                            )
                          : null,
                      borderRadius: BorderRadius.zero,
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
                          size: 16,
                          color: state.viewIndex == i
                              ? palette.accent
                              : palette.textDim,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          _tabs[i].$2,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontFamily: 'monospace',
                            color: state.viewIndex == i
                                ? palette.text
                                : palette.textDim,
                            fontWeight: state.viewIndex == i
                                ? FontWeight.w600
                                : FontWeight.w400,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            // 中段信息带：细字、可省略，不抢视觉
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(left: 18),
                child: Row(
                  children: [
                    if (parts.isNotEmpty)
                      Flexible(
                        child: Text(
                          parts.join('  ·  '),
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: p.textDim,
                            fontSize: 11,
                            fontFamily: 'monospace',
                          ),
                        ),
                      ),
                    if (parts.isNotEmpty)
                      Text(
                        '  ·  ',
                        style: TextStyle(
                          color: p.textDim,
                          fontSize: 11,
                          fontFamily: 'monospace',
                        ),
                      ),
                    _ClockText(palette: p),
                  ],
                ),
              ),
            ),
            // 右侧功能图标：降级告警 / 电池（笔记本）/ 暂停 / 设置弹窗
            if (state.service.lastErrors.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(right: 10),
                child: Tooltip(
                  message: state.service.lastErrors.entries
                      .map((e) => '${e.key}: ${e.value}')
                      .join('\n'),
                  child: Icon(
                    Icons.warning_amber_rounded,
                    size: 15,
                    color: p.warn,
                  ),
                ),
              ),
            if (battery != null) _BatteryIcon(palette: p, battery: battery!),
            _IconSquare(
              palette: p,
              icon: state.paused
                  ? Icons.play_arrow_rounded
                  : Icons.pause_rounded,
              tooltip: state.paused ? '恢复采样' : '暂停采样',
              color: state.paused ? p.warn : null,
              onTap: state.togglePaused,
            ),
            const SizedBox(width: 6),
            _IconSquare(
              palette: p,
              icon: Icons.settings_rounded,
              tooltip: '设置',
              onTap: () => showSettingsDialog(context, state),
            ),
          ],
        ),
      ),
    );
  }
}

/// 页签行时钟：独立 1s 定时器自刷新（与快照推送/暂停状态解耦）。
class _ClockText extends StatefulWidget {
  const _ClockText({required this.palette});

  final ResmgrPalette palette;

  @override
  State<_ClockText> createState() => _ClockTextState();
}

class _ClockTextState extends State<_ClockText> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final text =
        '${now.hour.toString().padLeft(2, '0')}:'
        '${now.minute.toString().padLeft(2, '0')}:'
        '${now.second.toString().padLeft(2, '0')}';
    return Text(
      text,
      style: TextStyle(
        color: widget.palette.textDim,
        fontSize: 11,
        fontFamily: 'monospace',
      ),
    );
  }
}
