# Finder X 全产品性能与交互审计（2026-12-25）

## 总体判断

Finder X 的质量目标不是“每个功能都跑 120Hz”，而是**有交互才动、动时跟手、闲时安静、隐藏后释放、真实业务状态与动画一致**。滚动、分屏、文件拖拽、搜索输入等高频场景需要低输入延迟与帧间稳定性；系统状态的采样仍保持低频，图表只对视觉变化插值；清理扫描和 diff 关注可取消、首结果和进度；宠物应该保持其有意的像素动画节奏。保留流光、原生玻璃、磁吸暂存架、各产品特色。

### 测量边界

- 在同一台 120Hz Retina Mac，使用真实 AppKit view 或生产渲染组件和临时合成数据。可见 fixture 非激活窗口，避免接触真实剪贴板数据库、搜索索引、用户清理文件和设备设置。
- FPS 为主线程实际 display-link callback/s，不是 GPU 实际呈现帧数；低频内容刷新率另列。CPU 100% = 一个 CPU 核心，内存采用 physical footprint，同时记录 RSS、起点/采样峰值/终点。
- XCTest 进程包含 fixture、缓存、测试框架；各场景应观察相对增量、回收和同场景 A/B，不将绝对内存说成真实安装版独占，也不把 0.5s 采样峰当瞬时峰。完整控制器无法安全隔离时，标为子组件或代码审计，不伪造数据。
- 旧安装版（23:51 编译，尚未使用实时窗格）背景观察，CPU 常见 9–14%，00:37–00:42 六个分钟均值 13.15%，后四分钟 footprint 163.7–166.8MiB；短时 ~324MiB 回落。活跃栈主要 PetCanvasRender、其次 sysmon.sample；不可控制用户操作，不能称为纯 idle 或把栈数量换算 CPU%。完整详见 `PERFORMANCE_AUDIT.md`。

## 已执行的原生场景基准（120Hz 请求）

同机串行执行。表内 footprint 为该独立测试进程在阶段的起点→终点／采样峰值，不能相加作为全 App 内存；CPU为全测试进程单核口径。此轮系统空闲回调 P95 也常在约 16ms，因此不可将 ~119 callback/s 等价为稳定 120 帧。场景工作量不同，不宜用 CPU 数字做跨模块绝对排名。

