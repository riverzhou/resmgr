import 'dart:ffi';
import 'dart:io';

import '../../util/shell.dart';

/// 外部命令统一经 Shell（超时主动 kill，避免孤儿进程/永久挂起）。
const Shell _sh = Shell();

/// 纯 FFI Windows 系统信息：PDH 计数器（pdh.dll）、kernel32 内存/磁盘/
/// 电源/核数、ntdll 版本、注册表 CPU 名/频率。零 PowerShell。
///
/// PDH 用 **PdhAddEnglishCounter**（英文计数器名，与系统语言无关）；实例名用
/// PdhEnumObjectItemsW 枚举（实际名称），中文系统不再依赖 Get-Counter 的
/// 本地化表头。

/// PDH_FMT_COUNTERVALUE：CStatus(4) + 对齐 + union(double @8)。
final class PdhFmtValue extends Struct {
  @Uint32()
  external int cStatus;
  @Uint32()
  // ignore: unused_field
  external int _pad;
  @Double()
  external double doubleValue;
}

final class MEMORYSTATUSEX extends Struct {
  @Uint32()
  external int length;
  @Uint32()
  external int memoryLoad;
  @IntPtr()
  external int totalPhys;
  @IntPtr()
  external int availPhys;
  @IntPtr()
  external int totalPageFile;
  @IntPtr()
  external int availPageFile;
  @IntPtr()
  external int totalVirtual;
  @IntPtr()
  external int availVirtual;
  @IntPtr()
  external int availExtendedVirtual;
}

final class PowerStatusRaw extends Struct {
  @Uint8()
  external int acLineStatus;
  @Uint8()
  external int batteryFlag;
  @Uint8()
  external int batteryLifePercent;
  @Uint8()
  external int reserved1;
  @Uint32()
  external int batteryLifeTime;
  @Uint32()
  external int batteryFullLifeTime;
}

final class SystemInfoRaw extends Struct {
  @Uint32()
  external int dwOemId;
  @Uint32()
  external int dwPageSize;
  @IntPtr()
  external int lpMinimumApplicationAddress;
  @IntPtr()
  external int lpMaximumApplicationAddress;
  @IntPtr()
  external int dwActiveProcessorMask;
  @Uint32()
  external int dwNumberOfProcessors;
  @Uint32()
  external int dwProcessorType;
  @Uint32()
  external int dwAllocationGranularity;
  @Uint16()
  external int wProcessorLevel;
  @Uint16()
  external int wProcessorRevision;
}

/// SYSTEM_LOGICAL_PROCESSOR_INFORMATION：Mask(8)+Relationship(4)+对齐(4)+
/// union(8) = 24 字节。
final class LogicalProcessorInfo extends Struct {
  @IntPtr()
  external int processorMask;
  @Uint32()
  external int relationship;
  @Uint32()
  // ignore: unused_field
  external int _pad;
  @IntPtr()
  external int unionValue;
}

final class OsVersionInfoRaw extends Struct {
  @Uint32()
  external int dwOSVersionInfoSize;
  @Uint32()
  external int dwMajorVersion;
  @Uint32()
  external int dwMinorVersion;
  @Uint32()
  external int dwBuildNumber;
  @Uint32()
  external int dwPlatformId;
}

// ---- 原生内存池：PDH 专用 1MB，杂项 64KB（VirtualAlloc 自分配）----

class _Pool {
  _Pool(this.capacity);

  final int capacity;
  int base = 0;
  int used = 0;

  int alloc(int size) {
    if (base == 0) {
      final k32 = DynamicLibrary.open('kernel32.dll');
      final va = k32
          .lookupFunction<
            IntPtr Function(IntPtr, IntPtr, Uint32, Uint32),
            int Function(int, int, int, int)
          >('VirtualAlloc');
      base = va(0, capacity, 0x1000, 0x04); // MEM_COMMIT | RW
      used = 0;
    }
    if (base == 0) return 0;
    final padded = (size + 15) & ~15;
    if (used + padded > capacity) return 0; // 溢出保护
    final p = base + used;
    used += padded;
    return p;
  }
}

final _Pool _pdhPool = _Pool(1 << 20);
// 杂项池 256KB：每网卡注册表读占 ~8KB（_regStr 固定块），64KB 在
// 多网卡机上很快耗尽 → 整组网卡静默丢失；扩容到实用上限并保留溢出
// 返回 0 的优雅降级。
final _Pool _miscPool = _Pool(256 << 10);

int _misc(int size) => _miscPool.alloc(size);

/// 每次采集调用前复位池游标（池跨调用复用）。
void _miscReset() => _miscPool.used = 0;

/// 向杂项池写一个 W 串（NUL 结尾），返回地址。
int _wstrMisc(String s) {
  final p = _misc((s.length + 1) * 2);
  final ptr = Pointer<Uint16>.fromAddress(p);
  final codes = s.codeUnits;
  for (var i = 0; i < codes.length; i++) {
    ptr[i] = codes[i];
  }
  ptr[codes.length] = 0;
  return p;
}

