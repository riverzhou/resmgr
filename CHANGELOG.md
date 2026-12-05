# Changelog

## 1.0.2（2026-12-06）

- **修复**：默认 1440x900 各度量盒不滚屏、无滚动轴 —— 左栏盒（disks/net/io）
  与 GPU 盒增加"压缩行高"中间档（高度不足时压缩行高适配，下限 minRow/
  minCard；连下限都放不下才退盒内滚动兜底），并重平衡左栏 flex 配比
  （disks 120 / net 80 / io 150，盒壳 chrome 实测约 57px）；实机验证 IO 三行
  完整铺至窗底。新增 1440x900 无滚动容器回归测试（47/47）。

## 1.0.1（2026-12-06）

- **修复**：wmic CSV 解析改引号感知切分（`splitWmicCsvLine`）：网卡友好名
  含逗号时此前整行被错切丢弃，在 NET 严格过滤下导致该卡（即使 Connected）
  整体隐藏；现正确解析。`_netRates` 速率表解析同源修复。

## 1.0.0（2026-12-05）

首个正式版：跨平台资源 / 任务管理器（Windows / macOS / Linux），纯 Dart +
纯 FFI 实现（零三方包、无平台通道），功能对标 btop 全集并吸收任务管理器 /
活动监视器优点，鼠标优先交互。

- **总览页**：btop 式盒网格 —— GPU / CPU / 每核面板 / 内存 / 磁盘 / 网络 /
  io / 全量进程表；每核网格 4/6/8 列固定档位；盒内行"均分铺满 / 滚动兜底"；
  流式布局铺满窗口，窄窗等比缩放兜底。
- **进程页**：表头排序 / 搜索 / 进程树 / 按名分组 / 自绘右键菜单（展开、详情、
  复制 PID、结束进程含确认与失败反馈）。
- **设置弹窗**：深色 / 浅色 / 跟随系统主题，采样与刷新频率，总览盒可见性；
  JSON 持久化。
- **系统托盘**：CPU / GPU / 内存三个纯 FFI 托盘项，单柱水位图标 + 悬停百分比
  提示（Shell_NotifyIconW / NSStatusItem / StatusNotifierItem）。
- **采集**：Windows 纯 FFI（PDH / toolhelp / GetProcessTimes /
  GetProcessMemoryInfo / TokenUser / GetIfEntry / typeperf / wmic /
  nvidia-smi 兜底）；macOS（mach / sysctl / top / iostat / netstat / pmset）；
  Linux（/proc /sys）；平台不支持的指标优雅隐藏，绝不假数据。NET 仅展示
  启用且已连接的网卡（Windows WMI NetConnectionStatus=Connected /
  macOS ifconfig RUNNING 或 status: active / Linux operstate
  up/dormant/unknown），禁用、未插线、隧道伪接口与回环一律隐藏。
- **质量**：flutter analyze 零告警；43 项单元 / 视图 / 富数据 / 托盘像素 /
  网卡过滤测试；全库四轮审计修复（FFI 结构体布局与生命周期、布局约束有界化、托盘图标内存
  语义、D-Bus 规范补全、超时 kill 兜底）；GitHub Actions 三端 CI（analyze /
  test / 构建）与 v* 标签发布打包。

## 开发历史（M1–M7 轮次与功能明细）

### M7 打磨
- **第十九轮：系统托盘（三端纯 FFI）**：
  - 三个独立托盘项（CPU/GPU/内存），各为单柱水位图标（任务管理器观感）
    + 悬停提示「CPU x%」等，固定 1s 刷新。
  - 纯 dart:ffi、零三方包、无平台通道：Windows Shell_NotifyIconW +
    CreateDIBSection/CreateIconIndirect（水位像素直写 DIB 再重建 HICON，
    掩码位显式清零、NOTIFYICONDATAW 零初始化），图标挂 runner
    主窗口 HWND（自建消息窗/WndProc 路线在隔离探针中崩溃，弃用；因而不带
    NIF_MESSAGE，左键切换/右键菜单本轮不实现）；macOS NSStatusItem
    （objc_msgSend）；
    Linux org.kde.StatusNotifierItem（libdbus）。
  - `dart.library.windows` 等并非有效条件导入名（静默回落默认实现），
    改 tray_create.dart 运行时分发 Platform.isWindows/MacOS/Linux。
  - 分配器：零依赖约定下不用 package:ffi，Windows 用 GlobalAlloc/Free，
    macOS 用进程内 malloc；字符串自拼 UTF-16。
  - Disks/Net/Io 盒 BoxShell fill:false（固有高度上下文内不得 Expanded）。
