# Space 切换系统查询长尾拆解（2026-12-27 19:34–19:40）

## 实际日志证据
本机 Finder X 0.7.0 签名运行版 SHA256 06cc2514d672d35567fe386c9db36d5ddb56b3e7f0e75660fdb51cc852e788dc。真实切换来自用户正常操作，不主动切换桌面或移动应用；采样及 A/B 在独立临时只读进程完成，不改生产代码、不替换运行版。

| 时间 | 确认 | WindowServer 全量 Quartz fetch | 本地字段投影 | membership | render | queue / delivery |
|---|---:|---:|---:|---:|---:|---:|
| 18:03:36 | 581ms | 526ms | 2ms | 18ms | 5ms | 0/0ms |
| 18:13:58 | 613ms | 524ms | 2ms | 38ms | 5ms | 0/0ms |
| 18:28:05 | 584ms | 28ms | 2ms | 524ms | 14ms | 0/0ms |

第三次有同时段主线程 368ms stall。三次均与此前测试/编译争用时段重叠；不能因此认定编译是原因，或认定第三次一定是某个 SkyLight 子 API。实际切换确认计时从系统通知/拓扑触发开始，不是手势到屏幕的总耗时。19:34 后本轮已有 3 次实际切换 99/151/106ms；没有再出现 500ms 长尾。

## 现有调用链和精确阶段
`SpatialDockWindowIndex.transitionSnapshot` -> `SpatialDockSpaceScope.topology` -> `windowMetadata` -> `membership`（包括当前 Space 正向订单、其他 Space 正向订单、alias/全局/无窗口应用反向核验、NSWorkspace/CFPreferences、全屏投影与拓扑重验）。

独立 release 优化编译探针使用实际 Scope.swift 逻辑，在临时副本插入每个子阶段计时；实际本机 1 个屏幕、2 个普通 Space、5 个全屏 Space、约 3,247 Quartz 记录、210 regular PID 对应原始记录、59 标准窗口。100/100 轮有效，P95 为 nearest rank。

| 每轮聚合 | P50 ms | P95 ms | max ms |
|---|---:|---:|---:|
| Quartz 全量 fetch | 18.129 | 19.787 | 22.832 |
| 字段投影 | 0.999 | 1.065 | 1.172 |
| membership | 16.091 | 41.705 | 58.399 |
| 当前普通 Space 正向订单（1 次） | 1.272 | 15.598 | 18.844 |
| 非当前普通 Space 正向（1 次） | 0.052 | 0.089 | 0.371 |
| 全屏 Space 正向（5 次合计） | 0.195 | 0.403 | 0.908 |
| 无窗口/未列出应用反向核验（3 次合计） | 2.257 | 16.024 | 17.429 |
| 全屏 inset 反向 | 0.031 | 0.058 | 15.559 |
| 二次 NSWorkspace.runningApplications + bundle ID | 10.670 | 13.004 | 18.513 |
| CFPreferences 读取 | 0.009 | 0.014 | 0.648 |
| 本地 projection 扣除反向嵌套 | 0.030 | 0.041 | 0.063 |
| 最后拓扑复验 | 0.359 | 0.420 | 20.983 |
| worker total（含初次拓扑） | 41.990 | 69.731 | 83.086 |

第二独立轮次 60/60 有效，在每个调用前后增加 CLOCK_THREAD_CPUTIME_ID。Quartz fetch 墙钟中位数 18.447ms、线程 CPU 2.788ms；当前 Space 最慢调用 2.716ms / CPU 0.080ms，反向最慢 5.498ms / CPU 0.049ms，NSWorkspace 最慢调用 25.466ms / CPU 8.469ms。说明正常情况下原生调用中有明显等待时间，尚无系统端栈证据区分 WindowServer 服务端锁/调度/IPC 等待；500ms 未在本轮复现，不把正常采样中的最大子阶段直接认作历史尖峰根因。

