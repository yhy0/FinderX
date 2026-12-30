import React, { useEffect, useMemo, useState } from 'react'
import { Download, Globe, Star } from 'lucide-react'
import { SectionStreamCanvas } from './Showcases.jsx'

const repo = 'https://github.com/yhy0/FinderX'

const FALLBACK = {
  stars: 16,
  totalDownloads: 641,
  latestRelease: 'v0.7.2',
  fallback: true,
  starHistory: [
    { date: '2026-12-01', count: 1, cumulative: 1 },
    { date: '2026-12-02', count: 1, cumulative: 2 },
    { date: '2026-12-07', count: 1, cumulative: 3 },
    { date: '2026-12-14', count: 1, cumulative: 4 },
    { date: '2026-12-29', count: 6, cumulative: 10 },
    { date: '2026-12-30', count: 6, cumulative: 16 },
  ],
  releases: [
    { tag: 'v0.1.0', publishedAt: '2026-12-01T17:57:22Z', downloads: 5, cumulativeDownloads: 5 },
    { tag: 'v0.1.1', publishedAt: '2026-12-02T08:20:11Z', downloads: 14, cumulativeDownloads: 19 },
    { tag: 'v0.1.2', publishedAt: '2026-12-02T10:04:33Z', downloads: 28, cumulativeDownloads: 47 },
    { tag: 'v0.2.0', publishedAt: '2026-12-03T08:55:13Z', downloads: 17, cumulativeDownloads: 64 },
    { tag: 'v0.2.1', publishedAt: '2026-12-03T13:30:20Z', downloads: 25, cumulativeDownloads: 89 },
    { tag: 'v0.3.0', publishedAt: '2026-12-07T08:41:18Z', downloads: 43, cumulativeDownloads: 132 },
    { tag: 'v0.4.0', publishedAt: '2026-12-08T14:09:49Z', downloads: 10, cumulativeDownloads: 142 },
    { tag: 'v0.4.1', publishedAt: '2026-12-08T16:03:58Z', downloads: 39, cumulativeDownloads: 181 },
    { tag: 'v0.5.0', publishedAt: '2026-12-12T06:35:26Z', downloads: 8, cumulativeDownloads: 189 },
    { tag: 'v0.5.1', publishedAt: '2026-12-12T13:09:56Z', downloads: 23, cumulativeDownloads: 212 },
    { tag: 'v0.6.0', publishedAt: '2026-12-13T15:00:45Z', downloads: 22, cumulativeDownloads: 234 },
    { tag: 'v0.6.5', publishedAt: '2026-12-14T17:19:19Z', downloads: 19, cumulativeDownloads: 253 },
    { tag: 'v0.6.6', publishedAt: '2026-12-15T09:54:47Z', downloads: 21, cumulativeDownloads: 274 },
    { tag: 'v0.6.7', publishedAt: '2026-12-19T11:11:58Z', downloads: 10, cumulativeDownloads: 284 },
    { tag: 'v0.6.8', publishedAt: '2026-12-21T09:27:43Z', downloads: 56, cumulativeDownloads: 340 },
    { tag: 'v0.6.9', publishedAt: '2026-12-23T09:22:00Z', downloads: 74, cumulativeDownloads: 414 },
    { tag: 'v0.7.0', publishedAt: '2026-12-27T04:43:15Z', downloads: 38, cumulativeDownloads: 452 },
    { tag: 'v0.7.1', publishedAt: '2026-12-27T18:49:31Z', downloads: 36, cumulativeDownloads: 488 },
    { tag: 'v0.7.2', publishedAt: '2026-12-29T11:04:35Z', downloads: 153, cumulativeDownloads: 641 },
  ],
  visits: { total: 0, today: 0, daily: [], countries: [], countryCount: 0 },
  brewInstalls: { total: 0, byTag: [] },
}

