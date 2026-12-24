# Finder X 开发指南

## macOS 版本与原生界面

最低运行版本为 macOS 13。用 Xcode 26 或更新版本的 macOS SDK 构建发布包，AppKit 才会自动启用新一代工具栏、侧栏和窗口样式。构建 SDK 和最低运行版本是两个独立参数，`build_app.sh` 用 `xcrun --show-sdk-path` 取得当前 SDK，并显式将部署目标设为 macOS 13。GitHub Release 工作流在 `macos-26` 上打包 arm64 和 x86_64。

```bash
UNIVERSAL=1 bash build_app.sh
lipo -info "Finder X.app/Contents/MacOS/FinderX"
xcrun vtool -show-build "Finder X.app/Contents/MacOS/FinderX"
```

`swift build` 可用于快速检查编译。验证原生外观时，启动 `build_app.sh` 产出的 App，并确认 `vtool` 显示 `minos 13.0` 和 26 或更新的 `sdk`。

- **系统组件。** 设置使用 `NSTabViewController` 的工具栏风格，归档使用 `NSWindow.beginSheet`、`NSPanel`、`NSOpenPanel`、`NSPopUpButton` 和 `NSProgressIndicator`。这些 API 可覆盖全部支持版本，系统负责窗口材质、控件交互和辅助功能外观。
- **运行时可用性。** 新增 API 前先核对 SDK 声明和系统版本。使用 `if #available(macOS 26, *)` 保护仅在新版系统上存在的调用，旧系统保留可用的原生布局和组件。
- **SDK 编译兼容。** 当源码也要在旧 SDK 下编译，引用旧 SDK 没有声明的类或属性时，单独使用 `#available` 仍会报错。对公开的 Objective-C AppKit API，可先用 `NSClassFromString` 查类，设置属性前再用 `responds(to:)` 检查 setter。`GlassSurfaceView` 用这条路径加载 `NSGlassEffectView`，失败时使用 `NSVisualEffectView`。`MainWindowController` 同样检查工作区延伸到侧栏下方的 split view 属性。运行时检查只包围新版行为，核心文件操作使用各版本共有的 API。
- **全屏与窗口。** 普通窗口用一块延伸到工具栏和侧栏下方的工作区材质。全屏依照窗口通知切换为窗口内底色，退出后恢复原有混合方式。检查明暗外观、高对比模式，以及窗口与全屏往返。

## 归档

设置中的「压缩」「解压」分别保存默认选项。右键弹窗以这些默认值初始化，本次在弹窗修改的选项只用于当前操作。启用「快速压缩」可在右键菜单直接使用压缩默认值，运行中仍可查看进度或取消。

归档弹窗使用原生文本框和 `NSOpenPanel`。目标路径可以直接输入或粘贴，相对路径以打开弹窗时建议的目录为基准。macOS 26+ 通过 `NSGlassEffectView.contentView` 包裹表单，下面的 `NSVisualEffectView` 采样窗体后面的内容。旧版系统用 `NSVisualEffectView` 的 sheet 材质。

- 压缩支持 ZIP、7z、TAR.GZ 和三个压缩级别。符合条件的单项 ZIP 使用系统 `ditto`，以保留 Apple 元数据。批量、带过滤条件的 ZIP，以及 7z 和 TAR.GZ 使用系统 `/usr/bin/tar`。
- 压缩默认遵循目录和子目录的 `.gitignore`，也会检查所选子目录在工作树内的上级规则。匹配使用独立 Git 目录的 `git check-ignore --no-index`，可覆盖已跟踪但被规则忽略的文件。此选项会排除 `.git`；发现规则时需要系统开发工具或 Homebrew 的 Git。归档只读取检查后的文件清单，应用不会改动源工作树的 Git 状态。
- 解压支持 ZIP、7z、TAR、TAR.GZ、TAR.BZ2、TAR.XZ 及其常见短扩展名。每个归档解压到一个独立文件夹。系统 tar 使用默认路径限制，文件先写入临时目录，成功后发布。
- 取消或失败会清理临时结果。生成后的同名文件使用编号区分，源项目默认保留。启用移入废纸篓时，归档成功之后才执行，并遵循应用的废纸篓确认设置。
- 本地验证覆盖单选、多选、非 ASCII 文件名、源符号链接、同名输出、过滤、取消、损坏的归档和选择其他保存目录。在 macOS 13–15 确认原生弹窗与回退材质，在 macOS 26 或更新版本确认工具栏分组和原生外观。

