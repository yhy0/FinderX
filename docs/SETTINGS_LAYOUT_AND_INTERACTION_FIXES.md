# 设置布局、临场感知、卷容量与 Dock 速览修复

2026-12-25 上午，针对用户实际截图和交互问题在本地 checkout 修复。未替换实际安装/运行中的 Finder X。

## 1. 设置窗口宽度与页面切换

真实 AppKit 控件的 offscreen 复现：窗口要求 640pt，切换标签时页面的 Auto Layout fitting minimum 反向扩大内容视图。此前观测如下（逻辑点）：

| 页面 | 修复前内容宽 | 修复后（overlay 滚动条、640pt 窗口） |
|---|---:|---:|
| 粘贴板 | 641.5 | 640 |
| 快捷键 | 927 | 640 |
| 输入法 | 745 | 640 |
| 系统 | 1518 | 640 |

根因不是文字字号或某一页的动画，而是共用 SettingsUI 行工厂默认单行说明，长标题、说明、应用名、路径、状态与横向控件累积出最小窗口宽度。修复：

- 描述与标题默认多行，横向低压缩阻力、明确随剩余文本宽度布局，动态文字增加垂直高度，而非扩大视口；保持原边距、卡片分隔、液态玻璃。
- 右侧按钮、开关、快捷键录制器组保持紧凑和可操作，避免横向拉伸；长应用名、Bundle ID/路径、字体预览和状态标题合理截断，完整文本保留 tooltip；状态说明则自动换行。
- 原生 10 项工具栏切换保留，窗口初始尺寸恢复原本 640×560pt、最小 560×500pt，用户仍可手动拉宽。不掩盖超出内容、不横向滚动。系统启用传统滚动条时保留系统原生 gutter（约 17pt），不改变窗口宽度。
- 基于隔离 volatile UserDefaults 的中英双语、560/640/900pt 布局矩阵：10 页×3 宽度×2 语言及回到 640 重复切换。逐项检查实际 window、scroll viewport、document width 与原生控件边界，并注入合成长名称、规则、路径、字体大小。20 张非可见页面截图检查通过。动态说明高度增加、重新缩放后回到原始尺寸，控件组不变宽。

## 2. 临场感知设备识别

图中原来的 Apple BLE + UUID 后缀并非系统设备名称，更不是 Apple Account 或设备所有权证据。Core Bluetooth 的 `CBPeripheral.name` 是可用的 GAP 名称，广播 local name 是备选；优先显示前者并标明来源。不公开名称的广播只统计标识数量（不是物理设备数），不提供绑定按钮。重名候选不允许直接绑定，命名候选需要用户核实后确认，UI 使用稳定 UUID 而非 RSSI 排序/行号。

macOS 已配对设备列表独立显示名称与连接状态作为参考，不把 IOBluetooth 名称或 RSSI 与匿名 BLE UUID 猜测关联。移除按同名自动写入 MAC、重新映射 BLE UUID 的旧逻辑；已绑定的设备继续以准确 UUID 识别，系统标识变化可能需要重新绑定。命名本身也不证明所有权；设备未公开名字时不会假冒真实设备，仍需让设备进入可发现状态或在系统蓝牙设置核对。iPhone/Apple Watch 并非总是提供可读取的名称，不能承诺从公开接口识别每一台 Apple 设备。未执行用户真实扫描、绑定或锁屏。

参考：[CBPeripheral.name](https://developer.apple.com/documentation/corebluetooth/cbperipheral/name)、[CBPeer.identifier](https://developer.apple.com/documentation/corebluetooth/cbpeer/identifier)、[IOBluetoothDevice 配对列表](https://developer.apple.com/documentation/iobluetooth/iobluetoothdevice/paireddevices())。

## 3. 卷容量

之前 `refreshUI()` 仅在「空间分析」页查询卷容量，其他主功能页主动清空 toolbar label/bar。修复后所有页共用当前目录对应卷的可用容量及进度条，根卷真实只读查询成功。仅活跃 workspace 按需启动，单飞 utility metadata 查询、15 秒节流，切换页面保留已获取值；路径变化、清理、卷挂卸等事件刷新；失效的旧结果不上屏，读取失败显示「不可用」。不恢复持续轮询或目录扫描，保留原容量条动画。

## 4. Dock 悬停窗口速览

从实际代码找到可以复现的交互缺陷：老的全局 click 仅按点落在卡片区域判断，可能误触 Dock；移到卡片进行 native NSButton tracking 时遗留的离开 timer、轻微 drag 会先关闭卡片。全宽桥接区域、旧 AX 探测、过大的卡片可能残留前一个应用或遮挡 Dock。

改为真实本地面板事件、完整行按压/释放生命周期、离开时实际位置二次校验和可取消旧任务；缩短/收窄跨越 Dock 与卡片的活动走廊；按显示器可用区域向内排布、显示完整可操作行，增加行悬停反馈。Dock 点击同时要求 AX 命中窗口几何验证，以避免速览卡片触发原最小化。仍是默认关闭、仅 AX 窗口标题/状态，零录屏、无额外定时轮询，保留既有材质与动画。用户未描述具体 Dock 症状，本次是实际代码的确定问题修复，不宣称已复现用户真 Dock 操作。

## 验证

- 12 个设置布局、容量、BLE 聚焦回归全部通过（另含 Dock 3 项交互/几何回归在全量）。
- 全仓 231 项定义，216 项常规测试通过，15 项显式 opt-in 默认跳过，0 失败。测试包括实际原生设置控制器、根卷元数据读取、纯 BLE 身份策略、Dock 命中与几何。
- Release 构建 `swift build -c release --jobs 6` 成功（102.36 秒），`git diff --check` 无错误。未操作真实蓝牙设备或 Dock 窗口、未安装替换 App、未提交 Git。
