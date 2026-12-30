import React, { useState } from 'react'
import { ChevronDown } from 'lucide-react'
import { SectionStreamCanvas } from './Showcases.jsx'

const repo = 'https://github.com/yhy0/FinderX'
const release = repo + '/releases/latest'

// Factual, bilingual comparison. Competitor facts are taken from each product's
// official site / App Store listing (checked 2026-12-30); unknown items say so.
const columns = [
  { id: 'finderx', zh: 'Finder X', en: 'Finder X' },
  { id: 'finder', zh: 'macOS 访达', en: 'macOS Finder' },
  { id: 'qspace', zh: 'QSpace', en: 'QSpace' },
  { id: 'forklift', zh: 'ForkLift 4', en: 'ForkLift 4' },
  { id: 'commander', zh: 'Commander One', en: 'Commander One' },
]

const rows = [
  {
    zh: '价格与许可',
    en: 'Price & license',
    cells: [
      ['GPL-3.0 开源，免费，无订阅', 'GPL-3.0 open source, free, no subscription'],
      ['macOS 自带，免费', 'Built into macOS, free'],
      ['付费（Mac App Store 购买，部分扩展需内购）', 'Paid (Mac App Store; some extensions are in-app purchases)'],
      ['付费（单用户终身许可，含 1 年或 2 年更新）', 'Paid (single-user lifetime license incl. 1 or 2 years of updates)'],
      ['基础版免费，PRO Pack 付费', 'Free basic version, paid PRO Pack'],
    ],
  },
  {
    zh: '源码开放',
    en: 'Source code',
    cells: [
      ['开源，源码公开于 GitHub', 'Open source on GitHub'],
      ['闭源（系统组件）', 'Closed source (system component)'],
      ['闭源', 'Closed source'],
      ['闭源', 'Closed source'],
      ['闭源', 'Closed source'],
    ],
  },
  {
    zh: '原生 Swift + AppKit',
    en: 'Native Swift + AppKit',
    cells: [
      ['是，纯原生，无 Electron', 'Yes, fully native, no Electron'],
      ['是，系统原生', 'Yes, native system app'],
      ['原生 macOS 应用', 'Native macOS app'],
      ['原生 macOS 应用', 'Native macOS app'],
      ['原生 macOS 应用', 'Native macOS app'],
    ],
  },
  {
    zh: '多分区工作区',
    en: 'Multi-pane workspaces',
    cells: [
      ['2 / 3 / 4 分区，可保存为多个工作区标签页', '2, 3 or 4 panes, saved as multiple workspace tabs'],
      ['标签页、分栏视图，可并排打开多个窗口', 'Tabs and column view; multiple windows side by side'],
      ['多窗格，官方介绍支持 12 种布局', 'Multi-pane; official site lists 12 layouts'],
      ['双栏', 'Dual pane'],
      ['双栏', 'Dual pane'],
    ],
  },
  {
    zh: '内置磁盘空间清理',
    en: 'Built-in disk space cleaner',
    cells: [
      ['内置 Treemap 空间分析、垃圾清理、应用彻底卸载', 'Built-in Treemap analysis, junk cleanup and app uninstaller'],
      ['系统设置中的储存空间管理', 'Storage management in System Settings'],
      ['官方功能介绍未列为内置功能', 'Not listed as a built-in feature on the official site'],
      ['内置应用卸载（App Deleter）', 'Built-in App Deleter'],
      ['官方功能介绍未列为内置功能', 'Not listed as a built-in feature on the official site'],
    ],
  },
  {
    zh: '文件暂存架与剪贴板历史',
    en: 'File shelf & clipboard history',
    cells: [
      ['两者均内置（暂存架 ⌥⇧S，剪贴板 ⌘⇧V）', 'Both built in (shelf ⌥⇧S, clipboard ⌘⇧V)'],
      ['均无', 'Neither'],
      ['暂存架为可选内购扩展', 'Stash Shelf is an optional paid extension'],
      ['官方功能介绍未列出', 'Not listed on the official site'],
      ['官方功能介绍未列出', 'Not listed on the official site'],
    ],
  },
  {
    zh: '系统要求',
    en: 'System requirements',
    cells: [
      ['macOS 13+，Apple Silicon 与 Intel', 'macOS 13+, Apple Silicon & Intel'],
      ['随 macOS 提供', 'Included with macOS'],
      ['macOS 10.15+', 'macOS 10.15+'],
      ['4.4 起要求 macOS 14.6+', 'macOS 14.6+ since version 4.4'],
      ['macOS 10.13+', 'macOS 10.13+'],
    ],
  },
]

