import React, { useEffect, useRef, useState } from 'react'
import {
  Activity,
  Archive,
  ArrowLeft,
  ArrowLeftRight,
  ArrowRight,
  ArrowUpRight,
  Bot,
  Check,
  ChevronRight,
  Clipboard,
  Coffee,
  Copy,
  Cpu,
  Download,
  Fan,
  FileText,
  Folder,
  GitCompare,
  HardDrive,
  Image as ImageIcon,
  Heart,
  Keyboard,
  LayoutGrid,
  Link2,
  Lock,
  MemoryStick,
  Monitor,
  Palette,
  Pause,
  Play,
  RotateCcw,
  ScanText,
  Search,
  Sparkles,
  Star,
  Type,
  Volume2,
  X,
  BatteryFull,
  Eye,
  Moon,
  Pin,
  Settings,
  Sun,
  Wifi,
} from 'lucide-react'
import {
  Artwork,
  CONTEXT_TAG_COLORS,
  EnhancedPreviewBody,
  FileGlyph,
  MacAppArtwork,
  Rings,
  evalSpotlightCommand,
} from './Demo.jsx'
import { GlassCard } from './vendor/liquid-glass/glass-card'
import { sampleSpectrum } from './OpticalStage.jsx'
import {
  agentData,
  cleanupData,
  clipItems,
  diffInitial,
  formatSize,
  initialFiles,
  treeSize,
} from './demoData.js'

/**
 * True Arke-grade Ogee Cartouche Button:
 * Flat horizontal top & bottom edges tapering via S-curves to sharp horizontal tips,
 * with delicate outer whiskers and 3 concentric engraved inner hairlines.
 */
export function EngravedEyeButton({
  as = 'a',
  href,
  onClick,
  onPointerEnter,
  onPointerLeave,
  size = 'md',
  className = '',
  children,
}) {
  const isLarge = size === 'lg'
  const w = isLarge ? 364 : 244
  const h = isLarge ? 80 : 44
  const cy = h / 2

  // Classical flat-top/bottom ogee cartouche silhouette
  const ogee = (inset = 0) => {
    const padX = isLarge ? 16 : 12
    const xL = padX + inset * 1.45
    const xR = w - padX - inset * 1.45
    const top = 2 + inset
    const bot = h - 2 - inset
    const shoulder = isLarge ? 48 : 32
    const bend = isLarge ? 20 : 14
    return [
      `M ${xL} ${cy}`,
      `C ${xL + bend} ${cy}, ${xL + bend * 0.9} ${top}, ${xL + shoulder} ${top}`,
      `L ${xR - shoulder} ${top}`,
      `C ${xR - bend * 0.9} ${top}, ${xR - bend} ${cy}, ${xR} ${cy}`,
      `C ${xR - bend} ${cy}, ${xR - bend * 0.9} ${bot}, ${xR - shoulder} ${bot}`,
      `L ${xL + shoulder} ${bot}`,
      `C ${xL + bend * 0.9} ${bot}, ${xL + bend} ${cy}, ${xL} ${cy} Z`,
    ].join(' ')
  }

  const Tag = as === 'button' ? 'button' : 'a'
  const props =
    as === 'button'
      ? { type: 'button', onClick, onPointerEnter, onPointerLeave }
      : { href, onClick, onPointerEnter, onPointerLeave }

  return (
    <Tag className={`eye-cta eye-${size} ${className}`} {...props}>
      <svg viewBox={`0 0 ${w} ${h}`} aria-hidden="true" className="eye-svg">
        {/* Delicate horizontal tip whiskers */}
        <line className="eye-whisker" x1="0" y1={cy} x2={isLarge ? 16 : 12} y2={cy} />
        <line className="eye-whisker" x1={w - (isLarge ? 16 : 12)} y1={cy} x2={w} y2={cy} />
        <path className="eye-rim" d={ogee(0)} />
        <path className="eye-fill" d={ogee(isLarge ? 3.8 : 2.8)} />
        <path className="eye-engraved" d={ogee(isLarge ? 6.4 : 4.8)} />
        <path className="eye-engraved subtle" d={ogee(isLarge ? 9.0 : 6.6)} />
      </svg>
      <span className="eye-label">{children}</span>
    </Tag>
  )
}

/**
 * Unified Winged-Cartouche Secondary Action Button (Pure CSS/SVG — zero GlassCard overhead)
 */
export function WingedActionButton({ title, caption, active = false, mono = false, onClick, className = '' }) {
  const w = 240
  const h = 58
  const cy = h / 2
  const ogee = (inset = 0) => {
    const padX = 11
    const xL = padX + inset * 1.4
    const xR = w - padX - inset * 1.4
    const top = 2 + inset
    const bot = h - 2 - inset
    const shoulder = 30
    const bend = 13
    return [
      `M ${xL} ${cy}`,
      `C ${xL + bend} ${cy}, ${xL + bend * 0.9} ${top}, ${xL + shoulder} ${top}`,
      `L ${xR - shoulder} ${top}`,
      `C ${xR - bend * 0.9} ${top}, ${xR - bend} ${cy}, ${xR} ${cy}`,
      `C ${xR - bend} ${cy}, ${xR - bend * 0.9} ${bot}, ${xR - shoulder} ${bot}`,
      `L ${xL + shoulder} ${bot}`,
      `C ${xL + bend * 0.9} ${bot}, ${xL + bend} ${cy}, ${xL} ${cy} Z`,
    ].join(' ')
  }

  return (
    <button type="button" className={`winged-btn ${active ? 'active' : ''} ${className}`} onClick={onClick}>
      <svg viewBox={`0 0 ${w} ${h}`} preserveAspectRatio="none" aria-hidden="true" className="winged-svg">
        <line className="winged-whisker" x1="0" y1={cy} x2="11" y2={cy} />
        <line className="winged-whisker" x1={w - 11} y1={cy} x2={w} y2={cy} />
        <path className="winged-rim" d={ogee(0)} />
        <path className="winged-fill" d={ogee(2.5)} />
        <path className="winged-inner" d={ogee(5.2)} />
      </svg>
      <span className="winged-content">
        <strong className={mono ? 'mono' : ''}>{title}</strong>
        {caption && <small>{caption}</small>}
      </span>
    </button>
  )
}

/**
 * Helper: Evaluates point [x, y] and unit perpendicular normal [nx, ny] on a cubic Bezier at u in [0, 1].
 */
function cubicPtAndNormal(p0, p1, p2, p3, u) {
  const m = 1 - u
  const x = m * m * m * p0[0] + 3 * m * m * u * p1[0] + 3 * m * u * u * p2[0] + u * u * u * p3[0]
  const y = m * m * m * p0[1] + 3 * m * m * u * p1[1] + 3 * m * u * u * p2[1] + u * u * u * p3[1]
  const dx =
    3 * m * m * (p1[0] - p0[0]) +
    6 * m * u * (p2[0] - p1[0]) +
    3 * u * u * (p3[0] - p2[0])
  const dy =
    3 * m * m * (p1[1] - p0[1]) +
    6 * m * u * (p2[1] - p1[1]) +
    3 * u * u * (p3[1] - p2[1])
  const len = Math.hypot(dx, dy) || 1
  return [x, y, -dy / len, dx / len]
}

/**
 * Dedicated Canvas for Chapters 2, 3, 4 & 5:
 * Continuous choreographed spectral trajectory:
 * - Ch 2 (workflow):  Upper-Right -> S-curve -> Bottom-Left  (catches Hero's left-to-right exit)
 * - Ch 3 (spotlight): Upper-Left  -> S-curve -> Bottom-Right
 * - Ch 4 (desktop):   Upper-Right -> S-curve -> Bottom-Center
 * - Ch 5 (get):       Left -> Right sweeping horizon arch embracing the Download CTA
 */
