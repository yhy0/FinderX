// Redirect plain HTTP to HTTPS and serve canonical clean URLs for SEO landing pages.
// Unknown paths are left to the asset handler, which returns 404.html.
// Also serves edge-cached GitHub stats and privacy-first visit counting.

const CLEAN_PAGES = new Set([
  "/alternatives",
  "/clipboard-manager",
  "/dual-pane-finder",
]);

const VISIT_PATHS = new Set(["/", "/alternatives", "/clipboard-manager", "/dual-pane-finder"]);

const BOT_RE =
  /bot|crawl|spider|slurp|bingpreview|headless|curl|wget|python|go-http|lighthouse|pagespeed|uptime|monitor|facebookexternalhit|twitterbot|slackbot|discordbot|whatsapp|telegrambot|applebot|bytespider|gptbot|claudebot|perplexitybot/i;

const GH_HEADERS = {
  "User-Agent": "finderx-site-worker",
  Accept: "application/vnd.github+json",
};

const GH_FRESH_MS = 60 * 60 * 1000;
const GH_STALE_MS = 24 * 60 * 60 * 1000;
const GH_FALLBACK_MS = 60 * 1000;

// Last-resort public snapshot, used only if GitHub and D1 are both unavailable.
// Refresh D1 locally with: python3 refresh-github-stats.py --apply
const FALLBACK_GITHUB = {
  stars: 20,
  forks: 4,
  openIssues: 0,
  pushedAt: "2026-12-31T08:50:14Z",
  totalDownloads: 713,
  latestRelease: "v0.7.3",
  starHistory: [
    { date: "2026-12-01", count: 1, cumulative: 1 },
    { date: "2026-12-02", count: 1, cumulative: 2 },
    { date: "2026-12-07", count: 1, cumulative: 3 },
    { date: "2026-12-14", count: 1, cumulative: 4 },
    { date: "2026-12-29", count: 6, cumulative: 10 },
    { date: "2026-12-30", count: 9, cumulative: 19 },
    { date: "2026-12-31", count: 1, cumulative: 20 },
  ],
  releases: [
    { tag: "v0.1.0", publishedAt: "2026-12-01T17:57:22Z", downloads: 5, cumulativeDownloads: 5 },
    { tag: "v0.1.1", publishedAt: "2026-12-02T08:20:11Z", downloads: 14, cumulativeDownloads: 19 },
    { tag: "v0.1.2", publishedAt: "2026-12-02T10:04:33Z", downloads: 28, cumulativeDownloads: 47 },
    { tag: "v0.2.0", publishedAt: "2026-12-03T08:55:13Z", downloads: 17, cumulativeDownloads: 64 },
    { tag: "v0.2.1", publishedAt: "2026-12-03T13:30:20Z", downloads: 25, cumulativeDownloads: 89 },
    { tag: "v0.3.0", publishedAt: "2026-12-07T08:41:18Z", downloads: 43, cumulativeDownloads: 132 },
    { tag: "v0.4.0", publishedAt: "2026-12-08T14:09:49Z", downloads: 10, cumulativeDownloads: 142 },
    { tag: "v0.4.1", publishedAt: "2026-12-08T16:03:58Z", downloads: 39, cumulativeDownloads: 181 },
    { tag: "v0.5.0", publishedAt: "2026-12-12T06:35:26Z", downloads: 8, cumulativeDownloads: 189 },
    { tag: "v0.5.1", publishedAt: "2026-12-12T13:09:56Z", downloads: 23, cumulativeDownloads: 212 },
    { tag: "v0.6.0", publishedAt: "2026-12-13T15:00:45Z", downloads: 22, cumulativeDownloads: 234 },
    { tag: "v0.6.5", publishedAt: "2026-12-14T17:19:19Z", downloads: 19, cumulativeDownloads: 253 },
    { tag: "v0.6.6", publishedAt: "2026-12-15T09:54:47Z", downloads: 21, cumulativeDownloads: 274 },
    { tag: "v0.6.7", publishedAt: "2026-12-19T11:11:58Z", downloads: 10, cumulativeDownloads: 284 },
    { tag: "v0.6.8", publishedAt: "2026-12-21T09:27:43Z", downloads: 56, cumulativeDownloads: 340 },
    { tag: "v0.6.9", publishedAt: "2026-12-23T09:22:00Z", downloads: 74, cumulativeDownloads: 414 },
    { tag: "v0.7.0", publishedAt: "2026-12-27T04:43:15Z", downloads: 38, cumulativeDownloads: 452 },
    { tag: "v0.7.1", publishedAt: "2026-12-27T18:49:31Z", downloads: 36, cumulativeDownloads: 488 },
    { tag: "v0.7.2", publishedAt: "2026-12-29T11:04:35Z", downloads: 159, cumulativeDownloads: 647 },
    { tag: "v0.7.3", publishedAt: "2026-12-30T18:39:25Z", downloads: 66, cumulativeDownloads: 713 },
  ],
};


