import React, { useEffect, useState } from 'react'
import { createRoot } from 'react-dom/client'
import { Download, Globe, Heart, Moon, Star, Sun } from 'lucide-react'
import Demo, { iconMap } from './Demo.jsx'
import OpticalStage from './OpticalStage.jsx'
import {
  ChapterWayfinder,
  ClipboardChapter,
  DesktopChapter,
  DownloadChapter,
  DynamicIsland,
  EngravedEyeButton,
  SponsorModal,
  SpotlightChapter,
  StorageChapter,
  WingedActionButton,
} from './Showcases.jsx'
import { features } from './demoData.js'
import CompareFaq from './CompareFaq.jsx'
import StatsSection from './StatsSection.jsx'
import { recordVisit } from './visit.js'
import './glass-utilities.css'
import './style.css'
import './native-glass.css'
import './macStage.css'

const repo = 'https://github.com/yhy0/FinderX'
const release = repo + '/releases/latest'
const brew = 'brew tap yhy0/finderx https://github.com/yhy0/FinderX\nbrew install --cask yhy0/finderx/finder-x'

function App() {
  const [language, setLanguage] = useState('zh')
  const [feature, setFeature] = useState('workspace')
  const [theme, setTheme] = useState('dark')
  const [copied, setCopied] = useState(false)
  const [headerScrolled, setHeaderScrolled] = useState(false)
  const [sponsorOpen, setSponsorOpen] = useState(false)

  useEffect(() => {
    document.documentElement.lang = language === 'en' ? 'en' : 'zh-CN'
  }, [language])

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
    const revealEls = Array.from(document.querySelectorAll('.chapter, .sandbox-strip'))

    if (reduced) {
      revealEls.forEach((el) => el.classList.add('chapter-in'))
    } else {
      const io = new IntersectionObserver(
        (entries) => {
          entries.forEach((entry) => {
            if (entry.isIntersecting) {
              entry.target.classList.add('chapter-in')
            }
          })
        },
        { threshold: 0.14, rootMargin: '0px 0px -6% 0px' }
      )
      revealEls.forEach((el) => io.observe(el))

      let rafId = 0
      const updateScrollVars = () => {
        rafId = 0
        const sy = window.scrollY || 0
        const vh = Math.max(1, window.innerHeight)
        const docH = Math.max(1, document.documentElement.scrollHeight - vh)
        setHeaderScrolled(sy > 24)

        const shell = document.querySelector('.site-shell')
        if (shell) {
          shell.style.setProperty('--scroll-progress', Math.min(1, Math.max(0, sy / docH)).toFixed(4))
        }

        const hero = document.querySelector('.hero-stage')
        if (hero) {
          const hp = Math.min(1, Math.max(0, sy / (vh * 0.9)))
          hero.style.setProperty('--hero-p', hp.toFixed(4))
        }

        const chapters = document.querySelectorAll('.chapter')
        chapters.forEach((ch) => {
          const rect = ch.getBoundingClientRect()
          // Normalized offset from viewport center in [-1, 1]
          const centerDelta = (rect.top + rect.height * 0.5 - vh * 0.5) / vh
          const clamped = Math.max(-1, Math.min(1, centerDelta))
          ch.style.setProperty('--p', clamped.toFixed(4))
          if (rect.top < vh * 0.88 && rect.bottom > 0) {
            ch.classList.add('chapter-in')
          }
        })
      }

      const onScroll = () => {
        if (!rafId) rafId = requestAnimationFrame(updateScrollVars)
      }

      updateScrollVars()
      window.addEventListener('scroll', onScroll, { passive: true })
      window.addEventListener('resize', onScroll, { passive: true })
      return () => {
        io.disconnect()
        if (rafId) cancelAnimationFrame(rafId)
        window.removeEventListener('scroll', onScroll)
        window.removeEventListener('resize', onScroll)
      }
    }

    const onScrollSimple = () => setHeaderScrolled(window.scrollY > 24)
    onScrollSimple()
    window.addEventListener('scroll', onScrollSimple, { passive: true })
    return () => window.removeEventListener('scroll', onScrollSimple)
  }, [])

  const t = (zh, en) => (language === 'en' ? en : zh)
  const current = features.find((f) => f.id === feature) || features[0]

  const openInHero = (id) => {
    setFeature(id)
    document.getElementById('experience')?.scrollIntoView({ behavior: 'instant', block: 'start' })
  }

  const copyBrew = async () => {
    try {
      await navigator.clipboard.writeText(brew)
      setCopied(true)
      setTimeout(() => setCopied(false), 1800)
    } catch {
      const r = document.createRange()
      r.selectNodeContents(document.getElementById('brew-code'))
      window.getSelection().removeAllRanges()
      window.getSelection().addRange(r)
    }
  }

  const shortHint =
    feature === 'workspace'
      ? t('Space 增强预览，或右键体验增强菜单', 'Press Space to preview, or right-click any file')
      : current[language === 'zh' ? 'titleZh' : 'titleEn']

  const triggerQuickTry = (act) => {
    if (act === 'dock') {
      setFeature('dock')
    } else if (feature !== 'workspace') {
      setFeature('workspace')
    }
    setTimeout(() => {
      window.dispatchEvent(new CustomEvent('fx:quick-try', { detail: act }))
    }, 40)
  }

  return (
    <div className={'site-shell site-' + theme}>
      <div className="scroll-progress-bar" aria-hidden="true" />
      <OpticalStage theme={theme} />
      <ChapterWayfinder language={language} />

      <header className={'site-header' + (headerScrolled ? ' is-scrolled' : '')}>
        <a href="#" className="brand">
          <img src="/assets/finderx-icon.png" alt="" />
          <span>Finder X</span>
        </a>
        <div className="header-right" role="toolbar" aria-label={t('顶部功能栏', 'Header actions')}>
          <button
            type="button"
            className="header-pill header-coffee"
            onClick={() => setSponsorOpen(true)}
            title={t('请开发者喝杯咖啡', 'Support Finder X')}
          >
            <Heart size={13} />
            <span>{t('赞助', 'Sponsor')}</span>
          </button>
          <a
            className="header-pill header-download"
            href="#download"
            title={t('下载 Finder X', 'Download Finder X')}
          >
            <Download size={13} />
            <span>{t('下载', 'Download')}</span>
          </a>
          <a
            className="header-pill header-star"
            href={repo}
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
            onClick={() => setLanguage((x) => (x === 'zh' ? 'en' : 'zh'))}
            aria-label={t('English', '中文')}
            title={t('切换语言 (中文 / English)', 'Switch language (EN / 中文)')}
          >
            <Globe size={13} />
            <span>{t('中文', 'EN')}</span>
          </button>
        </div>
      </header>

      <main>
        {/* Chapter 1: Pure 100vh Hero + Tall Uninterrupted Floating Finder X Window */}
        <section className="hero-stage" id="experience">
          <div className="hero-top">
            <h1 className="hero-title">Finder X</h1>

            <svg className="hero-subtitle-arc" viewBox="0 0 680 42" aria-hidden="true">
              <defs>
                <path id="fxSubtitleCurve" d="M 56 34 Q 340 16 624 34" />
              </defs>
              <text textAnchor="middle">
                <textPath href="#fxSubtitleCurve" startOffset="50%">
                  {t('为 macOS 而生的液态玻璃文件工作空间', 'The Liquid Glass file workspace for macOS')}
                </textPath>
              </text>
            </svg>
            <p className="sr-only">
              {t('为 macOS 而生的液态玻璃文件工作空间', 'The Liquid Glass file workspace for macOS')}
            </p>

            <div className="hero-orbit">
              <span className="orbit-cue">{shortHint}</span>
              <span className="orbit-wing left" aria-hidden="true" />
              <EngravedEyeButton as="a" href={release} size="md">
                <Download size={14} strokeWidth={1.8} />
                <span>{t('下载 Finder X', 'Download Finder X')}</span>
              </EngravedEyeButton>
              <span className="orbit-wing right" aria-hidden="true" />
              <span className="orbit-meta">v0.7.4 · macOS 13+</span>
            </div>
          </div>

          <div className="hero-window-wrap">
            <DynamicIsland language={language} />
            <Demo
              language={language}
              feature={feature}
              setFeature={setFeature}
              theme={theme}
              setTheme={setTheme}
            />
          </div>

          <div className="winged-grid hero-winged-grid" role="group" aria-label={t('快速体验', 'Quick try')}>
            <WingedActionButton
              title={t('增强右键', 'Enhanced Context')}
              caption={t('复制路径 · 终端 · 标签 · 彻底删除', 'Copy path · Terminal · Tags')}
              onClick={() => triggerQuickTry('context')}
            />
            <WingedActionButton
              title={t('增强空格预览', 'Quick Look+')}
              caption={t('Markdown · HTML · 脚本 · 免解压', 'Markdown · HTML · Scripts')}
              onClick={() => triggerQuickTry('quicklook')}
            />
            <WingedActionButton
              title={t('聚焦指令面板', 'Command Palette')}
              caption={t('算式 · 端口查杀 · 时间戳 · 搜全盘', 'Math · Ports · Timestamps')}
              onClick={() => triggerQuickTry('spotlight')}
            />
            <WingedActionButton
              title={t('空间 Dock', 'Spatial Dock')}
              caption={t('跨桌面指示点 · 音乐胶囊 · 性能环', 'Space dots · Music · Rings')}
              active={feature === 'dock'}
              onClick={() => triggerQuickTry('dock')}
            />
          </div>
        </section>

        {/* Quiet below-the-fold sandbox mode rail (keeps above-the-fold Hero 100% pure) */}
        <div className="sandbox-strip">
          <div className="feature-rail" role="tablist" aria-label={t('体验选择', 'Explore features')}>
            {features.map((f) => {
              const Icon = iconMap[f.icon]
              return (
                <button
                  key={f.id}
                  type="button"
                  role="tab"
                  aria-selected={feature === f.id}
                  data-feature={f.id}
                  className={feature === f.id ? 'active' : ''}
                  onClick={() => openInHero(f.id)}
                >
                  <Icon size={14} strokeWidth={1.75} />
                  <span>{f[language]}</span>
                </button>
              )
            })}
          </div>
          <div className="sandbox-meta">
            <span>{current[language === 'zh' ? 'hintZh' : 'hintEn']}</span>
            <span className="sandbox-label">
              <i />
              {t('浏览器交互沙盒 · 不访问本机文件', 'Interactive browser sandbox · no local file access')}
            </span>
          </div>
        </div>

        {/* Chapter 2: 100vh Handy Workflows — Folder Diff, Smart Cleanup & Zero-Extract Archive */}
        <StorageChapter language={language} theme={theme} onOpenInHero={openInHero} />

        {/* Chapter 3: 100vh Spotlight, Preview & File Shelf */}
        <SpotlightChapter language={language} theme={theme} onOpenInHero={openInHero} />

        {/* Chapter 4: 100vh Clipboard History — Rich Cards & OCR Search */}
        <ClipboardChapter language={language} theme={theme} setTheme={setTheme} onOpenInHero={openInHero} />

        {/* Chapter 5: 100vh Monolithic System Telemetry, Agent Hub & Spatial Dock */}
        <DesktopChapter language={language} theme={theme} onOpenInHero={openInHero} />

        {/* GEO / SEO: comparison table & FAQ */}
        <CompareFaq language={language} theme={theme} />

        <StatsSection language={language} theme={theme} />

        {/* Chapter 6: 100vh Monumental Closing Download & Minimal Footer */}
        <DownloadChapter
          language={language}
          theme={theme}
          release={release}
          repo={repo}
          brew={brew}
          copied={copied}
          onCopyBrew={copyBrew}
          onOpenSponsor={() => setSponsorOpen(true)}
        />
      </main>

      <SponsorModal
        open={sponsorOpen}
        onClose={() => setSponsorOpen(false)}
        language={language}
        theme={theme}
      />
    </div>
  )
}

createRoot(document.getElementById('root')).render(<App />)