// ---- PDH ----

class _PdhLib {
  late final int Function(int, int, Pointer<IntPtr>) open;
  late final int Function(int, int, int, Pointer<IntPtr>) addEnglish;
  late final int Function(int) collect;
  late final int Function(int, int, int, Pointer<PdhFmtValue>) formatted;
  late final int Function(int) close;

  _PdhLib() {
    final d = DynamicLibrary.open('pdh.dll');
    open = d
        .lookupFunction<
          IntPtr Function(IntPtr, IntPtr, Pointer<IntPtr>),
          int Function(int, int, Pointer<IntPtr>)
        >('PdhOpenQueryW');
    addEnglish = d
        .lookupFunction<
          IntPtr Function(IntPtr, IntPtr, IntPtr, Pointer<IntPtr>),
          int Function(int, int, int, Pointer<IntPtr>)
        >('PdhAddEnglishCounterW');
    collect = d.lookupFunction<Int32 Function(IntPtr), int Function(int)>(
      'PdhCollectQueryData',
    );
    formatted = d
        .lookupFunction<
          Int32 Function(IntPtr, Uint32, IntPtr, Pointer<PdhFmtValue>),
          int Function(int, int, int, Pointer<PdhFmtValue>)
        >('PdhGetFormattedCounterValue');
    close = d.lookupFunction<Int32 Function(IntPtr), int Function(int)>(
      'PdhCloseQuery',
    );
  }
}

const _pdhFmtDouble = 0x200;

/// PDH 查询缓冲布局（1MB 池）：
/// [0,4K) 杂项（值结构 @2K）；[4K,68K) 计数器名表；[68K,196K) 实例表；
/// [196K,1M) 路径字符串环。
const _pdhValueOff = 2048;
const _pdhStrOff = 196 * 1024;

class _PdhQuery {
  _PdhQuery._(this.lib, this.handle, this.buf);

  final _PdhLib lib;
  final int handle;
  final int buf;
  int _strUsed = 0;

  int _wstr(String s) {
    final need = (s.length + 1) * 2;
    if (_strUsed + need > (1 << 20) - _pdhStrOff - 8) _strUsed = 0;
    final p = buf + _pdhStrOff + _strUsed;
    _strUsed += need + 8;
    final ptr = Pointer<Uint16>.fromAddress(p);
    final codes = s.codeUnits;
    for (var i = 0; i < codes.length; i++) {
      ptr[i] = codes[i];
    }
    ptr[codes.length] = 0;
    return p;
  }

  /// 枚举对象实例名（detail list）。

  int collect() => lib.collect(handle);

  double? value(int counter) {
    final v = Pointer<PdhFmtValue>.fromAddress(buf + _pdhValueOff);
    final code = lib.formatted(counter, _pdhFmtDouble, 0, v);
    if (code != 0 || v.ref.cStatus != 0) return null;
    return v.ref.doubleValue;
  }

  void close() => lib.close(handle);
}

/// 一次 PDH 采样窗口的全部速率读数。
class PdhRate {
  double cpuTotal = 0;
  final Map<int, double> cpuByIndex = {};
  final Map<String, double> diskRead = {};
  final Map<String, double> diskWrite = {};
  final List<({String instance, double value})> gpuEngines = [];
  final List<({String instance, double value})> gpuMem = [];
}

/// 一次完整采样：开查询 → 枚举实例+添加英文计数器 → 两次 collect（间隔
/// [window]）→ 读数 → 关查询。失败返回 null。
Future<PdhRate?> pdhFetchRates({
  Duration window = const Duration(milliseconds: 700),
  int logicalCores = 1,
}) async {
  if (!Platform.isWindows) return null;
  try {
    _pdhPool.used = 0; // 池跨调用复用，每次复位游标
    final lib = _PdhLib();
    final buf = _pdhPool.alloc(1 << 20);
    if (buf == 0) return null;
    final qPtr = Pointer<IntPtr>.fromAddress(buf);
    qPtr.value = 0;
    if (lib.open(0, 0, qPtr) != 0) return null;
    final q = qPtr.value;
    if (q == 0) return null;
    final query = _PdhQuery._(lib, q, buf);
    final rate = PdhRate();
    final pending = <(int, void Function(double))>[];

    // 本机 PdhEnumObjectItemsW 不可用（返回异常码），改用确定实例名：
    // Processor(_Total)+编号核。磁盘速率走 typeperf、网络走 GetIfEntry。
    var slotUsed = 512;
    void add(String path, void Function(int handle) on) {
      // 句柄槽区 [512, _pdhValueOff) 越界守卫：超大规模核心数时优雅
      // 跳过其余计数器（null 降级），不踩坏值区。
      if (slotUsed + 8 > _pdhValueOff) return;
      final hPtr = Pointer<IntPtr>.fromAddress(buf + slotUsed);
      slotUsed += 8;
      // addEnglish 偶发报错，重试几次。
      for (var attempt = 0; attempt < 3; attempt++) {
        hPtr.value = 0;
        final ac = lib.addEnglish(q, query._wstr(path), 0, hPtr);
        if (ac == 0 && hPtr.value != 0) {
          on(hPtr.value);
          return;
        }
      }
    }

    add(r'\Processor(_Total)\% Processor Time', (h) {
      pending.add((h, (v) => rate.cpuTotal = v));
    });
    for (var i = 0; i < logicalCores; i++) {
      final idx = i;
      add('\\Processor($idx)\\% Processor Time', (h) {
        pending.add((h, (v) => rate.cpuByIndex[idx] = v));
      });
    }

    try {
      // collect 返回值必须检查：失败时静默产出坏值/零值。
      if (query.collect() != 0) return null;
      await Future<void>.delayed(window);
      if (query.collect() != 0) return null;
      for (final (h, on) in pending) {
        final v = query.value(h);
        if (v != null) on(v);
      }
      return rate;
    } finally {
      // 异常路径也关闭查询句柄。
      query.close();
    }
  } catch (_) {
    return null;
  }
}

