import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../state/app_state.dart';
import '../theme/palette.dart';
import '../widgets/box_shell.dart';

const _boxNames = {
  'cpu': 'CPU',
  'gpu': 'GPU',
  'mem': '内存',
  'disk': '磁盘',
  'net': '网络',
  'proc': '进程',
};

/// 设置页：主题、采样频率、进程视图偏好、总览盒布局、关于。
///
/// 视觉与总览页统一：各分组使用方角盒壳 [BoxShell]，芯片/开关方角化。
class SettingsView extends StatelessWidget {
  const SettingsView({super.key, required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    final p = state.palette;
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 14),
      children: [
        _Section(
          palette: p,
          title: '主题',
          icon: Icons.palette_rounded,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  for (final (mode, label) in const [
                    (ThemeMode.system, '跟随系统'),
                    (ThemeMode.dark, '深色'),
                    (ThemeMode.light, '浅色'),
                  ])
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: _Toggle(
                        palette: p,
                        label: label,
                        active: state.themeMode == mode,
                        onTap: () => state.setThemeMode(mode),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                state.themeMode == ThemeMode.system
                    ? '跟随桌面主题 · 当前：${p.name}（${p.dark ? '深色' : '浅色'}）'
                    : '当前：${p.name}（${p.dark ? '深色' : '浅色'}）',
                style: TextStyle(color: p.textDim, fontSize: 11.5),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        _Section(
          palette: p,
          title: '采样频率',
          icon: Icons.speed_rounded,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '总览/性能曲线刷新',
                style: TextStyle(color: p.textDim, fontSize: 12),
              ),
              const SizedBox(height: 6),
              _ChipGroup(
                palette: p,
                options: const [
                  (500.0, '0.5s'),
                  (1000.0, '1s'),
                  (2000.0, '2s'),
                  (5000.0, '5s'),
                ],
                value: state.tickMs,
                onChanged: state.setTickMs,
              ),
              const SizedBox(height: 12),
              Text('进程列表刷新', style: TextStyle(color: p.textDim, fontSize: 12)),
              const SizedBox(height: 6),
              _ChipGroup(
                palette: p,
                options: const [
                  (1000.0, '1s'),
                  (2000.0, '2s'),
                  (3000.0, '3s'),
                  (5000.0, '5s'),
                  (10000.0, '10s'),
                ],
                value: state.procTickMs,
                onChanged: state.setProcTickMs,
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        _Section(
          palette: p,
          title: '进程视图',
          icon: Icons.account_tree_rounded,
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
        const SizedBox(height: 10),
        _Section(
          palette: p,
          title: '总览盒（布局预设）',
          icon: Icons.grid_view_rounded,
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
        const SizedBox(height: 10),
        _Section(
          palette: p,
          title: '关于',
          icon: Icons.info_rounded,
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

/// 设置分组盒：复用总览盒壳（方角 + 图标 + 字距标题 + 分隔线）。
class _Section extends StatelessWidget {
  const _Section({
    required this.palette,
    required this.title,
    required this.icon,
    required this.child,
  });

  final ResmgrPalette palette;
  final String title;
  final IconData icon;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return BoxShell(palette: palette, title: title, icon: icon, child: child);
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
                // 方角芯片：与总览 _MiniToggle 一致
                borderRadius: BorderRadius.zero,
                border: Border.all(
                  color: value == o.$1
                      ? palette.accent.withValues(alpha: 0.6)
                      : palette.border,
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
          color: active
              ? palette.accent.withValues(alpha: 0.16)
              : palette.text.withValues(alpha: 0.05),
          // 方角开关：与总览 _MiniToggle 一致
          borderRadius: BorderRadius.zero,
          border: Border.all(
            color: active
                ? palette.accent.withValues(alpha: 0.5)
                : palette.border,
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
              style: TextStyle(
                fontSize: 12,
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

/// 设置弹出窗口：方角面板 + 标题栏 + 关闭按钮，内容即 [SettingsView]。
///
/// 由页签行右侧的设置按钮调用（设置不再占用页签）。
Future<void> showSettingsDialog(BuildContext context, AppState state) {
  return showDialog<void>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.55),
    builder: (context) => ListenableBuilder(
      listenable: state,
      builder: (context, _) => LayoutBuilder(
        builder: (context, c) {
          // palette 在 builder 内读取 + ListenableBuilder 包裹：弹窗开着时
          // 系统主题切换也能活更。
          final p = state.palette;
          final w = (c.maxWidth - 48).clamp(360.0, 880.0);
          final h = (c.maxHeight - 48).clamp(360.0, 780.0);
          return Center(
            child: Material(
              color: p.surface,
              child: Container(
                width: w,
                height: h,
                decoration: BoxDecoration(
                  border: Border.all(color: p.border),
                  borderRadius: BorderRadius.zero,
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.5),
                      blurRadius: 32,
                    ),
                  ],
                ),
                child: Column(
                  children: [
                    // 标题栏
                    SizedBox(
                      height: 40,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        child: Row(
                          children: [
                            Icon(
                              Icons.settings_rounded,
                              size: 16,
                              color: p.accent,
                            ),
                            const SizedBox(width: 8),
                            Text(
                              '设置',
                              style: TextStyle(
                                color: p.text,
                                fontSize: 13.5,
                                letterSpacing: 1.2,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const Spacer(),
                            IconButton(
                              visualDensity: VisualDensity.compact,
                              tooltip: '关闭',
                              onPressed: () => Navigator.pop(context),
                              icon: Icon(
                                Icons.close_rounded,
                                size: 18,
                                color: p.textDim,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    Container(
                      height: 1,
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [
                            p.accent.withValues(alpha: 0.55),
                            p.border.withValues(alpha: 0.9),
                            p.border.withValues(alpha: 0.25),
                          ],
                        ),
                      ),
                    ),
                    Expanded(child: SettingsView(state: state)),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    ),
  );
}
