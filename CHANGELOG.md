# Changelog

## 1.0.0（开发中）

### 采集层（纯 dart:io，无原生平台通道）
- Windows：PowerShell PDH 计数器 / CIM / Get-Volume / tasklist；NVIDIA nvidia-smi 兜底
  （GPU 占用/显存/温度/功耗、每引擎 3D/Copy/Video）。
- Linux：/proc（stat、meminfo、diskstats、net/dev、loadavg、cpuinfo、thermal、
  power_supply、[pid]/stat|status|cmdline|io）+ /sys（drm、hwmon）+ df。
- macOS：sysctl / vm_stat / top / iostat / netstat / ps / pmset / system_profiler；
  每核 CPU 经 mach `host_processor_info` FFI（stride 与合理性校验，失败回退总占用）。
- 电池（三平台）、GPU 引擎、每进程磁盘 I/O（Linux）、温度（可用时）。
- 采样服务：快组 1s / 进程组 3s 双循环、逐项推送、失败保留旧值并记录降级源。

### UI（鼠标优先，参考任务管理器 / 活动监视器）
- 总览：btop 式盒网格（CPU 每核竖条、GPU、内存分段条、磁盘、网络、进程 TOP），
  悬停十字线读数、盒可见性布局预设、交错入场动画、环境光背景。
- 性能：左导航 + 分资源大图、每核小图、GPU 引擎小图、悬停读数。
- 进程：表头排序、搜索、进程树、按镜像名分组、行悬停、右键（结束/复制/详情）、
  单元格占用条、Linux 磁盘 I/O 列。
- 设置：6 主题、强调色、采样/进程刷新频率、图形风格（面积/线/柱）、树/分组/盒可见性；
  JSON 持久化。
- 顶栏：时钟、uptime、电池芯片、暂停、主题菜单；状态栏：采样率、进程数、降级警告。

### 质量
- `flutter analyze` 零告警；单测 + 视图冒烟 + 外壳布局回归测试。
- GPL-3.0。
