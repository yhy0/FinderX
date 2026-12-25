# macOS 开发环境压力：Spotlight 之外的系统机制与 Finder X 机会

2026-12-25，针对多个 AI coding Agent、Git worktree、并行编译/测试的使用方式。此报告为只读调研与功能设计，不是系统调优结果；未改变系统服务、配置、备份、同步、进程或真实项目，未主动制造 CPU / 内存 / I/O 压力。Spotlight 的合成实验单独见 [SPOTLIGHT_INDEX_LAB.md](SPOTLIGHT_INDEX_LAB.md)。

## 1. 本机观察：不要把常驻进程当成瓶颈

02:35 +08:00，Mac 为 14 核、48 GiB 内存；`vm.swapusage` 为零，内存压力当前为正常（`kern.memorystatus_vm_pressure_level=1`，仅为本机佐证，产品优先使用正式通知 API）。此时压缩器实际占用约 7.45 GiB，不意味着需要强制释放内存。三个间隔约 2 秒的 `ps` 样本（按可识别的进程可执行名聚合）：

| 类别 | CPU，单核=100% | RSS 合计（不等同独占内存） |
|---|---:|---:|
| WindowServer | 41.5–43.3% | 约 323 MiB |
| Spotlight | 0–0.5% | 约 972 MiB |
| 文件系统事件服务 | 0–0.1% | 约 14 MiB |
| Time Machine 相关 | 0% | 约 12 MiB |
| 同步相关 | 0% | 约 88 MiB |
| Quick Look 相关 | 0% | 约 62 MiB |
| 安全相关 | 0–3.1% | 约 124 MiB |
| `logd` | 0.4–1.3% | 约 83 MiB |

