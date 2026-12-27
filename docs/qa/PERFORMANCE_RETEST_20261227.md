# Finder X 0.7.0 本机性能与流畅性复测（2026-12-27 15:41–15:50）

## 范围与口径

- 机器：Mac16,7，14 核、48 GiB，macOS 27.3.1，120 Hz 显示屏。当前本地签名 arm64 Release 于 14:26 启动，主程序 SHA-256 `c661188b2e2a7a69ae324440757029660eac46bfe591b9cecae214d48ce399d3`；未覆盖应用、设置、真实剪贴板和文件。
- 真实安装版统计仅取 14:26:07–15:41:57（压测前）的生产日志与随后 25 秒只读采样，避免把测试 fixture 带来的负载混入历史基线。
- 原生 AppKit 交互压测使用当前源码的 debug XCTest、独立非激活测试窗口和临时数据，**不发送系统鼠标/键盘事件，不切换实际 Space，不命令真实播放器，不移动/删除用户文件**。显示链回调间隔是主线程获得 frame opportunity 的时序；Dock 边缘测试另外采样实际图标 presentation geometry。均不是 GPU 最终呈现帧数。120 Hz 的帧预算为 8.33ms，60 Hz 为 16.67ms；日志中的 drops 是超预算的回调间隔数而非 GPU 丢帧数。
- 当前机器非专用隔离 VM。只读安装版采样时 FinderX 约 16.8% 单核等价 CPU、WindowServer 全系统约 59.6%，各测试的 idle baseline 也有差异；不能把不同日期/运行条件下的帧率差一概归因于代码回归。所有生产代码仍保持本次测试前的状态，仅新增 opt-in 性能测试与注册表。

## 真实运行版（不是模型）

| 指标 | 样本 | P50 | P95 | 最大 |
|---|---:|---:|---:|---:|
| 系统通知处理→确认目标桌面 | 68 | 134ms | 611ms | 646ms |
| fast 探测发起→主线程收到结果（含调度） | 68 | 101ms | 572ms | 617ms |
| 探测前运行 App/显示器准备 | 68 | 19ms | 37ms | 81ms |
| rail 渲染提交 | 68 | 5ms | 35ms | 180ms |
| 主线程 watchdog 已记录阻塞 | 14 | 230.5ms | 898ms | 898ms |

68 次均已确认 authoritative、workspace 触发；7 次确认超过 500ms，其中 3 次在 1 秒内伴随 211/413/466ms 主线程阻塞。7 次的 fast 探测均为 436–617ms，而该次渲染 1–6ms。尚未测手势开始→屏幕目标画面→正确可点击全过程，因此不能声称桌面切换全部流畅或系统动画延迟已经解决。

20 次独立真实拓扑分段只读测量：2 普通桌面、6 原生全屏 Space；topology P95 3.95ms，Quartz metadata P95 28.06ms，已验证 membership P95 19.22ms，worker 总计 P50 38.50ms / P95 48.03ms；5 次额外前向 workspace order 对照，active P95 0.06ms、其他 P95 0.27ms。故稳定时私有前向查询本身很快，旧串行 AX 队列被占用的隔离测试中 identity 4.4ms、fast 80.6ms、serial 433.6ms（独立快速路径正确）。现有生产 fast 计时跨后台队列和主线程回调，未分开记录排队、worker 实际执行、主线程交付。**下一步要针对真实切换长尾补三个时间戳，而不能把所有 600ms 直接归因于私有 API 或图标渲染。**

75 个安装版每分钟运行心跳：physical footprint P50 271.9MiB、P95 327.9MiB、最大 361.1MiB；单核等价 CPU P50 68.2%、P95 121%、最大 124.1%，32/75 个分钟超过一个核心，集中在数段连续时间，当前低负载约 13–17%。25 秒 `sample` 的 physical footprint 305.3MiB、进程历史峰值 537.5MiB，主线程多数在正常 run loop 等待，未采到此前 600ms 的精确阻塞栈。后台桌宠 raster 在 24/75 个分钟有单帧 >100ms，15/75 个分钟 >500ms；最坏 7167ms 为后台渲染 wall-time，不是主线程阻塞，不足以证明 CPU 高占用由桌宠造成（部分高 CPU 分钟 raster 均值仅 2–3ms）。需在高 CPU/卡顿触发时定向采样各队列；没有证据认定内存泄漏。

## Dock：本轮真实原生组件验证

