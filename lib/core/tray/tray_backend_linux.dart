import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'tray_backend.dart';

// Linux 系统托盘：org.kde.StatusNotifierItem（SNI）over D-Bus。
// 纯 dart:ffi 绑定 libdbus-1.so.3，无平台通道、无三方包。
//
// 三个独立托盘项（0=CPU、1=GPU、2=内存），每项一个 SNI 对象
// （/StatusNotifierItem/Cpu|Gpu|Mem），各自向 org.kde.StatusNotifierWatcher
// 注册。注册参数（对照 Plasma/GNOME/MATE 三个真实 watcher 实现核实）：
// RegisterStatusNotifierItem 只收一个字符串参数；以 '/' 开头时按“对象路径”
// 处理、总线名取消息发送者，否则按“总线名”处理且路径固定为
// /StatusNotifierItem。故传入本项对象路径，watcher 即可列出三个独立项。
//
// ToolTip 采用规格形式 (sa(iiay)ss)：(图标名, 像素列表, 标题, 副标题)。
// 规格与 Plasma 的 KDbusToolTipStruct{icon,image,title,subTitle} 均如此，
// (ss) 短形式会导致 Plasma 解析失败。
//
// 消息泵：Timer.periodic(200ms) + dbus_connection_read_write_dispatch(conn, 0)
// 非阻塞轮询——最简单且绝不阻塞 isolate；不引入 IOWatch/消息滤镜。
// 图标/提示发布走 Properties.Set 自发自收回环：Set 处理器应答并广播
// PropertiesChanged 与 NewIcon/NewToolTip（KDE/GNOME 宿主靠后者刷新）。

// ---- D-Bus 类型码（与 libdbus 枚举一致）----
const int _tByte = 121; // 'y'
const int _tBool = 98; // 'b'
const int _tInt32 = 105; // 'i'
const int _tString = 115; // 's'
const int _tArray = 97; // 'a'
const int _tStruct = 40; // '('
const int _tDictEntry = 123; // '{'
const int _tVariant = 118; // 'v'

const String _kSni = 'org.kde.StatusNotifierItem';
const String _kProps = 'org.freedesktop.DBus.Properties';
const String _kIntrospect = 'org.freedesktop.DBus.Introspectable';
const String _kWatcher = 'org.kde.StatusNotifierWatcher';
const String _kWatcherPath = '/StatusNotifierWatcher';

// 图标推送最小间隔：快于此频率的更新合并为一帧。
const int _kIconMinIntervalMs = 500;

// 各项的 (Id, Title, 对象路径尾段)。
const List<(String, String, String)> _kItems = <(String, String, String)>[
  ('resmgr-cpu', 'CPU', 'Cpu'),
  ('resmgr-gpu', 'GPU', 'Gpu'),
  ('resmgr-mem', '内存', 'Mem'),
];

// ---- FFI 类型（私有名，避免与其他平台后端同库导入冲突）----
final class _DBusConnection extends Opaque {}

final class _DBusMessage extends Opaque {}

/// DBusMessageIter 为不透明结构（64 位平台公开定义为 72 字节），
/// 统一按 96 字节清零缓冲分配。
final class _DBusMessageIter extends Opaque {}

/// DBusError（dbus-error.h：name/message/dummy1/dummy2/dummy3）。
final class _DBusError extends Struct {
  external Pointer<Void> name;
  external Pointer<Void> message;
  @Int32()
  external int dummy1;
  external Pointer<Void> dummy2;
  external Pointer<Void> dummy3;
}

typedef _ObjectPathMessageFn = Int32 Function(
  Pointer<_DBusConnection>,
  Pointer<_DBusMessage>,
  Pointer<Void>,
);

/// DBusObjectPathVTable：message_function/unregister_function/pad1/pad2。
final class _ObjectPathVTable extends Struct {
  external Pointer<NativeFunction<_ObjectPathMessageFn>> messageFunction;
  external Pointer<Void> unregisterFunction;
  external Pointer<Void> pad1;
  external Pointer<Void> pad2;
}

