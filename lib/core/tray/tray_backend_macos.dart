import 'dart:convert';
import 'dart:ffi';
import 'dart:typed_data';

import 'tray_backend.dart';

// macOS 系统托盘（NSStatusItem 菜单栏状态项）后端：纯 dart:ffi 直调
// Objective-C 运行时 / AppKit，无三方包、无平台通道、无代码生成。
//
// 每个实例对应一个独立 NSStatusItem（工厂参数 id：0=CPU、1=GPU、2=内存）。
// updateIcon 的单指标 RGBA 像素经行序翻转后贴入 NSBitmapImageRep，包进
// NSImage 赋给 statusItem.button.image。关键约定（开发机为 Windows，macOS
// 侧仅能静态检查，正确性按代码检视 + 文档语义保证）：
// - NSBitmapImageRep 像素行序假设为 top-down（第 0 行在顶部，证据见
//   updateIcon 注释；待首台 Mac 实机核对，若倒置改回行翻转）；
// - 所有权：addRepresentation: 会 retain rep、button.image setter 会 retain
//   image，alloc/init 所得 +1 在移交后释放；
// - setOnClick 为空实现（原因见方法内注释）；
// - 假定各方法均在主 isolate（AppKit 主线程）调用；Flutter macOS 桌面端
//   主 isolate 即应用主线程，如改从后台 isolate 调用需自行派发。

const String _kLibObjC = '/usr/lib/libobjc.A.dylib';
const String _kLibAppKit = '/System/Library/Frameworks/AppKit.framework/AppKit';
const String _kLibFoundation =
    '/System/Library/Frameworks/Foundation.framework/Foundation';

// FFI 签名：objc_msgSend 为变参函数，按实际调用声明精确类型；Native 侧用
// IntPtr/Double 等原生类型（仅存在于签名），Dart 侧由 asFunction() 从
// NativeFunction 类型参数自动推断，无需另行声明。

// libobjc：objc_getClass / sel_registerName（C 字符串 -> 类/选择子句柄）。
typedef _GetClassN = NativeFunction<IntPtr Function(Pointer<Void>)>;
typedef _SelRegN = NativeFunction<IntPtr Function(Pointer<Void>)>;

// 进程符号表中的 libc：malloc/free（dart:ffi 不导出分配器，package:ffi 属
// 三方包，故直接绑定 libSystem 这两个符号）。
typedef _MallocN = NativeFunction<Pointer<Void> Function(IntPtr)>;
typedef _FreeN = NativeFunction<Void Function(Pointer<Void>)>;

// objc_msgSend 变体（self/sel/对象句柄均为 IntPtr/int）。
typedef _Send0N = NativeFunction<IntPtr Function(IntPtr, IntPtr)>;
typedef _Send0VN = NativeFunction<Void Function(IntPtr, IntPtr)>;
typedef _Send1PN = NativeFunction<IntPtr Function(IntPtr, IntPtr, IntPtr)>;
typedef _Send1PVN = NativeFunction<Void Function(IntPtr, IntPtr, IntPtr)>;
typedef _Send1DN = NativeFunction<IntPtr Function(IntPtr, IntPtr, Double)>;

// -initWithBitmapDataPlanes:pixelsWide:pixelsHigh:bitsPerSample:
//  samplesPerPixel:hasAlpha:isPlanar:colorSpaceName:bytesPerRow:bitsPerPixel:
// 整型参数（含 BOOL）一律按 64 位传值，规避各架构符号扩展歧义。参数序：
// planes(unsigned char** 单元地址)/宽/高/8 位/4 通道/有 alpha/非 planar/
// 色彩空间名(NSString*)/行距/32bpp。
typedef _SendInitRepN =
    NativeFunction<
      IntPtr Function(
        IntPtr,
        IntPtr,
        IntPtr,
        IntPtr,
        IntPtr,
        IntPtr,
        IntPtr,
        IntPtr,
        IntPtr,
        IntPtr,
        IntPtr,
        IntPtr,
      )
    >;
typedef _SendInitRepD = int Function(
  int,
  int,
  int,
  int,
  int,
  int,
  int,
  int,
  int,
  int,
  int,
  int,
);

