# Spatial Dock 原生注意力请求（2026-12-27）

## 根因与边界

macOS AppKit `requestUserAttention` 的信息型/持续型请求交给原生 Dock。此前 Finder X 只投影窗口、固定项和全屏候选，未消费该请求，因此替代 Dock 时丢失提醒。未使用通知内容、未读数量、窗口标题或应用激活作为伪造的请求信号。

实测可选的 LaunchServices 只读兼容能力 `_LSASNCreateWithPid` / `_LSCopyApplicationInformationItem` 的 `LSWantsAttention` （字符串）与实际临时 AppKit 进程请求关联。该能力不是 Apple 的公开跨进程 API；按符号存在性安全启用，失败时不伪造提醒、不修改原生 Dock、不关闭 SIP、不注入别的进程。Apple 的公开 `requestUserAttention` 是测试进程产生请求的入口。

- 原生请求探针（独立临时已签名 AppKit 应用，后台启动，未操作用户应用）：50ms 约 160 次读取，信息型信号约 0.97s 后从 true 变 false；持续型信号保持，明确取消后变 false。测试中的前台进程始终不变。单次读取 P95 0.436ms。
- 本机 25 个 regular app 60 轮独立只读批量取样（ASN 按进程保留）：wall P50/P95 1.684/3.737ms，线程 CPU P50/P95 0.861/1.700ms。实现复用已存在 0.16s Space watchdog、间隔至少 0.24s（通常每两 tick 约 0.32s），串行 utility queue、防重入、复用当前 app 清单/进程身份、不增加轮询 timer 或 AX/Workspace 全量枚举。按中位数估计约 0.27% 单核心线程 CPU；不是已安装版长期真实功耗承诺。仅实际 flag 集合变化才提交 rail；功能停用/休眠/锁屏沿用运行时生命周期。

## 交互

- 前景窗口所在物理显示器（无窗口则鼠标所在屏）当前 Space 的 rail：优先复用确切本地/固定/全屏/统一 tile；远端未固定且未显示的请求进程暂时出现一个带远端运行状态的入口。结束后消失，不持久化 pin，不编造 window group 或空间归属。
- 只在用户明确点击时进入已有 Space-aware 进程迁移/打开路线，先校验请求 PID 的进程启动身份；真实请求本身绝不启动、聚焦、移动窗口或切换桌面。空间转场锁定继续有效，过时的请求不得操作其他进程。
- 仅动画 artwork 子层，与磁吸放大、系统状态点、玻璃和窗口过渡分离。一次 1.45 秒节奏的上扬与回落，持续请求仍 true 时循环、false 时立即移除；不会靠重复刷新反复启动同一动画。提高透明 panel backing store 以避免裁切，不提高工作区预留高度；Reduce Motion 下用静态重点色和 accessibility 状态。
- 仍尊重全屏/隐藏 rail 政策，不自动打断全屏体验；当边缘 rail 正常可见时投影尚活跃的请求。多物理屏、超宽可滚动 rail 的完整签名版本交互和长期功耗待实机进一步确认。

## 测试

`SpatialDockAttentionTests` 覆盖固定、已显示、远端临时、全屏统一、同路径多进程歧义、无效身份、动画对象复用/取消/桌面 retarget。Opt-in `FINDERX_ATTENTION_NATIVE=1 FINDERX_ATTENTION_LIVE=1 swift test --filter SpatialDockAttentionTests` 使用自建测试进程真实 AppKit 事件，经真实 LS reader、隔离原生控制器与 Dock 图标验证，不操作用户应用或真实桌面。完整默认回归及登记见同版本测试结果；签名 App 的真实用户入口不冒充已验证。