/// libdbus-1 最小绑定集：只声明本文件用到的函数。
/// lookupFunction 要求 Dart 侧签名为原生签名的子类型：整数类 X 类型
/// （Int32/IntPtr 等）可映射为 int、Void 映射为 void，指针类型须原样镜像。
final class _Lib {
  _Lib._(this._dbus, this._malloc, this._free) {
    _connectionOpen = _dbus
        .lookupFunction<
          Pointer<_DBusConnection> Function(
            Pointer<Uint8>,
            Pointer<_DBusError>,
          ),
          Pointer<_DBusConnection> Function(Pointer<Uint8>, Pointer<_DBusError>)
        >('dbus_connection_open');
    _connectionClose = _dbus
        .lookupFunction<
          Int32 Function(Pointer<_DBusConnection>),
          int Function(Pointer<_DBusConnection>)
        >('dbus_connection_close');
    _connectionGetUniqueName = _dbus
        .lookupFunction<
          Pointer<Uint8> Function(Pointer<_DBusConnection>),
          Pointer<Uint8> Function(Pointer<_DBusConnection>)
        >('dbus_connection_get_unique_name');
    _connectionRegisterObjectPath = _dbus
        .lookupFunction<
          Int32 Function(
            Pointer<_DBusConnection>,
            Pointer<Uint8>,
            Pointer<_ObjectPathVTable>,
            Pointer<Void>,
          ),
          int Function(
            Pointer<_DBusConnection>,
            Pointer<Uint8>,
            Pointer<_ObjectPathVTable>,
            Pointer<Void>,
          )
        >('dbus_connection_register_object_path');
    _connectionSend = _dbus
        .lookupFunction<
          Int32 Function(
            Pointer<_DBusConnection>,
            Pointer<_DBusMessage>,
            Pointer<Uint64>,
          ),
          int Function(
            Pointer<_DBusConnection>,
            Pointer<_DBusMessage>,
            Pointer<Uint64>,
          )
        >('dbus_connection_send');
    _connectionSendWithReplyAndBlock = _dbus
        .lookupFunction<
          Pointer<_DBusMessage> Function(
            Pointer<_DBusConnection>,
            Pointer<_DBusMessage>,
            Int32,
            Pointer<_DBusError>,
          ),
          Pointer<_DBusMessage> Function(
            Pointer<_DBusConnection>,
            Pointer<_DBusMessage>,
            int,
            Pointer<_DBusError>,
          )
        >('dbus_connection_send_with_reply_and_block');
    _connectionReadWriteDispatch = _dbus
        .lookupFunction<
          Int32 Function(Pointer<_DBusConnection>, Int32),
          int Function(Pointer<_DBusConnection>, int)
        >('dbus_connection_read_write_dispatch');
    _messageNewMethodCall = _dbus
        .lookupFunction<
          Pointer<_DBusMessage> Function(
            Pointer<Uint8>,
            Pointer<Uint8>,
            Pointer<Uint8>,
            Pointer<Uint8>,
          ),
          Pointer<_DBusMessage> Function(
            Pointer<Uint8>,
            Pointer<Uint8>,
            Pointer<Uint8>,
            Pointer<Uint8>,
          )
        >('dbus_message_new_method_call');
    _messageNewMethodReturn = _dbus
        .lookupFunction<
          Pointer<_DBusMessage> Function(Pointer<_DBusMessage>),
          Pointer<_DBusMessage> Function(Pointer<_DBusMessage>)
        >('dbus_message_new_method_return');
    _messageNewError = _dbus
        .lookupFunction<
          Pointer<_DBusMessage> Function(
            Pointer<_DBusMessage>,
            Pointer<Uint8>,
            Pointer<Uint8>,
          ),
          Pointer<_DBusMessage> Function(
            Pointer<_DBusMessage>,
            Pointer<Uint8>,
            Pointer<Uint8>,
          )
        >('dbus_message_new_error');
    _messageNewSignal = _dbus
        .lookupFunction<
          Pointer<_DBusMessage> Function(
            Pointer<Uint8>,
            Pointer<Uint8>,
            Pointer<Uint8>,
          ),
          Pointer<_DBusMessage> Function(
            Pointer<Uint8>,
            Pointer<Uint8>,
            Pointer<Uint8>,
          )
        >('dbus_message_new_signal');
    _messageUnref = _dbus
        .lookupFunction<
          Void Function(Pointer<_DBusMessage>),
          void Function(Pointer<_DBusMessage>)
        >('dbus_message_unref');
    _messageGetInterface = _dbus
        .lookupFunction<
          Pointer<Uint8> Function(Pointer<_DBusMessage>),
          Pointer<Uint8> Function(Pointer<_DBusMessage>)
        >('dbus_message_get_interface');
    _messageGetMember = _dbus
        .lookupFunction<
          Pointer<Uint8> Function(Pointer<_DBusMessage>),
          Pointer<Uint8> Function(Pointer<_DBusMessage>)
        >('dbus_message_get_member');
    _iterInitAppend = _dbus
        .lookupFunction<
          Void Function(Pointer<_DBusMessage>, Pointer<_DBusMessageIter>),
          void Function(Pointer<_DBusMessage>, Pointer<_DBusMessageIter>)
        >('dbus_message_iter_init_append');
    _iterInit = _dbus
        .lookupFunction<
          Int32 Function(Pointer<_DBusMessage>, Pointer<_DBusMessageIter>),
          int Function(Pointer<_DBusMessage>, Pointer<_DBusMessageIter>)
        >('dbus_message_iter_init');
    _iterAppendBasic = _dbus
        .lookupFunction<
          Int32 Function(Pointer<_DBusMessageIter>, Int32, Pointer<Void>),
          int Function(Pointer<_DBusMessageIter>, int, Pointer<Void>)
        >('dbus_message_iter_append_basic');
    _iterGetBasic = _dbus
        .lookupFunction<
          Void Function(Pointer<_DBusMessageIter>, Int32, Pointer<Void>),
          void Function(Pointer<_DBusMessageIter>, int, Pointer<Void>)
        >('dbus_message_iter_get_basic');
    _iterNext = _dbus
        .lookupFunction<
          Int32 Function(Pointer<_DBusMessageIter>),
          int Function(Pointer<_DBusMessageIter>)
        >('dbus_message_iter_next');
    _iterOpenContainer = _dbus
        .lookupFunction<
          Int32 Function(
            Pointer<_DBusMessageIter>,
            Int32,
            Pointer<Uint8>,
            Pointer<_DBusMessageIter>,
          ),
          int Function(
            Pointer<_DBusMessageIter>,
            int,
            Pointer<Uint8>,
            Pointer<_DBusMessageIter>,
          )
        >('dbus_message_iter_open_container');
    _iterCloseContainer = _dbus
        .lookupFunction<
          Int32 Function(Pointer<_DBusMessageIter>, Pointer<_DBusMessageIter>),
          int Function(Pointer<_DBusMessageIter>, Pointer<_DBusMessageIter>)
        >('dbus_message_iter_close_container');
    _iterAppendFixedArray = _dbus
        .lookupFunction<
          Int32 Function(
            Pointer<_DBusMessageIter>,
            Int32,
            Pointer<Pointer<Void>>,
            Int32,
          ),
          int Function(
            Pointer<_DBusMessageIter>,
            int,
            Pointer<Pointer<Void>>,
            int,
          )
        >('dbus_message_iter_append_fixed_array');
  }