export function SectionStreamCanvas({ theme, variant = 'spotlight', gain = 1, pulseTime = 0 }) {
  const ref = useRef(null)
  const ctrlRef = useRef({ gain, pulseAt: -1e6 })

  useEffect(() => {
    ctrlRef.current.gain = gain
  }, [gain])

  useEffect(() => {
    if (pulseTime > 0) ctrlRef.current.pulseAt = performance.now() * 0.001
  }, [pulseTime])

  useEffect(() => {
    const canvas = ref.current
    if (!canvas) return
    const ctx = canvas.getContext('2d')
    if (!ctx) return

    const isLight = theme === 'light'
    const reduced = window.matchMedia?.('(prefers-reduced-motion: reduce)').matches
    const clamp01 = (v) => Math.max(0, Math.min(1, v))

    let rafId = 0
    let w = 0
    let h = 0
    let dpr = Math.min(window.devicePixelRatio || 1, 2)
    let smoothGain = 1
    let smoothHead = 0
    let smoothTail = 0
    let smoothEnter = 0
    let smoothScroll = 0.5
    let initialized = false

    let seed =
      variant === 'workflow'
        ? 29147
        : variant === 'spotlight'
          ? 11317
          : variant === 'desktop'
            ? 55921
            : 88241
    const rand = () => {
      seed = (seed * 1664525 + 1013904223) >>> 0
      return seed / 4294967296
    }

    // 12 continuous silky spectral rails that form the unbroken rainbow trajectory spine
    const railCount = 12
    const rails = Array.from({ length: railCount }, (_, i) => {
      const lane = i / (railCount - 1)
      const [r, g, b] = sampleSpectrum(lane, isLight)
      return {
        lane,
        spread: lane - 0.5,
        rgb: `${r},${g},${b}`,
        width: (0.95 + Math.sin(lane * Math.PI) * 1.15) * (isLight ? 1.18 : 1),
        alpha: 0.22 + Math.sin(lane * Math.PI) * 0.22,
      }
    })

    // Directional flowing luminous fiber filaments riding along the trajectory (calm, unhurried speed)
    const strands = Array.from({ length: variant === 'get' ? 160 : 120 }, () => {
      const lane = rand()
      const [r, g, b] = sampleSpectrum(lane, isLight)
      return {
        lane,
        rgb: `${r},${g},${b}`,
        offset: rand(),
        len: 0.07 + rand() * 0.145,
        speed: 0.055 + rand() * 0.095,
        width: (0.85 + rand() * 1.55) * (isLight ? 1.12 : 1),
        alpha: 0.30 + rand() * 0.58,
        spread: lane - 0.5,
      }
    })

    const resize = () => {
      const rect = canvas.getBoundingClientRect()
      w = Math.max(320, rect.width)
      h = Math.max(480, rect.height)
      dpr = Math.min(window.devicePixelRatio || 1, 2)
      canvas.width = Math.round(w * dpr)
      canvas.height = Math.round(h * dpr)
      ctx.setTransform(dpr, 0, 0, dpr, 0, 0)
    }

    resize()
    window.addEventListener('resize', resize)

    const draw = (nowMs) => {
      const now = nowMs * 0.001
      const t = reduced ? 0 : now
      smoothGain += (ctrlRef.current.gain - smoothGain) * 0.06

      // Unhurried, weighted scroll-driven rainbow trajectory entrance & exit
      const host = canvas.parentElement || canvas
      const rect = host.getBoundingClientRect()
      const vh = window.innerHeight || 900
      const s = clamp01((vh - rect.top) / Math.max(1, vh + rect.height))

      const rawEnter = variant === 'get' ? clamp01((s - 0.04) / 0.58) : clamp01((s - 0.02) / 0.56)
      const targetEnter = 1 - Math.pow(1 - rawEnter, 2.05)
      const targetHead = targetEnter
      const rawExit = variant === 'get' ? 0 : clamp01((s - 0.52) / 0.44)
      const targetTail = rawExit * rawExit * (3 - 2 * rawExit)

      const lerp = reduced || !initialized ? 1 : 0.055
      smoothEnter += (targetEnter - smoothEnter) * lerp
      smoothHead += (targetHead - smoothHead) * lerp
      smoothTail += (targetTail - smoothTail) * lerp
      smoothScroll += (s - smoothScroll) * lerp
      initialized = true

      ctx.clearRect(0, 0, w, h)
      ctx.save()
      ctx.lineCap = 'round'

      if (variant === 'get') {
        // Left-to-right sweeping rainbow horizon arch embracing the Download CTA
        if (smoothEnter > 0.01) {
          const cx = w * 0.5
          const rBase = Math.max(w * 0.52, 620) + (1 - smoothEnter) * 44
          const cy = h * 0.56 + rBase - 28 + (1 - smoothEnter) * 32
          const band = Math.min(136, w * 0.105) * (0.62 + 0.38 * smoothEnter)

          const ARC_MIN = -0.74
          const ARC_MAX = 0.74
          const ARC_SPAN = ARC_MAX - ARC_MIN
          const tailA = ARC_MIN
          const headA = ARC_MIN + ARC_SPAN * smoothEnter
          const tailRad = -Math.PI / 2 + tailA
          const headRad = -Math.PI / 2 + headA
          const xTail = cx + Math.cos(tailRad) * rBase
          const yTail = cy + Math.sin(tailRad) * rBase
          const xHead = cx + Math.cos(headRad) * rBase
          const yHead = cy + Math.sin(headRad) * rBase
          const isDrawingIn = smoothEnter < 0.985

          // Atmospheric prism bloom along the drawn arc
          ctx.save()
          if (isLight) ctx.globalCompositeOperation = 'multiply'
          ctx.beginPath()
          ctx.arc(cx, cy, rBase, tailRad, headRad)
          const bloom = ctx.createLinearGradient(xTail, yTail, xHead, yHead)
          if (isLight) {
            bloom.addColorStop(0, 'rgba(239,68,68,0)')
            bloom.addColorStop(0.22, 'rgba(249,115,22,0.22)')
            bloom.addColorStop(0.45, 'rgba(234,179,8,0.20)')
            bloom.addColorStop(0.68, 'rgba(6,182,212,0.22)')
            bloom.addColorStop(0.86, 'rgba(139,92,246,0.20)')
            bloom.addColorStop(1, 'rgba(139,92,246,0)')
          } else {
            bloom.addColorStop(0, 'rgba(236,76,58,0)')
            bloom.addColorStop(0.28, 'rgba(244,134,54,0.15)')
            bloom.addColorStop(0.58, 'rgba(58,178,194,0.17)')
            bloom.addColorStop(1, 'rgba(148,94,214,0)')
          }
          ctx.strokeStyle = bloom
          ctx.lineWidth = band * (isLight ? 0.88 : 0.78)
          ctx.filter = 'blur(22px)'
          ctx.stroke()
          ctx.restore()

          // Continuous spectral trajectory rails
          ctx.globalCompositeOperation = isLight ? 'multiply' : 'lighter'
          for (let i = 0; i < rails.length; i++) {
            const rl = rails[i]
            const r = rBase + rl.spread * band
            const baseA = rl.alpha * smoothEnter * (0.65 + 0.35 * smoothGain) * (isLight ? 0.60 : 0.64)
            const g = ctx.createLinearGradient(xTail, yTail, xHead, yHead)
            g.addColorStop(0, `rgba(${rl.rgb},0)`)
            g.addColorStop(0.16, `rgba(${rl.rgb},${(baseA * 0.75).toFixed(3)})`)
            g.addColorStop(0.55, `rgba(${rl.rgb},${baseA.toFixed(3)})`)
            g.addColorStop(0.88, `rgba(${rl.rgb},${(baseA * (isDrawingIn ? 1.25 : 0.72)).toFixed(3)})`)
            g.addColorStop(1, `rgba(${rl.rgb},${(isDrawingIn ? baseA * 0.25 : 0).toFixed(3)})`)
            ctx.strokeStyle = g
            ctx.lineWidth = rl.width * (0.95 + 0.2 * (smoothGain - 1))
            ctx.beginPath()
            ctx.arc(cx, cy, r, tailRad, headRad)
            ctx.stroke()
          }

          // Directional left-to-right flowing fiber filaments
          if (isLight) ctx.globalCompositeOperation = 'source-over'
          for (let i = 0; i < strands.length; i++) {
            const st = strands[i]
            let a0 = (st.offset - 0.5) * ARC_SPAN + t * st.speed * 0.20
            a0 = ((((a0 - ARC_MIN) % ARC_SPAN) + ARC_SPAN) % ARC_SPAN) + ARC_MIN
            const rawA1 = a0 + st.len * 0.72
            const c0 = Math.max(tailA, a0)
            const c1 = Math.min(headA, rawA1)
            if (c1 <= c0) continue

            const mid = (c0 + c1) * 0.5
            const fade = Math.max(0, 1 - Math.pow(Math.abs(mid) / 0.73, 2.1))
            const headEnv = isDrawingIn ? clamp01((headA - mid) / 0.14 + 0.35) : clamp01((headA - mid) / 0.12)
            const tipBoost = isDrawingIn && headA - mid < 0.16 ? 1.38 : 1
            const a = Math.min(
              1,
              st.alpha * fade * headEnv * tipBoost * smoothEnter * (0.58 + 0.42 * smoothGain) * (isLight ? 0.66 : 0.84)
            )
            if (a <= 0.02) continue
            ctx.strokeStyle = `rgba(${st.rgb},${a.toFixed(3)})`
            ctx.lineWidth = st.width * (0.9 + 0.25 * (smoothGain - 1))
            ctx.beginPath()
            ctx.arc(cx, cy, rBase + st.spread * band, -Math.PI / 2 + c0, -Math.PI / 2 + c1)
            ctx.stroke()
          }

          // Luminous leading wavefront while painting left-to-right
          if (smoothEnter > 0.03 && smoothEnter < 0.97) {
            const leadFade = Math.sin(smoothEnter * Math.PI)
            const leadR = band * 0.72
            const lg = ctx.createRadialGradient(xHead, yHead, 2, xHead, yHead, leadR)
            if (isLight) {
              lg.addColorStop(0, `rgba(255,255,255,${(0.72 * leadFade).toFixed(3)})`)
              lg.addColorStop(0.35, `rgba(249,115,22,${(0.28 * leadFade).toFixed(3)})`)
              lg.addColorStop(1, 'rgba(37,99,235,0)')
            } else {
              lg.addColorStop(0, `rgba(255,248,238,${(0.42 * leadFade).toFixed(3)})`)
              lg.addColorStop(1, 'rgba(120,200,255,0)')
            }
            ctx.fillStyle = lg
            ctx.beginPath()
            ctx.arc(xHead, yHead, leadR, 0, Math.PI * 2)
            ctx.fill()
          }
        }

        // Expanding spectral shockwave on click
        const age = now - ctrlRef.current.pulseAt
        if (age >= 0 && age < 1.6) {
          const p = age / 1.6
          const ease = 1 - Math.pow(1 - p, 3)
          ctx.beginPath()
          ctx.arc(w * 0.5, h * 0.54, 48 + ease * Math.max(w * 0.44, 420), 0, Math.PI * 2)
          ctx.strokeStyle = isLight
            ? `rgba(37,99,235,${((1 - p) * 0.52).toFixed(3)})`
            : `rgba(220,238,255,${((1 - p) * 0.65).toFixed(3)})`
          ctx.lineWidth = 2.4 * (1 - p) + 0.5
          ctx.stroke()
        }
      } else if (smoothHead - smoothTail > 0.015) {
        // Connected S-curve trajectory handoffs across Chapters 2 -> 3 -> 4
        const sway = (smoothScroll - 0.5) * 34
        let p0, p1, p2, p3
        if (variant === 'workflow') {
          // Ch 2: enters upper-right (catches Hero exit) -> sweeps to bottom-left
          p0 = [w * 0.80 + sway * 0.4, -22]
          p1 = [w * 0.86 + sway, h * 0.30]
          p2 = [w * 0.16 - sway * 0.8, h * 0.62]
          p3 = [w * 0.22 + sway * 0.2, h + 22]
        } else if (variant === 'spotlight') {
          // Ch 3: enters upper-left (catches Ch 2 exit) -> sweeps to bottom-right
          p0 = [w * 0.22 - sway * 0.4, -22]
          p1 = [w * 0.16 - sway, h * 0.30]
          p2 = [w * 0.84 + sway * 0.8, h * 0.62]
          p3 = [w * 0.78 - sway * 0.2, h + 22]
        } else {
          // Ch 4: enters upper-right (catches Ch 3 exit) -> sweeps to bottom-center
          p0 = [w * 0.78 + sway * 0.4, -22]
          p1 = [w * 0.82 + sway, h * 0.28]
          p2 = [w * 0.24 - sway * 0.7, h * 0.64]
          p3 = [w * 0.50 + sway * 0.2, h + 22]
        }

        const spreadScale =
          0.48 + 0.52 * Math.sin(Math.min(1, smoothHead) * Math.PI * 0.5) * (1 - smoothTail * 0.38)
        const ribbonW = Math.min(156, w * 0.115) * spreadScale
        const scrollFlow = smoothScroll * 0.42
        const isDrawingIn = smoothHead < 0.985

        const [xTail, yTail] = cubicPtAndNormal(p0, p1, p2, p3, smoothTail)
        const [xHead, yHead] = cubicPtAndNormal(p0, p1, p2, p3, smoothHead)

        // Layer A: Soft atmospheric prism bloom following the exact S-curve trajectory
        ctx.save()
        if (isLight) ctx.globalCompositeOperation = 'multiply'
        ctx.beginPath()
        const bloomSteps = 26
        for (let k = 0; k <= bloomSteps; k++) {
          const u = smoothTail + ((smoothHead - smoothTail) * k) / bloomSteps
          const [x, y] = cubicPtAndNormal(p0, p1, p2, p3, u)
          if (k === 0) ctx.moveTo(x, y)
          else ctx.lineTo(x, y)
        }
        const bloomGrad = ctx.createLinearGradient(xTail, yTail, xHead, yHead)
        if (isLight) {
          bloomGrad.addColorStop(0, 'rgba(239,68,68,0)')
          bloomGrad.addColorStop(0.22, 'rgba(249,115,22,0.20)')
          bloomGrad.addColorStop(0.45, 'rgba(16,185,129,0.18)')
          bloomGrad.addColorStop(0.70, 'rgba(37,99,235,0.22)')
          bloomGrad.addColorStop(0.88, 'rgba(139,92,246,0.18)')
          bloomGrad.addColorStop(1, 'rgba(139,92,246,0)')
        } else {
          bloomGrad.addColorStop(0, 'rgba(236,76,58,0)')
          bloomGrad.addColorStop(0.25, 'rgba(244,134,54,0.13)')
          bloomGrad.addColorStop(0.55, 'rgba(58,178,194,0.15)')
          bloomGrad.addColorStop(1, 'rgba(148,94,214,0)')
        }
        ctx.strokeStyle = bloomGrad
        ctx.lineWidth = ribbonW * (isLight ? 0.94 : 0.86)
        ctx.filter = 'blur(24px)'
        ctx.stroke()
        ctx.restore()

        // Layer B: 12 continuous silky spectral guide rails along perpendicular normal offsets
        ctx.globalCompositeOperation = isLight ? 'multiply' : 'lighter'
        const railSteps = 32
        for (let i = 0; i < rails.length; i++) {
          const rl = rails[i]
          const offsetPx = rl.spread * ribbonW
          const baseA = rl.alpha * (isLight ? 0.58 : 0.62)
          const g = ctx.createLinearGradient(xTail, yTail, xHead, yHead)
          g.addColorStop(0, `rgba(${rl.rgb},0)`)
          g.addColorStop(0.14, `rgba(${rl.rgb},${(baseA * 0.72).toFixed(3)})`)
          g.addColorStop(0.52, `rgba(${rl.rgb},${baseA.toFixed(3)})`)
          g.addColorStop(0.86, `rgba(${rl.rgb},${(baseA * (isDrawingIn ? 1.28 : 0.72)).toFixed(3)})`)
          g.addColorStop(1, `rgba(${rl.rgb},${(isDrawingIn ? baseA * 0.25 : 0).toFixed(3)})`)
          ctx.strokeStyle = g
          ctx.lineWidth = rl.width
          ctx.beginPath()
          for (let k = 0; k <= railSteps; k++) {
            const u = smoothTail + ((smoothHead - smoothTail) * k) / railSteps
            const [x, y, nx, ny] = cubicPtAndNormal(p0, p1, p2, p3, u)
            const px = x + nx * offsetPx
            const py = y + ny * offsetPx
            if (k === 0) ctx.moveTo(px, py)
            else ctx.lineTo(px, py)
          }
          ctx.stroke()
        }

        // Layer C: Directional flowing luminous fiber filaments gliding down the trajectory
        if (isLight) ctx.globalCompositeOperation = 'source-over'
        for (let i = 0; i < strands.length; i++) {
          const st = strands[i]
          const u0 = ((st.offset + t * st.speed + scrollFlow) % 1.22) - 0.16
          const u1 = u0 + st.len
          const aStart = Math.max(smoothTail, u0)
          const aEnd = Math.min(smoothHead, u1)
          if (aEnd <= aStart) continue

          const mid = (aStart + aEnd) * 0.5
          const fade = Math.sin(clamp01(mid) * Math.PI)
          const headEnv = isDrawingIn ? clamp01((smoothHead - mid) / 0.16 + 0.35) : 1
          const tailEnv = smoothTail <= 0.01 ? 1 : clamp01((mid - smoothTail) / 0.16 + 0.2)
          const headBoost = isDrawingIn && smoothHead - mid < 0.13 ? 1.42 : 1
          const a = Math.min(
            1,
            st.alpha * fade * headEnv * tailEnv * headBoost * (isLight ? 0.66 : 0.78)
          )
          if (a <= 0.02) continue

          const offsetPx = st.spread * ribbonW
          ctx.strokeStyle = `rgba(${st.rgb},${a.toFixed(3)})`
          ctx.lineWidth = st.width * (headBoost > 1 ? 1.18 : 1)
          ctx.beginPath()
          for (let k = 0; k <= 10; k++) {
            const u = aStart + ((aEnd - aStart) * k) / 10
            const [x, y, nx, ny] = cubicPtAndNormal(p0, p1, p2, p3, u)
            const px = x + nx * offsetPx
            const py = y + ny * offsetPx
            if (k === 0) ctx.moveTo(px, py)
            else ctx.lineTo(px, py)
          }
          ctx.stroke()
        }

        // Layer D: Luminous leading wavefront crest while the S-curve draws downward
        if (smoothHead > 0.04 && smoothHead < 0.96) {
          const leadFade = Math.sin(smoothHead * Math.PI) * (1 - smoothTail)
          const leadR = ribbonW * 0.68
          const lg = ctx.createRadialGradient(xHead, yHead, 2, xHead, yHead, leadR)
          if (isLight) {
            lg.addColorStop(0, `rgba(255,255,255,${(0.70 * leadFade).toFixed(3)})`)
            lg.addColorStop(0.35, `rgba(249,115,22,${(0.28 * leadFade).toFixed(3)})`)
            lg.addColorStop(1, 'rgba(37,99,235,0)')
          } else {
            lg.addColorStop(0, `rgba(255,248,238,${(0.42 * leadFade).toFixed(3)})`)
            lg.addColorStop(1, 'rgba(120,200,255,0)')
          }
          ctx.fillStyle = lg
          ctx.beginPath()
          ctx.arc(xHead, yHead, leadR, 0, Math.PI * 2)
          ctx.fill()
        }
      }

      ctx.restore()
      if (!reduced) rafId = requestAnimationFrame(draw)
    }

    rafId = requestAnimationFrame(draw)
    return () => {
      cancelAnimationFrame(rafId)
      window.removeEventListener('resize', resize)
    }
  }, [theme, variant])

  return <canvas ref={ref} className="chapter-canvas" aria-hidden="true" />
}

/**
 * Chapter 2 (100vh): Handy Everyday File Workflows — Folder Diff, Smart Cleanup & Zero-Extract Archives
 * Honest, practical capabilities built directly into Finder X without exaggerated benchmark claims.
 */
const ARCHIVE_SAMPLES = [
  {
    id: 'zip',
    name: 'Review-package.zip',
    format: 'ZIP · libarchive',
    encrypted: false,
    size: '48.2 MB',
    entries: [
      { name: 'README.md', kind: 'md', size: '4.2 KB' },
      { name: 'brand-guide.pdf', kind: 'pdf', size: '18.6 MB' },
      { name: 'assets/', kind: 'dir', size: '24.8 MB' },
      { name: 'assets/hero-dark.png', kind: 'image', size: '6.4 MB' },
      { name: 'release.sh', kind: 'script', size: '1.8 KB' },
    ],
  },
  {
    id: 'zst',
    name: 'Release-v0.7.3.tar.zst',
    format: 'TAR.ZST · libarchive',
    encrypted: false,
    size: '16.4 MB',
    entries: [
      { name: 'Finder X.app/', kind: 'dir', size: '15.9 MB' },
      { name: 'CHANGELOG.md', kind: 'md', size: '12.4 KB' },
      { name: 'SHA256SUMS.txt', kind: 'text', size: '620 B' },
      { name: 'Casks/finder-x.rb', kind: 'code', size: '1.4 KB' },
    ],
  },
  {
    id: '7z',
    name: 'Design-Backup.7z',
    format: '7Z · AES-256',
    encrypted: true,
    size: '620 MB',
    entries: [
      { name: 'Keynote-Deck.key', kind: 'file', size: '210 MB' },
      { name: 'Icon-Sources/', kind: 'dir', size: '340 MB' },
      { name: 'Palette-Tokens.json', kind: 'code', size: '18 KB' },
      { name: 'Export-Checklist.md', kind: 'md', size: '3.1 KB' },
    ],
  },
]

