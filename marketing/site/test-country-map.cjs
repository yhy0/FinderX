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
    async function assertFlag(img, code) {
      assert.equal(await img.count(), 1, 'Missing SVG flag for ' + code)
      assert.equal(await img.getAttribute('data-country'), code)
      assert.equal(await img.getAttribute('aria-hidden'), 'true')
      assert.equal(await img.getAttribute('alt'), '')
      await img.evaluate(node => node.decode())
      const rendered = await img.evaluate(node => {
        const style = getComputedStyle(node)
        const rect = node.getBoundingClientRect()
        const label = node.nextElementSibling.getBoundingClientRect()
        return {
          src: node.currentSrc, loaded: node.complete && node.naturalWidth > 0,
          // Use computed dimensions to avoid measuring entrance-animation transforms.
          width: parseFloat(style.width), height: parseFloat(style.height), radius: style.borderRadius,
          shadow: style.boxShadow,
          alignment: Math.abs((rect.top + rect.bottom) / 2 - (label.top + label.bottom) / 2),
        }
      })
      assert.ok(rendered.loaded, 'SVG flag did not load for ' + code)
      const src = new URL(rendered.src)
      assert.equal(src.origin, url, 'Flags must be self-hosted')
      assert.match(src.pathname, new RegExp('/assets/' + code.toLowerCase() + '-[^/]+\\.svg$'))
      const response = await page.request.get(src.href)
      assert.equal(response.status(), 200)
      assert.match(response.headers()['content-type'], /image\/svg\+xml/)
      const source = fs.readFileSync(path.join(__dirname, 'node_modules/flag-icons/flags/4x3', code.toLowerCase() + '.svg'))
      assert.deepEqual(await response.body(), source)
      assert.equal(rendered.width, 20)
      assert.equal(rendered.height, 15)
      assert.equal(rendered.radius, '3px')
      assert.notEqual(rendered.shadow, 'none')
      assert.ok(rendered.alignment <= 1, 'Flag is not vertically aligned with its label for ' + code)
    }

    assert.deepEqual(await list.locator('img.fx-country-flag').evaluateAll(nodes => nodes.map(n => n.dataset.country)), [...known, 'IS'])
    assert.equal(await list.locator('.fx-country-code').count(), 0)
    for (let i = 0; i < known.length; i++) await assertFlag(list.nth(i).locator('img.fx-country-flag'), known[i])
    await assertFlag(list.nth(8).locator('img.fx-country-flag'), 'IS')
    assert.match(await list.nth(8).innerText(), /(冰岛|Iceland)\s+4/)
    assert.doesNotMatch(await map.innerText(), /[\u{1F1E6}-\u{1F1FF}]|\uD83C\uDFF3/u)
    for (let i = 0; i < known.length; i++) {
      await markers.nth(i).focus()
      await assertFlag(map.locator('.fx-map-tip img.fx-country-flag'), known[i])
    }

    await page.locator('.header-lang-btn').first().click()
    const englishRegions = { HK: 'China Hong Kong', TW: 'China Taiwan', MO: 'China Macao' }
    for (const [code, name] of Object.entries(englishRegions)) {
      const i = known.indexOf(code)
      await list.nth(i).locator('.fx-country-label').filter({ hasText: name }).waitFor()
      assert.equal(await list.nth(i).locator('.fx-country-label').innerText(), name)
      assert.equal(await list.nth(i).locator('.fx-country-name').getAttribute('title'), name)
      assert.equal(await markers.nth(i).getAttribute('aria-label'), name + ' ' + (20 - i))
      await markers.nth(i).focus()
      await assertFlag(map.locator('.fx-map-tip img.fx-country-flag'), code)
      assert.equal(await map.locator('.fx-map-tip strong > span').innerText(), name)
    }

    for (const width of [390, 768, 861, 1024, 1180, 1366]) {
      await page.setViewportSize({ width, height: 900 })
      const clipped = await list.locator('.fx-country-label').evaluateAll(nodes => nodes
        .filter(n => n.scrollWidth > n.clientWidth + 1 || getComputedStyle(n).textOverflow === 'ellipsis')
        .map(n => n.textContent))
      assert.deepEqual(clipped, [], 'Country names clipped at width ' + width)
      await assertFlag(list.first().locator('img.fx-country-flag'), 'CN')
    }
    await page.setViewportSize({ width: 1366, height: 900 })
    const darkShadow = await list.first().locator('img.fx-country-flag').evaluate(n => getComputedStyle(n).boxShadow)
    await page.locator('button[aria-label="切换官网深浅外观"], button[aria-label="Toggle page appearance"]').first().click()
    const lightShadow = await list.first().locator('img.fx-country-flag').evaluate(n => getComputedStyle(n).boxShadow)
    assert.notEqual(lightShadow, darkShadow)
    assert.notEqual(lightShadow, 'none')
    await page.locator('.header-lang-btn').first().click()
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
    await assertFlag(list.first().locator('img.fx-country-flag'), 'IS')
    assert.match(await list.first().innerText(), /(冰岛|Iceland)\s+4/)
    assert.equal(await detail.innerText(), '1')
    assert.match(await map.locator('.fx-map-empty').innerText(), /暂无预设|No preset/)
    // Unknown codes and failed image loads keep a clean local fallback badge.
    rows = [
      { country: 'ZZ', views: 3 },
      { country: 'XX', views: 2 },
      { country: '', views: 1 },
      { country: 'CN', views: 1 },
    ]
    await page.route('**/assets/cn-*.svg', route => route.abort())
    await page.reload()
    await list.nth(3).waitFor()
    await list.nth(3).locator('.fx-country-code').waitFor()
    assert.deepEqual(await list.locator('.fx-country-code').allTextContents(), ['ZZ', 'XX', '—', 'CN'])
    await markers.first().focus()
    await map.locator('.fx-map-tip .fx-country-code').waitFor()
    assert.equal(await map.locator('.fx-map-tip .fx-country-code').innerText(), 'CN')
    assert.equal(await map.locator('img.fx-country-flag').count(), 0)

    assert.equal(errors.length, 0, errors.join('\n'))
    console.log('PASS country map: SVG flags, English region names, fallbacks, fixed centres, ignores legacy coordinates, unknown country count/list-only, no browser errors')
  } catch (error) {
    console.error(error)
    process.exitCode = 1
  } finally {
    await browser?.close()
    server.close()
  }
})()
