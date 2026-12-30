# Finder X

[English](README.md) | **简体中文** | [官网交互体验](https://finderx.fireline.fun/)

**免费开源的 macOS 原生多分区文件管理器，集成常用效率工具。使用 Swift + AppKit 开发，不依赖 Electron。**

[![Version v0.7.3](https://img.shields.io/badge/version-v0.7.3-blue.svg)](https://github.com/yhy0/FinderX/releases/latest) [![GitHub Downloads](https://img.shields.io/github/downloads/yhy0/FinderX/total?label=downloads&color=brightgreen)](https://github.com/yhy0/FinderX/releases) [![GitHub Stars](https://img.shields.io/github/stars/yhy0/FinderX?style=flat&label=stars&color=yellow)](https://github.com/yhy0/FinderX/stargazers) [![License: GPL-3.0](https://img.shields.io/badge/license-GPL--3.0-green.svg)](LICENSE) ![macOS 13+](https://img.shields.io/badge/macOS-13%2B-lightgrey.svg) [![Support on Ko-fi](https://img.shields.io/badge/Ko--fi-Support-FF5E5B.svg)](https://ko-fi.com/yhy00)

![Finder X 多分区工作区预览](Resources/Preview.png)

## 核心功能

- **多分区工作区**：支持 2、3、4 分区和持久化标签页，与访达同步收藏和标签，支持批量重命名（`F2`）及增强 Quick Look（`Space`）。
- **剪贴板历史（`⌘⇧V`）**：搜索文本、图片（含 OCR 文字识别）、文件和色值，可收藏常用内容。
- **文件暂存架（`⌥⇧S`）与增强聚焦（`⌥ Space`）**：跨应用暂存文件，搜索整台 Mac，执行快捷命令。
- **空间分析与垃圾清理**：查找大文件、清理缓存，彻底卸载应用及残留文件。
- **目录对比与同步**：对比文件夹和文件，预览冲突并同步更改。
- **系统状态监控**：查看 CPU、内存、磁盘、网络、电池和进程，检测硬盘健康状况并控制风扇。
- **液态玻璃界面**：自适应深色和浅色模式，也支持毛玻璃和纯色外观。

**剪贴板历史（`⌘⇧V`）**

![Finder X 剪贴板历史抽屉](Resources/Preview-Clipboard.jpg)

<details open>
<summary>更多截图：空间清理与系统状态监控</summary>

**空间分析与垃圾清理**

![Finder X 垃圾清理](Resources/Preview-JunkCleaner.jpg)

**系统状态与硬件监控**

![Finder X 系统状态监控](Resources/Preview-SystemStatus.jpg)

</details>

<details open>
<summary>更多功能</summary>

- 创建、解压和预览 ZIP、7z、TAR 压缩包，按 `⌘K` 连接服务器。
- 访达右键菜单、灵动岛、自定义 Dock、窗口管理和桌面小组件。
- 管理 Claude Code、Codex、Cursor、Gemini 等 AI 智能体的配置、Skills 和 MCP 设置。
- 详见 [Spatial Dock](docs/SPATIAL_DOCK.md)、[聚焦索引](docs/SPOTLIGHT_INDEX_LAB.md)和[访达定位兼容性](docs/FINDER_REVEAL_COMPATIBILITY.md)文档。

</details>

## 安装

从 [GitHub Releases](https://github.com/yhy0/FinderX/releases/latest) 下载 DMG 或 ZIP（支持 Apple Silicon / Intel，macOS 13+），将 `Finder X.app` 放入「应用程序」。也可以使用 Homebrew 安装：

```bash
brew tap yhy0/finderx https://github.com/yhy0/FinderX
brew install --cask yhy0/finderx/finder-x
```

- 首次启动如被 macOS 拦截，请前往**系统设置 → 隐私与安全性**，选择**仍要打开**。
- 如果 Homebrew 7+ 提示 Tap 不受信任，请先执行 `brew trust --cask yhy0/finderx/finder-x`，再重新安装。

<details open>
<summary>使用 Homebrew 更新或卸载</summary>

更新前请先正常退出 Finder X：

```bash
brew update
brew upgrade --cask yhy0/finderx/finder-x
```

卸载（如果启用了[访达定位兼容性](docs/FINDER_REVEAL_COMPATIBILITY.md)，请先关闭该功能）：

```bash
brew uninstall --cask yhy0/finderx/finder-x
```

</details>

## 从源码编译

```bash
chmod +x build_app.sh
./build_app.sh
open "Finder X.app"
```

编译要求、代码签名和测试说明见[开发指南](DEVELOPMENT.md)。

## 安全与隐私

Finder X 在本地运行，无广告、无分析遥测；系统权限仅按需申请。如需私密报告安全漏洞，请参阅[安全策略](SECURITY.md)。

## 支持 Finder X

Finder X 免费使用，无广告、无订阅。如果它对你有帮助，欢迎[☕ 在 Ko-fi 请我喝杯咖啡](https://ko-fi.com/yhy00)，或扫描下方二维码。

<table>
  <tr>
    <td align="center"><img src="Resources/Support/wechat_sponsor.jpg" width="200" alt="微信赞赏码" /><br /><sub><b>微信赞赏码</b></sub></td>
    <td align="center"><img src="Resources/Support/alipay_sponsor.jpg" width="200" alt="支付宝赞赏码" /><br /><sub><b>支付宝赞赏码</b></sub></td>
  </tr>
</table>

赞助完全自愿，不影响任何功能使用。

## 开源协议

当前版本采用 [GPL-3.0](LICENSE) 协议；v0.6.9 及此前已发布版本沿用 MIT 协议。**Finder X** 名称、应用图标和品牌标识不包含在代码开源授权范围内，重新打包或分发时使用需获得许可。如需商业闭源授权或企业定制合作，请联系开发者。

## Star 历史

<a href="https://star-history.com/#yhy0/FinderX&Date">
 <picture>
   <source media="(prefers-color-scheme: dark)" srcset="https://api.star-history.com/svg?repos=yhy0%2Ffinderx&type=Date&theme=dark" />
   <source media="(prefers-color-scheme: light)" srcset="https://api.star-history.com/svg?repos=yhy0%2Ffinderx&type=Date" />
   <img alt="Star 历史曲线" src="https://api.star-history.com/svg?repos=yhy0%2Ffinderx&type=Date" />
 </picture>
</a>