export function StorageChapter({ language, theme, onOpenInHero }) {
  const t = (zh, en) => (language === 'en' ? en : zh)
  const [sub, setSub] = useState('diff') // diff | cleanup | archive
  const [rows, setRows] = useState(() => diffInitial.map((r) => ({ ...r })))
  const [onlyDiff, setOnlyDiff] = useState(false)
  const [cleanCat, setCleanCat] = useState('all')
  const [checkedClean, setCheckedClean] = useState(() => cleanupData.filter((i) => i.safe).map((i) => i.id))
  const [archiveId, setArchiveId] = useState('zip')

  const syncRow = (id, dir) => {
    setRows((old) =>
      old.map((r) =>
        r.id === id
          ? {
              ...r,
              left: dir === 'right' ? r.left : r.right,
              right: dir === 'right' ? r.left : r.right,
              state: 'same',
            }
          : r
      )
    )
  }

  const visibleDiff = rows.filter((r) => !onlyDiff || r.state !== 'same')
  const diffCount = rows.filter((r) => r.state !== 'same').length

  const visibleClean = cleanupData.filter((i) => cleanCat === 'all' || i.cat === cleanCat)
  const selectedCleanBytes = cleanupData
    .filter((i) => checkedClean.includes(i.id) && i.safe)
    .reduce((sum, i) => sum + i.bytes, 0)
  const toggleClean = (id) =>
    setCheckedClean((prev) => (prev.includes(id) ? prev.filter((x) => x !== id) : [...prev, id]))

  const activeArchive = ARCHIVE_SAMPLES.find((a) => a.id === archiveId) || ARCHIVE_SAMPLES[0]

  const heading = {
    diff: t('双向目录对比，顺手单项同步', 'Two-way folder diff & one-click sync'),
    cleanup: t('开发缓存与构建产物，一眼看清再清理', 'Spot dev caches & build artifacts clearly'),
    archive: t('压缩包免解压直览，不留临时碎片', 'Browse archives directly without extracting'),
  }[sub]

  const footnote = {
    diff: t(
      '无需打开命令行 diff 或第三方工具，直接在工作区对比两个目录的增删改，按需将单个文件同步到左或右侧。',
      'Compare two folders side by side right inside Finder X and sync individual files left or right without extra tools.'
    ),
    cleanup: t(
      '区分安全可清的开发缓存、项目构建产物与受保护目录，清理前清晰展示路径与占用，避免误删个人文件。',
      'Separates safe developer caches and build artifacts from protected items so you always see paths and sizes first.'
    ),
    archive: t(
      '基于原生 libarchive 直读 zip / 7z / rar / tar.zst 目录结构，加密归档可搭配钥匙串密码本静默解锁。',
      'Powered by native libarchive to inspect zip, 7z, rar, and tar.zst trees directly, with Keychain vault support for encrypted archives.'
    ),
  }[sub]

  return (
    <section className="chapter chapter-workflow" id="storage">
      <SectionStreamCanvas theme={theme} variant="workflow" />

      <div className="chapter-head">
        <h2>{heading}</h2>
      </div>

      {sub === 'diff' && (
        <div className="obsidian-window diff-obsidian lit">
          <div className="obsidian-bar">
            <span className="obsidian-dots">
              <i />
              <i />
              <i />
            </span>
            <span className="obsidian-path">
              <Folder size={14} /> Release A &nbsp;⇄&nbsp; <Folder size={14} /> Release B
            </span>
            <div className="wf-bar-actions">
              <button
                type="button"
                className={`wf-pill-btn ${onlyDiff ? 'active' : ''}`}
                onClick={() => setOnlyDiff((x) => !x)}
              >
                {t(`仅看差异 (${diffCount})`, `Differences (${diffCount})`)}
              </button>
              {diffCount < diffInitial.filter((r) => r.state !== 'same').length && (
                <button
                  type="button"
                  className="wf-pill-btn"
                  onClick={() => setRows(diffInitial.map((x) => ({ ...x })))}
                >
                  <RotateCcw size={12} /> {t('重置', 'Reset')}
                </button>
              )}
            </div>
          </div>
          <div className="diff-showcase-rows">
            {visibleDiff.map((r) => (
              <div key={r.id} className={`diff-showcase-row ${r.state}`}>
                <span className="diff-side">{r.left ? `${r.name} · ${r.left}` : '—'}</span>
                <span className="diff-mid">
                  <span className={`diff-pill ${r.state}`}>
                    {r.state === 'same'
                      ? t('已一致', 'Synced')
                      : r.state === 'changed'
                        ? t('内容不同', 'Modified')
                        : r.state === 'left'
                          ? t('仅左侧', 'Left only')
                          : t('仅右侧', 'Right only')}
                  </span>
                  {r.left && r.state !== 'same' && (
                    <button type="button" title={t('同步到右侧', 'Sync right')} onClick={() => syncRow(r.id, 'right')}>
                      <ArrowRight size={13} />
                    </button>
                  )}
                  {r.right && r.state !== 'same' && (
                    <button type="button" title={t('同步到左侧', 'Sync left')} onClick={() => syncRow(r.id, 'left')}>
                      <ArrowLeft size={13} />
                    </button>
                  )}
                </span>
                <span className="diff-side right">{r.right ? `${r.name} · ${r.right}` : '—'}</span>
              </div>
            ))}
            {!visibleDiff.length && (
              <div className="prism-empty">{t('两侧目录已完全一致', 'Both folders are completely in sync')}</div>
            )}
          </div>
          <div className="prism-foot">
            <span>{t('点击中间箭头即可体验单项同步', 'Click the center arrows to sync individual files')}</span>
            <span>{t(`${diffCount} 处差异`, `${diffCount} differences`)}</span>
          </div>
        </div>
      )}

      {sub === 'cleanup' && (
        <div className="obsidian-window wf-stage lit">
          <div className="obsidian-bar">
            <span className="obsidian-dots">
              <i />
              <i />
              <i />
            </span>
            <span className="obsidian-path">
              <Sparkles size={14} className="accent" /> {t('智能空间清理 · 规则分类 + 安全保护', 'Smart Cleanup · Categorized & Safe')}
            </span>
            <span className="obsidian-badge ok">
              {t('已选可释放', 'Selected')} {formatSize(selectedCleanBytes)}
            </span>
          </div>
          <div className="wf-filter-bar">
            {[
              ['all', t('全部项目', 'All')],
              ['dev', t('开发者缓存', 'Dev Caches')],
              ['browser', t('浏览器缓存', 'Browser')],
              ['logs', t('系统日志', 'Logs')],
            ].map(([id, label]) => (
              <button
                key={id}
                type="button"
                className={`wf-pill-btn ${cleanCat === id ? 'active' : ''}`}
                onClick={() => setCleanCat(id)}
              >
                {label}
              </button>
            ))}
          </div>
          <div className="wf-clean-list">
            {visibleClean.map((item) => {
              const checked = checkedClean.includes(item.id)
              return (
                <label key={item.id} className={`wf-clean-row ${!item.safe ? 'protected' : ''}`}>
                  <input
                    type="checkbox"
                    checked={checked}
                    disabled={!item.safe}
                    onChange={() => toggleClean(item.id)}
                  />
                  <span className="wf-clean-info">
                    <strong>{item.name}</strong>
                    <small>{item.path}</small>
                  </span>
                  <span className={`wf-safety-pill ${item.safe ? 'safe' : 'guard'}`}>
                    {item.safe ? t('安全可清', 'Safe') : t('受保护', 'Protected')}
                  </span>
                  <span className="wf-clean-size">{formatSize(item.bytes)}</span>
                </label>
              )
            })}
          </div>
          <div className="prism-foot">
            <span>{t('仅展示演示数据，不会扫描或删除本机文件', 'Sample preview only — never touches local files')}</span>
            <span>{t('支持移至废纸篓与一键撤销', 'Trash-first & undoable')}</span>
          </div>
        </div>
      )}

      {sub === 'archive' && (
        <div className="obsidian-window wf-stage lit">
          <div className="obsidian-bar">
            <span className="obsidian-dots">
              <i />
              <i />
              <i />
            </span>
            <span className="obsidian-path">
              <Archive size={14} className="accent" /> {activeArchive.name}
            </span>
            <span className="obsidian-badge">
              {activeArchive.encrypted ? (
                <><Lock size={11} /> {t('钥匙串自动解密', 'Keychain Vault')}</>
              ) : (
                activeArchive.format
              )}
            </span>
          </div>
          <div className="wf-filter-bar">
            {ARCHIVE_SAMPLES.map((arc) => (
              <button
                key={arc.id}
                type="button"
                className={`wf-pill-btn ${arc.id === activeArchive.id ? 'active' : ''}`}
                onClick={() => setArchiveId(arc.id)}
              >
                <Archive size={12} />
                <span>{arc.name}</span>
              </button>
            ))}
          </div>
          <div className="wf-archive-tree">
            {activeArchive.entries.map((ent) => (
              <div key={ent.name} className="wf-archive-row">
                <span className="wf-archive-name">
                  {ent.kind === 'dir' ? (
                    <Folder size={14} className="accent" />
                  ) : (
                    <FileGlyph file={{ name: ent.name, type: ent.kind }} />
                  )}
                  <span>{ent.name}</span>
                </span>
                <span className="wf-archive-size">{ent.size}</span>
              </div>
            ))}
          </div>
          <div className="prism-foot">
            <span>{t(`包体 ${activeArchive.size} · ${activeArchive.entries.length} 项 · 免解压直览`, `Archive ${activeArchive.size} · ${activeArchive.entries.length} entries · zero extraction`)}</span>
            <span>Space {t('直接预览内部文件', 'to preview entries')}</span>
          </div>
        </div>
      )}

      <div className="winged-grid wf-winged-grid" role="tablist" aria-label={t('空间与文件能力', 'Space and file workflows')}>
        <WingedActionButton
          title={t('双向目录对比', 'Folder Diff')}
          caption={t('差异筛选 · 单项同步', 'Filter diffs · 1-click sync')}
          active={sub === 'diff'}
          onClick={() => setSub('diff')}
        />
        <WingedActionButton
          title={t('智能空间清理', 'Smart Cleanup')}
          caption={t('开发缓存 · 构建产物', 'Dev caches · Build artifacts')}
          active={sub === 'cleanup'}
          onClick={() => setSub('cleanup')}
        />
        <WingedActionButton
          title={t('免解压直览', 'Zero-Extract')}
          caption={t('zip · 7z · rar · tar.zst', 'zip · 7z · rar · tar.zst')}
          active={sub === 'archive'}
          onClick={() => setSub('archive')}
        />
      </div>

      <p className="chapter-footnote">{footnote}</p>

      <div className="chapter-quiet-switch">
        <button
          type="button"
          onClick={() => onOpenInHero(sub === 'cleanup' ? 'cleanup' : sub === 'archive' ? 'workspace' : 'diff')}
        >
          {t('在顶部完整沙盒体验', 'Open in top sandbox')} ↗
        </button>
      </div>
    </section>
  )
}

/**
 * Chapter 3 (100vh): Instant Global Spotlight, Preview & File Shelf
 */
