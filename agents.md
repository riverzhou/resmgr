# AGENTS.md

面向 AI 编码代理的工作区说明。在本仓库中执行任务前请先阅读本文件。

## 项目概述

- **resmgr**：基于 Flutter 的跨平台资源管理器（文件管理器），目标平台为 Windows、macOS、Linux 桌面端。
- 仓库地址：GitHub `https://github.com/riverzhou/resmgr`（发布与 CI 主仓库）；
  内网 GitLab `http://gitlab.riverzhou.cn/river/resmgr.git`（镜像）。
- 当前状态：**v1.0.1 已发布**；工作分支含 1.0.2 修复（wmic CSV 引号感知、
  NET 三端过滤、默认分辨率不滚屏），**月底发版**（M1–M8 完成：采集层 + 双页 UI + 持久化 + 三端托盘 +
  发布 CI）。Windows 实机构建运行通过；macOS/Linux 由 GitHub Actions 三端 CI 构建验证
  （见 .github/workflows/ 与 docs/ARCHITECTURE.md 里程碑）。
- UI 约定：所有交互鼠标优先（点击/悬停/右键），不依赖键盘快捷键；配色一律取自
  `ResmgrPalette`（深色/浅色两套精选主题 + 跟随系统模式，由 `AppState.palette`
  解析；语义色 danger/warn/ok 与数据系列色均按主题调校），图形一律自绘
  （`lib/ui/widgets/`）。默认窗口 1440x900（三端 runner 各自设置）。

## 技术栈

- **语言**：Dart（Flutter 3.x stable）
- **框架**：Flutter（desktop 支持：windows / macos / linux）
- **包管理**：pub（`flutter pub get`）

## 常用命令

```sh
flutter pub get        # 拉取依赖
flutter analyze        # 静态分析，提交前必须通过
flutter test           # 运行测试
dart format .          # 格式化代码
flutter run -d <windows|macos|linux>   # 运行
flutter build <windows|macos|linux>    # 构建发布版
```

## 代理工作约定

1. **先读后写**：修改任何文件前先阅读其现有内容；不要凭空假设项目结构。
2. **保持 Dart 规范**：遵循 `flutter analyze` 与 `dart format` 的检查结果，不引入 lint 警告。
3. **跨平台意识**：涉及文件系统、路径、进程调用的代码必须考虑三端差异，避免使用平台专属 API 而不做条件处理（必要时使用 `dart:io` 的 Platform 判断或条件导入）。
4. **路径规范**：代码中不要硬编码 Windows 反斜杠路径，使用 `package:path` 等跨平台路径库。
5. **提交前自检**：`flutter analyze` + `flutter test` + `dart format` 通过后再提交。
6. **文档同步**：项目结构、功能发生重大变化时，同步更新 `README.md` 与本文件。
7. **不要提交**构建产物（`build/`、`.dart_tool/` 等）。
8. **发布约定**：推送 `v*` 标签触发 release.yml（三端打包 + GitHub Releases +
   CHANGELOG 对应小节为发布说明）；CHANGELOG 小节标题格式 `## x.y.z（YYYY-MM-DD）`，
   发布说明提取脚本按 `## 版本` 到下一个 `## `/`### ` 之间的内容截取。
9. **文档截图**：Windows 4K @200% 缩放下截屏必须 DPI 感知（SetProcessDpiAwarenessContext(-4)
   + 物理坐标 + DWM 可见区），BitBlt 对 GPU 合成窗口返回陈旧帧不可用；
   方法见 docs/screenshots/ 与本次 v1.0.0 发布记录。

## 环境说明

- 本机访问外网需经代理：`192.168.3.251:8888`（命令行用 `HTTPS_PROXY=http://192.168.3.251:8888 curl ...`；Git 内网仓库无需代理）。
- 架构设计见 [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md)，功能全集见 [docs/FEATURES.md](docs/FEATURES.md)，btop 参考截图见 [docs/reference/btop.jpg](docs/reference/btop.jpg)。
- 纯 Flutter 约定：不写原生平台通道代码、不引三方包；系统指标采集仅用
  `dart:io` / `dart:ffi`（伪文件读取 / 标准系统命令 / 纯 FFI
  系统调用，如 macOS mach、Windows toolhelp+token+PDH），图形全部自绘。

## 待办 / 已知事项

- [x] 创建 Flutter 项目骨架（`flutter create --platforms=windows,macos,linux .`）
- [x] 无头验证工具：`dart run tool/probe.dart`
- [x] 确定状态管理方案、依赖清单（ChangeNotifier + pubspec 零三方依赖，仅 flutter/material_ui）
- [x] 确定开源 License（GPL-3.0，见 LICENSE）
- [x] macOS 每核 CPU 占用（mach host_processor_info FFI + stride/合理性校验回退；待 Mac 实机验证）
- [x] macOS/Linux 构建验证：改由 GitHub Actions 三端 CI 承担（ci.yml /
  release.yml；windows-latest / macos-latest / ubuntu-26.04，Flutter 3.50.1 钉扎）。
  本地仍不装 macOS/Linux 工具链（2026-12-04 用户决定）；macOS 托盘图标行序等
  仅能实机核对的假设在代码注释中标注为"首台 Mac 第一优先核对项"。