| 场景/范围 | 回调 FPS | P95 / 最长间隔 ms | CPU % | footprint 起→终 / 峰值 MiB | 最大同步操作 ms |
|---|---:|---:|---:|---:|---:|
| 分屏布局/专注（上一轮 A/B live） | 110.99 | 19.27 / 46.07 | 9.9 | 166.9→285.1 / 285.1 | 8.72 |
| 文件浏览空闲（250文件+10目录/侧） | 117.73 | 16.43 / 27.07 | 1.9 | 227.6→96.6 / 227.6 | 0 |
| 目录导航+列表/缩略图切换 | 107.02 | 18.48 / 73.49 | 13.7 | 96.6→226.2 / 228.9 | **50.30** |
| 原生目录树展开/收起 | 107.83 | 18.55 / 61.13 | 14.1 | 239.6→258.3 / 258.9 | 28.21 |
| 检查器开关 dock | 113.12 | 16.44 / 92.95 | 7.9 | 258.3→290.4 / 290.4 | **70.31** |
| 检查器选择切换 | 113.71 | 18.17 / 39.12 | 7.8 | 290.7→157.3 / 290.7 | 25.69 |
| 检查器关闭后闲置 | 119.43 | 16.98 / 28.10 | 2.1 | 157.2→153.1 / 157.2 | 0 |
| 状态仪表盘空闲 | 118.81 | 16.12 / 26.61 | 2.0 | 91.5→91.5 / 91.5 | 0 |
| 状态仪表盘2秒更新（合成 telemetry） | 118.45 | 15.01 / 27.35 | 4.1 | 91.5→94.1 / 94.1 | 5.48 |
| 状态仪表盘筛选压力 | 114.11 | 16.13 / 34.41 | 14.0 | 94.1→94.5 / 94.5 | 8.66 |
| compact 系统 widget2秒更新 | 117.54 | 16.70 / 26.15 | 4.2 | 63.5→66.0 / 66.0 | 11.73 |
| 宠物 canvas 8Hz（真实栅格交换31/4s） | 118.75 | 16.36 / 20.90 | 6.1 | 92.5→92.5 / 92.6 | 0.07（提交绘制） |
| 宠物 canvas 1.67Hz（交换6/4s） | 118.74 | 16.55 / 20.83 | 2.7 | 92.5→92.5 / 92.5 | 0.06（提交绘制） |
| Treemap 10Hz选区 | 116.84 | 16.76 / 49.83 | 11.2 | 31.1→170.9 / 170.9 | 0.16 |
| Treemap 正常下钻 | 111.38 | 17.89 / 38.11 | 8.6 | 170.9→177.8 / 177.8 | 32.46 |
| **Treemap快速逆转** | **78.04** | **59.06 / 71.96** | **37.7** | 177.7→255.2 / 255.2 | **66.46** |
| 扫描反馈（原生组件） | 119.28 | 15.84 / 20.49 | 7.6 | 244.8→118.0 / 246.5 | 0.29 |
| 扫描反馈取消后 | 118.33 | 15.78 / 26.58 | 2.2 | 116.8→116.4 / 116.8 | 0 |
| 剪贴板缩略图组件（80条合成图） | 118.38 | 14.51 / 27.67 | **31.5** | 136.2→127.3 / 136.5 | 0.18（提交解码） |
| 水滴 contour@60Hz+实际落位动画组件 | 119.71 | 13.46 / 17.04 | 3.6 | 103.9→103.7 / 103.9 | 6.23 |
| Directory Diff 扫描（1200文件/侧） | 118.25 | 16.64 / 26.25 | 5.2 | 169.6→173.2 / 173.3 | 4.38 |
| Directory Diff 筛选滚动（800差异） | 117.83 | 16.21 / 20.95 | 9.2 | 173.2→173.3 / 175.3 | 7.59 |
| FileDiffEngine（2200行文本） | 119.39 | 15.44 / 21.91 | 3.3 | 177.6→56.6 / 177.6 | 0.03（提交） |
| 代码预览2200行整段切换 | 105.96 | 17.44 / 79.11 | 13.5 | 42.8→44.9 / 50.3 | **60.24** |
| 代码预览2200行滚动 | 115.87 | 15.68 / 29.57 | 11.0 | 50.0→181.3 / 181.3 | 4.40 |
| Spotlight 收起空闲 | 119.00 | 16.88 / 27.21 | 2.5 | 74.9→74.8 / 74.9 | 0 |
| **Spotlight 胶囊/静态窗口动作开合** | **93.22** | **25.82 / 65.79** | **20.1** | 74.8→80.5 / 81.5 | **30.73** |
| Spotlight 静态窗口键盘选择 | 119.10 | 17.26 / 23.68 | 5.7 | 82.7→82.8 / 83.1 | 1.65 |

Directory Diff 在3s固定采样窗内已观察到800差异结果（不能把3s视为完成耗时）；文本 Diff 引擎实际12.58ms，2201对齐行、220差异；递归名称服务 2400个合成文件、首200匹配2.20ms（仍有更多）并验证取消。不含全盘 Spotlight 或真实搜索结果；Spotlight只测实际胶囊窗口和静态命令键盘选择，未输入真实查询、未执行任何命令。胶囊开合比键盘选择明显慢，避免以整体平均隐藏这一问题。

