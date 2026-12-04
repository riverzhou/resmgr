/// 数值格式化小工具（UI 层共用）。
library;

String formatBytes(int? bytes) {
  if (bytes == null) return '?';
  const units = ['B', 'KiB', 'MiB', 'GiB', 'TiB', 'PiB'];
  var v = bytes.toDouble();
  var i = 0;
  while (v >= 1024 && i < units.length - 1) {
    v /= 1024;
    i++;
  }
  return '${v.toStringAsFixed(i == 0 ? 0 : 1)} ${units[i]}';
}

String formatBps(double bps) => '${formatBytes(bps.round())}/s';

String formatPct(double pct, [int digits = 1]) => '${pct.toStringAsFixed(digits)}%';

String formatFreq(double? mhz) {
  if (mhz == null) return '?';
  if (mhz >= 1000) return '${(mhz / 1000).toStringAsFixed(2)} GHz';
  return '${mhz.toStringAsFixed(0)} MHz';
}

String formatTemp(double? c) => c == null ? '?' : '${c.toStringAsFixed(0)}°C';

String formatUptime(Duration d) {
  final days = d.inDays;
  final h = d.inHours % 24;
  final m = d.inMinutes % 60;
  final s = d.inSeconds % 60;
  if (days > 0) return '${days}d ${h}h ${m}m';
  if (h > 0) return '${h}h ${m}m ${s}s';
  return '${m}m ${s}s';
}