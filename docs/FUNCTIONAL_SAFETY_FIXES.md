# Finder X 功能完整性与数据保护整改（2026-12-25）

依据 `FUNCTIONAL_QA_MATRIX.md` 的全功能覆盖矩阵进行补充修复。之前性能/动画整改保持原样。本轮验证使用临时目录、fake command/mounter、合成文件、独立 UserDefaults；没有连接真实服务器或修改用户系统服务、Preferences、AI Agent 配置、桌面文件、真实剪贴板，没有安装/启动新 App。仍不能用自动化测试替代实际授权/多设备/跨应用系统集成验收。

## 验收目标

1. Agent Hub：永远不覆盖旧备份或吞同名冲突；预检和提交时核对身份，创建软链失败能恢复旧对象，保留可恢复原件；MCP 配置解析失败/同名不一致明确拒绝，不将失败报告成功，不丢现有其他字段。
2. NetworkServer：发往活跃 NetFS 请求的原凭据只存在请求期间；常用/历史只保存位置，不写 URL 中 userinfo 或 query token，不记录实际用户秘密；旧请求和取消后的回调不能把新请求状态清空、不能打开旧共享路径。
3. StartupItems：普通/管理员命令返回错误不能被忽略，真实启停状态须核验、部分操作明确列出；命令 pipe 不死锁，非交互任务有限时；移动到 Trash 不覆盖已有对象，执行前确认路径和身份。
4. SystemMaintenance：plist 审计永远只读，不因超时/未知错误认定损坏；明确双解析器诊断后用户逐项选中、二次确认并复检，才移入可恢复废纸篓。其它维护错误和部分成功不能被包装成全部成功。
5. 媒体轻处理：每项输出先私有同卷 staging，非覆盖发布；失败清理自己创建的临时产物，保留原图/PDF/视频；拒绝危险尺寸/预算，不发布残缺输出。
6. 目录 Diff：补齐四种计划及取消/过期身份/根路径/symlink边界；用户确认后路径或对象变化不可以静默覆盖或清理；用合成目录与 fake trash 验证镜像，绝不试删用户文件。
7. 旧性能脚本：使用当前 SwiftPM 模块并运行合成文件的实际目录读/排序/筛选、创建重命名复制移动、目录容量缓存、目录 watcher 及进程 footprint；原脚本固定 source list 已落后，固定 2MB 旧程序体积阈值不再应用。`bash Tests/run_benchmark.sh` 默认核心，`--full` 额外执行所有可见原生专项，timing budget 默认报告而非跨硬件误报。

## 已落实的代码与回归

- Agent Hub：`AgentHubMutation` 私有同盘 staging、独占发布、唯一备份、失败恢复；MCP/规则/技能冲突预检与编辑配置保留未知字段。11 项回归。
- NetworkServer：历史/收藏去除 URL 用户信息、query 和 fragment（旧记录运行时迁移），仅活跃请求持有凭据；generation 隔绝取消后及旧回调。4 项回归。
- Startup：按路径/domain/label/lstat 身份验证，区分持久启用状态及实际进程状态，不吞命令失败；管理员逐项目的部分成功、非覆盖移动、pipe 并行 drain + 超时。8 项回归。
- Maintenance：独立只读 plist 审计，根据诊断和 Foundation 双证据筛选；显式选择、二次确认、身份/内容/运行状态复核与独占 staging 回滚。5 项回归。
- Media：图片/PDF/AV 私有 staging、独占发布、源文件版本复核、资源界限与取消，失败不留下半成品或覆盖其他对象。7 项回归。
- Diff：四种目录同步、比较时身份/扫描完整性、实际复制/镜像保护、取消与结果报告；单文件覆盖也复用同一安全写入路径，支持同目录的两个文件，拒绝过期比较。7 项回归。
- 基准脚本迁移至 SwiftPM：2050 项枚举 34.49ms；按名称/日期/大小/类型排序 7.345/4.745/7.644/10.152ms，关键词筛选 1.617ms，50 文件复制 24.246ms、移动 7.521ms，目录大小缓存命中 0.017ms。短时基准期间单核 CPU 52.4%，physical footprint 6.5→17.0MiB、RSS 47.3MiB；不是 App 稳态资源指标。
- 当前代码普通测试：`swift test --jobs 6` **187 个定义，174 通过、13 个 opt-in 默认跳过、0 失败**。其中本轮新增 43 个定义（42 普通回归、1 核心基准）；核心基准已单独通过。先前专项性能结果见 `PRODUCT_PERFORMANCE_FIXES.md`。

## 仍需真实设备和系统集成验收

- 没有运行实际用户 Agent 配置修改、真实 NetFS 挂载、系统特权 launchctl、真实 Trash、系统清理、用户 AV 导出等操作；相关安全边界通过 fake/临时 fixture 验证。管理员旧安装器及 Time Machine 批量维护仍使用显式确认，尚未实现逐文件确认后的完整身份复查；实际取消时可能已有部分工作完成（不能承诺撤销）。NetFS 被取消的系统操作可能实际完成挂载，旧回调不会打开或更改当前 UI，不自动弹出卷。
- 路径检查与同卷原子操作收敛了常规竞态，不是对同 UID 恶意并发进程的完整 dirfd 沙箱；AV 输出限额在导出完成检查，不能保证导出过程的最高磁盘写入。
- 实际 FinderSync/Quick Look/helper 授权、不同 macOS/Intel、跨 App 拖放、解锁硬件、真实数据规模与连续 30–60 分钟的稳定性，仍需要隔离环境与设备实测。此前 arm64 完整签名包构建通过不等于已运行完整系统集成。

## 本轮 Diff / 搜索专项复测

`FINDERX_MOTION_BENCHMARK=1 swift test --skip-build --filter DiffSearchMotionBenchmarkTests`：5 项通过、0 失败（33.565s）。120Hz 下原生 fixture 的 callback FPS / 单核 CPU：
- 文件 Diff 引擎 120.00 / 4.6%，2200行对比完成 14.64ms。
- 目录 Diff 扫描每侧1200文件 120.22 / 5.9%；800差异项筛选滚动 120.00 / 9.6%。
- 代码预览内容切换 105.67 / 14.5%；2200行滚动 112.73 / 12.2%，过程 footprint 44.9→176.6MiB，结束时175.6MiB；尚不能判断长时泄漏。
- Spotlight 空闲 120.00 / 2.9%，胶囊/窗口变形 105.55 / 19.5%，1000文件结果滚动 94.45 / 27.9%（P95 24.79ms，footprint 79.6→121.7MiB）。测试中 `SpotlightSearchPanel.swift:1807` 有 Auto Layout 冲突 warning，仍为后续性能/布局工作。不能将 callback FPS 当作实际 GPU presented FPS，也不能据此声称全页面稳定120fps。

Release：当前全仓 `swift build -c release --jobs 6` 通过（91.09s）；`git diff --check` 无错误。未安装、运行或提交最新修改。