// Only the country/region code is collected. Request-level coordinates must
// never be consulted, persisted, or returned; the client owns static centroids.
function coarseCountry(request) {
  const country = String(request.cf?.country || "").toUpperCase();
  if (!/^[A-Z]{2}$/.test(country) || country === "XX" || country === "T1") return null;
  return country;
}

function jsonResponse(body, headers = {}) {
  return new Response(JSON.stringify(body), {
    headers: {
      "Content-Type": "application/json; charset=utf-8",
      ...headers,
    },
  });
}

function shanghaiDay(date = new Date()) {
  return new Intl.DateTimeFormat("en-CA", {
    timeZone: "Asia/Shanghai",
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
  }).format(date);
}

function canonicalVisitPath(raw) {
  let path = String(raw || "/");
  try {
    if (/^https?:\/\//i.test(path)) path = new URL(path).pathname;
  } catch {
    return null;
  }
  path = path.split("?")[0].split("#")[0];
  path = path.replace(/\/index\.html$/i, "/").replace(/\.html$/i, "");
  if (path.length > 1) path = path.replace(/\/+$/, "");
  if (!path.startsWith("/")) path = "/" + path;
  if (path === "") path = "/";
  return VISIT_PATHS.has(path) ? path : null;
}

function isPrefetch(request) {
  const purpose = [
    request.headers.get("purpose"),
    request.headers.get("sec-purpose"),
    request.headers.get("x-moz"),
  ]
    .filter(Boolean)
    .join(" ")
    .toLowerCase();
  return purpose.includes("prefetch") || purpose.includes("prerender");
}

async function ghJson(path) {
  const res = await fetch("https://api.github.com" + path, { headers: GH_HEADERS });
  if (!res.ok) {
    const err = new Error("GitHub " + res.status + " " + path);
    err.status = res.status;
    throw err;
  }
  return res.json();
}

function groupStarHistory(events, stars, previous = FALLBACK_GITHUB.starHistory) {
  const watches = events
    .filter((e) => e && e.type === "WatchEvent" && e.payload && e.payload.action === "started" && e.created_at)
    .sort((a, b) => (a.created_at < b.created_at ? -1 : 1));
  const byDay = new Map();
  const firstDay = watches.length ? watches[0].created_at.slice(0, 10) : null;
  // GitHub's public event feed expires; retain earlier days from the snapshot.
  if (firstDay) {
    for (const row of previous || []) {
      if (row && row.date < firstDay) byDay.set(row.date, Number(row.count || 0));
    }
  }
  for (const event of watches) {
    const day = event.created_at.slice(0, 10);
    byDay.set(day, (byDay.get(day) || 0) + 1);
  }
  const history = [];
  let cumulative = 0;
  for (const [date, count] of [...byDay].sort(([a], [b]) => a.localeCompare(b))) {
    cumulative += count;
    history.push({ date, count, cumulative });
  }
  if (!history.length) return previous.map((row) => ({ ...row }));
  const last = history[history.length - 1];
  if (typeof stars === "number" && last.cumulative !== stars) {
    const today = new Date().toISOString().slice(0, 10);
    const delta = stars - last.cumulative;
    if (last.date === today) {
      last.count = Math.max(0, last.count + delta);
      last.cumulative = stars;
    } else {
      history.push({ date: today, count: Math.max(0, delta), cumulative: stars });
    }
  }
  return history;
}

async function fetchStarEvents() {
  const events = [];
  for (let page = 1; page <= 3; page++) {
    const chunk = await ghJson("/repos/yhy0/FinderX/events?per_page=100&page=" + page);
    if (!Array.isArray(chunk)) break;
    events.push(...chunk);
    if (chunk.length < 100) break;
  }
  return events;
}

async function fetchReleases() {
  const releases = [];
  for (let page = 1; page <= 3; page++) {
    const chunk = await ghJson("/repos/yhy0/FinderX/releases?per_page=100&page=" + page);
    if (!Array.isArray(chunk)) break;
    releases.push(...chunk);
    if (chunk.length < 100) break;
  }
  const ordered = releases
    .filter((r) => r && !r.draft)
    .sort((a, b) => String(a.published_at || "").localeCompare(String(b.published_at || "")));
  let cumulative = 0;
  const rows = ordered.map((release) => {
    const downloads = (release.assets || []).reduce((sum, asset) => sum + (asset.download_count || 0), 0);
    cumulative += downloads;
    return {
      tag: release.tag_name,
      publishedAt: release.published_at,
      downloads,
      cumulativeDownloads: cumulative,
    };
  });
  return { rows, totalDownloads: cumulative, latestRelease: rows.length ? rows[rows.length - 1].tag : null };
}

async function loadGitHubStats(snapshot) {
  const [repo, releaseData, events] = await Promise.all([
    ghJson("/repos/yhy0/FinderX"),
    fetchReleases(),
    fetchStarEvents().catch(() => null),
  ]);
  const stars = repo.stargazers_count || 0;
  const previous = snapshot?.starHistory?.length ? snapshot.starHistory : FALLBACK_GITHUB.starHistory;
  const starHistory = events ? groupStarHistory(events, stars, previous) : previous.map((row) => ({ ...row }));
  return {
    fetchedAt: new Date().toISOString(),
    stars,
    forks: repo.forks_count || 0,
    openIssues: repo.open_issues_count || 0,
    pushedAt: repo.pushed_at || null,
    totalDownloads: releaseData.totalDownloads,
    latestRelease: releaseData.latestRelease,
    starHistory,
    releases: releaseData.rows,
    fallback: false,
    starHistorySource: events ? "events" : "snapshot",
    source: "github",
  };
}

function githubCacheKey(origin) {
  return new Request(origin + "/__internal/github-stats-v2", { method: "GET" });
}

async function readCachedGitHub(origin) {
  const cached = await caches.default.match(githubCacheKey(origin));
  if (!cached) return null;
  const storedAt = Number(cached.headers.get("x-fx-stored-at") || 0);
  const payload = await cached.json();
  return { payload, storedAt, age: Date.now() - storedAt };
}

async function writeCachedGitHub(origin, payload, ttlSeconds) {
  const response = new Response(JSON.stringify(payload), {
    headers: {
      "Content-Type": "application/json; charset=utf-8",
      "Cache-Control": "public, max-age=" + ttlSeconds,
      "x-fx-stored-at": String(Date.now()),
    },
  });
  await caches.default.put(githubCacheKey(origin), response);
}

async function readGitHubSnapshot(env) {
  if (!env.DB) return null;
  try {
    const row = await env.DB.prepare("SELECT payload, updated_at FROM github_snapshot WHERE id = 'latest'").first();
    if (!row) return null;
    const data = JSON.parse(row.payload);
    if (!data || typeof data.stars !== "number" || typeof data.totalDownloads !== "number" ||
        !Array.isArray(data.releases) || !Array.isArray(data.starHistory)) return null;
    return {
      ...data,
      fetchedAt: data.fetchedAt || row.updated_at,
      fallback: false,
      source: "d1-snapshot",
    };
  } catch {
    return null;
  }
}

async function saveGitHubSnapshot(env, data) {
  if (!env.DB) return;
  await env.DB.prepare(
    "INSERT INTO github_snapshot (id, payload, updated_at) VALUES ('latest', ?, ?) " +
    "ON CONFLICT(id) DO UPDATE SET payload = excluded.payload, updated_at = excluded.updated_at " +
    "WHERE excluded.updated_at >= github_snapshot.updated_at"
  ).bind(JSON.stringify(data), data.fetchedAt).run();
}

function snapshotTime(data) {
  const time = Date.parse(data?.fetchedAt || "");
  return Number.isFinite(time) ? time : 0;
}

async function getGitHubStats(origin, ctx, env) {
  const [snapshot, cached] = await Promise.all([
    readGitHubSnapshot(env),
    readCachedGitHub(origin),
  ]);
  let result = null;
  if (cached && cached.payload) {
    const ttl = cached.payload.fallback || cached.payload.source === "d1-snapshot" ? GH_FALLBACK_MS : GH_FRESH_MS;
    if (cached.age >= 0 && cached.age < ttl) {
      result = { data: cached.payload, cache: "HIT" };
    } else {
      const shortLived = cached.payload.fallback || cached.payload.source === "d1-snapshot";
      const staleLimit = shortLived ? GH_FALLBACK_MS : GH_FRESH_MS + GH_STALE_MS;
      if (cached.age >= 0 && cached.age < staleLimit) {
        ctx.waitUntil(refreshGitHub(origin, ctx, env, snapshot).catch(() => {}));
        result = { data: cached.payload, cache: "STALE" };
      }
    }
  }
  if (!result) result = await refreshGitHub(origin, ctx, env, snapshot);

  // A manually refreshed D1 snapshot takes effect without waiting for edge caches.
  if (snapshot && (result.data.fallback || snapshotTime(snapshot) > snapshotTime(result.data) ||
      (result.data.source === "d1-snapshot" && snapshotTime(snapshot) >= snapshotTime(result.data)))) {
    return {
      data: snapshot,
      cache: result.cache === "FALLBACK" ? "D1" : result.cache,
    };
  }
  return result;
}

async function refreshGitHub(origin, ctx, env, snapshot) {
  let data;
  try {
    // Timestamp the start so a newer manual upload is not overwritten by this fetch.
    const startedAt = new Date().toISOString();
    data = await loadGitHubStats(snapshot);
    data.fetchedAt = startedAt;
  } catch {
    const latest = (await readGitHubSnapshot(env)) || snapshot;
    if (latest) {
      await writeCachedGitHub(origin, latest, 60);
      return { data: latest, cache: "D1" };
    }
    const fallback = {
      ...FALLBACK_GITHUB,
      fetchedAt: new Date().toISOString(),
      fallback: true,
      starHistorySource: "snapshot",
      source: "static-fallback",
    };
    await writeCachedGitHub(origin, fallback, 60);
    return { data: fallback, cache: "FALLBACK" };
  }
  ctx.waitUntil(saveGitHubSnapshot(env, data).catch(() => {}));
  await writeCachedGitHub(origin, data, 3600);
  return { data, cache: "MISS" };
}

async function readVisits(env) {
  const empty = { total: 0, today: 0, daily: [], countries: [], countryCount: 0 };
  if (!env.DB) return empty;
  try {
    const today = shanghaiDay();
    const totalRow = await env.DB.prepare("SELECT COALESCE(SUM(views), 0) AS totalVisits FROM daily_visits").first();
    const todayRow = await env.DB.prepare(
      "SELECT COALESCE(SUM(views), 0) AS todayVisits FROM daily_visits WHERE day = ?"
    )
      .bind(today)
      .first();
    const daily = await env.DB.prepare(
      "SELECT day, SUM(views) AS views FROM daily_visits GROUP BY day ORDER BY day ASC LIMIT 90"
    ).all();
    let countries = [];
    let countryCount = 0;
    try {
      const countryRows = await env.DB.prepare(
        "SELECT country, views FROM country_visits ORDER BY views DESC LIMIT 30"
      ).all();
      const countRow = await env.DB.prepare("SELECT COUNT(*) AS countryCount FROM country_visits").first();
      countries = (countryRows.results || []).map((row) => ({
        country: row.country,
        views: Number(row.views || 0),
      }));
      countryCount = Number(countRow?.countryCount || countries.length);
    } catch {
      countries = [];
      countryCount = 0;
    }
    return {
      total: Number(totalRow?.totalVisits || 0),
      today: Number(todayRow?.todayVisits || 0),
      daily: (daily.results || []).map((row) => ({ day: row.day, views: Number(row.views || 0) })),
      countries,
      countryCount,
    };
  } catch {
    return empty;
  }
}

async function handleStats(request, env, ctx) {
  if (request.method !== "GET" && request.method !== "HEAD") {
    return new Response("Method Not Allowed", { status: 405, headers: { Allow: "GET, HEAD" } });
  }
  const url = new URL(request.url);
  const [{ data, cache }, visits, brewInstalls] = await Promise.all([
    getGitHubStats(url.origin, ctx, env),
    readVisits(env),
    readBrewInstalls(env),
  ]);
  const body = {
    ok: true,
    fetchedAt: data.fetchedAt,
    stars: data.stars,
    forks: data.forks,
    openIssues: data.openIssues,
    pushedAt: data.pushedAt,
    totalDownloads: data.totalDownloads,
    latestRelease: data.latestRelease,
    starHistory: data.starHistory,
    releases: data.releases,
    visits,
    brewInstalls,
    fallback: Boolean(data.fallback),
    source: data.source || (data.fallback ? "static-fallback" : "github"),
    starHistorySource: data.starHistorySource || "events",
  };
  const headers = {
    "Cache-Control": data.fallback
      ? "public, max-age=30, s-maxage=60"
      : "public, max-age=30, s-maxage=60, stale-while-revalidate=120",
    "X-Stats-Cache": cache,
    "X-GitHub-Cache": cache,
  };
  if (request.method === "HEAD") {
    return new Response(null, { status: 200, headers: { "Content-Type": "application/json; charset=utf-8", ...headers } });
  }
  return jsonResponse(body, headers);
}

async function handleVisit(request, env) {
  if (request.method === "HEAD" || request.method !== "POST") {
    return new Response(null, { status: request.method === "POST" ? 204 : 405 });
  }
  if (isPrefetch(request)) return new Response(null, { status: 204 });

  const ua = request.headers.get("user-agent") || "";
  if (!ua || BOT_RE.test(ua)) return new Response(null, { status: 204 });

  const url = new URL(request.url);
  const origin = request.headers.get("origin");
  if (origin) {
    try {
      if (new URL(origin).host !== url.host) return new Response(null, { status: 204 });
    } catch {
      return new Response(null, { status: 204 });
    }
  }

  let requested = url.searchParams.get("path") || "";
  const contentType = request.headers.get("content-type") || "";
  try {
    const text = await request.text();
    if (text) {
      if (contentType.includes("application/json") || text.trim().startsWith("{")) {
        const parsed = JSON.parse(text);
        if (parsed && parsed.path) requested = parsed.path;
      } else if (text.startsWith("/")) {
        requested = text;
      }
    }
  } catch {
    // Ignore malformed bodies and fall back to the referrer.
  }
  if (!requested) {
    const referer = request.headers.get("referer");
    if (referer) requested = referer;
  }
  const path = canonicalVisitPath(requested || "/");
  if (!path || !env.DB) return new Response(null, { status: 204 });

  const day = shanghaiDay();
  try {
    await env.DB.prepare(
      `INSERT INTO daily_visits (day, path, views) VALUES (?, ?, 1)
       ON CONFLICT(day, path) DO UPDATE SET views = views + 1`
    )
      .bind(day, path)
      .run();
  } catch {
    // Counting must never break the page.
  }
  const country = coarseCountry(request);
  if (country) {
    try {
      await env.DB.prepare(
        // Keep the existing aggregate row's bookkeeping timestamp for schema
        // compatibility; historical location columns are deliberately untouched.
        `INSERT INTO country_visits (country, views, updated_at)
         VALUES (?, 1, ?)
         ON CONFLICT(country) DO UPDATE SET
           views = views + 1,
           updated_at = excluded.updated_at`
      )
        .bind(country, new Date().toISOString())
        .run();
    } catch {
      // Country totals are best-effort and store no IP or cookie.
    }
  }
  return new Response(null, { status: 204, headers: { "Cache-Control": "no-store" } });
}


const ASSET_TYPES = {
  html: "text/html; charset=utf-8",
  js: "text/javascript; charset=utf-8",
  css: "text/css; charset=utf-8",
  json: "application/json; charset=utf-8",
  svg: "image/svg+xml",
  png: "image/png",
  jpg: "image/jpeg",
  jpeg: "image/jpeg",
  webp: "image/webp",
  ico: "image/x-icon",
  txt: "text/plain; charset=utf-8",
  xml: "application/xml; charset=utf-8",
  woff2: "font/woff2",
  woff: "font/woff",
  map: "application/json; charset=utf-8",
};

function withAssetType(response, pathname) {
  if (response.headers.get("content-type")) return response;
  const clean = pathname.split("?")[0];
  const ext = clean.includes(".") ? clean.slice(clean.lastIndexOf(".") + 1).toLowerCase() : "";
  const type = ASSET_TYPES[ext] || (clean.endsWith("/") || ext === "" ? "text/html; charset=utf-8" : "");
  if (!type) return response;
  const headers = new Headers(response.headers);
  headers.set("content-type", type);
  return new Response(response.body, { status: response.status, statusText: response.statusText, headers });
}


const BREW_TAG = /^v\d+\.\d+\.\d+(?:-[0-9A-Za-z.-]+)?$/;
const BREW_ASSET = /^Finder-X-[0-9A-Za-z._-]+\.(?:dmg|zip)$/;

async function readBrewInstalls(env) {
  const empty = { total: 0, byTag: [] };
  if (!env.DB) return empty;
  try {
    const totalRow = await env.DB.prepare("SELECT COALESCE(SUM(count), 0) AS total FROM brew_installs").first();
    const rows = await env.DB.prepare(
      "SELECT tag, SUM(count) AS count FROM brew_installs GROUP BY tag ORDER BY tag DESC"
    ).all();
    return {
      total: Number(totalRow?.total || 0),
      byTag: (rows.results || []).map((row) => ({ tag: row.tag, count: Number(row.count || 0) })),
    };
  } catch {
    return empty;
  }
}

async function handleBrewDownload(request, env, ctx, tag, asset) {
  if (request.method !== "GET" && request.method !== "HEAD") {
    return new Response("Method Not Allowed", { status: 405, headers: { Allow: "GET, HEAD" } });
  }
  if (!BREW_TAG.test(tag) || !BREW_ASSET.test(asset)) {
    return new Response("Not Found", { status: 404, headers: { "Cache-Control": "no-store" } });
  }
  if (request.method === "GET" && env.DB) {
    const day = shanghaiDay();
    ctx.waitUntil(
      env.DB.prepare(
        "INSERT INTO brew_installs (day, tag, asset, count) VALUES (?, ?, ?, 1) ON CONFLICT(day, tag, asset) DO UPDATE SET count = count + 1"
      )
        .bind(day, tag, asset)
        .run()
        .catch(() => {})
    );
  }
  return new Response(null, {
    status: 302,
    headers: {
      Location: "https://github.com/yhy0/FinderX/releases/download/" + tag + "/" + asset,
      "Cache-Control": "no-store",
    },
  });
}

export default {
  async fetch(request, env, ctx) {
    const url = new URL(request.url);
    if (url.protocol === "http:") {
      url.protocol = "https:";
      return Response.redirect(url.toString(), 301);
    }

    if (url.pathname === "/api/stats") {
      return handleStats(request, env, ctx);
    }
    if (url.pathname === "/api/visit") {
      return handleVisit(request, env);
    }
    if (url.pathname.startsWith("/dl/brew/")) {
      const parts = url.pathname.slice("/dl/brew/".length).split("/");
      if (parts.length !== 2) {
        return new Response("Not Found", { status: 404, headers: { "Cache-Control": "no-store" } });
      }
      return handleBrewDownload(request, env, ctx, decodeURIComponent(parts[0]), decodeURIComponent(parts[1]));
    }

    const trimmed = url.pathname.replace(/(\/index\.html|\.html|\/)$/, "");
    if (trimmed !== url.pathname && CLEAN_PAGES.has(trimmed)) {
      url.pathname = trimmed;
      return Response.redirect(url.toString(), 301);
    }

    if (CLEAN_PAGES.has(url.pathname)) {
      const assetUrl = new URL(url.toString());
      assetUrl.pathname = url.pathname + "/";
      return withAssetType(await env.ASSETS.fetch(new Request(assetUrl.toString(), request)), assetUrl.pathname);
    }

    return withAssetType(await env.ASSETS.fetch(request), url.pathname);
  },
};