const COUNTRY_META = {
  CN: { zh: '中国', en: 'China', flag: '🇨🇳', lat: 35.0, lon: 104.2 },
  US: { zh: '美国', en: 'United States', flag: '🇺🇸', lat: 39.8, lon: -98.6 },
  JP: { zh: '日本', en: 'Japan', flag: '🇯🇵', lat: 36.2, lon: 138.3 },
  HK: { zh: '中国香港', en: 'Hong Kong', flag: '🇭🇰', lat: 22.3, lon: 114.2 },
  TW: { zh: '中国台湾', en: 'Taiwan', flag: '🇹🇼', lat: 23.7, lon: 121.0 },
  MO: { zh: '中国澳门', en: 'Macao', flag: '🇲🇴', lat: 22.2, lon: 113.5 },
  SG: { zh: '新加坡', en: 'Singapore', flag: '🇸🇬', lat: 1.35, lon: 103.8 },
  GB: { zh: '英国', en: 'United Kingdom', flag: '🇬🇧', lat: 55.4, lon: -3.4 },
  DE: { zh: '德国', en: 'Germany', flag: '🇩🇪', lat: 51.2, lon: 10.4 },
  FR: { zh: '法国', en: 'France', flag: '🇫🇷', lat: 46.2, lon: 2.2 },
  CA: { zh: '加拿大', en: 'Canada', flag: '🇨🇦', lat: 56.1, lon: -106.3 },
  AU: { zh: '澳大利亚', en: 'Australia', flag: '🇦🇺', lat: -25.3, lon: 133.8 },
  KR: { zh: '韩国', en: 'South Korea', flag: '🇰🇷', lat: 35.9, lon: 127.8 },
  NL: { zh: '荷兰', en: 'Netherlands', flag: '🇳🇱', lat: 52.1, lon: 5.3 },
  IN: { zh: '印度', en: 'India', flag: '🇮🇳', lat: 20.6, lon: 79.0 },
  RU: { zh: '俄罗斯', en: 'Russia', flag: '🇷🇺', lat: 61.5, lon: 105.3 },
  BR: { zh: '巴西', en: 'Brazil', flag: '🇧🇷', lat: -14.2, lon: -51.9 },
  SE: { zh: '瑞典', en: 'Sweden', flag: '🇸🇪', lat: 60.1, lon: 18.6 },
  CH: { zh: '瑞士', en: 'Switzerland', flag: '🇨🇭', lat: 46.8, lon: 8.2 },
  MY: { zh: '马来西亚', en: 'Malaysia', flag: '🇲🇾', lat: 4.2, lon: 101.9 },
  TH: { zh: '泰国', en: 'Thailand', flag: '🇹🇭', lat: 15.9, lon: 100.9 },
  VN: { zh: '越南', en: 'Vietnam', flag: '🇻🇳', lat: 14.1, lon: 108.3 },
  ID: { zh: '印度尼西亚', en: 'Indonesia', flag: '🇮🇩', lat: -0.8, lon: 113.9 },
  PH: { zh: '菲律宾', en: 'Philippines', flag: '🇵🇭', lat: 12.9, lon: 121.8 },
  IT: { zh: '意大利', en: 'Italy', flag: '🇮🇹', lat: 41.9, lon: 12.6 },
  ES: { zh: '西班牙', en: 'Spain', flag: '🇪🇸', lat: 40.5, lon: -3.7 },
  PL: { zh: '波兰', en: 'Poland', flag: '🇵🇱', lat: 51.9, lon: 19.1 },
  UA: { zh: '乌克兰', en: 'Ukraine', flag: '🇺🇦', lat: 48.4, lon: 31.2 },
  TR: { zh: '土耳其', en: 'Türkiye', flag: '🇹🇷', lat: 38.9, lon: 35.2 },
  AE: { zh: '阿联酋', en: 'United Arab Emirates', flag: '🇦🇪', lat: 23.4, lon: 53.8 },
  IL: { zh: '以色列', en: 'Israel', flag: '🇮🇱', lat: 31.0, lon: 34.8 },
  MX: { zh: '墨西哥', en: 'Mexico', flag: '🇲🇽', lat: 23.6, lon: -102.5 },
  AR: { zh: '阿根廷', en: 'Argentina', flag: '🇦🇷', lat: -38.4, lon: -63.6 },
  ZA: { zh: '南非', en: 'South Africa', flag: '🇿🇦', lat: -30.6, lon: 22.9 },
  NZ: { zh: '新西兰', en: 'New Zealand', flag: '🇳🇿', lat: -40.9, lon: 174.9 },
  IE: { zh: '爱尔兰', en: 'Ireland', flag: '🇮🇪', lat: 53.1, lon: -7.7 },
  FI: { zh: '芬兰', en: 'Finland', flag: '🇫🇮', lat: 61.9, lon: 25.7 },
  NO: { zh: '挪威', en: 'Norway', flag: '🇳🇴', lat: 60.5, lon: 8.5 },
  DK: { zh: '丹麦', en: 'Denmark', flag: '🇩🇰', lat: 56.3, lon: 9.5 },
  BE: { zh: '比利时', en: 'Belgium', flag: '🇧🇪', lat: 50.5, lon: 4.5 },
  AT: { zh: '奥地利', en: 'Austria', flag: '🇦🇹', lat: 47.5, lon: 14.5 },
  CZ: { zh: '捷克', en: 'Czechia', flag: '🇨🇿', lat: 49.8, lon: 15.5 },
  PT: { zh: '葡萄牙', en: 'Portugal', flag: '🇵🇹', lat: 39.4, lon: -8.2 },
  RO: { zh: '罗马尼亚', en: 'Romania', flag: '🇷🇴', lat: 45.9, lon: 24.9 },
  CL: { zh: '智利', en: 'Chile', flag: '🇨🇱', lat: -35.7, lon: -71.5 },
  CO: { zh: '哥伦比亚', en: 'Colombia', flag: '🇨🇴', lat: 4.6, lon: -74.3 },
  SA: { zh: '沙特阿拉伯', en: 'Saudi Arabia', flag: '🇸🇦', lat: 23.9, lon: 45.1 },
}