export const faq = [
  {
    zh: ['Finder X 是免费的吗？开源吗？', '是。Finder X 免费下载使用，无广告、无订阅，源码以 GPL-3.0 协议公开在 GitHub（github.com/yhy0/FinderX）。赞助完全自愿，不影响任何功能。'],
    en: ['Is Finder X free and open source?', 'Yes. Finder X is free to download and use, with no ads and no subscription. Its source code is published on GitHub (github.com/yhy0/FinderX) under GPL-3.0. Donations are voluntary and do not unlock features.'],
  },
  {
    zh: ['Finder X 支持哪些 macOS 版本和芯片？', 'Finder X 支持 macOS 13 Ventura 及更高版本，同时提供 Apple Silicon 与 Intel 版本，可从 GitHub Releases 下载 DMG 或 ZIP。'],
    en: ['Which macOS versions and chips does Finder X support?', 'Finder X supports macOS 13 Ventura and later, with builds for both Apple Silicon and Intel Macs. DMG and ZIP downloads are on GitHub Releases.'],
  },
  {
    zh: ['Finder X 是 Electron 应用还是原生 Swift 应用？', 'Finder X 是纯原生应用，使用 Swift 与 AppKit 开发，并使用 QuickLookUI、SQLite3、libarchive 和 IOKit 等系统框架，不使用 Electron，因此没有 Electron 带来的额外内存开销。界面支持 macOS 26+ 原生液态玻璃、经典毛玻璃与实色三种材质。'],
    en: ['Is Finder X built with Electron or native Swift?', 'Finder X is fully native. It is written in Swift with AppKit and uses system frameworks such as QuickLookUI, SQLite3, libarchive and IOKit. It does not use Electron, so it avoids Electron memory overhead. The UI offers native Liquid Glass on macOS 26+, classic vibrancy, or a solid material.'],
  },
  {
    zh: ['Finder X 和 macOS 访达、QSpace、ForkLift 相比有什么不同？', 'Finder X 是 GPL-3.0 开源免费的原生文件管理器，在一个窗口中提供 2、3、4 分区工作区，并内置磁盘空间分析与垃圾清理、文件暂存架、剪贴板历史、目录对比与同步、系统状态监控等工具。macOS 访达是系统自带的单窗口文件管理器；QSpace 是付费的多窗格文件管理器；ForkLift 4 与 Commander One 以双栏为主，其中 ForkLift 为付费软件，Commander One 提供免费基础版和付费 PRO Pack。详细对比见上方对比表。'],
    en: ['How does Finder X compare with macOS Finder, QSpace and ForkLift?', 'Finder X is a free, GPL-3.0 open-source native file manager with 2, 3 or 4 pane workspaces in one window, plus built-in disk space analysis and junk cleanup, a file shelf, clipboard history, directory diff and sync, and system monitoring. macOS Finder is the built-in single-window file manager; QSpace is a paid multi-pane file manager; ForkLift 4 and Commander One focus on dual panes, with ForkLift being paid and Commander One offering a free basic version plus a paid PRO Pack. See the comparison table above for details.'],
  },
  {
    zh: ['如何安装 Finder X？', '推荐从 GitHub Releases 下载最新 DMG 或 ZIP，将 Finder X.app 拖入「应用程序」。也可以用 Homebrew 安装：brew tap yhy0/finderx https://github.com/yhy0/FinderX，然后 brew install --cask yhy0/finderx/finder-x。首次启动如被 macOS 拦截，可在「系统设置 → 隐私与安全性」中选择「仍要打开」。'],
    en: ['How do I install Finder X?', 'Download the latest DMG or ZIP from GitHub Releases and drag Finder X.app into Applications. You can also install with Homebrew: brew tap yhy0/finderx https://github.com/yhy0/FinderX, then brew install --cask yhy0/finderx/finder-x. If macOS blocks the first launch, choose Open Anyway in System Settings → Privacy & Security.'],
  },
  {
    zh: ['Finder X 会替换系统访达吗？可以放心使用吗？', '不会强制替换。Finder X 默认与访达并存，访达仍是系统默认的文件管理器，你可以随时继续使用访达。只有在「设置 → 访达集成」中主动开启时，Finder X 才会为部分应用接管「在访达中显示」定位，关闭后只撤销它自己写入的关联。访达右键、Dock 等增强功能也需要你在设置中按需授权，随时可以关闭。'],
    en: ['Does Finder X replace macOS Finder, and is it safe to use?', 'It does not force a replacement. By default Finder X runs alongside Finder, and Finder remains the default file manager, so you can keep using Finder at any time. Only if you enable it in Settings → Finder Integration does Finder X handle “Show in Finder” for some apps, and turning it off removes only the associations Finder X created. Enhancements such as the Finder context menu and Dock features also require permissions you grant in Settings and can be turned off at any time.'],
  },
  {
    zh: ['Finder X 需要哪些系统权限？', '打开 Finder X 即可使用多分区文件管理、空间分析、剪贴板抽屉（⌘⇧V）与增强聚焦（⌥ Space）。访达右键、Dock、窗口管理及键鼠热力图等增强功能，可按需在设置中授予辅助功能、输入监控或完全磁盘访问等权限。'],
    en: ['Which system permissions does Finder X need?', 'Multi-pane file management, space analysis, the clipboard drawer (⌘⇧V) and enhanced Spotlight (⌥ Space) work right after opening Finder X. Enhancements such as the Finder context menu, Dock, window management and the input heatmap can be granted Accessibility, Input Monitoring or Full Disk Access in Settings as needed.'],
  },
]

