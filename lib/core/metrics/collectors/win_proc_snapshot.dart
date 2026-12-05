import 'dart:ffi';
import 'dart:io';

/// PROCESSENTRY32W 声明（szExeFile 不声明字段：VirtualAlloc 的页缓冲足够
/// 容纳 API 写入；dwSize 手动置为真实结构大小 568）。
final class ProcessEntry32 extends Struct {
  @Uint32()
  external int dwSize;
  @Uint32()
  external int cntUsage;
  @Uint32()
  external int th32ProcessID;
  @IntPtr()
  external int th32DefaultHeapID;
  @Uint32()
  external int th32ModuleID;
  @Uint32()
  external int cntThreads;
  @Uint32()
  external int th32ParentProcessID;
  @Int32()
  external int pcPriClassBase;
  @Uint32()
  external int dwFlags;
}

/// PROCESS_MEMORY_COUNTERS（原生字段序）：cb@0 / PageFaultCount@4 /
/// PeakWorkingSetSize@8 / WorkingSetSize@16 / QuotaPeakPagedPoolUsage@24 /
/// QuotaPagedPoolUsage@32 / QuotaPeakNonPagedPoolUsage@40 /
/// QuotaNonPagedPoolUsage@48 / PagefileUsage@56 / PeakPagefileUsage@64 /
/// PrivateUsage@72。任务管理器语义取 WorkingSetSize@16。
final class ProcessMemoryCounters extends Struct {
  @Uint32()
  external int cb;
  @Uint32()
  external int pageFaultCount;
  @IntPtr()
  external int peakWorkingSetSize;
  @IntPtr()
  external int workingSetSize;
  @IntPtr()
  external int quotaPeakPagedPoolUsage;
  @IntPtr()
  external int quotaPagedPoolUsage;
  @IntPtr()
  external int quotaPeakNonPagedPoolUsage;
  @IntPtr()
  external int quotaNonPagedPoolUsage;
  @IntPtr()
  external int pagefileUsage;
  @IntPtr()
  external int peakPagefileUsage;
  @IntPtr()
  external int privatePageCount;
}

/// TOKEN_USER = SID_AND_ATTRIBUTES { PSID Sid; DWORD Attributes; }。
final class TokenUser extends Struct {
  @IntPtr()
  external int sid;
  @Uint32()
  external int attributes;
}

/// 单进程明细：名称 / ppid / 线程 / CPU 秒 / 工作集 / 用户。
typedef ProcDetail = ({
  String name,
  String image,
  int ppid,
  int threads,
  double cpuSec,
  int memBytes,
  String? user,
});