## 可验证的具体优化
1. 本机 app-bindings 数量 0、AllSpaces 绑定数量 0，当前实现仍在 membership 重新遍历 NSWorkspace.runningApplications。没有 AllSpaces 时 boundPIDs 无条件为空，这是不必要的查询；有 AllSpaces 时必须保留映射/身份保护。临时 A/B 59 对有效：原 membership P50/P95 18.091/64.090ms；跳过无关调用 2.300/11.506ms；成对节省中位数 14.324ms。独立相邻读取 58/59 完全相同、1 对不等且另 1 对拓扑失效（采样过程中有真实切换，不将相邻快照差异当成优化语义差异）。对同一组 native 查询返回值重放，本地 projection 重新执行，30/30 membership 完全相同、0 次未回放的系统调用。只跳过空/无 AllSpaces 绑定的逻辑，不删除全局判定。
2. 80 次交替全量 Quartz API 与 CGWindowListCreate + CGWindowListCreateDescriptionFromArray：完整映射 80/80 同值；原 fetch P50/P95 20.186/24.696ms，拆成两次 API 20.857/25.869ms，P95 并无改善，不采用。仅 .optionOnScreenOnly 读取约 0.644ms，遗漏约 54 个标准窗口、201 个 regular raw 记录，不能用于权威归属或窗口缺失判断。
3. 原生正向订单 + 指定窗口 ID metadata 的快速通道：60 次读取当前 Space 的 56 个 ID，正向+描述+投影 P50/P95 0.999/5.289ms；所有已知 Space 的 100 个 ID 同样 1.213/5.853ms，对照全量 fetch+projection 20.245/25.906ms。另 20 次严格字段分层对照：当前和全 Space 的已列标准窗口/visible 投影均 20/20 完全一致；raw owner 每次额外出现 3 条（全量查询的排除规则不同），且全 Space union 仍漏约 171 regular raw 记录 / 28 个标准记录（包括未列出/反向证据候选）。因此仅有正向证据的快速通道有价值，但不能作为完整真实 app 清单或窗口缺失证明。

## 下一步建议
- 首先接入真实 app 的 membership 子阶段诊断（正向、其他 Space、alias/global/unlisted 反向、runningApps/prefs、末次 topology、最大调用和线程 CPU）。只记录数量、耗时及 epoch，不记窗口名或标识。生产中仅在诊断打开且相关切换时记录，避免常驻开销；保持 stale generation 拒绝与急速 A→B→C。
- 移除当前明确冗余的 NSWorkspace 枚举（无 AllSpaces 绑定时跳过；有绑定可评估复用 main refresh 已采集的 bundle IDs，注意 launch identity 和生命周期）。添加无绑定/全部非 AllSpaces/存在 AllSpaces/缺失或变化数据的回归。
- 第二阶段原型：快速更新已有正向证据的当前 Space 窗口，并在后台补齐全量 Quartz、未列出应用、全局和全屏 alias 等；必须区分当前窗口已证实与 app 库存完整，未完成不作缺席结论或授权模糊迁移动作，保持回退、取消、快速连续切换、全局和全屏统一展示、最小化窗口，以及避免两段闪烁。不要并发无上限重发阻塞 IPC。只有完整对照和真实签名 App 入口验收通过才部署。
- 本次是根因拆解，不据此宣称长尾已修复。没有变更已安装 App、原生 Dock 设置、用户窗口或待安装清理/重复文件代码。

## 19:41 起落地（用户批准）

- 完整 membership 现在先判断是否存在真正的 AllSpaces 绑定，再按需枚举 NSWorkspace；无绑定及只有普通桌面绑定均不调用运行应用读取。运行时全局窗口的正向交集 + 逐个反向验证独立保留。每个系统查询记录 count/wall/CPU/max wall/CPU at max wall，字段形式为 `member_<stage>=count/wallMs/cpuMs/maxWallMs/cpuAtMaxMs`；projection 包括 inset reverse 嵌套时间（独占计算须扣除它），Quartz fetch 另有 `metadataFetchCPUMs`。仅 DebugLog 打开且切换/兼容回退时采集，无常驻轮询增加。
- 新的只读快照由 fresh managed topology + 每个已知 Space 的正向订单 + 按窗口 ID 的 Quartz metadata 组成。只在正常普通桌面切换、物理屏幕/桌面顺序匹配、上一轮完整证明不超过 3 秒、应用进程身份未变化、原有普通面板可见、已知 Space ≤16/窗口 ID ≤512 时启用；已知 ID 无法全部描述、拓扑变化、已有全局或全屏应用入口可能消失、未完成的即时查询等均回到原全量路径。native 同步调用不可中断，50ms 为 soft budget 而非硬超时；每个 epoch 最多一次，慢调用触发 30 秒冷却；全量路径与预览串行而非无上限并发，如主队列未及时处理预览且完整结果已完成则直接合并，避免额外刷新。
- 正向的窗口与全局证据使用新鲜系统标识。同一普通空间的唯一窗口归属按原算法计算；完整清单上一轮确认的脱离 Space/无窗口、唯一 ordinary reverse 归属以 scope-specific **视觉 hint** 保留（新鲜任何 Space 的正向记录优先），不是新的 absence 证明。全屏 alias 等完整验证仍由全量路径完成。Preview 必须标为非 authoritative、unlisted action map 为空，controller 保留原 accepted snapshot、owner、工作区/原生 Dock 租约，面板全程禁用点击、菜单及其它交互直至完整确认。二次提交使用此前呈现 identity，完全相同内容不重复 morph；内容不同只作局部对账。A→B→C 由 generation 与 observed destination 双重拒绝，旧于新 destination 的已发出身份查询不得误当成返回手势；超过 1.2 秒沿用已有安全隐藏及原生 Dock 恢复路径。真实 Workspace identity 不主动切换。
- 未新增用户开关、未降低完整扫描的精度。首轮 release 优化编译的生产 Scope 只读对照 30/30：targeted 获取有效，完整/快速 app 集合、全屏 PID 集合、窗口归属和顺序一致，快速 P50 1.71ms/P95 5.30ms；严格 native XCTest 使用前后完整相同证据验证，另有真实 WindowIndex 回调与 generation cancellation、隔离原生 controller 的输入锁定/共用 tile 实例/交错返回/超时恢复。不能将 5ms 查询当手势完整耗时，也不能声称在所有窗口变化情形不发生第二阶段局部调整。
- 已复核 v0.7.0 基线注册表此前针对用户明确移除 More 按钮、改为自动边缘滚动和独立资源环配色而替换的三组测试引用。增加具体语义变更及替代覆盖的 regression_reason，而不是删除遗留证据或降低注册表校验。

