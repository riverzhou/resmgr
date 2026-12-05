import 'dart:ffi';
import 'dart:typed_data';

import 'tray_backend.dart';

// Windows 系统托盘：纯 FFI（user32/shell32/gdi32/kernel32），无平台通道、
// 无三方包。图标挂 runner 主窗口 HWND（不自建消息窗/WndProc：该路线在隔离
// 探针中崩溃）；uFlags 不带 NIF_MESSAGE，回调消息不投递、被主窗口 WndProc
// 丢弃，图标与 tooltip 正常。
//
// 图标生成：CreateIconIndirect（32bpp DIB section + 1bpp 全零掩码）。
// 实测 CreateIconFromResourceEx/FromResource 对本机自构的 ICONDIR 资源字节
// 恒返回 0（Dart 与 PowerShell P/Invoke 双路验证），故弃用资源路线；
// DIB 路线下逐秒更新只需改写 DIB 像素（自顶向下 BGRA），HICON 复用。

const int _nimAdd = 0;
const int _nimModify = 1;
const int _nimDelete = 2;
const int _nifIcon = 2;
const int _nifTip = 4;
const int _idiApplication = 32512;
const int _gmemFixed = 0x0000; // GMEM_FIXED：返回指针

final class _NotifyIconDataW extends Struct {
  @Uint32()
  external int cbSize;
  @IntPtr()
  external int hWnd;
  @Uint32()
  external int uId;
  @Uint32()
  external int uFlags;
  @Uint32()
  external int uCallbackMessage;
  @IntPtr()
  external int hIcon;
  @Array<Uint16>(128)
  external Array<Uint16> szTip;
  @Uint32()
  external int dwState;
  @Uint32()
  external int dwStateMask;
  @Array<Uint16>(256)
  external Array<Uint16> szInfo;
  @Uint32()
  external int uVersion;
  @Array<Uint16>(64)
  external Array<Uint16> szInfoTitle;
  @Uint32()
  external int dwInfoFlags;
  @Array<Uint8>(16)
  external Array<Uint8> guidItem;
  @IntPtr()
  external int hBalloonIcon;
}

final class _BitmapInfoHeader extends Struct {
  @Uint32()
  external int biSize;
  @Int32()
  external int biWidth;
  @Int32()
  external int biHeight; // 负值 = 自顶向下
  @Uint16()
  external int biPlanes;
  @Uint16()
  external int biBitCount;
  @Uint32()
  external int biCompression;
  @Uint32()
  external int biSizeImage;
  @Int32()
  external int biXPelsPerMeter;
  @Int32()
  external int biYPelsPerMeter;
  @Uint32()
  external int biClrUsed;
  @Uint32()
  external int biClrImportant;
}

final class _IconInfo extends Struct {
  @Int32()
  external int fIcon;
  @Uint32()
  external int xHotspot;
  @Uint32()
  external int yHotspot;
  @IntPtr()
  external int hbmMask;
  @IntPtr()
  external int hbmColor;
}

// ---- Win32 分配/释放（零依赖：不用 package:ffi）----
final DynamicLibrary _k32 = DynamicLibrary.open('kernel32.dll');
final int Function(int, int) _globalAlloc = _k32
    .lookupFunction<IntPtr Function(Uint32, IntPtr), int Function(int, int)>(
      'GlobalAlloc',
    );
final int Function(int) _globalFree = _k32
    .lookupFunction<IntPtr Function(IntPtr), int Function(int)>('GlobalFree');

int _alloc(int bytes) => _globalAlloc(_gmemFixed, bytes);

/// GMEM_ZEROINIT 分配：NOTIFYICONDATAW 等结构含 shell 必读字段
/// （如 NIF_ICON 下的 hIcon），未初始化内存属未定义行为。
int _allocZero(int bytes) => _globalAlloc(0x0040, bytes);

void _freePtr(Pointer<NativeType> p) {
  if (p.address != 0) _globalFree(p.address);
}