真实临时目录扫描：3584 个1KB文件，0.074s，累计 CPU 0.101s（平均136.8% = 多核合计），两个进度事件；fixture footprint 121.8→250.0MiB（含此前场景的运行时缓存）。这不是整盘/真实 junk 扫描，不能外推速度。Treemap快速逆转明确是下一个类似分屏的架构收益点；状态 UI正常低频更新并不差，筛选压力值得改善。宠物活动 vs 睡眠差约3.4个百分点的测试进程 CPU，不能当成完整应用开关差值。缩略图组件本身流畅但后台解码有成本；抽屉真实 SQLite 查询和 Shelf 全屏窗口尚未纳入该组件实测。

可运行入口：

```sh
FINDERX_MOTION_BENCHMARK=1 swift test --filter 'CleanupMotionBenchmarkTests|ClipboardMotionBenchmarkTests|StatusMotionBenchmarkTests|DiffSearchMotionBenchmarkTests'
FINDERX_PRODUCT_BENCHMARK=1 swift test --filter WorkspaceInteractionBenchmarkTests
```

状态/widget/pet只注入合成渲染数据（DEBUG fixture），不启动硬件采样、端口扫描、真实输入/音频监听。浏览器/检查器是实际 native controller；清理测 treemap、scan feedback 与临时树 scanner，不初始化会访问真实清理历史/已安装程序的全 Tools 页面；clipboard/shelf 为生产解码和动画组件，非完整 singleton 窗口。第一组6项、Diff/Search组4项可见/服务 fixture tests 全部通过；现有约束恢复警告出现在 Workspace/DirectoryDiff/Spotlight fixture，应单独追踪，并非证明高帧率。

## 按模块诊断和建议

### 1. 工作区、目录树、标签页、检查器、窗口与玻璃

- 分屏已完成 persistent live-pane 架构：实际 NSSplitView 几何与实时窗格分离，原生裁剪、无需完整截图。120Hz 对照 88.17→110.99 回调/s、CPU 38.5→9.9%、同步 setup 131.53→8.72ms；仍非稳定 120Hz。见 `MOTION_LAB.md`。
- **P1 高频导航** `PaneFluidMotion.capture` / `FilePaneViewController.loadDirectory,setBrowsingMode` 仍同步截取可见内容。列表和缩略图本来就存在独立的 view：可用 live clip/opacity 与按 URL 匹配已有 icon cache，避免截图裁图。目录前后退不要为追求双页幻灯强行保留两套大目录数据；将 breadcrumb 方向、目标内容短 slide/reveal、实际 loading/错误状态结合，目录读好才展示，不演假成功。
- **P1 大目录/树** `FilePaneViewController.applyFilterAndSort` 在主线程排序/创建节点、整表 reload、遍历展开节点；`outlineView(_:numberOfChildrenOfItem:)` 同步读子目录和排序（远程磁盘尤甚）。异步并可取消的子目录快照、正式 loading row；稳定 URL/ID 差量更新与选区/滚动锚，后台排序。`updateStatusBar` 每次选择刷新调用磁盘可用空间；按 volume 缓存、异步刷新，而非选择频率查询。
- **P1 检查器** `WorkspaceInspector` 已原生分隔动画且快速逆转保护；但 `InspectorContentView.rebuild` 每次选择/metadata 变动移除整个 stack 后创建约束；固定字段、缩略图和局部文本更新，合并重复 selection 通知。已有 cancellation token 可保留。选区数量大时路径/聚合处理应不堵输入。
- **P1 标签页/生命周期** `WorkspaceTabHostViewController.attachTabViewIfNeeded` 持有曾打开的视图树；`updateTabPresentation` 明确暂停文件/空间页但 `.diff` 不暂停，隐藏仍可能执行。新增热/冷 tab 生命周期，保存路径、选择、滚动、扫描语义，有限热视图 LRU；不要简单销毁带进行中操作的 tab。`persistSession` 在目录/选区/布局回调同步映射整个会话，多事件合并提交，关闭时 flush。`MainWindowController` 只在 close 停后台任务，最小化/遮挡需独立 UI 活跃状态。Tab pill 指示器保留原生 glass；内容仅普通短淡入，可改进快速连续切换时的 presentation continuity；alpha 0 时点击目标不应失配。
- **P1 侧边栏** `SidebarViewController.reloadLocations` 主线程同步读取 favorites、cloud provider、挂载卷及容量 metadata，整表 reload；慢网络盘可能阻塞。后台快照 + generation + stable IDs，原生分组/拖拽/磁吸不变。低频卷容量单独刷新。
- **P1 菜单输入** `GlassMorphMenu.show/dismiss` 使用 layer transform 变形 + row stagger，模型 hit-test 仍为最终位置；先验证快速点击/键盘/反转能否命中意图，复用 presentation/model shield 或 presentation hit map，避免出现隐形可点区域。选择、hover、菜单键盘导航是重点，不再加无意义弹跳。
- **P2 主题切换** `AppearanceTransitionAnimator` 对多个可见 window 同步 Retina 截图后日月 reveal。频率低，不应删特色；限制总像素/窗口数，主窗口保留全动效，其他可见窗口短淡入；慢系统/Reduce Motion 直接切换。现有 rim glint 靠指针触发/空闲休眠而非永久动画，保留。
- **P1 文件传输** `FileOperations.runTransfer` 按同文件 0.1s 节流，但每换一个文件立即 `DispatchQueue.main.async`，大量小文件仍可洪泛 UI。统一 latest-progress coalescer 每100–200ms，冲突、取消、最终完成不可被丢弃。`TransferWindowController` HUD 已有10Hz节流、历史行限制20，原有落位必须只有真实完成后触发。