  /// 打开 libdbus-1.so.3；malloc/free 取自进程符号表（libc 必已加载）。
  /// 任一环节失败返回 null（库缺失/非桌面环境）。
  static _Lib? tryOpen() {
    try {
      final dbus = DynamicLibrary.open('libdbus-1.so.3');
      final libc = DynamicLibrary.process();
      return _Lib._(
        dbus,
        libc.lookupFunction<IntPtr Function(IntPtr), int Function(int)>(
          'malloc',
        ),
        libc.lookupFunction<
          Void Function(Pointer<Void>),
          void Function(Pointer<Void>)
        >('free'),
      );
    } catch (_) {
      return null;
    }
  }

  final DynamicLibrary _dbus;
  final int Function(int) _malloc;
  final void Function(Pointer<Void>) _free;

  late final Pointer<_DBusConnection> Function(
    Pointer<Uint8>,
    Pointer<_DBusError>,
  )
  _connectionOpen;
  late final int Function(Pointer<_DBusConnection>) _connectionClose;
  late final Pointer<Uint8> Function(Pointer<_DBusConnection>)
  _connectionGetUniqueName;
  late final int Function(
    Pointer<_DBusConnection>,
    Pointer<Uint8>,
    Pointer<_ObjectPathVTable>,
    Pointer<Void>,
  )
  _connectionRegisterObjectPath;
  late final int Function(
    Pointer<_DBusConnection>,
    Pointer<_DBusMessage>,
    Pointer<Uint64>,
  )
  _connectionSend;
  late final Pointer<_DBusMessage> Function(
    Pointer<_DBusConnection>,
    Pointer<_DBusMessage>,
    int,
    Pointer<_DBusError>,
  )
  _connectionSendWithReplyAndBlock;
  late final int Function(Pointer<_DBusConnection>, int)
  _connectionReadWriteDispatch;
  late final Pointer<_DBusMessage> Function(
    Pointer<Uint8>,
    Pointer<Uint8>,
    Pointer<Uint8>,
    Pointer<Uint8>,
  )
  _messageNewMethodCall;
  late final Pointer<_DBusMessage> Function(Pointer<_DBusMessage>)
  _messageNewMethodReturn;
  late final Pointer<_DBusMessage> Function(
    Pointer<_DBusMessage>,
    Pointer<Uint8>,
    Pointer<Uint8>,
  )
  _messageNewError;
  late final Pointer<_DBusMessage> Function(
    Pointer<Uint8>,
    Pointer<Uint8>,
    Pointer<Uint8>,
  )
  _messageNewSignal;
  late final void Function(Pointer<_DBusMessage>) _messageUnref;
  late final Pointer<Uint8> Function(Pointer<_DBusMessage>)
  _messageGetInterface;
  late final Pointer<Uint8> Function(Pointer<_DBusMessage>) _messageGetMember;
  late final void Function(Pointer<_DBusMessage>, Pointer<_DBusMessageIter>)
  _iterInitAppend;
  late final int Function(Pointer<_DBusMessage>, Pointer<_DBusMessageIter>)
  _iterInit;
  late final int Function(Pointer<_DBusMessageIter>, int, Pointer<Void>)
  _iterAppendBasic;
  late final void Function(Pointer<_DBusMessageIter>, int, Pointer<Void>)
  _iterGetBasic;
  late final int Function(Pointer<_DBusMessageIter>) _iterNext;
  late final int Function(
    Pointer<_DBusMessageIter>,
    int,
    Pointer<Uint8>,
    Pointer<_DBusMessageIter>,
  )
  _iterOpenContainer;
  late final int Function(Pointer<_DBusMessageIter>, Pointer<_DBusMessageIter>)
  _iterCloseContainer;
  late final int Function(
    Pointer<_DBusMessageIter>,
    int,
    Pointer<Pointer<Void>>,
    int,
  )
  _iterAppendFixedArray;
}