// ---- kernel32 / ntdll / 注册表 ----

final class WinMem {
  final int totalMiB;
  final int freeMiB;
  const WinMem(this.totalMiB, this.freeMiB);
}

/// GlobalMemoryStatusEx：物理内存总量/可用量（MiB）。失败返回 null。
WinMem? winMemoryStatus() {
  _miscReset();
  if (!Platform.isWindows) return null;
  try {
    final k32 = DynamicLibrary.open('kernel32.dll');
    final fn = k32
        .lookupFunction<
          Bool Function(Pointer<MEMORYSTATUSEX>),
          bool Function(Pointer<MEMORYSTATUSEX>)
        >('GlobalMemoryStatusEx');
    final p = Pointer<MEMORYSTATUSEX>.fromAddress(_misc(64));
    p.ref.length = sizeOf<MEMORYSTATUSEX>();
    if (!fn(p)) return null;
    return WinMem(
      p.ref.totalPhys ~/ (1024 * 1024),
      p.ref.availPhys ~/ (1024 * 1024),
    );
  } catch (_) {
    return null;
  }
}

final class WinVolume {
  final String letter;
  final int size;
  final int free;
  const WinVolume(this.letter, this.size, this.free);
}

/// GetLogicalDrives + GetDiskFreeSpaceExW：各卷容量/空闲。失败返回空表。
List<WinVolume> winVolumes() {
  _miscReset();
  if (!Platform.isWindows) return [];
  try {
    final k32 = DynamicLibrary.open('kernel32.dll');
    final maskFn = k32.lookupFunction<Uint32 Function(), int Function()>(
      'GetLogicalDrives',
    );
    final freeFn = k32
        .lookupFunction<
          Bool Function(
            IntPtr,
            Pointer<IntPtr>,
            Pointer<IntPtr>,
            Pointer<IntPtr>,
          ),
          bool Function(int, Pointer<IntPtr>, Pointer<IntPtr>, Pointer<IntPtr>)
        >('GetDiskFreeSpaceExW');
    final mask = maskFn();
    if (mask == 0) return [];
    final base = _misc(32);
    final avail = Pointer<IntPtr>.fromAddress(base);
    final total = Pointer<IntPtr>.fromAddress(base + 8);
    final totalFree = Pointer<IntPtr>.fromAddress(base + 16);
    final out = <WinVolume>[];
    for (var i = 0; i < 26; i++) {
      if ((mask & (1 << i)) == 0) continue;
      final letter = String.fromCharCode(65 + i);
      final path = _wstrMisc('$letter:\\');
      avail.value = 0;
      total.value = 0;
      totalFree.value = 0;
      if (freeFn(path, avail, total, totalFree) && total.value > 0) {
        out.add(WinVolume(letter, total.value, avail.value));
      }
    }
    return out;
  } catch (_) {
    return [];
  }
}

final class WinPower {
  final bool ac;
  final int flag;
  final int percent;
  final int lifeSec;
  final int fullSec;
  const WinPower(this.ac, this.flag, this.percent, this.lifeSec, this.fullSec);
}

/// GetSystemPowerStatus：电池/电源状态。失败返回 null。
WinPower? winPowerStatus() {
  _miscReset();
  if (!Platform.isWindows) return null;
  try {
    final k32 = DynamicLibrary.open('kernel32.dll');
    final fn = k32
        .lookupFunction<
          Bool Function(Pointer<PowerStatusRaw>),
          bool Function(Pointer<PowerStatusRaw>)
        >('GetSystemPowerStatus');
    final p = Pointer<PowerStatusRaw>.fromAddress(_misc(16));
    if (!fn(p)) return null;
    return WinPower(
      p.ref.acLineStatus == 1,
      p.ref.batteryFlag,
      p.ref.batteryLifePercent,
      p.ref.batteryLifeTime,
      p.ref.batteryFullLifeTime,
    );
  } catch (_) {
    return null;
  }
}