const CONTINENT_POLYGONS = [
  [[-168, 66], [-140, 70], [-115, 70], [-82, 65], [-60, 52], [-66, 44], [-75, 35], [-81, 25], [-90, 21], [-97, 16], [-105, 19], [-117, 32], [-125, 48], [-142, 60], [-162, 60]],
  [[-52, 82], [-20, 82], [-22, 66], [-44, 60], [-56, 70]],
  [[-80, 10], [-62, 10], [-48, 0], [-35, -8], [-40, -23], [-54, -35], [-66, -54], [-74, -52], [-72, -32], [-80, -14], [-81, -2]],
  [[-10, 36], [4, 36], [16, 38], [28, 41], [40, 48], [56, 62], [40, 70], [18, 70], [4, 62], [-8, 56], [-10, 44]],
  [[-16, 16], [-6, 35], [10, 37], [32, 31], [43, 12], [51, 10], [41, -10], [34, -26], [20, -35], [14, -24], [8, -4], [-14, 6]],
  [[36, 42], [56, 46], [62, 66], [96, 74], [140, 72], [170, 66], [160, 54], [142, 46], [130, 34], [122, 22], [108, 12], [100, 2], [94, 16], [80, 8], [68, 22], [56, 24], [44, 14], [35, 30]],
  [[130, 31], [140, 35], [145, 44], [140, 44], [134, 36]],
  [[96, 5], [118, 4], [128, -6], [112, -9], [104, -6]],
  [[114, -22], [130, -12], [146, -16], [154, -28], [148, -38], [134, -35], [116, -34]],
  [[167, -46], [178, -36], [176, -42], [169, -46]],
]

function pointInPolygon(x, y, poly) {
  let inside = false
  for (let i = 0, j = poly.length - 1; i < poly.length; j = i++) {
    const xi = poly[i][0]
    const yi = poly[i][1]
    const xj = poly[j][0]
    const yj = poly[j][1]
    const intersect = yi > y !== yj > y && x < ((xj - xi) * (y - yi)) / (yj - yi + 1e-9) + xi
    if (intersect) inside = !inside
  }
  return inside
}