/// Linux SNI 托盘后端：一个实例 = 一个 org.kde.StatusNotifierItem 对象。
class _LinuxTrayBackend implements TrayBackend {
  _LinuxTrayBackend(this._id);

  final int _id;
  late final String _objectId = _kItems[_id].$1;
  late final String _itemTitle = _kItems[_id].$2;
  late final String _objectPath = '/StatusNotifierItem/${_kItems[_id].$3}';

  _Lib? _lib;
  Pointer<_DBusConnection> _conn = Pointer<_DBusConnection>.fromAddress(0);
  String _uniqueName = '';
  NativeCallable<_ObjectPathMessageFn>? _callable;
  Pointer<_ObjectPathVTable> _vtable = Pointer<_ObjectPathVTable>.fromAddress(
    0,
  );
  Timer? _pump;
  Timer? _iconTimer;
  bool _alive = false;
  bool _disposed = false;

  // 当前属性值（Get 返回）；_pixmap 为 ARGB 字节序、自上而下。
  Uint8List _pixmap = Uint8List(0);
  int _pixmapW = 0;
  int _pixmapH = 0;
  String _tooltip = '';
  int _lastPushMs = 0;

  @override
  Future<bool> start() async {
    if (_disposed) return false;
    if (_alive) return true;
    try {
      final lib = _Lib.tryOpen();
      if (lib == null) return false; // 缺少 libdbus-1
      _lib = lib;
      final address = Platform.environment['DBUS_SESSION_BUS_ADDRESS'];
      if (address == null || address.isEmpty) return false; // 无会话总线
      final err = _zeroed(64).cast<_DBusError>();
      final cAddr = _cstr(address);
      final conn = lib._connectionOpen(cAddr, err);
      _free(cAddr.address);
      // 启动失败路径上错误字符串不回收（一次性、量极小）。
      _free(err.address);
      if (conn.address == 0) return false;
      _conn = conn;
      _uniqueName = _toStr(lib._connectionGetUniqueName(conn));
      // 导出对象路径：vtable + isolate 本地 NativeCallable（回调绑定本实例）。
      // 返回 int 的回调必须给异常返回值（Dart 异常穿透时的应答值）。
      _callable = NativeCallable<_ObjectPathMessageFn>.isolateLocal(
        _onMessage,
        exceptionalReturn: 1,
      );
      final vt = _zeroed(64).cast<_ObjectPathVTable>();
      vt.ref.messageFunction = _callable!.nativeFunction;
      _vtable = vt;
      final cPath = _cstr(_objectPath);
      final registered =
          lib._connectionRegisterObjectPath(conn, cPath, vt, _nullVoid) != 0;
      _free(cPath.address);
      if (!registered) {
        await _teardown();
        return false;
      }
      // 向 watcher 注册；watcher 不在场时总线回错误 → false。
      if (!_register()) {
        await _teardown();
        return false;
      }
      // 消息泵。
      _pump = Timer.periodic(
        const Duration(milliseconds: 200),
        (_) => _pumpTick(),
      );
      _alive = true;
      return true;
    } catch (_) {
      await _teardown();
      return false; // 任何失败都不抛出（无头环境、库缺失等）。
    }
  }

  /// 同步调用 RegisterStatusNotifierItem 并等待应答。
  /// 参数为本项对象路径（'/' 开头）：各主流 watcher 均按“发送者总线名 +
  /// 该路径”登记，三个项互不覆盖。send_with_reply_and_block 对错误应答/
  /// 失败均返回 NULL（已对照 libdbus 源码核实），非 NULL 即注册成功。
  bool _register() {
    final lib = _lib!;
    final cD = _cstr(_kWatcher),
        cP = _cstr(_kWatcherPath),
        cI = _cstr(_kWatcher),
        cM = _cstr('RegisterStatusNotifierItem');
    final msg = lib._messageNewMethodCall(cD, cP, cI, cM);
    _free(cD.address);
    _free(cP.address);
    _free(cI.address);
    _free(cM.address);
    if (msg.address == 0) return false;
    final iter = _iter();
    Pointer<_DBusMessage> reply = _nullMsg;
    try {
      lib._iterInitAppend(msg, iter);
      _appendStr(iter, _objectPath);
      final err = _zeroed(64).cast<_DBusError>();
      // 超时收紧到 250ms：watcher 半死时启动期不致阻塞 UI 秒级。
      reply = lib._connectionSendWithReplyAndBlock(_conn, msg, 250, err);
      _free(err.address);
    } catch (_) {
    } finally {
      _free(iter.address);
      lib._messageUnref(msg);
    }
    // 地址非 0 即注册成功（错误应答/失败时原生返回 NULL 指针）。
    if (reply.address != 0) lib._messageUnref(reply);
    return reply.address != 0;
  }

  void _pumpTick() {
    final lib = _lib;
    if (lib == null || _disposed || _conn.address == 0) return;
    try {
      // 超时 0 = 非阻塞：读尽当前可用消息并分派（含自发自收的 Set 回环）。
      lib._connectionReadWriteDispatch(_conn, 0);
    } catch (_) {}
  }