- **第十七/十八轮：柱子刷新节奏均衡（用户反馈）**：
  - 采集器 spawn 类源（nvidia-smi/wmic/typeperf/型号链）改后台单飞刷新，
    1s 轮询路径仅 FFI 即时源；Snapshot 加 slow 标志，慢组（procs）快照
    不再双推历史。
  - 历史推样改由 UI 侧固定 1s 定时器驱动（跟随 tick 设置），与快照 emit
    节奏解耦：所有卡片同帧推样+重画，柱子匀速走格，不再「连走两格顿一下」。
- **第十六轮：NET/IO 图形每秒移动（用户反馈）**：
  - NET 下行改 MIB InOctets 逐 tick 差值（FFI 即时、1s 粒度，与 CPU 同频）；
    上行 wmic 缓存 2s→1s，未刷新间隙保持上次速率（窗口仍逐 tick 左移）；
    实测每 tick 速率即变（60572→17697→2676 B/s）。
  - 像素图 shouldRepaint 恒真：历史缓冲原地变更时保证每 tick 重画。
  - 空闲底线亮度按绝对采样索引微变化：窗口左移时图案可见滚动，
    无数据也有每秒移动观感（NET/IO/MEM/CPU 统一）。
- **第十五轮：像素图逐 tick 重画 + 窗口默认尺寸确认（用户反馈）**：
  - _PixelPainter/_PixelStackedPainter 的 shouldRepaint 原按列表身份比较，
    历史缓冲为原地变更的活列表（身份不变）→ 空闲时不重画。改按内容
    （长度+末值）比较：有变化即逐 tick 重画（底线滚动/柱升起）。
  - 默认窗口确认仍为 runner 配置 1440x900（windows/runner/main.cpp）；
    此前「变大」为验证脚本 SetWindowPos 调整了运行中窗口所致，已重启复原。
- **第十四轮：历史图零采样底线（用户反馈）**：
  - NET/IO 像素图零值/微值采样不再留空：画一格暗色底线块（随时间滚动），
    空闲时图形持续走时、突发间隙不断档（微值至少一格高）。
- **第十三轮：NET 实时速率根因修复 + 去滚动条（用户反馈）**：
  - 根因：`_prevNetTime` 首轮 dt=0 不记录采样时刻，之后 dt 永远为 0，
    速率差值从未计算（历轮 NET「没实时数据」的真因）；改为无条件推进。
  - 速率源改 wmic Win32_PerfFormattedData_Tcpip_NetworkInterface（收发双向，
    与任务管理器同源；本机 MIB OutOctets 不随流量变化）；wmic csv 括号→
    方括号还原后以网卡硬件名为键关联；2s 缓存。MIB InOctets 保留作 Σ 与兜底。
  - NET/IO 盒弃用 ListView（NeverScrollable 仍出滚动条），改 Column 固有高度
    排布：无 Scrollable 即无滚动条，盒高贴内容。
- **第十二轮：布局回退 + 网卡去重（用户反馈）**：
  - 回退总览「固定高度+滚动」布局实验（用户确认第十一轮流式布局正常），
    恢复 Expanded 比例分配 + FittedBox 小窗兜底。
  - winNetStats 按网卡 GUID 去重：同一网卡对应多个 if 索引时计数器重复，
    此前 NET 会出现多行同网卡。
