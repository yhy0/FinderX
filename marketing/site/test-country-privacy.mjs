import assert from 'node:assert/strict'
import { DatabaseSync } from 'node:sqlite'
import { test } from 'node:test'
import worker from './worker.js'

// Run the actual Worker entry points and SQL against an isolated in-memory
// SQLite database (D1-compatible statement adapter). No network or live D1.
for (const legacyColumns of [true, false]) {
  test(`country-only analytics (${legacyColumns ? 'legacy' : 'clean'} schema)`, async () => {
    const db = new DatabaseSync(':memory:')
    const countryQueries = []
    const originalCaches = globalThis.caches
    const originalFetch = globalThis.fetch
    db.exec(`
      CREATE TABLE country_visits (
        country TEXT PRIMARY KEY, views INTEGER NOT NULL,
        ${legacyColumns ? 'lat REAL, lon REAL,' : ''}
        updated_at TEXT NOT NULL
      );
      CREATE TABLE daily_visits (day TEXT, path TEXT, views INTEGER, PRIMARY KEY(day, path));
      CREATE TABLE brew_installs (day TEXT, tag TEXT, asset TEXT, count INTEGER, PRIMARY KEY(day, tag, asset));
      INSERT INTO country_visits (country, views, updated_at${legacyColumns ? ', lat, lon' : ''})
      VALUES ('IS', 7, '2000-01-01T00:00:00Z'${legacyColumns ? ', 12.3, 45.6' : ''});
    `)
    const env = { DB: { prepare(sql) {
      if (/\bcountry_visits\b/.test(sql)) countryQueries.push(sql)
      const statement = db.prepare(sql)
      function bound(args) {
        return {
          bind: (...values) => bound(values),
          first: async () => statement.get(...args),
          all: async () => ({ results: statement.all(...args) }),
          run: async () => statement.run(...args),
        }
      }
      return bound([])
    } } }
    // The stats route normally gets GitHub metadata. Supply a synthetic cache
    // hit, and fail any accidental request to the public network.
    globalThis.caches = { default: { match: async () => new Response(
      JSON.stringify({ fetchedAt: '2000-01-01T00:00:00Z', stars: 1, releases: [], starHistory: [], fallback: false }),
      { headers: { 'x-fx-stored-at': String(Date.now()) } },
    ) } }
    globalThis.fetch = async () => { throw new Error('Unexpected network request') }
    const ctx = { waitUntil() {} }
    let coordinateReads = 0
    async function visit(country, latitude, longitude) {
      const request = new Request('https://finderx.example/api/visit', {
        method: 'POST',
        headers: { 'User-Agent': 'Mozilla/5.0', 'Content-Type': 'application/json' },
        body: JSON.stringify({ path: '/' }),
      })
      Object.defineProperty(request, 'cf', { value: {
        country,
        get latitude() { coordinateReads++; return latitude },
        get longitude() { coordinateReads++; return longitude },
      } })
      assert.equal((await worker.fetch(request, env, ctx)).status, 204)
    }
    try {
      // Two different synthetic positions for the same unlisted country must
      // increment one existing aggregate row, not inspect either position.
      await visit('IS', '11.111', '-22.222')
      await visit('is', '33.333', '-44.444')
      await visit('NZ', '55.555', '66.666')
      await visit('EE', '77.777', '-88.888')
      await visit('XX', '1', '2')
      await visit('T1', '3', '4')
      await visit(undefined, '5', '6')
      assert.equal(coordinateReads, 0)
      const response = await worker.fetch(new Request('https://finderx.example/api/stats'), env, ctx)
      assert.equal(response.status, 200)
      const data = await response.json()
      assert.equal(data.visits.total, 7)
      assert.equal(data.visits.countryCount, 3)
      assert.deepEqual(data.visits.countries.sort((a, b) => a.country.localeCompare(b.country)), [
        { country: 'EE', views: 1 }, { country: 'IS', views: 9 }, { country: 'NZ', views: 1 },
      ])
      assert.ok(countryQueries.length > 0)
      for (const sql of countryQueries) assert.doesNotMatch(sql, /\b(?:lat|lon|latitude|longitude)\b/i)
      if (legacyColumns) {
        const historical = db.prepare('SELECT country, views, lat, lon FROM country_visits ORDER BY country').all()
        assert.deepEqual(historical.map(row => ({ ...row })), [
          { country: 'EE', views: 1, lat: null, lon: null },
          { country: 'IS', views: 9, lat: 12.3, lon: 45.6 },
          { country: 'NZ', views: 1, lat: null, lon: null },
        ])
        // Proposed one-time maintenance, never part of the visit request:
        // remove historical coordinates without losing aggregate counts.
        db.exec('UPDATE country_visits SET lat = NULL, lon = NULL WHERE lat IS NOT NULL OR lon IS NOT NULL;')
        assert.equal(db.prepare('SELECT SUM(views) AS total FROM country_visits').get().total, 11)
        assert.equal(db.prepare('SELECT COUNT(*) AS rows FROM country_visits WHERE lat IS NOT NULL OR lon IS NOT NULL').get().rows, 0)
      }
    } finally {
      globalThis.caches = originalCaches
      globalThis.fetch = originalFetch
      db.close()
    }
  })
}
