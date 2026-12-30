// Bilingual (EN / ZH) structured data for Finder X SEO landing pages.
// Competitor details come from each product's official site / App Store listing (checked 2026-12-30).

export const REPO_URL = 'https://github.com/yhy0/FinderX'
export const RELEASE_URL = 'https://github.com/yhy0/FinderX/releases/latest'
export const BREW_CMD =
  'brew tap yhy0/finderx https://github.com/yhy0/FinderX\nbrew install --cask yhy0/finderx/finder-x'

export const GUIDE_LINKS = [
  {
    slug: 'alternatives',
    href: '/alternatives',
    en: 'Finder X vs QSpace, Path Finder & ForkLift',
    zh: '对比 QSpace / Path Finder / ForkLift',
    shortEn: 'Alternatives',
    shortZh: '竞品对比',
    descEn: 'Free, GPL-3.0 open-source comparison against QSpace, Path Finder, ForkLift 4, Commander One and macOS Finder.',
    descZh: '全面对比 Finder X 与 QSpace、Path Finder、ForkLift 4、Commander One 及原生访达。',
  },
  {
    slug: 'clipboard-manager',
    href: '/clipboard-manager',
    en: 'Native macOS Clipboard Manager with OCR',
    zh: 'macOS 原生剪贴板历史与 OCR 搜索',
    shortEn: 'Clipboard Manager',
    shortZh: '剪贴板历史',
    descEn: 'Press ⌘⇧V for local-only text, image, file and color history with Apple Vision OCR search.',
    descZh: '⌘⇧V 呼出本地剪贴板历史，支持文本、图片 OCR 搜索、文件、颜色与置顶收藏。',
  },
  {
    slug: 'dual-pane-finder',
    href: '/dual-pane-finder',
    en: 'Multi-Pane macOS File Manager (2/3/4 Panes)',
    zh: 'macOS 原生多分区文件管理器',
    shortEn: 'Multi-Pane Finder',
    shortZh: '多分区文件管理',
    descEn: '2, 3, or 4 side-by-side panes, persistent tabs, batch rename (F2), File Shelf (⌥⇧S) and Folder Diff.',
    descZh: '2/3/4 分区工作区、持久化标签页、批量重命名（F2）、暂存架（⌥⇧S）与目录同步。',
  },
]