- **第十一轮：总览/进程页用户反馈修复 + GPU 多厂商（用户反馈）**：
  - 进程页开关标签去掉「：开/：关」字样（原为简繁误判来源），仅留
    「树视图」「按名分组」，激活态由 chip 高亮表达。
  - NET 卡修复：MIB_IFROW 偏移纠正（dwInOctets@576、dwOutOctets@600；
    原 552/576 落在 bPhysAddr 内读到垃圾值导致「完全没数据」）；
    dwAdminStatus/dwOperStatus 在部分机器与真实状态不符，改以
    WMI Win32_NetworkAdapter.NetConnectionStatus==2（已连接）过滤
    禁用/未连接网卡与隧道接口（30s 缓存，wmic 原生 exe）；注册表名缓存
    只存成功结果，避免一次读取抖动永久空表。
  - NET/DISK/IO 行双名显示：NET 第二行 = 网卡硬件名（WMI Name），
    DISKS/IO 第二行 = 物理盘型号（wmic 关联类 卷→分区→物理盘→型号，
    60s 缓存；卷句柄 IOCTL 路径在部分环境打开失败，弃用）；速率移至
    右列/次行，信息不丢。
  - GPU 卡内容补回：nvidia-smi 增采 utilization.memory、fan.speed、
    clocks.current.graphics，读数行追加 Mem/Fan/核心频率；多厂商支持：
    非 NVIDIA（AMD/Intel）无 nvidia-smi 时以 Win32_VideoController
    （wmic）提供显卡名与显存总量，无源指标优雅隐藏；GPU Engine 每引擎
    条仍依赖 PDH 枚举（本机计数器库损坏不可用，通配符添加亦失败）。
- **第十轮：彻底移除 PowerShell（用户反馈）**：
  - Windows 采集全链路改纯 FFI / 原生 exe：CPU 每核速率 PDH
    （PdhAddEnglishCounterW + 确定实例名；本机 PdhEnumObjectItemsW 损坏不可用）、
    内存 GlobalMemoryStatusEx、卷容量/空闲 GetDiskFreeSpaceExW、电池
    GetSystemPowerStatus、系统信息 RtlGetVersion + 注册表、网络速率 GetIfEntry
    （MIB_IFROW 字节计数差 + 注册表 Connection\Name 友好名，过滤虚拟网卡）、
    GPU nvidia-smi、进程 toolhelp + GetProcessTimes/MemoryInfo + TokenUser +
    QueryFullProcessImageNameW、后台富化原生 tasklist /v；运行期零 PowerShell 进程。
  - 磁盘读写速率：PDH LogicalDisk 计数器在部分进程上下文非确定性失败
    （0xC0000BC0），改 typeperf（经 cmd /c）主路径 + wmic
    Win32_PerfFormattedData_PerfDisk_LogicalDisk 兜底；单飞 + 2.5s 缓存 +
    失败保留上一次好值。
  - 总览 PROC 卡默认按内存降序（交互进程靠前，用户列不再整列暂缺）；
    NET/IO 行高 30→38、IO 行高 24，MEM 卡高度让出余量。
  - 本机不可用指标优雅隐藏：CPU 温度、页面文件/swap、磁盘型号、GPU 引擎条。
- **进程/NET/布局第九轮修复（用户反馈）**：
  - NET 与 IO 卡行高统一为固定 30px + 4px 间距、卡高贴内容（NeverScrollable
    列表高度不足时裁剪而非溢出条纹）；总览最小画布回退 1200x820。
  - **进程采集改纯 FFI 主路径**：KERNEL32 CreateToolhelp32Snapshot（ppid/
    线程/镜像名）+ GetProcessTimes（CPU 秒）+ GetProcessMemoryInfo（工作集）
    + TokenUser/LookupAccountSidW（用户），全进程毫秒级（实测 ~30ms），
    首屏即有进程名/用户/线程；缓冲用 VirtualAlloc 自分配，不引三方包。
  - FFI 打不开的保护进程/服务由后台原生 tasklist /v 补 user+mem（~10s，
    不阻塞首屏）；cmdline 仍由 PowerShell Win32_Process 后台补（30s）。
  - PowerShell 保留为回退路径：FFI 或 tasklist 任一失败自动回退原 PS 采集。