final class WinSys {
  final String osName;
  final String cpuName;
  final int? freqMhz;
  final int logicalCores;
  final int? physicalCores;
  final int uptimeMs;
  const WinSys(
    this.osName,
    this.cpuName,
    this.freqMhz,
    this.logicalCores,
    this.physicalCores,
    this.uptimeMs,
  );
}

/// 网络接口流量计数（GetIfEntry / MIB_IFROW，纯 FFI）。
final class WinNet {
  const WinNet({
    required this.iface,
    required this.devName,
    required this.inOctets,
    required this.outOctets,
  });

  final String iface;

  /// 网卡硬件设备名（注册表 DriverDesc），与连接友好名并列展示。
  final String devName;
  final int inOctets;
  final int outOctets;
}

String _readW(Pointer<Uint16> p, int maxChars) {
  final l = p.asTypedList(maxChars);
  var end = 0;
  while (end < l.length && l[end] != 0) {
    end++;
  }
  return String.fromCharCodes(l.sublist(0, end));
}

/// 注册表 REG_SZ 读取（HKLM 绝对路径）。失败返回 null。
String? _regStr(String path, String value) {
  try {
    final adv = DynamicLibrary.open('advapi32.dll');
    final regOpen = adv
        .lookupFunction<
          Int32 Function(IntPtr, IntPtr, Uint32, Uint32, Pointer<IntPtr>),
          int Function(int, int, int, int, Pointer<IntPtr>)
        >('RegOpenKeyExW');
    final regQuery = adv
        .lookupFunction<
          Int32 Function(
            IntPtr,
            IntPtr,
            IntPtr,
            IntPtr,
            Pointer<Uint8>,
            Pointer<Uint32>,
          ),
          int Function(int, int, int, int, Pointer<Uint8>, Pointer<Uint32>)
        >('RegQueryValueExW');
    final regClose = adv
        .lookupFunction<Int32 Function(IntPtr), int Function(int)>(
          'RegCloseKey',
        );
    final buf = _misc(8192);
    if (buf == 0) return null;
    int wstr(String v, int off) {
      final ptr = Pointer<Uint16>.fromAddress(buf + off);
      final codes = v.codeUnits;
      for (var i = 0; i < codes.length; i++) {
        ptr[i] = codes[i];
      }
      ptr[codes.length] = 0;
      return buf + off;
    }

    const hklm = -2147483646;
    final keyBuf = buf + 4096;
    final keyPtr = Pointer<IntPtr>.fromAddress(keyBuf);
    keyPtr.value = 0;
    if (regOpen(hklm, wstr(path, 0), 0, 0x20019, keyPtr) != 0) return null;
    final len = Pointer<Uint32>.fromAddress(keyBuf + 8);
    len.value = 1024;
    final data = buf + 6144;
    final rc = regQuery(
      keyPtr.value,
      wstr(value, 5632),
      0,
      0,
      Pointer<Uint8>.fromAddress(data),
      len,
    );
    regClose(keyPtr.value);
    if (rc != 0 || len.value == 0) return null;
    final s = _readW(Pointer<Uint16>.fromAddress(data), len.value ~/ 2);
    return s.isEmpty ? null : s;
  } catch (_) {
    return null;
  }
}

const _netClassGuid = r'{4d36e972-e325-11ce-bfc1-08002be10318}';

/// 适配器 (连接友好名, 硬件设备名)：Connection\Name + Class 键 DriverDesc。
/// 友好名缺失（回环/隧道/虚拟绑定）返回 null。
(String, String)? _ifNamePair(String adapterGuid) {
  final name = _regStr(
    r'SYSTEM\CurrentControlSet\Control\Network\' +
        _netClassGuid +
        r'\{' +
        adapterGuid +
        r'}\Connection',
    'Name',
  );
  if (name == null) return null;
  final dev =
      _regStr(
        r'SYSTEM\CurrentControlSet\Control\Class\' +
            _netClassGuid +
            r'\{' +
            adapterGuid +
            r'}',
        'DriverDesc',
      ) ??
      '';
  return (name, dev);
}

final Map<String, (String, String)> _nameCache = {};

/// GUID(大写) → WMI NetConnectionStatus；2=已连接。30s 缓存。
final Map<String, int> _connStatus = {};

