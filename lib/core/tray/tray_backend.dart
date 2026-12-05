import 'dart:typed_data';

/// 系统托盘后端接口（三端各自纯 FFI 实现，见条件导入 [createTrayBackend]）。
///
/// 约定：
/// - [updateIcon] 接收 8-bit RGBA、自上而下、行优先的像素缓冲；
/// - 后端负责把像素转成各平台托盘位图（Windows HICON / macOS NSImage /
///   Linux D-Bus pixmap）；
/// - [setOnClick] 左键回调；右键菜单由各后端自行决定（Windows 有，
///   macOS/Linux 盲实现暂不提供）。
abstract class TrayBackend {
  /// 注册托盘项；返回 false 表示不可用（如 Linux 无 SNI watcher）。
  Future<bool> start();

  /// 更新托盘图标像素（width x height，RGBA 自上而下）。
  Future<void> updateIcon(Uint8List rgba, int width, int height);

  /// 更新悬停提示文本。
  Future<void> setTooltip(String text);

  /// 左键点击回调（重复调用覆盖）。
  void setOnClick(void Function()? cb);

  /// 注销并释放资源。
  Future<void> dispose();
}

/// 当前平台后端工厂；不支持的平台返回 null。
/// 由 [tray_create.dart] 条件导入提供实现。
///
/// [id]：0=CPU、1=GPU、2=内存——三个独立托盘项各用一个后端实例。
typedef TrayBackendFactory = TrayBackend? Function(int id);