function projectLonLat(lon, lat) {
  const x = 20 + ((lon + 175) / 355) * 760
  const y = 18 + ((78 - lat) / 134) * 344
  return { x, y }
}

const WORLD_MAP_DOTS = (() => {
  const dots = []
  for (let lat = 74; lat >= -54; lat -= 4.2) {
    for (let lon = -170; lon <= 176; lon += 4.6) {
      if (CONTINENT_POLYGONS.some((poly) => pointInPolygon(lon, lat, poly))) {
        dots.push(projectLonLat(lon, lat))
      }
    }
  }
  return dots
})()

function flagFor(code) {
  const upper = String(code || '').toUpperCase()
  if (COUNTRY_META[upper]) return COUNTRY_META[upper].flag
  if (!/^[A-Z]{2}$/.test(upper)) return '🏳️'
  return String.fromCodePoint(0x1f1e6 + upper.charCodeAt(0) - 65, 0x1f1e6 + upper.charCodeAt(1) - 65)
}

function countryLabel(code, language) {
  const meta = COUNTRY_META[String(code || '').toUpperCase()]
  if (!meta) return String(code || '').toUpperCase()
  return language === 'en' ? meta.en : meta.zh
}

function formatNumber(n) {
  const value = Number(n)
  if (!Number.isFinite(value)) return '—'
  return value.toLocaleString('en-US')
}

function shortDate(iso, language) {
  if (!iso) return ''
  const d = new Date(iso.length === 10 ? iso + 'T00:00:00Z' : iso)
  if (Number.isNaN(d.getTime())) return iso
  return d.toLocaleDateString(language === 'en' ? 'en-US' : 'zh-CN', {
    month: 'short',
    day: 'numeric',
    timeZone: 'UTC',
  })
}

function niceMax(value) {
  const n = Math.max(1, Number(value) || 1)
  const pow = 10 ** Math.floor(Math.log10(n))
  const scaled = n / pow
  const nice = scaled <= 1 ? 1 : scaled <= 2 ? 2 : scaled <= 5 ? 5 : 10
  return nice * pow
}