/// 纯 FFI 进程明细：KERNEL32 快照 + GetProcessTimes + GetProcessMemoryInfo
/// （psapi）+ TokenUser/LookupAccountSidW（advapi32）。零 PowerShell、
/// 毫秒级；任何环节失败返回 null，调用方回退 tasklist/PS 路径。
/// 缓冲用 kernel32 VirtualAlloc 自分配（不引 package:ffi）。
Map<int, ProcDetail>? winProcessDetails() {
  if (!Platform.isWindows) return null;
  try {
    const entrySize = 568; // sizeof(PROCESSENTRY32W)
    const pmcCb = 72; // 该构建 GetProcessMemoryInfo 的 cb 校验值
    const tokenCb = 64; // GetTokenInformation(TokenUser) 要求 >= 44
    final k32 = DynamicLibrary.open('kernel32.dll');
    final psapi = DynamicLibrary.open('psapi.dll');
    final adv = DynamicLibrary.open('advapi32.dll');
    final snapFn = k32
        .lookupFunction<
          IntPtr Function(Uint32, Uint32),
          int Function(int, int)
        >('CreateToolhelp32Snapshot');
    final firstFn = k32
        .lookupFunction<
          Bool Function(IntPtr, Pointer<ProcessEntry32>),
          bool Function(int, Pointer<ProcessEntry32>)
        >('Process32FirstW');
    final nextFn = k32
        .lookupFunction<
          Bool Function(IntPtr, Pointer<ProcessEntry32>),
          bool Function(int, Pointer<ProcessEntry32>)
        >('Process32NextW');
    final closeFn = k32
        .lookupFunction<Bool Function(IntPtr), bool Function(int)>(
          'CloseHandle',
        );
    // bInheritHandle 是 Win32 BOOL（4 字节寄存器槽）：必须 Int32，
    // 否则 rdx 高位为垃圾值。
    final openFn = k32
        .lookupFunction<
          IntPtr Function(Uint32, Int32, Uint32),
          int Function(int, int, int)
        >('OpenProcess');
    final timesFn = k32
        .lookupFunction<
          Bool Function(
            IntPtr,
            Pointer<Int64>,
            Pointer<Int64>,
            Pointer<Int64>,
            Pointer<Int64>,
          ),
          bool Function(
            int,
            Pointer<Int64>,
            Pointer<Int64>,
            Pointer<Int64>,
            Pointer<Int64>,
          )
        >('GetProcessTimes');
    final vaFn = k32
        .lookupFunction<
          IntPtr Function(IntPtr, IntPtr, Uint32, Uint32),
          int Function(int, int, int, int)
        >('VirtualAlloc');
    final vfFn = k32
        .lookupFunction<
          Bool Function(IntPtr, IntPtr, Uint32),
          bool Function(int, int, int)
        >('VirtualFree');
    final memFn = psapi
        .lookupFunction<
          Bool Function(IntPtr, Pointer<ProcessMemoryCounters>, Uint32),
          bool Function(int, Pointer<ProcessMemoryCounters>, int)
        >('GetProcessMemoryInfo');
    final openTokFn = adv
        .lookupFunction<
          Bool Function(IntPtr, Uint32, Pointer<IntPtr>),
          bool Function(int, int, Pointer<IntPtr>)
        >('OpenProcessToken');
    final tokInfoFn = adv
        .lookupFunction<
          Bool Function(IntPtr, Int32, Pointer, Uint32, Pointer<Uint32>),
          bool Function(int, int, Pointer, int, Pointer<Uint32>)
        >('GetTokenInformation');
    final imgFn = k32
        .lookupFunction<
          Bool Function(IntPtr, Uint32, Pointer<Uint16>, Pointer<Uint32>),
          bool Function(int, int, Pointer<Uint16>, Pointer<Uint32>)
        >('QueryFullProcessImageNameW');
    final lookupSidFn = adv
        .lookupFunction<
          Bool Function(
            IntPtr,
            IntPtr,
            Pointer<Uint16>,
            Pointer<Uint32>,
            Pointer<Uint16>,
            Pointer<Uint32>,
            Pointer<Int32>,
          ),
          bool Function(
            int,
            int,
            Pointer<Uint16>,
            Pointer<Uint32>,
            Pointer<Uint16>,
            Pointer<Uint32>,
            Pointer<Int32>,
          )
        >('LookupAccountSidW');

    final buf = vaFn(0, 4096, 0x1000, 0x04); // MEM_COMMIT | RW
    if (buf == 0) return null;
    final h = snapFn(0x2, 0); // TH32CS_SNAPPROCESS
    if (h == -1 || h == 0) {
      vfFn(buf, 0, 0x8000); // MEM_RELEASE
      return null;
    }
    final entryPtr = Pointer<ProcessEntry32>.fromAddress(buf);
    entryPtr.ref.dwSize = entrySize;
    final times = Pointer<Int64>.fromAddress(buf + 600); // FILETIME x4
    final mem = Pointer<ProcessMemoryCounters>.fromAddress(buf + 700);
    final tokenOutPtr = Pointer<IntPtr>.fromAddress(buf + 800);
    final retLenPtr = Pointer<Uint32>.fromAddress(buf + 808);
    final tokenUser = Pointer<TokenUser>.fromAddress(buf + 824);
    final imgBuf = buf + 2000;
    final imgP = Pointer<Uint16>.fromAddress(imgBuf);
    final imgLenP = Pointer<Uint32>.fromAddress(buf + 3060);
    final nameP = Pointer<Uint16>.fromAddress(buf + 900);
    final domP = Pointer<Uint16>.fromAddress(buf + 1400);
    final nameLenP = Pointer<Uint32>.fromAddress(buf + 1900);
    final domLenP = Pointer<Uint32>.fromAddress(buf + 1904);
    final useP = Pointer<Int32>.fromAddress(buf + 1908);
    nameLenP.value = 200;
    domLenP.value = 200;

    String readW(Pointer<Uint16> ptr, int maxChars) {
      final l = ptr.asTypedList(maxChars);
      var end = 0;
      while (end < l.length && l[end] != 0) {
        end++;
      }
      return String.fromCharCodes(l.sublist(0, end));
    }

    final out = <int, ProcDetail>{};
    try {
      var ok = firstFn(h, entryPtr);
      while (ok) {
        final pid = entryPtr.ref.th32ProcessID;
        final ppid = entryPtr.ref.th32ParentProcessID;
        final threads = entryPtr.ref.cntThreads;
        // szExeFile 位于偏移 44 字节（th32DefaultHeapID 为 8 字节）。
        var name = readW(entryPtr.cast<Uint16>() + 22, 260);
        if (name.endsWith('.exe')) {
          name = name.substring(0, name.length - 4);
        }
        double cpuSec = 0;
        var memBytes = 0;
        String? user;
        var image = '';
        final ph = openFn(0x0410, 0, pid); // QUERY_INFORMATION|VM_READ
        if (ph != 0) {
          for (var i = 0; i < 4; i++) {
            (times + i).value = 0;
          }
          if (timesFn(ph, times, times + 1, times + 2, times + 3)) {
            cpuSec = ((times + 2).value + (times + 3).value) / 10000000.0;
          }
          imgLenP.value = 520;
          if (imgFn(ph, 0, imgP, imgLenP)) {
            // dwSize 出参为**字符数**（非字节数）：readW 扫到 NUL 为止。
            image = readW(imgP, imgLenP.value);
          }
          mem.ref.cb = pmcCb;
          if (memFn(ph, mem, pmcCb)) {
            memBytes = mem.ref.workingSetSize;
          }
          if (openTokFn(ph, 0x0008, tokenOutPtr)) {
            // 0x0008 = TOKEN_QUERY
            final tok = tokenOutPtr.value;
            if (tok != 0) {
              tokenUser.ref.sid = 0;
              if (tokInfoFn(tok, 1, tokenUser, tokenCb, retLenPtr)) {
                // LookupAccountSidW 成功后会回写长度变量，每次调用前
                // 必须重置，否则后续进程按上次写入长度误判缓冲不足。
                nameLenP.value = 200;
                domLenP.value = 200;
                if (lookupSidFn(
                  0,
                  tokenUser.ref.sid,
                  nameP,
                  nameLenP,
                  domP,
                  domLenP,
                  useP,
                )) {
                  final dom = readW(domP, 200);
                  final nm = readW(nameP, 200);
                  user = dom.isEmpty ? nm : '$dom\\$nm';
                }
              }
              closeFn(tok);
            }
          }
          closeFn(ph);
        }
        // pid 0 为 System Idle Process，不入表（tasklist 路径天然排除）。
        if (pid != 0) {
          out[pid] = (
            name: name,
            image: image,
            ppid: ppid,
            threads: threads,
            cpuSec: cpuSec,
            memBytes: memBytes,
            user: user,
          );
        }
        ok = nextFn(h, entryPtr);
      }
    } finally {
      // 正常/异常路径都释放快照句柄与自分配缓冲。
      closeFn(h);
      vfFn(buf, 0, 0x8000);
    }
    return out.isEmpty ? null : out;
  } catch (_) {
    return null;
  }
}