export const ALTERNATIVES_TABLE = {
  columns: [
    { id: 'finderx', en: 'Finder X', zh: 'Finder X' },
    { id: 'qspace', en: 'QSpace', zh: 'QSpace' },
    { id: 'pathfinder', en: 'Path Finder', zh: 'Path Finder' },
    { id: 'forklift', en: 'ForkLift 4', zh: 'ForkLift 4' },
    { id: 'commander', en: 'Commander One', zh: 'Commander One' },
    { id: 'finder', en: 'macOS Finder', zh: 'macOS 访达' },
  ],
  rows: [
    {
      en: 'Price & license',
      zh: '价格与许可',
      cells: [
        ['Free & GPL-3.0 open source, no subscription', 'GPL-3.0 开源免费，无广告无订阅'],
        ['Paid (Mac App Store; extra extensions via IAP)', '付费购买，部分扩展需内购'],
        ['Paid subscription (yearly or monthly)', '付费订阅制'],
        ['Paid license (incl. 1 or 2 years of updates)', '付费买断（含 1 年或 2 年更新）'],
        ['Free basic edition; paid PRO Pack', '基础版免费，PRO Pack 付费'],
        ['Included with macOS, closed source', 'macOS 自带，免费闭源'],
      ],
    },
    {
      en: 'Architecture',
      zh: '底层架构',
      cells: [
        ['Native Swift + AppKit, zero Electron', '纯原生 Swift + AppKit，零 Electron'],
        ['Native macOS app (closed source)', '原生 macOS 应用（闭源）'],
        ['Native macOS app (closed source)', '原生 macOS 应用（闭源）'],
        ['Native macOS app (closed source)', '原生 macOS 应用（闭源）'],
        ['Native macOS app (closed source)', '原生 macOS 应用（闭源）'],
        ['Native Apple system app', '系统原生组件'],
      ],
    },
    {
      en: 'Multi-pane workspaces',
      zh: '多分区工作区',
      cells: [
        ['2, 3, or 4 panes with saved workspace tabs', '2 / 3 / 4 分区 + 多工作区标签页'],
        ['Multi-pane (12 layouts listed)', '多窗格（官方列出 12 种布局）'],
        ['Dual pane + customizable modules', '双栏 + 可定制功能模块'],
        ['Dual pane', '双栏'],
        ['Dual pane', '双栏'],
        ['Single pane + tabs / column view', '单窗格 + 标签页 / 分栏视图'],
      ],
    },
    {
      en: 'Built-in clipboard manager + OCR',
      zh: '内置剪贴板历史与 OCR',
      cells: [
        ['Yes — ⌘⇧V drawer, local SQLite, Vision OCR', '内置（⌘⇧V 抽屉，本地 SQLite + Vision OCR）'],
        ['Not built in', '未内置'],
        ['Not built in', '未内置'],
        ['Not built in', '未内置'],
        ['Not built in', '未内置'],
        ['No', '无'],
      ],
    },
    {
      en: 'Junk cleaner & app uninstaller',
      zh: '磁盘清理与应用彻底卸载',
      cells: [
        ['Built-in Treemap analyzer, cleaner & uninstaller', '内置 Treemap 空间分析、垃圾清理与彻底卸载'],
        ['Not built in', '未内置'],
        ['Not built in', '未内置'],
        ['Built-in App Deleter', '内置应用卸载（App Deleter）'],
        ['Not built in', '未内置'],
        ['Basic Storage in System Settings', '仅系统设置储存空间管理'],
      ],
    },
    {
      en: 'File shelf & Folder Diff',
      zh: '文件暂存架与目录对比',
      cells: [
        ['Both built in (Shelf ⌥⇧S, Folder Diff & Sync)', '两者均内置（暂存架 ⌥⇧S、目录对比与同步）'],
        ['Stash Shelf is an optional paid IAP', '暂存架为可选付费内购扩展'],
        ['Drop Stack & Folder Sync included', '支持暂存堆叠与目录同步'],
        ['Folder Sync included; no floating shelf', '支持目录同步，无悬浮暂存架'],
        ['No built-in floating shelf', '无内置悬浮暂存架'],
        ['Neither', '均无'],
      ],
    },
    {
      en: 'System telemetry & Dock',
      zh: '系统状态监控与 Spatial Dock',
      cells: [
        ['Built-in CPU/RAM/GPU/port HUD & Spatial Dock', '内置 CPU/内存/端口监控 HUD 与 Spatial Dock'],
        ['Not built in', '未内置'],
        ['Process viewer module', '内置进程查看模块'],
        ['Not built in', '未内置'],
        ['Process viewer in PRO Pack', 'PRO 版含进程查看'],
        ['Separate Activity Monitor app', '需另开活动监视器'],
      ],
    },
    {
      en: 'System requirements',
      zh: '系统要求',
      cells: [
        ['macOS 13+ (Apple Silicon & Intel)', 'macOS 13+（Apple Silicon 与 Intel）'],
        ['macOS 10.15+', 'macOS 10.15+'],
        ['macOS 12+', 'macOS 12+'],
        ['macOS 14.6+ (v4.4+)', 'macOS 14.6+（4.4 起）'],
        ['macOS 10.13+', 'macOS 10.13+'],
        ['Bundled with macOS', '随 macOS 提供'],
      ],
    },
  ],
}

