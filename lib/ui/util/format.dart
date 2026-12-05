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

/// 速率格式化；null/非有限值（采集缺失或异常）返回 '?'，不做假数据。
String formatBps(double? bps) {
  if (bps == null || !bps.isFinite) return '?';
  return '${formatBytes(bps.round())}/s';
}

String formatPct(double pct, [int digits = 1]) =>
    '${pct.toStringAsFixed(digits)}%';

String formatFreq(double? mhz) {
  if (mhz == null) return '?';
  if (mhz >= 1000) return '${(mhz / 1000).toStringAsFixed(2)} GHz';
  return '${mhz.toStringAsFixed(0)} MHz';
}

String formatTemp(double? c) => c == null ? '?' : '${c.toStringAsFixed(0)}°C';