  @override
  Future<void> updateIcon(Uint8List rgba, int width, int height) async {
    if (!_alive || _disposed) return;
    if (width <= 0 || height <= 0 || rgba.length < width * height * 4) return;
    // RGBA（自上而下）→ SNI pixmap 字节序 ARGB；行序不变（自上而下）。
    final argb = Uint8List(width * height * 4);
    for (var i = 0; i < argb.length; i += 4) {
      argb[i] = rgba[i + 3]; // A
      argb[i + 1] = rgba[i]; // R
      argb[i + 2] = rgba[i + 1]; // G
      argb[i + 3] = rgba[i + 2]; // B
    }
    _pixmap = argb;
    _pixmapW = width;
    _pixmapH = height;
    // 节流：快于 500ms 的更新合并，到点只发最新一帧。
    final wait =
        _kIconMinIntervalMs -
        (DateTime.now().millisecondsSinceEpoch - _lastPushMs);
    if (wait <= 0) {
      _publishIcon();
    } else {
      _iconTimer ??= Timer(Duration(milliseconds: wait), _publishIcon);
    }
  }

  void _publishIcon() {
    _iconTimer = null;
    if (!_alive || _disposed) return;
    _lastPushMs = DateTime.now().millisecondsSinceEpoch;
    // 经 Properties.Set 回环发布：处理器应答并广播变更信号。
    _publish(
      'IconPixmap',
      'a(iiay)',
      (v) => _writePixmap(v, _pixmap, _pixmapW, _pixmapH),
    );
  }

  @override
  Future<void> setTooltip(String text) async {
    if (!_alive || _disposed) return;
    _tooltip = text;
    _publish('ToolTip', '(sa(iiay)ss)', (v) => _writeTooltip(v, text));
  }

  @override
  void setOnClick(void Function()? cb) {
    // SNI 激活信号（Activate/SecondaryActivate 方法调用）处理从略：
    // 本环境无法验证各 watcher 行为，故仅保留接口、不做注册。
  }

  /// 向自身发送 Properties.Set（回环）：_onMessage 的 Set 分支应答并广播
  /// PropertiesChanged/NewIcon 等；属性值已由发布方先行写入内部状态。
  void _publish(
    String prop,
    String variantSig,
    void Function(Pointer<_DBusMessageIter> v) write,
  ) {
    final lib = _lib!;
    if (_conn.address == 0) return;
    final cD = _cstr(_uniqueName),
        cP = _cstr(_objectPath),
        cI = _cstr(_kProps),
        cM = _cstr('Set');
    final msg = lib._messageNewMethodCall(cD, cP, cI, cM);
    _free(cD.address);
    _free(cP.address);
    _free(cI.address);
    _free(cM.address);
    if (msg.address == 0) return;
    final iter = _iter();
    Pointer<_DBusMessageIter>? v;
    try {
      lib._iterInitAppend(msg, iter);
      _appendStr(iter, _kSni);
      _appendStr(iter, prop);
      v = _iter();
      _open(iter, _tVariant, variantSig, v);
      write(v);
      lib._iterCloseContainer(iter, v);
      lib._connectionSend(_conn, msg, _nullU64);
    } catch (_) {
    } finally {
      if (v != null) _free(v.address);
      _free(iter.address);
      lib._messageUnref(msg);
    }
  }

  /// 写 a(iiay) 图标像素（单个结构体元素：宽、高、ARGB 字节数组）。
  void _writePixmap(Pointer<_DBusMessageIter> v, Uint8List argb, int w, int h) {
    final lib = _lib!;
    final arr = _iter();
    final st = _iter();
    final bytes = _iter();
    final i32 = _zeroed(8);
    final data = _bytes(argb);
    final slot = _zeroed(16);
    try {
      _open(v, _tArray, '(iiay)', arr);
      _open(arr, _tStruct, null, st);
      i32.cast<Int32>().value = w;
      lib._iterAppendBasic(st, _tInt32, i32.cast<Void>());
      i32.cast<Int32>().value = h;
      lib._iterAppendBasic(st, _tInt32, i32.cast<Void>());
      _open(st, _tArray, 'y', bytes);
      slot.cast<Pointer<Void>>().value = data.cast<Void>();
      lib._iterAppendFixedArray(
        bytes,
        _tByte,
        slot.cast<Pointer<Void>>(),
        argb.length,
      );
      lib._iterCloseContainer(st, bytes);
      lib._iterCloseContainer(arr, st);
      lib._iterCloseContainer(v, arr);
    } finally {
      _free(bytes.address);
      _free(st.address);
      _free(arr.address);
      _free(i32.address);
      _free(data.address);
      _free(slot.address);
    }
  }

  /// 写 ToolTip 值，规格形式 (sa(iiay)ss)：(图标名, 像素列表[空], 标题,
  /// 副标题)。单行提示放“标题”位（Plasma 以 ToolTipTitle 显示）。
  void _writeTooltip(Pointer<_DBusMessageIter> v, String text) {
    final lib = _lib!;
    final st = _iter();
    final imgs = _iter();
    try {
      _open(v, _tStruct, null, st);
      _appendStr(st, ''); // 图标名
      _open(st, _tArray, '(iiay)', imgs); // 空像素列表
      lib._iterCloseContainer(st, imgs);
      _appendStr(st, text); // 标题（主提示文本）
      _appendStr(st, ''); // 副标题
      lib._iterCloseContainer(v, st);
    } finally {
      _free(imgs.address);
      _free(st.address);
    }
  }

