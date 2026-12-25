const {parseHTML}=require('linkedom');
const fs=require('node:fs'),path=require('node:path'),vm=require('node:vm'),assert=require('node:assert/strict');
const root=path.join(__dirname,'dist');
const {document,window}=parseHTML(fs.readFileSync(path.join(root,'index.html'),'utf8'));
const $=id=>document.getElementById(id);
const ids=[...document.querySelectorAll('[id]')].map(x=>x.id);
assert.equal(ids.length,new Set(ids).size,'duplicate IDs');
for(const el of document.querySelectorAll('[src],[href],[poster]'))for(const attr of ['src','href','poster']) {
 let p=el.getAttribute(attr);if(!p||/^(https?:|#|data:)/.test(p))continue;assert(fs.existsSync(path.join(root,p.split("?")[0])),p);
}
for(const el of document.querySelectorAll('a[href^="#"]')) assert($(el.getAttribute('href').slice(1)),el.getAttribute('href'));
const pref=new Map(); let mediaListener; const media={matches:false,addEventListener:(_name,fn)=>{mediaListener=fn;}};
window.HTMLElement.prototype.scrollIntoView=function(){};
window.HTMLElement.prototype.focus=function(){};
$('launch-film').play=()=>Promise.resolve();
vm.runInNewContext(fs.readFileSync(path.join(root,'app.js'),'utf8'),{document,matchMedia:()=>media,navigator:{language:'en-US'},localStorage:{getItem:k=>pref.get(k),setItem:(k,v)=>pref.set(k,v)},setTimeout:fn=>fn(),console});
const click=e=>e.dispatchEvent(new window.Event('click',{bubbles:true}));
const input=e=>e.dispatchEvent(new window.Event('input',{bubbles:true}));
for(let n=1;n<=4;n++){click(document.querySelector('.segmented [data-layout="'+n+'"]'));assert.equal($('pane-grid').dataset.layout,String(n));assert.equal(document.querySelector('.segmented [aria-pressed=true]').dataset.layout,String(n));assert.equal(document.querySelectorAll('[data-pane][aria-hidden=false]').length,n);}
click(document.querySelector('.hero-file'));assert.equal($('shelf-count').textContent,'1');assert($('demo-shelf').classList.contains('open'));click(document.querySelector('.hero-file'));assert.equal($('shelf-count').textContent,'1');click($('clear-shelf'));assert.equal($('shelf-count').textContent,'0');
click($('open-search'));assert(!$('demo-search').hidden);$('search-input').value='motion';input($('search-input'));assert($('search-results').textContent.includes('Motion.swift'));assert(!$('search-results').textContent.includes('Notes.md'));$('search-input').value='nothing-matches';input($('search-input'));assert($('search-results').textContent.includes('No matching'));click($('close-search'));assert($('demo-search').hidden);
for(const tab of document.querySelectorAll('.gallery-tabs [role=tab]')){click(tab);assert.equal(tab.getAttribute('aria-selected'),'true');assert(fs.existsSync(path.join(root,$('gallery-image').getAttribute('src'))));}
click($('language'));assert.equal(document.documentElement.lang,'zh');assert(document.querySelector('h1').textContent.includes('流动'));assert.equal(pref.get('finderx-lang'),'zh');assert($('gallery-title').textContent.includes('系统状态'));click($('language'));assert.equal(document.documentElement.lang,'en');
media.matches=true;mediaListener();
assert.equal(document.querySelectorAll('[data-pane][aria-hidden=false]').length,1);
click(document.querySelector('[data-mobile-pane="3"]'));
assert.equal($('pane-grid').dataset.mobileActive,'3');
assert.equal(document.querySelector('[data-pane][aria-hidden=false]').dataset.pane,'3');
click(document.querySelector('.segmented button[data-layout="2"]'));
assert.equal($('pane-grid').dataset.mobileActive,'1');
assert.equal(document.querySelectorAll('[data-mobile-pane]:not([hidden])').length,2);
click($('gallery-zoom'));assert($('gallery-dialog').hasAttribute('open'));assert.equal($('gallery-dialog-image').dataset.zoom,'true');click($('gallery-size'));assert.equal($('gallery-dialog-image').dataset.zoom,'false');click($('gallery-close'));assert(!$('gallery-dialog').hasAttribute('open'));
media.matches=false;mediaListener();assert.equal(document.querySelectorAll('[data-pane][aria-hidden=false]').length,2);
console.log('PASS: desktop layouts, mobile pane drill-in and breakpoint roundtrip, shelf, search, screenshot gallery and zoom, bilingual switching, unique IDs, local assets and anchors.');