### 2. 系统状态、桌面组件、宠物

- **P1 状态 table** `SystemStatusDashboardView` 每2s telemetry 都重新排序/整表 reload；实际进程采样4s更新。用 PID+启动时间稳定 ID，只在列表修订变化时更新；保留 scroll/selection，关键毁损操作前再核对进程身份（旧 PID 可能复用）。数据采样/模型/视觉渲染分离。
- `SystemMonitorService` full→compact/stop 仍有旧异步进程回填 full list、generation guard 要早于 reset singleflight flag；按订阅者投影 compact payload + 取消/失效旧 generation，隐藏不保存 full process list。状态页启动预热端口，用户未选择端口也运行，可按需启动；6s timer tolerance、取消子进程而非只取消 Task。
- PerCore + 3 个 Sparkline 使用各自60Hz短 Timer、每2s新数据。不是 120Hz 数据源。建议一个可见短动画 clock / CA path；滚动历史应整体左移并进新的真实数据点，不能让历史值垂直变形误导。按值变化才标 dirty，卡片 rim/flow 仅当顺序错才重新插层，保留光效。
- compact widget 每 snapshot 强制 layoutSubtree/fittingSize，即使高度不变；ProductivityWidget quota 模块每次拆建卡片、隐藏模式仍渲染。稳定 row/provider ID，只有结构尺寸改变才布局；遮挡/锁屏暂停显示订阅，热控守护与实际系统采样职责独立。
- 宠物已有8/5/1.67/1.33Hz自适应、single-flight、复用 CGContext，这是正确基础；原生 5s sample 证明 PetCanvasRender 活跃。静止相同 raster 帧跳过、缓存有限 frame/key、不同主题和尺寸单独测、窗口关闭释放 backing context。不要把像素宠物改做 120fps，也不凭栈样本数断言占了多少CPU。Pet World 20Hz设计保留；240 CGImage count-only cache单张约0.25MiB、理论近60MiB，触顶全清会重新栅格化抖动；byte budget/LRU，不降低画风。
- **P0 桌面整理** `DesktopBoxWidgetPanel.organizeClicked` 调主线程 `DesktopOrganizer` 同步枚举/逐项 move，失败时已经成功移动的前N项在循环后才 record undo，可能未登记；后台确定性 transfer plan、真实进度与部分成功 undo。折叠 Box body hidden 但仍观察并过滤整表，保留轻量状态展开再render。

### 3. 空间/垃圾清理、应用卸载

