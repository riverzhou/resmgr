import 'dart:convert';
import 'dart:io';

/// 设置持久化：纯 dart:io JSON 文件（不引入 shared_preferences 等插件）。
/// Windows: %APPDATA%\resmgr\settings.json；其他: ~/.config/resmgr/settings.json
class SettingsStore {
  const SettingsStore();

  static Future<File> _file() async {
    late final Directory dir;
    if (Platform.isWindows) {
      final appData = Platform.environment['APPDATA'] ?? '.';
      dir = Directory('$appData\\resmgr');
    } else {
      final home = Platform.environment['HOME'] ?? '.';
      dir = Directory('$home/.config/resmgr');
    }
    if (!dir.existsSync()) {
      dir.createSync(recursive: true);
    }
    return File('${dir.path}${Platform.pathSeparator}settings.json');
  }

  /// 读取设置；文件缺失/损坏时返回空 map。
  static Future<Map<String, dynamic>> load() async {
    try {
      final f = await _file();
      if (!f.existsSync()) return const {};
      final decoded = jsonDecode(await f.readAsString());
      return decoded is Map<String, dynamic> ? decoded : const {};
    } catch (_) {
      return const {};
    }
  }

  static Future<void> save(Map<String, dynamic> values) async {
    try {
      final f = await _file();
      await f.writeAsString(jsonEncode(values));
    } catch (_) {
      // 持久化失败不影响运行
    }
  }
}
