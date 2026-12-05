// 平台后端运行时分发：dart.library.* 条件不支持按 OS 分支（windows/macos
// 非有效条件名），故统一编译三端实现、按 Platform 分发；各平台 FFI 查找
// 均延迟到调用时，非本平台不会触发。
import 'dart:io';

import 'tray_backend.dart';
import 'tray_backend_linux.dart';
import 'tray_backend_macos.dart';
import 'tray_backend_unsupported.dart';
import 'tray_backend_windows.dart';

/// 当前平台后端工厂；[id]：0=CPU、1=GPU、2=内存。
TrayBackend? createTrayBackend(int id) {
  if (Platform.isWindows) return createTrayBackendWindows(id);
  if (Platform.isMacOS) return createTrayBackendMacos(id);
  if (Platform.isLinux) return createTrayBackendLinux(id);
  return createTrayBackendNull(id);
}