- **进程/NET/风格统一第八轮修复（用户反馈）**：
  - **用户列/树视图根因修复**：富化脚本用 int 键 hashtable 输出 JSON，
    PowerShell `ConvertTo-Json` 抛 InvalidOperation → 富化永远失败 →
    user 恒空、ppid 恒 0（树视图因此失效）；改字符串键后本机实测
    251/253 用户、250 ppid、115 命令行；树视图恢复；
  - **NET 卡两行名称列**（名字 + ↓↑ 速率上下排，与 IO 卡名称列同风格），
    迷你走势图 Expanded 吃满余量；行高 30px；
  - **风格统一**：DISK/NET/IO 名称列统一 150px；走势图/像素图、
    行高、字号族全卡一致。
- **进程/NET/布局第七轮修复（用户反馈）**：
  - **用户列空修复**：富化脚本 tasklist 字段分割模式误带空格（`'"," '`），
    用户名解析全部落空；改回 `'","'`（本机实测 251 条用户映射）；
    富化间隔 8s → 5s；
  - **PROC 卡不再滚屏**：btop 式快照——按视口高度计算可放行数
    （18px/行），`NeverScrollableScrollPhysics` 只渲染放得下的行，
    1440x900 / 1920x1080 均填满盒高且不滚动；角标改为进程总数；
  - **NET 卡**：名称列 110 → 150px（与 DISK 一致）；迷你历史图改
    Expanded 吃满右侧余量，消除右端大片空白；
  - 整体空白审计：mem/io/gpu/cpu/信息面板图形与网格均 Expanded 铺满，
    DISK 贴内容紧凑盒，PROC 填满——各卡无大片空白。
- **进程/GPU/布局第六轮修复（用户反馈）**：
  - **进程列表空修复**：快路径脚本字段名（Id/Name）未映射到解析键（pid/
    name）导致列表恒空；轮询 3s → 1s、首采 800ms → 250ms，秒级出列表；
  - **GPU 引擎口径修正**：每引擎值由"跨进程均值"改为**跨进程求和**
    （taskmgr 同口径，均值被空闲进程拉到 ~0 显示 0%）；总利用率优先取
    nvidia-smi `utilization.gpu`；引擎有值后 GPU 图不再空白；
  - net 卡网卡名称列由半宽 Expanded 改为固定 110px，速率/历史图/累计
    不再被挤占；
  - DISK 卡改固定高度紧凑盒：行高 20px + 间距 3px，盒高贴内容，
    余量让给 mem/net/io，消除拉伸行距与空白。
- **布局/进程/菜单第五轮修复（用户反馈）**：
  - **右键菜单黄下划线根因定位**：material_ui fork 复刻了 Flutter 的兜底
    error 样式（`_errorTextStyle`：黄色 #FFFF00 双下划线），Overlay 层没有
    Material 提供 DefaultTextStyle 时菜单文字会继承它；菜单卡内补
    `DefaultTextStyle(decoration: none)` 修复，并新增像素级回归测试
    （渲染菜单断言无 #FFFF00 像素）。总览/进程页在 Scaffold 内不受影响；
  - **进程首屏提速**：`procs()` 原来每周期串行跑
    `Get-CimInstance Win32_Process` + `tasklist /v`（约 3-6s）；拆为
    Get-Process 快路径（首屏约 1s 出列表）+ 后台慢信息补采（ppid/cmdline/
    user，每 8s 单飞刷新，下一周期合并），不再阻塞首屏；
  - DISK/NET/IO 行高收紧（22/22/32px）+ 左栏权重再配平，窗口模式下
    DISK 卡默认不滚屏。
- **布局第四轮打磨（用户反馈）**：
  - **去掉各盒底部时间轴行**（-90s/-30s 刻度），每张卡释放约 18px 高度；
  - disks/net/io/gpu 行布局改**自适应**：高度充足时行均分铺满盒高（历史图
    随之伸缩，无滚动条也无空白），不足时滚动兜底；
  - flex 权重重配（顶行 210 / 底行 641；左栏 mem 175 / disks 128 / net 120 /
    io 200），1440x900 与 1920x1080 下 3 盘 / 2 网卡 / 16 核 / 单 GPU 的
    内容全部完整显示、默认不滚屏；
  - 页签行「总览」按钮左对齐到窗口边缘；
  - `usageColor` 中间色黄 → 橙：进程 CPU 条、每核网格、PROC 内联块条等
    负载色不再出现黄色；
  - 右键菜单文本 `maxLines: 1` 单行硬约束（任何字体缩放下不换行不溢出）。
