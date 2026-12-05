# resmgr 架构设计

## 目标

用**纯 Flutter（Dart）**实现超越 btop 的跨平台（Windows / macOS / Linux）资源与任务管理器。
约束（见 [agents.md](../agents.md)）：

- 不写原生平台通道 / 插件原生代码；
- 系统指标采集只用 `dart:io` / `dart:ffi`：伪文件（/proc、/sys）、标准系统工具
  （top / ps / iostat / df / netstat / sysctl / tasklist / typeperf / wmic /
  nvidia-smi 兜底）、纯 FFI 系统调用（macOS mach、Windows PDH / toolhelp /
  token / GetIfEntry）；
- 图形全部自绘（CustomPainter），不依赖图表库；
- 交互鼠标优先：btop 的键盘操作全部映射为点击 / 悬停 / 右键菜单 / 滚轮；
  参考 Windows 任务管理器与 macOS 活动监视器的列排序、右键、工具栏交互。

## 分层

```
lib/
  main.dart                  入口（ThemeData 缓存、设置加载）
  core/
    util/shell.dart          外部命令执行封装（失败返回 null）
    host_theme.dart          桌面明暗探测（注册表 / defaults / gsettings，纯 dart:io）
    settings.dart            设置持久化（用户目录 JSON）
    metrics/
      models.dart            不可变快照模型（CpuStat/MemStat/DiskStat/NetStat/GpuStat/ProcStat/...）
      collector.dart         ResourceCollector 接口 + 平台工厂 createCollector()
      metrics_service.dart   采样循环：快组(1s，稳态批量推送保证各盒同帧刷新) /
                             进程组(3s)，广播流，失败保留旧值
      collectors/
        windows_collector.dart   纯 FFI 主路径（PDH CPU 每核 / toolhelp+token
                                 进程 / GetIfEntry 网络 / GlobalMemoryStatusEx
                                 内存）+ 原生 tasklist / typeperf / wmic /
                                 nvidia-smi 兜底；磁盘元数据 60s 缓存
        linux_collector.dart     /proc /sys 伪文件 + df
        macos_collector.dart     sysctl / vm_stat / top / iostat / netstat / ps / system_profiler
      tray/                 三端纯 FFI 托盘：Windows Shell_NotifyIconW（DIB 水位
                            图标）/ macOS NSStatusItem（objc_msgSend）/ Linux
                            StatusNotifierItem（libdbus）；水位图标渲染为纯函数
  ui/
    theme/    palette.dart（深/浅两套主题：表面/边框/文字/强调/语义色/系列色）
              + app_theme.dart（ThemeData 生成）
    widgets/  自绘图形：像素历史图/堆叠图/块条、盒壳、紧凑右键菜单、
              方角对话框、入场动画、环境光背景
    views/    shell（页签行外壳：中段信息带/独立时钟/右侧图标区）/
              总览(盒网格) / 进程(表+树) / 设置
    state/    AppState（设置、主题模式、暂停、页签、历史缓冲）
```

## 关键设计

1. **快照流**：`MetricsService` 以广播流推送 `Snapshot`；UI 订阅并自行维护历史环形缓冲
   （每序列最近 N 点），服务层无状态历史，便于测试与重放。
2. **差分在采集器内**：速率 / 百分比需要前后两次采样差分，状态保存在各 collector 内部；
   首次采样返回 0 而非抛错。
3. **优雅降级**：任何平台不支持的指标为 `null`（如 macOS 磁盘方向速率、
   Windows 磁盘温度），UI 按"隐藏该行/该曲线/显示 ?"处理，绝不显示假数据。
4. **GPU**：Windows 用 PDH `GPU Engine` / `GPU Adapter Memory` 计数器解析每引擎（3D/Copy/
   VideoEncode/VideoDecode）与独占显存；NVIDIA 环境用 nvidia-smi 补温度/功耗；
   Linux 用 sysfs `gpu_busy_percent` / VRAM 文件；macOS v1 仅名称/显存。
5. **进程 CPU%** 统一为"单核基准"（可 >100），与 btop / 活动监视器一致；
   Windows 由纯 FFI `GetProcessTimes`（内核+用户累计时间）两次采样差分得到，
   不依赖 PowerShell / Get-Process。
6. **设置持久化**：`~/.config/resmgr| %APPDATA%/resmgr` 下 JSON，纯 dart:io 读写，不引入插件。

## 里程碑

- M0 ✅ 仓库初始化、文档、参考截图（docs/reference/btop.jpg）
- M1 ✅ 采集层（三平台 collector + 服务 + 单测；Windows 已实机验证：
  CPU/频率/GPU 引擎/显存/温度/进程用户与差分均正确）
- M2 ✅ 自绘图形组件库（渐变面积图 + 悬停十字线 + 自适应纵轴 + 悬停读数、每核竖条、盒壳、迷你条）
- M3 ✅ 总览页（btop 盒网格，鼠标交互：点击跳页、悬停 tooltip、主题/暂停顶栏）
- M4 ✅ 进程页（排序/搜索/树/右键结束进程/详情/复制 PID）
- M5 ✅ 性能页（左导航 + 分资源大图 + 每核小图 + GPU 引擎小图）
- M6 ✅ 设置页 / 主题 / 频率 / 树视图偏好 / JSON 持久化
- M7 ✅ 验证与打磨：Windows 实机构建（debug+release AOT）+运行 ✅；视图冒烟测试 ✅
  （曾捕获图绘器 clamp 崩溃）；外壳布局回归测试 ✅；采集降级透明化 ✅；
  屏幕截图自检不可靠（BitBlt 对 GPU 合成窗口返回陈旧帧，已弃用，改用 widget 几何测试；
  文档截图改用 DPI 感知的 CopyFromScreen 物理像素捕获，见 docs/screenshots/）；
  macOS/Linux 构建验证按用户决定（2026-12-04）暂不本地推进，代码层由平台无关 analyze + 测试保证
- M8 ✅ 发布与 CI（2026-12-05）：全库两轮审计 + 回归修复（FFI 结构体布局/生命周期、
  布局约束有界化、托盘图标内存语义、D-Bus 规范补全）；富数据/格式化/托盘像素测试补齐
  （36 用例）；GitHub Actions 三端 CI（ci.yml：analyze/test/三端构建；release.yml：
  `v*` 标签触发打包 + GitHub Releases）；v1.0.0 发布（macOS/Linux 由 CI 构建验证）
