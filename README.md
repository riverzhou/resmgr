# resmgr

跨平台资源管理器（File Manager / Resource Manager），基于 [Flutter](https://flutter.dev) 开发，支持 **Windows**、**macOS** 和 **Linux** 三端。

## 功能特性

> TODO: 补充具体功能列表

- [ ] 文件浏览与导航
- [ ] 文件操作（复制 / 移动 / 重命名 / 删除）
- [ ] 待补充…

## 环境要求

- [Flutter SDK](https://docs.flutter.dev/get-started/install)（stable 渠道，3.x）
- 各平台工具链：
  - **Windows**：Visual Studio 2022（含 C++ 桌面工作负载）
  - **macOS**：Xcode
  - **Linux**：`clang`、`cmake`、`ninja-build`、`libgtk-3-dev` 等（见 [Flutter Linux 桌面文档](https://docs.flutter.dev/desktop/linux)）

安装 Flutter 后运行环境检查：

```sh
flutter doctor
```

## 快速开始

```sh
# 获取依赖
flutter pub get

# 运行（指定平台）
flutter run -d windows
flutter run -d macos
flutter run -d linux
```

## 构建发布版本

```sh
flutter build windows   # 产物位于 build/windows/x64/runner/Release/
flutter build macos     # 产物位于 build/macos/Build/Products/Release/
flutter build linux     # 产物位于 build/linux/x64/release/bundle/
```

## 常用命令

| 命令 | 说明 |
| --- | --- |
| `flutter analyze` | 静态分析 |
| `flutter test` | 运行测试 |
| `dart format .` | 代码格式化 |

## 项目结构

> TODO: 项目骨架搭建后补充目录说明

## 许可

TODO: 确定并补充 License。