export function SpotlightChapter({ language, theme, onOpenInHero }) {
  const t = (zh, en) => (language === 'en' ? en : zh)
  const [sub, setSub] = useState('spotlight')
  const [query, setQuery] = useState('Brand')
  const [activeIdx, setActiveIdx] = useState(0)
  const [qlIdx, setQlIdx] = useState(0)
  const [qlView, setQlView] = useState('rendered')
  const [ctxTags, setCtxTags] = useState(['#007aff'])
  const [ctxHoveredTag, setCtxHoveredTag] = useState(null)
  const [ctxNote, setCtxNote] = useState('')
  const qlSamples = ['readme', 'preview-html', 'release-script', 'zip']
    .map((id) => initialFiles.find((f) => f.id === id))
    .filter(Boolean)
  const qlFile = qlSamples[qlIdx % qlSamples.length] || qlSamples[0]

  const presets = [
    { q: 'Brand', label: 'Brand', capZh: '全盘文件检索', capEn: 'Instant file match', mono: false },
    { q: '1024*24', label: '1024*24', capZh: '实时算式计算', capEn: 'Live math eval', mono: true },
    { q: 'port 8080', label: 'port 8080', capZh: '端口占用查杀', capEn: 'Inspect & kill port', mono: true },
    { q: 'ts', label: 'ts', capZh: '时间戳与编码转换', capEn: 'Unix timestamp', mono: true },
  ]
  const cmdResult = evalSpotlightCommand(query, t)

  const results = initialFiles
    .filter(
      (f) =>
        f.id !== 'home' &&
        f.parent !== 'trash' &&
        (f.name + ' ' + (f.content || '')).toLowerCase().includes(query.toLowerCase())
    )
    .slice(0, 7)

  const selected = results[Math.min(activeIdx, Math.max(0, results.length - 1))] || results[0]

  return (
    <section className="chapter chapter-spotlight" id="spotlight">
      <SectionStreamCanvas theme={theme} variant="spotlight" />

      <div className="chapter-head">
        <h2>{t('搜索整台 Mac', 'Search your entire Mac')}</h2>
      </div>

      {sub === 'spotlight' && (
        <>
          <div className="obsidian-window spotlight-stage lit">
            <div className="prism-search-bar">
              <Search size={17} className="accent" />
              <input
                value={query}
                onChange={(e) => {
                  setQuery(e.target.value)
                  setActiveIdx(0)
                }}
                placeholder={t('搜文件、算式 1024*24、port 8080 或 ts…', 'Search files, 1024*24, port 8080, or ts…')}
                aria-label={t('搜索演示', 'Search showcase')}
              />
              <kbd className="prism-kbd-hint">⌥ Space</kbd>
            </div>
            {cmdResult && (
              <div className="spot-cmd-banner showcase-cmd">
                <div className="spot-cmd-main">
                  <span className="spot-cmd-badge">{cmdResult.badge}</span>
                  <strong>{cmdResult.title}</strong>
                  <small>{cmdResult.detail}</small>
                </div>
                <span className="spot-cmd-hint">{t('实时指令面板', 'Command Palette')}</span>
              </div>
            )}

            <div className="prism-spot-body">
              <div className="prism-spot-list">
                <div className="prism-list-head">
                  <span>{t('名称', 'Name')}</span>
                  <span>{t('位置', 'Location')}</span>
                  <span>{t('大小', 'Size')}</span>
                </div>
                {results.map((f, i) => {
                  const parentName = initialFiles.find((x) => x.id === f.parent)?.name || 'Macintosh HD'
                  return (
                    <button
                      key={f.id}
                      type="button"
                      className={`prism-spot-row ${selected?.id === f.id ? 'selected' : ''}`}
                      onClick={() => setActiveIdx(i)}
                    >
                      <span className="prism-row-name">
                        <FileGlyph file={f} />
                        <strong>{f.name}</strong>
                      </span>
                      <span className="prism-row-loc">{parentName}</span>
                      <span className="prism-row-size">{formatSize(treeSize(initialFiles, f.id))}</span>
                    </button>
                  )
                })}
                {!results.length && (
                  <div className="prism-empty">{t('没有匹配结果，试试下方预设指令', 'No matches — try a preset below')}</div>
                )}
              </div>

              <aside className="prism-spot-preview">
                {selected ? (
                  <>
                    <div className="prism-preview-thumb">
                      {selected.visual ? (
                        <Artwork variant={selected.visual} />
                      ) : selected.content ? (
                        <pre>{selected.content}</pre>
                      ) : (
                        <FileGlyph file={selected} large />
                      )}
                    </div>
                    <h4>{selected.name}</h4>
                    <dl>
                      <dt>{t('修改日期', 'Modified')}</dt>
                      <dd>{selected.modified || '—'}</dd>
                      <dt>{t('大小', 'Size')}</dt>
                      <dd>{formatSize(treeSize(initialFiles, selected.id))}</dd>
                    </dl>
                  </>
                ) : null}
              </aside>
            </div>
            <div className="prism-foot">
              <span>{t(`找到 ${results.length} 项 · 索引耗时 1.4 ms`, `${results.length} matches · 1.4 ms`)}</span>
              <span>⌥ Space</span>
            </div>
          </div>

          <div className="winged-grid spot-winged-grid" role="group" aria-label={t('聚焦快捷示例', 'Spotlight quick presets')}>
            {presets.map((p) => (
              <WingedActionButton
                key={p.q}
                title={p.label}
                caption={t(p.capZh, p.capEn)}
                mono={p.mono}
                active={query.toLowerCase() === p.q.toLowerCase()}
                onClick={() => {
                  setQuery(p.q)
                  setActiveIdx(0)
                }}
              />
            ))}
          </div>

          <p className="chapter-footnote">
            {t(
              '内置 SQLite FTS5 全文索引与即时指令引擎，支持拼音首字母、算式、端口进程与时间戳，全部在本地毫秒响应。',
              'Local SQLite FTS5 index & command engine for files, math, ports, and timestamps — 100% offline in milliseconds.'
            )}
          </p>
        </>
      )}

      {sub === 'shelf' && (
        <div className="obsidian-window flow-stage lit">
          <div className="flow-grid">
            {['hero', 'brand', 'notes', 'poster'].map((id, idx) => {
              const f = initialFiles.find((x) => x.id === id)
              if (!f) return null
              return (
                <div key={id} className="flow-card">
                  <div className="flow-thumb">
                    {f.visual ? <Artwork variant={f.visual} /> : <FileGlyph file={f} large />}
                  </div>
                  <strong>{f.name}</strong>
                  <span>{idx === 0 ? t('已固定 · 跨桌面随行', 'Pinned · follows spaces') : t('拖入即可跨目录中转', 'Drag across folders')}</span>
                </div>
              )
            })}
          </div>
          <div className="prism-foot">
            <span>{t('暂存架仅保存引用，不移动原文件', 'Shelf holds references only — originals untouched')}</span>
            <span>⌥ ⇧ S</span>
          </div>
        </div>
      )}

      {sub === 'quicklook' && qlFile && (
        <div className="obsidian-window ql-showcase lit">
          <div className="ql-sample-bar">
            <div className="ql-showcase-pills">
              {qlSamples.map((f, i) => (
                <button
                  key={f.id}
                  type="button"
                  className={i === qlIdx ? 'active' : ''}
                  onClick={() => {
                    setQlIdx(i)
                    setQlView('rendered')
                  }}
                >
                  <FileGlyph file={f} />
                  <span>{f.name}</span>
                </button>
              ))}
            </div>
          </div>
          <div className="ql-titlebar">
            <div className="ql-traffic">
              <span className="traffic traffic-red" />
              <span className="traffic traffic-yellow" />
              <span className="traffic traffic-green" />
            </div>
            <span className="ql-titlebar-name">{qlFile.name}</span>
            <span className="ql-titlebar-spacer" aria-hidden="true" />
          </div>
          <div className="ql-subbar">
            {['md', 'html'].includes(qlFile.type) && (
              <div className="ql-segmented" role="tablist" aria-label={t('预览模式', 'Preview mode')}>
                <button
                  type="button"
                  role="tab"
                  aria-selected={qlView === 'rendered'}
                  className={qlView === 'rendered' ? 'active' : ''}
                  onClick={() => setQlView('rendered')}
                >
                  {qlFile.type === 'html' ? t('网页', 'Web') : t('预览', 'Preview')}
                </button>
                <button
                  type="button"
                  role="tab"
                  aria-selected={qlView === 'source'}
                  className={qlView === 'source' ? 'active' : ''}
                  onClick={() => setQlView('source')}
                >
                  {t('源码', 'Source')}
                </button>
              </div>
            )}
            <span className="ql-format-label">
              {qlFile.type === 'md'
                ? 'Markdown'
                : qlFile.type === 'html'
                  ? 'HTML'
                  : qlFile.type === 'script'
                    ? t('Shell 脚本', 'Shell Script')
                    : t('压缩包', 'Archive')}
            </span>
            <span className="grow" />
            <div className="ql-showcase-controls">
              <button
                type="button"
                className="ql-step-btn"
                aria-label={t('上一个', 'Previous')}
                onClick={() => {
                  setQlIdx((i) => (i - 1 + qlSamples.length) % qlSamples.length)
                  setQlView('rendered')
                }}
              >
                <ArrowLeft size={13} />
              </button>
              <span className="ql-counter">
                {(qlIdx % qlSamples.length) + 1}/{qlSamples.length}
              </span>
              <button
                type="button"
                className="ql-step-btn"
                aria-label={t('下一个', 'Next')}
                onClick={() => {
                  setQlIdx((i) => (i + 1) % qlSamples.length)
                  setQlView('rendered')
                }}
              >
                <ArrowRight size={13} />
              </button>
            </div>
          </div>
          <div className="ql-showcase-body">
            <EnhancedPreviewBody file={qlFile} files={initialFiles} t={t} viewMode={qlView} />
          </div>
          <div className="prism-foot">
            <span>{t('Markdown · 安全 HTML · 代码脚本 · libarchive 免解压', 'Markdown · Safe HTML · Scripts · libarchive')}</span>
            <span>Space · ← →</span>
          </div>
        </div>
      )}

      {sub === 'context' && (
        <div className="obsidian-window ctx-showcase lit">
          <div className="ctx-showcase-stage">
            <div className="ctx-mock-list">
              {['Views', 'Services', 'Casks', 'release.sh'].map((name) => {
                const activeRow = name === 'Casks'
                return (
                  <div key={name} className={`ctx-mock-row ${activeRow ? 'selected' : ''}`}>
                    <span className="ctx-mock-name">
                      {name.includes('.') ? <FileGlyph file={{ name, type: 'script' }} /> : <Folder size={14} className="accent" />}
                      <span>{name}</span>
                      {activeRow && ctxTags.length > 0 && (
                        <span className="file-tag-dots">
                          {ctxTags.map((c) => (
                            <i key={c} style={{ background: c }} />
                          ))}
                        </span>
                      )}
                    </span>
                    <small>{activeRow ? t('右键已展开', 'Right-clicked') : t('今天', 'Today')}</small>
                  </div>
                )
              })}
              {ctxNote && <div className="ctx-feedback">{ctxNote}</div>}
            </div>

            <div className="fx-context-menu ctx-inline-menu" role="menu" aria-label={t('增强右键菜单预览', 'Enhanced context menu preview')}>
              <button type="button" onClick={() => setCtxNote(t('已剪切 Casks · 按 ⌘V 移动', 'Cut Casks · press ⌘V to move'))}>
                <span>{t('剪切', 'Cut')}</span>
                <kbd>⌘X</kbd>
              </button>
              <button type="button" onClick={() => setCtxNote(t('已复制路径：~/Documents/Github/FinderX/Casks', 'Copied path: ~/Documents/Github/FinderX/Casks'))}>
                <span>{t('复制路径 (Copy Path)', 'Copy Path')}</span>
                <kbd>⌥⌘C</kbd>
              </button>
              <button type="button" className="ctx-featured" onClick={() => setCtxNote(t('已创建 Casks.zip', 'Created Casks.zip'))}>
                <span>{t('压缩...', 'Compress...')}</span>
              </button>
              <button type="button" onClick={() => setCtxNote(t('已加入跨桌面文件暂存架', 'Added to File Shelf'))}>
                <span>{t('加入文件暂存架', 'Add to File Shelf')}</span>
              </button>
              <button type="button" onClick={() => setCtxNote(t('已打开目录双向对比', 'Opened Folder Diff'))}>
                <span>{t('与其他文件夹对比...', 'Compare with Folder...')}</span>
              </button>
              <div className="ctx-sep" />
              <div className="ctx-tags-row" onMouseLeave={() => setCtxHoveredTag(null)}>
                {CONTEXT_TAG_COLORS.map((tag) => {
                  const on = ctxTags.includes(tag.color)
                  return (
                    <button
                      key={tag.color}
                      type="button"
                      className={`ctx-tag-dot ${on ? 'active' : ''}`}
                      style={{ '--tag-color': tag.color }}
                      title={t(tag.zh, tag.en)}
                      aria-label={t(tag.zh, tag.en)}
                      onMouseEnter={() => setCtxHoveredTag({ ...tag, on })}
                      onFocus={() => setCtxHoveredTag({ ...tag, on })}
                      onClick={() => {
                        const nextOn = !on
                        setCtxTags((prev) => (prev.includes(tag.color) ? prev.filter((c) => c !== tag.color) : [...prev, tag.color]))
                        setCtxHoveredTag({ ...tag, on: nextOn })
                        setCtxNote(nextOn ? t(`已添加“${tag.zh}”标签`, `Added “${tag.en}” tag`) : t(`已移除“${tag.zh}”标签`, `Removed “${tag.en}” tag`))
                      }}
                    />
                  )
                })}
              </div>
              <button type="button" className={`ctx-tag-label-btn ${ctxHoveredTag ? 'previewing' : ''}`} onClick={() => setCtxNote(t('点击上方彩色圆点即可即时打标', 'Click any color dot above to tag'))}>
                <span>
                  {ctxHoveredTag
                    ? ctxHoveredTag.on
                      ? t(`移除“${ctxHoveredTag.zh}”`, `Remove “${ctxHoveredTag.en}”`)
                      : t(`添加“${ctxHoveredTag.zh}”`, `Add “${ctxHoveredTag.en}”`)
                    : t('标签...', 'Tags...')}
                </span>
              </button>
              <div className="ctx-sep" />
              <button type="button" onClick={() => setCtxNote(t('已在终端打开 Casks 目录', 'Opened Casks in Terminal'))}>
                <span>{t('在终端中打开此文件夹', 'Open in Terminal')}</span>
              </button>
              <button type="button" onClick={() => setCtxNote(t('已在 Cursor / VS Code 打开', 'Opened in Cursor / VS Code'))}>
                <span>{t('在编辑器打开', 'Open in Editor')}</span>
                <kbd>⌥⌘E</kbd>
              </button>
              <button type="button" onClick={() => setCtxNote(t('占用进程检测：0 个锁定句柄', 'Locking processes: 0 active handles'))}>
                <span>{t('查看占用进程...', 'Inspect Locking Processes...')}</span>
              </button>
              <div className="ctx-sep" />
              <button type="button" onClick={() => setCtxNote(t('F2 快速重命名', 'Quick rename (F2)'))}>
                <span>{t('重命名 (F2)', 'Rename (F2)')}</span>
              </button>
              <button type="button" className="ctx-danger" onClick={() => setCtxNote(t('彻底删除（支持二次确认保护）', 'Delete Permanently (with confirmation)'))}>
                <span>{t('彻底删除...', 'Delete Permanently...')}</span>
              </button>
            </div>
          </div>
          <div className="prism-foot">
            <span>{t('原生 FinderSync 扩展 + 可选全面接管系统访达右键', 'Native FinderSync + optional full Finder menu replacement')}</span>
            <span>{t('按住 ⌘ 唤出原生菜单', 'Hold ⌘ for native menu')}</span>
          </div>
        </div>
      )}

      <div className="chapter-quiet-switch">
        <button type="button" className={sub === 'spotlight' ? 'active' : ''} onClick={() => setSub('spotlight')}>
          {t('增强聚焦', 'Spotlight')}
        </button>
        <span>·</span>
        <button type="button" className={sub === 'quicklook' ? 'active' : ''} onClick={() => setSub('quicklook')}>
          {t('空格预览', 'Quick Look')}
        </button>
        <span>·</span>
        <button type="button" className={sub === 'context' ? 'active' : ''} onClick={() => setSub('context')}>
          {t('增强右键', 'Context Menu')}
        </button>
        <span>·</span>
        <button type="button" className={sub === 'shelf' ? 'active' : ''} onClick={() => setSub('shelf')}>
          {t('暂存架', 'File Shelf')}
        </button>
        <span>·</span>
        <button type="button" onClick={() => onOpenInHero(['quicklook', 'context'].includes(sub) ? 'workspace' : sub)}>
          {t('在顶部完整体验', 'Try in top sandbox')} ↗
        </button>
      </div>
    </section>
  )
}

/**
 * Chapter 4 (100vh): Standalone Clipboard History — Rich Cards & OCR Search
 */