function StarChart({ history, language, t }) {
  const [hover, setHover] = useState(null)
  const width = 640
  const height = 268
  const pad = { l: 38, r: 18, t: 18, b: 36 }
  const points = history && history.length ? history : []
  const times = points.map((p) => Date.parse(p.date + 'T00:00:00Z'))
  const minT = times.length ? Math.min(...times) : 0
  const maxT = times.length ? Math.max(...times) : 1
  const span = Math.max(1, maxT - minT)
  const yMax = niceMax(Math.max(...points.map((p) => p.cumulative), 1))
  const innerW = width - pad.l - pad.r
  const innerH = height - pad.t - pad.b
  const coords = points.map((p, i) => {
    const x = pad.l + ((times[i] - minT) / span) * innerW
    const y = pad.t + innerH - (p.cumulative / yMax) * innerH
    return { ...p, x, y }
  })
  const line = coords.map((p, i) => (i ? 'L' : 'M') + p.x.toFixed(1) + ' ' + p.y.toFixed(1)).join(' ')
  const area = coords.length
    ? line + ' L' + coords[coords.length - 1].x.toFixed(1) + ' ' + (pad.t + innerH) + ' L' + coords[0].x.toFixed(1) + ' ' + (pad.t + innerH) + ' Z'
    : ''
  const ticks = [0, 0.5, 1].map((f) => Math.round(yMax * f))
  const labelIdx = coords.length <= 4 ? coords.map((_, i) => i) : [0, Math.floor((coords.length - 1) / 2), coords.length - 1]

  const onMove = (event) => {
    if (!coords.length) return
    const svg = event.currentTarget
    const rect = svg.getBoundingClientRect()
    const x = ((event.clientX - rect.left) / rect.width) * width
    let best = 0
    let dist = Infinity
    coords.forEach((p, i) => {
      const d = Math.abs(p.x - x)
      if (d < dist) {
        dist = d
        best = i
      }
    })
    setHover(best)
  }

  const active = hover == null ? null : coords[hover]

  return (
    <div className="fx-chart" onMouseLeave={() => setHover(null)}>
      <svg viewBox={'0 0 ' + width + ' ' + height} role="img" aria-label={t('Star 历史曲线', 'Star history curve')} onMouseMove={onMove} onPointerDown={onMove}>
        <defs>
          <linearGradient id="fxStarFill" x1="0" y1="0" x2="0" y2="1">
            <stop offset="0%" stopColor="#e1b54f" stopOpacity="0.38" />
            <stop offset="100%" stopColor="#e1b54f" stopOpacity="0.02" />
          </linearGradient>
        </defs>
        {ticks.map((tick) => {
          const y = pad.t + innerH - (tick / yMax) * innerH
          return (
            <g key={tick}>
              <line x1={pad.l} x2={width - pad.r} y1={y} y2={y} className="fx-chart-grid" />
              <text x={pad.l - 8} y={y + 4} textAnchor="end" className="fx-chart-axis">{tick}</text>
            </g>
          )
        })}
        {area && <path d={area} fill="url(#fxStarFill)" />}
        {line && <path d={line} className="fx-star-line" fill="none" />}
        {coords.map((p, i) => (
          <circle key={p.date} cx={p.x} cy={p.y} r={hover === i ? 5 : 3.2} className="fx-star-dot" />
        ))}
        {labelIdx.map((i) => (
          <text key={coords[i].date} x={coords[i].x} y={height - 12} textAnchor="middle" className="fx-chart-axis">
            {shortDate(coords[i].date, language)}
          </text>
        ))}
        {active && <line x1={active.x} x2={active.x} y1={pad.t} y2={pad.t + innerH} className="fx-chart-cursor" />}
      </svg>
      {active && (
        <div className="fx-chart-tip" style={{ left: (active.x / width) * 100 + '%', top: (active.y / height) * 100 + '%' }}>
          <strong>{shortDate(active.date, language)}</strong>
          <span>{t('累计 Star', 'Cumulative stars')} {formatNumber(active.cumulative)}</span>
          <span>{t('当日新增', 'New that day')} {formatNumber(active.count)}</span>
        </div>
      )}
    </div>
  )
}

function DownloadChart({ releases, language, t }) {
  const [hover, setHover] = useState(null)
  const width = 640
  const height = 268
  const pad = { l: 38, r: 40, t: 18, b: 42 }
  const rows = releases && releases.length ? releases : []
  const innerW = width - pad.l - pad.r
  const innerH = height - pad.t - pad.b
  const barMax = niceMax(Math.max(...rows.map((r) => r.downloads), 1))
  const cumMax = niceMax(Math.max(...rows.map((r) => r.cumulativeDownloads), 1))
  const slot = rows.length ? innerW / rows.length : innerW
  const barW = Math.max(6, Math.min(18, slot * 0.52))
  const coords = rows.map((r, i) => {
    const x = pad.l + slot * i + slot / 2
    const barH = (r.downloads / barMax) * innerH
    const y = pad.t + innerH - (r.cumulativeDownloads / cumMax) * innerH
    return { ...r, x, barH, y, base: pad.t + innerH }
  })
  const line = coords.map((p, i) => (i ? 'L' : 'M') + p.x.toFixed(1) + ' ' + p.y.toFixed(1)).join(' ')
  const active = hover == null ? null : coords[hover]

  const onMove = (event) => {
    if (!coords.length) return
    const rect = event.currentTarget.getBoundingClientRect()
    const x = ((event.clientX - rect.left) / rect.width) * width
    let best = 0
    let dist = Infinity
    coords.forEach((p, i) => {
      const d = Math.abs(p.x - x)
      if (d < dist) {
        dist = d
        best = i
      }
    })
    setHover(best)
  }

  return (
    <div className="fx-chart" onMouseLeave={() => setHover(null)}>
      <svg viewBox={'0 0 ' + width + ' ' + height} role="img" aria-label={t('各版本下载量', 'Downloads by release')} onMouseMove={onMove} onPointerDown={onMove}>
        {[0, 0.5, 1].map((f) => {
          const y = pad.t + innerH - f * innerH
          return (
            <g key={f}>
              <line x1={pad.l} x2={width - pad.r} y1={y} y2={y} className="fx-chart-grid" />
              <text x={pad.l - 8} y={y + 4} textAnchor="end" className="fx-chart-axis">{Math.round(barMax * f)}</text>
              <text x={width - pad.r + 8} y={y + 4} textAnchor="start" className="fx-chart-axis fx-chart-axis-cum">{Math.round(cumMax * f)}</text>
            </g>
          )
        })}
        {coords.map((p, i) => (
          <rect
            key={p.tag}
            x={p.x - barW / 2}
            y={p.base - p.barH}
            width={barW}
            height={Math.max(1, p.barH)}
            rx="3"
            className={'fx-dl-bar' + (hover === i ? ' is-active' : '')}
          />
        ))}
        {line && <path d={line} className="fx-dl-line" fill="none" />}
        {coords.map((p, i) => (
          <circle key={p.tag + '-dot'} cx={p.x} cy={p.y} r={hover === i ? 4.4 : 2.6} className="fx-dl-dot" />
        ))}
        {coords.map((p, i) => (
          (i === 0 || i === coords.length - 1 || i % 3 === 0) ? (
            <text key={p.tag + '-label'} x={p.x} y={height - 14} textAnchor="middle" className="fx-chart-axis">{p.tag.replace('v', '')}</text>
          ) : null
        ))}
      </svg>
      {active && (
        <div className="fx-chart-tip" style={{ left: (active.x / width) * 100 + '%', top: Math.max(8, (active.y / height) * 100 - 8) + '%' }}>
          <strong>{active.tag}</strong>
          <span>{shortDate(active.publishedAt, language)}</span>
          <span>{t('本版本下载', 'This release')} {formatNumber(active.downloads)}</span>
          <span>{t('累计下载', 'Cumulative')} {formatNumber(active.cumulativeDownloads)}</span>
        </div>
      )}
    </div>
  )
}