/// macOS 托盘后端：一个实例 = 一个 NSStatusItem（单一指标）。
final class _MacOSTrayBackend implements TrayBackend {
  _MacOSTrayBackend(this.metricId);

  /// 本状态项代表的指标：0=CPU、1=GPU、2=内存。
  final int metricId;

  // start() 解析的函数绑定（_started 为真后才可调用）。
  late final int Function(Pointer<Void>) _getClass;
  late final int Function(Pointer<Void>) _selRegisterName;
  late final Pointer<Void> Function(int) _malloc;
  late final void Function(Pointer<Void>) _free;
  late final int Function(int, int) _send0;
  late final void Function(int, int) _send0v;
  late final int Function(int, int, int) _send1p;
  late final void Function(int, int, int) _send1pv;
  late final int Function(int, int, double) _send1d;
  late final _SendInitRepD _sendInitRep;

  // 类句柄（0 = 缺失）。选择子无需判 0：sel_registerName 必 intern 成功。
  int _clsApp = 0, _clsStatusBar = 0, _clsNSImage = 0, _clsBitmapRep = 0;
  int _clsNSString = 0, _clsPool = 0;
  int _selSharedApp = 0, _selSystemStatusBar = 0, _selStatusItemWithLength = 0;
  int _selButton = 0, _selInitBitmapData = 0, _selAddRep = 0, _selSetImage = 0;
  int _selSetToolTip = 0, _selStringUTF8 = 0, _selAlloc = 0, _selInit = 0;
  int _selDrain = 0, _selRemoveItem = 0, _selRelease = 0;

  bool _started = false;
  int _statusBar = 0, _statusItem = 0, _button = 0;
  int _colorSpaceName = 0; // NSString*：NSDeviceRGBColorSpace 符号
  Pointer<Void>? _plane; // 当前像素缓冲（rep 持有引用，替换后才可释放）
  Pointer<Void>? _planeCell; // unsigned char** 单元（与缓冲同生命周期）

  /// UTF-8 C 字符串（调用方负责 [_free]）。
  Pointer<Void> _cString(String s) {
    final b = utf8.encode(s);
    final p = _malloc(b.length + 1);
    final t = p.cast<Uint8>().asTypedList(b.length + 1);
    t.setAll(0, b);
    t[b.length] = 0;
    return p;
  }

  int _class(String name) {
    final p = _cString(name);
    try {
      return _getClass(p);
    } finally {
      _free(p);
    }
  }

  int _selector(String name) {
    final p = _cString(name);
    try {
      return _selRegisterName(p);
    } finally {
      _free(p);
    }
  }

  /// 读库中指向对象的数据符号（如 NSString* 常量）；失败返回 0。
  int _dataSymbolPtr(DynamicLibrary lib, String name) {
    try {
      final p = lib.lookup<NativeFunction<Pointer<Void> Function()>>(name);
      return p.cast<Pointer<Void>>().value.address;
    } catch (_) {
      return 0;
    }
  }