export function ClipboardChapter({ language, theme, setTheme, onOpenInHero }) {
  const t = (zh, en) => (language === 'en' ? en : zh)
  const [filter, setFilter] = useState('all')
  const [query, setQuery] = useState('')
  const [stars, setStars] = useState(['c1', 'c4'])
  const [selectedId, setSelectedId] = useState('c1')
  const [pinned, setPinned] = useState(false)
  const [sourceFilter, setSourceFilter] = useState('all')
  const [brightness, setBrightness] = useState(100)
  const [ccOpen, setCcOpen] = useState(false)
  const [showHud, setShowHud] = useState(false)
  const [feedback, setFeedback] = useState(null)
  const [clock, setClock] = useState(() => {
    const d = new Date()
    return String(d.getHours()).padStart(2, '0') + ':' + String(d.getMinutes()).padStart(2, '0')
  })
  const timer = useRef(null)
  const hudTimer = useRef(null)

  useEffect(() => {
    const id = setInterval(() => {
      const d = new Date()
      setClock(String(d.getHours()).padStart(2, '0') + ':' + String(d.getMinutes()).padStart(2, '0'))
    }, 30000)
    return () => {
      clearInterval(id)
      clearTimeout(timer.current)
      clearTimeout(hudTimer.current)
    }
  }, [])
  useEffect(() => setQuery(''), [language])

  const updateBrightness = (val) => {
    const next = Math.max(35, Math.min(100, Number(val)))
    setBrightness(next)
    setShowHud(true)
    clearTimeout(hudTimer.current)
    hudTimer.current = setTimeout(() => setShowHud(false), 1500)
  }

  const types = {
    text: { label: t('文本', 'Text'), Icon: Type },
    image: { label: t('图片', 'Image'), Icon: ImageIcon },
    file: { label: t('文件', 'File'), Icon: FileText },
    link: { label: t('链接', 'Link'), Icon: Link2 },
    color: { label: t('颜色', 'Color'), Icon: Palette },
  }

  const ocrKeyword = t('四分区', 'Workspace')
  const items = [
    {
      id: 'c1',
      type: 'image',
      badge: 'snipaste',
      badgeText: 'S',
      source: 'Snipaste',
      time: t('刚刚', 'Just now'),
      title: t('Finder X 四分区工作区截图.png', 'Finder X 4-Pane Workspace.png'),
      shotKind: 'workspace-cool',
      meta: '2 MB · OCR',
      ocr: t('四分区工作区 · AgentTrace · hids-rules · 429.09 GB 可用', 'Workspace · AgentTrace · hids-rules · 429.09 GB free'),
    },
    {
      id: 'c2',
      type: 'image',
      badge: 'finderx',
      badgeText: 'F',
      source: 'Finder X',
      time: t('刚刚', 'Just now'),
      title: t('工作区液态玻璃通透度对比.png', 'Workspace Liquid Glass Comparison.png'),
      shotKind: 'workspace-warm',
      meta: '2.2 MB · OCR',
      ocr: t('个人收藏 · Macintosh HD · 四分区 · 空间分析', 'Favorites · Macintosh HD · 4 Panes · Space Analysis'),
    },
    {
      id: 'c3',
      type: 'image',
      badge: 'chrome',
      badgeText: 'C',
      source: 'Google Chrome',
      time: t('1 分钟前', '1 min ago'),
      title: t('剪贴板历史悬浮条实拍.png', 'Clipboard Floating Bar Capture.png'),
      shotKind: 'clipboard-bar',
      meta: '1 MB · OCR',
      ocr: t('剪贴板历史 · Liquid Glass · ⌘1 快捷键复用', 'Clipboard History · Liquid Glass · ⌘1 Quick Reuse'),
    },
    {
      id: 'c4',
      type: 'text',
      badge: 'grokbot',
      badgeText: 'G',
      source: 'Grok Bot',
      time: t('2 分钟前', '2 mins ago'),
      title: t('按需加载与液态玻璃实现说明', 'On-demand loading & Liquid Glass notes'),
      content: t(
        '按需加载：首屏先放真实高分桌面舞台，结合底层光影壁纸与 backdrop-filter 漫反射，让四分区窗口、悬浮底栏与贴底剪贴板条呈现原生 macOS 液态玻璃质感。',
        'On-demand Liquid Glass: pair a luminous macOS desktop wallpaper with layered backdrop-filter blur and crisp 1px specular rims so panes, floating pills, and the clipboard dock refract like native macOS.'
      ),
      meta: t('659 字 · 19 行', '659 chars · 19 lines'),
    },
    {
      id: 'c5',
      type: 'file',
      badge: 'finderx',
      badgeText: 'F',
      source: 'Finder X',
      time: t('5 分钟前', '5 mins ago'),
      title: 'Project roadmap.md',
      content: '~/Documents/Studio/Project roadmap.md',
      meta: '14.2 KB',
    },
    {
      id: 'c6',
      type: 'link',
      badge: 'chrome',
      badgeText: 'C',
      source: 'Google Chrome',
      time: t('8 分钟前', '8 mins ago'),
      title: 'Finder X · macOS Liquid Glass',
      content: 'https://finderx.fireline.fun/',
      description: t('原生 macOS 多分区液态玻璃文件工作空间', 'Native multi-pane Liquid Glass file workspace for macOS'),
      meta: 'finderx.fireline.fun',
    },
    {
      id: 'c7',
      type: 'color',
      badge: 'design',
      badgeText: 'D',
      source: t('设计', 'Design'),
      time: t('12 分钟前', '12 mins ago'),
      title: t('液态玻璃主题蓝', 'Liquid Glass Accent'),
      content: '#0A84FF',
      meta: 'RGB 10, 132, 255',
    },
  ]

  const filters = [
    ['all', t('全部', 'All')],
    ['text', t('文本', 'Text')],
    ['image', t('图片', 'Images')],
    ['file', t('文件', 'Files')],
    ['link', t('链接', 'Links')],
    ['color', t('颜色', 'Colors')],
    ['star', t('收藏', 'Starred')],
  ]
  const q = query.trim().toLowerCase()
  const shown = items.filter(
    (item) =>
      (filter === 'all' || (filter === 'star' ? stars.includes(item.id) : item.type === filter)) &&
      (sourceFilter === 'all' || item.source === sourceFilter) &&
      [item.title, item.content, item.source, item.ocr, item.description, types[item.type].label]
        .filter(Boolean)
        .join(' ')
        .toLowerCase()
        .includes(q)
  )

  const notify = (next) => {
    clearTimeout(timer.current)
    setFeedback(next)
    timer.current = setTimeout(() => setFeedback(null), 2400)
  }
  const reuse = (item) => notify({ kind: 'copy', id: item.id })
  const toggleStar = (item) => {
    const starred = stars.includes(item.id)
    setStars((prev) => (prev.includes(item.id) ? prev.filter((id) => id !== item.id) : [...prev, item.id]))
    notify({ kind: starred ? 'unstar' : 'star', id: item.id })
  }
  const runOcr = (item) => {
    if (item.ocr) {
      setQuery(item.ocr.split('·')[0].trim())
      notify({ kind: 'ocr', id: item.id })
    } else {
      reuse(item)
    }
  }
  const reset = () => {
    setFilter('all')
    setSourceFilter('all')
    setQuery('')
  }
  const cycleSource = () => {
    const sources = ['all', 'Snipaste', 'Finder X', 'Google Chrome', 'Grok Bot']
    const idx = sources.indexOf(sourceFilter)
    setSourceFilter(sources[(idx + 1) % sources.length])
  }

  const feedbackItem = feedback && items.find((item) => item.id === feedback.id)
  const status = feedbackItem
    ? feedback.kind === 'copy'
      ? t(`已复用到演示剪贴板：${feedbackItem.title}`, `Copied to demo clipboard: ${feedbackItem.title}`)
      : feedback.kind === 'ocr'
        ? t(`已提取 OCR 文字：${feedbackItem.ocr}`, `Extracted OCR text: ${feedbackItem.ocr}`)
        : feedback.kind === 'star'
          ? t(`已收藏：${feedbackItem.title}`, `Starred: ${feedbackItem.title}`)
          : t(`已取消收藏：${feedbackItem.title}`, `Removed from starred: ${feedbackItem.title}`)
    : t(`显示 ${shown.length} / ${items.length} 条示例记录 · 本地存储，自动跳过密码管理器`, `Showing ${shown.length} of ${items.length} sample items · Stored locally, skips password managers`)

  const isDark = theme === 'dark'

  return (
    <section className="chapter chapter-clipboard" id="clipboard" aria-labelledby="clipboard-title">
      <SectionStreamCanvas theme={theme} variant="clipboard" />

      <div className="chapter-head clipbook-heading">
        <span className="chapter-kicker">04 · {t('剪贴板历史', 'Clipboard History')}</span>
        <h2 id="clipboard-title">{t('贴底悬浮的液态玻璃剪贴板，按 ⌘1–⌘6 秒级复用', 'A bottom-docked Liquid Glass clipboard bar, ready with ⌘1–⌘6')}</h2>
        <p>
          {t(
            '呼出即贴合在 Dock 上方：支持截图 OCR 搜索、文本、文件、链接与颜色，选中卡片自带蓝色泛光玻璃与悬浮快捷钮。',
            'Floats cleanly above the Dock with instant OCR search across screenshots, text, files, links, and colors—complete with luminous selection glass and quick actions.'
          )}
        </p>
      </div>

      <div
        className={'clip-desktop-stage ' + (isDark ? 'is-dark' : 'is-light')}
        style={{ '--mac-brightness': brightness }}
        onPointerDown={(e) => {
          if (!e.target.closest('.mac-control-center,.menubar-pill-btn')) setCcOpen(false)
        }}
      >
        <div className="mac-wallpaper" aria-hidden="true" />

        {/* Live macOS Menu Bar with working Theme & Brightness controls */}
        <div className="mac-menu-bar stage-menubar">
          <img src="/assets/finderx-icon.png" alt="" />
          <b>Finder X</b>
          <span className="grow" />
          <button
            type="button"
            className={'menubar-pill-btn ' + (ccOpen ? 'active' : '')}
            onClick={() => setCcOpen((x) => !x)}
            title={t('调节屏幕亮度与外观', 'Adjust display brightness & appearance')}
          >
            <Sun size={11} />
            <span>{brightness}%</span>
          </button>
          {setTheme && (
            <button
              type="button"
              className="menubar-pill-btn"
              onClick={() => setTheme(isDark ? 'light' : 'dark')}
              aria-label={t('剪贴板舞台外观', 'Clipboard stage appearance')}
              title={isDark ? t('切换到浅色模式', 'Switch to Light Mode') : t('切换到深色模式', 'Switch to Dark Mode')}
            >
              {isDark ? <Sun size={11} /> : <Moon size={11} />}
              <span>{isDark ? t('深色', 'Dark') : t('浅色', 'Light')}</span>
            </button>
          )}
          <Wifi size={13} />
          <BatteryFull size={15} />
          <span className="menubar-clock">{clock}</span>
        </div>

        {ccOpen && (
          <div className="mac-control-center" role="dialog" aria-label={t('控制中心', 'Control Center')}>
            <div className="cc-card">
              <div className="cc-card-head">
                <span>{t('显示器亮度', 'Display Brightness')}</span>
                <small>{brightness}%</small>
              </div>
              <div className="cc-slider-wrap">
                <Sun size={13} style={{ opacity: 0.6 }} />
                <input
                  type="range"
                  min={35}
                  max={100}
                  value={brightness}
                  style={{ '--slider-pct': `${((brightness - 35) / 65) * 100}%` }}
                  className="cc-slider"
                  aria-label={t('屏幕亮度', 'Screen brightness')}
                  onChange={(e) => updateBrightness(e.target.value)}
                />
                <Sun size={15} />
              </div>
              <div className="cc-presets">
                {[45, 75, 100].map((v) => (
                  <button key={v} type="button" className={brightness === v ? 'active' : ''} onClick={() => updateBrightness(v)}>
                    {v}%
                  </button>
                ))}
              </div>
            </div>
            {setTheme && (
              <div className="cc-card">
                <div className="cc-card-head"><span>{t('桌面外观', 'Appearance')}</span></div>
                <div className="cc-theme-row">
                  <button type="button" className={!isDark ? 'active' : ''} onClick={() => setTheme('light')}><Sun size={12} />{t('浅色', 'Light')}</button>
                  <button type="button" className={isDark ? 'active' : ''} onClick={() => setTheme('dark')}><Moon size={12} />{t('深色', 'Dark')}</button>
                </div>
              </div>
            )}
          </div>
        )}

        {/* Ambient macOS desktop above the bottom-docked clipboard bar */}
        <div className="clip-desktop-ambient">
          <span className="clip-ambient-hint">
            <Clipboard size={13} />
            {t('⌥⇧V 呼出贴底悬浮条 · 点击任意卡片体验蓝色泛光与快捷操作', 'Press ⌥⇧V to summon · Click any card for luminous glass & quick actions')}
          </span>
          <button
            type="button"
            className="clip-ocr-chip"
            onClick={() => {
              setFilter('all')
              setSourceFilter('all')
              setQuery(ocrKeyword)
            }}
          >
            <ScanText size={13} />
            <span>{t(`试试 OCR 搜「${ocrKeyword}」`, `Try OCR search "${ocrKeyword}"`)}</span>
          </button>
        </div>

        {/* Blurred macOS Dock peeking right underneath the Clipboard Bar */}
        <div className="clip-peeking-dock" aria-hidden="true">
          <span style={{ background: 'linear-gradient(180deg,#52b8ff,#146ee8)' }} />
          <span style={{ background: 'linear-gradient(180deg,#ff6b6b,#e11d48)' }} />
          <span style={{ background: 'linear-gradient(180deg,#fbbf24,#f59e0b)' }} />
          <span style={{ background: 'linear-gradient(180deg,#34d399,#059669)' }} />
          <span style={{ background: 'linear-gradient(180deg,#a78bfa,#7c3aed)' }} />
          <span style={{ background: 'linear-gradient(180deg,#38bdf8,#0284c7)' }} />
          <span style={{ background: 'linear-gradient(180deg,#475569,#1e293b)' }} />
          <span style={{ background: 'linear-gradient(180deg,#f472b6,#db2777)' }} />
        </div>

        {/* Real Bottom-Docked Liquid Glass Clipboard History Bar */}
        <div className="clip-dock-bar" role="region" aria-label={t('剪贴板历史悬浮条', 'Clipboard history floating bar')}>
          <div className="clip-dock-head">
            <span className="clip-dock-brand">
              <span className="clip-dock-badge-icon"><Clipboard size={13} /></span>
              <span>{t('剪贴板历史', 'Clipboard History')}</span>
            </span>
            <span className="clip-dock-meta">{t('共 13,537 条 · → Finder X', '13,537 items · → Finder X')}</span>

            <label className="clip-dock-search">
              <Search size={12} style={{ opacity: 0.65, flexShrink: 0 }} />
              <input
                type="search"
                value={query}
                onChange={(e) => setQuery(e.target.value)}
                placeholder={t('搜索标题 / 内容 / 标签 / OCR...', 'Search title / content / tags / OCR...')}
              />
              {query && (
                <button type="button" onClick={() => setQuery('')} aria-label={t('清空搜索', 'Clear search')} style={{ border: 0, background: 'transparent', color: 'inherit', cursor: 'pointer', display: 'inline-flex' }}>
                  <X size={11} />
                </button>
              )}
            </label>

            <div className="clip-dock-filters" role="tablist" aria-label={t('类型筛选', 'Type filter')}>
              {filters.map(([id, label]) => {
                const Icon = id === 'all' ? LayoutGrid : id === 'star' ? Star : types[id].Icon
                return (
                  <button
                    key={id}
                    type="button"
                    role="tab"
                    aria-selected={filter === id}
                    className={filter === id ? 'active' : ''}
                    onClick={() => setFilter(id)}
                  >
                    <Icon size={11} />
                    <span>{label}</span>
                  </button>
                )
              })}
            </div>

            <div className="clip-dock-right">
              <button type="button" className={'clip-dock-util ' + (sourceFilter !== 'all' ? 'active' : '')} onClick={cycleSource}>
                <span>{sourceFilter === 'all' ? t('全部来源', 'All sources') : sourceFilter}</span>
              </button>
              <button type="button" className={'clip-dock-util ' + (pinned ? 'active' : '')} onClick={() => setPinned((x) => !x)}>
                <Pin size={11} />
                <span>{t('固定', 'Pin')}</span>
              </button>
              <button type="button" className="clip-dock-util" onClick={() => setCcOpen((x) => !x)}>
                <Settings size={11} />
                <span>{t('设置', 'Settings')}</span>
              </button>
              <button type="button" className="clip-dock-util clip-dock-close" onClick={reset} aria-label={t('重置筛选', 'Reset filters')}>
                <X size={12} />
              </button>
            </div>
          </div>

          <div className="clip-dock-cards">
            {shown.map((item, idx) => {
              const isSelected = (shown.some((s) => s.id === selectedId) ? selectedId : shown[0]?.id) === item.id
              const starred = stars.includes(item.id)
              return (
                <article
                  key={item.id}
                  className={'clip-dock-card ' + (isSelected ? 'selected' : '')}
                  onClick={() => setSelectedId(item.id)}
                  onDoubleClick={() => reuse(item)}
                  tabIndex={0}
                  onKeyDown={(e) => {
                    if (e.key === 'Enter') reuse(item)
                  }}
                >
                  <div className="clip-dock-card-top">
                    <span className={'clip-src-badge ' + item.badge}>{item.badgeText}</span>
                    <span className="clip-dock-src-info">
                      <b>{item.source}</b>
                      <small>{item.time}</small>
                    </span>
                    <button
                      type="button"
                      className={'clip-dock-star ' + (starred ? 'starred' : '')}
                      aria-label={t(`收藏 ${item.title}`, `Star ${item.title}`)}
                      onClick={(e) => {
                        e.stopPropagation()
                        toggleStar(item)
                      }}
                    >
                      <Star size={13} fill={starred ? 'currentColor' : 'none'} />
                    </button>
                  </div>

                  <div className="clip-dock-body">
                    {item.type === 'image' ? (
                      item.shotKind === 'clipboard-bar' ? (
                        <div className="mini-clip-shot" aria-label={item.title}>
                          <div className="mini-fx-pill" style={{ maxWidth: '68%', height: 5 }} />
                          <div className="mini-clip-strip">
                            <span className="mini-clip-tile sel" />
                            <span className="mini-clip-tile" />
                            <span className="mini-clip-tile" />
                          </div>
                        </div>
                      ) : (
                        <div className={'mini-fx-shot ' + (item.shotKind === 'workspace-warm' ? 'warm' : '')} aria-label={item.title}>
                          <div className="mini-fx-bar">
                            <span className="mini-fx-dots"><i style={{ background: '#ff5f57' }} /><i style={{ background: '#febc2e' }} /><i style={{ background: '#28c840' }} /></span>
                            <span className="mini-fx-pill" />
                            <span className="mini-fx-pill" style={{ marginLeft: 'auto', maxWidth: 34 }} />
                          </div>
                          <div className="mini-fx-shell">
                            <div className="mini-fx-side"><i /><i style={{ width: '75%' }} /><i /><i style={{ width: '60%' }} /><i /></div>
                            <div className="mini-fx-grid">
                              <div className="mini-fx-pane active"><span className="mini-fx-row" /><span className="mini-fx-row hi" /><span className="mini-fx-row dim" /></div>
                              <div className="mini-fx-pane"><span className="mini-fx-row" /><span className="mini-fx-row dim" /><span className="mini-fx-row dim" /></div>
                              <div className="mini-fx-pane"><span className="mini-fx-row dim" /><span className="mini-fx-row" /></div>
                              <div className="mini-fx-pane"><span className="mini-fx-row" /><span className="mini-fx-row dim" /></div>
                            </div>
                          </div>
                        </div>
                      )
                    ) : item.type === 'color' ? (
                      <div className="clip-dock-color" style={{ background: `linear-gradient(145deg, #3ba4ff, ${item.content})` }}>
                        <strong>{item.content}</strong>
                        <small>{item.title}</small>
                      </div>
                    ) : item.type === 'file' ? (
                      <div className="clip-dock-file">
                        <FileGlyph file={{ name: item.title, type: 'md' }} />
                        <strong>{item.title}</strong>
                        <small>{item.content}</small>
                      </div>
                    ) : item.type === 'link' ? (
                      <div className="clip-dock-link">
                        <Link2 size={16} style={{ color: '#3b96ff' }} />
                        <strong>{item.title}</strong>
                        <small>{item.description}</small>
                        <small style={{ opacity: 0.5 }}>{item.content}</small>
                      </div>
                    ) : (
                      <p className="clip-dock-text">{item.content}</p>
                    )}

                    {isSelected && (
                      <div className="clip-floating-actions" onClick={(e) => e.stopPropagation()}>
                        <button type="button" title={t('复制', 'Copy')} aria-label={t('复制', 'Copy')} onClick={() => reuse(item)}>
                          <Copy size={11} />
                        </button>
                        <button type="button" title={t('提取 OCR', 'Extract OCR')} aria-label={t('提取 OCR', 'Extract OCR')} onClick={() => runOcr(item)}>
                          <ScanText size={11} />
                        </button>
                        <button type="button" title={t('预览', 'Preview')} aria-label={t('预览', 'Preview')} onClick={() => onOpenInHero('clipboard')}>
                          <Eye size={11} />
                        </button>
                        <button type="button" title={t('收藏', 'Star')} aria-label={t('收藏', 'Star')} onClick={() => toggleStar(item)}>
                          <Star size={11} fill={starred ? 'currentColor' : 'none'} />
                        </button>
                      </div>
                    )}
                  </div>

                  <div className="clip-dock-foot">
                    <span className={'clip-type-tag ' + item.type}>{types[item.type].label}</span>
                    <span className="clip-dock-size">{item.meta}</span>
                    <kbd className="clip-dock-kbd">⌘{idx + 1}</kbd>
                  </div>
                </article>
              )
            })}

            {!shown.length && (
              <div className="clipbook-empty" style={{ width: '100%' }}>
                <Search size={20} aria-hidden="true" />
                <p>{t('没有匹配的记录，试试其他关键词', 'No matching items. Try another keyword.')}</p>
                <button type="button" onClick={reset}>{t('查看全部记录', 'Show all items')}</button>
              </div>
            )}
          </div>

          <div className="clip-dock-status">
            <span role="status" aria-live="polite" className={feedback ? 'is-toast' : ''}>
              {feedback && <Check size={12} />}
              {status}
            </span>
            <span style={{ display: 'inline-flex', alignItems: 'center', gap: 5 }}>
              <Lock size={11} />
              {t('100% 本地存储 · 零云端上传', '100% local · Zero cloud upload')}
            </span>
          </div>
        </div>

        <div className="mac-brightness-veil" aria-hidden="true" />
        {showHud && (
          <div className="mac-brightness-hud" role="status" aria-live="polite">
            <Sun size={26} strokeWidth={1.6} />
            <div className="mac-brightness-hud-bars">
              {Array.from({ length: 16 }, (_, i) => (
                <i key={i} className={i < Math.round((brightness / 100) * 16) ? 'on' : ''} />
              ))}
            </div>
            <small>{t('显示器亮度', 'Brightness')} {brightness}%</small>
          </div>
        )}
      </div>

      <div className="chapter-quiet-switch clipbook-actions">
        <button type="button" className="clipbook-hero-link" onClick={() => onOpenInHero('clipboard')}>
          {t('在顶部完整体验', 'Try in top sandbox')} <ArrowUpRight size={14} aria-hidden="true" />
        </button>
      </div>
      <p className="chapter-footnote">
        {t(
          '这里使用的是示例数据，不会读取或修改你的系统剪贴板。',
          'This demo uses sample data and does not read or change your system clipboard.'
        )}
      </p>
    </section>
  )
}