  /// 向 [container] 写入属性 [prop] 的 variant 当前值；未知属性返回 false。
  bool _writePropVariant(Pointer<_DBusMessageIter> container, String prop) {
    final lib = _lib!;
    final vi = _iter();
    try {
      String? staticStr;
      if (prop == 'Category') {
        staticStr = 'ApplicationStatus';
      } else if (prop == 'Id') {
        staticStr = _objectId;
      } else if (prop == 'Title') {
        staticStr = _itemTitle;
      } else if (prop == 'IconName') {
        staticStr = '';
      } else if (prop == 'Status') {
        staticStr = 'Active';
      }
      if (staticStr != null) {
        _open(container, _tVariant, 's', vi);
        _appendStr(vi, staticStr);
      } else if (prop == 'IconPixmap') {
        _open(container, _tVariant, 'a(iiay)', vi);
        _writePixmap(vi, _pixmap, _pixmapW, _pixmapH);
      } else if (prop == 'ToolTip') {
        _open(container, _tVariant, '(sa(iiay)ss)', vi);
        _writeTooltip(vi, _tooltip);
      } else if (prop == 'ItemIsMenu') {
        _open(container, _tVariant, 'b', vi);
        final b = _zeroed(8);
        b.cast<Int32>().value = 0; // false
        lib._iterAppendBasic(vi, _tBool, b.cast<Void>());
        _free(b.address);
      } else {
        return false;
      }
      lib._iterCloseContainer(container, vi);
      return true;
    } finally {
      _free(vi.address);
    }
  }

  /// 对象路径消息入口（isolate 本地 NativeCallable，同步回调）。
  /// 任何异常都就地吞掉，绝不让 Dart 异常穿透回 libdbus 导致进程崩溃。
  int _onMessage(
    Pointer<_DBusConnection> connection,
    Pointer<_DBusMessage> message,
    Pointer<Void> userData,
  ) {
    // libdbus 期望 DBusHandlerResult（int）：非 HANDLED 会对已应答的
    // 调用再补发一个 UNKNOWN_METHOD 错误回包。恒返回 1（HANDLED）。
    try {
      final lib = _lib;
      if (lib == null || _disposed) return 1;
      final iface = _toStr(lib._messageGetInterface(message));
      final member = _toStr(lib._messageGetMember(message));
      if (iface == _kProps) {
        if (member == 'Get') {
          _handleGet(message);
        } else if (member == 'Set') {
          _handleSet(message);
        } else if (member == 'GetAll') {
          _handleGetAll(message);
        } else {
          _replyError(
            message,
            'org.freedesktop.DBus.Error.UnknownMethod',
            '未知方法 $member',
          );
        }
      } else if (iface == _kIntrospect) {
        if (member == 'Introspect') {
          _handleIntrospect(message);
        } else {
          _replyError(
            message,
            'org.freedesktop.DBus.Error.UnknownMethod',
            '未知方法 $member',
          );
        }
      } else {
        _replyError(
          message,
          'org.freedesktop.DBus.Error.UnknownInterface',
          '未知接口 $iface',
        );
      }
    } catch (_) {}
    return 1;
  }

  void _handleGet(Pointer<_DBusMessage> msg) {
    final lib = _lib!;
    final iter = _iter();
    Pointer<_DBusMessage> reply = _nullMsg;
    try {
      if (lib._iterInit(msg, iter) == 0) {
        _replyError(msg, 'org.freedesktop.DBus.Error.InvalidArgs', 'Get 参数缺失');
        return;
      }
      _readStrArg(iter); // 接口名，不校验
      lib._iterNext(iter);
      final prop = _readStrArg(iter);
      final r = lib._messageNewMethodReturn(msg);
      if (r.address == 0) return;
      reply = r;
      final ri = _iter();
      bool ok = false;
      try {
        lib._iterInitAppend(reply, ri);
        ok = _writePropVariant(ri, prop);
      } finally {
        _free(ri.address);
      }
      if (ok) {
        lib._connectionSend(_conn, reply, _nullU64);
      } else {
        _replyError(
          msg,
          'org.freedesktop.DBus.Error.InvalidArgs',
          '未知属性 $prop',
        );
      }
    } catch (_) {
    } finally {
      _free(iter.address);
      if (reply.address != 0) lib._messageUnref(reply);
    }
  }

