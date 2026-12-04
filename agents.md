# AGENTS.md

面向 AI 编码代理的工作区说明。在本仓库中执行任务前请先阅读本文件。

## 项目概述

- **resmgr**：基于 Flutter 的跨平台资源管理器（文件管理器），目标平台为 Windows、macOS、Linux 桌面端。
- 仓库地址：`http://gitlab.riverzhou.cn/river/resmgr.git`
- 当前状态：M1–M6 完成（采集层 + 四页 UI + 持久化），M7 验证打磨中；Windows 实机构建运行通过，
  macOS/Linux 待对应工具链验证（见 docs/ARCHITECTURE.md 里程碑）。
- UI 约定：所有交互鼠标优先（点击/悬停/右键），不依赖键盘快捷键；配色一律取自
  `ResmgrPalette`，图形一律自绘（`lib/ui/widgets/`）。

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
5. **提交前自检**：`flutter analyze` + `flutter test` 通过后再提交。
6. **文档同步**：项目结构、功能发生重大变化时，同步更新 `README.md` 与本文件。
7. **不要提交**构建产物（`build/`、`.dart_tool/` 等）。

## 环境说明

- 本机访问外网需经代理：`192.168.3.251:8888`（命令行用 `HTTPS_PROXY=http://192.168.3.251:8888 curl ...`；Git 内网仓库无需代理）。
- 架构设计见 [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md)，功能全集见 [docs/FEATURES.md](docs/FEATURES.md)，btop 参考截图见 [docs/reference/btop.jpg](docs/reference/btop.jpg)。
- 纯 Flutter 约定：不写原生平台通道代码；系统指标采集仅用 `dart:io`（伪文件读取 / 标准系统命令 / PowerShell），图形全部自绘。

## 待办 / 已知事项

- [x] 创建 Flutter 项目骨架（`flutter create --platforms=windows,macos,linux .`）
- [x] 无头验证工具：`dart run tool/probe.dart`
- [x] 确定状态管理方案、依赖清单（ChangeNotifier + pubspec 零三方依赖，仅 flutter/material_ui）
- [x] 确定开源 License（GPL-3.0，见 LICENSE）
- [x] macOS 每核 CPU 占用（mach host_processor_info FFI + stride/合理性校验回退；待 Mac 实机验证）
- [ ] macOS/Linux 构建验证（需对应平台工具链；**2026-12-04 用户决定暂不验证**：
  WSL 内现有 Flutter 为 Windows 格式无法运行，用户选择不另装/不修；代码层由
  `flutter analyze`（平台无关）与视图测试保证）