未主动运行构建；此短样本未匹配到指定的 compiler / language-server / Docker 进程。`iostat` 两个区间中，disk0 约 25/216 transfers/s、0.27/1.64 MB/s；首行自开机累计均值未纳入。观察仅代表当前时刻，不能证明高峰期间上述服务都无压力，也不能把 WindowServer 的 CPU 归因给 Finder X（显示、其他 App、工具界面都会参与合成）。RSS 加总包含共享页。Apple 对内存压力的定义包含 swap rate、wired/cache 等，并非“空闲内存越大越好”：见 [Activity Monitor 内存](https://support.apple.com/en-ie/guide/activity-monitor/actmntr1004/10.14/mac/27)、[内存是否足够](https://support.apple.com/en-md/guide/activity-monitor/actmntr34865/10.14/mac/15.0)。

**判断：** 开发高峰最值得先量化的是“同时在运行什么”和“这些工作是否可延后/合并”，而不是列一堆可能消耗资源的系统进程然后默认停掉。

## 2. 机制、证据与可控边界

| 机制 | 何时有实质影响 / 观测 | Finder X 能合理提供什么 |
|---|---|---|
| 并行编译、测试、语言服务器和索引 | 多 Agent 各自开满编译 worker，Xcode / SourceKit-LSP 还可能准备依赖、生成模块和符号索引，造成 CPU、内存、I/O 叠加。看实际 build tree、队列等待、峰值 footprint、磁盘读写、build wall time；不能仅凭 `swift-frontend` 计数判定浪费。 | **P0**：开发任务视图、共享软预算；仅对经 Finder X/主动集成启动的任务分配并行度。持续编辑的符号索引与系统 Spotlight 完全不同，不应用 Spotlight 排除/关闭策略。 |
| 文件事件放大与 IDE / Agent watchers | 大量 checkout、生成产物、日志写入，会向文件观察者传递变化，观察者可能反复枚举/刷新。FSEvents 是事件通知流而非逐文件精确审计；多个变化可能合并或丢弃。看 Finder X 自己收到的事件率、处理延迟、枚举/缩略图次数。 | **P1**：按工作区增量合并刷新、后台任务预算；保留现有共享目录 watcher。持续滚动/文件操作响应优先，后台视图合批、过期取消；`MustScanSubDirs`/overflow 做一次有界 resync，绝不悄悄漏更新。不可控制别的编辑器或 Agent 的 watcher。 |
| iCloud Drive / File Provider 同步 | 源码、依赖、构建缓存若处于同步根，写入可能触发同步、下载、重新协调；活跃 task 时看本机同步进程及网络/I/O，并标注实际已证实的路径归属。 | **P1**：对用户授权的选定 workspace 做路径风险提示。以 `URLResourceValues.isUbiquitousItem` 等判断可证实的 iCloud 项；其它 provider root 只作为提示，不能假设所有文件同步/下载状态。没有统一公开 API 可以替所有第三方 provider 暂停或设置排除。无需内容读取就能显示 metadata 时，不触发下载。建议新 worktree/可再生 scratch 输出放普通本地目录，经用户明确选择；不自动移动已有目录、关闭 Desktop/Documents 同步或删除云端文件。 |
| Time Machine 与 APFS snapshots/clones | 高 churn 目录可增加备份工作；本地快照保留旧数据块，删除逻辑文件并不等于立刻释放块；多个工作区的克隆/压缩文件还可能共享区块。看实际 backup 活动、可用空间变化；文件分配量不等同独占物理块。 | **P1**：沿用只读快照/容量功能，按选定目录提供备份策略检查。仅建议经确认排除可重建 scratch/cache，不排整个工作区、未提交更改、Agent 恢复历史或 `.git`。保留备份计划和恢复点。Time Machine exclusion 仍可能被本地快照涵盖，不能承诺清理或加速。|
| Git maintenance、依赖安装与重复缓存 | `git gc` / repack / maintenance 及并发 Fetch、多个 worktree 分别安装依赖/编译可造成额外工作。看真实 git 任务、对象大小、lock 等等待和每工作区构建耗时，不凭文件存在推断冲突。 | **P1**：用 Git 原生命令只读列出选中仓库的 worktrees；为每个活跃任务保持独立可重用 scratch 路径，支持工具官方 dependency cache。过期 worktree 先预览、确认无活跃任务/脏树及未跟踪文件，再由用户批准删除。禁止自动 `gc --prune=now`、强行删 `.git/worktrees`、按时间一刀切；不强行共用不同路径的可写 `.build`。 |
| 虚拟机 / 容器及 host⇄guest 文件共享 | 并发 Agent 启动服务、测试容器或 Docker VM 后，VM CPU、内存、虚拟盘及 bind mount 传输可长期占资源；macOS 进程未必能分解 guest 内具体容器用量。 | **P2**：识别 Docker Desktop/其他 VM 并显示宿主聚合资源、已确认的工具状态；若用户主动使用容器，在供应商 UI 中提醒可配置 CPU/内存、idle Resource Saver、把依赖缓存和数据库写入 named volume 而不是 host 文件夹（需工具/工作流支持）。绝不自动停止容器/VM，避免打断 Agent 服务、状态与测试。 |
| Quick Look、Finder 缩略图与 GUI 合成 | 生成大量图像/文档预览可能启动缩略图任务；多个高刷新或透明窗口使渲染/WindowServer 负担上升。当前 WindowServer 约 42%单核只能作为采样线索。 | **P1**：只控制 Finder X 请求：缩略图优先可见项、合并重复请求、取消滚出视口旧请求；压力期间减小预读与缓存，保持用户显式 Quick Look 可用。同屏同分辨率比较静止/操作、宠物与组件、玻璃效果，测 App+WindowServer+实际 presented frame。不能按系统进程名终止 WindowServer 或 Quick Look、强制 60Hz。 |
| 热控制 / 电源模式 / 睡眠断言 | 长编译、渲染与后台服务使热压力增大，系统会调度及控制性能；长任务也可能用 `caffeinate` 或 IOPM assertion 防睡眠。 | **P0/P1**：把 thermal state、低电量模式、内存压力作为软预算信号；只读列出活动 assertion 的拥有者/类型/持续时间，解释为何睡不着。沿用 BatteryGuard；如果由 Finder X 创建 assertion，限定任务生命周期并主动释放，不撤销外部 Agent/用户的防睡眠请求。 |
| Gatekeeper、XProtect、`trustd`、`kernel_task`、`fseventsd`、`logd`、swap / pager | 可能因新构建产物、下载、代码签名、活动和资源压力出现阶段负载；目前没有这些类别造成开发高峰的 A/B 证据。 | 只读可见、持续高负荷时建议安全诊断。不要屏蔽安全校验、清系统日志、kill daemon、改 SIP/安全策略、反复 purge page cache 或关闭 swap/压缩，不能把正常内存/热管理当成垃圾。Apple 解释 `kernel_task` 高 CPU 可能是热保护反应，而非根因。 |

## 3. 产品建议：一个统一的「开发资源压力」入口，而不是新增八个工具页

从现有状态面板增加 Developer Load 视图/展开卡片；Agent Hub 只提供 Agent / workspace 联系入口，不另外做常驻采样器。

### P0：开发任务归因与负载预算

1. 复用现有 `SystemMonitorService` 原生 `proc_listpids`/`proc_pidinfo` CPU 采样，增加进程父子和**出生时间**（现有 `ProcessStartIdentity`），以实际 PID+身份识别构建树，而不是单纯名称匹配。对用户选定 workspace/入口/同 UID 的进程做有限归因；重新父子挂接的编译服务、XPC helper、短命 worker 或权限受限项标为未归因/不可用，不能强塞给某 Agent。不要读取或持久化整条 argv（可能携带凭据）、终端历史或源文件内容。对系统类别只展示汇总。
2. `proc_pid_rusage(pid, RUSAGE_INFO_V2/更新版本, …)` 提供可用进程 CPU 累计量、`ri_phys_footprint`、`ri_diskio_bytesread/written` 等累计数据；依据同 PID 出生身份、单调计时、增量计算，不把 RSS 加总冒充独占内存，也不把进程归账 I/O 加总冒充物理盘写入。访问失败/计数回退/退出，不填 0，不补造数据。用已有 IOKit/主机统计展示独立系统总读写、压力；真实能耗或呈现帧率用 Instruments 专项追踪。已在本地 SDK `sys/resource.h` / `libproc.h` 确认字段与函数。
3. 使用共享的有限采样窗口（建议面板打开 2–5s，关闭停止详细采样），系统压力事件触发短窗口采集，而不是持续轮询全量所有进程。保留匿名化最近两分钟环形缓冲、峰值/持续时间/置信度；无需访问文件系统全盘或启动高权限工具。
4. **合作式预算**，默认关闭以免改变用户现有 Agent：仅控制用户明确提交给 Finder X 的构建任务或主动集成的 wrapper。标准 SwiftPM 支持 `--jobs`、`--scratch-path`、`--cache-path` 和 index-store 选项。本机 14 核，如用户希望交互优先，可以从全体新启动的编译任务合计软预算 8–10 jobs 起作 A/B；这不是机器总线程/CPU 硬上限。优先独立工作区、公平排队、同 workspace+sandbox/toolchain/build config 组合的 scratch 重用，不共享可写的任意构建数据库。只有无需 IDE 符号索引的独立 headless 测试/构建可以明确选择 `--disable-index-store`，并提示索引能力影响。Xcode 使用官方 build timing summary 分析重复工作，而非盲目删 DerivedData。SourceKit-LSP 提供版本相关 workspace 配置（包括 background indexing），只展示/引导用户调整，不全局关闭。
5. 若 `.warning` 内存压力/`.serious` thermal 等信号持续，减小**新任务**预算并给原因；恢复有迟滞，避免频繁震荡；不暂停、kill、修改已运行外部 Agent。可选「背景友好」仅对自己启动的非紧急子进程使用 macOS `taskpolicy` 的 `utility` clamp / background 调度政策（本机手册说明子进程继承，可能拉长 build 时间）；不能把它理解为可任意限制所有第三方进程的资源配额，不使用 kill/suspend/memory hard-limit 政策。默认仍不调优用户系统级调度。

### P1：让 Finder X 给开发负载让路

- 已有 `AppDelegate.memoryPressureSource`、`HeavyScanCoordinator`、共享 `DirectoryContents` watcher、`QLThumbnailGenerator.cancel`、桌宠自适应帧率以及隐藏视图停订阅，直接复用。新建一个轻量 `PressureBudget`，订阅 `DispatchSourceMemoryPressure`、`ProcessInfo.thermalStateDidChangeNotification`、power state，而不是在每条业务线建轮询器。
- 压力升高时，只延后无需当前用户等待的文件预读、目录体积、后台扫描、缩略图等；保留正在执行的文件转移与显式搜索/预览，必要时分批处理而非取消用户工作。缩略图按实际解码字节预算缩减；中断后按真实当前状态恢复，不能突发补发所有待处理任务。持续低压力时回到正常质量，并保留现有玻璃、流光和动画语义。
- 已有 Time Machine/APFS 只读审计、开发缓存清理、组件能耗治理；不是新造一套「清理/杀后台」产品。有证据时给风险提示：具体路径、是否再生、索引/备份/同步状态、预计影响、恢复方式；任何 exclusion、移动文件、备份配置改变或进程终止都不是默认动作。

### P2：工作区入口检查与任务结束后回收

用户选定 repo，只读检测 `git worktree list --porcelain -z`、已有 build/cache 目录、同步位置、活跃任务/最近使用证据；缺失数据标未知而不是把目录判成垃圾。以官方 API 区分 logical bytes、allocation bytes、`mayShareFileContent`提示与删前/删后实际可用容量，不承诺克隆/快照场景空间线性释放。任何路径建议都可解释、可撤销，工作区和备份本身永不批量排除。

## 4. 验证方式与不应承诺的指标

后续需经授权在**临时合成 fixture**（非本机真实工作区）进行同机器 A/B：保持工具链、项目样本、缓存温/冷态、任务结果一致，分别测并行无限制、联合软预算、headless 不写 index-store（如适用）且保持协同索引的对照。记录完成全部任务的总完成时间、单任务 P95、峰值和稳态 memory pressure/physical footprint/swap delta、进程/物理盘 I/O bytes、CPU 总核秒、thermal warnings、Finder X UI hitch 间隔、WindowServer 与 energy/wakeups。在系统服务存在自然活动的运行中，只做时间相关记录；额外因果实验需要用户审批对应作用域。预算不能以牺牲整体完成时间大幅增加来换取 CPU% 降低。目标应是交互尾延迟下降、后台重复工作减少、峰值压力改善，同时吞吐近似或更好；不先写固定提升百分比。

## 5. 一手资料（机制与接口依据）

- [Apple：Xcode 增量编译优化](https://developer.apple.com/documentation/Xcode/improving-the-speed-of-incremental-builds)、[显式模块依赖与模块 variant](https://developer.apple.com/documentation/xcode/building-your-project-with-explicit-module-dependencies)、[WWDC 编译并行](https://developer.apple.com/videos/play/wwdc2022/110364/)
- [SwiftPM：swift build 官方选项](https://github.com/swiftlang/swift-package-manager/blob/main/Sources/PackageManagerDocs/Documentation.docc/SwiftBuild.md)、[SourceKit-LSP：背景索引](https://github.com/swiftlang/sourcekit-lsp/blob/main/Contributor%20Documentation/Background%20Indexing.md)、[SourceKit-LSP 配置](https://github.com/swiftlang/sourcekit-lsp/blob/main/Documentation/Configuration%20File.md)。本机 `swift build --help` 已确认 jobs/index-store/scratch/cache flags 存在。
- [Apple 开源 libproc resource usage](https://github.com/apple-oss-distributions/xnu/blob/main/libsyscall/wrappers/libproc/libproc.h)、[Apple：内存压力通知](https://developer.apple.com/documentation/dispatch/dispatchsourcememorypressure)、[thermal state](https://developer.apple.com/documentation/foundation/processinfo/thermalstatedidchangenotification)、[低功耗电源状态](https://developer.apple.com/documentation/foundation/nsnotification/name-swift.struct/nsprocessinfopowerstatedidchange)、[后台活动安排](https://developer.apple.com/documentation/foundation/nsbackgroundactivityscheduler)、[QoS](https://developer.apple.com/library/archive/documentation/Performance/Conceptual/power_efficiency_guidelines_osx/PrioritizeWorkAtTheTaskLevel.html)。本机 `taskpolicy(8)` 手册（Darwin 2025-12-04）验证 QoS/I/O 调度与后代继承，未实际调用修改进程。
- [FSEvents 指南](https://developer.apple.com/library/archive/documentation/Darwin/Conceptual/FSEvents_ProgGuide/UsingtheFSEventsFramework/UsingtheFSEventsFramework.html)、[`MustScanSubDirs`](https://developer.apple.com/documentation/coreservices/kfseventstreameventflagmustscansubdirs)、[Quick Look thumbnail generator/cancel](https://developer.apple.com/documentation/quicklookthumbnailing/qlthumbnailgenerator)、[Apple：Core Animation 性能](https://developer.apple.com/library/archive/documentation/Cocoa/Conceptual/CoreAnimation_guide/ImprovingAnimationPerformance/ImprovingAnimationPerformance.html)、[Apple：物理磁盘 I/O 与逻辑文件活动 Instruments 测量](https://developer.apple.com/documentation/xcode/reducing-disk-writes)
- [Apple：iCloud Desktop 和 Documents](https://support.apple.com/en-sg/109344)、[Foundation ubiquitous metadata](https://developer.apple.com/documentation/foundation/urlresourcekey/isubiquitousitemkey)、[APFS clone/sparse](https://developer.apple.com/documentation/foundation/about-apple-file-system)、[`mayShareFileContentKey`](https://developer.apple.com/documentation/foundation/urlresourcekey/maysharefilecontentkey)、[Time Machine 排除与本地快照](https://support.apple.com/en-bh/guide/mac-help/mh15622/mac)、[快照保留策略](https://support.apple.com/en-gb/102154)
- [Git Worktree](https://git-scm.com/docs/git-worktree)、[Git maintenance](https://git-scm.com/docs/git-maintenance)、[Git GC](https://git-scm.com/docs/git-gc)、[Docker 官方资源设置与共享文件性能](https://docs.docker.com/desktop/settings-and-maintenance/settings/)、[Docker Resource Saver](https://docs.docker.com/desktop/use-desktop/resource-saver)
- [Apple：App Nap](https://developer.apple.com/library/archive/documentation/Performance/Conceptual/power_efficiency_guidelines_osx/AppNap.html)、[Activity Monitor 能耗/防睡眠](https://support.apple.com/en-hk/guide/activity-monitor/actmntr43697/mac)、[IOKit power assertions](https://developer.apple.com/documentation/iokit/iopmlib_h/iopmassertiontypes)、[kernel_task 温控](https://support.apple.com/en-sg/102172)、[macOS 恶意软件保护](https://support.apple.com/en-lamr/guide/security/-sec469d47bd8/web)。
