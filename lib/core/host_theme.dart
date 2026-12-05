import 'dart:io';

import 'util/shell.dart';

/// 桌面（操作系统级）明暗主题。
enum HostTheme { dark, light }

/// 桌面主题探测：纯 dart:io 调用系统自带工具，不引入平台通道。
///
/// - Windows：注册表 `AppsUseLightTheme`（0 = 深色，1 = 浅色）；
/// - macOS：`defaults read -g AppleInterfaceStyle`（键不存在 = 浅色）；
/// - Linux：GNOME `gsettings color-scheme`，回退看 gtk-theme 名称。
///
/// 无法探测（工具缺失/非桌面环境）返回 null，由调用方回退深色。
class HostThemeDetector {
  const HostThemeDetector();

  static const Shell _shell = Shell();

  Future<HostTheme?> detect() async {
    if (Platform.isWindows) return _detectWindows();
    if (Platform.isMacOS) return _detectMacos();
    if (Platform.isLinux) return _detectLinux();
    return null;
  }

  Future<HostTheme?> _detectWindows() async {
    final out = await _shell.run('reg', [
      'query',
      r'HKCU\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize',
      '/v',
      'AppsUseLightTheme',
    ]);
    if (out == null) return null;
    final m = RegExp(
      r'AppsUseLightTheme\s+REG_DWORD\s+0x([01])',
      caseSensitive: false,
    ).firstMatch(out);
    if (m == null) return null;
    return m.group(1) == '1' ? HostTheme.light : HostTheme.dark;
  }

  Future<HostTheme?> _detectMacos() async {
    try {
      // AppleInterfaceStyle 仅在深色模式存在；浅色时命令以非零退出。
      final r = await const Shell().runResult('defaults', [
        'read',
        '-g',
        'AppleInterfaceStyle',
      ], timeout: const Duration(seconds: 4));
      if (r == null) return null;
      if (r.exitCode != 0) return HostTheme.light;
      final style = (r.stdout as String).trim();
      return style.toLowerCase() == 'dark' ? HostTheme.dark : HostTheme.light;
    } catch (_) {
      return null;
    }
  }

  Future<HostTheme?> _detectLinux() async {
    // GNOME 42+：color-scheme = 'prefer-dark' / 'prefer-light' / 'default'
    final scheme = await _shell.run('gsettings', [
      'get',
      'org.gnome.desktop.interface',
      'color-scheme',
    ]);
    if (scheme != null) {
      if (scheme.contains('prefer-dark')) return HostTheme.dark;
      if (scheme.contains('prefer-light')) return HostTheme.light;
    }
    // 旧环境回退：主题名含 "dark" 视为深色。
    final theme = await _shell.run('gsettings', [
      'get',
      'org.gnome.desktop.interface',
      'gtk-theme',
    ]);
    if (theme == null && scheme == null) return null;
    if (theme != null && theme.toLowerCase().contains('dark')) {
      return HostTheme.dark;
    }
    return HostTheme.light;
  }
}
