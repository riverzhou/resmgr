import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:resmgr/ui/theme/palette.dart';
import 'package:resmgr/ui/widgets/context_menu.dart';

// Regression test: the material_ui fork's fallback error text style carries a
// pure-yellow double underline (#FFFF00). Any Text outside a Material would
// inherit it. Assert the rendered menu contains no yellow pixels.
void main() {
  testWidgets('menu renders without yellow underline pixels', (tester) async {
    tester.view.physicalSize = const Size(2560, 1440);
    tester.view.devicePixelRatio = 2.25;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(home: Builder(builder: (context) => const SizedBox.expand())),
    );
    final ctx = tester.element(find.byType(SizedBox));
    // ignore: unawaited_futures — the menu stays open until dismissed
    showResmgrContextMenu(
      ctx,
      const Offset(200, 200),
      ResmgrPalette.darkTheme,
      [
        MenuAction(label: '详细信息', icon: Icons.info_rounded, onTap: () {}),
        MenuAction(
          label: '复制 PID',
          icon: Icons.content_copy_rounded,
          onTap: () {},
        ),
        const MenuDivider(),
        MenuAction(
          label: '结束进程',
          icon: Icons.close_rounded,
          danger: true,
          onTap: () {},
        ),
      ],
    );
    await tester.pumpAndSettle();
    final data = await tester.runAsync(() async {
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(const ValueKey('ctx-menu')),
      );
      final image = await boundary.toImage(pixelRatio: 2.25);
      return image.toByteData(format: ui.ImageByteFormat.rawRgba);
    });
    final buf = data!.buffer.asUint8List();
    var yellow = 0;
    for (var i = 0; i < buf.length; i += 4) {
      final r = buf[i], g = buf[i + 1], b = buf[i + 2];
      if (r > 200 && g > 200 && b < 80) yellow++;
    }
    debugPrint('yellow pixels: $yellow');
    expect(yellow, 0, reason: 'menu must not show yellow underline pixels');
    expect(tester.takeException(), isNull);
  });
}