参考 [Apple 的 AppKit 新设计说明](https://developer.apple.com/videos/play/wwdc2025/310/) 和 [NSWindow 原生 Sheet API](https://developer.apple.com/documentation/appkit/nswindow/beginsheet%28_%3Acompletionhandler%3A%29)。

## GitHub 发布与更新

推送 `vX.Y.Z` 标签会生成 ZIP、DMG、SHA-256 清单和 `FinderX-update.json`。更新清单里的版本、说明与 GitHub Release 共用一份生成的日志。应用优先读取最新发布的清单。旧发布可从 GitHub Releases API 读取，匿名 API 限流时从最新发布页面识别版本，并通过发布订阅源读取日志。

应用启动和运行期间会检查稳定版本，也可从「关于」手动检查。有新版本时打开 GitHub 的 DMG 或 ZIP 下载地址。GitHub Release 同时提供 `SHA256SUMS.txt`。发布工作流先执行 `swift test`，测试通过再打包。

### 更新时保留系统权限

macOS 会用代码签名的指定要求识别更新前后的应用。临时签名的指定要求绑定构建哈希。替换临时签名包后，即使安装路径和 Bundle ID 相同，也可能需要重新授权。

`build_app.sh` 固定使用 Bundle ID `com.local.FinderX`，并按 `SIGNING_IDENTITY` 环境变量 → `Developer ID Application` → `FinderX Local Dev` → 本机自签代码签名证书 → `Apple Development` → 临时签名（`-`）的顺序自动选择签名身份。本地开发推荐在「钥匙串访问 → 证书助理 → 创建证书」中创建自签「代码签名」证书（名称任意，长期有效且不受 7 天个人开发证书过期限制），也可显式指定：`SIGNING_IDENTITY="你的证书名" bash build_app.sh`。遇到无法读取的工作目录时，分区显示系统返回的错误，并提供原生文件夹选择器。用 `codesign -d -r - "Finder X.app"` 可以对照各版的指定要求。

发布工作流在配置以下 GitHub Actions 机密和变量后使用 Developer ID 签名，提交应用和 DMG 公证，并在生成 ZIP、校验和及更新清单之前装订票据。未配置时保留临时签名构建（应用内置 ad-hoc 升级权限检测，会在更新后自动引导一键清理旧 TCC 缓存并前往设置）。只配置其中一部分时，工作流会提示缺少的项。

- 机密 `APPLE_DEVELOPER_ID_CERTIFICATE_P12`（Developer ID Application 证书及私钥的 Base64 编码 P12）、`APPLE_DEVELOPER_ID_CERTIFICATE_PASSWORD`、`APPLE_NOTARY_ID`、`APPLE_NOTARY_APP_PASSWORD`。
- 变量 `APPLE_DEVELOPER_ID_APPLICATION`（完整签名身份）和 `APPLE_TEAM_ID`。
- 本地指定证书签名可用 `SIGNING_IDENTITY="你的证书名" bash build_app.sh`（正式分发可用 `Developer ID Application: …` 并配合 `notarytool` 提交公证）。

「系统」设置可以分别更改「在访达中显示」与普通文件夹打开的系统关联。Finder X 安装到应用程序目录后，可在访达选中文件或文件夹，再通过「服务 → 在 Finder X 中打开」进入工作区。这个入口同样适用于 macOS 拒绝更改文件夹关联的机器。

参考 [Apple 代码签名指定要求说明](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements/)。

## 空格预览和回归测试

文件分区和聚焦搜索共同使用 `FilePreviewController`。单个受支持的 UTF-8 源文件在只读 AppKit 文本视图中高亮，源码首段读取上限为 256 KiB，继续加载有 2 MiB 累计预览预算（Markdown/JSONL 渲染预算 1 MiB；JSONL 另有累计 4000 行保护）。其他类型和多选交给系统 Quick Look。单个 HTML 文件默认在 WebKit 显示网页，也可切换到源码或在默认浏览器中打开。网页预览允许读取同目录中的资源，并关闭页面脚本和远程内容加载。

`markdown-it` 15.0.3 随应用和扩展打包。Markdown 默认显示离线排版结果，支持表格、本地图片和高亮代码块。原始 HTML 按文本显示，网页视图使用与 HTML 预览相同的脚本和远程内容限制。

`build_app.sh` 将 Finder X Code Preview 和 Finder X Markdown Preview 签名并嵌入应用包。源码扩展复用应用的 AppKit 文本视图；Markdown 扩展把排版好的 HTML 交给系统 Quick Look 显示。两个扩展都按声明的内容类型处理文件。验证时在原生访达选中文件并按空格。系统会在声明了相同类型的多个扩展间选择提供者。

内置代码高亮资源来自 [@highlightjs/cdn-assets 11.11.1](https://www.npmjs.com/package/@highlightjs/cdn-assets/v/11.11.1)。JavaScriptCore 执行打包的规则，源文件作为文本传入。资源和 BSD-3-Clause 许可证随应用分发，运行时从本地读取。

`swift test` 执行 `Tests/RegressionTests` 中的回归测试。签名、默认文件夹处理器和目录权限涉及系统状态，自动测试只修改临时目录中的仿真偏好。基准用 `bash Tests/run_benchmark.sh` 单独运行（实际 FinderX SwiftPM 模块、合成临时文件，不接触用户目录；`--full` 额外运行原生界面性能 fixture，默认只报告时间预算而不因机器差异误报失败）。
