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
| CPU 盒 | 每核占用历史、平均频率、温度、Load avg、进程数 | 性能页每核仪表格 + 总览盒；悬停核格显示核号/频率/温度；点击核格高亮 |
| 每核频率 | 缩放图 | 频率曲线叠加占用曲线 |
| CPU 温度 | 传感器读数 | 三端传感器采集，缺失时优雅隐藏 |
| Load average | 1/5/15 min | 总览盒显示 + 悬停说明 |
| 内存盒 | used/buff/cache/available、swap、ZFS 等 | 分段堆叠条（In use/Cached/Buff/Available）+ swap 条 |
| Swap 图 | 换入/换出速率 | swap 使用条 + 速率曲线 |
| 磁盘盒 | 每盘读写速率图、已用/总容量、温度 | 每卷/每盘 IO 曲线 + 容量条；NVMe 温度（可用时） |
| 网络盒 | 每接口上/下速率图、累计流量 | 每接口双曲线 + 累计统计；点击接口固定/取消固定 |
| GPU 盒 | 占用、显存、温度、功耗 | 占用/显存/温度/功耗 + **每引擎曲线（3D/Video/Copy/Compute，任务管理器优点）** |
| 进程盒 | pid/程序/CPU%/MEM%/线程/用户/命令；排序；树视图；反序；过滤；lazy 排序；kill | 进程页：点击表头排序、右键菜单（结束进程/树视图/复制）、搜索框、进程树缩进+展开箭头 |
| 预设 presets | 布局预设切换 | 设置页盒可见性开关（预设式布局自定义）+ 持久化 |
| 主题 | 15+ 配色方案 | 主题切换器 + 强调色选择器，持久化 |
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
- **底部状态栏**：选中进程数、总进程数、采样率显示。
- **搜索框 + 列排序 + 右键菜单** 双平台成熟交互。

## 三、resmgr 增色元素

- 60fps 自绘渐变面积图、悬停十字线读数、圆角辉光盒。
- 盒"展开/收起"动画与点击跳转性能页对应资源。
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
| 磁盘 IO/容量 | ✔ | ✔ diskstats/df | ✔ iostat/df |
| 磁盘温度 | ✖ | ✔ hwmon | ✖ |
| 网络 | ✔ | ✔ /proc/net/dev | ✔ netstat -ib |
| GPU 占用/显存 | ✔ PDH | ✔ sysfs/nvidia-smi | △ 名称/显存 |
| 进程列表/树/kill | ✔ | ✔ /proc | ✔ ps |
| 用户名列 | ✔ tasklist | ✔ /proc | ✔ ps |
| 每进程磁盘 I/O | ✖ | ✔ /proc/[pid]/io | ✖ |

✔=v1 实现 △=尽力/后续 ✖=暂不支持（UI 优雅隐藏）
