import 'package:flutter_test/flutter_test.dart';

import 'package:resmgr/ui/state/app_state.dart';
import 'package:resmgr/ui/util/format.dart';

/// 格式化工具与历史环形缓冲的单元测试（纯 Dart，无 widget）。
void main() {
  group('formatBytes', () {
    test('null 返回 ?（不做假数据）', () {
      expect(formatBytes(null), '?');
    });
    test('字节级不缩放', () {
      expect(formatBytes(512), '512 B');
      expect(formatBytes(0), '0 B');
    });
    test('KiB/MiB/GiB 进位与一位小数', () {
      expect(formatBytes(1024), '1.0 KiB');
      expect(formatBytes(1536), '1.5 KiB');
      expect(formatBytes(1024 * 1024), '1.0 MiB');
      expect(formatBytes(1024 * 1024 * 1024), '1.0 GiB');
    });
    test('超大值封顶 PiB 不越界', () {
      expect(formatBytes(1 << 62), contains('PiB'));
    });
  });

  group('formatBps', () {
    test('null/NaN/Infinite 返回 ?', () {
      expect(formatBps(null), '?');
      expect(formatBps(double.nan), '?');
      expect(formatBps(double.infinity), '?');
      expect(formatBps(double.negativeInfinity), '?');
    });
    test('正常值带 /s 后缀', () {
      expect(formatBps(1024), '1.0 KiB/s');
      expect(formatBps(0), '0 B/s');
    });
  });

  group('formatPct / formatFreq / formatTemp', () {
    test('百分比默认一位小数、可指定位数', () {
      expect(formatPct(12.34), '12.3%');
      expect(formatPct(12.34, 0), '12%');
    });
    test('频率 MHz/GHz 分档', () {
      expect(formatFreq(800), '800 MHz');
      expect(formatFreq(3600), '3.60 GHz');
      expect(formatFreq(null), '?');
    });
    test('温度取整带 °C、null 返回 ?', () {
      expect(formatTemp(55.4), '55°C');
      expect(formatTemp(null), '?');
    });
  });

  group('HistoryStore', () {
    test('环形缓冲封顶 cap，最旧样本被丢弃', () {
      final h = HistoryStore();
      for (var i = 0; i < HistoryStore.cap + 50; i++) {
        h.push('k', i.toDouble());
      }
      final l = h.get('k');
      expect(l.length, HistoryStore.cap);
      // 保留的是最近 cap 个：首样本应为 cap+50-cap = 50。
      expect(l.first, 50.0);
      expect(l.last, (HistoryStore.cap + 49).toDouble());
    });
    test('get 返回只读视图：调用方改动抛异常', () {
      final h = HistoryStore();
      h.push('k', 1);
      expect(() => h.get('k').add(2), throwsUnsupportedError);
    });
    test('未知键返回空表', () {
      expect(HistoryStore().get('nope'), isEmpty);
    });
    test('clear 清空全部键', () {
      final h = HistoryStore();
      h.push('a', 1);
      h.push('b', 2);
      h.clear();
      expect(h.get('a'), isEmpty);
      expect(h.get('b'), isEmpty);
    });
  });
}
