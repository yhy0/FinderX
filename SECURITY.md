# Security Policy / 安全策略

## Supported Versions / 支持的版本

| Version | Supported |
| ------- | --------- |
| 0.7.x   | ✅ Yes    |
| < 0.7.0 | ❌ No     |

Only the latest minor release series (`0.7.x`) receives security fixes. Please upgrade to the latest version from [GitHub Releases](https://github.com/yhy0/FinderX/releases/latest) or Homebrew.

仅最新次版本系列（`0.7.x`）持续接收安全修复，建议通过 [GitHub Releases](https://github.com/yhy0/FinderX/releases/latest) 或 Homebrew 升级到最新版本。

## Reporting a Vulnerability / 报告安全漏洞

Please **do not** report security vulnerabilities through public GitHub Issues or Discussions.

Instead, please report them privately via one of the following channels:

1. **GitHub Security Advisories** (preferred): Open a private vulnerability report under the repository's **Security → Advisories** tab.
2. **Email**: Send details to `yhy0sec@gmail.com` with the subject `[Finder X Security] <brief summary>`.

Please include:
- Finder X version and macOS version (Apple Silicon / Intel)
- Clear reproduction steps or a minimal proof of concept
- Potential impact and any suggested remediation

We aim to acknowledge receipt within **72 hours** and will coordinate a fix and responsible disclosure timeline with you.

请**不要**在公开的 GitHub Issue 或讨论区披露安全漏洞，可通过以下私密渠道反馈：
1. **GitHub Security Advisories（推荐）**：在仓库 **Security → Advisories** 中提交私密漏洞报告。
2. **邮件**：发送至 `yhy0sec@gmail.com`，标题注明 `[Finder X Security] <简要说明>`。

我们通常会在 **72 小时内** 确认收到，并与报告者协同修复和披露。

## Privacy & Permissions Boundary / 隐私与权限边界

- **100% Local Execution**：Finder X runs entirely locally on your Mac with no ads, no analytics telemetry, and no background cloud uploads of your files or clipboard history.
- **On-Demand macOS Permissions**：Core features (multi-pane workspace, space analyzer, clipboard history, enhanced Spotlight) work out of the box. Optional enhancements (Finder context menu, Dock, window management, input heatmap) request macOS Accessibility, Input Monitoring, or Full Disk Access only when you choose to enable them.
- **Official Distribution**：Download builds only from [GitHub Releases](https://github.com/yhy0/FinderX/releases), the official Homebrew tap (`yhy0/finderx`), or compile directly from source with `./build_app.sh`.
