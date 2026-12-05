import 'package:flutter_test/flutter_test.dart';

import 'package:resmgr/core/metrics/collectors/linux_collector.dart'
    show linuxKeepOperState;
import 'package:resmgr/core/metrics/collectors/macos_collector.dart'
    show parseIfconfigActive;
import 'package:resmgr/core/metrics/collectors/win_sys.dart'
    show splitWmicCsvLine, winNetKeepStatus;

/// 网卡展示过滤纯函数回归：三端"仅启用/已连接网卡"口径。
void main() {
  group('Windows winNetKeepStatus', () {
    test('缓存非空：仅 Connected(2) 保留', () {
      expect(winNetKeepStatus(2, false), isTrue);
      // 断开/硬件不存在/硬件禁用/媒体断开/认证中/无 WMI 行均隐藏。
      for (final st in [0, 1, 3, 4, 5, 6, 7, 8, 10, null]) {
        expect(winNetKeepStatus(st, false), isFalse, reason: 'st=$st');
      }
    });
    test('缓存全空（wmic 缺失）降级放行全部', () {
      expect(winNetKeepStatus(2, true), isTrue);
      expect(winNetKeepStatus(null, true), isTrue);
      expect(winNetKeepStatus(5, true), isTrue);
    });
  });

  group('macOS parseIfconfigActive', () {
    test('RUNNING 标志或 status: active 计入', () {
      final set = parseIfconfigActive([
        'lo0: flags=8049<UP,LOOPBACK,RUNNING,MULTICAST> mtu 16384',
        '\tinet 127.0.0.1 -> 127.0.0.1 netmask 0xff000000',
        'en0: flags=8863<UP,BROADCAST,SMART,RUNNING,SIMPLEX,MULTICAST> mtu 1500',
        '\tstatus: active',
        '\tmedia: Ethernet autoselect (1000baseT <full-duplex>)',
        'en1: flags=8963<UP,BROADCAST,SMART,RUNSSIMPLEX,MULTICAST> mtu 1500',
        '\tstatus: inactive',
        'bridge0: flags=8843<UP,BROADCAST,RUNNING?> mtu 1500',
      ])!;
      // en0：RUNNING+active → 计入；en1：无 RUNNING 且 inactive → 排除；
      // bridge0：flags 串无独立 RUNNING 令牌 → 排除。
      expect(set, contains('en0'));
      expect(set.contains('en1'), isFalse);
      expect(set.contains('bridge0'), isFalse);
    });
    test('空输出（命令失败）返回 null 降级不过滤', () {
      expect(parseIfconfigActive([]), isNull);
    });
  });

  group('Windows splitWmicCsvLine', () {
    test('普通行按逗号切分', () {
      expect(splitWmicCsvLine('NUCI9,{F7EB-AB},Bluetooth PAN,0'), [
        'NUCI9',
        '{F7EB-AB}',
        'Bluetooth PAN',
        '0',
      ]);
    });
    test('含逗号字段加引号：引号内不切分且剥离包裹引号', () {
      expect(splitWmicCsvLine('NUCI9,"{GUID-1}","Name, Inc.",2'), [
        'NUCI9',
        '{GUID-1}',
        'Name, Inc.',
        '2',
      ]);
    });
    test('空字段保留占位（列位对齐）', () {
      expect(splitWmicCsvLine('NUCI9,,WAN Miniport (IP),'), [
        'NUCI9',
        '',
        'WAN Miniport (IP)',
        '',
      ]);
    });
  });

  group('Linux linuxKeepOperState', () {
    test('up/dormant/unknown 保留，down/lowerlayerdown 隐藏', () {
      expect(linuxKeepOperState('up'), isTrue);
      expect(linuxKeepOperState('dormant'), isTrue);
      expect(linuxKeepOperState('unknown'), isTrue);
      expect(linuxKeepOperState('down'), isFalse);
      expect(linuxKeepOperState('lowerlayerdown'), isFalse);
    });
  });
}