/**
 * Finder X Signature Floating Dynamic Island HUD (pure CSS Liquid Glass — preserves GlassCard count)
 */
export function DynamicIsland({ language }) {
  const t = (zh, en) => (language === 'en' ? en : zh)
  const [expanded, setExpanded] = useState(false)
  const [playing, setPlaying] = useState(true)
  const [fanMode, setFanMode] = useState('smart') // auto | smart | boost
  const [volume, setVolume] = useState(11)

  const fanMap = {
    auto: { label: t('系统自动', 'Auto'), rpm: '1820 RPM', temp: '54°C' },
    smart: { label: t('智能控温 76°C', 'Smart 76°C'), rpm: '3120 RPM', temp: '68°C' },
    boost: { label: t('强力降温', 'Boost'), rpm: '4860 RPM', temp: '49°C' },
  }
  const curFan = fanMap[fanMode]

  return (
    <div className="fx-dynamic-island-slot">
    <div
      className={`fx-dynamic-island ${expanded ? 'expanded' : ''}`}
      onMouseEnter={() => setExpanded(true)}
      onMouseLeave={() => setExpanded(false)}
    >
      <button
        type="button"
        className="island-pill-trigger"
        onClick={() => setExpanded((x) => !x)}
        aria-expanded={expanded}
      >
        <span className={`vinyl mint island-vinyl ${playing ? 'playing' : ''}`}><i /></span>
        <span className="island-pill-title">Finder X</span>
        <span className="island-dot" />
        <span className="island-pill-stat"><Fan size={12} /> {curFan.label} · {curFan.temp}</span>
        <span className="island-dot" />
        <span className="island-pill-music">
          <span className={`eq-bars ${playing ? 'on' : ''}`}><i /><i /><i /><i /></span>
          {playing ? 'Radio (Dum-Du…' : t('已暂停', 'Paused')}
        </span>
      </button>

      {expanded && (
        <div className="island-drawer">
          <div className="island-row">
            <div className="island-music-box">
              <span className={`vinyl mint ${playing ? 'playing' : ''}`}><i /></span>
              <div>
                <strong>Radio (Dum-Dum)</strong>
                <small>{t('实时灵动岛 · 零轮询系统 HUD', 'Live Dynamic Island · Zero-polling HUD')}</small>
              </div>
              <button type="button" className="island-play" onClick={() => setPlaying((x) => !x)} aria-label={playing ? 'Pause' : 'Play'}>
                {playing ? <Pause size={11} fill="currentColor" /> : <Play size={11} fill="currentColor" />}
              </button>
            </div>

            <div className="island-fan-box">
              <span className="island-sub-label"><Fan size={12} /> {curFan.rpm}</span>
              <div className="island-fan-gears">
                {['auto', 'smart', 'boost'].map((m) => (
                  <button
                    key={m}
                    type="button"
                    className={fanMode === m ? 'active' : ''}
                    onClick={() => setFanMode(m)}
                  >
                    {fanMap[m].label}
                  </button>
                ))}
              </div>
            </div>
          </div>

          <div className="island-vol-row">
            <Volume2 size={13} />
            <div className="island-vol-bars" role="group" aria-label={t('16 格系统音量', '16-step volume HUD')}>
              {Array.from({ length: 16 }, (_, i) => (
                <button
                  key={i}
                  type="button"
                  className={i < volume ? 'on' : ''}
                  onClick={() => setVolume(i + 1)}
                  aria-label={`Volume ${i + 1}/16`}
                />
              ))}
            </div>
            <small>{Math.round((volume / 16) * 100)}%</small>
          </div>
        </div>
      )}
    </div>
    </div>
  )
}

/**
 * Right-Edge Magnetic Chapter Wayfinder (pure CSS Liquid Glass)
 */
export function ChapterWayfinder({ language }) {
  const t = (zh, en) => (language === 'en' ? en : zh)
  const [activeId, setActiveId] = useState('experience')
  const chapters = [
    { id: 'experience', num: '01', label: t('工作区', 'Workspace') },
    { id: 'storage', num: '02', label: t('空间与对比', 'Space & Diff') },
    { id: 'spotlight', num: '03', label: t('聚焦与预览', 'Search & Look') },
    { id: 'clipboard', num: '04', label: t('剪贴板历史', 'Clipboard History') },
    { id: 'desktop', num: '05', label: t('桌面与增强', 'Desktop & More') },
    { id: 'compare', num: '06', label: t('对比', 'Compare') },
    { id: 'faq', num: '07', label: t('常见问题', 'FAQ') },
    { id: 'stats', num: '08', label: t('数据', 'Stats') },
    { id: 'download', num: '09', label: t('下载', 'Download') },
  ]

  useEffect(() => {
    const ids = chapters.map((c) => c.id)
    const els = ids.map((id) => document.getElementById(id)).filter(Boolean)
    if (!els.length) return
    const io = new IntersectionObserver(
      (entries) => {
        const visible = entries
          .filter((e) => e.isIntersecting)
          .sort((a, b) => b.intersectionRatio - a.intersectionRatio)
        if (visible[0]?.target?.id) setActiveId(visible[0].target.id)
      },
      { threshold: [0.25, 0.55] }
    )
    els.forEach((el) => io.observe(el))
    return () => io.disconnect()
  }, [])

  return (
    <nav className="fx-wayfinder" aria-label={t('章节导航', 'Chapter wayfinder')}>
      {chapters.map((c) => (
        <a
          key={c.id}
          href={`#${c.id}`}
          className={activeId === c.id ? 'active' : ''}
          onClick={(e) => {
            e.preventDefault()
            document.getElementById(c.id)?.scrollIntoView({
              behavior: window.matchMedia?.('(prefers-reduced-motion: reduce)').matches ? 'instant' : 'smooth',
              block: 'start',
            })
            setActiveId(c.id)
          }}
          aria-current={activeId === c.id ? 'location' : undefined}
        >
          <span className="wf-label">{c.num} {c.label}</span>
          <i className="wf-pip" />
        </a>
      ))}
    </nav>
  )
}

/**
 * Chapter 5 (100vh): Complete macOS Ecosystem — 4 Quiet Visual Tabs
 */
