import assert from 'node:assert/strict';
import { DatabaseSync } from 'node:sqlite';
import { test } from 'node:test';
import worker from './worker.js';

test('GitHub statistics persist in D1 and fall back without a token', async () => {
  const db = new DatabaseSync(':memory:');
  db.exec(`
    CREATE TABLE github_snapshot (id TEXT PRIMARY KEY, payload TEXT NOT NULL, updated_at TEXT NOT NULL);
    CREATE TABLE daily_visits (day TEXT, path TEXT, views INTEGER, PRIMARY KEY(day,path));
    CREATE TABLE country_visits (country TEXT PRIMARY KEY, views INTEGER);
    CREATE TABLE brew_installs (day TEXT, tag TEXT, asset TEXT, count INTEGER);
    INSERT INTO daily_visits VALUES ('2026-12-31','/',63);
    INSERT INTO brew_installs VALUES ('2026-12-31','v0.7.3','Finder-X.dmg',2);
  `);
  const DB = {
    prepare(sql) {
      const st=db.prepare(sql);
      const bound=(args)=>({
        bind:(...v)=>bound(v),
        first:async()=>st.get(...args),
        all:async()=>({results:st.all(...args)}),
        run:async()=>st.run(...args),
      });
      return bound([]);
    }
  };
  const originalFetch=globalThis.fetch, originalCaches=globalThis.caches;
  let cache=new Map(), limited=false;
  globalThis.caches={default:{
    match:async(req)=>cache.get(req.url)?.clone(),
    put:async(req,res)=>{cache.set(req.url,res.clone());}
  }};
  globalThis.fetch=async(url,options)=>{
    assert.equal(options?.headers?.Authorization,undefined);
    if(limited) return new Response('rate limited',{status:403});
    const u=String(url);
    if(u.includes('/releases')) return Response.json([{tag_name:'v9.0.0',published_at:'2026-12-31T00:00:00Z',assets:[{download_count:900}]}]);
    if(u.includes('/events')) return Response.json([{type:'WatchEvent',created_at:'2026-12-31T00:00:00Z',payload:{action:'started'}}]);
    if(u==='https://api.github.com/repos/yhy0/FinderX') return Response.json({stargazers_count:21,forks_count:5,open_issues_count:0,pushed_at:'2026-12-31T00:00:00Z'});
    throw new Error('Unexpected URL '+u);
  };
  const pending=[];
  const ctx={waitUntil(p){pending.push(p);}};
  async function get(env={DB}) {
    const res=await worker.fetch(new Request('https://finderx.example/api/stats'),env,ctx);
    assert.equal(res.status,200);
    const data=await res.json();
    await Promise.all(pending.splice(0));
    return data;
  }
  const snapshot={fetchedAt:'2026-12-31T00:00:00.000Z',stars:20,forks:4,openIssues:0,totalDownloads:713,latestRelease:'v0.7.3',
    starHistory:[{date:'2026-12-01',count:1,cumulative:1}],releases:[]};
  const put=(data)=>db.prepare("INSERT INTO github_snapshot VALUES ('latest',?,?) ON CONFLICT(id) DO UPDATE SET payload=excluded.payload,updated_at=excluded.updated_at").run(JSON.stringify(data),data.fetchedAt);
  try {
    put(snapshot);
    let data=await get();
    assert.equal(data.source,'github');
    assert.equal(data.stars,21);
    assert.equal(data.totalDownloads,900);
    assert.equal(data.starHistory[0].date,'2026-12-01');
    assert.equal(JSON.parse(db.prepare("SELECT payload FROM github_snapshot").get().payload).totalDownloads,900);

    const newer={...snapshot,fetchedAt:new Date(Date.now()+1000).toISOString(),stars:22,totalDownloads:901};
    put(newer);
    data=await get();
    assert.equal(data.source,'d1-snapshot');
    assert.equal(data.stars,22);
    assert.equal(data.fallback,false);

    cache.clear(); limited=true;
    data=await get();
    assert.equal(data.source,'d1-snapshot');
    assert.equal(data.fallback,false);
    assert.equal(data.totalDownloads,901);
    assert.equal(data.visits.total,63);
    assert.equal(data.brewInstalls.total,2);

    put({...newer,fetchedAt:new Date(Date.now()+2000).toISOString(),stars:23});
    data=await get();
    assert.equal(data.stars,23);

    for(const mode of ['empty','corrupt','missing']) {
      cache.clear();
      if(mode==='empty') db.exec('DELETE FROM github_snapshot');
      if(mode==='corrupt') db.exec("INSERT INTO github_snapshot VALUES ('latest','bad','2026-12-31')");
      data=await get(mode==='missing'?{}:{DB});
      assert.equal(data.source,'static-fallback');
      assert.equal(data.fallback,true);
      assert.equal(data.stars,20);
      assert.equal(data.latestRelease,'v0.7.3');
    }

    cache.clear(); limited=false;
    data=await get({});
    assert.equal(data.source,'github');
  } finally {
    globalThis.fetch=originalFetch;
    globalThis.caches=originalCaches;
    db.close();
  }
});