- **P0 Treemap 误命中** `SpaceTreemapView.captureSnapshotImage/animateDrillTransition` 同步双 Retina bitmap，动画只覆 CALayer，mouseDown/menu 按新 tile 命中；尤其清理右键必须以实际 presentation/输入 shield 防错。采用 persistent keyed rect/layer，快速逆转读取 presentation，保留 shared-element zoom、流光、Reduce Motion。前48 tile 目前以自身总和归一；若未显式标其他容量，图面积容易误读，建议真实“其他”分组或清晰 Top48 标识。
- **P0/1 空间下钻** `PaneSpaceAnalysis` 调 `DirectorySpaceScanner.tree.report` 时主线程仍同步 opendir/readdir/fstatat 当前目录所有直接文件。结果上限200不是处理上限。后台 generation，先显示已有目录聚合，再增量补直接文件目录条目；身份校验不能省略。
- **P1 扫描进度** Space 每0.2s触发全 refreshUI（report实际0.5/1.2s才变），读卷/排序/全表/treemap全部刷新；Junk progress0.09 + results0.14s 两条流重复 reload 和数字动画（可能约18次/s）。统一最新状态每4–5Hz，进度-only字段 vs 数据修订、增量行。完成/错误/取消立即反馈，不能用假进度来填等待。保持 scanner 已有并发、节点、深度限制。
- **P1 取消与释放** Tools 隐藏30s回收若正在扫就跳过、完成无重新安排；child loading token 未随 stopScan/close 全取消；隐藏祖先的动效也可能仍运行。模型扫描能按意图继续，但隐藏 UI 不渲染，任务结束安排资源回收，展开项独立取消。
- **P0 卸载** `AppUninstallerView.focusApp` 独立 inspect 未持有 token、晚A结果可能覆盖B；重新 filter/选择会默认勾选，流式扫描应保留同一 app 用户手动取消项，尤其破坏操作不能错选。做 generation + stable item selection。栏目切换当前 alpha fade，无 Reduce Motion/中断一致性，改成简洁的实内容切换或方向动效，别牺牲安全。

### 4. 剪贴板、暂存架、对象拖拽

- **P0 drawer 搜索/打开** `ClipboardDrawerPanel.show/search/filter/history` 同步 SQLite count/fetchItem/distinctSourceApps（`ClipboardDatabase` queue.sync）；每字符进入 `%query% LIKE` 多字段，整列表重载和锚丢失。合并单个异步读结果事务，debounce+generation、可见 ID diff 与滚动锚，分页已有异步机制可保留。搜索索引/内容去重视规模优化，不改变隐私策略。
- **P0 drawer reverse** 打开 layer translation、关闭 frame 通道不一致，快速开关旧 completion 可能在最新一次动画中隐藏；关闭未检查 Reduce Motion。一个可逆 presentation 变换、generation、输入 shield；惯性滚动固定120Hz Timer 改原生 display link/60Hz fallback，空闲停止已有。
- **P1 shelf** 水滴与磁吸保留，两端60Hz Timer 不是实际120FPS。复用一个只在动画活跃的 display clock、以 presentation geometry 更新 clip，减少每帧 setFrame(display:true) 和 items.firstIndex 检索。全屏透明 per-display overlay 在结束 orderOut 后仍保留 backing；按 idle TTL关闭并在显示器移除时释放，或收缩到动态 bounding box。需要 WindowServer/IOSurface 证据，不能只看 app footprint。
- **P1 thumbnail** `ClipboardItem` 缩略图 miss可并发重复 decode，循环快速替换卡会有过期工作；合并同内容请求、有限并发、取消离屏/关闭，大图 ImageIO downsample，避免 bypass。Shelf缓存 count-only、path-only，需 decoded-byte cost + 文件修改身份更新。已有 Clipboard cache12MiB、12s panel释放/close清cache均保留。
- **P1 常驻醒来** 历史与 shelf 两个 pasteboard timer 0.5/0.45s；共享 changeCount watcher + tolerance，按订阅者独立隐私判定和类型需求；大图不主线程双读/持久化。Shelf hidden TTL 用最近到期 one-shot，只有可见 countdown 每秒刷新；自有截图垃圾24h回收不应只在启动触发（只清未引用自有 captures，绝不碰真实文件/固定项）。drag global events 合并最新位置，不逐事件向主线程排 Task。

