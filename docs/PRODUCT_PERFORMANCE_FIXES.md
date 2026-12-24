# Finder X 全产品性能整改（2026-12-25）

依据 `PRODUCT_PERFORMANCE_AUDIT.md` 的实测和代码审查，首先修正与真实业务状态相关的交互，再优化 UI 主线程、资源生命周期以及高频动效。保留原生玻璃、流光、磁吸/液态水滴、宠物不同画风、文件成功落位和现有用户功能；未替换运行中的安装版、未提交 Git。

## 实现点

| 模块 | 本轮实现 | 保守边界 |
|---|---|---|
| 分屏与目录导航 | 分屏持久原生窗格；前进/返回等真实目录结果才 reveal，浏览区只动 live layer；列表/缩略图匹配可见 URL 的已有小图标，不再整屏同步 raster；动画输入保护 | 大目录的完整列表排序与部分恢复展开仍有主线程工作；后续可将目录排序进一步后台化 |
| 目录树、窗口、标签页 | 单目录展开后台 bounded worker + 取消/过期防护；容量信息后台缓存；隐藏窗口与 focus-hidden pane defer UI snapshot，仍保留数据和真实状态；暂停不活跃 tab 时存标量选择/展开路径/滚动；会话高频持久化合并；标签页动画 generation/input shield | 显式递归展开/恢复复杂嵌套路径保留确定性同步语义；未实现完整 cold-tab controller LRU |
| 检查器/侧边栏 | Inspector selection signature、稳定字段复用、预览取消代际；Sidebar 容量和常规 favorites 查询异步 snapshot、最新代际、拖拽期间冻结发布并保留选中 ID | 显式收藏修改原有同步 API 保留；FinderTagStore cache 仍在 main，未改真实收藏 |
| 清理 Treemap | keyed tile CALayer 原生 rect/opacity morph，快速反转读 presentation，而非双截图；旧层有上限、Other 区块只汇总不可操作；点击/菜单 settle shield，真实面积 | 仍需用户实际视觉检查多层下钻与流光；不以帧率为由降低数据/清理安全 |
| 清理扫描/卸载 | cached report 后台 generation/cancel；进度和报告变化分离、隐藏暂停 UI/完成后补回收；Junk 5Hz 合流、子加载取消；卸载单 App focus token、用户取消勾选保持 | 未扫描用户真实目录/卸载真实应用；全盘压力和网络盘需要单独 release profile |
| Spotlight | 持久扩展玻璃 host 裁切，相同最终宽度避免在 morph 内全列表重排；generation 反转；稳定 item ID、输入后旧 query/旧选择立即失效，结果/应用 tile 可视范围虚拟化，元数据后台补齐/缓存；进程操作校验 PID 生存身份 | 递归搜索翻页仍可能重扫，只缓存元数据；真实全盘系统检索未测；不执行任何真实窗口/进程操作 |
| Diff 与预览 | worker 真取消、旧 progress 代际隔离、partial 结果禁写、单项同步串行；大列表后台 filter、限量 progress；文本 diff 行数/复杂度预算；代码高亮 latest-wins；HTML/Archive 取消、关闭清临时资源、预览字节/JSONL 行数硬上限并提示 | 仍可进一步做 Diff 主线程 projection 与 HTML 增量 DOM 渲染；2MiB 代码/1MiB HTML/4000 JSONL 行是预览预算，不改变原始文件 |
| 剪贴板 | SQLite drawer count/page/source 后台一致查询、130ms debounce/cancel+generation；metadata ID diff、结构变化安全重载与 scroll/selection anchor；可逆同通道动画/Reduce Motion＋输入保护；display link 惯性；thumbnail singleflight、两并发、取消离屏、decoded-byte budget | 完整 drawer/真实 sqlite 未在用户库执行；结构变化并非全量 collection batch 动画；保留各消费者 privacy policy |
| 暂存架/对象 | 一个 shared pasteboard change clock（剪贴板/shelf 独立启停和隐私）；shared display-link clock+旧系统fallback，液桥与胶囊保留；每屏全屏 overlay 结束立即 orderOut、闲置1s关闭/断屏释放；nearest TTL one-shot+visible countdown，O(1) lookup、decoded byte cache/文件身份、取消离屏任务、drag事件合并 | WindowServer/IOSurface 实际节省量待 release Instruments；动态显示器、跨 App 原生 drag、真实 TTL 仍需手工 QA |
| 系统状态/桌面组件/宠物 | generation/singleflight+compact投影；按需端口 broker/cancel；稳定 PID+start/UID 校验、差量行/滚动锚；图表真实历史位移、共享60Hz短 clock、dirty guard，保留流光；widget可见/mode订阅、结构变更才layout；pet同帧去重/release context；World decoded-byte LRU而非满清；Box整理后台批次，部分失败记录真实成功undo | 全部采样、硬件、窗口/Dock实际设备行为未强制执行，宠物保留原低频有意节奏，不宣称120视觉FPS；端口 broker只在调用需要时启动 |
| 全局设置 | typed key+domain 通知（无值泄漏），同值 no-op，RSSI 原子阈值提交，AppDelegate 仅路由相关服务；玻璃/标签页/设置/工具/后台模块按关心字段更新；Clipboard settings storage stats后台合并，隐藏不扫存储目录 | 未将 slider 强制改成 release-only；局部效果仍实时更新；legacy通知保留全量兼容 |
| 常驻辅助能力 | Presence 真 UUID 按钮/扫描 owner/token、BLE批次时间戳过滤、稳定行；Dock listen-only专用 runloop、AX后台串行及超时/旧事件/前台检查；GlobalInput关闭不统计/锁屏停止/源端事件合批；窗口管理实际外部 AX结果；热力图稳定排行/隐藏退订；AgentHub单飞/缓存/图片后台，Quota并发2及取消；BatteryGuard按需poll/mtime缓存/硬件最新状态重评；文件传输latest-progress 10Hz合并+最终真实结果 flush | 未改安全阈值精度，不擅自锁屏/配对/调整真实窗口；LLM增量索引、超大 AgentHub 文本分页、Battery helper硬进程超时、长期输入统计增量磁盘格式仍待后续专项 |