function WorldMap({ countries, countryCount, language, t, loading }) {
  const [hover, setHover] = useState(null)
  const rows = (countries || []).map((row) => {
    const code = String(row.country || '').toUpperCase()
    const meta = COUNTRY_META[code]
    const lat = row.lat == null ? meta?.lat : Number(row.lat)
    const lon = row.lon == null ? meta?.lon : Number(row.lon)
    return { ...row, code, lat, lon, views: Number(row.views || 0) }
  }).filter((row) => Number.isFinite(row.lat) && Number.isFinite(row.lon))
  const max = Math.max(1, ...rows.map((r) => r.views))
  const active = hover == null ? null : rows.find((r) => r.code === hover) || null
  const top = (countries || []).slice(0, 8)
  const topMax = Math.max(1, ...top.map((r) => Number(r.views || 0)))

  return (
    <div className="obsidian-window lit fx-map-card">
      <div className="fx-card-head">
        <div>
          <p className="fx-card-kicker">{t('全球访客', 'Global visitors')}</p>
          <h3>{t('点阵世界地图', 'Dotted world map')}</h3>
        </div>
        <div className="fx-map-count">
          <Globe size={14} />
          <span>{formatNumber(countryCount || rows.length)}</span>
          <em>{t('个国家与地区', 'countries & regions')}</em>
        </div>
      </div>
      <div className="fx-map-layout">
        <div className="fx-map-stage">
          <svg viewBox="0 0 800 380" role="img" aria-label={t('访客国家分布', 'Visitor countries')}>
            {[95, 190, 285].map((y) => (
              <line key={'lat-' + y} x1="16" y1={y} x2="784" y2={y} className="fx-map-grid" />
            ))}
            {[200, 400, 600].map((x) => (
              <line key={'lon-' + x} x1={x} y1="16" x2={x} y2="364" className="fx-map-grid" />
            ))}
            <g className="fx-map-dots">
              {WORLD_MAP_DOTS.map((d, i) => (
                <circle key={i} cx={d.x} cy={d.y} r="1.55" />
              ))}
            </g>
            {rows.map((row) => {
              const { x, y } = projectLonLat(row.lon, row.lat)
              const weight = Math.max(0.25, Math.min(1, row.views / max))
              const r = 3.4 + weight * 3.4
              return (
                <g
                  key={row.code}
                  transform={'translate(' + x.toFixed(1) + ', ' + y.toFixed(1) + ')'}
                  className="fx-map-marker"
                  onMouseEnter={() => setHover(row.code)}
                  onMouseLeave={() => setHover((cur) => (cur === row.code ? null : cur))}
                  onFocus={() => setHover(row.code)}
                  onBlur={() => setHover(null)}
                  tabIndex={0}
                  role="img"
                  aria-label={countryLabel(row.code, language) + ' ' + row.views}
                >
                  <circle r={r * 2.3} className="fx-map-aura" />
                  <circle r={r * 1.8} className="fx-map-pulse" />
                  <circle r={r} className="fx-map-core" />
                </g>
              )
            })}
          </svg>
          {active && (
            <div className="fx-map-tip">
              <strong>{flagFor(active.code)} {countryLabel(active.code, language)}</strong>
              <span>{formatNumber(active.views)} {t('次访问', 'visits')}</span>
            </div>
          )}
          {!loading && rows.length === 0 && (
            <p className="fx-map-empty">{t('访问数据正在积累，国家分布会显示在这张地图上。', 'Visit data is still accumulating. Countries will appear on this map.')}</p>
          )}
        </div>
        <div className="fx-country-list">
          <p className="fx-card-kicker">{t('主要来源', 'Top countries')}</p>
          {top.length === 0 ? (
            <p className="fx-country-empty">{loading ? t('正在读取…', 'Loading…') : t('暂无国家数据', 'No country data yet')}</p>
          ) : (
            <ul>
              {top.map((row) => {
                const code = String(row.country || '').toUpperCase()
                const views = Number(row.views || 0)
                return (
                  <li key={code} onMouseEnter={() => setHover(code)} onMouseLeave={() => setHover(null)}>
                    <span className="fx-country-name">{flagFor(code)} {countryLabel(code, language)}</span>
                    <span className="fx-country-bar" aria-hidden="true"><i style={{ width: Math.max(8, (views / topMax) * 100) + '%' }} /></span>
                    <b>{formatNumber(views)}</b>
                  </li>
                )
              })}
            </ul>
          )}
          <p className="fx-privacy-note">{t('仅统计国家/地区汇总，不保存 IP、不使用 Cookie。', 'Country-level totals only. No IP addresses and no cookies.')}</p>
        </div>
      </div>
    </div>
  )
}

