import React, { useEffect, useState } from 'react'
import { createRoot } from 'react-dom/client'
import {
  ArrowRight,
  Check,
  ChevronDown,
  Copy,
  Download,
  Globe,
  Heart,
  Moon,
  Star,
  Sun,
} from 'lucide-react'
import OpticalStage from './OpticalStage.jsx'
import {
  EngravedEyeButton,
  SectionStreamCanvas,
  SponsorModal,
} from './Showcases.jsx'
import {
  ALTERNATIVES_TABLE,
  BREW_CMD,
  GUIDE_LINKS,
  PAGES,
  RELEASE_URL,
  REPO_URL,
} from './landingData.js'
import { recordVisit } from './visit.js'
import './glass-utilities.css'
import './style.css'
import './native-glass.css'

function resolveSlug() {
  const rootEl = document.getElementById('root')
  const fromAttr = rootEl?.getAttribute('data-page')
  if (fromAttr && PAGES[fromAttr]) return fromAttr
  const clean = window.location.pathname.replace(/^\/+|\/+$/g, '').replace(/\.html$/, '')
  if (PAGES[clean]) return clean
  return 'alternatives'
}

function LandingApp() {
  const slug = resolveSlug()
  const page = PAGES[slug]
  // Default to English on SEO landing pages to match the static English HTML.
  const [language, setLanguage] = useState('en')
  const [theme, setTheme] = useState('dark')
  const [headerScrolled, setHeaderScrolled] = useState(false)
  const [copied, setCopied] = useState(false)
  const [coffeeOpen, setCoffeeOpen] = useState(false)
  const [openFaq, setOpenFaq] = useState(() => new Set(page.faq.map((_, i) => i)))

  const en = language === 'en'
  const t = (zh, e) => (en ? e : zh)

  useEffect(() => {
    document.documentElement.lang = en ? 'en' : 'zh-CN'
  }, [en])

  useEffect(() => {
    recordVisit()
  }, [])

  useEffect(() => {
    document.documentElement.dataset.siteTheme = theme
    const meta = document.querySelector('meta[name="theme-color"]')
    if (meta) meta.setAttribute('content', theme === 'light' ? '#f4f7fb' : '#030305')
  }, [theme])

  useEffect(() => {
    const reduced = window.matchMedia?.('(prefers-reduced-motion: reduce)').matches
    const revealEls = Array.from(document.querySelectorAll('.chapter'))

    if (reduced) {
      revealEls.forEach((el) => el.classList.add('chapter-in'))
      const onScrollSimple = () => setHeaderScrolled(window.scrollY > 24)
      onScrollSimple()
      window.addEventListener('scroll', onScrollSimple, { passive: true })
      return () => window.removeEventListener('scroll', onScrollSimple)
    }

    const io = new IntersectionObserver(
      (entries) => {
        entries.forEach((entry) => {
          if (entry.isIntersecting) entry.target.classList.add('chapter-in')
        })
      },
      { threshold: 0.1, rootMargin: '0px 0px -4% 0px' }
    )
    revealEls.forEach((el) => io.observe(el))

    let rafId = 0
    const updateScroll = () => {
      rafId = 0
      const sy = window.scrollY || 0
      const vh = Math.max(1, window.innerHeight)
      const docH = Math.max(1, document.documentElement.scrollHeight - vh)
      setHeaderScrolled(sy > 24)

      const shell = document.querySelector('.site-shell')
      if (shell) {
        shell.style.setProperty('--scroll-progress', Math.min(1, Math.max(0, sy / docH)).toFixed(4))
      }

      revealEls.forEach((ch) => {
        const rect = ch.getBoundingClientRect()
        if (rect.top < vh * 0.92 && rect.bottom > 0) ch.classList.add('chapter-in')
      })
    }

    const onScroll = () => {
      if (!rafId) rafId = requestAnimationFrame(updateScroll)
    }
    updateScroll()
    window.addEventListener('scroll', onScroll, { passive: true })
    window.addEventListener('resize', onScroll, { passive: true })
    return () => {
      io.disconnect()
      if (rafId) cancelAnimationFrame(rafId)
      window.removeEventListener('scroll', onScroll)
      window.removeEventListener('resize', onScroll)
    }
  }, [])

  const toggleFaq = (i) =>
    setOpenFaq((prev) => {
      const next = new Set(prev)
      if (next.has(i)) next.delete(i)
      else next.add(i)
      return next
    })

  const copyBrew = async () => {
    try {
      await navigator.clipboard.writeText(BREW_CMD)
      setCopied(true)
      setTimeout(() => setCopied(false), 1800)
    } catch {
      const el = document.getElementById('brew-code')
      if (el) {
        const r = document.createRange()
        r.selectNodeContents(el)
        window.getSelection()?.removeAllRanges()
        window.getSelection()?.addRange(r)
      }
    }
  }

  const otherGuides = GUIDE_LINKS.filter((g) => g.slug !== slug)

  return (
    <div className={'site-shell landing-shell site-' + theme}>
      <div className="scroll-progress-bar" aria-hidden="true" />
      <OpticalStage theme={theme} />

      <header className={'site-header' + (headerScrolled ? ' is-scrolled' : '')}>
        <a href="/" className="brand">
          <img src="/assets/finderx-icon.png" alt="Finder X" />
          <span>Finder X</span>
        </a>
        <div className="header-right" role="toolbar" aria-label={t('顶部功能栏', 'Header actions')}>
          <button
            type="button"
            className="header-pill header-coffee"
            onClick={() => setCoffeeOpen(true)}
            title={t('请开发者喝杯咖啡', 'Support Finder X')}
          >
            <Heart size={13} />
            <span>{t('赞助', 'Support')}</span>
          </button>
          <a className="header-pill header-download" href="#download" title={t('下载 Finder X', 'Download Finder X')}>
            <Download size={13} />
            <span>{t('下载', 'Download')}</span>
          </a>
          <a
            className="header-pill header-star"
            href={REPO_URL}
            target="_blank"
            rel="noreferrer"
            title={t('在 GitHub 点个星', 'Star on GitHub')}
          >
            <Star size={13} />
            <span>{t('点星', 'Star')}</span>
          </a>
          <span className="header-sep" aria-hidden="true" />
          <button
            type="button"
            className="header-icon-btn"
            onClick={() => setTheme((x) => (x === 'dark' ? 'light' : 'dark'))}
            aria-label={t('切换官网深浅外观', 'Toggle page appearance')}
            title={theme === 'dark' ? t('切换到浅色外观', 'Switch to light mode') : t('切换到深色外观', 'Switch to dark mode')}
          >
            {theme === 'dark' ? <Sun size={14} /> : <Moon size={14} />}
          </button>
          <button
            type="button"
            className="header-lang-btn"
            onClick={() => setLanguage((x) => (x === 'en' ? 'zh' : 'en'))}
            aria-label={t('English', '中文')}
            title={t('切换语言 (中文 / English)', 'Switch language (EN / 中文)')}
          >
            <Globe size={13} />
            <span>{t('中文', 'EN')}</span>
          </button>
        </div>
      </header>

      <main>
        {/* Hero */}
        <section className="chapter chapter-seo landing-hero chapter-in">
          <SectionStreamCanvas theme={theme} variant="spotlight" />

          <nav className="landing-breadcrumb" aria-label={t('面包屑导航', 'Breadcrumb')}>
            <a href="/">{t('Finder X 首页', 'Finder X Home')}</a>
            <span aria-hidden="true">/</span>
            <span>{en ? page.kickerEn : page.kickerZh}</span>
          </nav>

          <div className="chapter-head seo-head landing-hero-head">
            <p className="seo-kicker">{en ? page.kickerEn : page.kickerZh}</p>
            <h1 className="landing-h1">{en ? page.h1En : page.h1Zh}</h1>
            <p className="seo-lead landing-lead">{en ? page.leadEn : page.leadZh}</p>
          </div>

          <div className="landing-hero-cta">
            <EngravedEyeButton as="a" href={RELEASE_URL} size="md">
              <Download size={14} strokeWidth={1.8} />
              <span>{t('免费下载 Finder X', 'Download Finder X Free')}</span>
            </EngravedEyeButton>
            <a className="landing-secondary-btn" href={REPO_URL} target="_blank" rel="noreferrer">
              <Star size={14} />
              <span>{t('查看 GitHub 源码', 'View on GitHub')}</span>
            </a>
            <a className="landing-secondary-btn" href="/">
              <span>{t('打开交互演示', 'Try Interactive Demo')}</span>
              <ArrowRight size={14} />
            </a>
          </div>
          <p className="landing-facts">
            v0.7.3 &nbsp;·&nbsp; macOS 13+ &nbsp;·&nbsp; Apple Silicon &amp; Intel &nbsp;·&nbsp; GPL-3.0
          </p>

          <div className="obsidian-window lit seo-glass landing-shot-frame">
            <img
              src={page.heroImage}
              alt={en ? page.heroImageAltEn : page.heroImageAltZh}
              loading="eager"
              decoding="async"
            />
          </div>
        </section>

        {/* Optional comparison table (for /alternatives) */}
        {page.showTable && (
          <section className="chapter chapter-seo seo-section" id="compare" aria-labelledby="compare-title">
            <SectionStreamCanvas theme={theme} variant="spotlight" />

            <div className="chapter-head seo-head">
              <p className="seo-kicker">{t('详细对比', 'Comparison')}</p>
              <h2 id="compare-title">{en ? page.tableTitleEn : page.tableTitleZh}</h2>
            </div>

            <div
              className="obsidian-window lit seo-glass seo-table-wrap"
              role="region"
              aria-label={t('文件管理器对比表', 'File manager comparison table')}
              tabIndex={0}
            >
              <table className="seo-table">
                <thead>
                  <tr>
                    <th scope="col">{t('对比项', 'Criteria')}</th>
                    {ALTERNATIVES_TABLE.columns.map((c) => (
                      <th scope="col" key={c.id} className={c.id === 'finderx' ? 'seo-col-fx' : ''}>
                        {en ? c.en : c.zh}
                      </th>
                    ))}
                  </tr>
                </thead>
                <tbody>
                  {ALTERNATIVES_TABLE.rows.map((r) => (
                    <tr key={r.en}>
                      <th scope="row">{en ? r.en : r.zh}</th>
                      {r.cells.map((cell, i) => (
                        <td key={i} className={i === 0 ? 'seo-col-fx' : ''}>
                          {en ? cell[0] : cell[1]}
                        </td>
                      ))}
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
            <p className="chapter-footnote seo-note">{en ? page.tableNoteEn : page.tableNoteZh}</p>
          </section>
        )}

        {/* Feature / Highlight Grid */}
        <section className="chapter chapter-seo seo-section" id="highlights" aria-labelledby="highlights-title">
          <SectionStreamCanvas theme={theme} variant="desktop" />

          <div className="chapter-head seo-head">
            <p className="seo-kicker">{t('核心特性', 'Highlights')}</p>
            <h2 id="highlights-title">{en ? page.sectionTitleEn : page.sectionTitleZh}</h2>
          </div>

          <div className="landing-card-grid">
            {page.cards.map((card, i) => (
              <article
                className="obsidian-window lit landing-card"
                key={card.titleEn}
                style={{ '--i': i }}
              >
                <span className="landing-card-badge">{en ? card.badgeEn : card.badgeZh}</span>
                <h3>{en ? card.titleEn : card.titleZh}</h3>
                <p>{en ? card.bodyEn : card.bodyZh}</p>
              </article>
            ))}
          </div>
        </section>

        {/* FAQ */}
        <section className="chapter chapter-seo seo-section seo-faq" id="faq" aria-labelledby="faq-title">
          <SectionStreamCanvas theme={theme} variant="desktop" />

          <div className="chapter-head seo-head">
            <p className="seo-kicker">{t('常见问题', 'FAQ')}</p>
            <h2 id="faq-title">{en ? page.faqTitleEn : page.faqTitleZh}</h2>
          </div>

          <div className="obsidian-window lit seo-glass seo-faq-list">
            {page.faq.map((item, i) => {
              const open = openFaq.has(i)
              return (
                <div className={'seo-faq-item' + (open ? ' open' : '')} key={item.qEn} style={{ '--i': i }}>
                  <h3 className="seo-faq-q">
                    <button
                      type="button"
                      id={'faq-q-' + i}
                      aria-expanded={open}
                      aria-controls={'faq-a-' + i}
                      onClick={() => toggleFaq(i)}
                    >
                      <span>{en ? item.qEn : item.qZh}</span>
                      <ChevronDown size={16} className="seo-faq-chevron" aria-hidden="true" />
                    </button>
                  </h3>
                  <div className="seo-faq-a" id={'faq-a-' + i} role="region" aria-labelledby={'faq-q-' + i}>
                    <div className="seo-faq-a-inner">
                      <p>{en ? item.aEn : item.aZh}</p>
                    </div>
                  </div>
                </div>
              )
            })}
          </div>
        </section>

        {/* Related Guides */}
        <section className="chapter chapter-seo seo-section landing-related" aria-labelledby="related-title">
          <div className="chapter-head seo-head">
            <p className="seo-kicker">{t('更多专题', 'Explore More')}</p>
            <h2 id="related-title">{t('继续探索 Finder X', 'Explore more of Finder X')}</h2>
          </div>

          <div className="landing-related-grid">
            <a href="/" className="obsidian-window lit landing-related-card">
              <span className="landing-card-badge">{t('官网首页', 'Interactive Site')}</span>
              <h3>{t('浏览器实时体验 Finder X 沙盒', 'Try the interactive Finder X browser demo')}</h3>
              <p>
                {t(
                  '在浏览器中直接体验多分区工作区、聚焦指令面板、剪贴板抽屉与空间 Dock。',
                  'Test multi-pane workspaces, the command palette, clipboard drawer and Spatial Dock right in your browser.'
                )}
              </p>
              <span className="landing-related-arrow">
                {t('前往首页', 'Open homepage')} <ArrowRight size={13} />
              </span>
            </a>

            {otherGuides.map((g) => (
              <a href={g.href} className="obsidian-window lit landing-related-card" key={g.slug}>
                <span className="landing-card-badge">{en ? g.shortEn : g.shortZh}</span>
                <h3>{en ? g.en : g.zh}</h3>
                <p>{en ? g.descEn : g.descZh}</p>
                <span className="landing-related-arrow">
                  {t('阅读专题', 'Read guide')} <ArrowRight size={13} />
                </span>
              </a>
            ))}
          </div>
        </section>

        {/* Download & Shared Footer */}
        <section className="chapter chapter-get landing-get" id="download">
          <SectionStreamCanvas theme={theme} variant="get" />

          <div className="get-center">
            <h2 className="get-title">Finder X</h2>
            <p className="get-facts">
              v0.7.3 &nbsp;·&nbsp; macOS 13+ &nbsp;·&nbsp; Apple Silicon &amp; Intel &nbsp;·&nbsp; {t('开源免费', 'Free & Open Source')}
            </p>

            <div className="get-cta-wrap">
              <EngravedEyeButton as="a" href={RELEASE_URL} size="lg">
                <Download size={18} strokeWidth={1.7} />
                <span>{t('下载 Finder X', 'Download Finder X')}</span>
              </EngravedEyeButton>
            </div>

            <div className="get-brew">
              <pre id="brew-code">{BREW_CMD}</pre>
              <button type="button" onClick={copyBrew} aria-label={t('复制 Homebrew 命令', 'Copy Homebrew command')}>
                {copied ? <Check size={14} /> : <Copy size={14} />}
                <span>{copied ? t('已复制', 'Copied') : t('复制命令', 'Copy')}</span>
              </button>
            </div>
          </div>

          <div className="footer-stack">
            <nav className="footer-guides" aria-label={t('功能专题', 'Guides')}>
              <span className="footer-guides-label">{t('专题', 'Guides')}</span>
              <a href="/">{t('首页', 'Home')}</a>
              <span className="footer-sep">·</span>
              {GUIDE_LINKS.map((g, idx) => (
                <React.Fragment key={g.slug}>
                  {idx > 0 && <span className="footer-sep">·</span>}
                  <a href={g.href} aria-current={g.slug === slug ? 'page' : undefined}>
                    {en ? g.shortEn : g.shortZh}
                  </a>
                </React.Fragment>
              ))}
            </nav>

            <footer className="site-footer centered">
              <a href="/" className="brand">
                <img src="/assets/finderx-icon.png" alt="" />
                <span>Finder X</span>
              </a>
              <span className="footer-sep">·</span>
              <a href={REPO_URL} target="_blank" rel="noreferrer">GitHub</a>
              <span className="footer-sep">·</span>
              <a href={RELEASE_URL} target="_blank" rel="noreferrer">{t('发行版', 'Releases')}</a>
              <span className="footer-sep">·</span>
              <button type="button" className="footer-coffee-link" onClick={() => setCoffeeOpen(true)}>
                <Heart size={12} />
                <span>{t('赞助支持', 'Support')}</span>
              </button>
              <span className="footer-sep">·</span>
              <span>GPL-3.0</span>
            </footer>
          </div>
        </section>
      </main>

      <SponsorModal
        open={coffeeOpen}
        onClose={() => setCoffeeOpen(false)}
        language={language}
        theme={theme}
      />
    </div>
  )
}

createRoot(document.getElementById('root')).render(<LandingApp />)
