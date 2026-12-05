import 'dart:typed_data';

import 'tray_backend.dart';

/// 非 Windows/macOS/Linux 平台的空后端（start 返回 false）。
class _NullTrayBackend implements TrayBackend {
  @override
  Future<bool> start() async => false;
  @override
  Future<void> updateIcon(Uint8List rgba, int width, int height) async {}
  @override
  Future<void> setTooltip(String text) async {}
  @override
  void setOnClick(void Function()? cb) {}
  @override
  Future<void> dispose() async {}
}

/// 平台工厂（不支持的平台返回 null 后端，start 恒 false）。
TrayBackend? createTrayBackendNull(int id) => _NullTrayBackend();
