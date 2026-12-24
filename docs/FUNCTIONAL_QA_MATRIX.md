# Finder X 全功能验收覆盖矩阵（2026-12-25）

对应当前工作区，不是已经安装到 `/Applications` 的旧二进制。基于 README 12 类功能、未发布 Presence、真实测试日志与代码复核。使用术语：**自动回归/组件** = 真实服务或隔离合成数据测试通过；**原生界面 fixture** = 真正 AppKit 控件在临时非激活窗口运行，但不等同完整应用与系统服务；**未 E2E** = 尚未在新签名应用中操作完整链路。不能以测试数量代替功能覆盖率。

现有验证：`swift test` 141项，129普通回归通过、12 opt-in 默认跳过；12 opt-in 已单独执行全过（另重复通过 compact projection）。SwiftPM Release 构建成功。专项各场景 FPS/CPU/physical footprint 在 `PRODUCT_PERFORMANCE_AUDIT.md` 与 `PRODUCT_PERFORMANCE_FIXES.md`。没有真实清理用户文件、卸载程序、挂载网络、修改用户 Agent 配置、终止实际进程、改风扇/电池、锁屏或配对设备；没有替换现有安装版。

| 功能 | 已审查 / 已验证 | 未端到端验收、下一步 |
|---|---|---|
| 1. 文件管理、多工作区/标签、列表/网格 | 原生1–4窗格、focus/逆转/分隔拖动、250文件目录导航、树展开、检查器、缓存/身份/取消、创建/重命名/批量/复制移动冲突/撤销模型、侧边栏收藏 mock；通过 | 真实 App 标签创建/关闭/固定/会话恢复、Finder 标签/最近使用/iCloud/外接盘、实际跨应用拖拽/服务、文件关联、多屏/全屏、真实长路径与网络盘需验收；目录排序/检查器布局仍非稳定满帧 |
| 2. 系统状态/风扇/磁盘 | 合成实际 dashboard、widget、PID identity、端口broker、compact投影 | 真实硬件读取与不同 Mac 型号、NVMe SMART、温度、风扇 helper 安装/授权/控温回退、磁盘/网络实际遥测未 E2E |
| 3. 目录空间/清理/卸载/启动项 | 3584 synthetic 文件真实扫描、Treemap/selection/reverse、缓存下钻、清理进度/取消组件、卸载选区、Gemini backup 路径保护测试 | 完整清理页面实际类别/白名单/历史图、Orphan leftovers、真实安全删除/撤销、真实 App 卸载/启动项/管理员授权、系统维护各动作仍缺 E2E；尤其启动项与维护错误处理见下方 |
| 4. AI Agent 管理 | 代码/生命周期审计，按需扫描取消、缓存/并发/图片异步 | **缺少五生态完整合成目录 fixture**：历史提取/导出、Skills/规则/MCP归集及回滚/保护旧备份、Artifacts清理；不直接修改用户真实 Agent 文件 |
| 5. 剪贴板 | 隔离 SQLite一致查询、共享 watcher、缩略图并发/取消、原生解码组件 | 实际抽屉打开/关闭/快速逆转/固定/键盘与直接粘贴、RTF/OCR/图片写 PNG/敏感跳过/屏幕共享、多应用交互需签名 App E2E；不访问/写真实历史 |
| 6. 归档/Finder集成/宠物/小组件 | 加密ZIP roundtrip、GB18030 ZIP、部分提取、路径/发布冲突、密码列表、右键菜单模型、真实 pet/widget canvas、World LRU/桌面整理 fixture | 7z/TAR各格式和过滤/取消端到端组合、Keychain密码实际解密、FinderSync 注册与菜单/Quick Look、Pet World 屏保/主题、AI quota真实 provider、真实桌面整理与撤销、输入监控/TCC 未 E2E |
| 7. 暂存架 | 液态几何、真实落位组件、TTL deadline/固定项/文件身份单测、共享监听 | 实际全局触发（截图、第三方剪贴板、晃动/边缘碰撞）、跨 App 拖入/拖出/全部拖出、悬停/胶囊、多屏/窗口释放、到期只移记录不删原文件的完整 app E2E |
| 8. Spotlight/命令面板 | 原生胶囊静态选择、1000合成结果虚拟化/稳定ID/滑动、2400 synthetic 文件名字搜索、Spotlight predicate | 真实全盘索引/内容查询、应用启动、全局热键/搜索预览、计算器/单位/时间戳/进制/密码生成（功能单测仍不足）、端口/进程真实操作与窗口命令权限，未 E2E |
| 9. Quick Look/代码/文档 | Code、Markdown、HTML模式选择、JSONL分页/UTF8、native code渲染/滚动/取消、归档预览逻辑、Markdown安全渲染 | App完整空格预览与左右键、系统 QuickLook 两个独立 appex 注册、媒体或异常格式、新旧macOS WebKit/Finder交互、超大文件真实 render 未 E2E，代码预览布局仍需优化 |
| 10. 目录/文件 Diff | 1200项/侧真实比较、800差异筛选、2200行文本、取消与预算 | 四种 sync 策略所有冲突组合，mirror/移废纸篓/部分失败、权限不足/同名/symlink/远端、真实文件覆盖确认 UI 和误点防护仍缺专门 E2E |
| 11. 玻璃/HUD/窗口管理 | settings typed notification、布局/夹层/输入 shield 原生 fixture，窗口尺寸模型，代码审计 AX | macOS13/14/15材质 fallback 与26+原生、深浅/Reduce Motion/多屏、真实 HDR/亮度/音量/播放提示、13种窗口操作和热键实际授权未 E2E |
| 12. 系统增强 | 模拟 Dock策略/输入源规则/对话框判定、BatteryGuard策略、默认文件夹处理器模拟/恢复、Release候选选择 | 真正 Dock非阻塞事件/对话框 AX、按应用 TIS 切换、连接 SMB/WebDAV/NFS/AFP/FTP（含取消/凭据）、登录自启、权限恢复、系统服务与媒体轻处理、实际更新/签名兼容未 E2E |
| 13. 未发布 Presence 配对 | 10项合成状态机/滞回/丢包/UUID重排/作用域owner/手锁策略测试、代码审计 | 真手机/手表 BLE广播、RSSI抗抖、多设备、休眠醒来、真实锁屏唤醒安全、手动锁保护、权限与无网等设备级测试尚未执行；绝不能以模拟通过宣称可自动解锁 |