/// 进程快照：仅 ppid/线程（不打开进程句柄，快）。失败返回 null。
Map<int, ({int ppid, int threads})>? winProcessSnapshot() {
  if (!Platform.isWindows) return null;
  try {
    const entrySize = 568;
    final k32 = DynamicLibrary.open('kernel32.dll');
    final snapFn = k32
        .lookupFunction<
          IntPtr Function(Uint32, Uint32),
          int Function(int, int)
        >('CreateToolhelp32Snapshot');
    final firstFn = k32
        .lookupFunction<
          Bool Function(IntPtr, Pointer<ProcessEntry32>),
          bool Function(int, Pointer<ProcessEntry32>)
        >('Process32FirstW');
    final nextFn = k32
        .lookupFunction<
          Bool Function(IntPtr, Pointer<ProcessEntry32>),
          bool Function(int, Pointer<ProcessEntry32>)
        >('Process32NextW');
    final closeFn = k32
        .lookupFunction<Bool Function(IntPtr), bool Function(int)>(
          'CloseHandle',
        );
    final vaFn = k32
        .lookupFunction<
          IntPtr Function(IntPtr, IntPtr, Uint32, Uint32),
          int Function(int, int, int, int)
        >('VirtualAlloc');
    final vfFn = k32
        .lookupFunction<
          Bool Function(IntPtr, IntPtr, Uint32),
          bool Function(int, int, int)
        >('VirtualFree');
    final buf = vaFn(0, entrySize, 0x1000, 0x04);
    if (buf == 0) return null;
    final h = snapFn(0x2, 0);
    if (h == -1 || h == 0) {
      vfFn(buf, 0, 0x8000);
      return null;
    }
    final ptr = Pointer<ProcessEntry32>.fromAddress(buf);
    ptr.ref.dwSize = entrySize;
    final out = <int, ({int ppid, int threads})>{};
    var ok = firstFn(h, ptr);
    while (ok) {
      out[ptr.ref.th32ProcessID] = (
        ppid: ptr.ref.th32ParentProcessID,
        threads: ptr.ref.cntThreads,
      );
      ok = nextFn(h, ptr);
    }
    closeFn(h);
    vfFn(buf, 0, 0x8000);
    return out.isEmpty ? null : out;
  } catch (_) {
    return null;
  }
}
