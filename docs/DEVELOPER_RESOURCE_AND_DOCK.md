# 开发者系统压力与 Dock 增强（2026-12-25）

## 索引优化：默认开启的是发现与监听，不是未经确认的系统配置写入

[Spotlight Index Lab](SPOTLIGHT_INDEX_LAB.md) 在这台 macOS 27.3.1 上验证了 6 组相同合成文件变更负载：只排除缓存时进程族 CPU 平均 194.67%→12.20%（降 93.73%），保留 200/200 源码可查。隐藏 .git 情形与缓存排除近似，普通目录下 .metadata_never_index marker 不生效；.noindex 父目录有效。这证明排除机制有价值，不能保证所有真实 Agent 工作负载的固定降幅。

### 产品落地

- **设置 → 系统 → 开发者系统压力 → 开发者索引优化**，新安装和升级默认开启候选发现。打开 FinderX 中的开发项目时，后台有限祖先检查项目 manifest，仅对实际识别的本地项目自动发现；本会话最多 6 个自动发现项目。固定用户选择的开发根目录可跨启动监听；合计上限 12。
- 独立 FSEvents directory stream，4 秒 latency，无全盘监听、无 CPU 定时轮询。已知缓存内部、隐藏目录事件跳过；大事件批次有上限，正常变更至少 60 秒合并扫描。按需刷新、禁用/退出均取消；每轮限 16,000 entries / 6 层 / 256 候选 / 3 秒目标时间，完整性不足在 UI 明示。遇到断链、别名、网络挂载、系统/卷根、用户主目录和包安全拒绝，缓存目录本身不进入递归遍历。
- 默认候选：有 Node 项目上下文的 node_modules、同目录 Cargo.toml 的 target、有 Python 项目上下文的 __pycache__。不根据 build/dist 同名单独判断可排除；不重复处理 .git/.build/.next 或 .noindex，已知缓存/生成目录不深度遍历。导出真实 file URL 前同时复查根及候选目录的设备/inode/创建时间身份和标准化路径，阻止普通 stale path、symlink 情形。
- 管理窗口显示候选、扫描预算；全选/多选、原生 file URL 拖出、复制路径、用户按需查询单条 Spotlight 当前结果（3 秒超时，零命中不视为已排除）。双击在 Finder 中定位。
- **真正应用**：点击“打开系统搜索隐私”，进入 Spotlight → 搜索隐私，将选中目录从管理窗口一次拖入系统列表。不需要 FinderX 新增权限或接管键盘。系统列表是排除项的唯一权威；禁用 FinderX 发现不会擅自恢复或删除用户此前配置，恢复时在系统列表移除。
- 尚未发现 Apple 提供稳定公开的路径级 Privacy 写入 API。macOS 的 mdutil 操作挂载卷；不能调用 -i off/-E 来实现子目录排除。不能改私有配置、对真实 node_modules 改名/加不可靠 marker，也不能把“发现候选”的默认开关冒称“系统已经自动排除”。可配置的工具输出路径采用 .noindex 可作为将来受控项目启动能力，不能强制迁移现有项目。

