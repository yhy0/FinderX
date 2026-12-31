// Smoke-test the built map with synthetic, deliberately stale coordinate
// fields. The browser receives no production stats and posts no live visits.
const { chromium } = require('playwright')
const http = require('node:http')
const fs = require('node:fs')
const path = require('node:path')
const assert = require('node:assert/strict')

const root = path.join(__dirname, 'dist')
const mime = { '.html': 'text/html; charset=utf-8', '.js': 'text/javascript; charset=utf-8',
  '.css': 'text/css; charset=utf-8', '.svg': 'image/svg+xml', '.json': 'application/json',
  '.png': 'image/png', '.webp': 'image/webp', '.jpg': 'image/jpeg', '.woff2': 'font/woff2' }
const server = http.createServer((req, res) => {
  const pathname = new URL(req.url, 'http://127.0.0.1').pathname
  const file = path.join(root, pathname === '/' ? 'index.html' : pathname)
  if (!file.startsWith(root + path.sep) || !fs.existsSync(file) || !fs.statSync(file).isFile()) {
    res.writeHead(404).end()
    return
  }
  res.setHeader('Content-Type', mime[path.extname(file)] || 'application/octet-stream')
  fs.createReadStream(file).pipe(res)
})

;(async () => {
  let browser
  try {
    await new Promise((resolve, reject) => server.once('error', reject).listen(0, '127.0.0.1', resolve))
    const url = 'http://127.0.0.1:' + server.address().port
    const macChrome = '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome'
    const executablePath = process.env.CHROME_PATH || (fs.existsSync(macChrome) ? macChrome : undefined)
    browser = await chromium.launch({ headless: true, executablePath, args: ['--no-sandbox', '--disable-webgl'] })
    const page = await browser.newPage({ viewport: { width: 1366, height: 900 } })
    const errors = []
    page.on('pageerror', error => errors.push(String(error)))
    const known = ['CN', 'US', 'JP', 'HK', 'TW', 'MO', 'SG', 'GB']
    const makeRows = (lat, lon) => [
      ...known.map((country, i) => ({ country, views: 20 - i, lat, lon })),
      { country: 'is', views: 4, lat, lon },
    ]
    let rows = makeRows(1, 2)
    await page.route('**/*', async route => {
      const requested = new URL(route.request().url())
      if (requested.origin !== url) return route.abort()
      if (requested.pathname === '/api/visit') return route.fulfill({ status: 204 })
      if (requested.pathname === '/api/stats') return route.fulfill({
        json: {
          ok: true, stars: 1, totalDownloads: 2, fallback: false, starHistory: [], releases: [],
          visits: { total: 9, today: 9, daily: [], countries: rows, countryCount: 0 },
          brewInstalls: { total: 0, byTag: [] },
        },
      })
      return route.continue()
    })
    await page.goto(url)
    const map = page.locator('.fx-map-card')
    const markers = map.locator('.fx-map-marker')
    const list = map.locator('.fx-country-list li')
    const detail = map.locator('.fx-map-count span')
    await map.waitFor()
    await list.nth(8).waitFor()
    assert.equal(await markers.count(), known.length)
    assert.equal(await list.count(), 9)
    assert.equal(await detail.innerText(), '9')
    assert.deepEqual(await list.locator('.fx-country-code').allTextContents(), [...known, 'IS'])
    assert.match(await list.nth(8).innerText(), /IS\s+(冰岛|Iceland)\s+4/)
    assert.doesNotMatch(await map.innerText(), /[\u{1F1E6}-\u{1F1FF}]|\uD83C\uDFF3/u)
    for (let i = 0; i < known.length; i++) {
      await markers.nth(i).focus()
      assert.equal(await map.locator('.fx-map-tip .fx-country-code').innerText(), known[i])
    }
    await markers.last().blur()
    // Country point must match the static CN centroid, not request coordinates.
    const { NATURAL_EARTH: m } = await import('./src/naturalEarthDots.js')
    const x = 20 + ((104.2 - m.lonMin) / (m.lonMax - m.lonMin)) * 760
    const y = 18 + ((m.latMax - 35.0) / (m.latMax - m.latMin)) * 344
    const expected = 'translate(' + x.toFixed(1) + ', ' + y.toFixed(1) + ')'
    assert.equal(await markers.first().getAttribute('transform'), expected)
    const transforms = await markers.evaluateAll(nodes => nodes.map(node => node.getAttribute('transform')))
    rows = makeRows(50, -100)
    await page.reload()
    await list.nth(8).waitFor()
    assert.deepEqual(await markers.evaluateAll(nodes => nodes.map(node => node.getAttribute('transform'))), transforms)
    assert.equal(await list.count(), 9)

    // When only unlisted countries have data, preserve the totals and do not
    // falsely claim data is absent or plot a request-derived fallback marker.
    rows = [{ country: 'IS', views: 4, lat: 12.34, lon: 56.78 }]
    await page.reload()
    await list.first().waitFor()
    assert.equal(await markers.count(), 0)
    assert.equal(await list.first().locator('.fx-country-code').innerText(), 'IS')
    assert.match(await list.first().innerText(), /IS\s+(冰岛|Iceland)\s+4/)
    assert.equal(await detail.innerText(), '1')
    assert.match(await map.locator('.fx-map-empty').innerText(), /暂无预设|No preset/)
    assert.equal(errors.length, 0, errors.join('\n'))
    console.log('PASS country map: fixed centres, ignores legacy coordinates, unknown country count/list-only, no browser errors')
  } catch (error) {
    console.error(error)
    process.exitCode = 1
  } finally {
    await browser?.close()
    server.close()
  }
})()