| 测试 | 结果 |
|---|---|
| 窗口悬浮选择、文件夹栈、双活动、Space 动画组合 9 秒 | 115.11 callback/s；P95 8.73ms，最大 83.22ms；完整 3 轮、0 错误；指针提交 P95 0.34ms，内容刷新 P95 0.42ms，模拟切换重绘 P95 10.36ms，等待输入解锁 P95 225ms（包含有意的 membership 动画） |
| 双活动连续进度更新、悬浮扫过 | 第一次 72.66 callback/s、P95 40.36ms；独立复跑 119.69 callback/s、P95 9.08ms；主线程指针 P95 0.94/1.11ms。负载相关波动，不能从一次低值断定布局回归。 |
| 60 应用 + 音乐/三环，920pt viewport 边缘 hover | 两次原生帧回调 117.24/103.03/s；真实图标运动间隔 P95 33.28/29.99ms，步骤 P95 14.72/14.37pt，最大间隔 46.25/536.31ms；第一运动 166.67/170.82ms（包含 160ms intentional dwell），最终废纸篓完整可见，未丢入口；同步 wheel 提交 P95 0.174ms。 |
| 480 次播放状态更新 | P95 0.635ms，最大 3.458ms |
| 快速反向切换、逐批成员到达、旧图标/过期点击清理 | 原生 fixture 全通过 |

**边缘滚动确有待打磨。** 60 Hz 定时动作采用主队列 `asyncAfter`，每次 settle 后重排下一次，并非与显示链同步。即使 120 Hz 回调接近满速，图标移动 P95 仍约 30–33ms，不能以 0.174ms 的 CPU 提交时间宣称动画顺畅。建议显示链驱动、按实际帧时间积分、将静态内容位移和重布局分开；保持低速平滑、边缘 dwell 和点击/退出取消，回归 60/120 Hz、快速反转、窄屏、多个活动。目标运动间隔 P95 ≤ 16.7ms（60 Hz），尽可能适配 120 Hz；不要靠重新加入「更多」或缩小到不可点击解决。

## 其他高频路径（同一源码原生 fixture）

| 路径 | 可量化结果 |
|---|---|
| 文件核心 | 2050 项枚举 41.87ms，四列排序 4.97–11.21ms，关键词过滤均值 1.83ms；50 次创建+重命名 30.19ms、复制 51.12ms、搬移 30.56ms，目录 watch 271.27ms（含 debounce）。全部既定目标满足。 |
| 工作区 | list/grid 切换 74.25 callback/s、P95 35.94ms；树展开 56.90/s、P95 50.94ms；检查器开合 main action 均值 79.27ms，最大 151.46ms，帧间隔最大 210.16ms。相比单纯选择（均值 0.91ms），开合准备/布局是明确热点。 |
| 搜索、Diff | 2400 文件递归前 200 命中 2.12ms，2200 行文本 diff 6.90ms；Spotlight 1000 文件结果滚动 115.61 callback/s / P95 15.14ms，胶囊切换 P95 18.42ms；2200 行源码预览 render 最大 action 97.88ms，帧 P95 44.95ms。 |
| Clipboard | 640 条混合历史：冷打开 855.23ms（查询+动画），搜索稳定 P95 187.20ms（含 debounce），下一页 465.23ms（含接近阈值）；键盘导航 45.96 callback/s、P95 33.61ms。当前 idle 66.78/s，故非所有慢帧均由代码造成。 |
| 暂存架 | 60 文件原始字节完整验证；缩略图滚动/选择 68.95 callbacks/s，P95 32.78ms，最大 232.98ms；输入动作 P95 9.45ms，48 条首次结果当时仅 1 个可见解码 preview，继续查图片解码/布局；Dock 引用落点动作 28.99ms。 |
| Agent Hub | 4000 条提示词，筛选 12/12 完成 P95 130.55ms，主线程结果提交 P95 27.06ms；五个实际子页切换 action P95 33.07ms，最大帧间隔 148.43ms。 |
| 系统状态 / 设置 / HUD | 160 进程排序滚动 action P95 20.36ms、320 端口 P95 16.93ms；19 路设置导航 action P95 36.67ms、搜索 P95 25.72ms；混合 HUD 最大帧间隔 186.18ms。 |
| 桌宠 | 全生肖 8Hz / ink 24Hz fixture 帧回调 P95 29.73/28.18ms；12 角色世界 footprint 69.9→306.1MiB。当前真实安装版世界未开启，不能将压力 fixture 等同日常内存。 |
| 清理/大文件预览 | 隔离 3584 文件扫描 84ms；treemap 快速反转同步动作最大 51.02ms。20,000 行源码分段读取 12.86ms，高亮准备 1025.63ms（不等于主线程阻塞），滚动 P95 23.89ms；12000 JSONL 限 4000 记录，解析 74.83ms；2500 段 Markdown HTML 生成 91.91ms。大文件应持续先出正文再渐进高亮。 |

## 30 秒组合负载