/// wmic CSV 单行切分（引号感知状态机，纯函数便于测试）：wmic 对含逗号/
/// 空格等特殊字符的字段加双引号（内嵌引号不转义），裸按逗号切分会把
/// 「Name 含逗号的网卡」整行错切丢弃 → 该卡在严格过滤下被当无 WMI 行
/// 隐藏（D1）。引号内逗号不切分；包裹引号剥离。
List<String> splitWmicCsvLine(String line) {
  final out = <String>[];
  final buf = StringBuffer();
  var inQuotes = false;
  for (var i = 0; i < line.length; i++) {
    final c = line[i];
    if (c == '"') {
      inQuotes = !inQuotes;
    } else if (c == ',' && !inQuotes) {
      out.add(buf.toString());
      buf.clear();
    } else {
      buf.write(c);
    }
  }
  out.add(buf.toString());
  return out;
}

/// 网卡是否展示（纯函数，便于测试）：缓存非空时只保留
/// NetConnectionStatus==2（Connected，MSDN Win32_NetworkAdapter 枚举：
/// 0 断开 / 4 硬件不存在 / 5 硬件禁用 / 7 媒体断开等一律隐藏；隧道伪接口
/// 与幻影连接无 WMI 行 → st==null 同样隐藏）；缓存全空（wmic 缺失/失败）
/// 降级放行全部，避免网络页永久空白。
bool winNetKeepStatus(int? st, bool cacheEmpty) => cacheEmpty ? true : st == 2;

/// GUID(大写) → 网卡硬件名（Win32_NetworkAdapter.Name）。
final Map<String, String> _connNames = {};
DateTime? _connStatusAt;

/// 刷新网卡连接状态表（wmic，原生 exe）。失败保留旧值。
Future<void> winConnectedGuids() async {
  final now = DateTime.now();
  if (_connStatusAt != null &&
      now.difference(_connStatusAt!) < const Duration(seconds: 30)) {
    return;
  }
  try {
    final res = await _sh.runResult('wmic', [
      'path',
      'Win32_NetworkAdapter',
      'get',
      'NetConnectionStatus,GUID,Name',
      '/format:csv',
    ]);
    if (res == null || res.exitCode != 0) return;
    // wmic csv 首行可能是空行：取第一个非空行作表头。
    final lines = (res.stdout as String)
        .split(String.fromCharCode(10))
        .where((l) => l.trim().isNotEmpty)
        .toList();
    if (lines.isEmpty) return;
    final header = splitWmicCsvLine(lines.first.trim());
    final gi = header.indexOf('GUID');
    final si = header.indexOf('NetConnectionStatus');
    final ni = header.indexOf('Name');
    if (gi < 0 || si < 0) return;
    final map = <String, int>{};
    final names = <String, String>{};
    for (final l in lines.skip(1)) {
      final f = splitWmicCsvLine(l.trim());
      if (f.length != header.length) continue;
      final st = int.tryParse(f[si]);
      final g = f[gi].replaceAll('{', '').replaceAll('}', '').toUpperCase();
      if (st == null || g.isEmpty) continue;
      map[g] = st;
      if (ni >= 0 && f[ni].isNotEmpty) names[g] = f[ni];
    }
    if (map.isNotEmpty) {
      _connStatus
        ..clear()
        ..addAll(map);
      _connNames
        ..clear()
        ..addAll(names);
      _connStatusAt = now;
    }
  } catch (_) {
    // 保留旧缓存。
  }
}