参考：[Apple Search Privacy](https://support.apple.com/en-ng/guide/mac-help/mchl1bb43b84/mac)、[Apple Spotlight 索引机制](https://support.apple.com/en-gb/102321)、[Apple 对 .noindex 的说明](https://developer.apple.com/documentation/xcode/locating-a-missing-debug-symbol-file)。真实系统设置拖放与实际排除需要用户主动确认，当前隔离回归未修改任何用户系统隐私项。

## Dock：独立实现与原生窗口状态

[DockDoor](https://github.com/ejbills/DockDoor) 为 GPL-3.0，与 FinderX MIT 项目目标不同；只借鉴交互，不复用 GPL 源码，不加入 Screen Recording/私有 CGS/SkyLight/⌘Tab 接管等产品边界外实现。

- 用公开 AX 原生最小化属性、可写性和执行结果检查，把服务成功收起的窗口确切 AX handle 记入 ledger；恢复仅对应这些窗口，用户已通过 Dock 恢复的窗口从 ledger 排除。进程身份/时间、标准窗、全屏/当前 Space/几何不确定等保守跳过。快速点击及被动 Dock 点击的原生恢复竞态，采用短时状态快照和 generation 检查。
- Finder 不进行 hide；不根据 Stage Manager 的偏好强制 hide。新安装不默认开启隐藏回退，显式开启的非 Finder 回退保留；不发送全局 ⌘M，不加入 AppleScript Automation 权限。实际动画由系统针对 AX 最小化选择 Genie/Scale，不是 FinderX 仿造的流光特效。
- 可选 Dock 悬停窗口列表（默认关闭），仅展示有限数量的 AX 窗口标题与状态、支持用户主动点击切换或恢复窗口；首版不在列表中加入关闭/退出操作。悬停 dwell、相邻图标/离开/锁屏/Space 切换、权限变化关闭并取消，关闭功能不留监听，不录屏或捕获窗口像素。
- Apple 公开 API：[kAXMinimizedAttribute](https://developer.apple.com/documentation/applicationservices/kaxminimizedattribute)、[AXUIElementSetAttributeValue](https://developer.apple.com/documentation/applicationservices/1460434-axuielementsetattributevalue)、[AXUIElementIsAttributeSettable](https://developer.apple.com/documentation/applicationservices/1459972-axuielementisattributesettable)、[AXUIElementSetMessagingTimeout](https://developer.apple.com/documentation/applicationservices/1459345-axuielementsetmessagingtimeout)。窗口几何/当前 Space 辅助判断只取 CGWindowList 元数据，[Apple WWDC 2019 macOS Security](https://developer.apple.com/videos/play/wwdc2019/701/)解释非敏感元数据与屏幕录制权限边界。不同系统/应用仍须实机验收。

## 系统状态：开发负载

新增现有进程卡第三个页签，基于已经物化的 full/top CPU/top RSS 样本按 PID 去重；固定 10 组的进程名近似归类（Spotlight、Quick Look、WindowServer、同步、备份、FSEvents、编译/语言索引、具名 Agent、虚拟化、其他）。默认按 CPU 降序；分类、进程数、CPU、RSS 均支持表头切换升降序和调整列宽，实时样本刷新保留排序，数值排序时未观察组置于末尾。采样范围、CPU 单核单位、RSS 共享页、未观察/未知等说明移入表头悬停提示，不占用列表高度。未打开不计算，不新加采样、命令、杀进程、压力调度或姿态动画。此视图不声称对具体项目或 Agent 因果归因。

其他机制的官方资料、只读本机基线及下一阶段可测计划见 [MACOS_DEVELOPER_PRESSURE.md](MACOS_DEVELOPER_PRESSURE.md)。最优先做资源归因、项目自愿接入的编译并行预算、压力感知的可见任务优先；不要为了降低 CPU 全局关闭 Time Machine、XProtect、安全服务、WindowServer、iCloud 等。

## 验证结果

- `swift test --jobs 6`：最终 **205 项定义、191 项普通测试通过、14 项默认 opt-in 跳过、0 失败**。新测试覆盖候选分类与隐蔽目录、1000 个缓存内文件不被递归扫描、身份变化/软链拒绝、扫描预算和取消、默认开关、原生面板构造及独立命名 pasteboard 的 file URL 拖拽类型；Dock ledger、激活/原生恢复竞态、窗口安全过滤和 hover 位置；开发负载近似分类、去重、未知及原生列表筛选。
- `FINDERX_INDEX_WATCH_TEST=1 swift test --skip-build --filter 'DeveloperIndexGuardTests/testNativeScopedWatcherDeliversNewDirectoryEvent'`：真实 FSEvents 临时目录测试通过（4.019s），停止 stream 已核验。
- `FINDERX_MOTION_BENCHMARK=1 swift test --skip-build --filter 'StatusMotionBenchmarkTests/testNativeDashboardRendering'`：11.723s 通过。在 120Hz 合成原生仪表盘 fixture 中，idle 120.00 callback fps/单核 CPU 3.0%/footprint 37.7→37.8MiB；telemetry 119.56fps/3.8%/37.8→40.9MiB；filter stress 116.29fps/7.1%/40.9→42.7MiB。（采样为 callback FPS，不是 GPU 实际呈现帧；开发负载页另有 offscreen UI 回归，未专门做长时性能实录。）
- `swift build -c release --jobs 6` 通过（91.74s）。`git diff --check` 无错误。系统磁盘索引仍为 enabled。未安装新 App、未提交 Git、未触发真实用户 App 的 Dock 窗口动作或修改真实 Spotlight 排除列表。


## 自定义排除候选（2026-12-25 上午补充）

- 「开发者索引优化 → 管理索引候选」新增 **自动缓存候选 / 自定义排除目录** 两个独立页签。自定义路径可通过显示隐藏文件的选择器添加，或手工输入绝对路径、`~/.claude` / `~/.codex` 等 `~/` 路径；最多 64 个，按路径去重，跨启动持久化。
- 自定义项不是自动开发根目录：不作为 FSEvents 监听对象，不遍历文件，不自动运行 Spotlight 查询。暂停自动发现后仍可管理自定义候选。
- 只允许存在、可读、本地的普通目录；拒绝整个用户主目录、卷根、受保护系统树、远程挂载、应用包、软链及发生路径重定向的目录。选择时持久化设备/inode/创建时间；目录被替换后拒绝导出/查询，必须用户重新选择确认。
- 自动/自定义候选表均新增「查询命中」列。用户每次选中最多 8 个目录后点击检查，串行执行只读 `mdfind -count -onlyin <path>`，单项限时，显示本次命中数或无法确认；不读取文件内容。零命中只表示当前没有返回结果，不等于系统隐私列表已确认排除。
- 支持多选、复制已验证路径、拖到 macOS 官方 Search Privacy 列表、双击在 Finder 定位、移除 FinderX 候选。新增/移除候选不改变 macOS 现存排除项；实际应用/恢复仍在系统搜索隐私完成。
- 本机针对 `~/.claude`、`~/.codex`、`~/.gemini`、`~/.cursor`、`~/.agents` 的只读实际 Spotlight 范围查询均为 0，结合此前隐藏 .git 对照，不设默认自定义项、不重复排除。

验证：新增 4 项自定义配置回归（隐藏目录、替换/软链拒绝、64 项限制与设置持久化、原生页签和命中列构造）全部通过。全仓 209 项定义、195 项普通回归通过、14 项 opt-in 默认跳过、0 失败；Release 编译通过（109.27s）。未修改真实 Spotlight 隐私列表或安装新 App。


## 多语言共享缓存与容器诊断（2026-12-25 10:32 补充）

### 先修正查询误判，再判断收益

在同一台 Mac 上，旧条件 `kMDItemFSName == "*"c` 连已索引的 FinderX 源码也返回 0，不能作为目录未索引的证据。改用 `mdfind -count -onlyin <path> 'kMDItemContentType == "*"'` 后，正对照 306 项，且 Go 模块目录两种正向谓词分别返回 76,504 个有内容类型的记录、64,797 个带点名称记录。这里的数量包含符合谓词的文件/目录元数据，并不是文件总数或 CPU 使用率。之前使用唯一名称探针的 A/B CPU 实验不受此次通配查询问题影响。

| 已存在路径 | 有内容类型的 Spotlight 命中（10:30） | 建议 |
|---|---:|---|
| FinderX 源码（正对照） | 306 | 保留 |
| `~/go/pkg/mod` | **76,504** | 优先排除候选 |
| `~/Library/pnpm/store` | 完整计数两次均超时；首条命中 1.11 秒 | 有索引记录，精确数量未知 |
| `~/Library/Caches/go-build`、`~/Library/Caches/pip`、`~/.cache/uv` | 各 0 | 无证据支持重复排除 |
| `~/.cargo/registry`、`~/.npm/_cacache`、`~/.yarn/berry/cache`、`~/.gradle/caches` | 各 0 | 同上 |
| Xcode DerivedData、Homebrew 缓存 | 各 0 | 同上 |
| Docker Group Container | 0 | 仅查看（不作为排除建议） |
| `~/.claude`、`~/.codex`、`~/.gemini`、`~/.cursor`、`~/.agents` | 各 0，已用修正谓词复查 | 保留用户自定义能力，不默认加入 |

运行时重复正对照与 Go 查询（下方 opt-in 测试）结果一致。零命中仍不是系统隐私配置证明。读取路径元数据、索引统计不代表测得真实开发 workload 的 CPU 降幅。

### 实现与边界

- 原自动项目页补充 venv/.venv/env（要求真实 `pyvenv.cfg` + bin/lib）、Maven target、Gradle build（必须同时有本地 manifest 与生成布局）；识别后立即剪枝。其他隐藏目录仍不深入，Go vendor、全局 Python site-packages、普通 build/dist、宿主机项目源码不做自动候选。
- 第三个页签「共享缓存 / 容器」进入时/点刷新才运行有限清单，识别实际存在的普通本地路径：Go module/build，pip、uv，npm、pnpm、Yarn，Cargo registry/git，Maven、Gradle、NuGet、Composer，Xcode DerivedData、Homebrew、Lima/Colima 下载缓存。无递归、无全盘监听、无子进程、无包管理器初始化；读取的 Go 配置限本用户小型普通 GOENV 文件并仅保留三个路径键。支持可见的 GOMODCACHE/GOCACHE/GOPATH、PIP_CACHE_DIR、UV_CACHE_DIR、XDG_CACHE_HOME 等环境参数。GUI 不执行 login shell，也不加载任意项目配置；外部目录、特殊设置/工具版本路径通过自定义列表手动选择。非标准配置目录仅供确认和复制路径，不直接导出，防止配置指向源码/数据。
- 共享缓存页「选择有命中缓存」仅选择用户已查询且命中大于零的可排除缓存；未查/零/完全超时/容器数据不自动选中；最近 10 分钟内已证实存在命中可选。用户可主动选中已知缓存；目录身份仍在导出前验证。查询仅按需、串行、完整计数限 3 秒；大目录（如 pnpm store）超时后用 2 秒首条命中探针（只读取输出首字节随即终止，无文件路径保存）。观察到命中时显示「有命中」而非伪造精确数字，两阶段都未成功保持未知；避免新增持久负担。
- Docker Desktop 将容器/镜像放在 Linux VM 的磁盘映像，macOS Spotlight 不直接逐文件索引 VM 内部。只识别默认 Docker VM/Group Container、OrbStack 实际数据路径、Colima/Lima 的本地数据目录（若存在），仅查看/复制/可查询，不加入批量排除、不能拖出为排除项，绝不访问 `~/OrbStack` 虚拟挂载视图，不启动 Docker/Colima、调用 daemon/socket、删除、清理、改动卷或休眠外部进程。Bind mount 的宿主机日志/数据库路径可手工加入自定义；保留源代码。Docker Resource Saver 是更直接的空闲 CPU/内存优化，提示用户在 Docker 设置启用，不代替用户操作。
- 系统状态开发负载分类扩展 Go/gopls、uv、pip、Java 编译器及 Colima/Lima/OrbStack 名称。沿用现有 CPU/RSS 采样，未新增常驻采集；分类不是完整进程树归属。

依据：[Go](https://pkg.go.dev/cmd/go)、[pip](https://pip.pypa.io/en/stable/topics/caching/)、[uv](https://docs.astral.sh/uv/reference/storage/)、[pnpm](https://pnpm.io/13.x/settings/store)、[Cargo](https://doc.rust-lang.org/cargo/guide/cargo-home.html)、[Maven](https://maven.apache.org/guides/mini/guide-configuring-maven.html)、[Gradle](https://docs.gradle.org/current/userguide/directory_layout.html)、[NuGet](https://learn.microsoft.com/en-us/nuget/Consume-Packages/managing-the-global-packages-and-cache-folders)、[Composer](https://getcomposer.org/doc/06-config.md)、[Docker macOS](https://docs.docker.com/desktop/troubleshoot-and-support/faqs/macfaqs/)、[Docker Resource Saver](https://docs.docker.com/desktop/use-desktop/resource-saver/)、[OrbStack 数据结构](https://docs.orbstack.dev/faq)、[Colima](https://github.com/abiosoft/colima/blob/main/docs/FAQ.md)、[Lima](https://lima-vm.io/docs/dev/internals/)。

验证：最终 `swift test --jobs 6` 共 **213 项定义、198 项普通回归通过、15 项 opt-in 默认跳过、0 失败**。额外启用 `FINDERX_INDEX_QUERY_TEST=1 FINDERX_INDEX_WATCH_TEST=1` 后，真实只读查询正对照与 first-hit 退化路径、实际 FSEvents 测试 2 项均通过（9.563 秒）；Go 再次 76,504 命中、pnpm 仅存在性探针为 present。共享工具发现两次实际样本均识别 13 条路径，耗时 3.715–35.681 ms（非持续采样、非完整性能基准）。Release 构建 98.73 秒通过，差异空白检查通过。未安装/替换正在运行的 App、未改动系统搜索隐私、未开启或停止 Docker，根卷索引仍启用，未提交或推送 Git。


## 新缓存发现提醒（2026-12-25 10:50）

- 入口仍是 FinderX 目录导航和已固定的项目根扫描；仅接受当前 generation 的扫描结果后生成提醒，不因为每次目录导航、列表重绘、缓存内部文件变更或 Spotlight 查询结果重发。候选列表仍先更新，提醒写明「开发缓存候选」而非已索引、已排除或节省 CPU 的断言；不自动查询 Spotlight、执行排除。
- 通过现有 `DynamicIslandHUD` 状态胶囊合并同一批新路径：「发现 N 个开发缓存候选 · 前往开发者索引优化」。独立默认开启的「新缓存发现提醒」开关，且尊重全局 HUD 开关；关闭提醒不影响发现/监听。
- 跨启动保存最多 1,024 个 SHA-256 路径+类别指纹，不额外保存路径/文件内容。重复扫描、同路径依赖目录重新创建、不同监听根覆盖同一缓存、已自定义的候选不重复通知。新路径仍可通知；已展示或前台查看自动候选列表才确认已提醒。
- 仅前台、会话活跃、未锁屏且没有当前 HUD/退场动画/进度占用时投递。管理窗口已显示自动列表时不弹；其他页签暂缓；已开始但还没首次进度更新的文件传输也能阻止提醒。忙时只保留最新候选合并批次，等已有 HUD 完全收起、传输完成或应用重新激活等事件后再判断，不建新的轮询/定时器。普通音量、亮度、媒体、文件进度可以立即覆盖低优先级提醒，原视觉效果和 click-through 保留。
- 多个传输并发时最后一行完成即释放过期的进度 HUD 所属 ID；否则最后一个完成的任务可能不是最近更新 HUD 的那一行，使进度胶囊滞留，低优先级发现提醒一直不能投递。仍使用原完成/错误形变。

验证：`swift test --jobs 6` 最终 **216 项定义，201 项常规通过，15 项默认 opt-in 跳过，0 失败**。新增 3 项回归覆盖真实临时项目导航发现/通知 sink 延后与合并/打开管理页/关闭开关/服务重启历史持久化（3.507 秒）、依赖目录重建身份与去重、HUD 忙碌/退场/进度与并发最终完成规则。另启用 `FINDERX_INDEX_WATCH_TEST=1` 实际 FSEvents 测试通过（4.015 秒）；Release 构建通过（102.66 秒）。本次未在用户正在使用的桌面主动弹出 HUD，视觉呈现仍复用原组件；未修改真实 Spotlight 隐私配置、替换 App 或提交 Git。
