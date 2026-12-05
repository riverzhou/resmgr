# resmgr

[![CI](https://github.com/riverzhou/resmgr/actions/workflows/ci.yml/badge.svg)](https://github.com/riverzhou/resmgr/actions/workflows/ci.yml)
[![Release](https://github.com/riverzhou/resmgr/actions/workflows/release.yml/badge.svg)](https://github.com/riverzhou/resmgr/actions/workflows/release.yml)
[![License: GPL-3.0](https://img.shields.io/badge/license-GPL--3.0-blue.svg)](LICENSE)

跨平台资源 / 任务管理器，基于 [Flutter](https://flutter.dev) **纯 Dart** 实现（无原生平台通道代码），
支持 **Windows / macOS / Linux** 桌面三端。功能对标 [btop](https://github.com/aristocratos/btop) 全集，
并吸收 Windows 任务管理器与 macOS 活动监视器的优点；交互**鼠标优先**。

参考截图：[docs/reference/btop.jpg](docs/reference/btop.jpg)

## 截图

总览页（btop 式盒网格：GPU / CPU / 每核面板 + 内存 / 磁盘 / 网络 / IO + 全量进程表）：

![总览页](docs/screenshots/overview.png)

进程页（进程树视图：排序 / 搜索 / 分组 / 右键菜单）：

![进程页](docs/screenshots/processes.png)

## 下载

到 [GitHub Releases](https://github.com/riverzhou/resmgr/releases) 下载对应平台的安装包：

| 平台 | 包 | 说明 |
| --- | --- | --- |
| Windows | `resmgr-*-windows-x64.zip` | 解压后运行 `resmgr.exe` |
| macOS | `resmgr-*-macos-arm64.zip` | Apple Silicon；解压后拖入应用程序 |
| Linux | `resmgr-*-linux-x64.tar.gz` | 解压后运行 `bundle/resmgr` |

发布包由 GitHub Actions 三端 CI 构建（Windows / macOS 用 latest runner，
Ubuntu 用 26.04 runner），推送 `v*` 标签自动构建、打包并发布。

## 特性

- **总览页**：btop 式盒网格 —— 第一行 GPU / CPU / 每核信息面板三等分等宽
  （每核网格 4/6/8 列固定档位，按核数自动选择，64 核也正确显示）；第二行
  左栏 内存（分段堆叠条 + swap）/ 磁盘（容量块条 + 实时速率）/ 网络
  （**一张网卡一行**：速率 + 迷你历史图 + 累计；仅展示启用且已连接的
  网卡，禁用/未插线/隧道伪接口/回环隐藏）/ io（读/写像素历史），
  右栏 全量进程表**独占整块**（彩色化：斑马纹 + 负载色条 + 语义列色 +
  内联迷你块条）；盒内行布局自适应铺满（默认窗口不滚屏、无空白）；
  布局流式铺满窗口（无缩放留白空带）；盒可隐藏/显示；渐变分隔线 + 交错入场动画。
- **极简顶栏**：页签行中段以细字显示 主机 · CPU · 时钟（不浪费空间）；
  暂停、电池、设置、降级告警以图标收在页签行右侧；无底部状态栏。
- **启动 <1s + 同步刷新**：打开即渲染完整布局骨架，首屏逐源填充；稳态改为
  **批量推送**——快组全部源完成后一次刷新，所有盒同一帧更新（不再各自为政）；
  Windows CPU 首采样走即时读数快速路径，无需等待计数器采样间隔。
- **双页签导航**：总览 + 进程（原性能页信息已并入总览）；设置为**按钮弹出窗口**
  （页签行右侧齿轮按钮），不占页签。默认窗口 **1440x900**；布局流式铺满窗口，
  小于最小设计尺寸（总览 1200x820 / 进程 860x600）时整体等比缩放兜底，
  极小窗口不溢出。
- **全页面统一风格**：进程页/设置弹窗与总览同源盒壳（方角、图标标题、等宽字体）。
- **进程页**：表头点击排序、搜索过滤、进程树（折叠/展开）、按镜像名分组（任务管理器"应用"式聚合）、
  行悬停高亮、**自绘紧凑右键菜单**（26px 行高、方角、跟随鼠标：展开/折叠、
  详情、复制 PID、结束进程）、单元格占用条、用户/线程/命令行列、
  Linux 每进程磁盘 I/O。
- **设置弹窗**：**主题模式（深色 / 浅色 / 跟随系统**——自动探测桌面明暗并轮询）、
  采样/进程刷新频率、树视图、总览盒可见性；配置纯 dart:io JSON 持久化。
- **系统托盘**：三个独立托盘项（CPU / GPU / 内存），各为单柱**水位图标**
   （任务管理器观感，颜色区分）+ 悬停百分比提示，1s 刷新；三端纯 FFI
   （Windows Shell_NotifyIconW / macOS NSStatusItem / Linux StatusNotifierItem），
   零三方包、无平台通道。
- **采集**：仅用 `dart:io` / `dart:ffi` —— Linux 读 /proc /sys；macOS 用
  sysctl/top/iostat/netstat（每核 CPU 为 mach FFI）；Windows 进程明细走纯 FFI
  （快照 + GetProcessTimes + GetProcessMemoryInfo + TokenUser），CPU 计数器走
  纯 FFI PDH，磁盘/网络速率走原生 typeperf / wmic / GetIfEntry，NVIDIA 环境
  nvidia-smi 兜底；平台不支持的指标优雅隐藏。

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