## 本次额外复核确定的高优先级问题（代码证据，尚未真实触发）

1. **P0 Agent Hub 数据备份覆盖、归集非事务**：`Services/AgentHubService.swift:547` `backupOrRemoveExisting` 始终使用 `<url>.bak`，存在即 `try? removeItem`。重复归集可以删除之前珍贵备份；若备份后创建链接失败，也没有自动恢复。应使用唯一 backup 命名、identity/冲突预检、原子化临时 link 发布/失败 rollback、持久变更报告；先在临时 home root fixture 验证，不使用真实文件。MCP同名冲突/无效 JSON 也应显式表明。
2. **P0 网络连接凭据与取消竞态**：`Services/NetworkServerService.swift:75/127–161` `canonicalDisplayString` 保留用户原始 URL，成功 `url.absoluteString` 进入 Recent、收藏也保存原字串，若包含 `user:password@` 可能进入普通偏好。旧挂载回调直接将 `activeRequestID=nil` 并调用 completion，cancel+A/B 快速重连可覆盖新请求状态/打开过期卷。分离持久显示地址和敏感凭据（默认不保存密码），为每个请求绑定 generation 与取消/迟回调策略，有可注入的 fake NetFS fixture。不要真实枚举或披露用户已有最近连接中的地址。
3. **P0 启动项真实结果与管理员部分失败**：`Services/StartupItemsScanner.swift:254–260` enable/bootstrap/load返回码部分忽略，`toggleSystemDaemonWithAdmin:715–725` 多命令包含 `|| true`，`trashProtectedItemsWithAdmin:729–744` 用 `;` 连接多条并 `mv -f`，最后状态可能掩盖前面失败且碰撞覆盖。不能单凭命令退出最后一次报告全部成功。按每项执行、重新读真实状态、独立 partial report、非覆盖移入废纸篓、identity校验。`runCommand:674` 两个 pipe 顺序等待且无超时，错误输出填满可能卡住，改并行 drain+deadline；管理员授权交互单独处理，不直接跑真实命令。
4. **P0 系统维护误删风险**：`Services/SystemMaintenanceService.swift:382–403` `plutil -lint` 返回任意非零（包括 runProcess 启动异常/超时/权限错误）都当作“损坏”直接移废纸篓。应明确区分已证实语法损坏 vs 无法验证，候选身份和读写安全确认，用户选中后执行；同样核对其它系统维护任务的失败/部分成功/超时语义。不要实测删除真实 Preferences。
5. **P1 媒体轻处理安全/资源**：`MediaQuickActionService.swift:344–420,641–659` 输出路径只检查 `fileExists` 再直接写，TOCTOU 和残缺输出风险（包括悬空symlink）；大图无 downsample 路径可全像素解码，真实大图/PDF内存未测。采用现有归档/文件传输的 staging+exclusive publish、identity、失败清理、像素/页数预算与单飞取消；可用生成的无价值测试图/PDF验证。
6. **P1 编译与兼容性**：SwiftPM构建不会编译 FinderSync、QuickLook、MarkdownQuickLook、ScreenSaver 和 C helper；完整签名 App 包、Universal arm64/x86_64 及旧macOS实际运行需要独立构建/测试。开发指南仍指向原 `Tests/run_benchmark.sh` 独立脚本，源文件列表需兼容当前依赖；不能用它的旧2MB可执行文件阈值衡量扩展后整个产品。

