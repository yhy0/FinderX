# 「在访达中显示」兼容性（macOS）

2026-12-25：用户报告企业微信文件菜单「在访达中显示」无法成功。问题发生时系统 `NSFileViewer` 全局偏好为 Finder X，已安装 App 正常运行。企业微信二进制签名声明 App Sandbox（无自定义 Apple Events 目标授权）。没有读实际消息或业务文件。

## 独立合成复现

使用同名唯一的临时目录和中文示例文件，仅调用系统公开 NSWorkspace API，比较 Finder X / Finder 的窗口数量并核对合成窗口标题：

| 发送方 | API / 数据 | 全局接管打开 Finder X 时 |
| --- | --- | --- |
| 普通 Swift 进程 | activateFileViewerSelecting，临时文件 | Finder X 新建正确目录窗口 |
| 普通 Swift 进程 | selectFile(_:inFileViewerRootedAtPath:) | true，Finder X 新建正确目录窗口 |
| App Sandbox 签名合成发送端 | activateFileViewerSelecting，自己的 sandbox 临时文件 | 无新窗口 |
| App Sandbox 签名合成发送端 | selectFile(_:inFileViewerRootedAtPath:) | false，无新窗口 |
| 普通 Swift 进程 | 同一 sandbox 测试文件 URL | Finder X 新建正确目录窗口 |
| App Sandbox 签名合成发送端 | 仅设置发送端自己的 NSFileViewer 为系统 Finder，再调用 selectFile | false；全局设置仍是 Finder X |

