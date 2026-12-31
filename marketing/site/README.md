# Finder X 官网页面

以原生 Finder X 为视觉参考的交互式产品演示。React + Vite 静态资源；Cloudflare Worker 可提供 GitHub 统计与匿名访问计数。演示文件、桌面、剪贴板、进程及清理数据均为独立沙盒中的示例，不读取或修改访问者的真实文件及系统配置。

## 本地开发

```sh
npm ci
npm run dev
npm run build
npm test
npm run test:privacy
npm run preview
```

测试使用 Playwright；本机有 Google Chrome 时自动使用。其他平台可先执行 `npx playwright install chromium`，或设置 `CHROME_PATH`。测试覆盖十个交互流程、取消/撤销、双语、深浅色与移动端溢出。隐私回归需 Node.js 22.13+（内置 SQLite）及已构建的 dist，使用独立内存数据库和浏览器合成数据，不访问线上统计。

## Cloudflare

使用 Cloudflare Workers 静态资源（已提供 `wrangler.jsonc`）或 Pages：
- 项目根目录：`marketing/site`
- 构建命令：`npm run build`
- 输出目录：`dist`

静态演示可独立运行；Worker 提供统计与 Homebrew 下载跳转。

访问地图仅按国家/地区计数，任何经纬度都不会从请求中读取或从统计接口返回。部署修复后如 D1 仍有旧 `lat`、`lon` 列，可在确认新 Worker 已生效后单独执行以下维护语句，保留累计访问数与其他统计，不需要读取任何历史位置值：

```sql
UPDATE country_visits SET lat = NULL, lon = NULL
WHERE lat IS NOT NULL OR lon IS NOT NULL;
```

若旧列已移除则不执行。确认缓存的旧统计响应已失效；不回滚到读取请求坐标的旧 Worker。

## 视觉实现

原生 Finder X 的真实 AppKit 截图与源码作为界面基准（不是复刻其他产品的 UI）。工具栏、路径栏、Dock、浮层及确认框复用 [Liquid Glass UI](https://liquidglass.onemorethink.dev/docs) 的 WebGL2 组件与 MIT 源码；没有 WebGL2 时使用组件的透明材质回退。浏览器演示不是 macOS 原生 NSGlassEffectView。上游许可见 `public/licenses/liquid-glass-ui.txt`。

访问地图和国家列表中的旗帜使用本地打包的 [flag-icons](https://github.com/lipis/flag-icons)（MIT），许可见 public/licenses/flag-icons.txt。