  @override
  Future<bool> start() async {
    if (_started) return true;
    try {
      final objc = DynamicLibrary.open(_kLibObjC);
      final appKit = DynamicLibrary.open(_kLibAppKit);
      DynamicLibrary.open(_kLibFoundation); // NSString/NSAutoreleasePool 所在
      final proc = DynamicLibrary.process(); // malloc/free 经进程符号表

      _getClass = objc.lookup<_GetClassN>('objc_getClass').asFunction();
      _selRegisterName = objc.lookup<_SelRegN>('sel_registerName').asFunction();
      _malloc = proc.lookup<_MallocN>('malloc').asFunction();
      _free = proc.lookup<_FreeN>('free').asFunction();
      _send0 = objc.lookup<_Send0N>('objc_msgSend').asFunction();
      _send0v = objc.lookup<_Send0VN>('objc_msgSend').asFunction();
      _send1p = objc.lookup<_Send1PN>('objc_msgSend').asFunction();
      _send1pv = objc.lookup<_Send1PVN>('objc_msgSend').asFunction();
      _send1d = objc.lookup<_Send1DN>('objc_msgSend').asFunction();
      _sendInitRep = objc.lookup<_SendInitRepN>('objc_msgSend').asFunction();

      _clsApp = _class('NSApplication');
      _clsStatusBar = _class('NSStatusBar');
      _clsNSImage = _class('NSImage');
      _clsBitmapRep = _class('NSBitmapImageRep');
      _clsNSString = _class('NSString');
      _clsPool = _class('NSAutoreleasePool');
      _selSharedApp = _selector('sharedApplication');
      _selSystemStatusBar = _selector('systemStatusBar');
      _selStatusItemWithLength = _selector('statusItemWithLength:');
      _selButton = _selector('button');
      _selInitBitmapData = _selector(
        'initWithBitmapDataPlanes:pixelsWide:'
        'pixelsHigh:bitsPerSample:samplesPerPixel:hasAlpha:isPlanar:'
        'colorSpaceName:bytesPerRow:bitsPerPixel:',
      );
      _selAddRep = _selector('addRepresentation:');
      _selSetImage = _selector('setImage:');
      _selSetToolTip = _selector('setToolTip:');
      _selStringUTF8 = _selector('stringWithUTF8String:');
      _selAlloc = _selector('alloc');
      _selInit = _selector('init');
      _selDrain = _selector('drain');
      _selRemoveItem = _selector('removeStatusItem:');
      _selRelease = _selector('release');
      // 关键类缺失即环境不可用（NSApplication 可缺，仅影响下面初始化调用）。
      if (_clsStatusBar == 0 || _clsNSImage == 0 || _clsBitmapRep == 0) {
        return false;
      }
      if (_clsNSString == 0 || _clsPool == 0) return false;

      // 确保 AppKit 状态栏子系统就绪（Flutter macOS 应用必然已有 NSApp）。
      if (_clsApp != 0 && _selSharedApp != 0) _send0(_clsApp, _selSharedApp);

      // NSDeviceRGBColorSpace：AppKit 导出的 NSString* 全局量（typedef
      // NSColorSpaceName = NSString*）；缺失则无法建 rep，start 失败。
      final cs = _dataSymbolPtr(appKit, 'NSDeviceRGBColorSpace');
      if (cs == 0) return false;
      _colorSpaceName = cs;

      // 状态栏与状态项（statusItemWithLength: 返回 +1，持有至 dispose；
      // 长度取 NSVariableStatusItemLength 文档值 -1，即变宽）。
      final bar = _send0(_clsStatusBar, _selSystemStatusBar);
      if (bar == 0) return false;
      _statusBar = bar;
      _statusItem = _send1d(bar, _selStatusItemWithLength, -1.0);
      if (_statusItem == 0) return false;
      _button = _send0(_statusItem, _selButton);
      if (_button == 0) return false;
      _started = true;
      return true;
    } catch (_) {
      return false; // 任何一步失败都安全退出，不抛出、不崩溃。
    }
  }

  @override
  Future<void> updateIcon(Uint8List rgba, int width, int height) async {
    if (!_started || _button == 0 || _colorSpaceName == 0) return;
    if (width <= 0 || height <= 0) return;
    final need = width * height * 4;
    if (rgba.length < need) return; // 缓冲不足（防御，不抛）。

    // 行序：NSBitmapImageRep 缓冲为 top-down（第 0 行在图像顶部）——
    // TIFF 为 top-down 且 imageRepWithData: 产物与 initWithBitmapDataPlanes:
    // 产物显示方向一致、从不翻转，故证据偏向 top-down；按渲染器自上而下
    // 顺序直写。**首台 Mac 实机第一优先核对**：若水位倒置，改回行翻转
    // （dst 行 = height-1-y）即可，单处改动。
    final plane = _malloc(need);
    final dst = plane.cast<Uint8>().asTypedList(need);
    dst.setAll(0, rgba);
    // planes 形参是 unsigned char**：另分配 8 字节（64 位指针宽度）单元承载
    // plane 地址；rep 长期持有该单元，与缓冲同生命周期。
    final cell = _malloc(8);
    cell.cast<Pointer<Void>>().value = plane;

    // 12 参初始化：c=rep 类、s=初始化选择子、p=planes 单元地址、
    // n=色彩空间名（参数序详见 _SendInitRepN 注释）。
    final c = _clsBitmapRep, s = _selInitBitmapData, p = cell.address;
    final n = _colorSpaceName;
    final rb = width * 4; // 行距 bytesPerRow。
    final rep = _sendInitRep(c, s, p, width, height, 8, 4, 1, 0, n, rb, 32);
    if (rep == 0) {
      _free(plane);
      _free(cell);
      return;
    }
    // NSImage：alloc/init 得空图（尺寸自动取自 rep 像素数），
    // addRepresentation: 后 image 持有 rep。
    final alloced = _send0(_clsNSImage, _selAlloc);
    final img = alloced == 0 ? 0 : _send0(alloced, _selInit);
    if (img == 0) {
      _send0v(rep, _selRelease);
      _free(plane);
      _free(cell);
      return;
    }
    _send1pv(img, _selAddRep, rep);
    _send0v(rep, _selRelease); // addRepresentation: 已 retain，释放我方 +1。
    // button.image setter retain 新图并 release 旧图，随后释放我方 +1。
    _send1pv(_button, _selSetImage, img);
    _send0v(img, _selRelease);
    // 旧缓冲已无人引用（旧 image/rep 已随 setter 释放），方可 free。
    final oldPlane = _plane;
    final oldCell = _planeCell;
    _plane = plane;
    _planeCell = cell;
    if (oldPlane != null) _free(oldPlane);
    if (oldCell != null) _free(oldCell);
  }