export default function CompareFaq({ language, theme }) {
  const en = language === 'en'
  const t = (zh, e) => (en ? e : zh)
  const k = en ? 1 : 0
  // All answers start expanded so the full text is visible; visitors can fold any of them.
  const [openSet, setOpenSet] = useState(() => new Set(faq.map((_, i) => i)))
  const toggle = (i) =>
    setOpenSet((prev) => {
      const next = new Set(prev)
      if (next.has(i)) next.delete(i)
      else next.add(i)
      return next
    })

  return (
    <>
      <section className="chapter chapter-seo seo-section" id="compare" aria-labelledby="compare-title">
        <SectionStreamCanvas theme={theme} variant="spotlight" />

        <div className="chapter-head seo-head">
          <p className="seo-kicker">{t('对比', 'Comparison')}</p>
          <h2 id="compare-title">{t('Finder X 与访达、QSpace、ForkLift、Commander One 对比', 'Finder X vs Finder, QSpace, ForkLift and Commander One')}</h2>
          <p className="seo-lead">
            {t(
              '按选择 Mac 文件管理器时最常比较的几个维度整理。其他产品信息来自其官网或 App Store 页面，可能随版本更新变化。',
              'Key criteria people compare when choosing a Mac file manager. Information about other products comes from their official sites or App Store listings and may change between versions.'
            )}
          </p>
        </div>

        <div className="obsidian-window lit seo-glass seo-table-wrap" role="region" aria-label={t('文件管理器对比表', 'File manager comparison table')} tabIndex={0}>
          <table className="seo-table">
            <thead>
              <tr>
                <th scope="col">{t('对比项', 'Criteria')}</th>
                {columns.map((c) => (
                  <th scope="col" key={c.id} className={c.id === 'finderx' ? 'seo-col-fx' : ''}>
                    {en ? c.en : c.zh}
                  </th>
                ))}
              </tr>
            </thead>
            <tbody>
              {rows.map((r) => (
                <tr key={r.en}>
                  <th scope="row">{en ? r.en : r.zh}</th>
                  {r.cells.map((cell, i) => (
                    <td key={i} className={i === 0 ? 'seo-col-fx' : ''}>
                      {cell[k]}
                    </td>
                  ))}
                </tr>
              ))}
            </tbody>
          </table>
        </div>
        <p className="chapter-footnote seo-note">
          {t(
            'QSpace、ForkLift、Commander One 在远程服务器与云盘连接方面各有专长；Finder X 支持通过 ⌘K 连接 SMB、AFP、NFS、FTP、WebDAV 服务器。',
            'QSpace, ForkLift and Commander One each have strengths in remote server and cloud connections; Finder X can connect to SMB, AFP, NFS, FTP and WebDAV servers with ⌘K.'
          )}
        </p>
      </section>

      <section className="chapter chapter-seo seo-section seo-faq" id="faq" aria-labelledby="faq-title">
        <SectionStreamCanvas theme={theme} variant="desktop" />

        <div className="chapter-head seo-head">
          <p className="seo-kicker">{t('常见问题', 'FAQ')}</p>
          <h2 id="faq-title">{t('关于 Finder X 的常见问题', 'Frequently asked questions about Finder X')}</h2>
        </div>

        <div className="obsidian-window lit seo-glass seo-faq-list">
          {faq.map((item, i) => {
            const [q, a] = en ? item.en : item.zh
            const open = openSet.has(i)
            return (
              <div className={'seo-faq-item' + (open ? ' open' : '')} key={item.en[0]} style={{ '--i': i }}>
                <h3 className="seo-faq-q">
                  <button
                    type="button"
                    id={`faq-q-${i}`}
                    aria-expanded={open}
                    aria-controls={`faq-a-${i}`}
                    onClick={() => toggle(i)}
                  >
                    <span>{q}</span>
                    <ChevronDown className="seo-faq-chevron" size={16} strokeWidth={1.8} aria-hidden="true" />
                  </button>
                </h3>
                <div className="seo-faq-a" id={`faq-a-${i}`} role="region" aria-labelledby={`faq-q-${i}`} aria-hidden={!open}>
                  <div className="seo-faq-a-inner">
                    <p>{a}</p>
                  </div>
                </div>
              </div>
            )
          })}
        </div>
        <p className="chapter-footnote seo-links">
          <a href={release} target="_blank" rel="noreferrer">{t('免费下载 Finder X', 'Download Finder X free')}</a>
          <span aria-hidden="true">·</span>
          <a href={repo} target="_blank" rel="noreferrer">{t('GitHub 源码', 'Source on GitHub')}</a>
        </p>
      </section>
    </>
  )
}
