import 'dart:io';

/// 纯 dart:io 的外部命令执行封装。
///
/// resmgr 约定不引入原生平台通道：所有系统指标采集通过读取 OS 伪文件
/// （/proc、/sys）或调用标准系统工具（powershell / top / ps / iostat ...）完成。
/// 任何失败都返回 null，由上层优雅降级。
class Shell {
  const Shell();

  /// 执行命令并返回 stdout（exitCode != 0 或异常时返回 null）。
  Future<String?> run(
    String exe,
    List<String> args, {
    Duration timeout = const Duration(seconds: 8),
  }) async {
    try {
      final r = await Process.run(exe, args).timeout(timeout);
      if (r.exitCode != 0) return null;
      return r.stdout is String ? r.stdout as String : null;
    } catch (_) {
      return null;
    }
  }

  /// 执行命令并按行返回 stdout。
  Future<List<String>> lines(
    String exe,
    List<String> args, {
    Duration timeout = const Duration(seconds: 8),
  }) async {
    final out = await run(exe, args, timeout: timeout);
    if (out == null) return const [];
    return out.split('\n').map((l) => l.trimRight()).where((l) => l.isNotEmpty).toList();
  }
}