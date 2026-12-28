# Finder X 功能质量注册表（0.7.0 功能冻结基线）

以 `features.json` 为单一维护入口，对 README、设置路由、已存在的用户入口和源码审计中的 30 个工作流逐项保留稳定 ID；0.7.0 初始基线含 175 个场景；当前场景数由 `validate_registry.py` 实时统计。不把测试数量、测试声明、调用内部函数、渲染截图或 coverage 行数当作功能通过。

## 验收契约

每项功能必须明确真实入口、正常结果、异常/拒绝、取消/切换、恢复/重试，及可视反馈（视觉、可访问性）；高频路径必须有性能压力场景。复杂组继续细分具名场景，而不是为增加计数复制同一断言。非交互后台能力的视觉验收指其状态、错误或设置回馈。

- `missing`：此目标没有直接断言，必须保留具体缺口。
- `partial`：现有真实 XCTest 声明证明一部分目标（例如临时文件、策略、原生组件），仍不等于完整场景或已通过。保留缺口。允许记录尚未运行的新测试声明，但以运行结果为准。
- `mapped`：完整目标已映射到断言，必须填写 `assertion`（直接描述实际验证行为），保留实名 test evidence，不允许同时隐藏未完成 gap。它不是运行结果或完整签名应用验收。
- `entry_acceptance` 独立标记 `unverified` / `fixture-only`，不据此声称签名应用完整 E2E 成功。签名应用验收应单独记版本、Git SHA、签名、环境、步骤、真实结果、日志，审阅后扩展验证协议；不能只把状态改为 passed。
- U=纯策略/模型，I=真实临时文件或隔离服务，N=原生 AppKit fixture/真实生产入口子链，E=受控真实系统动作（不代表用户完整安装版），P=性能/压力。`execution=opt-in` 必须提供明确环境变量；风险/硬件依赖案例不会在默认 CI 中自动开启；可隔离 fixture 独立 gate 会执行选定 opt-in 案例，跳过绝不是通过。

每个测试要有可复现、隔离的 fixture 和结果断言。破坏性动作使用临时目录/模拟提供器、专用进程和唯一对象身份，不访问或改变真实用户废纸篓、文件、硬件设置。回归应当先暴露此前错误，修复后确认通过。异常反馈应报告真实完成/部分完成/未执行，而非只看请求返回值。

## 本地与 CI

```sh
python3 -B -m unittest discover -s docs/qa -p 'test_*.py'
python3 -B docs/qa/validate_registry.py --base-ref v0.7.0
swift test --enable-code-coverage
```

`quality.yml` 在 main 与 PR 运行上述验证、默认 XCTest 及覆盖率 JSON artifact（不在 tag 重复触发 release workflow）。注册表验证失败、引用的测试不存在、命名重复、缺少明确状态/缺口或未说明删除/降级会阻断；已知未覆盖项仅作为可见 backlog，避免将同一 gate 永久标红。对 PR/推送检查前一 revision 的注册表，不允许悄悄删除场景或证据。`v0.7.0` 是未建立注册表的起始基线，脚本内固定 30 个种子 ID。

**覆盖率口径**：0.7.0 前代码审计对应 c623331，默认 suite 508 测试声明、436 通过、72 opt-in 跳过、0 失败；生产行 32,264/153,389=21.03%，函数 4,872/19,157=25.43%；204 生产源文件 60 个未执行。默认 CI 新报告需排除测试源码、生成文件，区分模型/服务/界面/入口。SwiftPM 不涵盖独立扩展与 C helper，不能用其测试覆盖代表整应用。LLVM branch 映射非常有限，不作为 Swift 逻辑分支覆盖指标。目标是场景完整和风险下降，不以数字单独评定质量。

## 条件跳过审计与必跑分层