这证明路径本身及 Finder X 普通接收链路可用，沙盒发送端在全局重定向时出现失败。该实验没有获取企业微信的实际 AppleEvent、消息或文件，不能声称逐个三方 App 均复现。Apple 的 [NSWorkspace.activateFileViewerSelecting](https://developer.apple.com/documentation/appkit/nsworkspace/activatefileviewerselecting(_:)) 和 [selectFile](https://developer.apple.com/documentation/appkit/nsworkspace/selectfile(_:infileviewerrootedatpath:)) 文档承诺原生 Finder 行为；全局偏好重定向并非受支持的通用替代 API。不能在 Finder X 接收端修复未送达的请求，也不应修改第三方 App 沙盒、TCC 权限、签名或关闭 SIP。

## 初版修复策略（后续由自动兼容模式替代全局接管）

- 不新增偏好开关、不默认强制接管。既有接管标明实验性，开启时明确确认兼容性风险，设置状态提示沙盒限制。
- 「恢复原生访达」是条件显示的恢复动作，仅清除非原生全局 NSFileViewer 关联并回读验证，不更改文件夹关联；恢复原生与恢复之前的第三方 viewer 是不同操作。兼容性恢复不误回到另一个第三方文件管理器。
- 保留 Finder X 自有文件管理、外部 URL scheme、FinderSync 扩展、服务及兼容 App 的 reveal 路径。
- 自动回归在隔离关联 fixture 验证原生恢复、已有第三方覆盖、写入失败与幂等性，并运行中英文设置布局验证。

当前真实系统关联仅按用户确认执行，测试时不接触用户实际文件。合成测试窗口已按唯一标题关闭。

验证：`ReleaseAndHandlerTests` 10 项、`SettingsLayoutTests` 6 项全部通过；完整回归共 257 项定义，242 普通通过、15 opt-in 跳过、零失败；Release 编译通过（103.39s）。未替换已安装的 App、未提交或推送；下述系统验证在用户确认原生恢复后进行。

## 追加实测：按调用 App 分流（用户已确认恢复原生全局关联）

2026-12-25 15:59–16:02，系统全局 `NSFileViewer` 已清除，CFPreferences 回读为 nil，文件夹关联及其他设置未改动。使用两个独立的签名合成 sender App 验证：

| 条件 | `selectFile` | `activateFileViewerSelecting` |
| --- | --- | --- |
| 全局原生，沙盒 sender，无本地覆盖 | true，原生 Finder | 原生 Finder |
| 全局原生，非沙盒 sender，启动前仅在自身偏好域设置 `NSFileViewer = com.local.FinderX` | true，Finder X | Finder X |
| 全局原生，非沙盒 sender，进程首次调用后由外部写入自身偏好域 | true，但仍为原生 Finder | 未测试 |
| 同一运行中 sender，外部删除该偏好 | true，仍为原生 Finder | 未测试 |

上述结果均通过唯一合成窗口标题区分实际接收者，而非只依赖 API 返回值。运行中 sender 的 `UserDefaults` 已经读到新值，`selectFile` 仍沿用初次定位的目标，说明至少该调用链会缓存定位处理器。因此按调用 App 分流有技术可行性，但并非动态无缝：每 App 偏好须在其首次调用前设置，已缓存的进程可能需要重启。全局键应始终保持原生；不应根据前台 App 频繁切换全局键。

独立签名读取原型利用 `SecStaticCodeCreateWithPath` / `SecCodeCopySigningInformation` 获取签名标识及 `com.apple.security.app-sandbox` entitlement，两类合成 sender 均正确分类。签名 entitlement 是保守分类依据而非运行时沙盒状态的绝对证明，非正经前台 App、未知/无有效签名、宽泛标识和 helper 必须保持原生；不能覆盖另一应用已经明确设置的处理器。若产品采用按 App 配置，需明确告知其会写入各自偏好域、可能在下次启动才生效；仅记录和回滚 Finder X 自己写入且未被他人修改的键，不重启第三方 App、不注入或拦截系统事件、不扩大权限。

以上只改动 QA sender 的自身偏好，验证后已删除 QA 配置、关闭 8 个合成窗口并清理合成示例文件；真实第三方 App 未被修改。当前 Finder 原生全局关联保持生效。

## 最终实现：自动兼容定位（2026-12-25）

用户确认接受按应用自动分流及启停后部分应用需要重新启动的限制。原「在访达中显示」开关改为自动兼容定位，不新增设置项。旧版本若全局键仍由 Finder X 接管，启动时只清除自己的旧全局值，不自动替旧用户开启写第三方 App 偏好的新模式；其他文件管理器设置不被自动覆盖。启用前检查原生全局关联；若检测到其他全局处理器，停止自动配置、撤销自己的应用关联并提示恢复。

- 应用启动/激活事件驱动，无定时轮询、无常驻扫描；只考虑普通前台应用与历史已管理的应用。后台核验签名和签名标识，跳过 Apple/系统、沙盒、继承沙盒、未知、嵌套 helper、多个安装路径共用 bundle ID 等不明确的应用。未访问未运行的普通应用目录。首次观察可能晚于 App 读取定位偏好，故下一次自然启动生效；不主动重启用户应用。
- 只在应用 `currentUser/anyHost` 私有偏好域的 `NSFileViewer` 缺省，且没有 host/system/强制策略覆盖时才写入。Finder X 已存在但非本服务写入的关联也不认领。持久化所有权日志先于写入，回读验证；遇到外部更改或用户删除，放弃所有权且不重写。关闭、恢复原生、App 更新成非候选或全局冲突时，只清除本服务记账且值仍是 Finder X 的键；失败保留恢复日志，允许重试。CFPreferences 无原子比较交换，所以并发修改只能尽量以写入前再次回读防御，不能声称绝对没有竞态。卸载前先关闭此模式；已经缓存旧目标的进程启停后均可能需要重启。
- 签名不含 sandbox entitlement 只能保守认定候选，无法证明进程没有在运行时施加其他沙盒或私有约束。非公开的 `NSFileViewer` 定位路由可能随 macOS 更新改变，此功能不保证每个应用或其 helper 都兼容。原生默认始终保留，不拦截、绕过沙盒、改签名、改 TCC 或 SIP。

### 实现级端到端验证

直接编译生产 `SelectiveRevealRouting.swift`，以两个独立临时签名 App 和唯一 QA journal 测试，真实系统全局始终 nil、未修改任何实际第三方 App 偏好：

| 当前配置 | selectFile | activateFileViewerSelecting |
| --- | --- | --- |
| 非沙盒签名 App，自动签名识别为候选，生产服务写入自己的 App 偏好 | true；Finder X 正确合成窗口 | Finder X 正确合成窗口 |
| App Sandbox 签名 App，生产服务识别为不合格，保持偏好 nil | true；原生访达正确合成窗口 | 原生访达正确合成窗口 |
| 关闭兼容定位，生产服务撤销非沙盒 App 的关联 | 未重复执行（恢复前已验证） | 恢复后新的普通进程打开原生访达正确合成窗口 |

恢复后 journal 数量 0、两个 QA App 关联均 nil，已关闭 5 个合成窗口并删除其唯一合成文件/目录；真实全局原生关联仍 nil，未替换运行中的 Finder X。

额外以生产 `start()`、真实 `NSWorkspace` 启动通知、后台签名分类驱动合成 regular App 启动；为防止影响真实 App，测试 store 硬限制只允许两个唯一 QA 域。结果正确识别并只记录非沙盒 App 的关联，沙盒偏好 nil；关闭后 journal 空且两个 QA 域均 nil。

最终完整回归：266 项定义，251 项普通通过，15 项 opt-in 跳过，0 项失败；7 项自动兼容测试包括实际签名、重复 bundle ID、偏好作用域、已有设置保护、沙盒更新与全局冲突、所有权日志恢复、关闭失败重试；另验证旧全局关联迁移以及写入前所有权复核。Release 编译通过（99.18s），`git diff --check` 通过。设置布局仍覆盖中英文与多窗口宽度。