- **布局第三轮打磨（用户反馈）**：
  - **流式画布**：移除外壳/总览的等比缩放画布（FittedBox 在非 16:9 窗口
    两侧留空带）——布局直接铺满窗口；垂直按 flex 权重分配（顶行 230 /
    底行 830；左栏 mem 250 / disks 148 / net 178 / io 260），水平左栏
    46 : 进程 54；小于 1200x700 时等比缩放兜底防溢出。
  - **时间轴统一整行**：CPU / GPU / mem / net / io 盒底部均加整行 TimeAxis
    （io 原左移刻度改为整行）。
  - **每核网格固定档位**：4 / 6 / 8 列（对应 4x4 / 6x4 / 6x6 / 8x6 / 8x8
    容量）按核数自动选档；8 列档双行单元格（标签+百分比 / 整宽块条）。
  - **PROC 盒再彩色化**：行首负载色条 + Mem%/Cpu% 内联迷你块条 +
    ≥50% 加粗；表头对齐色条。
  - net 一行一卡（行高 26px，多网卡滚动）；右键菜单重设计：分组改纯间距
    （去掉分隔线）、悬停行首强调色条 + 底色。
- **修复：磁盘读/写速率恒为 0** —— CounterSample 实例名为小写（'d:'），
  而 Get-Partition/Get-Volume 盘符为大写（'D'），物理盘映射永远落空；
  统一大写后实机验证写入速率正常。
- **布局第二轮打磨（用户反馈）**：
  - 顶部压缩：第一行盒高 270→240（GPU/CPU 图自适应填充），内存盒 250→220，
    磁盘 148，net 160，io 占余高（3 盘无需滚动即完整显示）。
  - 页签行中段空带以「主机 · CPU · 时钟」细字填充；**底部状态栏移除**，
    采集降级告警收为页签行琥珀色图标（tooltip 明细）。
  - **net 盒改为一卡一行竖排**（名称 + ↓/↑ 速率 + 迷你历史图 + 累计），
    不再多网卡并列；每核网格列数随核数自适应（64 核 → 5 列 13 行，
    回归测试覆盖），CPU 信息面板页脚合并去重。
  - **PROC 盒彩色化**：斑马纹（按 pid 奇偶，排序稳定）+ 悬停高亮；
    列语义色：用户=紫、内存=绿、CPU=占用色阶（≥50% 加粗）。
  - **右键菜单重设计**：修复悬停加粗增宽导致的 RenderFlex 溢出警示条纹
    （黄条）——文本改 Expanded + ellipsis、悬停只改底色（强调色调）、
    行高 28px、测量余量；新增悬停溢出回归测试。
  - 所有滚动内容盒（GPU/disks/net/io/CPU 面板）改 fill 盒壳：内容超高时
    正确滚动，不再溢出裁切。
- **主题系统**：深色 / 浅色 / 跟随系统三模式（设置页切换，持久化）；跟随系统
  纯 dart:io 探测桌面明暗（Windows 注册表 AppsUseLightTheme / macOS
  AppleInterfaceStyle / Linux gsettings），3s 轮询自动换肤。配色深度优化：
  深蓝黑 + azure 强调的深色主题、冷灰纸面 + GitHub 蓝的浅色主题；新增语义色
  （danger/warn/ok）与按主题调校的数据系列色；像素图/块条/环境光背景浅色感知。
- **进程右键菜单重做**：自绘紧凑菜单（26px 行高、方角、等宽 12px、悬停高亮、
  屏幕边缘避让、缩放淡入），替代 Material 默认 48px 行高菜单；结束进程/详情
  对话框改为应用方角对话框（标题栏 + 渐隐分隔线 + 方角按钮）。