### 最终同一源码验收（19:57）

- 默认 Swift suite 640 项（541 通过、99 条件跳过、0 失败），24.71s；新增 Preview 专项 11 项全部通过，含实际 WindowServer 30/30 稳定同值对照：P95 5.88ms、真实 transition worker 8/8 生成并送达可取消预览、立即 epoch invalidation 无旧回调、非激活真实 controller panel 正常/异常/取消/恢复及共用 tile 对象复用。清理/重复文件/CLI 安全专项同版复跑 33/33，通过，576 文件读量 12,585,888 B，用时 182ms；仅合成文件与只读真实库存，无用户清理。
- 额外 native cross 6 项，4 通过、2 条件跳过（原先报告的应用未全部运行、WeTERM 当前非历史顶部保留区状态），无失败。14 次非激活 panel 动画切换基准 120Hz 目标、119.83 callbacks/s、P95 间隔 8.50ms、最长 23.50ms、render P95 13.10ms、CPU 6.34%；不是 GPU 出帧证明。20 次只读 full membership P50/P95 1.08/4.09ms，完整 worker P50/P95 32.14/34.26ms；实机 stage 已输出所有细分诊断，无 AllSpaces 时没有 member_runningApps。已占用 AX queue 回归：identity 0.6ms / fast 22.6ms / serial 372.2ms，验证未被 AX 阻塞。
- 15 项 Python 零失败，注册表对 v0.7.0 的基线校验通过：30 工作流、190 场景、127 partial、63 missing、0 mapped；不冒充完整签名 App 验收。当前安装版 SHA256 06cc2514d672d35567fe386c9db36d5ddb56b3e7f0e75660fdb51cc852e788dc、PID 35850 仍正常，Dock 接管租约和 autohide 保持。500ms 长尾在新安装版仍待真实桌面手势、分阶段日志确认。

### 20:12 输入边界补充验收（替换前）

扩展隔离 controller 的 B→C→A 原生 panel：共用图标在 A 尚为 provisional、窗口原生输入政策锁定时，经真实 responder 方法注入排队的 mouseDown；完整 A 提交、输入解锁后才 mouseUp。修正前 spy 记录了两次 A dispatch（旧 press + 新 press），说明单靠 NSPanel.ignoresMouseEvents/控制器的提交时锁不能防御排队事件进入 responder 再在解锁后释放。这是直接事件注入的安全边界复现，不声称已在用户真实桌面操作中发生。修正后在 mouseDown/drag/up/rightMouseDown 入口主动检查原生输入政策，锁定期间丢弃 press/音乐交互，invoke 同样检查输入；旧 release 0 次、新 press 正好 1 次，且只针对已确认 A。无真实应用激活或移动。11 项专项重新通过，30/30 稳定实机快速查询 parity，P95 4.69ms。

完整提交不等于 input-ready：增加仅 DebugLog 开启时的单次 `spaceClickReady readyMs=... display=... gen=...`，从同一代 Space 通知起点记到可见普通 Dock 原生输入锁实际打开（含必要 membership/native frame 动画），新一代切屏取消旧计时，隐藏/全屏不伪造可点击指标。它与 `spacePreview` 首次呈现、`spaceCommit` 完整确认分开记录，无新 timer、无额外系统查询。部署后按 generation 匹配并分别统计，不能将查询用时当作可点击时间。

- 20:12 最终完整回归：640 项（541 通过、99 条件跳过、0 失败），专项 11/11、Python 15/15，注册表与 git diff 空白检查通过。