`conditional_tests.json` 保存 2026-12-28 标准回归的 112 个实际跳过条目及后来新增的工作区矩阵，逐个记录测试名、环境变量、理由、执行层。不能用这些条目推算功能覆盖率，也不能依据历史 opt-in pass 宣称当前版本通过。原 112 项加工作区矩阵的 113 个测试分层如下；另外登记当时已通过、但在其它平台可能跳过的 6 个既有用例。

| 执行层 | 数量 | 验收策略 |
| --- | ---: | --- |
| 安全、可隔离原生 fixture | 7 | 统一独立强制 CI gate（维护/设置/工作区矩阵、暂存架/倒计时、Dock 资源环/全屏、FSEvents） |
| 性能压力 | 38 | 7 个纯模型/临时文件/离屏 raster 或服务生命周期 加入强制 CI；其余需要独占图形会话、固定环境，记录帧时、资源、峰值及恢复 |
| 原生交互窗口 | 37 | 专用图形会话，按屏幕录制权限、解锁、真实显示器等条件执行；无屏幕时不得伪造像素结果 |
| 实机系统集成 | 28 | 需原生系统/权限/指定第三方应用/多桌面或专门 fixture；真实动作仅在可控系统隔离环境执行 |
| 美术设计导出 | 3 | 产出截图或研究资料，非日常正确性 gate；设计迭代运行，不作为回归覆盖 |

CI 与 Release 都保留标准日志和跳过分类报告；14 个安全用例在第二阶段通过精确测试过滤器开启，任何 skip 或没执行均失败，并归档截图/日志。可在本地完成标准 test build 后执行：

```sh
bash docs/qa/run_required_fixtures.sh "$(mktemp -d)" --enable-code-coverage
```

不允许无差别启用全部环境变量：某些测试会打开系统原生全屏或激活专门进程、跨 Space 移动 fixture（不能作用到个人窗口）；某些依赖独立硬件与权限。路径、输出目录及特定进程 PID 必须满足相应测试的安全限定。对于新增用例的 skip 或未登记原因，分类报告标为 unclassified，CI/Release 阻断。评审时必须判断是新的环境阻塞还是可执行用例。美术研究不是生产回归；如果未来迁到设计工具，保留其真实断言在独立正确性测试。

## 分层真实验收（未来执行项，不声明已运行）

- 已提供专用 GUI VM 烟测 harness：`Tests/NativeQA/signed-app-smoke.sh`（`FINDERX_QA_DISPOSABLE_VM=1`），仅允许独立 finderxqa 用户、虚拟机验证与标记、前台 GUI 会话；详见 [隔离工作区与签名入口验收](../WORKSPACE_SESSION_QA.md)。注册为 `environment-pending`，普通用户拒绝保护与 helper typecheck 并非实际签名应用烟测通过。
- WeTERM 顶部安全区全屏回归默认验证投影、rail 与不搬移；实机只读入口 `FINDERX_WETERM_FULLSCREEN_READ_ONLY=1 swift test --filter SpatialDockScopeTests/testLiveWeTERMNativeFullscreenReadOnly` 依赖已有真实全屏窗口，不激活、不切换，且不代表已完成签名App点击验收。
- 隔离 Mac 会话或专用设备：签名 bundle 启动/退出/重启、升级回滚、送达测试进程以及独立扩展注册，截图与事件读回；用临时 defaults 和 fixture 文件。首先验证受控环境，绝不在无人监督时锁屏或修改真实系统。
- 每夜性能/视觉：只在专用 Mac，串行运行 opt-in，避免并发编译/压测干扰；短任务包含 idle、峰值、重复、取消与回落，记录相同环境的 P50/P95/P99/max、CPU 单核口径、footprint、首次响应/最终结果。回调频率不是 GPU 实际呈现。浅/深、中/英、长字、窄窗、Reduce Motion/Transparency、Increase Contrast、键盘与 VoiceOver；像素对比度和可读性应有明确断言。开发者机器的 opt-in 仅手动且用安全 fixture。
- Release 门槛：实际 `macOS 13/14/15/26/27.3+`、arm64/x86_64（只支持的版本/架构组合）、1/2/3 屏、Stage Manager、全局/全屏 Space；硬件/权限依赖项分别执行并记录 skipped 原因、待验证项、最近成功环境。常驻能耗/内存 30–60 分钟，不能由短暂单元测试推断。签名 FinderSync、QuickLook、屏保、fan helper 明确单列，真实权限拒绝/恢复在专门设备测试。
- 紧急优先：文件对象身份、部分成功和撤销；清理/卸载、安全锁屏/风扇保护、进程结束读回、剪贴板与暂存架的内容安全；其次完整窗口会话和真实用户入口；然后交互性能和表现测试。