- **总览布局重排**：下半部进程表独占右栏整块（不再与网络堆叠）；网络移入左栏
  （mem/disks/net/io）；设计画布 1920x1030 与外壳内容区同尺寸（消除底部空带）；
  内存盒图区 Expanded 吸收余高（swap 行出现/消失不再溢出）。
- **刷新同步**：快组由逐源推送改为**批量推送**——全部源完成后一次 emit，
  所有盒同一帧刷新（首屏预热期保留逐源快显）。
- **Windows 采集提速**：CPU/磁盘/网络/GPU 引擎速率计数器合并为**一次**
  Get-Counter 采样窗口（单 PowerShell 进程、多源数据时间一致、稳态周期更短）；
  磁盘卷映射/容量 60s 缓存 + 后台刷新；频率/温度每 5 周期刷新且与速率采样并行。
- **修复**：CounterSample 属性名为 `Path` 而非 `PathName`——旧代码磁盘**读取**
  与网络**下行**速率恒为 0 的潜在 bug。
- **默认窗口 1440x900**（Windows/macOS/Linux 三端 runner）。
- 测试：新增紧凑右键菜单（行距/点击/遮罩关闭）与主题切换测试。

### 采集层（纯 dart:io，无原生平台通道）
- Windows：PowerShell PDH 计数器 / CIM / Get-Volume / tasklist；NVIDIA nvidia-smi 兜底
  （GPU 占用/显存/温度/功耗、每引擎 3D/Copy/Video）。
- Linux：/proc（stat、meminfo、diskstats、net/dev、loadavg、cpuinfo、thermal、
  power_supply、[pid]/stat|status|cmdline|io）+ /sys（drm、hwmon）+ df。
- macOS：sysctl / vm_stat / top / iostat / netstat / ps / pmset / system_profiler；
  每核 CPU 经 mach `host_processor_info` FFI（stride 与合理性校验，失败回退总占用）。
- 电池（三平台）、GPU 引擎、每进程磁盘 I/O（Linux）、温度（可用时）。
- 采样服务：快组 1s / 进程组 3s 双循环、逐项推送、失败保留旧值并记录降级源。
- **启动 <1s**：启动即推送骨架快照（首帧渲染完整布局）；系统信息后台加载不阻塞首屏；
  快组逐源完成逐源推送（最快源先显示）；进程组延迟 800ms 避让首屏；
  Windows CPU 首采样走 Win32_Processor.LoadPercentage 快速路径（免 1s 计数器采样）。

### UI（鼠标优先，参考任务管理器 / 活动监视器）
- 总览：btop 式盒网格（CPU 像素历史、**独立 GPU 盒**：占用历史/显存块条/温度功耗/
  每引擎块条、内存分段条、磁盘容量+实时速率、io 读写像素历史+**时间轴**、网络、进程 TOP），
  盒可见性布局预设、环境光背景、渐变分隔线+交错入场动画。
- **顶栏移除**：主机名·CPU 名 / uptime / 时钟文本行整行删除；暂停/电池/设置
  收进页签行右侧图标方块。
- 总览布局：第一行 GPU/CPU/信息面板三等分等宽（GPU 在前）；第二行左栏
  mem/disks/io（io 加宽、读/写并排、底部时间轴），右栏 net 横排/proc 全量表。
- **导航精简**：总览 + 进程双页签（页签文字加大）；原性能页并入总览；
  设置改为页签行齿轮按钮**弹出窗口**。
- **全页面统一盒壳风格**：进程/设置弹窗与总览同源 BoxShell（方角、图标标题、
  分隔线、等宽字体），弹窗/菜单/芯片方角化；进程右键菜单跟随鼠标。
- 进程：表头排序、搜索、进程树、按镜像名分组、行悬停、右键（结束/复制/详情）、
  单元格占用条、Linux 磁盘 I/O 列。
- 设置：6 主题、强调色、采样/进程刷新频率、图形风格（面积/线/柱）、树/分组/盒可见性；
  JSON 持久化。
- 顶栏：时钟、uptime、电池芯片、暂停、主题菜单；状态栏：采样率、进程数、降级警告。

### 质量
- `flutter analyze` 零告警；单测 + 视图冒烟 + 外壳布局回归测试。
- GPL-3.0。