  /// Properties.GetAll（D-Bus 规范强制要求，SNI 宿主可能注册后拉取一次）：
  /// 应答 a{sv}，逐属性复用 [_writePropVariant]。
  void _handleGetAll(Pointer<_DBusMessage> msg) {
    final lib = _lib!;
    const props = [
      'Category',
      'Id',
      'Title',
      'IconName',
      'Status',
      'IconPixmap',
      'ToolTip',
      'ItemIsMenu',
    ];
    final reply = lib._messageNewMethodReturn(msg);
    if (reply.address == 0) return;
    final iter = _iter();
    try {
      lib._iterInitAppend(reply, iter);
      // a{sv}：数组容器 + 元素签名 "{sv}"。
      final di = _iter();
      _open(iter, _tArray, '{sv}', di);
      for (final prop in props) {
        final ei = _iter();
        _open(di, _tDictEntry, null, ei);
        final ks = _cstr(prop);
        lib._iterAppendBasic(ei, _tString, ks.cast<Void>());
        _free(ks.address);
        _writePropVariant(ei, prop);
        lib._iterCloseContainer(di, ei);
        _free(ei.address);
      }
      lib._iterCloseContainer(iter, di);
      _free(di.address);
      lib._connectionSend(_conn, reply, _nullU64);
    } catch (_) {
    } finally {
      // 消息所有权单次释放（send 不消耗消息）。
      lib._messageUnref(reply);
      _free(iter.address);
    }
  }

  void _handleSet(Pointer<_DBusMessage> msg) {
    final lib = _lib!;
    final iter = _iter();
    try {
      if (lib._iterInit(msg, iter) == 0) {
        _replyError(msg, 'org.freedesktop.DBus.Error.InvalidArgs', 'Set 参数缺失');
        return;
      }
      _readStrArg(iter); // 接口名，不校验
      lib._iterNext(iter);
      final prop = _readStrArg(iter);
      // 值已由本进程发布路径先行写入内部状态；此处应答并广播变更
      // （外部 Set 一律忽略，SNI 属性本就只读）。
      final reply = lib._messageNewMethodReturn(msg);
      if (reply.address != 0) {
        lib._connectionSend(_conn, reply, _nullU64);
        lib._messageUnref(reply);
      }
      _emitChanged(prop);
      // KDE/GNOME 宿主还监听 SNI 接口自身的信号来刷新显示。
      if (prop == 'IconPixmap') {
        _emitSniSignal('NewIcon');
      } else if (prop == 'ToolTip') {
        _emitSniSignal('NewToolTip');
      }
    } catch (_) {
    } finally {
      _free(iter.address);
    }
  }

  /// 最小内省：仅声明三个接口（属性/方法明细从略）。
  void _handleIntrospect(Pointer<_DBusMessage> msg) {
    final lib = _lib!;
    const xml =
        '<node>'
        '<interface name="org.freedesktop.DBus.Introspectable"/>'
        '<interface name="org.freedesktop.DBus.Properties"/>'
        '<interface name="org.kde.StatusNotifierItem"/>'
        '</node>';
    final reply = lib._messageNewMethodReturn(msg);
    if (reply.address == 0) return;
    final iter = _iter();
    try {
      lib._iterInitAppend(reply, iter);
      _appendStr(iter, xml);
      lib._connectionSend(_conn, reply, _nullU64);
    } catch (_) {
    } finally {
      _free(iter.address);
      lib._messageUnref(reply);
    }
  }

  /// 发 PropertiesChanged 信号：(s 接口, a{sv} 变更项, ay 失效项[空])。
  void _emitChanged(String prop) {
    final lib = _lib!;
    if (_conn.address == 0) return;
    final cP = _cstr(_objectPath),
        cI = _cstr(_kProps),
        cM = _cstr('PropertiesChanged');
    final msg = lib._messageNewSignal(cP, cI, cM);
    _free(cP.address);
    _free(cI.address);
    _free(cM.address);
    if (msg.address == 0) return;
    final iter = _iter();
    try {
      lib._iterInitAppend(msg, iter);
      _appendStr(iter, _kSni); // 属性所属接口
      final dict = _iter();
      _open(iter, _tArray, '{sv}', dict);
      final entry = _iter();
      _open(dict, _tDictEntry, null, entry);
      _appendStr(entry, prop);
      _writePropVariant(entry, prop); // 值（含 variant 容器）
      lib._iterCloseContainer(dict, entry);
      _free(entry.address);
      lib._iterCloseContainer(iter, dict);
      _free(dict.address);
      final inv = _iter(); // 空的失效列表
      _open(iter, _tArray, 'y', inv);
      lib._iterCloseContainer(iter, inv);
      _free(inv.address);
      lib._connectionSend(_conn, msg, _nullU64);
    } catch (_) {
    } finally {
      _free(iter.address);
      lib._messageUnref(msg);
    }
  }

  /// 发 org.kde.StatusNotifierItem 接口上的无参信号（NewIcon/NewToolTip）。
  void _emitSniSignal(String member) {
    final lib = _lib!;
    if (_conn.address == 0) return;
    final cP = _cstr(_objectPath), cI = _cstr(_kSni), cM = _cstr(member);
    final msg = lib._messageNewSignal(cP, cI, cM);
    _free(cP.address);
    _free(cI.address);
    _free(cM.address);
    if (msg.address == 0) return;
    try {
      lib._connectionSend(_conn, msg, _nullU64);
    } catch (_) {
    } finally {
      lib._messageUnref(msg);
    }
  }

