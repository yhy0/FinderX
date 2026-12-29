# Finder X 官网页面

以原生 Finder X 为视觉参考的交互式产品演示。React + Vite，全部为静态资源，无后端。演示文件、桌面、剪贴板、进程及清理数据均为独立沙盒中的示例，不读取或修改访问者的真实文件及系统配置。

## 本地开发

```sh
npm ci
npm run dev
npm run build
npm test
npm run preview
```

测试使用 Playwright；本机有 Google Chrome 时自动使用。其他平台可先执行 `npx playwright install chromium`，或设置 `CHROME_PATH`。测试覆盖十个交互流程、取消/撤销、双语、深浅色与移动端溢出。

## Cloudflare

使用 Cloudflare Workers 静态资源（已提供 `wrangler.jsonc`）或 Pages：
- 项目根目录：`marketing/site`
- 构建命令：`npm run build`
- 输出目录：`dist`

无需服务端运行时或 API。下载按钮指向 GitHub Releases 最新版本。

## 视觉实现

原生 Finder X 的真实 AppKit 截图与源码作为界面基准（不是复刻其他产品的 UI）。工具栏、路径栏、Dock、浮层及确认框复用 [Liquid Glass UI](https://liquidglass.onemorethink.dev/docs) 的 WebGL2 组件与 MIT 源码；没有 WebGL2 时使用组件的透明材质回退。浏览器演示不是 macOS 原生 NSGlassEffectView。上游许可见 `public/licenses/liquid-glass-ui.txt`。