### 5. Diff、增强 Spotlight 搜索、代码/媒体预览

- **P0 Diff 后台取消** `DirectoryDiffService.compare`/`FileDiffEngine.compareFiles` `await Task.detached.value` 不继承父 cancel，关窗/停止/重开后后台仍枚举/hash/diff；progress 只看 isScanning，旧 generation 可覆盖新进度。持有 worker handle、取消桥接+代际守卫，hash循环检查；关闭 tab 取消 UI消费及按用户意图停止任务。文件 diff 2MB限制挡不住高行数/完全不同 `CollectionDifference` 风险，按复杂度/时间/行数设预算，提供摘要/分块。**扫描中的 provisional 差异仍可进行单项复制/覆盖**，在双方扫描和身份校验完成前禁用写操作；完成后再确认。
- **P1 Diff UI** 0.16s每次全 entries.sort/filter/reload；键入力全表 lowercase 和 reload，优先稳定 ID 差量流、后台索引/筛选、滚动锚。NSTableView复用已有，保留左右对应高亮、展开差异和真实同步确认。
- **P1 Spotlight** 每次输入先 rebuild，再160ms查询；每次 collectResults 主线程读 file metadata，然后移除/重建全部 rows/constraints/icons，滚动每次加200无虚拟化，Apps模式无限。原生玻璃胶囊形态保留；稳定 ID 的复用可见结果行、分批后台 metadata、cache 和 query generation、隐藏清大结果/预览。输入与搜索响应分别衡量（keydown→字符显示、first useful result、query cancel），不单看整体 FPS。现有 debounce/stopQuery 是基础，缩略图 token 只能防错图不能停止过期 decode。**P0** 选中项以 index 记录，查询重排或160ms debounce时旧项仍可激活；用 immutable item ID/query generation、新词立即使旧操作不可执行，终止进程时校验真实身份。胶囊 NSWindow frame+约束同步动画重排全部 rows、collapse completion无generation；persistent clip with generation 防旧回调破坏逆转。递归文件搜索每增200重扫全树，复用 traversal cursor/稳定结果；先使用 NSMetadataItem 已有属性，缺字段后台补，图标只可见行异步请求。
- **P1 code preview** 快速换文件的 dispatch global read/highlight 无取消；串队列过期任务挡新文件。初次256KiB限制，继续加载无总量预算，merged document+NSTextStorage重复文本，高亮 token逐次 main mutation。采用 latest-wins、后台 token 与批量样式/按页窗口、大文档安全上限或显式 opt-in。缩略图320px和 WebView 延迟回收已有做好。归档窗口关闭后 inspection/extract 旧任务可能回填树甚至弹密码提示，静态 singleton仍保留树；取消 worker、invalidate generation 后再回收 temp，设解压限额。HTML/Markdown/JSONL loadMore 每256KiB重合并并整页WKWebView渲染，改有界分页与局部append。

### 6. 全局设置与辅助服务（关键根因）