export function DesktopChapter({ language, theme, onOpenInHero }) {
  const t = (zh, en) => (language === 'en' ? en : zh)
  const [sub, setSub] = useState('vitals') // vitals | pet | widgets | system
  const [tick, setTick] = useState(0)
  const [desk, setDesk] = useState(1)
  const [activeApp, setActiveApp] = useState('finder')
  const [playing, setPlaying] = useState(true)
  const [locations, setLocations] = useState({ terminal: 2, notes: 1, photos: 2, settings: 1 })
  const [organized, setOrganized] = useState(false)
  const [snapLayout, setSnapLayout] = useState('left')
  const [imeApp, setImeApp] = useState('vscode')
  const [activeSys, setActiveSys] = useState(0)
  const [petVariant, setPetVariant] = useState(null)

  useEffect(() => {
    const id = setInterval(() => setTick((x) => x + 1), 1500)
    return () => clearInterval(id)
  }, [])

  const apps = [
    ['finder', 'Finder X'],
    ['settings', t('设置', 'Settings')],
    ['chrome', 'Chrome'],
    ['notes', t('备忘录', 'Notes')],
    ['chatgpt', 'ChatGPT', '1'],
    ['claude', 'Claude'],
    ['vscode', 'VS Code'],
    ['terminal', t('终端', 'Terminal')],
  ]

  const aiQuotas = [
    { name: 'Claude Code', pct: 74, reset: t('3 小时后重置', 'Resets in 3h'), color: '#f59e0b' },
    { name: 'OpenAI Codex', pct: 86, reset: t('5 小时后重置', 'Resets in 5h'), color: '#10b981' },
    { name: 'Cursor Pro', pct: 62, reset: '310 / 500 Fast', color: '#38bdf8' },
    { name: 'Gemini CLI', pct: 91, reset: t('额度充足', 'Healthy'), color: '#60a5fa' },
    { name: 'Antigravity', pct: 80, reset: t('实时同步', 'Live sync'), color: '#a78bfa' },
    { name: 'OpenRouter', pct: 68, reset: '$18.40 left', color: '#f472b6' },
  ]

  const snapBoxes = {
    left: { left: '4%', top: '8%', width: '45%', height: '84%' },
    right: { left: '51%', top: '8%', width: '45%', height: '84%' },
    quarter: { left: '51%', top: '8%', width: '45%', height: '40%' },
    center: { left: '16%', top: '14%', width: '68%', height: '72%' },
    full: { left: '4%', top: '8%', width: '92%', height: '84%' },
  }

  const imeProfiles = [
    { id: 'vscode', app: 'VS Code', ime: 'ABC' },
    { id: 'terminal', app: t('终端', 'Terminal'), ime: 'ABC' },
    { id: 'wechat', app: t('微信', 'WeChat'), ime: t('简体拼音', 'Pinyin') },
    { id: 'feishu', app: t('飞书', 'Feishu'), ime: t('简体拼音', 'Pinyin') },
  ]
  const curIme = imeProfiles.find((x) => x.id === imeApp) || imeProfiles[0]

  const clickDock = (id) => {
    setActiveApp(id)
    if (id !== 'finder' && id !== 'trash') {
      setLocations((prev) => ({ ...prev, [id]: desk }))
    }
  }

  const chapterHeading = {
    vitals: t('系统脉搏与空间 Dock', 'System vitals & Spatial Dock'),
    pet: t('彩墨生肖桌宠与像素热力图', 'Zodiac Ink Pet & Pixel Heatmap'),
    widgets: t('AI 额度看板与桌面小组件', 'AI Quota & Desktop Widgets'),
    system: t('13 种分屏 · 自动输入法 · 原生增强', 'Window Snap · Auto IME · Native Polish'),
  }[sub]

  return (
    <section className="chapter chapter-desktop" id="desktop">
      <SectionStreamCanvas theme={theme} variant="desktop" />

      <div className="chapter-head">
        <h2>{chapterHeading}</h2>
      </div>

      {sub === 'vitals' && (
        <>
          {/* Monolithic Obsidian Telemetry Strip */}
          <div className="obsidian-window telemetry-strip lit">
            <div className="tele-cell">
              <div className="tele-label">
                <Cpu size={14} /> <span>CPU · 54°C</span>
              </div>
              <div className="tele-serif">{21 + (tick % 9)}<small>%</small></div>
              <div className="tele-bars">
                {Array.from({ length: 12 }, (_, i) => (
                  <i key={i} style={{ '--h': `${18 + ((i * 29 + tick * 13) % 78)}%` }} />
                ))}
              </div>
            </div>

            <div className="tele-cell">
              <div className="tele-label">
                <MemoryStick size={14} /> <span>{t('内存压力', 'Memory')}</span>
              </div>
              <div className="tele-serif">52<small>%</small></div>
              <div className="tele-meta">7.8 / 16 GB · Apple Silicon</div>
            </div>

            <div className="tele-cell">
              <div className="tele-label">
                <Activity size={14} /> <span>{t('磁盘与散热', 'Disk & Fan')}</span>
              </div>
              <div className="tele-serif">302<small> GB</small></div>
              <div className="tele-meta">1820 RPM · {t('健康度 91', 'Health 91')}</div>
            </div>

            <div className="tele-cell">
              <div className="tele-label">
                <Bot size={14} /> <span>Agent Hub</span>
              </div>
              <div className="tele-agents">
                {['Claude', 'Codex', 'Cursor', 'Gemini'].map((name) => (
                  <span key={name}>{name}</span>
                ))}
              </div>
              <div className="tele-meta">
                {agentData.skills.length} Skills · {agentData.mcp.length} MCP
              </div>
            </div>
          </div>

          {/* Dedicated, Restrained Spatial Dock Showcase */}
          <div className="dock-showcase-minimal">
            <div className="dock-space-bar">
              <div className="dock-space-pills">
                {[1, 2].map((n) => (
                  <button key={n} type="button" className={desk === n ? 'chosen' : ''} onClick={() => setDesk(n)} aria-label={t(`切换展示到桌面 ${n}`, `Switch showcase to Desktop ${n}`)} aria-pressed={desk === n}>
                    {t(`桌面 ${n}`, `Desktop ${n}`)}
                  </button>
                ))}
              </div>
              <span className="dock-space-hint">
                {activeApp === 'finder'
                  ? t(`Finder X 正在桌面 ${desk} 活跃 · 点击任意空心圆环应用将其唤至当前桌面`, `Finder X active on Desktop ${desk} · click any hollow-ring app to summon`)
                  : t(`已将「${apps.find((a) => a[0] === activeApp)?.[1] || activeApp}」唤至桌面 ${desk}`, `Summoned ${activeApp} to Desktop ${desk}`)}
              </span>
            </div>

            <div className="showcase-dock-shelf" aria-label="Spatial Dock Showcase">
              {apps.map(([id, name, badge]) => {
                const isHere = id === 'finder' || locations[id] === desk || ['chrome', 'chatgpt', 'claude', 'vscode'].includes(id)
                const isRemote = !isHere && Boolean(locations[id])
                return (
                  <button
                    key={id}
                    type="button"
                    className={`sd-item ${activeApp === id ? 'selected' : ''}`}
                    onClick={() => clickDock(id)}
                    title={name}
                  >
                    <span className={`sd-icon ${id}`}>
                      <MacAppArtwork id={id} />
                      {badge && <em className="dock-badge">{badge}</em>}
                    </span>
                    <i className={isHere ? 'dot here' : isRemote ? 'dot remote' : 'dot'} />
                  </button>
                )
              })}

              <span className="sd-sep" />

              <button
                type="button"
                className="sd-music"
                onClick={() => setPlaying((x) => !x)}
                aria-label={playing ? t('暂停示例音乐', 'Pause sample') : t('播放示例音乐', 'Play sample')}
              >
                <span className={`vinyl mint ${playing ? 'playing' : ''}`}>
                  <i />
                </span>
                <span className="sd-track">
                  <strong>Radio (Dum-Du…</strong>
                  <small>
                    <span className={`eq-bars ${playing ? 'on' : ''}`}><i /><i /><i /><i /></span>
                    {playing ? t('正在播放', 'Playing') : t('已暂停', 'Paused')}
                  </small>
                </span>
                <span className="dock-play-circle">{playing ? <Pause size={10} fill="currentColor" /> : <Play size={10} fill="currentColor" />}</span>
              </button>

              <button
                type="button"
                className="sd-ring"
                onClick={() => onOpenInHero('status')}
                title={t('系统状态', 'System status')}
              >
                <Rings />
              </button>

              <span className="sd-sep" />

              <button
                type="button"
                className="sd-item"
                onClick={() => onOpenInHero('dock')}
                title={t('下载', 'Downloads')}
              >
                <span className="sd-icon downloads">
                  <MacAppArtwork id="downloads" />
                </span>
                <i className="dot" />
              </button>

              <button
                type="button"
                className="sd-item"
                onClick={() => onOpenInHero('dock')}
                title={t('废纸篓', 'Trash')}
              >
                <span className="sd-icon trash">
                  <MacAppArtwork id="trash" />
                </span>
                <i className="dot" />
              </button>
            </div>
          </div>
        </>
      )}

      {sub === 'pet' && (
        <div className="obsidian-window eco-stage pet-stage lit">
          <figure className="eco-art-card">
            <div className="eco-art-media">
              <img
                src={(petVariant || theme) === 'light' ? '/assets/ink-zodiac-light.png' : '/assets/ink-zodiac-dark.png'}
                alt={t('彩墨十二生肖桌宠实机展示', 'Zodiac Ink Spirit Pet')}
                loading="lazy"
              />
              <div className="pet-theme-toggle" role="group" aria-label={t('切换彩墨画风', 'Switch ink style')}>
                <button type="button" className={(petVariant || theme) === 'dark' ? 'active' : ''} onClick={() => setPetVariant('dark')}>
                  {t('深色彩墨', 'Dark Ink')}
                </button>
                <button type="button" className={(petVariant || theme) === 'light' ? 'active' : ''} onClick={() => setPetVariant('light')}>
                  {t('浅色宣纸', 'Light Paper')}
                </button>
              </div>
            </div>
            <figcaption>
              <strong>{t('彩墨十二生肖灵宠', 'Zodiac Ink Spirit Pet')}</strong>
              <span>{t('青瓷 · 朱砂 · 古金 · 独立桌面玻璃屏保', 'Celadon · Cinnabar · Gold · ScreenSaver')}</span>
            </figcaption>
          </figure>
          <figure className="eco-art-card">
            <img
              src="/assets/Preview-InputHeatmap.jpg"
              alt={t('像素键鼠活跃热力图实机展示', 'Pixel Input Heatmap')}
              loading="lazy"
            />
            <figcaption>
              <strong>{t('像素键鼠热力图', 'Pixel Input Heatmap')}</strong>
              <span>{t('仅统计频次 · 零明文记录隐私守护', 'Frequency-only · Zero plaintext logging')}</span>
            </figcaption>
          </figure>
        </div>
      )}

      {sub === 'widgets' && (
        <div className="obsidian-window eco-stage widgets-stage lit">
          <div className="eco-panel">
            <header className="eco-panel-head">
              <Sparkles size={15} className="accent" />
              <strong>{t('AI 额度实时监控小组件', 'Live AI Quota Widget')}</strong>
              <small>{t('6 大模型平台', '6 Platforms')}</small>
            </header>
            <div className="quota-list">
              {aiQuotas.map((q) => (
                <div key={q.name} className="quota-row">
                  <div className="quota-top">
                    <span>{q.name}</span>
                    <small>{q.reset}</small>
                    <b>{q.pct}%</b>
                  </div>
                  <div className="quota-bar">
                    <i style={{ width: `${q.pct}%`, background: q.color }} />
                  </div>
                </div>
              ))}
            </div>
          </div>

          <div className="eco-panel">
            <header className="eco-panel-head">
              <LayoutGrid size={15} className="accent" />
              <strong>{t('桌面智能文件收纳盒', 'Desktop File Organizer')}</strong>
              <button
                type="button"
                className={`eco-action-btn ${organized ? 'done' : ''}`}
                onClick={() => setOrganized((x) => !x)}
              >
                {organized ? <><RotateCcw size={12} /> {t('撤销整理', 'Undo')}</> : t('一键按类型整理', 'Auto-Organize')}
              </button>
            </header>
            <div className={`org-stage ${organized ? 'grouped' : ''}`}>
              {organized ? (
                <div className="org-groups">
                  <div className="org-box">
                    <Folder size={16} className="accent" />
                    <strong>{t('图片 (3)', 'Images (3)')}</strong>
                    <small>Hero.png · Poster.png · Shot.jpg</small>
                  </div>
                  <div className="org-box">
                    <Folder size={16} className="accent" />
                    <strong>{t('文稿 (2)', 'Docs (2)')}</strong>
                    <small>README.md · Brand.pdf</small>
                  </div>
                  <div className="org-box">
                    <Archive size={16} className="accent" />
                    <strong>{t('压缩包 (1)', 'Archives (1)')}</strong>
                    <small>Review-package.zip</small>
                  </div>
                </div>
              ) : (
                <div className="org-scattered">
                  {['Hero.png', 'README.md', 'Review-package.zip', 'Poster.png', 'Brand.pdf', 'Shot.jpg'].map((name) => (
                    <span key={name} className="org-chip">{name}</span>
                  ))}
                </div>
              )}
              <p className="org-foot">
                {organized
                  ? t('已按类型归类到可折叠桌面收纳盒，随时一键撤销', 'Grouped into collapsible desktop boxes — 1-click undo anytime')
                  : t('点击右上角按钮，体验一键整洁桌面与可折叠分区', 'Click Auto-Organize to sort scattered files cleanly')}
              </p>
            </div>
          </div>
        </div>
      )}

      {sub === 'system' && (
        <div className="obsidian-window eco-stage system-stage lit">
          <div className="sys-bento">
            {/* 1. Window Snapping */}
            <div className="sys-tile">
              <header>
                <Monitor size={14} className="accent" />
                <strong>{t('13 种原生窗口分屏', '13 Native Window Snaps')}</strong>
              </header>
              <div className="snap-preview-screen">
                <div className="snap-window" style={snapBoxes[snapLayout]}>
                  <span className="snap-dots"><i /><i /><i /></span>
                  <small>Finder X</small>
                </div>
              </div>
              <div className="sys-pills">
                {[
                  ['left', t('左半屏', 'Left')],
                  ['right', t('右半屏', 'Right')],
                  ['quarter', t('四分屏', 'Quarter')],
                  ['center', t('居中', 'Center')],
                  ['full', t('满屏', 'Max')],
                ].map(([id, label]) => (
                  <button key={id} type="button" className={snapLayout === id ? 'active' : ''} onClick={() => setSnapLayout(id)}>
                    {label}
                  </button>
                ))}
              </div>
            </div>

            {/* 2. Auto Input Source */}
            <div className="sys-tile">
              <header>
                <Keyboard size={14} className="accent" />
                <strong>{t('按应用自动切换输入法', 'Per-App Auto Input Source')}</strong>
              </header>
              <div className="ime-display">
                <span>{curIme.app}</span>
                <ArrowRight size={14} />
                <strong className="ime-badge">{curIme.ime}</strong>
              </div>
              <div className="sys-pills">
                {imeProfiles.map((p) => (
                  <button key={p.id} type="button" className={imeApp === p.id ? 'active' : ''} onClick={() => setImeApp(p.id)}>
                    {p.app}
                  </button>
                ))}
              </div>
            </div>

            {/* 3. Uninstaller / Startup / Presence */}
            {(() => {
              const sysItems = [
                [t('彻底卸载 + 残留清理', 'Deep Uninstall + Leftovers'), t('一键扫描 Application Support / Caches 残留文件，干净不留痕', 'Scans Application Support & Caches leftovers cleanly')],
                [t('LaunchAgents / .plist 预览', 'LaunchAgents & .plist Space'), t('直接按空格预览登录项与守护进程 .plist 配置，一键禁用开机自启', 'Press Space to inspect LaunchDaemons & .plist')],
                [t('蓝牙靠近自动锁屏', 'Bluetooth Auto-Lock'), t('离开工位自动锁屏，带着 iPhone / Watch 靠近自动唤醒工作区', 'Auto-locks when your device leaves desk range')],
                [t('电池守护', 'Battery Guard'), t('实时循环次数、充放电功耗监控与健康度提醒', 'Cycle count, wattage & charge health guard')],
                [t('打开/保存面板路径直达', 'Open/Save Panel Jump'), t('在系统文件选择框旁常驻常用路径，一键跳转目标目录', 'Jump straight to recent & favorite paths in any dialog')],
                [t('node_modules Spotlight 隐私', 'Dev Index Guard'), t('自动将 .build / node_modules 加入 Spotlight 排除，告别 mds_stores 狂飙', 'Excludes .build & node_modules from mds_stores')],
                [t('钥匙串压缩包密码本', 'Archive Password Vault'), t('安全存放在 macOS Keychain，空格预览加密压缩包自动静默解密', 'Keychain-backed auto-decrypt for encrypted archives')],
                [t('⌘K 连接服务器', '⌘K Connect Server'), t('直连 SMB / AFP / NFS / FTP / WebDAV 远程卷，无需繁琐配置', 'Quick mount SMB / AFP / NFS / FTP / WebDAV')],
              ]
              const curHint = sysItems[activeSys]?.[1] || sysItems[0][1]
              return (
                <>
                  <div className="sys-tile">
                    <header>
                      <Lock size={14} className="accent" />
                      <strong>{t('卸载 · 启动项 · 临场感知', 'Uninstall · Startup · Presence')}</strong>
                    </header>
                    <div className="sys-pills wrap">
                      {sysItems.slice(0, 4).map(([label], i) => (
                        <button key={label} type="button" className={activeSys === i ? 'active' : ''} onClick={() => setActiveSys(i)}>{label}</button>
                      ))}
                    </div>
                  </div>

                  <div className="sys-tile">
                    <header>
                      <HardDrive size={14} className="accent" />
                      <strong>{t('对话框伴随 · 索引减负 · 密码本', 'Dialog Companion · Index · Vault')}</strong>
                    </header>
                    <div className="sys-pills wrap">
                      {sysItems.slice(4).map(([label], i) => (
                        <button key={label} type="button" className={activeSys === i + 4 ? 'active' : ''} onClick={() => setActiveSys(i + 4)}>{label}</button>
                      ))}
                    </div>
                  </div>
                  <div className="sys-hint-bar sys-hint-span">{curHint}</div>
                </>
              )
            })()}
          </div>
        </div>
      )}

      <div className="winged-grid eco-winged-grid" role="tablist" aria-label={t('桌面与原生增强模块', 'Desktop & native modules')}>
        <WingedActionButton
          title={t('系统脉搏与 Dock', 'Vitals & Dock')}
          caption={t('SMC 温控 · Agent Hub · 空间 Dock', 'SMC fans · Agent Hub · Dock')}
          active={sub === 'vitals'}
          onClick={() => setSub('vitals')}
        />
        <WingedActionButton
          title={t('彩墨桌宠与热力图', 'Ink Pet & Heatmap')}
          caption={t('十二生肖灵宠 · 像素键鼠热力图', 'Zodiac pet · Pixel heatmap')}
          active={sub === 'pet'}
          onClick={() => setSub('pet')}
        />
        <WingedActionButton
          title={t('AI 额度与小组件', 'AI Quota & Widgets')}
          caption={t('6 平台额度 · 桌面一键收纳盒', '6 AI quotas · File organizer')}
          active={sub === 'widgets'}
          onClick={() => setSub('widgets')}
        />
        <WingedActionButton
          title={t('原生系统增强', 'Native System')}
          caption={t('13 种分屏 · 自动输入法 · 卸载残留', '13 snaps · Auto IME · Uninstall')}
          active={sub === 'system'}
          onClick={() => setSub('system')}
        />
      </div>
    </section>
  )
}

/**
 * Chapter 6 (100vh): Monumental Closing Download Section (Arke .get inspired)
 */
export function DownloadChapter({
  language,
  theme,
  release,
  repo,
  brew,
  copied,
  onCopyBrew,
  onOpenSponsor,
}) {
  const t = (zh, en) => (language === 'en' ? en : zh)
  const [hovered, setHovered] = useState(false)
  const [pulseTime, setPulseTime] = useState(0)

  return (
    <section className="chapter chapter-get" id="download">
      <SectionStreamCanvas theme={theme} variant="get" gain={hovered ? 1.55 : 1} pulseTime={pulseTime} />

      <div className="get-center">
        <h2 className="get-title">Finder X</h2>
        <p className="get-facts">
          v0.7.3 &nbsp;·&nbsp; macOS 13+ &nbsp;·&nbsp; Apple Silicon &amp; Intel &nbsp;·&nbsp; {t('开源免费', 'Free & Open Source')}
        </p>

        <div className="get-cta-wrap">
          <EngravedEyeButton
            as="a"
            href={release}
            size="lg"
            onPointerEnter={() => setHovered(true)}
            onPointerLeave={() => setHovered(false)}
            onClick={() => setPulseTime(Date.now())}
          >
            <Download size={18} strokeWidth={1.7} />
            <span>{t('下载 Finder X', 'Download Finder X')}</span>
          </EngravedEyeButton>
        </div>

        <div className="get-builds" aria-label={t('架构与发行渠道', 'Architectures & releases')}>
          <a className="get-build-item" href={release} target="_blank" rel="noreferrer">
            <strong>Apple Silicon</strong>
            <span>M1 / M2 / M3 / M4 · DMG</span>
          </a>
          <a className="get-build-item" href={release} target="_blank" rel="noreferrer">
            <strong>Intel Mac</strong>
            <span>x86_64 · macOS 13+ · DMG</span>
          </a>
          <a className="get-build-item" href={repo + '/releases'} target="_blank" rel="noreferrer">
            <strong>{t('全部发行版', 'All Releases')}</strong>
            <span>{t('更新日志与校验值', 'Changelog & SHA256')} ↗</span>
          </a>
        </div>

        <div className="get-brew">
          <pre id="brew-code">{brew}</pre>
          <button type="button" onClick={onCopyBrew} aria-label={t('复制 Homebrew 命令', 'Copy Homebrew command')}>
            {copied ? <Check size={14} /> : <Copy size={14} />}
            <span>{copied ? t('已复制', 'Copied') : t('复制命令', 'Copy')}</span>
          </button>
        </div>

        <p className="get-trust-note">
          {t(
            '原生 Swift + AppKit 打造，零 Electron 内存负担。源码以 GPL-3.0 公开于 GitHub；首次打开如遇 macOS Gatekeeper 提示，可在「系统设置 → 隐私与安全性」点击「仍要打开」或使用 Homebrew Cask 安装。',
            'Built natively with Swift + AppKit — zero Electron overhead, open-sourced under GPL-3.0 on GitHub. If macOS Gatekeeper prompts on first launch, allow it in System Settings → Privacy & Security or install via Homebrew Cask.'
          )}
        </p>
      </div>

      <div className="footer-stack">
        <nav className="footer-guides" aria-label={t('功能专题', 'Guides')}>
          <span className="footer-guides-label">{t('专题', 'Guides')}</span>
          <a href="/alternatives">{t('竞品对比', 'Alternatives')}</a>
          <span className="footer-sep">·</span>
          <a href="/clipboard-manager">{t('剪贴板历史', 'Clipboard Manager')}</a>
          <span className="footer-sep">·</span>
          <a href="/dual-pane-finder">{t('多分区文件管理', 'Multi-Pane Finder')}</a>
        </nav>

        <footer className="site-footer centered">
        <a href="#" className="brand">
          <img src="/assets/finderx-icon.png" alt="" />
          <span>Finder X</span>
        </a>
        <span className="footer-sep">·</span>
        <a href={repo} target="_blank" rel="noreferrer">GitHub</a>
        <span className="footer-sep">·</span>
        <a href={release} target="_blank" rel="noreferrer">{t('发行版', 'Releases')}</a>
        <span className="footer-sep">·</span>
        <button type="button" className="footer-coffee-link" onClick={onOpenSponsor}>
          <Heart size={12} />
          <span>{t('赞助支持', 'Sponsor')}</span>
        </button>
        <span className="footer-sep">·</span>
        <span>GPL-3.0</span>
        </footer>
      </div>
    </section>
  )
}

/**
 * Editorial Liquid Glass Sponsor Modal:
 * WeChat & Alipay scannable QR cards + International Ko-fi support card.
 */
const SPONSOR_GLASS_OPTICS = {
  frame: true,
  refraction: 1.05,
  borderAlpha: 0.28,
  borderColor: '#ffffff',
  borderWidth: 0.6,
  dark: { borderAlpha: 0.36, borderColor: '#ffffff', tintColor: '#1d2438', tint: 0.34 },
}

export function SponsorModal({ open, onClose, language, theme = 'dark' }) {
  const t = (zh, en) => (language === 'en' ? en : zh)
  const isDark = theme === 'dark'
  const [zoomed, setZoomed] = useState(null) // 'wechat' | 'alipay' | null

  useEffect(() => {
    if (!open) {
      setZoomed(null)
      return
    }
    const onKey = (e) => {
      if (e.key === 'Escape') {
        if (zoomed) setZoomed(null)
        else onClose()
      }
    }
    window.addEventListener('keydown', onKey)
    return () => window.removeEventListener('keydown', onKey)
  }, [open, zoomed, onClose])

  if (!open) return null

  const sponsorOptics = {
    ...SPONSOR_GLASS_OPTICS,
    tintColor: isDark ? '#1e2538' : '#ffffff',
  }

  const kofiCard = (
    <a
      className="coffee-kofi-card"
      href="https://ko-fi.com/yhy00"
      target="_blank"
      rel="noreferrer"
    >
      <span className="coffee-kofi-icon" aria-hidden="true">
        <Coffee size={18} />
      </span>
      <span className="coffee-kofi-copy">
        <strong>{t('Buy me a coffee on Ko-fi', 'Support on Ko-fi')}</strong>
        <small>{t('国际渠道 · 支持 PayPal 与信用卡', 'International · PayPal & Credit Card')}</small>
      </span>
      <span className="coffee-kofi-arrow">
        <ArrowUpRight size={15} />
      </span>
    </a>
  )

  const qrGrid = (
    <div className="coffee-qr-grid">
      <button
        type="button"
        className={`coffee-qr-card wechat ${zoomed === 'wechat' ? 'zoomed' : ''}`}
        onClick={() => setZoomed((z) => (z === 'wechat' ? null : 'wechat'))}
        aria-label={t('微信赞赏码，点击可放大', 'WeChat Pay QR code, click to zoom')}
      >
        <div className="coffee-qr-head">
          <i className="coffee-dot wechat" />
          <strong>{t('微信赞赏', 'WeChat Pay')}</strong>
          <span>{zoomed === 'wechat' ? t('点击还原', 'Reset') : t('扫码支持', 'Scan QR')}</span>
        </div>
        <div className="coffee-qr-frame">
          <img src="/assets/wechat_qr.jpg" alt={t('微信赞赏码', 'WeChat Pay QR')} />
        </div>
      </button>

      <button
        type="button"
        className={`coffee-qr-card alipay ${zoomed === 'alipay' ? 'zoomed' : ''}`}
        onClick={() => setZoomed((z) => (z === 'alipay' ? null : 'alipay'))}
        aria-label={t('支付宝赞赏码，点击可放大', 'Alipay QR code, click to zoom')}
      >
        <div className="coffee-qr-head">
          <i className="coffee-dot alipay" />
          <strong>{t('支付宝赞赏', 'Alipay')}</strong>
          <span>{zoomed === 'alipay' ? t('点击还原', 'Reset') : t('扫码支持', 'Scan QR')}</span>
        </div>
        <div className="coffee-qr-frame">
          <img src="/assets/alipay_qr.jpg" alt={t('支付宝赞赏码', 'Alipay QR')} />
        </div>
      </button>
    </div>
  )

  return (
    <div
      className="coffee-backdrop"
      role="dialog"
      aria-modal="true"
      aria-labelledby="coffee-modal-title"
      onClick={onClose}
    >
      <GlassCard
        key={theme}
        surface="liquid"
        live
        tint={isDark ? 0.34 : 0.22}
        blur={10}
        optics={sponsorOptics}
        style={{ '--glass-tint': isDark ? '#1e2538' : '#ffffff' }}
        className="coffee-modal lit"
        onClick={(e) => e.stopPropagation()}
      >
        <div className="coffee-modal-inner">
          <button
            type="button"
            className="coffee-close"
            onClick={onClose}
            aria-label={t('关闭赞助窗口', 'Close sponsor modal')}
          >
            <X size={15} />
          </button>

          <div className="coffee-head">
            <span className="coffee-eyebrow">
              <Coffee size={12} />
              <span>Good software. Good coffee.</span>
            </span>
            <h3 id="coffee-modal-title">{t('支持 Finder X', 'Support Finder X')}</h3>
            <p>
              {t(
                'Finder X 免费、开源（GPL-3.0）、本地运行、无广告无订阅。如果它让你的每一台 Mac 都更顺手了一点，欢迎请开发者喝杯咖啡或奶茶。',
                'Finder X is free, open-source (GPL-3.0), local-first, with zero ads or subscriptions. If it makes your Mac feel better every day, buy the developer a coffee.'
              )}
            </p>
          </div>

          <div className="coffee-body">
            {language === 'en' ? (
              <>
                {kofiCard}
                {qrGrid}
              </>
            ) : (
              <>
                {qrGrid}
                {kofiCard}
              </>
            )}
          </div>

          <p className="coffee-foot">
            {t(
              '赞助完全自愿，不影响任何功能使用 · Independent software, supported by people like you.',
              'Completely voluntary — every feature stays free. Independent software, supported by people like you.'
            )}
          </p>
        </div>
      </GlassCard>
    </div>
  )
}
