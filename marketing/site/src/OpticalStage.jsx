import React, { useEffect, useRef } from 'react'

export const SPECTRUM_DARK = [
  [236, 76, 58],   // vermilion
  [244, 134, 54],  // tangerine
  [234, 192, 82],  // warm gold
  [106, 188, 114], // emerald
  [58, 178, 194],  // liquid cyan
  [78, 124, 236],  // sapphire
  [148, 94, 214],  // aurora violet
]

// True ordered jewel-prism spectrum tuned for Daylight Liquid Glass (rich optical refraction on pearl white)
export const SPECTRUM_LIGHT = [
  [239, 68, 68],   // prism crimson-coral
  [249, 115, 22],  // sunlit tangerine
  [234, 179, 8],   // refracted prism gold
  [16, 185, 129],  // crystal emerald
  [6, 182, 212],   // optical turquoise
  [37, 99, 235],   // jewel cobalt-sapphire
  [139, 92, 246],  // refracted amethyst
]

export function sampleSpectrum(u, isLight = false) {
  const pal = isLight ? SPECTRUM_LIGHT : SPECTRUM_DARK
  const t = Math.max(0, Math.min(0.999, u)) * (pal.length - 1)
  const i = Math.floor(t)
  const f = t - i
  const a = pal[i]
  const b = pal[i + 1] || a
  return [
    Math.round(a[0] + (b[0] - a[0]) * f),
    Math.round(a[1] + (b[1] - a[1]) * f),
    Math.round(a[2] + (b[2] - a[2]) * f),
  ]
}

/**
 * Global Hero & Starfield Optical Stage.
 * Renders a continuous left-to-right sweeping spectral rainbow trajectory:
 * - On mount: glides smoothly from left to right across the cosmic horizon (~2.7s).
 * - On scroll: tail sweeps left-to-right with silky inertia, handing off to Chapter 2's S-curve.
 * - Light mode uses optical multiply refraction + jewel prism hues so it rivals Dark mode in richness.
 */