## 代码和回归边界

这轮直接修改工作区，不是仅写设计建议；先在合成 fixture 验证，用户真实数据/剪贴板历史/桌面整理/设备操作不用于测试。全仓普通回归 `swift test --jobs 6`：141项，129通过，12项显式 opt-in 跳过，0失败；其中新增覆盖 settings key/atomic threshold、shelf生命周期、clipboard DB一致性/监听与 thumbnail singleflight、清理点击保护/Other/卸载选区、Diff后台取消+预览预算、PID 与桌面部分成功undo、输入隐私与Presence owner、传输进度coalescing等。原生可见 fixture 后续对照附于下方。

不能把上述机制修复等同于真实安装版各功能均已手工验收；特别是 AX、蓝牙、跨应用拖拽、清理真实菜单，要在新构建由用户实际操作/专门安全用例确认。仅编译/单测不保证完整视觉体验。

## 同机对照复测（120Hz callback）

上一轮 `PRODUCT_PERFORMANCE_AUDIT.md` 是优化前基线。本轮按同一 workload 串行运行，同一 Mac 上的其他进程和内存 allocator 会波动。FPS 为 display-link 回调而非 GPU 呈现；CPU单核口径，峰值为测试进程采样 physical footprint。不是各模块独占内存；不同进程热身态不同，尤其跨页面累积不可简单相减。P95在两轮不少空闲场景仍约16–18ms，因此**不宣称稳定满120Hz**。

| 场景 | callback FPS 前→后 | CPU % 前→后 | footprint 峰值 MiB 前→后 | 最大同步耗时 ms 前→后 |
|---|---:|---:|---:|---:|
| Treemap 快速逆转 | **78.04→116.51** | **37.7→9.4** | 255.2→28.0 | 66.46→13.58 |
| Treemap 常规下钻 | 111.38→114.63 | 8.6→5.9 | 177.8→27.7 | 32.46→18.21 |
| Treemap 10Hz选择 | 116.84→118.68 | 11.2→3.5 | 170.9→24.6 | 0.16→2.81 |
| 扫描反馈 | 119.28→119.50 | 7.6→3.3 | 246.5→29.9 | 0.29→0.32 |
| 剪贴板缩略图解码组件 | 118.38→118.94 | **31.5→21.4** | 136.5→102.2 | 0.18→0.43（提交） |
| 水滴/落位组件 | 119.71→119.52 | 3.6→2.9 | 103.9→78.9 | 6.23→5.16 |
| 状态2秒更新 | 118.45→118.73 | 4.1→2.3 | 94.1→71.7 | 5.48→9.49 |
| 状态筛选压力 | 114.11→116.78 | **14.0→5.6** | 94.5→72.8 | 8.66→14.20 |
| compact widget2秒更新 | 117.54→120.08 | 4.2→2.2 | 66.0→70.5 | **11.73→1.40** |
| 宠物8Hz实际动态帧 | 118.75→119.18 | 6.1→6.3 | 92.6→71.0 | 0.07→0.06（提交） |
| 宠物1.67Hz睡眠 | 118.74→119.95 | 2.7→2.4 | 92.5→70.9 | 0.06→0.02（提交） |
| 目录导航/列表缩略图 | 107.02→109.72 | 13.7→13.2 | 228.9→207.7 | 50.30→40.96 |
| 目录树展开/收起 | 107.83→109.28 | 14.1→15.5 | 258.9→232.2 | 28.21→23.55 |
| 检查器 dock 开关 | 113.12→113.70 | 7.9→8.0 | 290.4→263.0 | 70.31→70.05 |
| 检查器选区切换 | 113.71→116.79 | 7.8→5.1 | 290.7→263.5 | 25.69→11.49；平均20.88→3.38 |

