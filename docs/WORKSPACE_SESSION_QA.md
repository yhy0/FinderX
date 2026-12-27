# 工作区会话与真实入口验收边界

## 默认回归：真实 AppKit 控制器，隔离会话数据

`swift test --filter WorkspaceSessionEntryTests`

这组测试构造生产版 WorkspaceTabHost、QuadGrid、FilePane，不创建用户可见窗口，不向当前应用发键盘、鼠标或通知。使用独立 UserDefaults suite 和临时文件树，仅注入工作区会话储存及恢复路径根（产品默认仍为 standard defaults 和用户家目录）。FilePane 读取现有外观、浏览/排序偏好并使用进程内 DirectoryContents 缓存；测试不改变这些偏好、不执行文件删除、不启动权限申请或 AppDelegate 系统服务。

| Scenario ID | 实际验证 |
|---|---|
| workspace.session.lazy-preservation | 未挂载的恢复工作区保留四个目录及活跃 pane，另一工作区 pin 操作不会清空它；复制未打开工作区仍保留目录和 pane 布局；重新构造 host 可恢复。 |
| workspace.session.folder-entry | 实际 openFolderTab 入口、真实临时文件读取、FilePane 选择结果；相同目录不重复创建、更新选中项、pin 保护、关闭后恢复到工作区、最后工作区保护。 |
| workspace.session.invalid-restore | 错误目录、未知 active UUID、重复 UUID、损坏 JSON；实际菜单选择与关闭入口、保留一个安全工作区、可重新持久化。 |

既有缺陷：未加载的工作区 `panes.isEmpty`，之前保存会把其 panePaths 写为 nil、activePaneIndex 写为 0。保存其他 tab 或复制恢复但未打开的工作区都可能丢失会话。修复保留 lazy 初始路径与 clamp 后 active pane，并拒绝重复 ID。目录已失效仍使用既有的默认目录恢复策略；本轮不新增“失效目录”产品功能。

## Signed app smoke：仅专用可丢弃 GUI VM，显式 opt-in

完整 `AppDelegate.applicationDidFinishLaunching` 会启动文件暂存监听、全局快捷键、输入/设备感知、原生 Dock 兼容路由、电池与风扇策略、更新及权限检查。不能假设修改 HOME 或隔离一份 UserDefaults 就能隔离这些系统作用。正常用户 Mac 上禁止执行实际 AppDelegate 启动测试。

`Tests/NativeQA/signed-app-smoke.sh` 是有明确拒绝保护的可重复签名包入口烟测。**不在当前工作机运行**。使用可丢弃虚拟机、独立用户 finderxqa、登录其 GUI 会话、无个人数据、无现有 FinderX 进程：

1. 在测试 VM 内创建标记 `printf 'FinderX disposable QA VM\n' > ~/.finderx-disposable-qa-vm`。
2. 把要验收的已签名版放到专用 `~/FinderX-QA/Finder X.app`，不替换已安装版。
3. 执行 `FINDERX_QA_DISPOSABLE_VM=1 Tests/NativeQA/signed-app-smoke.sh "$HOME/FinderX-QA/Finder X.app"`。
4. 验证签名，然后经 NSWorkspace 正常入口打开指定 bundle；检查其实际 PID、finished launching、基本可见窗口与正常退出。退出超时不强杀；不授予任何权限、不自动点击或关闭系统确认。若 VM 检测信号不存在，保守拒绝，不绕过保护。仅窗口存在是启动烟测，不证明窗口内所有功能、帮助面板或 onboarding 状态均正确。

权限拒绝/撤销、恢复、安装升级、崩溃恢复、睡眠唤醒、FileSync extension 注册、真实硬件和多个物理屏幕仍需独立、可复验的 release 环境用例；签名烟测不声明这些已通过。本轮只验证脚本拒绝普通用户的保护及 Swift helper typecheck，未实际在专用 VM 执行 signed app smoke。

## 从公开 0.6.9 升级：权限连续性独立验收

公开 [0.6.9 发布运行](https://github.com/yhy0/FinderX/actions/runs/51293131583) 明确记录发布签名未配置，因此安装包使用 ad-hoc 签名。已只读下载真实 universal ZIP、检查 `SHA256SUMS.txt` 与 updater manifest 中 ZIP 的 SHA-256 一致、解压到临时目录并执行 `codesign --verify --deep --strict`，未启动或安装。公开包为 arm64+x86_64、bundle ID `com.local.FinderX`，designated requirement 为两个架构的 cdhash；目前本地质量 bundle 为相同 bundle ID、arm64、持久化本地证书签名，其 requirement 为 identifier+证书。用旧包的原始 requirement 对两份 bundle 实际执行 `codesign --verify -R "=<旧 requirement>"`：旧包通过（0），本地质量包未匹配（3）。这证明签名身份不连续，不证明 macOS 一定会撤销某项授权；相同证书的本机替换测试不能替代公开版升级。

针对最终公开候选 universal 包，在专用 disposable GUI VM（每种受支持 OS 单列结果）执行：

- 旧包：核对实际下载资产、版本、架构、摘要、`codesign -d -r- --verbose=4` 与 TeamIdentifier。通过正常 macOS 权限界面由测试员授权辅助功能（不注入 TCC 数据，不预先授权候选）。选取两个隔离测试窗口和普通桌面，用真实 Dock 点击验证跨桌面归属/焦点；记录界面权限状态、窗口/进程 ID、切换前后 Space ID 与结果。其他权限按功能需要逐项测，不能由 Accessibility 推断全部。
- 正常升级：保持相同用户与应用路径，通过真实更新流程替换为候选包，保存两个包的 designated requirement 和验证退出码。首先不修改授权，实际点击对应 Dock 条目；记录权限是否继续有效、有无提示、错误/降级路径是否可理解、是否意外切换桌面。保持旧版工作区/偏好数据与测试文件哈希的独立检查，不以数据保留推断权限保留。
- 权限恢复：如失效，测试员在系统正常授权界面操作；取消/拒绝不得触发未经授权的动作或反复打断工作，重新授权后重复真实 Dock 点击，验证恢复、重启后的状态及是否有必要一次性提示。重复需要的音乐播放器与原生全屏全局条目场景。若权限原本保留，从实验 VM 快照构造一次明确拒绝/撤销来测恢复；不对正常用户 Mac 执行权限清理或更改。
- 正式候选：若仍为 ad-hoc，新的构建可能有新 cdhash；若切换为 Developer ID 签名，也必须按实际下载包身份首次升级验证。记录“状态持久化”“授权原样保留”“授权中断可恢复”三项独立结论。尚未在专用 GUI VM 实测授权连续性或重授权，下一发布验收不得将本机同证书重启当作通过。
