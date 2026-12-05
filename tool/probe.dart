// 无头采集探针：验证当前平台采集器输出（dart run tool/probe.dart）。
import 'dart:io';

import 'package:resmgr/core/metrics/collector.dart';

Future<void> main() async {
  final c = createCollector();
  Future<void> dump(String tag) async {
    stdout.writeln('===== $tag =====');
    stdout.writeln('info : ${await _show(() => c.info())}');
    stdout.writeln('cpu  : ${await _show(() => c.cpu())}');
    stdout.writeln('mem  : ${await _show(() => c.mem())}');
    for (final d in await _show(() => c.disks()) ?? const <dynamic>[]) {
      stdout.writeln('disk : $d');
    }
    for (final n in await _show(() => c.nets()) ?? const <dynamic>[]) {
      stdout.writeln('net  : $n');
    }
    for (final g in await _show(() => c.gpus()) ?? const <dynamic>[]) {
      stdout.writeln('gpu  : $g');
    }
    stdout.writeln('bat  : ${await _show(() => c.battery())}');
    final procs = await _show(() => c.procs()) ?? const [];
    stdout.writeln('procs: ${procs.length} 个');
    for (final p
        in (procs.toList()..sort((a, b) => b.cpuPct.compareTo(a.cpuPct))).take(
          8,
        )) {
      stdout.writeln('  $p');
    }
  }

  await dump('first sample');
  await Future<void>.delayed(const Duration(seconds: 3));
  await dump('second sample (deltas)');
}

Future<T?> _show<T>(Future<T> Function() f) async {
  try {
    return await f();
  } catch (e) {
    stdout.writeln('  !! error: $e');
    return null;
  }
}