/// 每卷背后的物理盘型号：wmic 关联类映射（卷→分区→物理盘→型号）。
/// 不走卷句柄 IOCTL（部分环境打开 \\.\X: 失败）。失败返回空表。
Future<Map<String, String>> winDiskModels() async {
  if (!Platform.isWindows) return const {};
  try {
    // WMI 引用形如 "\\HOST\root\cimv2:Win32_DiskDrive.DeviceID="\\.\PHYSICALDRIVE0","
    // —— 内含嵌套引号与逗号，不能按逗号切分，用正则逐个提取。
    final refRe = RegExp(r'Win32_(\w+)\.(\w+)="([^"]*)"');
    // 盘 DeviceID → 型号（行内无引号：Node,DeviceID,Model 余下全为 Model）。
    final drives = <String, String>{};
    {
      final res = await _sh.runResult('wmic', [
        'path',
        'Win32_DiskDrive',
        'get',
        'DeviceID,Model',
        '/format:csv',
      ]);
      if (res != null && res.exitCode == 0) {
        final lines = (res.stdout as String).split(String.fromCharCode(10));
        for (final l in lines.skip(1)) {
          final t = l.trim();
          if (t.isEmpty) continue;
          final i1 = t.indexOf(',');
          final i2 = t.indexOf(',', i1 + 1);
          if (i1 < 0 || i2 < 0) continue;
          final id = t.substring(i1 + 1, i2);
          final model = t.substring(i2 + 1);
          if (id.isNotEmpty && model.isNotEmpty) drives[id] = model;
        }
      }
    }

    // 分区 DeviceID → 盘 DeviceID。
    final partToDisk = <String, String>{};
    {
      final res = await _sh.runResult('wmic', [
        'path',
        'Win32_DiskDriveToDiskPartition',
        'get',
        'Antecedent,Dependent',
        '/format:csv',
      ]);
      if (res != null && res.exitCode == 0) {
        final lines = (res.stdout as String).split(String.fromCharCode(10));
        for (final l in lines.skip(1)) {
          final ms = refRe.allMatches(l).toList();
          if (ms.length < 2) continue;
          // 行序：Antecedent(盘) 在前，Dependent(分区) 在后。
          final disk = ms[0].group(3);
          final part = ms[1].group(3);
          if (disk == null || part == null) continue;
          partToDisk[part] = disk;
        }
      }
    }

    // 卷 DeviceID("C:") → 分区 DeviceID → 盘 → 型号。
    final out = <String, String>{};
    {
      final res = await _sh.runResult('wmic', [
        'path',
        'Win32_LogicalDiskToPartition',
        'get',
        'Antecedent,Dependent',
        '/format:csv',
      ]);
      if (res != null && res.exitCode == 0) {
        final lines = (res.stdout as String).split(String.fromCharCode(10));
        for (final l in lines.skip(1)) {
          final ms = refRe.allMatches(l).toList();
          if (ms.length < 2) continue;
          // 行序：Antecedent(分区) 在前，Dependent(卷) 在后。
          final part = ms[0].group(3);
          final vol = ms[1].group(3);
          if (part == null || vol == null) continue;
          final model = drives[partToDisk[part]];
          if (model == null || model.isEmpty) continue;
          // 卷引用值形如 "C:"；统一为盘符字母键。
          final key = vol.endsWith(':')
              ? vol.substring(0, vol.length - 1)
              : vol;
          out[key] = model.trim();
        }
      }
    }
    return out;
  } catch (_) {
    return const {};
  }
}

/// typeperf（原生 exe，非 PowerShell）采样磁盘读写速率（字节/秒）。
/// 约 2s（-si 1 -sc 2 取末样本）；失败返回空表。
Future<Map<String, (double read, double write)>> typeperfDiskRates() async {
  if (!Platform.isWindows) return const {};
  try {
    final letters = _logicalDrives();
    if (letters.isEmpty) return const {};
    final args = <String>[];
    for (final l in letters) {
      args.add('\\LogicalDisk($l):\\Disk Read Bytes/sec');
      args.add('\\LogicalDisk($l):\\Disk Write Bytes/sec');
    }
    args.addAll(['-si', '1', '-sc', '2']);
    // 经 cmd /c 启动：直接 spawn typeperf 在部分进程上下文里初始化失败；
    // 系统 PDH 状态不稳时偶发"没有有效计数器"，重试几次。
    var res = await _sh.runResult('cmd', [
      '/c',
      'typeperf',
      ...args,
    ], timeout: const Duration(seconds: 10));
    for (
      var attempt = 0;
      attempt < 2 && (res == null || res.exitCode != 0);
      attempt++
    ) {
      res = await _sh.runResult('cmd', [
        '/c',
        'typeperf',
        ...args,
      ], timeout: const Duration(seconds: 10));
    }
    if (res == null || res.exitCode != 0) return await _wmicDiskRates();
    final lines = (res.stdout as String).split('\n');
    String? last;
    for (final l in lines) {
      if (l.startsWith('"') && !l.startsWith('"(')) last = l;
    }
    if (last == null) return const {};
    final body = last.endsWith('"')
        ? last.substring(1, last.length - 1)
        : last.substring(1);
    final f = body.split('","');
    if (f.length < 1 + letters.length * 2) return const {};
    final out = <String, (double, double)>{};
    for (var i = 0; i < letters.length; i++) {
      out[letters[i]] = (
        double.tryParse(f[1 + i * 2]) ?? 0,
        double.tryParse(f[2 + i * 2]) ?? 0,
      );
    }
    return out;
  } catch (_) {
    return const {};
  }
}

/// wmic（原生 exe，非 PowerShell）兜底：Win32_PerfFormattedData_PerfDisk_LogicalDisk
/// 提供每卷每秒读写字节。typeperf 不可用时使用。
Future<Map<String, (double read, double write)>> _wmicDiskRates() async {
  try {
    final res = await _sh.runResult('wmic', [
      'path',
      'Win32_PerfFormattedData_PerfDisk_LogicalDisk',
      'get',
      'Name,DiskReadBytesPersec,DiskWriteBytesPersec',
      '/format:csv',
    ]);
    if (res == null || res.exitCode != 0) return const {};
    final out = <String, (double, double)>{};
    for (final l in (res.stdout as String).split('\n')) {
      final f = l.trim().split(',');
      if (f.length < 4 || f[0] == 'Node') continue;
      final name = f[3];
      // 只取盘符实例（C: 等），跳过 HarddiskVolume 等。
      if (name.length != 2 || !name.endsWith(':')) continue;
      out[name.substring(0, 1)] = (
        double.tryParse(f[1]) ?? 0,
        double.tryParse(f[2]) ?? 0,
      );
    }
    return out;
  } catch (_) {
    return const {};
  }
}