/// UTF-16LE + 结尾 0（GlobalAlloc 分配，调用方 _freePtr）。
Pointer<Uint16> _toW(String text) {
  final units = text.codeUnits;
  final p = Pointer<Uint16>.fromAddress(_alloc((units.length + 1) * 2));
  if (p.address == 0) return p;
  final t = p.asTypedList(units.length + 1);
  t.setAll(0, units);
  t[units.length] = 0;
  return p;
}

/// Windows 托盘后端（一个实例 = 一个托盘项：0=CPU/1=GPU/2=内存）。
class _WindowsTrayBackend implements TrayBackend {
  _WindowsTrayBackend(this.id);

  /// 托盘项编号（NOTIFYICONDATA uID）。
  final int id;

  late final DynamicLibrary _u32 = DynamicLibrary.open('user32.dll');
  late final DynamicLibrary _s32 = DynamicLibrary.open('shell32.dll');
  late final DynamicLibrary _g32 = DynamicLibrary.open('gdi32.dll');

  int _mainHwnd = 0;
  int _initIcon = 0; // 占位：LoadIconW(IDI_APPLICATION)
  int _icon = 0; // 当前 NIM 使用的图标
  int _hbmColor = 0; // 动态 DIB section（文件映射支撑，跨进程可读）
  int _hSec = 0; // DIB 像素的文件映射句柄
  int _hbmMask = 0; // 1bpp 全零掩码（不透明）
  int _dibBits = 0; // DIB 像素地址（自顶向下 BGRA）
  bool _alive = false;

  late final _findWindow = _u32
      .lookupFunction<IntPtr Function(IntPtr, IntPtr), int Function(int, int)>(
        'FindWindowW',
      );
  late final _shellNotify = _s32
      .lookupFunction<
        Int32 Function(Uint32, Pointer<_NotifyIconDataW>),
        int Function(int, Pointer<_NotifyIconDataW>)
      >('Shell_NotifyIconW');
  late final _destroyIcon = _u32
      .lookupFunction<Bool Function(IntPtr), bool Function(int)>('DestroyIcon');
  late final _loadIcon = _u32
      .lookupFunction<IntPtr Function(IntPtr, IntPtr), int Function(int, int)>(
        'LoadIconW',
      );
  late final _getDC = _u32
      .lookupFunction<IntPtr Function(IntPtr), int Function(int)>('GetDC');
  late final _releaseDC = _u32
      .lookupFunction<Int32 Function(IntPtr, IntPtr), int Function(int, int)>(
        'ReleaseDC',
      );
  late final _createDIBSection = _g32
      .lookupFunction<
        IntPtr Function(
          IntPtr,
          Pointer<_BitmapInfoHeader>,
          Uint32,
          Pointer<IntPtr>,
          IntPtr,
          Uint32,
        ),
        int Function(
          int,
          Pointer<_BitmapInfoHeader>,
          int,
          Pointer<IntPtr>,
          int,
          int,
        )
      >('CreateDIBSection');
  late final _createBitmap = _g32
      .lookupFunction<
        IntPtr Function(Int32, Int32, Uint32, Uint32, IntPtr),
        int Function(int, int, int, int, int)
      >('CreateBitmap');
  late final _createIconIndirect = _u32
      .lookupFunction<
        IntPtr Function(Pointer<_IconInfo>),
        int Function(Pointer<_IconInfo>)
      >('CreateIconIndirect');
  late final _createFileMapping = _k32
      .lookupFunction<
        IntPtr Function(IntPtr, IntPtr, Uint32, Uint32, Uint32, IntPtr),
        int Function(int, int, int, int, int, int)
      >('CreateFileMappingW');
  late final _closeHandle = _k32
      .lookupFunction<Bool Function(IntPtr), bool Function(int)>('CloseHandle');
  late final _deleteObject = _g32
      .lookupFunction<Int32 Function(IntPtr), int Function(int)>(
        'DeleteObject',
      );