## 下一轮验证顺序

A. 先补上述 P0 数据保护与真实结果（fake服务、临时目录、无特权测试）；独立备份/回滚及真实系统副作用与批准操作拆开。
B. 完整 signed bundle smoke：启动最新构建、模块导航、键盘/快捷键/权限提示、冷/热多窗口/双屏、Reduce Motion，逐项截图/日志而不是只点开一次。实际涉及用户数据/系统设置/锁屏/风扇/进程终止等须在明确授权的隔离测试账户或安全装置验证。
C. 在独立测试目录/DB/本地模拟 server/Agent home 测全链路：真实文件操作四种同步组合、归档所有格式、媒体输出原子发布、剪贴板直接粘贴、暂存架跨应用拖入拖出与到期、不修改用户真文件。实际系统集成使用签名测试包，确认 helper/扩展/系统权限。
D. 做 30–60min 稳态和压力场景（show/hide/reopen、超大目录/大图/大文本/日志、100次导航/菜单逆转、取消/中断/失败/多屏）；按 CPU idle/activation、physical footprint/回落、GPU-presented FPS/P95、输入响应记录。

## 本次追加实际验证结果

- 新增 `AdditionalFunctionalCoverageTests`：算式优先级/拒绝非法输入、单位/时间戳/进制/UUID/密码生成、合成服务器 URL 协议校验（不连接服务器、不触碰真实剪贴板/历史），3项通过。
- 最新全仓 `swift test --skip-build`：**144项；132普通测试通过、12个明确 opt-in默认跳过、0失败**。那12项已在上一轮单独全部执行通过；合计144个测试定义均有通过记录。新增只读合成测试不代表这些模块真实系统链路通过。
- 独立临时源码副本以 `SIGNING_IDENTITY=- bash build_app.sh` 执行完整 native arm64 Release 打包通过，~11MiB App 包；包含主程序、FinderSync、Quick Look Code、Quick Look Markdown、Pet World Saver、Fan Helper，`codesign --verify --deep --strict` 通过。`vtool` 显示支持目标 macOS 13.0 / SDK 27.2。未启动此 ad-hoc包或改变TCC、未安装；旧安装版二进制仍为12月24日23:51:31。仅证明 native arm64可编译和临时签名结构有效，不能证明 x86_64、Developer ID 公证或真实扩展启用行为。
- 确认遗留 `Tests/run_benchmark.sh` **编译失败**：最先报告 `Models/FileItem.swift:38/45/51 cannot find 'FileIconCache' in scope`，脚本的显式源文件集合已落后。此为真实可复现工具链问题，未运行任何遗留性能场景，建议以包内 XCTest 统一基准替代或修正该入口。README/DEVELOPMENT 中的旧预算应同步更新。

## 2026-12-25 后续整改

本矩阵中的 P0/P1 源码问题为上轮发现记录。后续修复与实际回归证据见 `FUNCTIONAL_SAFETY_FIXES.md`：Agent Hub、NetworkServer、Startup、Maintenance、媒体轻处理、目录及单文件 Diff、旧基准脚本已完成针对性修改；没有将未实测的系统链路标记为通过。