/// GetLogicalDrives：位掩码 → 盘符列表。
List<String> _logicalDrives() {
  try {
    final k32 = DynamicLibrary.open('kernel32.dll');
    final fn = k32.lookupFunction<Uint32 Function(), int Function()>(
      'GetLogicalDrives',
    );
    final mask = fn();
    final out = <String>[];
    for (var i = 0; i < 26; i++) {
      if ((mask >> i) & 1 == 1) out.add(String.fromCharCode(65 + i));
    }
    return out;
  } catch (_) {
    return const [];
  }
}

/// 枚举网络接口收发字节计数（MIB_IFROW 实测布局，2026-12-05 流量实验
/// 验证：szName 512B、dwIndex@512、dwType@516、dwMtu@520、dwSpeed@524、
/// dwPhysAddrLen@528、bPhysAddr[32]@532、dwAdminStatus@564、
/// dwOperStatus@568、dwLastChange@572、dwInOctets@576、dwInUcastPkts@580、
/// dwInNUcastPkts@584、dwInDiscards@588、dwInErrors@592、
/// dwInUnknownProtos@596、dwOutOctets@600）。
List<WinNet> winNetStats() {
  _miscReset();
  if (!Platform.isWindows) return const [];
  try {
    final ip = DynamicLibrary.open('iphlpapi.dll');
    final getIfEntry = ip
        .lookupFunction<
          Int32 Function(Pointer<Uint8>),
          int Function(Pointer<Uint8>)
        >('GetIfEntry');
    final row = _misc(1152);
    if (row == 0) return const [];
    final out = <WinNet>[];
    final seenGuids = <String>{};
    for (var idx = 1; idx <= 255; idx++) {
      final p = Pointer<Uint8>.fromAddress(row);
      for (var i = 0; i < 1108; i++) {
        p[i] = 0;
      }
      Pointer<Uint32>.fromAddress(row + 512).value = idx;
      if (getIfEntry(p) != 0) continue;
      final dev = _readW(Pointer<Uint16>.fromAddress(row), 256);
      // MIB_IFROW 布局见 winNetStats 头注释（实测验证）。（dwAdminStatus/
      // dwOperStatus 在部分机器上与真实状态不符，不作过滤依据。）
      final inOct = Pointer<Uint32>.fromAddress(row + 576).value;
      final outOct = Pointer<Uint32>.fromAddress(row + 600).value;
      // 无流量的空槽位跳过。
      if (inOct == 0 && outOct == 0) continue;
      final s = dev.indexOf('{');
      final e = dev.lastIndexOf('}');
      if (s < 0 || e <= s) continue;
      final guid = dev.substring(s + 1, e);
      // 禁用/未连接网卡与隧道伪接口不展示（WMI NetConnectionStatus 缓存，
      // 见 winConnectedGuids / winNetKeepStatus）。
      final st = _connStatus[guid.toUpperCase()];
      if (!winNetKeepStatus(st, _connStatus.isEmpty)) continue;
      // 同一网卡可能对应多个 if 索引（计数器重复），按 GUID 去重。
      if (!seenGuids.add(guid)) continue;
      // 名字缓存只存成功结果（失败下次重试，避免一次注册表抖动永久空）。
      var pair = _nameCache[guid];
      if (pair == null) {
        pair = _ifNamePair(guid);
        if (pair == null) continue;
        _nameCache[guid] = pair;
      }
      out.add(
        WinNet(
          iface: pair.$1,
          devName: _connNames[guid.toUpperCase()] ?? pair.$2,
          inOctets: inOct,
          outOctets: outOct,
        ),
      );
    }
    return out;
  } catch (_) {
    return const [];
  }
}