更新此 registry 时保留稳定 ID 和原场景，新增更细场景；改变/移除旧测试需写 `regression_reason` 供审核与追溯，不能用模糊的新名称替代。测试结果记录必须绑定实际 commit / 机器 / opt-in 环境与命令；没有运行就写未验证。

## Design System Compliance & Layout Regression

原生设计系统一致性验收采用 [Apple HIG Layout](https://developer.apple.com/design/human-interface-guidelines/layout) 与 [Materials](https://developer.apple.com/design/human-interface-guidelines/materials) 作为平台主标准，参考 [Carbon Spacing](https://www.carbondesignsystem.com/building-blocks/foundations/spacing/overview) 和 [Material 网格](https://m3.material.io/m3/pages/grids-spacing) 的语义间距、分组及自适应原则；[WCAG 2.2](https://www.w3.org/TR/WCAG22/) 的 4.5:1 小字对比及 24 CSS px 目标/间隔用于 macOS 的受控背景、24pt 指针命中区类比，**不代表原生 App 已获得 WCAG 合规认证**。不将网页触摸尺寸、生硬网格或黄金比例直接照搬到 macOS。

- 主页面/设置/独立窗口/确认/工作区使用真实 AppKit 布局断言：无越界和相互遮挡，长内容可换行或完整 tooltip 可查，统一 6/10pt 内部卡片圆角；设置组内与组间有明确节奏，图文及动作对齐。系统固有组件不强行同步到同一像素。
- 关键按钮有可访问性名称，普通指针目标至少 24pt 或拥有充分独立间隔，原生紧凑控件和可等效快捷键的背景命中面有明确例外；面包屑 24pt 与窄窗祖先折叠实测，不增大图标视觉尺寸。受控背景测试语义小字至少 4.5:1，并保留非颜色文本提示。
- 13/22pt 字号、深浅高对比、1–4 分区、窄中宽；原生玻璃/经典毛玻璃/纯色 × 外观 × 五种材质角色，控制实际 hitTest 不被装饰遮挡。确认弹窗高风险动作明确确认，Esc 取消。
- FINDERX_DESIGN_COMPLIANCE_DIR 收集实际几何/语义报告，标准回归与独立必跑层合计要求 1,000 组证据。design_system_report.py --complete 校验完整性，分类未通过的断言；CI/Release 归档原始 JSON 和摘要。灵动岛、Dock、暂存架等已有各自独立对比度与真实交互专项。
- 真正桌面壁纸/高对比系统设置及 VoiceOver、全键盘访问顺序、Quick Look、屏幕阅读器、Reduce Motion/Transparency 系统实际切换必须另在隔离 GUI 会话验收；离屏几何、受控颜色值不能替代真实 WindowServer 像素和完整可操作性。

**Table layout regression.** The design gate also records native table/outline column rectangles against the scroll clip (including native gutters) and samples visible data cells. Populated evidence is required for all 23 table-producing views, including both uninstall panes, all startup density variants, space modes and both file-diff views. Unused trailing gaps >12pt, unreachable columns without a horizontal scroller (>2pt), and truncated sampled values lacking full tooltips fail. File browsing and source diff retain intentional horizontal scrolling where appropriate. The split-resize test replays the stale-viewport bug with disposable application rows; never performs cleanup.