真实原生组件同时运行：2400 文件浏览、31 次实际临时文件更新、缓存/目录/名称扫描、Spotlight、1200 剪贴板记录、合成 BLE 状态、15 次模拟桌面成员变化、241 次宠物和 Dock 更新、61 次状态表刷新。全部 0 逻辑错误。Idle 115.61 callback/s（P95 17.62ms）→ 并发 **54.51/s（P95 34.32ms / max 147.41ms）** → 恢复仅浏览器 114.78/s（P95 16.19ms）。CPU 69.5% 单核等价，footprint 120.9→364.3MiB、峰值 368.0MiB，恢复 240.2MiB；没有长期重复周期泄漏判定。226 次内容专用更新成功，Dock tick P95 0.220ms、滚动 action P95 3.78ms，但 15 次模拟桌面 render P95 30.225ms（6 次 >16ms），异步磁盘扫描 P95 526.98ms，剪贴板搜索 P95 252.78ms。真实负载下存在跨功能调度/渲染竞争。

## 优先级及下一轮门禁

1. **P0 桌面切换长尾 / 安装版常驻高 CPU**：对 transition worker 排队、每阶段执行、main callback 延迟和 render/可点击分别打相同代次 signpost；在真实 30–50 次手势与后台高 CPU 触发时抓对应线程栈，按证据消除重复查询或队列阻塞。稳定 worker P95 <50ms 已证明可达到，要求实际通知后目标确认 P95 <150ms、最大 <300ms；不要移除窗口真实性及过期 Space 保护。
2. **P1 密集 Dock**：显示链驱动滚动并保留点击、取消、动画连续性。保持普通及全屏优先所有真实图标；不添加「更多」。
3. **P1 右检查器、Clipboard 冷开/分页、Shelf 视觉准备**：检查器复用已有内容、将非首屏昂贵准备与动画解耦；Clipboard 首屏先给可操作内容，分页提前加载；Shelf 只对可见图片做解码并合并视图刷新。保留去重、实际文件完整性与恢复测试。
4. **P1 组合负载 / UI 调度**：以输入和过渡动画优先、非关键遥测及扫描结果合并、可见区域增量更新；继续优化状态/设置、Agent Hub 和大文档。记录空闲对照和相同负载，不单独以低 CPU 提交时间冒充流畅。
5. 无真实 2 屏/多个刷新率、手势到画面/实际 GPU presented FPS 或长时内存泄漏结论；后续在专用 GUI QA 机覆盖。

## 复跑入口

```sh
FINDERX_EXTENDED_PERF=1 FINDERX_SPATIAL_DOCK_RAIL_LIVE=1 FINDERX_DOCK_ACTIVITY_PERF=1 swift test --filter 'SpatialDockExpandedPerformanceTests|SpatialDockDesktopMotionTests|SpatialDockFullscreenFitTests|SpatialDockActivityTests/testLiveDualActivityPerformance|SpatialDockMediaPillTests/testPlaybackUpdatesAndViewRelease'
FINDERX_CORE_BENCHMARK=1 FINDERX_PRODUCT_BENCHMARK=1 FINDERX_MOTION_BENCHMARK=1 swift test --filter 'CorePerformanceBenchmarkTests|WorkspaceInteractionBenchmarkTests|MotionWorkspaceBenchmarkTests|DiffSearchMotionBenchmarkTests'
FINDERX_EXTENDED_PERF=1 swift test --filter 'AgentHubExpandedPerformanceTests|ClipboardExpandedPerformanceTests|ShelfExpandedPerformanceTests|StatusExpandedPerformanceTests|PetExpandedPerformanceTests'
FINDERX_EXTENDED_PERF=1 FINDERX_WORKFLOW_PERF=1 FINDERX_COMPOSITE_SECONDS=30 FINDERX_COMPOSITE_ACTIVITY_ONLY=1 swift test --filter 'ProductCompositePerformanceTests/testConcurrentScansSearchClipboardPresenceAndDesktopMotion'
FINDERX_SPACE_STAGE_PERF=1 FINDERX_SPATIAL_DOCK_SCOPE_LIVE=1 FINDERX_EXTENDED_PERF=1 FINDERX_DOCK_ACTIVITY_PERF=1 swift test --filter 'SpatialDockScopeTests/testReadOnlyTransitionStageLatency|SpatialDockScopeTests/testLiveTransitionReadBypassesOccupiedInteractionQueue|SpatialDockFullscreenFitTests/testNativeDenseEdgeHoverCadence|SpatialDockActivityTests/testLiveDualActivityPerformance'
FINDERX_EXTENDED_PERF=1 FINDERX_MOTION_BENCHMARK=1 swift test --filter 'CleanupMotionBenchmarkTests|DiffSearchMotionBenchmarkTests/testLargeSourceAndStructuredPreviewBudget'
swift test
```

第一组 16（14 通过、2 跳过）、核心组 9（8 通过、1 跳过）、扩展组 8、组合组 1、重复/分阶段组 4、清理/大预览组 2，合计 40 次专项执行（37 通过、3 条件跳过；含重复执行，不等于 40 项不同功能），零失败。默认回归 578 项（490 通过、88 条件跳过），零失败。15 项 QA Python 测试及注册表验证通过。以上数值取各本轮真实日志，截图/视觉动画由原生 fixture 驱动。报告不是发布认证，未改动 Git tag/远端/运行应用。