Treemap 快速逆转前起点177.7→峰255.2（增加77.5），后起点26.6→峰28.0（增加1.4），移除截图的收益在增量上也清晰。目录扫描3584个真实临时文件原0.074s、现0.081s，不能声称扫描算法加速（主要优化扫描反馈和缓存下钻阻塞）。剪贴板 synthetic thumbnail 组件 CPU下降，但真实 drawer SQL 和 full-screen overlay 必须另测；不能把其他页面释放内存归因于其中单一组件。状态表局部更新降低平均进程CPU，但单次更新最大值略高；Pet主动动画本身未性能回归到需要削减效果，静态去重需要另设静态重复帧 AC。检查器 dock 仍有约70ms同步窗口布局，目录树 CPU在此轮略高，需要进一步独立 Main Thread / Layout profiling，未达到满帧。所有该组7项可见/投影回归通过，包括实际目录树异步展开加载到24个临时子文件（非空操作）。

| Diff/Spotlight/预览场景 | callback FPS 前→后 | CPU % 前→后 | footprint 峰值 MiB 前→后 | 最大同步耗时/阶段前→后 |
|---|---:|---:|---:|---:|
| Spotlight 胶囊静态命令开合 | **93.22→102.68** | 20.1→21.1 | 81.5→67.0 | 30.73→22.70ms |
| Spotlight 静态命令键盘选择 | 119.10→116.44 | 5.7→6.4 | 83.1→67.6 | 1.65→2.80ms |
| Directory Diff 扫描 1200项/侧 | 118.25→119.51 | 5.2→5.5 | 173.3→88.7 | 4.38→3.51ms（提交） |
| Directory Diff 800差异筛选滚动 | 117.83→118.65 | 9.2→10.4 | 175.3→90.6 | 7.59→8.61ms |
| FileDiffEngine 2200行 | 119.39→119.00 | 3.3→3.9 | 177.6→175.2 | 实际引擎12.58→9.97ms |
| 递归名字服务：2400文件首200项 | — | — | — | 2.20→1.68ms |
| 代码预览2200行整段切换 | 105.96→103.14 | 13.5→14.8 | 50.3→51.1 | 60.24→64.44ms |
| 代码预览2200行滚动 | 115.87→110.28 | 11.0→13.1 | 181.3→181.6 | 4.40→5.45ms |

新设真实 Spotlight 注入1000个 synthetic 文件结果测试：初次显示117.68回调/s，CPU6.1%，峰72.1MiB；每80ms远距离跳选/滚动（不是普通连续手势）92.84回调/s、CPU27.5%、峰119.8MiB，最多挂载视图数<40，结果重排时选择 ID 保持，消失后不回退激活其他条目。未发真实 Spotlight query。虚拟化解决无限视图/身份问题，但远距跳转/可见行创建和图标/metadata 仍昂贵，不能称搜索已满帧。

Diff 结果安全/取消测试通过，当前少量 CPU 差异无定论；实际文件引擎稀疏差异结果正确。代码预览改的是取消/字节预算/避免长期过期工作，重复整段 NSTextStorage render 仍然是高成本，复测没有提升 FPS，甚至略差。后续应针对大文本构造批量 attributed runs、TextKit 稳定 viewport/分页，按冷/热渲染分开测。Spotlight 胶囊开合提升约9.5回调/s，CPU未降，仍需 native window compositor/Auto Layout profiling；不宣称 120Hz 稳定。5项 Diff/Search/Preview专项全部通过，包括新增1000条结果虚拟化与稳定ID。两组12项专项（含一个compact projection）均通过，无真实用户数据访问或动作执行。

最后单独重跑实际四窗格 fixture（120Hz）：布局/专注 111.01 callback/s，CPU11.2%，setup最大9.77ms、最长回调间隔31.68ms、采样峰226.2MiB；仍保持上一轮 realtime pane 架构性能及输入阻挡、焦点精确比例与快速中断测试。真实目录/视图切换 111.71 callback/s，CPU10.7%，最大同步27.30ms（上一轮110.16 / 11.4% / 45.15ms），峰230.9MiB。Idle 119.57 callbacks/s。Workspace专项通过。合计13项专项执行（12个 opt-in + 1个普通 compact projection），全部通过；此前141项普通回归中129通过、12个opt-in按设计跳过。

最终验证：`swift build -c release --jobs 6` 成功（89.92s，未安装）。Debug 129普通用例通过，12 opt-in用例逐一执行通过，另重复执行compact projection通过。现有 `/Applications/Finder X.app` binary mtime仍为12月24日23:51:31，运行PID未被我们关闭或替换。`git diff --check` 无空白错误。仍有原有 SwiftPM app bundle exclude 和部分 native layout fixture constraint recovery 警告，未掩盖；下一轮应定位约束冲突的真实来源并用 Instruments 验证 GPU呈现/WindowServer和长期资源生命周期。代码预览整段渲染、Spotlight大幅跳转、检查器开合、目录重布局仍是下一轮的实测热点。
