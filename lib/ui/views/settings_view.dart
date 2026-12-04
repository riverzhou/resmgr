import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../state/app_state.dart';
import '../theme/palette.dart';

const _boxNames = {
  'cpu': 'CPU',
  'gpu': 'GPU',
  'mem': '内存',
  'disk': '磁盘',
  'net': '网络',
  'proc': '进程',
};

/// 设置页：主题、采样频率、进程视图偏好、总览盒布局、关于。
class SettingsView extends StatelessWidget {
  const SettingsView({super.key, required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    final p = ResmgrPalette.all[state.paletteIndex.clamp(0, ResmgrPalette.all.length - 1)];
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _Section(palette: p, title: '配色方案', child: _PaletteGrid(palette: p, state: state)),
        const SizedBox(height: 14),
        _Section(
          palette: p,
          title: '采样频率',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('总览/性能曲线刷新', style: TextStyle(color: p.textDim, fontSize: 12)),
              const SizedBox(height: 6),
              _ChipGroup(
                palette: p,
                options: const [(500.0, '0.5s'), (1000.0, '1s'), (2000.0, '2s'), (5000.0, '5s')],
                value: state.tickMs,
                onChanged: state.setTickMs,
              ),
              const SizedBox(height: 12),
              Text('进程列表刷新', style: TextStyle(color: p.textDim, fontSize: 12)),
              const SizedBox(height: 6),
              _ChipGroup(
                palette: p,
                options: const [(1000.0, '1s'), (2000.0, '2s'), (3000.0, '3s'), (5000.0, '5s'), (10000.0, '10s')],
                value: state.procTickMs,
                onChanged: state.setProcTickMs,
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        _Section(
          palette: p,
          title: '进程视图',
          child: Row(
            children: [
              _Toggle(
                palette: p,
                label: '树视图',
                active: state.treeMode,
                onTap: state.toggleTree,
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        _Section(
          palette: p,
          title: '图形风格',
          child: _ChipGroup(
            palette: p,
            options: const [(0.0, '面积'), (1.0, '线'), (2.0, '柱')],
            value: state.graphStyle.toDouble(),
            onChanged: (v) => state.setGraphStyle(v.round()),
          ),
        ),
        const SizedBox(height: 14),
        _Section(
          palette: p,
          title: '总览盒（布局预设）',
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final key in AppState.allBoxes)
                _Toggle(
                  palette: p,
                  label: _boxNames[key] ?? key,
                  active: !state.isBoxHidden(key),
                  onTap: () => state.toggleBox(key),
                ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        _Section(
          palette: p,
          title: '关于',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'resmgr 1.0.0 · 纯 Flutter 跨平台资源/任务管理器',
                style: TextStyle(color: p.text, fontSize: 13),
              ),
              const SizedBox(height: 6),
              Text(
                '${Platform.operatingSystem} · ${Platform.localHostname}'
                ' · 采集方式: dart:io（伪文件/系统命令）',
                style: TextStyle(color: p.textDim, fontSize: 12),
              ),
              const SizedBox(height: 6),
              Text(
                '设置保存于: ${_settingsHint()}',
                style: TextStyle(color: p.textDim, fontSize: 12),
              ),
            ],
          ),
        ),
      ],
    );
  }

  static String _settingsHint() {
    if (Platform.isWindows) {
      final appData = Platform.environment['APPDATA'] ?? '';
      return '$appData\\resmgr\\settings.json';
    }
    final home = Platform.environment['HOME'] ?? '';
    return '$home/.config/resmgr/settings.json';
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.palette, required this.title, required this.child});

  final ResmgrPalette palette;
  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [palette.surface, palette.surfaceAlt],
        ),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: palette.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: TextStyle(
              color: palette.textDim,
              fontSize: 11,
              letterSpacing: 1.4,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 10),
          child,
        ],
      ),
    );
  }
}

class _PaletteGrid extends StatelessWidget {
  const _PaletteGrid({required this.palette, required this.state});

  final ResmgrPalette palette;
  final AppState state;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 10,
      runSpacing: 10,
      children: [
        for (var i = 0; i < ResmgrPalette.all.length; i++)
          GestureDetector(
            onTap: () => state.setPaletteIndex(i),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              width: 96,
              padding: const EdgeInsets.symmetric(vertical: 10),
              decoration: BoxDecoration(
                color: palette.text.withValues(alpha: 0.04),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: state.paletteIndex == i
                      ? palette.accent
                      : palette.border,
                  width: state.paletteIndex == i ? 1.4 : 1,
                ),
              ),
              child: Column(
                children: [
                  Container(
                    width: 22,
                    height: 22,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [ResmgrPalette.all[i].accent, ResmgrPalette.all[i].accent2],
                      ),
                      shape: BoxShape.circle,
                      boxShadow: [
                        BoxShadow(
                          color: ResmgrPalette.all[i].accent.withValues(alpha: 0.5),
                          blurRadius: 8,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 7),
                  Text(
                    ResmgrPalette.all[i].name,
                    style: TextStyle(
                      fontSize: 11.5,
                      color: state.paletteIndex == i ? palette.text : palette.textDim,
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _ChipGroup extends StatelessWidget {
  const _ChipGroup({
    required this.palette,
    required this.options,
    required this.value,
    required this.onChanged,
  });

  final ResmgrPalette palette;
  final List<(double, String)> options;
  final double value;
  final void Function(double) onChanged;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8,
      children: [
        for (final o in options)
          GestureDetector(
            onTap: () => onChanged(o.$1),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: value == o.$1
                    ? palette.accent.withValues(alpha: 0.18)
                    : palette.text.withValues(alpha: 0.05),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: value == o.$1 ? palette.accent.withValues(alpha: 0.6) : palette.border,
                ),
              ),
              child: Text(
                o.$2,
                style: TextStyle(
                  fontSize: 12,
                  fontFamily: 'monospace',
                  color: value == o.$1 ? palette.text : palette.textDim,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _Toggle extends StatelessWidget {
  const _Toggle({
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
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: active ? palette.accent.withValues(alpha: 0.16) : palette.text.withValues(alpha: 0.05),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: active ? palette.accent.withValues(alpha: 0.5) : palette.border,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              active ? Icons.check_rounded : Icons.remove_rounded,
              size: 14,
              color: active ? palette.accent : palette.textDim,
            ),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(fontSize: 12, color: active ? palette.text : palette.textDim),
            ),
          ],
        ),
      ),
    );
  }
}