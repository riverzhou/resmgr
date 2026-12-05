import 'package:flutter_test/flutter_test.dart';
import 'package:resmgr/core/tray/tray_icon.dart';

// 与渲染器同公式的布局常量（size=32）。
const _s = TrayIconRenderer.defaultSize;
const _margin = 4; // (32*0.12).round()
const _barW = _s - _margin * 2; // 24
const _iy0 = _margin + 1; // 内部轨道顶行
const _iy1 = _s - _margin - 2; // 内部轨道底行
const _edgeA = 0xFF; // 外缘不透明

void main() {
  group('TrayIconRenderer', () {
    int alphaAt(List<int> buf, int x, int y) => buf[y * _s * 4 + x * 4 + 3];

    // RGBA 内存序（渲染器 put 顺序 r,g,b,a）。
    (int, int, int) rgbAt(List<int> buf, int x, int y) {
      final o = y * _s * 4 + x * 4;
      return (buf[o], buf[o + 1], buf[o + 2]);
    }

    test('输出尺寸正确', () {
      final r = TrayIconRenderer();
      expect(r.render(value: 10, colorIndex: 0).length, _s * _s * 4);
    });

    test('满水位：底行实色、整柱无轨道', () {
      final buf = List<int>.from(
        TrayIconRenderer().render(value: 100, colorIndex: 0),
      );
      final cx = _margin + _barW ~/ 2;
      expect(alphaAt(buf, cx, _iy1), 0xFF);
      expect(alphaAt(buf, cx, _iy0), 0xFF);
      expect(alphaAt(buf, cx, _margin), _edgeA); // 顶外缘
      expect(alphaAt(buf, _margin, cx), _edgeA); // 左外缘
    });

    test('空水位：整柱轨道', () {
      final buf = List<int>.from(
        TrayIconRenderer().render(value: 0, colorIndex: 2),
      );
      final cx = _margin + _barW ~/ 2;
      for (var y = _iy0; y <= _iy1; y++) {
        expect(alphaAt(buf, cx, y), 0xFF); // 实底网格背景
      }
    });

    test('半水位：下半实色上半轨道', () {
      final buf = List<int>.from(
        TrayIconRenderer().render(value: 50, colorIndex: 1),
      );
      final cx = _margin + _barW ~/ 2;
      expect(alphaAt(buf, cx, _iy1), 0xFF);
      expect(alphaAt(buf, cx, _iy0 + 1), 0xFF); // 网格背景
    });

    test('水位实色与 seriesColors 一致且三指标可区分', () {
      // +1 避开网格列（网格每 4px 一条），取纯实色像素。
      final cx = _margin + _barW ~/ 2 + 1;
      for (var idx = 0; idx < 3; idx++) {
        final buf = List<int>.from(
          TrayIconRenderer().render(value: 100, colorIndex: idx),
        );
        expect(rgbAt(buf, cx, _iy1), TrayIconRenderer.seriesColors[idx]);
      }
      (int, int, int) at(int idx) => rgbAt(
        List<int>.from(TrayIconRenderer().render(value: 100, colorIndex: idx)),
        cx,
        _iy1,
      );
      final a = at(0), b = at(1), c = at(2);
      // 三色互异，托盘上可肉眼区分指标。
      expect(a, isNot(b));
      expect(a, isNot(c));
      expect(b, isNot(c));
    });

    test('水位顶格提亮、其下实色、其上为轨道灰底', () {
      final cx = _margin + _barW ~/ 2 + 1;
      final base = TrayIconRenderer.seriesColors[0];
      final buf = List<int>.from(
        TrayIconRenderer().render(value: 50, colorIndex: 0),
      );
      final innerH = _iy1 - _iy0 + 1;
      final filled = (innerH * 50 / 100).round();
      final topY = _iy1 - filled + 1; // 水位顶一格
      expect(rgbAt(buf, cx, _iy1), base); // 底格实色
      final top = rgbAt(buf, cx, topY);
      // 顶格提亮：三通道均高于实色。
      expect(top.$1, greaterThan(base.$1));
      expect(top.$2, greaterThan(base.$2));
      expect(top.$3, greaterThan(base.$3));
      // 水位之上是轨道深底（灰阶），不得出现指标色。
      final above = rgbAt(buf, cx, topY - 1);
      expect(above.$1, above.$2);
      expect(above.$2, above.$3);
      expect(above.$1, lessThanOrEqualTo(0x3A));
    });

    test('空水位内部全为灰阶轨道，无指标色混入', () {
      final cx = _margin + _barW ~/ 2 + 1;
      final buf = List<int>.from(
        TrayIconRenderer().render(value: 0, colorIndex: 1),
      );
      for (var y = _iy0; y <= _iy1; y++) {
        final (r, g, b) = rgbAt(buf, cx, y);
        // 轨道为 tile 0x24 / grid 0x3A 灰阶：三通道相等且不超过 grid。
        expect(r, g);
        expect(g, b);
        expect(r, lessThanOrEqualTo(0x3A));
      }
    });

    test('越界与 NaN 安全 clamp', () {
      final r = TrayIconRenderer();
      expect(r.render(value: -5, colorIndex: 0).length, _s * _s * 4);
      expect(r.render(value: 130, colorIndex: 2).length, _s * _s * 4);
      expect(r.render(value: double.nan, colorIndex: 1).length, _s * _s * 4);
    });
  });
}