export default function OpticalStage({ theme }) {
  const canvasRef = useRef(null)

  useEffect(() => {
    const canvas = canvasRef.current
    if (!canvas) return
    const ctx = canvas.getContext('2d')
    if (!ctx) return

    const isLight = theme === 'light'
    const reduced = window.matchMedia?.('(prefers-reduced-motion: reduce)').matches
    const clamp01 = (v) => Math.max(0, Math.min(1, v))

    let rafId = 0
    let width = window.innerWidth
    let height = window.innerHeight
    let dpr = Math.min(window.devicePixelRatio || 1, 2)

    let seed = 73319
    const rand = () => {
      seed = (seed * 1664525 + 1013904223) >>> 0
      return seed / 4294967296
    }

    // Shared sun angle distribution (top-left-biased warm highlight + cool right shoulder)
    const sunAt = (a) =>
      Math.exp(-Math.pow((a + 0.30) / 0.28, 2)) +
      0.46 * Math.exp(-Math.pow((a - 0.18) / 0.20, 2)) +
      0.18 * Math.exp(-Math.pow((a - 0.56) / 0.16, 2))

    // 14 continuous silky spectral guide rails that define the unmistakable rainbow trajectory
    const railCount = 14
    const rails = Array.from({ length: railCount }, (_, i) => {
      const u = i / (railCount - 1)
      const [r, g, b] = sampleSpectrum(u, isLight)
      return {
        u,
        rgb: `${r},${g},${b}`,
        width: (1.05 + Math.sin(u * Math.PI) * 1.15) * (isLight ? 1.18 : 1),
        alpha: 0.24 + Math.sin(u * Math.PI) * 0.22,
      }
    })

    // 26 concentric spectral lanes filled with unhurried left-to-right flowing fiber filaments
    const laneCount = 26
    const strands = []
    for (let lane = 0; lane < laneCount; lane++) {
      const u = lane / (laneCount - 1)
      const [r, g, b] = sampleSpectrum(u, isLight)
      const count = 15 + Math.floor(rand() * 7)
      for (let k = 0; k < count; k++) {
        strands.push({
          laneU: u,
          rgb: `${r},${g},${b}`,
          angle: (rand() - 0.5) * 1.8,
          span: 0.055 + rand() * 0.15,
          // Calm, unhurried left-to-right drift along the arc
          speed: 0.011 + rand() * 0.020,
          width: (0.82 + rand() * 1.48) * (isLight ? 1.12 : 1),
          alpha: 0.30 + rand() * 0.60,
          phase: rand() * Math.PI * 2,
        })
      }
    }

    // Fine sparkling micro-grains riding along the filament trajectory
    const sparks = Array.from({ length: 560 }, () => {
      const u = (rand() + rand()) * 0.5
      const [r, g, b] = sampleSpectrum(u, isLight)
      return {
        u,
        angle: (rand() - 0.5) * 1.72,
        size: (0.55 + rand() * 1.1) * (isLight ? 1.12 : 1),
        alpha: 0.22 + rand() * 0.56,
        phase: rand() * Math.PI * 2,
        speed: 0.35 + rand() * 0.85,
        drift: 0.004 + rand() * 0.007,
        rgb: `${r},${g},${b}`,
      }
    })

    // Pinpoint deep-space starfield
    const stars = Array.from({ length: 240 }, () => ({
      x: rand(),
      y: rand(),
      size: 0.45 + rand() * 1.15,
      alpha: 0.08 + rand() * 0.36,
      phase: rand() * Math.PI * 2,
      speed: 0.25 + rand() * 0.65,
    }))

    const resize = () => {
      width = Math.max(320, window.innerWidth)
      height = Math.max(480, window.innerHeight)
      dpr = Math.min(window.devicePixelRatio || 1, 2)
      canvas.width = Math.round(width * dpr)
      canvas.height = Math.round(height * dpr)
      ctx.setTransform(dpr, 0, 0, dpr, 0, 0)
    }

    resize()
    window.addEventListener('resize', resize)

    const ARC_MIN = -0.90
    const ARC_MAX = 0.90
    const ARC_SPAN = ARC_MAX - ARC_MIN
    const mountAt = performance.now()
    let smoothExit = clamp01((window.scrollY || 0) / (height * 0.96))

    const draw = (nowMs) => {
      const t = reduced ? 0 : nowMs * 0.001
      const scrollY = window.scrollY || 0

      // Graceful, unhurried left-to-right entrance sweep on mount (2.7s silky S-curve)
      const introRaw = reduced ? 1 : clamp01((nowMs - mountAt) / 2700)
      const sineEase = (1 - Math.cos(Math.PI * introRaw)) * 0.5
      const outEase = 1 - Math.pow(1 - introRaw, 2.3)
      const introP = sineEase * 0.58 + outEase * 0.42

      // Silky, weighted left-to-right scroll-out sweep
      const targetExit = clamp01(scrollY / (height * 0.96))
      smoothExit = reduced ? targetExit : smoothExit + (targetExit - smoothExit) * 0.06
      const exitEase = smoothExit * smoothExit * (3 - 2 * smoothExit)

      const tailAngle = ARC_MIN + ARC_SPAN * Math.min(1, exitEase * 1.15)
      const headAngle = Math.min(ARC_MAX + 0.08, ARC_MIN + ARC_SPAN * introP + exitEase * 0.14)
      const activeSpan = headAngle - tailAngle
      const heroFade = Math.pow(Math.max(0, 1 - exitEase * 0.94), 1.15)

      ctx.clearRect(0, 0, width, height)

      // 1. Crisp deep-space starfield (dark mode only; keep daylight glass spotless)
      if (!isLight) {
        for (let i = 0; i < stars.length; i++) {
          const s = stars[i]
          const tw = 0.5 + 0.5 * Math.sin(t * s.speed + s.phase)
          const sy = ((s.y * height - scrollY * 0.09) % height + height) % height
          const a = s.alpha * tw * 0.88
          ctx.fillStyle = `rgba(232,238,248,${a.toFixed(3)})`
          ctx.fillRect(s.x * width, sy, s.size, s.size)
        }
      }

      // 2. Hero Luminous Spectral Trajectory + Planetary Rim Glow
      if (heroFade > 0.01 && activeSpan > 0.015) {
        const cx = width * 0.5
        const baseR = Math.max(width * 0.66, 840) + exitEase * 68 + (1 - introP) * 24
        const cy = baseR + 74 - scrollY * 0.30 + (1 - introP) * 18
        const bandW =
          Math.min(184, Math.max(108, width * 0.115)) *
          (0.68 + 0.32 * introP) *
          (1 - exitEase * 0.18)

        const midR = baseR + bandW * 0.48
        const tailRad = -Math.PI / 2 + tailAngle
        const headRad = -Math.PI / 2 + headAngle
        const xTail = cx + Math.cos(tailRad) * midR
        const yTail = cy + Math.sin(tailRad) * midR
        const xHead = cx + Math.cos(headRad) * midR
        const yHead = cy + Math.sin(headRad) * midR

        ctx.save()
        ctx.globalAlpha = heroFade

        // Layer A: Atmospheric prism bloom clipped strictly to [tailAngle, headAngle]
        ctx.save()
        if (isLight) ctx.globalCompositeOperation = 'multiply'
        ctx.beginPath()
        ctx.arc(cx, cy, baseR + bandW * 0.46, tailRad, headRad)
        const glowGrad = ctx.createLinearGradient(xTail, yTail, xHead, yHead)
        if (isLight) {
          glowGrad.addColorStop(0, 'rgba(239,68,68,0)')
          glowGrad.addColorStop(0.18, 'rgba(249,115,22,0.24)')
          glowGrad.addColorStop(0.36, 'rgba(234,179,8,0.22)')
          glowGrad.addColorStop(0.54, 'rgba(16,185,129,0.22)')
          glowGrad.addColorStop(0.72, 'rgba(37,99,235,0.24)')
          glowGrad.addColorStop(0.88, 'rgba(139,92,246,0.22)')
          glowGrad.addColorStop(1, 'rgba(139,92,246,0)')
        } else {
          glowGrad.addColorStop(0, 'rgba(236,76,58,0)')
          glowGrad.addColorStop(0.20, 'rgba(244,134,54,0.19)')
          glowGrad.addColorStop(0.44, 'rgba(234,192,82,0.17)')
          glowGrad.addColorStop(0.64, 'rgba(58,178,194,0.19)')
          glowGrad.addColorStop(0.84, 'rgba(120,104,228,0.17)')
          glowGrad.addColorStop(1, 'rgba(148,94,214,0)')
        }
        ctx.strokeStyle = glowGrad
        ctx.lineWidth = bandW * (isLight ? 0.90 : 0.82)
        ctx.filter = isLight ? 'blur(24px)' : 'blur(26px)'
        ctx.stroke()
        ctx.restore()

        // Layer B: Continuous silky spectral guide rails (multiply on Light = jewel caustics; lighter on Dark = laser glow)
        ctx.save()
        ctx.globalCompositeOperation = isLight ? 'multiply' : 'lighter'
        ctx.lineCap = 'round'
        const isDrawingIn = introP < 0.985
        for (let i = 0; i < rails.length; i++) {
          const rl = rails[i]
          const r = baseR + rl.u * bandW
          const g = ctx.createLinearGradient(xTail, yTail, xHead, yHead)
          const baseA = rl.alpha * heroFade * (isLight ? 0.62 : 0.62)
          g.addColorStop(0, `rgba(${rl.rgb},0)`)
          g.addColorStop(0.14, `rgba(${rl.rgb},${(baseA * 0.72).toFixed(3)})`)
          g.addColorStop(0.55, `rgba(${rl.rgb},${baseA.toFixed(3)})`)
          g.addColorStop(0.88, `rgba(${rl.rgb},${(baseA * (isDrawingIn ? 1.28 : 0.75)).toFixed(3)})`)
          g.addColorStop(1, `rgba(${rl.rgb},${(isDrawingIn ? baseA * 0.24 : 0).toFixed(3)})`)
          ctx.strokeStyle = g
          ctx.lineWidth = rl.width
          ctx.beginPath()
          ctx.arc(cx, cy, r, tailRad, headRad)
          ctx.stroke()
        }

        // Layer C: Directional left-to-right flowing luminous fiber streaks along the trajectory
        if (isLight) ctx.globalCompositeOperation = 'source-over'
        for (let i = 0; i < strands.length; i++) {
          const st = strands[i]
          let a0 = st.angle + t * st.speed + exitEase * 0.42
          a0 = ((((a0 - ARC_MIN) % ARC_SPAN) + ARC_SPAN) % ARC_SPAN) + ARC_MIN
          const rawA1 = a0 + st.span
          const c0 = Math.max(tailAngle, a0)
          const c1 = Math.min(headAngle, rawA1)
          if (c1 <= c0) continue

          const mid = (c0 + c1) * 0.5
          const worldEdge = Math.max(0, 1 - Math.pow(Math.abs(mid) / 0.89, 2.3))
          const tailEnv = clamp01((mid - tailAngle) / 0.16)
          const headEnv = isDrawingIn ? clamp01((headAngle - mid) / 0.12 + 0.35) : clamp01((headAngle - mid) / 0.14)
          const tipBoost = isDrawingIn && headAngle - mid < 0.16 ? 1.42 : 1

          const sunBoost = isLight
            ? 0.42 + 0.58 * Math.min(1, sunAt(mid))
            : 0.24 + 0.76 * Math.min(1, sunAt(mid))
          const pulse = 0.74 + 0.26 * Math.sin(t * 0.95 + st.phase)
          const alpha = Math.min(
            1,
            st.alpha * worldEdge * tailEnv * headEnv * tipBoost * sunBoost * pulse * heroFade * (isLight ? 0.68 : 0.86)
          )
          if (alpha <= 0.015) continue

          const r = baseR + st.laneU * bandW
          ctx.strokeStyle = `rgba(${st.rgb},${alpha.toFixed(3)})`
          ctx.lineWidth = st.width * (tipBoost > 1 ? 1.15 : 1)
          ctx.beginPath()
          ctx.arc(cx, cy, r, -Math.PI / 2 + c0, -Math.PI / 2 + c1)
          ctx.stroke()
        }

        // Layer D: Luminous leading wavefront glow while painting from left to right
        if (introP > 0.02 && introP < 0.98 && heroFade > 0.1) {
          const leadFade = Math.sin(introP * Math.PI) * heroFade
          const leadR = bandW * 0.74
          const leadGrad = ctx.createRadialGradient(xHead, yHead, 2, xHead, yHead, leadR)
          if (isLight) {
            leadGrad.addColorStop(0, `rgba(255,255,255,${(0.75 * leadFade).toFixed(3)})`)
            leadGrad.addColorStop(0.32, `rgba(249,115,22,${(0.30 * leadFade).toFixed(3)})`)
            leadGrad.addColorStop(0.65, `rgba(37,99,235,${(0.18 * leadFade).toFixed(3)})`)
            leadGrad.addColorStop(1, 'rgba(139,92,246,0)')
          } else {
            leadGrad.addColorStop(0, `rgba(255,250,242,${(0.48 * leadFade).toFixed(3)})`)
            leadGrad.addColorStop(0.35, `rgba(120,210,255,${(0.24 * leadFade).toFixed(3)})`)
            leadGrad.addColorStop(1, 'rgba(120,210,255,0)')
          }
          ctx.fillStyle = leadGrad
          ctx.beginPath()
          ctx.arc(xHead, yHead, leadR, 0, Math.PI * 2)
          ctx.fill()
        }

        // Fine sparkling dust embedded in the active trajectory
        for (let i = 0; i < sparks.length; i++) {
          const sp = sparks[i]
          let spA = sp.angle + t * sp.drift
          spA = ((((spA - ARC_MIN) % ARC_SPAN) + ARC_SPAN) % ARC_SPAN) + ARC_MIN
          if (spA < tailAngle || spA > headAngle) continue
          const ang = -Math.PI / 2 + spA
          const r = baseR + sp.u * bandW
          const x = cx + Math.cos(ang) * r
          const y = cy + Math.sin(ang) * r
          const edge = Math.max(0, 1 - Math.pow(Math.abs(spA) / 0.86, 2.2))
          const env = clamp01((spA - tailAngle) / 0.14) * clamp01((headAngle - spA) / 0.10)
          const a =
            sp.alpha *
            edge *
            env *
            (0.55 + 0.45 * Math.sin(t * sp.speed + sp.phase)) *
            heroFade *
            (isLight ? 0.56 : 0.75)
          if (a <= 0.02) continue
          ctx.fillStyle = `rgba(${sp.rgb},${a.toFixed(3)})`
          ctx.fillRect(x, y, sp.size, sp.size)
        }
        ctx.restore()

        // Planetary Horizon Rim Glow — sweeps left-to-right with gentle phase lag
        const rimIntroRaw = reduced ? 1 : clamp01((introRaw - 0.10) / 0.84)
        const rimIntro = (1 - Math.cos(Math.PI * rimIntroRaw)) * 0.5
        const RIM_MIN = -Math.PI * 0.20
        const RIM_MAX = Math.PI * 0.20
        const RIM_SPAN = RIM_MAX - RIM_MIN
        const rimTail = RIM_MIN + RIM_SPAN * Math.min(1, exitEase * 1.15)
        const rimHead = RIM_MIN + RIM_SPAN * rimIntro

        if (rimHead - rimTail > 0.015) {
          ctx.save()
          const rimR = baseR - 64
          const rimCy = cy + 168
          const rimGrad = ctx.createLinearGradient(cx - 560, 0, cx + 560, 0)
          if (isLight) {
            rimGrad.addColorStop(0, 'rgba(249,115,22,0)')
            rimGrad.addColorStop(0.22, 'rgba(249,115,22,0.42)')
            rimGrad.addColorStop(0.44, 'rgba(6,182,212,0.56)')
            rimGrad.addColorStop(0.62, 'rgba(37,99,235,0.62)')
            rimGrad.addColorStop(0.82, 'rgba(139,92,246,0.42)')
            rimGrad.addColorStop(1, 'rgba(139,92,246,0)')
          } else {
            rimGrad.addColorStop(0, 'rgba(255,255,255,0)')
            rimGrad.addColorStop(0.22, 'rgba(255,244,230,0.26)')
            rimGrad.addColorStop(0.45, 'rgba(255,255,255,0.92)')
            rimGrad.addColorStop(0.56, 'rgba(218,236,255,0.72)')
            rimGrad.addColorStop(0.78, 'rgba(180,210,255,0.22)')
            rimGrad.addColorStop(1, 'rgba(255,255,255,0)')
          }
          ctx.beginPath()
          ctx.arc(cx, rimCy, rimR, -Math.PI / 2 + rimTail, -Math.PI / 2 + rimHead)
          ctx.strokeStyle = rimGrad
          ctx.lineWidth = isLight ? 13 : 11
          ctx.filter = 'blur(8px)'
          ctx.globalAlpha = heroFade * (isLight ? 0.56 : 0.44)
          ctx.stroke()

          ctx.filter = 'none'
          ctx.lineWidth = isLight ? 1.5 : 1.25
          ctx.globalAlpha = heroFade * (isLight ? 0.85 : 0.9)
          ctx.stroke()
          ctx.restore()
        }

        ctx.restore()
      }

      if (!reduced) rafId = requestAnimationFrame(draw)
    }

    rafId = requestAnimationFrame(draw)
    return () => {
      cancelAnimationFrame(rafId)
      window.removeEventListener('resize', resize)
    }
  }, [theme])

  return (
    <div className="optical-stage" aria-hidden="true">
      <canvas ref={canvasRef} className="optical-canvas" />
      <div className="optical-grain" />
    </div>
  )
}