  void _replyError(Pointer<_DBusMessage> msg, String name, String text) {
    final lib = _lib!;
    if (_conn.address == 0) return;
    final cN = _cstr(name), cT = _cstr(text);
    final err = lib._messageNewError(msg, cN, cT);
    _free(cN.address);
    _free(cT.address);
    if (err.address == 0) return;
    lib._connectionSend(_conn, err, _nullU64);
    lib._messageUnref(err);
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await _teardown();
  }

  /// 释放全部原生资源；start 失败路径与 dispose 共用。
  Future<void> _teardown() async {
    _alive = false;
    _pump?.cancel();
    _pump = null;
    _iconTimer?.cancel();
    _iconTimer = null;
    final lib = _lib;
    try {
      if (lib != null && _conn.address != 0) {
        // 关闭连接即完成注销：watcher 见唯一总线名消失会自动移除该项
        // （NameOwnerChanged），无需显式 Unregister。
        lib._connectionClose(_conn);
      }
    } catch (_) {}
    _conn = Pointer<_DBusConnection>.fromAddress(0);
    // 先关回调再释放 vtable，避免悬垂函数指针。
    _callable?.close();
    _callable = null;
    if (_vtable.address != 0) {
      _free(_vtable.address);
      _vtable = Pointer<_ObjectPathVTable>.fromAddress(0);
    }
  }

  // ---- 内存与字符串工具（分配一律走 libc malloc，调用方负责释放）----

  Pointer<Void> get _nullVoid => Pointer<Void>.fromAddress(0);
  Pointer<Uint64> get _nullU64 => Pointer<Uint64>.fromAddress(0);
  Pointer<_DBusMessage> get _nullMsg => Pointer<_DBusMessage>.fromAddress(0);

  void _free(int address) => _lib!._free(Pointer<Void>.fromAddress(address));

  /// 复制为 NUL 结尾的 C 字符串。
  Pointer<Uint8> _cstr(String s) {
    final bytes = utf8.encode(s);
    final p = Pointer<Uint8>.fromAddress(_lib!._malloc(bytes.length + 1));
    final t = p.asTypedList(bytes.length + 1);
    t.setRange(0, bytes.length, bytes);
    t[bytes.length] = 0;
    return p;
  }

  /// 分配并清零 n 字节（fillRange 必须显式传 0，否则运行时抛异常）。
  Pointer<Uint8> _zeroed(int n) {
    final p = Pointer<Uint8>.fromAddress(_lib!._malloc(n));
    p.asTypedList(n).fillRange(0, n, 0);
    return p;
  }

  /// 复制像素字节到原生内存。
  Pointer<Uint8> _bytes(Uint8List src) {
    final p = Pointer<Uint8>.fromAddress(
      _lib!._malloc(src.isEmpty ? 1 : src.length),
    );
    if (src.isNotEmpty) p.asTypedList(src.length).setAll(0, src);
    return p;
  }

  /// 分配 96 字节清零缓冲充当 DBusMessageIter。
  Pointer<_DBusMessageIter> _iter() => _zeroed(96).cast<_DBusMessageIter>();

  /// 读取 libdbus 持有的 C 字符串（勿释放）。
  String _toStr(Pointer<Uint8> p) {
    if (p.address == 0) return '';
    final out = <int>[];
    for (var i = 0; i < 65536; i++) {
      final b = p[i];
      if (b == 0) break;
      out.add(b);
    }
    return utf8.decode(out, allowMalformed: true);
  }

  /// 追加字符串参数（libdbus 会拷贝内容）。
  void _appendStr(Pointer<_DBusMessageIter> it, String s) {
    final c = _cstr(s);
    _lib!._iterAppendBasic(it, _tString, c.cast<Void>());
    _free(c.address);
  }

  /// 打开容器（签名会被 libdbus 拷贝进消息，已对照源码核实，可立即释放）。
  void _open(
    Pointer<_DBusMessageIter> it,
    int type,
    String? sig,
    Pointer<_DBusMessageIter> sub,
  ) {
    if (sig == null) {
      _lib!._iterOpenContainer(it, type, _nullU8, sub);
    } else {
      final c = _cstr(sig);
      _lib!._iterOpenContainer(it, type, c, sub);
      _free(c.address);
    }
  }

  /// 读取下一个字符串参数并转为 Dart 字符串。
  String _readStrArg(Pointer<_DBusMessageIter> iter) {
    final lib = _lib!;
    // get_basic 对字符串参数写入的是 char*（8 字节），需再解引用。
    final b = _zeroed(16);
    lib._iterGetBasic(iter, _tString, b.cast<Void>());
    final s = _toStr(b.cast<Pointer<Uint8>>().value);
    _free(b.address);
    return s;
  }
}

Pointer<Uint8> get _nullU8 => Pointer<Uint8>.fromAddress(0);

/// 平台工厂（tray_create.dart 按 Platform 分发调用）。
/// [id]：0=CPU、1=GPU、2=内存；每个实例对应一个独立的 SNI 托盘项。
TrayBackend? createTrayBackendLinux(int id) =>
    _LinuxTrayBackend(id < 0 ? 0 : (id > 2 ? 2 : id));