- **P0 全局设置扇出** `AppSettings` 每个字段变更同一个 `.appSettingsDidChange`；透明度、RSSI sliders continuous 每 tick 写，`AppDelegate` 重扫窗口/Appearance 和8+服务、所有已加载 pane reloadData，隐藏 tab 也受波及（31处观察者匹配）。改 typed changed-key / old==new 不通知、Appearance 独立；拖动局部 live preview，结束合并持久化；近/远阈值原子提交。这个优化比调整大多数 animation duration 更重要。
- **P0 Dock 增强** `DockClickMinimizeService` `.defaultTap` 全局鼠标同步主 RunLoop，跨进程 AX 查询；目前不吞事件。非阻塞 listenOnly/独立 runloop 快速采集，再后台串行有限时 AX；保留双击、修饰键和弹性反馈；及时移除退出 app PID cache。外部窗口管理 AX 也应检查真实返回、timeout，内部窗口动画仍原生。
- **P0 Presence 安全/正确性** Settings UI 按 RSSI排序行，但 Trust button tag 记录 index、点击再读实时列表，新设备/RSSI重排可能绑定错设备！绑定 immutable UUID/当前 rendered identity 并校验；移除同理。页面 deinit 无条件结束全局 discovery，旧页可注销新页扫描；改 owner token；隐藏祖先/窗口生命周期退订。每1s全拆行应按 UUID 局部刷新，BLE duplicate 广播后台筛选合批；不降低锁屏判定质量。
- **P0 GlobalInputStats** pet-only 启用 tap 时仍累计/持久化 stats，设置关闭统计应只提供 live pet pulse；锁屏 pause只停 mouse/publish timer、tap仍处理，要明确屏幕锁定/退出会话停监听/处理。源头滤掉重复滚轮/自动按键，100–250ms合并事件，按功能独立统计。每1.5s全历史排序快照、30s dirty 全量JSON，改日粒度增量、范围订阅和聚合 cache。热力图全部排行行重建，按稳定 ID/dirty字段，只在可见视图更新；实际 sample input persistence 活跃极少，不夸大当前CPU归因。
- **P1 Agent Hub / Quota** Hub force refresh task未持有、代际只过滤UI不取消全量I/O，切页丢回收；单飞、cancel、任务完成冷回收；点击 NSImage/日志整文件主线程读无上限，降采样、分页后台。有按需 quota 是正确设计，detached6 adapter 并行、每次7天JSONL 去重 Set可能很大，增加增量offset/mtime和并发预算2–3，取消时不回填旧状态。没有跑真实用户会话或日志内容。
- **P1 BatteryGuard/HUD** BatteryGuard 15s全局 timer 无需台式机也启动、同步 plist读取，可真正控制/可见订阅才 poll，IOPS事件驱动+tolerance，后台cache；硬件辅助进程超时/最新desired state合并，避免旧状态等待下次轮询。HUD通常事件驱动保留，亮度连续事件取消合并最后一次反馈。网络挂载/归档/批量重命名等低频工作流程已有独立 sheet 和进度，后续测实际处理时长/取消/错误，不强行追求120Hz。

## 建议落地顺序

1. P0 交互/正确性：错点、错误设备/进程绑定、取消后仍运行或污染新状态、关闭统计仍记录；先统一生命周期/identity/generation/input safety。
2. P1 主线程减负：typed settings、async/cancel/diff列表、目录下钻、搜索/剪贴板、diff状态、滚动锚；先把 setup 和输入延迟减少到屏幕预算范围。
3. P1 常驻资源：共享 watcher、UI可见性、降采样/缓存字节、隐藏或关闭回收、系统监控 projection，宠物静态不重绘。
4. P2 Motion design：用 live geometry、语义位移、可中断/逆转，图表诚实历史、真实成功/失败/busy 反馈；已存在流光、液态玻璃、暂存架水滴保留。低频功能不强求120。
5. 统一 Lab + 自动化基准：短时 on-demand 资源采样，不新增常驻监控；重场景 real view fixture + 大数据压力 + release Instruments（呈现帧、CPU、能耗、回收）。分别记录 foreground / background、60 / 120、冷/热、成功/失败/取消、Reduce Motion。

### 验证结果

2026-12-25 00:47：`swift test --jobs 4` 全仓执行115项，104通过、11个明确 opt-in benchmark 跳过、0失败。上述新产品 benchmark 单独打开时10项全部通过；之前分屏 benchmark也已单独通过。测试代码和 DEBUG-only 注入入口保留以便后续重复 A/B。此轮只审计、不替所有模块做优化；除测试入口外不修改状态、清理、Diff、搜索等生产行为，也不替换正在运行的安装版。