  @override
  Future<bool> start() async {
    if (_alive) return true;
    // 主窗口（runner 标题 resmgr）启动早期可能尚未创建：重试等待。
    for (var i = 0; i < 50 && _mainHwnd == 0; i++) {
      final t = _toW('resmgr');
      _mainHwnd = _findWindow(0, t.address);
      _freePtr(t);
      if (_mainHwnd == 0) {
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
    }
    if (_mainHwnd == 0) return false;
    _initIcon = _loadIcon(0, _idiApplication); // 首帧前占位图标
    _icon = _initIcon;
    final nid = Pointer<_NotifyIconDataW>.fromAddress(
      _allocZero(sizeOf<_NotifyIconDataW>()),
    );
    nid.ref
      ..cbSize = sizeOf<_NotifyIconDataW>()
      ..hWnd = _mainHwnd
      ..uId = id
      ..uFlags = _nifIcon | _nifTip
      // NIF_ICON 已置位：hIcon 必须有效，占位图标立即可见（消除首秒空窗）。
      ..hIcon = _initIcon
      ..uVersion = 4;
    _setTip(nid, 'resmgr');
    _alive = _shellNotify(_nimAdd, nid) != 0;
    _freePtr(nid);
    return _alive;
  }

  /// 按偏移写入 UTF-16 宽字符串（结尾补 0）。
  /// 偏移：szTip=40(128 单元)、szInfo=304(256)、szInfoTitle=820(64)。
  static void _setWide(
    Pointer<_NotifyIconDataW> nid,
    int offset,
    int units,
    String text,
  ) {
    final t = Pointer<Uint16>.fromAddress(nid.address + offset)
        .asTypedList(units);
    final n = text.codeUnits.length.clamp(0, units - 1);
    t.setRange(0, n, text.codeUnits);
    for (var k = n; k < units; k++) {
      t[k] = 0;
    }
  }

  static void _setTip(Pointer<_NotifyIconDataW> nid, String text) =>
      _setWide(nid, 40, 128, text);

  /// 建 DIB + 掩码 + HICON（一次）；此后逐秒只改写 DIB 像素。
  void _ensureIcon(int w, int h) {
    if (_hbmColor != 0) return;
    final screen = _getDC(0);
    final bi = Pointer<_BitmapInfoHeader>.fromAddress(
      _alloc(sizeOf<_BitmapInfoHeader>()),
    );
    bi.ref
      ..biSize = 40
      ..biWidth = w
      ..biHeight =
          -h // 负高度：自顶向下，与渲染器一致
      ..biPlanes = 1
      ..biBitCount = 32
      ..biCompression = 0;
    final cell = Pointer<IntPtr>.fromAddress(_allocZero(8));
    // 文件映射支撑的 DIB：shell 无论引用还是拷贝 DIB 都能读到有效像素。
    _hSec = _createFileMapping(-1, 0, 0x0004, 0, w * h * 4, 0);
    _hbmColor = _createDIBSection(screen, bi, 0, cell, _hSec, 0);
    _dibBits = cell.value;
    _freePtr(bi);
    _freePtr(cell);
    // CreateBitmap(w,h,1,1,NULL) 的内容是**未定义**的（MSDN）：掩码位
    // 1=透明、0=不透明，垃圾位会出花斑。显式清零缓冲再传入（创建即拷贝）。
    final maskBits = _allocZero((((w + 15) >> 4) << 1) * h);
    _hbmMask = _createBitmap(w, h, 1, 1, maskBits);
    if (maskBits != 0) _globalFree(maskBits);
    _releaseDC(screen, 0);
    // LoadIcon 返回的是共享句柄（MSDN：不得 DestroyIcon），占位图标
    // 随模块驻留，不销毁。
  }

  /// 由当前 DIB 像素重建 HICON：实测 shell 在 CreateIconIndirect 时**拷贝**
  /// 位图（此后改写 DIB 不影响已建图标），故逐秒更新须先写像素再重建。
  int _rebuildIcon() {
    final ii = Pointer<_IconInfo>.fromAddress(_alloc(sizeOf<_IconInfo>()));
    ii.ref
      ..fIcon = 1
      ..xHotspot = 0
      ..yHotspot = 0
      ..hbmMask = _hbmMask
      ..hbmColor = _hbmColor;
    final icon = _createIconIndirect(ii);
    _freePtr(ii);
    return icon;
  }

  @override
  Future<void> updateIcon(Uint8List rgba, int width, int height) async {
    if (!_alive || _icon == 0) return;
    _ensureIcon(width, height);
    if (_dibBits == 0 || _hbmColor == 0 || _icon == 0) return;
    // 自顶向下 BGRA 直写 DIB。
    final px = Pointer<Uint8>.fromAddress(_dibBits)
        .asTypedList(width * height * 4);
    for (var i = 0; i < rgba.length && i < px.length; i += 4) {
      px[i] = rgba[i + 2];
      px[i + 1] = rgba[i + 1];
      px[i + 2] = rgba[i];
      px[i + 3] = rgba[i + 3];
    }
    // 先像素后建图标（shell 拷贝语义），旧图标销毁。
    final fresh = _rebuildIcon();
    if (fresh == 0) return;
    // 共享占位句柄（_initIcon）不销毁；自建图标才销毁。
    if (_icon != 0 && _icon != _initIcon) _destroyIcon(_icon);
    _icon = fresh;
    final nid = Pointer<_NotifyIconDataW>.fromAddress(
      _allocZero(sizeOf<_NotifyIconDataW>()),
    );
    nid.ref
      ..cbSize = sizeOf<_NotifyIconDataW>()
      ..hWnd = _mainHwnd
      ..uId = id
      ..uFlags = _nifIcon
      ..hIcon = _icon
      ..uVersion = 4;
    _shellNotify(_nimModify, nid);
    _freePtr(nid);
  }

  @override
  Future<void> setTooltip(String text) async {
    if (!_alive) return;
    final nid = Pointer<_NotifyIconDataW>.fromAddress(
      _allocZero(sizeOf<_NotifyIconDataW>()),
    );
    nid.ref
      ..cbSize = sizeOf<_NotifyIconDataW>()
      ..hWnd = _mainHwnd
      ..uId = id
      ..uFlags = _nifTip
      ..hIcon = _icon
      ..uVersion = 4;
    _setTip(nid, text);
    _shellNotify(_nimModify, nid);
    _freePtr(nid);
  }

  @override
  void setOnClick(void Function()? cb) {
    // 图标挂主窗口 HWND、不带 NIF_MESSAGE：无回调消息可接，左键切换
    // 需 SetWindowSubclass 主窗口 WndProc 才能收到，本轮不实现。
  }

  @override
  Future<void> dispose() async {
    if (!_alive) return;
    _alive = false;
    final nid = Pointer<_NotifyIconDataW>.fromAddress(
      _allocZero(sizeOf<_NotifyIconDataW>()),
    );
    nid.ref
      ..cbSize = sizeOf<_NotifyIconDataW>()
      ..hWnd = _mainHwnd
      ..uId = id
      ..uVersion = 4;
    _shellNotify(_nimDelete, nid);
    _freePtr(nid);
    // 共享占位句柄不销毁（LoadIcon 语义）。
    if (_icon != 0 && _icon != _initIcon) _destroyIcon(_icon);
    if (_hbmColor != 0) _deleteObject(_hbmColor);
    if (_hbmMask != 0) _deleteObject(_hbmMask);
    if (_hSec != 0) _closeHandle(_hSec);
    _hSec = 0;
    _icon = 0;
    _initIcon = 0;
    _hbmColor = 0;
    _hbmMask = 0;
    _dibBits = 0;
  }
}

/// 平台工厂（tray_create.dart 运行时分发）。
TrayBackend? createTrayBackendWindows(int id) => _WindowsTrayBackend(id);
