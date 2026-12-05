import 'dart:async';
import 'dart:io';

/// 纯 dart:io 的外部命令执行封装。
///
/// resmgr 约定不引入原生平台通道：所有系统指标采集通过读取 OS 伪文件
/// （/proc、/sys）或调用标准系统工具（powershell / top / ps / iostat ...）完成。
/// 任何失败都返回 null，由上层优雅降级。
class Shell {
  const Shell();

  /// 执行命令并返回 ProcessResult（含退出码）；超时/异常返回 null。
  ///
  /// 超时主动 kill 进程（Future.timeout 只让 Future 完成、不终止子进程，
  /// 挂起的 nvidia-smi/wmic/tasklist 会逐次泄漏孤儿进程）。
  Future<ProcessResult?> runResult(
    String exe,
    List<String> args, {
    Duration timeout = const Duration(seconds: 8),
  }) async {
    try {
      final proc = await Process.start(exe, args);
      final outBuf = <int>[];
      final stdoutDone = proc.stdout.listen(outBuf.addAll).asFuture<void>();
      // stderr 排空，避免缓冲区写满阻塞子进程。
      final stderrDone = proc.stderr.drain<void>();
      final int code;
      try {
        code = await proc.exitCode.timeout(timeout);
      } on TimeoutException {
        proc.kill(ProcessSignal.sigkill);
        await stderrDone;
        return null;
      }
      await stdoutDone;
      await stderrDone;
      return ProcessResult(proc.pid, code, systemEncoding.decode(outBuf), '');
    } catch (_) {
      return null;
    }
  }

  /// 执行命令并返回 stdout（exitCode != 0 或异常时返回 null）。
  Future<String?> run(
    String exe,
    List<String> args, {
    Duration timeout = const Duration(seconds: 8),
  }) async {
    final r = await runResult(exe, args, timeout: timeout);
    if (r == null || r.exitCode != 0) return null;
    return r.stdout as String;
  }

  /// 执行命令并按行返回 stdout。
  Future<List<String>> lines(
    String exe,
    List<String> args, {
    Duration timeout = const Duration(seconds: 8),
  }) async {
    final out = await run(exe, args, timeout: timeout);
    if (out == null) return const [];
    return out
        .split('\n')
        .map((l) => l.trimRight())
        .where((l) => l.isNotEmpty)
        .toList();
  }
}