export default function StatsSection({ language, theme }) {
  const t = (zh, en) => (language === 'en' ? en : zh)
  const [stats, setStats] = useState(null)
  const [status, setStatus] = useState('loading')

  useEffect(() => {
    let cancelled = false
    fetch('/api/stats', { headers: { Accept: 'application/json' } })
      .then((res) => {
        if (!res.ok) throw new Error('stats ' + res.status)
        return res.json()
      })
      .then((data) => {
        if (cancelled) return
        if (!data || data.ok === false) throw new Error('bad stats')
        setStats(data)
        setStatus(data.fallback ? 'fallback' : 'live')
      })
      .catch(() => {
        if (cancelled) return
        setStats(FALLBACK)
        setStatus('fallback')
      })
    return () => {
      cancelled = true
    }
  }, [])

  const data = stats || FALLBACK
  const visits = data.visits || FALLBACK.visits
  const brewInstalls = data.brewInstalls || FALLBACK.brewInstalls
  const loading = status === 'loading'
  const stars = loading ? null : data.stars
  const downloads = loading ? null : data.totalDownloads
  const visitTotal = loading ? null : visits.total
  const brewTotal = loading ? null : Number(brewInstalls.total || 0)

  const liveLabel = useMemo(() => {
    if (status === 'loading') return t('正在同步 GitHub…', 'Syncing GitHub…')
    if (status === 'fallback') return t('GitHub 快照 · 稍后自动刷新', 'GitHub snapshot · refreshes shortly')
    return t('GitHub 实时同步 · 每小时缓存', 'Live via GitHub · Cached hourly')
  }, [status, language])

  return (
    <section className="chapter chapter-seo seo-section fx-stats" id="stats" aria-labelledby="stats-title">
      <SectionStreamCanvas theme={theme} variant="spotlight" />
      <div className="chapter-head seo-head">
        <p className="seo-kicker">{t('社区数据', 'Community')}</p>
        <h2 id="stats-title">{t('Star、下载与官网访问', 'Stars, downloads, and site visits')}</h2>
        <p className="seo-lead">
          {t(
            '来自 GitHub 的 Star 与发行版下载，以及官网自身的隐私友好访问统计。',
            'GitHub stars and release downloads, plus privacy-first visit counts from this site.'
          )}
        </p>
        <p className="fx-live"><i />{liveLabel}</p>
      </div>

      <div className={'obsidian-window lit fx-kpi-strip' + (loading ? ' is-loading' : '')}>
        <div className="fx-kpi">
          <span className="fx-kpi-icon star"><Star size={15} /></span>
          <div>
            <p>{t('GitHub Stars', 'GitHub Stars')}</p>
            <strong>{stars == null ? '··' : formatNumber(stars)}</strong>
          </div>
          <a href={repo + '/stargazers'} target="_blank" rel="noreferrer">{t('查看', 'View')}</a>
        </div>
        <div className="fx-kpi">
          <span className="fx-kpi-icon dl"><Download size={15} /></span>
          <div>
            <p>{t('发行版下载', 'Release Downloads')}</p>
            <strong>{downloads == null ? '··' : formatNumber(downloads)}</strong>
            <small className="fx-kpi-brew">{brewTotal == null ? '' : t('含 Homebrew 安装 ' + formatNumber(brewTotal) + ' 次', 'incl. ' + formatNumber(brewTotal) + ' via Homebrew')}</small>
          </div>
          <a href={repo + '/releases'} target="_blank" rel="noreferrer">{t('发行版', 'Releases')}</a>
        </div>
        <div className="fx-kpi">
          <span className="fx-kpi-icon visit"><Globe size={15} /></span>
          <div>
            <p>{t('官网访问量', 'Site Visits')}</p>
            <strong>{visitTotal == null ? '··' : formatNumber(visitTotal)}</strong>
            <small>{t('无 Cookie · 过滤爬虫', 'Privacy-first · No cookies')}</small>
          </div>
        </div>
      </div>

      <div className="fx-chart-grid">
        <article className={'obsidian-window lit fx-chart-card' + (loading ? ' is-loading' : '')}>
          <div className="fx-card-head">
            <div>
              <p className="fx-card-kicker">{t('Star 历史', 'Star history')}</p>
              <h3>{t('累计 Star 曲线', 'Cumulative star curve')}</h3>
            </div>
            <span className="fx-kpi-badge">{stars == null ? '—' : formatNumber(stars) + ' Stars'}</span>
          </div>
          {loading ? <div className="fx-skeleton" /> : <StarChart history={data.starHistory} language={language} t={t} />}
        </article>
        <article className={'obsidian-window lit fx-chart-card' + (loading ? ' is-loading' : '')}>
          <div className="fx-card-head">
            <div>
              <p className="fx-card-kicker">{t('下载趋势', 'Downloads')}</p>
              <h3>{t('各版本与累计下载', 'Per-release and cumulative')}</h3>
            </div>
            <span className="fx-kpi-badge">{downloads == null ? '—' : formatNumber(downloads) + ' Downloads'}</span>
          </div>
          <div className="fx-legend">
            <span><i className="bar" />{t('单版本下载', 'Per release')}</span>
            <span><i className="line" />{t('累计下载', 'Cumulative')}</span>
          </div>
          {loading ? <div className="fx-skeleton" /> : <DownloadChart releases={data.releases} language={language} t={t} />}
        </article>
      </div>

      <WorldMap
        countries={visits.countries || []}
        countryCount={visits.countryCount || 0}
        language={language}
        t={t}
        loading={loading}
      />
    </section>
  )
}
