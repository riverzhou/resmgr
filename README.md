# resmgr

跨平台资源 / 任务管理器，基于 [Flutter](https://flutter.dev) **纯 Dart** 实现（无原生平台通道代码），
支持 **Windows / macOS / Linux** 桌面三端。功能对标 [btop](https://github.com/aristocratos/btop) 全集，
并吸收 Windows 任务管理器与 macOS 活动监视器的优点；交互**鼠标优先**。

参考截图：[docs/reference/btop.jpg](docs/reference/btop.jpg)

## 特性

- **总览页**：btop 式盒网格 —— CPU（总曲线 + 每核竖条 + 频率/温度/Load）、GPU（占用 + 显存 +
  每引擎 3D/Copy/Video 曲线，任务管理器优点）、内存（分段堆叠条 + swap）、磁盘（每盘读写双曲线 +
  容量）、网络（每接口上下行双曲线 + 累计）、进程 TOP；所有曲线悬停十字线读数；盒可隐藏/显示
  （预设式布局）；交错入场动画与环境光背景。
- **性能页**：左导航 + 分资源大图，悬停十字线读数；每核独立小图；GPU 引擎小图。
- **进程页**：表头点击排序、搜索过滤、进程树（折叠/展开）、按镜像名分组（任务管理器"应用"式聚合）、
  行悬停高亮、右键菜单（结束进程/复制 PID/详情）、单元格占用条、用户/线程/命令行列、
  Linux 每进程磁盘 I/O。
- **设置页**：6 套配色方案、采样/进程刷新频率、图形风格（面积/线/柱）、树视图/按名分组、
  总览盒可见性；配置纯 dart:io JSON 持久化。
- **采集**：仅用 `dart:io` —— Linux 读 /proc /sys；macOS 用 sysctl/top/iostat/netstat；
  Windows 用 PowerShell PDH 计数器 / CIM / tasklist，NVIDIA 环境 nvidia-smi 兜底；
  平台不支持的指标优雅隐藏。

## 环境要求

- [Flutter SDK](https://docs.flutter.dev/get-started/install) 3.x stable（Dart 3.x）
- Windows：Visual Studio 2022（C++ 桌面工作负载）；macOS：Xcode；
  Linux：`clang cmake ninja-build libgtk-3-dev`（见 [Flutter Linux 桌面](https://docs.flutter.dev/desktop/linux)）

```sh
flutter doctor
flutter pub get
flutter run -d windows   # 或 macos / linux
flutter test             # 单测 + 视图冒烟测试
flutter analyze          # 静态检查（零告警要求）
dart run tool/probe.dart # 无头验证当前平台采集器
```

## 文档

- [docs/FEATURES.md](docs/FEATURES.md)：btop 功能全集对照表 + 平台能力矩阵
- [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md)：分层架构与里程碑
- [agents.md](agents.md)：AI 代理工作约定

## 许可

本项目采用 [GPL-3.0](LICENSE) 许可证发布。