/// RtlGetVersion + 注册表（CPU 名/频率/版本分支）+ GetSystemInfo +
/// GetLogicalProcessorInformation + GetTickCount64。失败返回 null。
WinSys? winSysInfo() {
  _miscReset();
  if (!Platform.isWindows) return null;
  try {
    final k32 = DynamicLibrary.open('kernel32.dll');
    final ntdll = DynamicLibrary.open('ntdll.dll');
    final adv = DynamicLibrary.open('advapi32.dll');
    final viBuf = _misc(4096);
    final vi = Pointer<OsVersionInfoRaw>.fromAddress(viBuf);
    vi.ref.dwOSVersionInfoSize = 4096;
    final rtlFn = ntdll
        .lookupFunction<
          Int32 Function(Pointer<OsVersionInfoRaw>),
          int Function(Pointer<OsVersionInfoRaw>)
        >('RtlGetVersion');
    if (rtlFn(vi) != 0) return null;
    final major = vi.ref.dwMajorVersion;
    final build = vi.ref.dwBuildNumber;
    final si = Pointer<SystemInfoRaw>.fromAddress(_misc(64));
    k32.lookupFunction<
      Void Function(Pointer<SystemInfoRaw>),
      void Function(Pointer<SystemInfoRaw>)
    >('GetSystemInfo')(si);
    final logical = si.ref.dwNumberOfProcessors;
    int? physical;
    try {
      final lpFn = k32
          .lookupFunction<
            Bool Function(IntPtr, Pointer<Uint32>),
            bool Function(int, Pointer<Uint32>)
          >('GetLogicalProcessorInformation');
      final lenPtr = Pointer<Uint32>.fromAddress(_misc(8));
      lenPtr.value = 0;
      lpFn(0, lenPtr); // 第一次调用：取所需字节数
      if (lenPtr.value > 0 && lenPtr.value < 1 << 20) {
        final buf = _misc(lenPtr.value);
        if (lpFn(buf, lenPtr)) {
          final n = lenPtr.value ~/ sizeOf<LogicalProcessorInfo>();
          final ptr = Pointer<LogicalProcessorInfo>.fromAddress(buf);
          var cores = 0;
          for (var i = 0; i < n; i++) {
            if ((ptr + i).ref.relationship == 0) {
              cores++; // RelationProcessorCore
            }
          }
          if (cores > 0) physical = cores;
        }
      }
    } catch (_) {}
    final regOpen = adv
        .lookupFunction<
          Int32 Function(IntPtr, IntPtr, Uint32, Uint32, Pointer<IntPtr>),
          int Function(int, int, int, int, Pointer<IntPtr>)
        >('RegOpenKeyExW');
    final regQuery = adv
        .lookupFunction<
          Int32 Function(
            IntPtr,
            IntPtr,
            IntPtr,
            IntPtr,
            Pointer<Uint8>,
            Pointer<Uint32>,
          ),
          int Function(int, int, int, int, Pointer<Uint8>, Pointer<Uint32>)
        >('RegQueryValueExW');
    final regClose = adv
        .lookupFunction<Int32 Function(IntPtr), int Function(int)>(
          'RegCloseKey',
        );
    const hklm = -2147483646; // HKEY_LOCAL_MACHINE (0x80000002 符号扩展)
    final keyBuf = _misc(16);
    final keyPtr = Pointer<IntPtr>.fromAddress(keyBuf);

    String? regSz(String path, String name) {
      keyPtr.value = 0;
      if (regOpen(hklm, _wstrMisc(path), 0, 0x20019, keyPtr) != 0) return null;
      final len = Pointer<Uint32>.fromAddress(_misc(8));
      len.value = 2048;
      final buf = _misc(4096);
      final code = regQuery(
        keyPtr.value,
        _wstrMisc(name),
        0,
        0,
        Pointer<Uint8>.fromAddress(buf),
        len,
      );
      regClose(keyPtr.value);
      if (code != 0) return null;
      final raw = Pointer<Uint16>.fromAddress(buf).asTypedList(len.value ~/ 2);
      var end = 0;
      while (end < raw.length && raw[end] != 0) {
        end++;
      }
      return String.fromCharCodes(raw.sublist(0, end));
    }

    int? regDword(String path, String name) {
      keyPtr.value = 0;
      if (regOpen(hklm, _wstrMisc(path), 0, 0x20019, keyPtr) != 0) return null;
      final len = Pointer<Uint32>.fromAddress(_misc(8));
      len.value = 4;
      final buf = _misc(8);
      final code = regQuery(
        keyPtr.value,
        _wstrMisc(name),
        0,
        0,
        Pointer<Uint8>.fromAddress(buf),
        len,
      );
      regClose(keyPtr.value);
      if (code != 0) return null;
      return Pointer<Uint32>.fromAddress(buf).value;
    }

    const cpuPath = r'HARDWARE\DESCRIPTION\System\CentralProcessor\0';
    final cpuName = regSz(cpuPath, 'ProcessorNameString');
    final mhz = regDword(cpuPath, '~MHz');
    final displayVer = regSz(
      r'SOFTWARE\Microsoft\Windows NT\CurrentVersion',
      'DisplayVersion',
    );
    final win = (major == 10 && build >= 22000) ? 11 : major;
    final osName = displayVer != null && displayVer.isNotEmpty
        ? 'Windows $win $displayVer'
        : 'Windows $win';
    final tickFn = k32.lookupFunction<IntPtr Function(), int Function()>(
      'GetTickCount64',
    );
    return WinSys(
      osName,
      cpuName ?? 'CPU',
      mhz != null && mhz > 0 ? mhz : null,
      logical,
      physical,
      tickFn(),
    );
  } catch (_) {
    return null;
  }
}
