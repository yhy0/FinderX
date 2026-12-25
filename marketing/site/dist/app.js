(() => {
  'use strict';
  const $ = id => document.getElementById(id);
  let lang = navigator.language.toLowerCase().startsWith('zh') ? 'zh' : 'en';
  try { const saved = localStorage.getItem('finderx-lang'); if (saved === 'en' || saved === 'zh') lang = saved; } catch {}
  let layout = 4, shelf = [], activePane = 1;
  const mobileMedia = typeof matchMedia === "function" ? matchMedia("(max-width: 740px)") : null;
  const isMobile = () => Boolean(mobileMedia && mobileMedia.matches);
  const files = [
    {name:'Launch concept.fig',path:'Studio / Design',keywords:'design prototype figma 设计 原型',glyph:'▧',color:'purple'},
    {name:'Motion.swift',path:'FinderX / Development',keywords:'motion code swift animation 动画 代码 开发',glyph:'⌘',color:'mint'},
    {name:'Release assets.zip',path:'Studio / Archive',keywords:'archive zip release 归档 压缩 发布',glyph:'▧',color:'purple'},
    {name:'Storyboards.pdf',path:'Studio / Design',keywords:'storyboard design pdf 设计 分镜',glyph:'▤',color:'mint'},
    {name:'aurora.png',path:'Studio / Media',keywords:'photo image media 图片 媒体',glyph:'▧',color:'blue'},
    {name:'Notes.md',path:'Studio / Archive',keywords:'notes markdown text 笔记 归档',glyph:'▤',color:'mint'}
  ];
  const tr = (en,zh) => lang === 'zh' ? zh : en;
  function updateLanguage() {
    document.documentElement.lang = lang;
    document.querySelectorAll('[data-en][data-zh]').forEach(el => { if (el.id !== 'window-caption' && el.id !== 'shelf-hint') el.textContent = el.dataset[lang]; });
    $('language').textContent = tr('中文','EN');
    $('language').setAttribute('aria-label',tr('Switch to Chinese','切换英文'));
    $('search-input').placeholder = tr('Try “motion”, “design”, or “archive”','试试 “motion”、设计、归档');
    setCaption(); renderShelf(); renderSearch(); updateGalleryCopy(); updateZoomLabel();
    try { localStorage.setItem('finderx-lang', lang); } catch {}
  }
  $('language').addEventListener('click',() => {lang = lang === 'en' ? 'zh' : 'en'; updateLanguage();});
  function setCaption() {
    $('window-caption').textContent = tr(({1:'One folder',2:'Two folders',3:'Three folders',4:'Four folders'})[layout]+' · One workspace',layout+' 个目录 · 同一工作空间');
    $('mode-label').textContent = layout+'/ 4';
  }
  function refreshPanes() {
    if(activePane > layout) activePane = 1;
    $('pane-grid').dataset.mobileActive=String(activePane);
    document.querySelectorAll('[data-pane]').forEach(p=>{
      const n=Number(p.dataset.pane),visible=n<=layout&&(!isMobile()||n===activePane);
      p.inert=!visible;p.setAttribute('aria-hidden',String(!visible));
      p.classList.toggle('active',n===(isMobile()?activePane:1));
    });
    document.querySelectorAll('[data-mobile-pane]').forEach(b=>{
      const n=Number(b.dataset.mobilePane);b.hidden=n>layout;
      b.setAttribute('aria-pressed',String(n===activePane));
    });
  }
  function setLayout(n) {
    layout=n; $('pane-grid').dataset.layout=String(n);
    document.querySelectorAll('.segmented button').forEach(b=>b.setAttribute('aria-pressed',String(Number(b.dataset.layout)===n)));
    refreshPanes();setCaption();
  }
  document.querySelectorAll('.segmented button').forEach(b=>b.addEventListener('click',()=>setLayout(Number(b.dataset.layout))));
  document.querySelectorAll('[data-mobile-pane]').forEach(b=>b.addEventListener('click',()=>{activePane=Number(b.dataset.mobilePane);refreshPanes();}));
  if(mobileMedia){
    if(typeof mobileMedia.addEventListener==='function')mobileMedia.addEventListener('change',refreshPanes);
    else if(typeof mobileMedia.addListener==='function')mobileMedia.addListener(refreshPanes);
  }
  function shelfOpen(open=true) {
    $('demo-shelf').classList.toggle('open',open);
    $('show-shelf').setAttribute('aria-expanded',String(open));
    if(open){closeSearch(false);if(isMobile())$('demo-shelf').scrollIntoView({block:'nearest'});}
  }
  function renderShelf() {
    $('shelf-count').textContent=String(shelf.length); $('shelf-badge').textContent=String(shelf.length);
    $('shelf-hint').textContent=shelf.length?tr('Ready to move. Original files remain untouched.','等待流转，原文件不受影响。'):tr('Drop a file here, or select the sample file.','拖入文件，或点击演示文件。');
    const items=$('shelf-items');items.replaceChildren();
    shelf.forEach(name=>{const row=document.createElement('div');row.className='shelf-item'; const icon=document.createElement('span');icon.className='file-icon purple';icon.textContent='▧'; const title=document.createElement('span');title.textContent=name;const remove=document.createElement('button');remove.type='button';remove.textContent='×';remove.setAttribute('aria-label',tr('Remove ','移除 ')+name);remove.addEventListener('click',()=>{shelf=shelf.filter(x=>x!==name);renderShelf();});row.append(icon,title,remove);items.append(row);});
  }
  function addFile(name) {
    if(!files.some(f=>f.name===name)) return;
    if(!shelf.includes(name)) shelf.push(name);
    shelfOpen(true); renderShelf();
    $('demo-shelf').classList.remove('merging'); void $('demo-shelf').offsetWidth; $('demo-shelf').classList.add('merging');
    setTimeout(()=>$('demo-shelf').classList.remove('merging'),600);
  }
  const file=document.querySelector('.hero-file');
  file.addEventListener('click',()=>addFile(file.dataset.file));
  file.addEventListener('dragstart',event=>{event.dataTransfer.setData('text/plain',file.dataset.file);event.dataTransfer.effectAllowed='copy';shelfOpen(true);});
  const drop=$('demo-shelf');drop.addEventListener('dragover',e=>{e.preventDefault();e.dataTransfer.dropEffect='copy';drop.classList.add('drag-target');});drop.addEventListener('dragleave',()=>drop.classList.remove('drag-target'));drop.addEventListener('drop',e=>{e.preventDefault();drop.classList.remove('drag-target');addFile(e.dataTransfer.getData('text/plain'));});
  $('show-shelf').addEventListener('click',()=>shelfOpen(!drop.classList.contains('open')));
  $('clear-shelf').addEventListener('click',()=>{shelf=[];renderShelf();});
  function renderSearch() {
    const q=$('search-input').value.trim().toLowerCase(), result=$('search-results');result.replaceChildren();
    const found=files.filter(f=>(f.name+' '+f.path+' '+f.keywords).toLowerCase().includes(q)).slice(0,5);
    if(!found.length){const p=document.createElement('p');p.className='search-empty';p.textContent=tr('No matching demo files.','没有匹配的演示文件。');result.append(p);return;}
    found.forEach(f=>{const row=document.createElement('div');row.className='search-result';const icon=document.createElement('span');icon.className='file-icon '+f.color;icon.textContent=f.glyph;const details=document.createElement('div');const name=document.createElement('strong');name.textContent=f.name;const path=document.createElement('small');path.textContent=f.path;details.append(name,path);row.append(icon,details);result.append(row);});
  }
  function openSearch(){drop.classList.remove('open');$('show-shelf').setAttribute('aria-expanded','false');$('demo-search').hidden=false;$('open-search').setAttribute('aria-expanded','true');renderSearch();$('search-input').focus({preventScroll:true});if(isMobile())$('demo-search').scrollIntoView({block:'nearest'});}
  function closeSearch(focus=true){if($('demo-search').hidden)return;$('demo-search').hidden=true;$('open-search').setAttribute('aria-expanded','false');if(focus)$('open-search').focus({preventScroll:true});}
  $('open-search').addEventListener('click',()=>{$('demo-search').hidden?openSearch():closeSearch();});
  $('search-input').addEventListener('input',renderSearch);$('close-search').addEventListener('click',()=>closeSearch());
  document.addEventListener('keydown',e=>{if(e.key==='Escape'){closeSearch();shelfOpen(false);}if(e.altKey&&e.code==='Space'&&!e.metaKey&&!e.ctrlKey){e.preventDefault();$('experience').scrollIntoView({block:'start'});openSearch();}});
  $('try-search').addEventListener('click',()=>{$('experience').scrollIntoView({block:'start'});openSearch();});
  $('try-shelf').addEventListener('click',()=>{activePane=1;refreshPanes();$('experience').scrollIntoView({block:'start'});addFile('Launch concept.fig');});
  const gallery = {
    'workspace-four': {en:'Native workspace',zh:'原生工作空间',desc:['Multiple directories, tabs and native file navigation on one screen.','多目录、多标签与原生文件导航，同一块屏幕。'],alt:'Native FinderX four-pane workspace with synthetic sample folders'},
    'spotlight': {en:'Enhanced Spotlight',zh:'增强聚焦搜索',desc:['Search results and live preview within the native search panel.','原生搜索面板中查看检索结果与预览。'],alt:'Native FinderX search panel with synthetic search results'},
    'diff': {en:'Directory Diff',zh:'目录对比',desc:['Review directory changes before choosing a sync strategy.','选择同步策略前，先了解目录变化。'],alt:'Native FinderX directory comparison with sample data'},
    'status': {en:'System status',zh:'系统状态',desc:['Native telemetry dashboard, populated with synthetic metrics.','原生系统状态仪表盘，填充合成指标。'],alt:'Native FinderX status dashboard with synthetic metrics'}
  };
  let galleryKey='workspace-four';
  function updateGalleryCopy() {const shot=gallery[galleryKey];$('gallery-title').textContent=shot[lang];$('gallery-description').textContent=shot.desc[lang==='en'?0:1];}
  const tabs=[...document.querySelectorAll('.gallery-tabs [role="tab"]')];
  function selectGallery(tab,focus=false){galleryKey=tab.dataset.shot;const shot=gallery[galleryKey];tabs.forEach(t=>{t.setAttribute('aria-selected',String(t===tab));t.tabIndex=t===tab?0:-1;});$('gallery-panel').setAttribute('aria-labelledby',tab.id);$('gallery-image').src='assets/'+galleryKey+'.png';$('gallery-image').alt=shot.alt;updateGalleryCopy();if(focus)tab.focus();}
  tabs.forEach((tab,i)=>{tab.addEventListener('click',()=>selectGallery(tab));tab.addEventListener('keydown',event=>{let next;if(event.key==='ArrowRight')next=(i+1)%tabs.length;else if(event.key==='ArrowLeft')next=(i+tabs.length-1)%tabs.length;else if(event.key==='Home')next=0;else if(event.key==='End')next=tabs.length-1;else return;event.preventDefault();selectGallery(tabs[next],true);});});
  selectGallery(tabs[0]);
  const galleryDialog=$('gallery-dialog'),galleryZoom=$('gallery-zoom'),gallerySize=$('gallery-size');
  function updateZoomLabel() {
    const zoomed=gallerySize.getAttribute('aria-pressed')==='true';
    gallerySize.textContent=zoomed?tr('Fit to screen','适应屏幕'):tr('Actual size','放大查看');
  }
  function resizeLarge(zoomed) {
    $('gallery-dialog-image').dataset.zoom=String(zoomed);
    gallerySize.setAttribute('aria-pressed',String(zoomed));updateZoomLabel();
    $('gallery-dialog-image').scrollLeft=0;$('gallery-dialog-image').scrollTop=0;
  }
  galleryZoom.addEventListener('click',()=>{
    const shot=gallery[galleryKey];
    $('gallery-large-image').src='assets/'+galleryKey+'.png';
    $('gallery-large-image').alt=shot.alt;resizeLarge(isMobile());
    if(typeof galleryDialog.showModal==='function')galleryDialog.showModal();else galleryDialog.setAttribute('open','');
    document.body.classList.add('image-modal-open');$('gallery-close').focus();
  });
  function dismissGallery(){
    if(typeof galleryDialog.close==='function')galleryDialog.close();else galleryDialog.removeAttribute('open');
    document.body.classList.remove('image-modal-open');galleryZoom.focus({preventScroll:true});
  }
  $('gallery-close').addEventListener('click',dismissGallery);
  galleryDialog.addEventListener('close',()=>document.body.classList.remove('image-modal-open'));
  gallerySize.addEventListener('click',()=>resizeLarge(gallerySize.getAttribute('aria-pressed')!=='true'));
  galleryDialog.addEventListener('click',event=>{if(event.target===galleryDialog)dismissGallery();});

  const video=$('launch-film'), playFilm=$('play-film');
  playFilm.addEventListener('click',()=>video.play().catch(()=>{}));
  video.addEventListener('play',()=>{playFilm.hidden=true});
  video.addEventListener('ended',()=>{playFilm.hidden=false});
  setLayout(4);updateLanguage();$('open-search').setAttribute('aria-expanded','false');$('show-shelf').setAttribute('aria-expanded','false');
})();
