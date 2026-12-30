const VISIT_PATHS = new Set(['/', '/alternatives', '/clipboard-manager', '/dual-pane-finder'])

function canonicalPath(pathname) {
  let path = String(pathname || '/')
  path = path.replace(/\/index\.html$/i, '/').replace(/\.html$/i, '')
  if (path.length > 1) path = path.replace(/\/+$/, '')
  if (!path.startsWith('/')) path = '/' + path
  return path || '/'
}

export function recordVisit() {
  if (typeof window === 'undefined') return
  if (navigator.webdriver) return
  const path = canonicalPath(window.location.pathname)
  if (!VISIT_PATHS.has(path)) return
  const key = 'fx-visit:' + path
  try {
    if (sessionStorage.getItem(key)) return
    sessionStorage.setItem(key, '1')
  } catch {
    // Private mode can block sessionStorage; still count this load once.
  }
  const body = JSON.stringify({ path })
  try {
    if (navigator.sendBeacon) {
      const blob = new Blob([body], { type: 'application/json' })
      if (navigator.sendBeacon('/api/visit', blob)) return
    }
  } catch {
    // Fall through to fetch.
  }
  fetch('/api/visit', {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body,
    keepalive: true,
    credentials: 'same-origin',
  }).catch(() => {})
}