export const PAGES = {
  alternatives: {
    slug: 'alternatives',
    canonical: 'https://finderx.fireline.fun/alternatives',
    kickerEn: 'Finder Alternatives',
    kickerZh: '访达替代方案对比',
    h1En: 'Finder X vs QSpace, Path Finder, ForkLift & macOS Finder',
    h1Zh: 'Finder X 对比 QSpace、Path Finder、ForkLift 与 macOS 访达',
    leadEn:
      'Looking for a free, open-source QSpace or Path Finder alternative on macOS? Finder X is built natively in Swift + AppKit with 2/3/4-pane workspaces, built-in clipboard history with OCR, disk space analysis, File Shelf, and zero Electron overhead.',
    leadZh:
      '正在寻找免费开源的 QSpace、Path Finder 或 ForkLift 替代品？Finder X 使用纯原生 Swift + AppKit 打造，在一款应用内提供 2/3/4 分区工作区、OCR 剪贴板历史、磁盘空间清理与文件暂存架，GPL-3.0 开源免费，无订阅无广告。',
    heroImage: '/assets/preview-workspace.jpg',
    heroImageAltEn: 'Finder X multi-pane macOS file manager workspace with Liquid Glass interface',
    heroImageAltZh: 'Finder X 原生 macOS 多分区文件管理器与液态玻璃界面预览',
    showTable: true,
    tableTitleEn: 'Side-by-side macOS file manager comparison',
    tableTitleZh: 'macOS 主流文件管理器核心维度对比',
    tableNoteEn:
      'Competitor capabilities are summarized from official websites and Mac App Store listings as of December 2026. QSpace, ForkLift, and Commander One offer deep remote-cloud integrations; Finder X supports SMB, AFP, NFS, FTP, and WebDAV via ⌘K while keeping every local power tool free and open source.',
    tableNoteZh:
      '以上竞品信息整理自 2026 年 12 月各产品官网与 Mac App Store 页面。QSpace、ForkLift 与 Commander One 在远程云盘挂载方面各有专长；Finder X 支持通过 ⌘K 连接 SMB、AFP、NFS、FTP、WebDAV，同时将所有本地效率工具以 GPL-3.0 开源免费提供。',
    sectionTitleEn: 'Why Mac users switch to Finder X',
    sectionTitleZh: '为什么从付费文件管理器切换到 Finder X',
    cards: [
      {
        badgeEn: 'vs QSpace',
        badgeZh: '对比 QSpace',
        titleEn: 'Multi-pane power without paywalled extensions',
        titleZh: '2/3/4 分区与暂存架全部免费内置',
        bodyEn:
          'Get 2, 3, or 4 side-by-side panes, saved workspace tabs, and a floating File Shelf (⌥⇧S) right out of the box — no Mac App Store paywall and no extra in-app purchases.',
        bodyZh:
          '开箱即用 2/3/4 分区、持久化工作区标签页与悬浮文件暂存架（⌥⇧S），无需买断或为扩展单独内购。',
      },
      {
        badgeEn: 'vs Path Finder',
        badgeZh: '对比 Path Finder',
        titleEn: 'No recurring subscription, lighter footprint',
        titleZh: '告别按年订阅，原生 Swift 更轻快',
        bodyEn:
          'Instead of an ongoing yearly subscription, Finder X is GPL-3.0 open source on GitHub. Native Swift + AppKit keeps startup fast and memory usage lean.',
        bodyZh:
          '无需年费订阅，全部源码以 GPL-3.0 公开在 GitHub；纯原生 Swift + AppKit 带来极速启动与低内存占用。',
      },
      {
        badgeEn: 'vs ForkLift & Commander One',
        badgeZh: '对比 ForkLift / Commander One',
        titleEn: 'Beyond dual-pane: 3–4 panes + daily Mac utilities',
        titleZh: '不止双栏：支持 3/4 分区与全套效率工具',
        bodyEn:
          'When two panes are not enough, expand to 3 or 4 panes and keep a native OCR clipboard manager (⌘⇧V), Treemap disk cleaner, and system HUD in one cohesive app.',
        bodyZh:
          '双栏不够用时一键切到 3/4 分区，同时把 OCR 剪贴板历史（⌘⇧V）、Treemap 磁盘清理和系统状态 HUD 融为一体。',
      },
      {
        badgeEn: 'vs macOS Finder',
        badgeZh: '对比 macOS 原生访达',
        titleEn: 'Syncs with your Finder tags & favorites, adds what Finder misses',
        titleZh: '无缝同步访达收藏与标签，补齐全部高频短板',
        bodyEn:
          'Keep your existing Finder sidebar favorites and color tags while gaining multi-pane drag-and-drop, batch rename (F2), zero-extract archive preview, and Folder Diff & Sync.',
        bodyZh:
          '直接沿用访达侧边栏收藏与颜色标签，补齐多分区拖拽、批量重命名（F2）、压缩包免解压预览与目录对比同步。',
      },
    ],
    faqTitleEn: 'Frequently asked questions about Finder alternatives',
    faqTitleZh: '关于 macOS 访达替代品的常见问题',
    faq: [
      {
        qEn: 'Is Finder X really a free, open-source alternative to QSpace and Path Finder?',
        qZh: 'Finder X 真的是免费开源的 QSpace / Path Finder 替代品吗？',
        aEn: 'Yes. Finder X is completely free to download and use with zero ads, no trial timers, and no subscription. The source code is published on GitHub under the GPL-3.0 license.',
        aZh: '是的。Finder X 完全免费使用，无广告、无试用倒计时、无订阅制，源码以 GPL-3.0 协议公开在 GitHub。',
      },
      {
        qEn: 'Does Finder X use Electron or web views?',
        qZh: 'Finder X 是用 Electron 开发的吗？',
        aEn: 'No. Finder X is written natively in Swift and AppKit, using macOS frameworks like QuickLookUI, Vision, SQLite3, libarchive, and IOKit for native responsiveness and low memory overhead.',
        aZh: '不是。Finder X 完全基于 Swift 与 AppKit 原生开发，直接调用 QuickLookUI、Vision、SQLite3、libarchive 和 IOKit 等系统框架，没有 Electron 内存负担。',
      },
      {
        qEn: 'Will Finder X replace or break my built-in macOS Finder?',
        qZh: '安装 Finder X 会破坏系统自带的访达吗？',
        aEn: 'Never. Finder X runs alongside macOS Finder as a standard app in /Applications, syncs with your Finder favorites and color tags, and can be uninstalled cleanly at any time.',
        aZh: '不会。Finder X 作为普通应用安装在「应用程序」目录，与系统访达和平共存并同步收藏和标签，随时可以干净卸载。',
      },
      {
        qEn: 'Can Finder X connect to network servers like SMB or WebDAV?',
        qZh: 'Finder X 支持连接 SMB、FTP 或 WebDAV 远程服务器吗？',
        aEn: 'Yes. Press ⌘K inside Finder X to connect to SMB, AFP, NFS, FTP, and WebDAV servers directly from your multi-pane workspace.',
        aZh: '支持。在 Finder X 内按 ⌘K 即可直连 SMB、AFP、NFS、FTP 与 WebDAV 服务器并在多分区中管理文件。',
      },
      {
        qEn: 'How do I install Finder X on Apple Silicon or Intel Macs?',
        qZh: 'Apple Silicon 和 Intel Mac 如何安装 Finder X？',
        aEn: 'Download the DMG or ZIP from GitHub Releases (macOS 13 Ventura or later) or install via Homebrew: brew tap yhy0/finderx https://github.com/yhy0/FinderX && brew install --cask yhy0/finderx/finder-x.',
        aZh: '前往 GitHub Releases 下载 DMG/ZIP（支持 macOS 13+，兼容 Apple Silicon 与 Intel），或执行 Homebrew 命令：brew tap yhy0/finderx https://github.com/yhy0/FinderX && brew install --cask yhy0/finderx/finder-x。',
      },
    ],
  },

  'clipboard-manager': {
    slug: 'clipboard-manager',
    canonical: 'https://finderx.fireline.fun/clipboard-manager',
    kickerEn: 'Clipboard History · ⌘⇧V',
    kickerZh: '剪贴板历史 · ⌘⇧V',
    h1En: 'Native macOS Clipboard Manager with OCR, Images, Files & Colors',
    h1Zh: '内置 OCR 的 macOS 原生剪贴板管理器（文本、图片、文件与颜色）',
    leadEn:
      'Press ⌘⇧V anywhere on macOS to open Finder X’s Liquid Glass clipboard drawer. Search copied text, screenshots via Apple Vision OCR, files, and HEX colors — stored 100% locally in SQLite with no subscription.',
    leadZh:
      '在 macOS 任意位置按下 ⌘⇧V 呼出液态玻璃剪贴板抽屉。支持文本、图片（Apple Vision OCR 搜图内文字）、文件与颜色历史，100% 本地 SQLite 存储，免费开源无订阅。',
    heroImage: '/assets/preview-clipboard.jpg',
    heroImageAltEn: 'Finder X macOS clipboard history drawer showing text, image with OCR, file, and color cards',
    heroImageAltZh: 'Finder X macOS 剪贴板历史抽屉，展示文本、OCR 图片、文件与色卡卡片',
    showTable: false,
    sectionTitleEn: 'Everything you copy, searchable in milliseconds',
    sectionTitleZh: '复制过的一切，毫秒级检索复用',
    cards: [
      {
        badgeEn: 'Shortcut · ⌘⇧V',
        badgeZh: '快捷键 · ⌘⇧V',
        titleEn: 'Instant visual card drawer',
        titleZh: '液态玻璃卡片抽屉，一眼定位',
        bodyEn:
          'Summon your clipboard history from any app with ⌘⇧V. Filter by All, Text, Images, Files, Colors, or Pinned favorites and paste back in one click or keystroke.',
        bodyZh:
          '任意应用内按 ⌘⇧V 即刻呼出，按全部、文本、图片、文件、颜色或收藏筛选，一键回填或直接粘贴。',
      },
      {
        badgeEn: 'Apple Vision OCR',
        badgeZh: 'Apple Vision OCR',
        titleEn: 'Search text inside screenshots and images',
        titleZh: '直接搜索截图与图片里的文字',
        bodyEn:
          'Copied a screenshot of an error log, invoice, or design spec? Finder X indexes image text on-device using Apple’s Vision framework so typing any keyword finds the exact screenshot.',
        bodyZh:
          '复制了报错截图、账单或设计稿？系统原生 Apple Vision 框架会在本地识别图片文字，输入关键词秒找对应截图。',
      },
      {
        badgeEn: 'Rich Types',
        badgeZh: '全类型支持',
        titleEn: 'Text, rich text, images, files & HEX colors',
        titleZh: '文本、富文本、图片、文件与 HEX 色值',
        bodyEn:
          'Color values render as live swatches, copied files show paths and icons, and links keep their source app context so you never guess what a snippet was.',
        bodyZh:
          '颜色自动渲染可视化色卡，文件保留路径与图标，每条记录标注来源应用与时间，不再靠盲猜翻历史。',
      },
      {
        badgeEn: 'Local-First Privacy',
        badgeZh: '本地隐私优先',
        titleEn: 'SQLite on your Mac, skips password managers',
        titleZh: '纯本地 SQLite 存储，自动跳过密码管理器',
        bodyEn:
          'Zero cloud sync servers and zero telemetry. History stays in a local SQLite database on your Mac, automatically ignores concealed password-manager entries, and can be paused or disabled anytime.',
        bodyZh:
          '不上传云端、无任何遥测。历史仅保存在本机 SQLite 数据库中，自动忽略密码管理器的敏感条目，可随时暂停或关闭。',
      },
      {
        badgeEn: 'Pinned Favorites',
        badgeZh: '置顶收藏',
        titleEn: 'Keep recurring snippets one keystroke away',
        titleZh: '高频片段一键置顶，永不被顶掉',
        bodyEn:
          'Star frequent commands, email addresses, brand HEX codes, or release templates so they stay pinned at the top while older temporary copies rotate out.',
        bodyZh:
          '把常用命令、邮箱、品牌色值或回复模板标星置顶，临时复制自动滚动清理，常用内容随取随用。',
      },
      {
        badgeEn: 'No Extra App',
        badgeZh: '无需另买订阅',
        titleEn: 'Open-source alternative to Paste & standalone tools',
        titleZh: '免费开源替代 Paste 等付费剪贴板订阅工具',
        bodyEn:
          'Why pay monthly for a separate clipboard utility? Finder X ships a full visual clipboard manager right alongside its multi-pane file workspace — free and GPL-3.0 open source.',
        bodyZh:
          '不必再为剪贴板工具单独付月费。Finder X 将完整的可视化剪贴板历史原生融入多分区文件工作台，开源免费。',
      },
    ],
    faqTitleEn: 'Clipboard manager FAQ',
    faqTitleZh: '剪贴板管理器常见问题',
    faq: [
      {
        qEn: 'How does Finder X compare to Paste or Maccy?',
        qZh: 'Finder X 的剪贴板功能和 Paste、Maccy 相比有什么特点？',
        aEn: 'Like Paste, Finder X offers rich visual cards for text, images, files, and colors — but without a paid subscription. Unlike minimal menu-bar-only tools, it adds on-device Apple Vision OCR search inside copied screenshots and integrates directly with your file workspace.',
        aZh: '像 Paste 一样提供精美的视觉卡片（文本、图片、文件、颜色），但完全免费开源无订阅；相比极简菜单栏工具，还内置了本机 Apple Vision OCR 搜图能力，并与文件工作台无缝联动。',
      },
      {
        qEn: 'Does Finder X upload my clipboard history to the cloud?',
        qZh: 'Finder X 会把我的剪贴板历史上传到云端吗？',
        aEn: 'No. All clipboard entries are stored strictly locally on your Mac in SQLite, and OCR runs 100% on-device using Apple Vision. Nothing leaves your machine.',
        aZh: '绝不会。所有记录仅存储在你 Mac 本地的 SQLite 数据库中，OCR 识别也完全在本地通过 Apple Vision 完成，不联网不上传。',
      },
      {
        qEn: 'Does it record passwords from 1Password or Keychain?',
        qZh: '它会记录 1Password 或钥匙串里复制的密码吗？',
        aEn: 'Finder X respects concealed/transient pasteboard markers used by password managers so copied passwords are automatically skipped.',
        aZh: 'Finder X 会遵循密码管理器写入的隐私/瞬态剪贴板标记，自动跳过复制的密码条目。',
      },
      {
        qEn: 'Can I disable clipboard history if I already use another tool?',
        qZh: '如果我已经有其他剪贴板工具，可以关闭这个功能吗？',
        aEn: 'Yes. Clipboard history can be toggled off completely in Finder X Settings at any time.',
        aZh: '可以。你可以在 Finder X 设置中随时完全关闭剪贴板历史记录。',
      },
      {
        qEn: 'What shortcut opens the clipboard manager?',
        qZh: '打开剪贴板历史的默认快捷键是什么？',
        aEn: 'Press ⌘⇧V (Command + Shift + V) from any application. It works right after launching Finder X without complex setup.',
        aZh: '默认快捷键是 ⌘⇧V（Command + Shift + V），启动 Finder X 后即可在任意应用中呼出。',
      },
    ],
  },

  'dual-pane-finder': {
    slug: 'dual-pane-finder',
    canonical: 'https://finderx.fireline.fun/dual-pane-finder',
    kickerEn: 'Multi-Pane Workspace',
    kickerZh: '多分区文件工作空间',
    h1En: 'Native macOS Multi-Pane File Manager (2, 3, and 4 Panes)',
    h1Zh: 'macOS 原生多分区文件管理器（2 / 3 / 4 分区工作区）',
    leadEn:
      'Stop juggling overlapping Finder windows. Finder X gives you 2, 3, or 4 side-by-side panes in one native Swift + AppKit window — complete with persistent tabs, batch rename (F2), enhanced Quick Look (Space), File Shelf (⌥⇧S), and Folder Diff & Sync.',
    leadZh:
      '告别层层叠叠的访达窗口。Finder X 在单个原生 Swift + AppKit 窗口中提供 2、3、4 分区工作区，配合持久化标签页、批量重命名（F2）、增强空格预览、文件暂存架（⌥⇧S）与目录对比同步，让复杂文件整理一气呵成。',
    heroImage: '/assets/preview-workspace.jpg',
    heroImageAltEn: 'Finder X 4-pane native macOS file manager workspace with sidebar favorites and tags',
    heroImageAltZh: 'Finder X 原生 macOS 四分区文件管理器工作区与侧边栏收藏标签',
    showTable: false,
    sectionTitleEn: 'Built for real multi-folder workflows on macOS',
    sectionTitleZh: '为 macOS 高频跨目录工作流而生',
    cards: [
      {
        badgeEn: '2 / 3 / 4 Panes',
        badgeZh: '2 / 3 / 4 分区',
        titleEn: 'Flexible multi-pane layouts & persistent workspace tabs',
        titleZh: '灵活多分区布局与持久化工作区标签页',
        bodyEn:
          'Switch between 1, 2, 3, or 4 panes in one click, save distinct folder setups as pinned or color-coded workspace tabs, and drag files effortlessly across directories.',
        bodyZh:
          '一键切换 1/2/3/4 分区，把不同项目目录组合保存为置顶或彩色工作区标签页，跨目录拖拽移动零阻力。',
      },
      {
        badgeEn: 'Finder Sync',
        badgeZh: '访达无缝同步',
        titleEn: 'Shares your Finder sidebar favorites and color tags',
        titleZh: '实时同步访达收藏夹与颜色标签',
        bodyEn:
          'Your existing macOS Finder favorites, iCloud Drive shortcuts, and file color tags appear automatically — no manual migration required.',
        bodyZh:
          '无需重新配置，原有 macOS 访达侧边栏收藏、常用目录和颜色标签全部自动同步可用。',
      },
      {
        badgeEn: 'F2 · Space',
        badgeZh: 'F2 · 空格预览',
        titleEn: 'Batch Rename (F2) & Enhanced Quick Look (Space)',
        titleZh: '批量重命名（F2）与增强空格预览（Space）',
        bodyEn:
          'Rename dozens of files with find/replace, numbering, or patterns via F2. Press Space to preview Markdown, HTML, code scripts, and ZIP/7z/TAR archives without extracting.',
        bodyZh:
          '选中多文件按 F2 批量替换、编号或正则重命名；按 Space 直接渲染预览 Markdown、HTML、代码与免解压压缩包。',
      },
      {
        badgeEn: 'File Shelf · ⌥⇧S',
        badgeZh: '文件暂存架 · ⌥⇧S',
        titleEn: 'Floating cross-app staging area',
        titleZh: '跨应用悬浮中转区，自动收集截图',
        bodyEn:
          'Drop files from any pane or app onto the floating File Shelf, optionally auto-collect new screenshots, then drag the whole batch into a destination folder, email, or chat.',
        bodyZh:
          '随时把文件拖进悬浮暂存架（可自动收集新截图），切到目标目录或聊天窗口后再整批拖出；到期仅清空暂存架，绝不删原文件。',
      },
      {
        badgeEn: 'Folder Diff & Sync',
        badgeZh: '目录对比与同步',
        titleEn: 'Compare folders and resolve conflicts visually',
        titleZh: '可视化比对目录差异并安全同步',
        bodyEn:
          'Inspect added, modified, and missing files between two folders side by side, preview conflicts before writing anything, and sync only the changes you approve.',
        bodyZh:
          '并排高亮两个目录的新增、修改与缺失文件，同步前预览冲突并逐项确认，避免误覆盖。',
      },
      {
        badgeEn: 'Swift + AppKit',
        badgeZh: 'Swift + AppKit',
        titleEn: 'Native speed, Liquid Glass & zero Electron bloat',
        titleZh: '原生疾速响应、液态玻璃质感、零 Electron',
        bodyEn:
          'Built directly on AppKit with macOS 26+ Liquid Glass, classic vibrancy, or solid material. Multi-core streaming search (⇧⌘F) and Spotlight indexing keep large repos snappy.',
        bodyZh:
          '纯原生 AppKit 打造，支持 macOS 26+ 液态玻璃、经典毛玻璃与实色材质；配合 ⇧⌘F 多核流式搜索，百万文件依然跟手。',
      },
    ],
    faqTitleEn: 'Multi-pane file manager FAQ',
    faqTitleZh: '多分区文件管理器常见问题',
    faq: [
      {
        qEn: 'How many panes can Finder X display at once?',
        qZh: 'Finder X 最多支持同时显示几个分区？',
        aEn: 'Finder X supports 1, 2, 3, or 4 panes in a single window, and you can keep multiple multi-pane layouts open across workspace tabs.',
        aZh: '单个窗口支持 1、2、3、4 个分区，同时可以通过多个工作区标签页保存和切换不同的多分区组合。',
      },
      {
        qEn: 'Does Finder X support both list view and thumbnail/grid view?',
        qZh: '每个分区都支持列表视图和缩略图视图吗？',
        aEn: 'Yes. Each pane can independently switch between list view and thumbnail view, with live Quick Look previews when you press Space.',
        aZh: '支持。每个分区都可以独立切换列表视图与缩略图视图，选中文件按 Space 即可触发增强预览。',
      },
      {
        qEn: 'Can I preview archives like ZIP, 7z, or TAR without extracting them?',
        qZh: '可以不解压直接查看 ZIP、7z、TAR 压缩包里的内容吗？',
        aEn: 'Yes. Finder X integrates libarchive so you can browse, preview, create, and extract ZIP, 7z, and TAR archives directly inside your panes.',
        aZh: '可以。Finder X 内置 libarchive，可在分区内直接免解压浏览、预览、创建和解压 ZIP、7z 与 TAR 归档。',
      },
      {
        qEn: 'Does the File Shelf delete original files when items expire?',
        qZh: '文件暂存架里的文件到期会被删除吗？',
        aEn: 'No. Expiry only clears the reference from the floating shelf — your original files on disk are never touched or deleted.',
        aZh: '不会。到期只会移除暂存架中的临时引用，磁盘上的原始文件绝不会被修改或删除。',
      },
      {
        qEn: 'Is Finder X free for both Apple Silicon and Intel Macs?',
        qZh: 'Finder X 在 Apple Silicon 和 Intel Mac 上都免费吗？',
        aEn: 'Yes. Finder X provides native builds for both Apple Silicon (M1–M4) and Intel Macs running macOS 13 Ventura or later, free and open source under GPL-3.0.',
        aZh: '是的。Finder X 提供 Apple Silicon（M1–M4）与 Intel 原生构建，支持 macOS 13 及以上系统，GPL-3.0 开源免费。',
      },
    ],
  },
}
