# resmgr 功能全集

目标：实现 [btop](https://github.com/aristocratos/btop) 的全部功能（超集），并吸收
[Windows 任务管理器](https://support.microsoft.com/windows/task-manager) 与
[macOS 活动监视器](https://support.apple.com/guide/activity-monitor/welcome/zh) 的优点。
交互范式：**鼠标优先**（所有 btop 的键盘快捷键操作均提供等效鼠标操作），
并参考任务管理器/活动监视器的列排序、右键菜单、工具栏等成熟交互。

参考截图：[docs/reference/btop.jpg](reference/btop.jpg)

## 一、btop 功能对照表（全集）

| btop 功能 | btop 行为 | resmgr 实现（鼠标化） |
| --- | --- | --- |
| CPU 盒 | 每核占用历史、平均频率、温度、Load avg、进程数 | 总览盒每核网格（4/6/8 列固定档位，按核数选最小可容纳档）+ 像素历史；温度/频率缺失优雅隐藏 |
| 每核频率 | 缩放图 | 频率曲线叠加占用曲线 |
| CPU 温度 | 传感器读数 | 三端传感器采集，缺失时优雅隐藏 |
| Load average | 1/5/15 min | 总览盒显示 + 悬停说明 |
| 内存盒 | used/buff/cache/available、swap、ZFS 等 | 分段堆叠条（In use/Cached/Buff/Available）+ swap 条 |
| Swap 图 | 换入/换出速率 | swap 使用条 + 速率曲线 |
| 磁盘盒 | 每盘读写速率图、已用/总容量、温度 | 每卷/每盘 IO 曲线 + 容量条；NVMe 温度（可用时） |
| 网络盒 | 每接口上/下速率图、累计流量 | 每接口双曲线 + 累计统计；点击接口固定/取消固定 |
| GPU 盒 | 占用、显存、温度、功耗 | **总览独立 GPU 盒**（占用像素历史 + 显存块条 + 温度/功耗 + 每引擎块条 3D/Video/Copy/Compute，任务管理器优点） |
| 进程盒 | pid/程序/CPU%/MEM%/线程/用户/命令；排序；树视图；反序；过滤；lazy 排序；kill | 进程页：点击表头排序、右键菜单（结束进程/树视图/复制）、搜索框、进程树缩进+展开箭头 |
| 预设 presets | 布局预设切换 | 设置页盒可见性开关（预设式布局自定义）+ 持久化 |
| 主题 | 15+ 配色方案 | **深色 / 浅色 / 跟随系统**三模式（纯 dart:io 探测桌面明暗：注册表 / defaults / gsettings，3s 轮询），持久化 |
| 配置 | 刷新间隔、proc 检查间隔、符号、圆角、TTY | 设置页：刷新率、进程刷新率、图形符号风格 |
| 头部 | 时钟、uptime | 顶栏实时时钟 + 运行时长 |
| 电池 | 电池电量计 | 笔记本电池盒（有电池时） |
| 暂停 | 暂停刷新 | 顶栏暂停按钮（鼠标） |

## 二、任务管理器 / 活动监视器 吸收的优点

- **GPU 每引擎曲线与每适配器显存**（任务管理器性能页）。
- **列内迷你占用条**：CPU%/内存% 单元格背景条，一眼看出热点。
- **进程分组**：按应用/后台进程分组（任务管理器"应用"与"后台进程"），可展开。
- **启动影响/用户名列**（任务管理器）：Windows 用户名列（tasklist 采集）。
- **能效列**（活动监视器 Energy）：计划项 —— 不做假数据代理，待有可靠来源再实现。
- **磁盘活动列**（活动监视器）：按进程读写（Linux/Windows 可采集时）。
- **进程数徽标**：进程盒标题右上角显示当前计数；采样/刷新频率在设置弹窗配置（无底部状态栏）。
- **搜索框 + 列排序 + 右键菜单** 双平台成熟交互。

## 三、resmgr 增色元素

- **首帧即布局（<1s）**：启动即推送骨架快照渲染完整界面，各源数据到达即填充
  （逐源推送，最快源先显示）；Windows CPU 首采样走 LoadPercentage 快速路径。
- 全页面统一 btop 方角盒壳风格（总览/进程/设置弹窗同源 BoxShell）。
- 盒壳悬停抬升 + 强调色渐变分隔线 + 辉光；总览各盒交错入场动画。
- 自绘像素历史图（btop braille 观感）、块状进度条、环境光背景。
- 设置为按钮弹出窗口（不占页签）；进程右键菜单跟随鼠标位置。
- 多主题 + 强调色 + 图形符号风格（braille/柱状/平滑）。
- 设置持久化（纯 dart:io JSON，不引入插件）。
- 进程树完整展开/折叠、双击进程查看详情浮层（命令行、起止时间等）。

## 四、平台能力矩阵（v1）

| 能力 | Windows | Linux | macOS |
| --- | --- | --- | --- |
| 总/每核 CPU% | ✔ PDH | ✔ /proc/stat | ✔ top 总 + mach FFI 每核（失败回退总占用） |
| CPU 频率 | ✔ 计数器 | ✔ cpuinfo | ✔ top |
| CPU 温度 | △ 尽力 | ✔ thermal_zone | △ 后续 SMC |
| 内存/swap | ✔ | ✔ meminfo | ✔ vm_stat/sysctl |
| 磁盘 IO/容量 | ✔ | ✔ diskstats/df | △ 容量 ✔（iostat 无方向速率列，速率优雅隐藏） |
| 磁盘温度 | ✖ | ✔ hwmon | ✖ |
| 网络 | ✔ | ✔ /proc/net/dev | ✔ netstat -ib |
| GPU 占用/显存 | ✔ PDH | ✔ sysfs/nvidia-smi | △ 名称/显存 |
| 进程列表/树/kill | ✔ | ✔ /proc | ✔ ps |
| 用户名列 | ✔ 纯 FFI TokenUser+LookupAccountSidW | ✔ /proc | ✔ ps |
| 每进程磁盘 I/O | ✖ | ✔ /proc/[pid]/io | ✖ |

✔=v1 实现 △=尽力/后续 ✖=暂不支持（UI 优雅隐藏）