  @override
  Future<void> setTooltip(String text) async {
    if (!_started || _button == 0) return;
    // stringWithUTF8String: 返回自动释放对象：用 autorelease pool 包住，
    // 避免逐秒更新累积泄漏（toolTip 属性会 retain，drain 后仍有效）。
    final alloced = _send0(_clsPool, _selAlloc);
    final pool = alloced == 0 ? 0 : _send0(alloced, _selInit);
    if (pool == 0) return;
    try {
      final b = utf8.encode(text);
      final p = _malloc(b.length + 1);
      final t = p.cast<Uint8>().asTypedList(b.length + 1);
      t.setAll(0, b);
      t[b.length] = 0;
      final s = _send1p(_clsNSString, _selStringUTF8, p.address);
      _free(p);
      if (s != 0) _send1pv(_button, _selSetToolTip, s);
    } finally {
      _send0v(pool, _selDrain);
    }
  }

  @override
  void setOnClick(void Function()? cb) {
    // 已知限制：macOS 端不支持点击回调（与接口文档"macOS/Linux 盲实现暂不
    // 提供"一致）。target-action 需运行时构造 ObjC 目标对象（objc_
    // allocateClassPair + class_addMethod 注入 IMP）并处理主线程回调与其
    // 内存生命周期，纯 FFI 盲写无法在本环境验证，风险大于收益。后续支持
    // 路径：NativeCallable.listener 生成 C 函数指针 -> 动态子类实现
    // onTrayClick: -> 绑定 button.target/action -> dispose 时解绑释放。
  }

  @override
  Future<void> dispose() async {
    if (!_started) return;
    _started = false;
    try {
      if (_statusBar != 0 && _statusItem != 0) {
        _send1pv(_statusBar, _selRemoveItem, _statusItem);
        // 不再手动 release statusItem：若 removeStatusItem: 内部已释放，重复
        // 释放会崩溃；最坏情况是进程退出前多挂一个对象，可接受。
      }
      // 状态项已移出菜单栏、不会再被绘制，rep 不会再读取像素缓冲，
      // 此时释放缓冲与单元安全。
      final plane = _plane;
      _plane = null;
      if (plane != null) _free(plane);
      final cell = _planeCell;
      _planeCell = null;
      if (cell != null) _free(cell);
      _statusBar = 0;
      _statusItem = 0;
      _button = 0;
      _colorSpaceName = 0;
    } catch (_) {
      // 释放阶段静默容错（对象可能已被 AppKit 回收）。
    }
  }
}

/// 平台工厂（[tray_create.dart] 条件导入）。[id]：0=CPU、1=GPU、2=内存，
/// 每个 id 对应一个独立 NSStatusItem；越界 id 视为配置错误，返回 null。
TrayBackend? createTrayBackendMacos(int id) {
  if (id < 0 || id > 2) return null;
  return _MacOSTrayBackend(id);
}
