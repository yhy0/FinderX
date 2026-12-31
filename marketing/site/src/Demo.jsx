import React, {useEffect,useRef,useState,useContext,createContext} from 'react'
import {Activity,Archive,ArrowDown,ArrowDownToLine,ArrowLeft,ArrowLeftRight,ArrowRight,ArrowUp,ArrowUpRight,BarChart2,BatteryFull,Bot,Calendar,ChartPie,Check,ChevronDown,ChevronLeft,ChevronRight,Clipboard,Clock,Cloud,Code2,Columns2,Copy,Cpu,Download,Eye,FileText,Folder,FolderPlus,GitCompare,Grid2X2,HardDrive,Home,Image as ImageIcon,LayoutGrid,List,Maximize2,MemoryStick,Monitor,MoreHorizontal,Music2,PanelLeft,PanelRight,Pause,Pin,Play,Plus,RefreshCw,Search,Settings,SlidersHorizontal,Sparkles,Square,Star,Terminal,Trash2,Undo2,Volume2,Wifi,Wrench,X,Sun,Moon} from 'lucide-react'
import { GlassCard } from './vendor/liquid-glass/glass-card'
import { GlassTabs } from './vendor/liquid-glass/glass-tabs'
import { GlassButtonGroup, GlassButtonGroupItem } from './vendor/liquid-glass/glass-button-group'
import { GlassDialog,GlassDialogContent,GlassDialogTitle,GlassDialogDescription,GlassDialogClose,GlassDialogFooter } from './vendor/liquid-glass/glass-dialog'
import {features,initialFiles,cloneFiles,clipItems,diffInitial,cleanupData,agentData,processData,formatSize,treeSize,moveAllowed,pathTo,typeNames} from './demoData.js'

export const iconMap={layout:Columns2,search:Search,shelf:Archive,clipboard:Clipboard,diff:GitCompare,chart:ChartPie,clean:Sparkles,activity:Activity,agent:Bot,dock:Monitor}
const dragType='application/x-finderx-demo'
const unique=()=>globalThis.crypto?.randomUUID?.() || Math.random().toString(36).slice(2)
const GlassTheme=createContext('light')
const glassRim={frame:true,refraction:1,borderAlpha:.25,borderColor:'#ffffff',borderWidth:.55,dark:{borderAlpha:.32,borderColor:'#ffffff',tintColor:'#1d2438',tint:.34}}
const lightOptics={...glassRim,tintColor:'#ffffff'}
const darkOptics={...glassRim,tintColor:'#1f263b'}
function NativeGlass({className='',children,...rest}){const dark=useContext(GlassTheme)==='dark';return <GlassCard key={dark?'dark':'light'} surface="liquid" tint={dark?.22:.12} blur={2} optics={dark?darkOptics:lightOptics} className={'rounded-full fx-optical '+className} {...rest}>{children}</GlassCard>}
function ToolGroup({className='',children}){const dark=useContext(GlassTheme)==='dark';return <GlassButtonGroup key={dark?'dark':'light'} surface="liquid" tint={dark?.24:.14} style={{'--glass-tint':dark?'#1b2236':'#ffffff'}} size="sm" className={'toolbar-group fx-toolbar-glass '+className}>{children}</GlassButtonGroup>}
function ToolButton({icon:Icon,label,onClick,active=false,disabled=false,className='',children}){return <GlassButtonGroupItem className={'icon-btn '+(active?'active ':'')+className} title={label} aria-label={label} disabled={disabled} onClick={onClick}>{Icon&&<Icon size={16} strokeWidth={1.75}/>}{children}</GlassButtonGroupItem>}
export function IconButton({icon:Icon,label,onClick,active=false,disabled=false,className='',children,...rest}){
  return <button type="button" className={'icon-btn '+(active?'active ':'')+className} title={label} aria-label={label} disabled={disabled} onClick={onClick} {...rest}>{Icon&&<Icon size={16} strokeWidth={1.75}/>}{children}</button>
}
export function FileGlyph({file,large=false}){
  if(file?.type==='folder')return <span className={'folder-glyph '+(large?'large':'')} aria-hidden="true"><i/></span>
  const ext=(file?.name?.split('.').pop()||'').toLowerCase()
  const kind=ext==='pdf'?'pdf':ext==='md'?'md':ext==='swift'?'swift':ext==='json'?'json':ext==='html'?'html':ext==='sh'?'script':(file?.type||'text')
  const badge=(ext||'file').slice(0,4).toUpperCase()
  return <span className={'file-glyph '+(large?'large ':'')+kind} aria-hidden="true"><span>{file?.type==='image'?<ImageIcon size={large?22:10} strokeWidth={1.9}/>:['code','html','script'].includes(file?.type)?<Code2 size={large?22:10} strokeWidth={1.9}/>:file?.type==='archive'?<Archive size={large?20:10} strokeWidth={1.9}/>:<FileText size={large?22:10} strokeWidth={1.9}/>}</span>{large&&<small>{badge}</small>}</span>
}
export function Artwork({variant='mountain',className=''}) {
  const id=React.useId().replaceAll(':','')
  const colors=variant==='ocean'?['#8dcec9','#103f74','#c5eadc']:variant==='dunes'?['#f8dbb5','#bc6d54','#f0af77']:['#96b9e2','#173b69','#a5d3d9']
  return <svg className={'artwork '+className} viewBox="0 0 320 200" role="img" aria-label="Synthetic landscape"><defs><linearGradient id={id} x1="0" y1="0" x2="1" y2="1"><stop stopColor={colors[0]}/><stop offset="1" stopColor={colors[1]}/></linearGradient></defs><rect width="320" height="200" fill={'url(#'+id+')'}/><circle cx={244} cy={42} r="22" fill="#fff" opacity=".72"/>{variant==='ocean'?<><path d="M0 98 Q70 60 140 100T320 94V200H0Z" fill={colors[1]} opacity=".8"/><path d="M0 128Q80 93 155 135T320 121V200H0Z" fill={colors[0]} opacity=".7"/><path d="M0 162Q80 123 180 160T320 155V200H0Z" fill={colors[2]} opacity=".6"/></>:variant==='dunes'?<><path d="M0 131Q90 28 182 140T320 105V200H0Z" fill={colors[1]} opacity=".72"/><path d="M0 172Q105 95 212 159T320 136V200H0Z" fill={colors[2]}/></>:<><path d="M0 142 100 44 176 132 230 70 320 144V200H0Z" fill={colors[1]}/><path d="M72 70 100 44 130 81 113 77 102 63 90 78Z" fill="#eef6fa"/><path d="M0 170Q108 136 200 166T320 152V200H0Z" fill={colors[2]} opacity=".8"/></>}</svg>
}
export const CONTEXT_TAG_COLORS=[
  {color:'#ff3b30',zh:'红色',en:'Red'},
  {color:'#ff9500',zh:'橙色',en:'Orange'},
  {color:'#ffcc00',zh:'黄色',en:'Yellow'},
  {color:'#28cd41',zh:'绿色',en:'Green'},
  {color:'#007aff',zh:'蓝色',en:'Blue'},
  {color:'#af52de',zh:'紫色',en:'Purple'},
  {color:'#8e8e93',zh:'灰色',en:'Gray'},
]
const setType=(file,t)=>t(...(typeNames[file.type]||[file.type,file.type]))
function Pane({pane,index,active,files,fileTags,t,selected,onActivate,onSelect,onOpen,onMove,onNavigate,onBack,onForward,onView,onContext,onOpenSpace,globalFilter}){
  const [localFilter,setLocalFilter]=useState('')
  const [sort,setSort]=useState({k:'name',asc:true})
  const [filterOpen,setFilterOpen]=useState(false)
  const parents=pathTo(files,pane.folder)
  const rows=files.filter(f=>f.parent===pane.folder&&f.name.toLowerCase().includes((localFilter||globalFilter||'').toLowerCase())).sort((a,b)=>{
    if(a.type==='folder'&&b.type!=='folder')return -1;if(b.type==='folder'&&a.type!=='folder')return 1
    const v=sort.k==='size'?treeSize(files,a.id)-treeSize(files,b.id):String(a[sort.k]||'').localeCompare(String(b[sort.k]||''))
    return sort.asc?v:-v
  })
  const sortBy=k=>setSort(s=>({k,asc:s.k===k?!s.asc:true}))
  const drop=e=>{e.preventDefault();e.currentTarget.classList.remove('drop-target');const id=e.dataTransfer.getData(dragType);if(id)onMove(id,pane.folder)}
  return <section className={'pane '+(active?'pane-active':'')} data-testid={'pane-'+index} onPointerDown={()=>onActivate(index)} onDragOver={e=>{if(e.dataTransfer.types.includes(dragType)){e.preventDefault();e.currentTarget.classList.add('drop-target')}}} onDragLeave={e=>e.currentTarget.classList.remove('drop-target')} onDrop={drop}>
    <NativeGlass className="pane-toolbar">
      <IconButton icon={ChevronLeft} label={t('后退','Back')} disabled={!pane.back.length} onClick={()=>onBack(index)}/>
      <IconButton icon={ChevronRight} label={t('前进','Forward')} disabled={!pane.forward.length} onClick={()=>onForward(index)}/>
      <div className="breadcrumb">{parents.map((f,i)=><React.Fragment key={f.id}>{i>0&&<ChevronRight size={10}/>}<button className={i===parents.length-1?'crumb-current':''} onClick={()=>onNavigate(index,f.id)} title={f.name}>{i===parents.length-1&&<FileGlyph file={f}/>}<span>{i===0?'Macintosh HD':f.name}</span></button></React.Fragment>)}</div>
      <IconButton icon={Search} label={t('筛选目录','Filter folder')} active={filterOpen} onClick={()=>setFilterOpen(x=>!x)}/>
      <IconButton icon={pane.view==='grid'?LayoutGrid:List} label={t('切换列表/图标','List / icons')} onClick={()=>onView(index)}/>
    </NativeGlass>
    {filterOpen&&<div className="pane-filter"><Search size={13}/><input autoFocus value={localFilter} onChange={e=>setLocalFilter(e.target.value)} placeholder={t('筛选当前目录','Filter this folder')}/><IconButton icon={X} label={t('关闭筛选','Close filter')} onClick={()=>{setFilterOpen(false);setLocalFilter('')}}/></div>}
    <div className={'pane-scroll '+(pane.view==='grid'?'grid-mode':'')}>
      {pane.view==='list'&&<div className="file-columns"><button onClick={()=>sortBy('name')}>{t('名称','Name')}{sort.k==='name'&&<ChevronDown size={11} style={{transform:sort.asc?'rotate(180deg)':''}}/>}</button><button onClick={()=>sortBy('modified')}>{t('修改日期','Date modified')}</button><button onClick={()=>sortBy('size')}>{t('大小','Size')}</button><button onClick={()=>sortBy('type')}>{t('种类','Kind')}</button></div>}
      <div className={pane.view==='grid'?'file-grid':'file-list'} role="listbox" aria-label={parents.at(-1)?.name}>
      {rows.map(f=><div key={f.id} role="option" tabIndex={0} aria-selected={selected===f.id&&active} aria-label={f.name} data-file-row={f.id} draggable onPointerDown={e=>{if(e.button===0&&e.isPrimary!==false)pointerFileDrag={id:f.id,x:e.clientX,y:e.clientY}}} onDragStart={e=>{e.dataTransfer.setData(dragType,f.id);e.dataTransfer.effectAllowed='move';onSelect(index,f.id)}} className={'file-row '+(selected===f.id&&active?'selected':'')} onClick={()=>onSelect(index,f.id)} onDoubleClick={()=>onOpen(index,f)} onKeyDown={e=>{if(e.key==='Enter'){e.preventDefault();onOpen(index,f)}}} onContextMenu={e=>{e.preventDefault();onSelect(index,f.id);onContext(f,e)}} onDragOver={f.type==='folder'?e=>{e.preventDefault();e.stopPropagation();e.currentTarget.classList.add('folder-drop')}:undefined} onDragLeave={e=>e.currentTarget.classList.remove('folder-drop')} onDrop={f.type==='folder'?e=>{e.preventDefault();e.stopPropagation();e.currentTarget.classList.remove('folder-drop');const id=e.dataTransfer.getData(dragType);if(id)onMove(id,f.id)}:undefined}>
        <span className="file-name">
          {pane.view==='list'&&f.type==='folder'&&<button className="folder-disclosure" aria-label={t('打开 ','Open ')+f.name} onClick={e=>{e.stopPropagation();onOpen(index,f)}}><ChevronRight size={12}/></button>}
          {pane.view==='list'&&f.type!=='folder'&&<span className="file-disclosure-spacer" aria-hidden="true"/>}
          {f.visual&&pane.view==='grid'?<Artwork variant={f.visual}/>:<FileGlyph file={f} large={pane.view==='grid'}/>}
          <span>{f.name}</span>
          {(fileTags?.[f.id]?.length>0)&&<span className="file-tag-dots" aria-hidden="true">{fileTags[f.id].map(c=><i key={c} style={{background:c}}/>)}</span>}
        </span>
        {pane.view==='list'&&<><span className="file-date">{f.modified||'—'}</span><span className="file-size">{formatSize(treeSize(files,f.id))}</span><span className="file-kind">{setType(f,t)}</span></>}
      </div>)}
      {!rows.length&&<div className="pane-empty"><Folder size={30}/><span>{localFilter?t('没有匹配项目','No matching items'):t('此文件夹为空','This folder is empty')}</span></div>}
      </div>
    </div>
    <NativeGlass className="pane-footer">
      <Eye size={13} className="accent"/>
      <span>{rows.length} {t('个项目','items')} · 154.68 GB {t('可用','free')}</span>
      <button type="button" className="pane-space-pill" onClick={e=>{e.stopPropagation();onOpenSpace?.()}}><BarChart2 size={11}/><span>{t('空间','Space')}</span></button>
    </NativeGlass>
  </section>
}
function Inspector({file,files,t,onPreview}){
  if(!file)return <aside className="inspector"><div className="inspector-empty"><Eye size={23}/>{t('选择项目查看详情','Select a file for details')}</div></aside>
  return <aside className="inspector"><div className="inspector-preview" onClick={()=>onPreview(file)}>{file.visual?<Artwork variant={file.visual}/>:<FileGlyph file={file} large/>}</div><h4>{file.name}</h4><span className="type-tag">{setType(file,t)}</span><h5>{t('信息','Info')}</h5><dl><dt>{t('种类','Kind')}</dt><dd>{setType(file,t)}</dd><dt>{t('大小','Size')}</dt><dd>{formatSize(treeSize(files,file.id))}</dd><dt>{t('修改日期','Modified')}</dt><dd>{file.modified||'—'}</dd><dt>{t('位置','Location')}</dt><dd title={pathTo(files,file.parent).map(x=>x.name).join('/')}>{files.find(x=>x.id===file.parent)?.name}</dd></dl><button className="native-btn inspector-btn" onClick={()=>onPreview(file)}><Eye size={14}/>{t('快速预览','Quick Look')}</button></aside>
}
export function evalSpotlightCommand(raw,t){
  const q=(raw||'').trim()
  if(!q)return null
  if(/^[\d\s+\-*/().]+$/.test(q)&&/[+\-*/]/.test(q)){
    try{
      const val=Function('"use strict"; return ('+q+')')()
      if(typeof val==='number'&&Number.isFinite(val)){
        const formatted=Number.isInteger(val)?val.toLocaleString():Number(val.toFixed(4)).toString()
        return {kind:'calc',badge:t('即时计算','Calculator'),title:`= ${formatted}`,detail:`${q}  ·  ${t('回车复制结果','Enter to copy')}`}
      }
    }catch{}
  }
  const low=q.toLowerCase()
  if(low.startsWith('port')||low.startsWith('kill')){
    const ports=[{p:'3000',app:'vite dev',pid:'8178'},{p:'5432',app:'postgres',pid:'4201'},{p:'8080',app:'Preview API',pid:'9310'}]
    const num=low.match(/\d+/)?.[0]
    const hit=ports.find(x=>!num||x.p.includes(num))||ports[0]
    return {kind:'port',badge:t('端口与进程','Port & Process'),title:`TCP :${hit.p}  ·  ${hit.app} (PID ${hit.pid})`,detail:t('回车结束进程 · ⌥↩ 强制终止','Enter to terminate · ⌥↩ Force kill')}
  }
  if(low==='ts'||low==='time'||low==='timestamp'){
    const sec=Math.floor(Date.now()/1000)
    return {kind:'time',badge:t('时间戳转换','Timestamp'),title:`${sec}`,detail:new Date().toISOString().replace('T',' ').slice(0,19)+' UTC'}
  }
  if(low==='pw'||low==='pass'||low==='password'){
    return {kind:'pass',badge:t('本地密码生成','Local Password'),title:'Fx9#kQ2m-7Lp@4vR',detail:t('16 位强密码 · 纯本地生成不联网','16-char strong · generated offline')}
  }
  return null
}
function Spotlight({files,t,onClose,onLocate,onPreview,onNotify,initialQuery=''}){
  const [query,setQuery]=useState(initialQuery),[filter,setFilter]=useState('all'),[index,setIndex]=useState(0)
  const ref=useRef(null)
  useEffect(()=>ref.current?.focus(),[])
  useEffect(()=>{if(initialQuery)setQuery(initialQuery)},[initialQuery])
  const cmd=evalSpotlightCommand(query,t)
  const types=[['all','全部','All'],['folder','文件夹','Folders'],['docs','文稿','Documents'],['image','图片','Images'],['code','代码','Code'],['archive','压缩包','Archives']]
  const quickCmds=['1024*24','port 8080','ts','pw']
  const results=files.filter(f=>f.id!=='home'&&f.parent!=='trash'&&
    (filter==='all'||filter===f.type||(filter==='docs'&&['text','pdf','md'].includes(f.type)))&&
    (f.name+' '+(f.content||'')).toLowerCase().includes(query.toLowerCase())).slice(0,50)
  const file=results[Math.min(index,Math.max(results.length-1,0))]
  const keys=e=>{if(e.key==='ArrowDown'||e.key==='ArrowUp'){e.preventDefault();setIndex(i=>Math.max(0,Math.min(results.length-1,i+(e.key==='ArrowDown'?1:-1))))}
   if(e.key==='Enter'){e.preventDefault();if(cmd){onNotify?.(cmd.badge+' · '+cmd.title);return}if(file)onLocate(file)}
   if(e.key==='Escape'){e.stopPropagation();onClose()}
   if(e.key===' '&&e.target!==ref.current&&file){e.preventDefault();onPreview(file)}}
  return <GlassCard surface="liquid" tint={.37} blur={9} optics={glassRim} className="rounded-xl spotlight glass-dialog" data-testid="spotlight" role="dialog" aria-label={t('增强聚焦','Spotlight')} onKeyDown={keys}>
    <div className="spot-search"><IconButton icon={ChevronLeft} label={t('返回','Back')} onClick={onClose}/><Folder size={26} className="accent"/><input ref={ref} value={query} onChange={e=>{setQuery(e.target.value);setIndex(0)}} placeholder={t('搜索文件、输入 1024*24、port 8080 或 ts…','Search files, 1024*24, port 8080, or ts…')} aria-label={t('聚焦搜索','Spotlight search')}/><span>{cmd?cmd.badge:t('文件','Files')}</span></div>
    {cmd&&<button type="button" className="spot-cmd-banner" onClick={()=>onNotify?.(cmd.badge+' · '+cmd.title)}><span className="spot-cmd-main"><span className="spot-cmd-badge">{cmd.badge}</span><strong>{cmd.title}</strong><small>{cmd.detail}</small></span><span className="spot-cmd-hint">↵</span></button>}
    <div className="spot-filters"><div className="segmented">{types.map(([id,zh,en])=><button key={id} className={filter===id?'chosen':''} onClick={()=>{setFilter(id);setIndex(0)}}>{t(zh,en)}</button>)}</div><div className="spot-cmd-chips">{quickCmds.map(c=><button key={c} type="button" className={query.trim().toLowerCase()===c?'active':''} onClick={()=>{setQuery(c);setIndex(0)}}>{c}</button>)}</div></div>
    <div className="spot-body"><div className="spot-results" role="listbox">{results.map((f,i)=><button key={f.id} className={'spot-row '+(f.id===file?.id?'selected':'')} onClick={()=>setIndex(i)} onDoubleClick={()=>onLocate(f)} role="option" aria-selected={f.id===file?.id}><FileGlyph file={f}/><span><strong>{f.name}</strong><small>{formatSize(treeSize(files,f.id))} · {files.find(x=>x.id===f.parent)?.name}</small></span></button>)}{!results.length&&!cmd&&<div className="pane-empty">{t('没有匹配结果','No matching results')}</div>}</div>
    <Inspector file={file} files={files} t={t} onPreview={onPreview}/></div>
    <div className="spot-footer"><span>{t('找到','Found')} {results.length} {t('项','items')}</span><span>↵ {t('定位','Locate')}　Space {t('预览','Preview')}　Esc {t('返回','Back')}</span>{file&&<button className="native-btn blue" onClick={()=>onLocate(file)}>{t('定位','Locate')}</button>}</div>
  </GlassCard>
}
function renderCodeLine(line){
  const trimmed=line.trimStart()
  if(trimmed.startsWith('//')||trimmed.startsWith('#'))return <span className="tok-com">{line}</span>
  const parts=line.split(/("[^"]*"|'[^']*'|\b(?:import|struct|let|var|func|return|set|echo|export|if|then|fi|true|false)\b|<\/?[a-zA-Z0-9-]+>?|\$\{[^}]+\}|\b\d+(?:\.\d+)?\b)/g)
  return parts.map((p,i)=>{
    if(!p)return null
    if((p.startsWith('"')&&p.endsWith('"'))||(p.startsWith("'")&&p.endsWith("'")))return <span key={i} className="tok-str">{p}</span>
    if(p.startsWith('<')&&p.endsWith('>'))return <span key={i} className="tok-tag">{p}</span>
    if(p.startsWith('${'))return <span key={i} className="tok-var">{p}</span>
    if(/^(import|struct|let|var|func|return|set|echo|export|if|then|fi|true|false)$/.test(p))return <span key={i} className="tok-kw">{p}</span>
    if(/^\d+(?:\.\d+)?$/.test(p))return <span key={i} className="tok-num">{p}</span>
    return <React.Fragment key={i}>{p}</React.Fragment>
  })
}
function CodePreview({content}){
  const lines=(content||'').split('\n')
  return <div className="ql-code-lines" role="region" aria-label="Syntax highlighted code">
    {lines.map((line,i)=><div className="ql-code-row" key={i}><span className="ql-ln">{i+1}</span><code>{renderCodeLine(line)}</code></div>)}
  </div>
}
function renderInlineMd(text){
  return text.split(/(\*\*[^*]+\*\*|`[^`]+`)/g).map((seg,i)=>{
    if(seg.startsWith('**')&&seg.endsWith('**'))return <strong key={i}>{seg.slice(2,-2)}</strong>
    if(seg.startsWith('`')&&seg.endsWith('`'))return <code key={i}>{seg.slice(1,-1)}</code>
    return <React.Fragment key={i}>{seg}</React.Fragment>
  })
}
function MarkdownPreview({content}){
  const blocks=(content||'').split('\n\n')
  return <article className="ql-md-render">
    {blocks.map((block,i)=>{
      if(block.startsWith('```')){
        const code=block.replace(/^```[^\n]*\n?/,'').replace(/```$/,'').trim()
        return <pre key={i} className="ql-md-code"><code>{code}</code></pre>
      }
      if(block.startsWith('# '))return <h2 key={i}>{block.slice(2)}</h2>
      if(block.startsWith('## '))return <h3 key={i}>{block.slice(3)}</h3>
      const lines=block.split('\n')
      if(lines.every(l=>l.startsWith('> '))){
        return <blockquote key={i}>{lines.map((l,j)=><p key={j}>{renderInlineMd(l.slice(2))}</p>)}</blockquote>
      }
      if(lines.every(l=>l.startsWith('- ')||/^\d+\. /.test(l))){
        return <ul key={i}>{lines.map((l,j)=><li key={j}>{renderInlineMd(l.replace(/^(?:- |\d+\. )/,'').trim())}</li>)}</ul>
      }
      return <p key={i}>{renderInlineMd(block)}</p>
    })}
  </article>
}
export function EnhancedPreviewBody({file,files,t,viewMode='rendered'}){
  if(!file)return null
  if(file.visual)return <div className="ql-visual-wrap"><Artwork variant={file.visual}/></div>
  if(file.type==='md'&&viewMode==='rendered')return <MarkdownPreview content={file.content}/>
  if(file.type==='html'&&viewMode==='rendered'){
    return <div className="ql-html-stage">
      <div className="ql-html-chrome">
        <span className="ql-html-badge">{t('安全预览 · 脚本与外链已禁用','Safe Preview · Scripts & remote loads blocked')}</span>
        <span>{file.name}</span>
      </div>
      <div className="ql-html-card">
        <span className="ql-html-pill">Safe Sandbox · No JS</span>
        <h3>Finder X Liquid Glass</h3>
        <p>{t('离线安全渲染 HTML，支持一键切换源码视图。','Renders local HTML safely offline with one-click source toggle.')}</p>
      </div>
    </div>
  }
  if(file.type==='archive'&&file.entries?.length){
    return <div className="ql-archive-list">
      <div className="ql-archive-head"><span>{t('压缩包内目录 · 免解压查看 (libarchive)','Archive contents · inspect without extracting')}</span><span>{file.entries.length} {t('项','items')}</span></div>
      {file.entries.map(ent=><div key={ent.name} className="ql-archive-row"><span>{ent.kind==='dir'?<Folder size={14} className="accent"/>:<FileGlyph file={{name:ent.name,type:ent.kind}}/>}<span>{ent.name}</span></span><small>{ent.size}</small></div>)}
    </div>
  }
  if(['code','script','html','md'].includes(file.type)&&file.content)return <CodePreview content={file.content}/>
  if(file.content)return <pre className="ql-plain-text">{file.content}</pre>
  return <div className="preview-generic"><FileGlyph file={file} large/><h3>{file.name}</h3><p>{setType(file,t)} · {formatSize(treeSize(files,file.id))}</p></div>
}
function QuickLook({file,files,t,onClose,onLocate,onSelectFile,onNotify}){
  const [viewMode,setViewMode]=useState('rendered')
  const siblings=files.filter(f=>f.parent===file.parent&&f.type!=='folder')
  const idx=Math.max(0,siblings.findIndex(f=>f.id===file.id))
  const canStep=siblings.length>1
  const step=dir=>{if(!canStep)return;const next=siblings[(idx+dir+siblings.length)%siblings.length];if(next){setViewMode('rendered');onSelectFile?.(next)}}
  const supportsToggle=['md','html'].includes(file.type)
  const primaryLabel=file.type==='html'?t('网页','Web'):t('预览','Preview')
  const formatText=file.type==='md'?'Markdown':file.type==='html'?'HTML':setType(file,t)
  useEffect(()=>{
    // React runs this effect while the Space keydown that opened the preview is
    // still travelling up to window, so ignore any keydown older than the mount.
    const mountedAt=performance.now()
    const onKey=e=>{
      if(e.key==='ArrowLeft'){e.preventDefault();step(-1)}
      else if(e.key==='ArrowRight'){e.preventDefault();step(1)}
      else if(e.code==='Space'){if(e.timeStamp<=mountedAt||e.repeat)return;e.preventDefault();onClose()}
    }
    window.addEventListener('keydown',onKey)
    return()=>window.removeEventListener('keydown',onKey)
  },[file.id,siblings.length])
  return <div className="modal-backdrop" onPointerDown={onClose}><section className="quicklook ql-enhanced glass-dialog" role="dialog" aria-label={t('快速预览','Quick Look')} onPointerDown={e=>e.stopPropagation()}>
    <div className="ql-titlebar">
      <div className="ql-traffic">
        <button type="button" className="traffic traffic-red" aria-label={t('关闭','Close')} onClick={onClose}/>
        <span className="traffic traffic-yellow"/>
        <span className="traffic traffic-green"/>
      </div>
      <span className="ql-titlebar-name">{file.name}</span>
      <span className="ql-titlebar-spacer" aria-hidden="true"/>
    </div>
    <div className="ql-subbar">
      {supportsToggle&&<div className="ql-segmented" role="tablist" aria-label={t('预览模式','Preview mode')}><button type="button" role="tab" aria-selected={viewMode==='rendered'} className={viewMode==='rendered'?'active':''} onClick={()=>setViewMode('rendered')}>{primaryLabel}</button><button type="button" role="tab" aria-selected={viewMode==='source'} className={viewMode==='source'?'active':''} onClick={()=>setViewMode('source')}>{t('源码','Source')}</button></div>}
      <span className="ql-format-label">{formatText}</span>
      <span className="grow"/>
      {file.type==='html'&&<button type="button" className="native-btn tiny" onClick={()=>onNotify?.(t('已在默认浏览器中打开 '+file.name,'Opened '+file.name+' in default browser'))}><ArrowUpRight size={12}/>{t('在浏览器打开','Open in Browser')}</button>}
      {canStep&&<div className="ql-nav"><IconButton icon={ArrowLeft} label={t('上一个文件','Previous file')} onClick={()=>step(-1)}/><span className="ql-counter">{idx+1}/{siblings.length}</span><IconButton icon={ArrowRight} label={t('下一个文件','Next file')} onClick={()=>step(1)}/></div>}
      <button className="native-btn tiny" onClick={()=>onLocate(file)}><ArrowUpRight size={13}/>{t('定位','Locate')}</button>
    </div>
    <div className="quicklook-body"><EnhancedPreviewBody file={file} files={files} t={t} viewMode={viewMode}/></div>
    <div className="quicklook-footer"><span>{formatSize(treeSize(files,file.id))} · {file.modified||'—'}</span><span>{canStep?t('← → 切换同目录文件 · Space / Esc 关闭','← → Switch sibling · Space / Esc close'):t('Space / Esc 关闭','Space / Esc close')}</span></div>
  </section></div>
}
// Fallback for drops where the browser never starts a native HTML5 drag
// (for example when the page scrolls while the button is held).
let pointerFileDrag=null
function Shelf({items,files,t,onDropFile,onPin,onRemove,onClear,onClose,paused,setPaused}){
 const [remaining,setRemaining]=useState(300)
 useEffect(()=>{if(paused||!items.some(i=>!i.pinned))return;const timer=setInterval(()=>setRemaining(x=>Math.max(0,x-1)),1000);return()=>clearInterval(timer)},[paused,items])
 useEffect(()=>{if(remaining===0)onClear();},[remaining])
 const drop=e=>{e.preventDefault();const id=e.dataTransfer.getData(dragType);if(id){onDropFile(id);setRemaining(300)}}
 return <GlassCard surface="liquid" tint={.37} blur={9} optics={glassRim} className="rounded-xl shelf-panel glass-dialog" data-testid="shelf" aria-label={t('暂存架','File Shelf')} onDragOver={e=>e.preventDefault()} onDrop={drop}>
 <div className="dialog-head"><Archive size={17}/><strong>{t('暂存架','File Shelf')}</strong><span className="grow"/><button className="native-btn tiny" onClick={()=>setPaused(x=>!x)}>{paused?<Play size={13}/>:<Pause size={13}/>} {paused?t('继续','Resume'):Math.floor(remaining/60)+':'+String(remaining%60).padStart(2,'0')}</button><IconButton icon={X} label={t('关闭暂存架','Close shelf')} onClick={onClose}/></div>
 <div className="shelf-grid">{items.map(it=>{const f=files.find(x=>x.id===it.id);if(!f)return null;return <div className="shelf-item" key={it.id} draggable onDragStart={e=>e.dataTransfer.setData(dragType,it.id)}><div className="shelf-thumb">{f.visual?<Artwork variant={f.visual}/>:<FileGlyph file={f} large/>}<IconButton icon={Pin} active={it.pinned} label={it.pinned?t('取消固定','Unpin'):t('固定','Pin')} onClick={()=>onPin(it.id)}/></div><span>{f.name}</span><button className="text-btn" onClick={()=>onRemove(it.id)}>{t('移出','Remove')}</button></div>})}<div className="shelf-drop" onPointerUp={e=>{const d=pointerFileDrag;pointerFileDrag=null;if(d&&Math.hypot(e.clientX-d.x,e.clientY-d.y)>6){onDropFile(d.id);setRemaining(300)}}}><Plus size={22}/><span>{t('拖入文件','Drop files here')}</span></div></div>
 <div className="shelf-footer"><span>{items.length} {t('项 · 原文件保留','items · originals kept')}</span><button className="native-btn" onClick={onClear}>{t('清空未固定','Clear unpinned')}</button></div></GlassCard>
}
function ClipboardDrawer({t,items,onClose,onReuse,onStar,stars}){
  const [filter,setFilter]=useState('all'),[query,setQuery]=useState(''),[selected,setSelected]=useState(null)
  const shown=items.filter(i=>(filter==='all'||(filter==='star'?stars.includes(i.id):i.type===filter))&&(i.title+' '+i.source+' '+(i.content||'')).toLowerCase().includes(query.toLowerCase()))
  const selectedItem=shown.find(i=>i.id===selected)||shown[0]
  const typeBadge={image:t('图片','Image'),text:t('文本','Text'),file:t('文件','File'),color:t('颜色','Color')}
  return <GlassCard surface="liquid" tint={.37} blur={9} optics={glassRim} className="rounded-xl clipboard-drawer glass-dialog" role="dialog" aria-label={t('剪贴板历史','Clipboard history')} data-testid="clipboard">
    <div className="dialog-head clip-head-bar">
      <Clipboard size={17} className="accent"/>
      <strong>{t('剪贴板历史','Clipboard history')}</strong>
      <span className="clip-total">{t('共 12,759 条 · 仅复制','12,759 items · Copy only')}</span>
      <div className="small-search clip-search-pill"><Search size={13}/><input placeholder={t('搜索标题 / 内容 / OCR… (⌘F)','Search title / content / OCR…')} value={query} onChange={e=>setQuery(e.target.value)}/></div>
      <div className="clip-filters segmented">{[['all','全部','All'],['text','文本','Text'],['image','图片','Images'],['file','文件','Files'],['color','颜色','Colors'],['star','收藏','Starred']].map(([id,zh,en])=><button key={id} className={filter===id?'chosen':''} onClick={()=>setFilter(id)}>{t(zh,en)}</button>)}</div>
      <span className="grow"/>
      <IconButton icon={X} label={t('关闭','Close')} onClick={onClose}/>
    </div>
    <div className="clip-cards">
      {shown.map((i,idx)=>{
        const isSel=selectedItem?.id===i.id
        const srcIcon=i.source.toLowerCase().includes('chrome')?'chrome':i.source.toLowerCase().includes('gpt')||i.source.toLowerCase().includes('codex')?'chatgpt':i.source.toLowerCase().includes('note')?'notes':'finder'
        return <div key={i.id} className={'clip-card '+(isSel?'selected':'')} onClick={()=>setSelected(i.id)} onDoubleClick={()=>onReuse(i)} tabIndex={0} role="button" aria-label={i.title} onKeyDown={e=>{if(e.key==='Enter')onReuse(i)}}>
          <div className="clip-meta">
            <span className="clip-source-wrap">
              <span className="clip-app-mini"><MacAppArtwork id={srcIcon}/></span>
              <span className="clip-source-text"><b>{i.source}</b><small>{i.time}</small></span>
            </span>
            <button className={'tiny-star '+(stars.includes(i.id)?'starred':'')} aria-label={t('收藏','Favorite')} onClick={e=>{e.stopPropagation();onStar(i.id)}}><Star size={13}/></button>
          </div>
          <div className="clip-content">
            {i.visual?<img src="/assets/preview-workspace.jpg" alt={i.title} className="clip-dock-thumb" style={{borderRadius:8,height:86,width:'100%',objectFit:'cover'}}/>:i.type==='color'?<div className="color-swatch" style={{background:i.content}}>{i.title}</div>:<p>{i.content||i.title}</p>}
            {isSel&&<div className="clip-quick-pill" onClick={e=>e.stopPropagation()}>
              <button type="button" title={t('复制','Copy')} onClick={()=>onReuse(i)}><Copy size={12}/></button>
              <button type="button" title={t('收藏','Favorite')} onClick={()=>onStar(i.id)}><Star size={12}/></button>
            </div>}
          </div>
          <footer className="clip-card-foot">
            <span className={'clip-type-pill '+i.type}>{typeBadge[i.type]||i.type}</span>
            <span className="clip-size-hint">{i.type==='image'?'1.4 MB':i.type==='text'?`${(i.content||i.title).length} ${t('字符','chars')}`:i.time}</span>
            <kbd className="clip-kbd">⌘{idx+1}</kbd>
          </footer>
        </div>
      })}
      {!shown.length&&<div className="pane-empty">{t('没有匹配记录','No matching items')}</div>}
    </div>
    <div className="clip-foot"><span>{selectedItem?.title||t('请选择记录','Select an item')}</span><button disabled={!selectedItem} className="native-btn blue" onClick={()=>onReuse(selectedItem)}>{t('复用到演示剪贴板','Reuse in demo')}</button></div>
  </GlassCard>
}
function DiffPanel({t,rows,setRows,confirm,notify}){
 const [filter,setFilter]=useState(''),[only,setOnly]=useState(false),[preview,setPreview]=useState(null)
 const stateLabel={changed:t('内容不同','Different'),same:t('相同','Same'),left:t('仅左侧','Left only'),right:t('仅右侧','Right only')}
 const visible=rows.filter(r=>(!only||r.state!=='same')&&r.name.toLowerCase().includes(filter.toLowerCase()))
 const sync=(row,dir)=>confirm(t('预览并同步','Preview & sync'),t('仅修改演示文件：','Only the demo file changes: ')+row.name+(dir==='right'?' → Release B':' → Release A'),()=>{setRows(old=>old.map(r=>r.id===row.id?{...r,left:dir==='right'?r.left:r.right,right:dir==='right'?r.left:r.right,state:'same'}:r));notify(t('示例同步完成','Demo sync complete'))})
 return <div className="native-page diff-page"><div className="native-page-head"><span><Folder size={16}/> Release A</span><ArrowLeftRight size={16}/><span><Folder size={16}/> Release B</span><span className="grow"/><label className="checklabel"><input type="checkbox" checked={only} onChange={e=>setOnly(e.target.checked)}/>{t('仅差异','Differences only')}</label><div className="small-search"><Search size={14}/><input aria-label={t('筛选差异','Filter differences')} placeholder={t('筛选路径或文件名…','Filter name…')} value={filter} onChange={e=>setFilter(e.target.value)}/></div></div>
 <div className="diff-table"><div className="diff-header"><span>{t('左侧','Left')}: Release A</span><span>{t('差异状态与快捷操作','Status & actions')}</span><span>{t('右侧','Right')}: Release B</span></div>{visible.map(r=><div className={'diff-row '+r.state} key={r.id}><div className={'diff-file '+(!r.left?'absent':'')}>{r.left?<><FileGlyph file={{name:r.name,type:'text'}}/><span>{r.name}<small>{r.left}</small></span></>:'—'}</div><div className="diff-actions"><span className={'status-tag '+r.state}>{stateLabel[r.state]}</span><div>{r.left&&r.state!=='same'&&<IconButton icon={ArrowRight} label={t('同步至右侧','Sync right')+' '+r.name} onClick={()=>sync(r,'right')}/>}{r.state==='changed'&&<IconButton icon={Eye} label={t('查看差异','View diff')+' '+r.name} onClick={()=>setPreview(r)}/>}{r.right&&r.state!=='same'&&<IconButton icon={ArrowLeft} label={t('同步至左侧','Sync left')+' '+r.name} onClick={()=>sync(r,'left')}/>}</div></div><div className={'diff-file '+(!r.right?'absent':'')}>{r.right?<><FileGlyph file={{name:r.name,type:'text'}}/><span>{r.name}<small>{r.right}</small></span></>:'—'}</div></div>)}</div>
 <div className="native-footer"><span>{visible.length} {t('个文件','files')}</span><button className="native-btn" onClick={()=>setRows(diffInitial.map(x=>({...x})))}>{t('重置演示','Reset demo')}</button></div>
 {preview&&<div className="modal-backdrop" onPointerDown={()=>setPreview(null)}><div className="glass-dialog diff-modal" onPointerDown={e=>e.stopPropagation()}><div className="dialog-head"><strong>{preview.name}</strong><span className="grow"/><IconButton icon={X} label={t('关闭','Close')} onClick={()=>setPreview(null)}/></div><div><pre>{preview.leftText||'—'}</pre><pre>{preview.rightText||'—'}</pre></div></div></div>}
 </div>
}
function SpacePanel({t,files,confirm,onTrash}){
 const [category,setCategory]=useState('children'),[folder,setFolder]=useState('home'),[chosen,setChosen]=useState(null),[scan,setScan]=useState(100)
 const cats=[['children','目录排行','Folders'],['large','大文件','Large Files'],['old','旧下载','Old Downloads'],['duplicates','重复文件','Duplicates']]
 const selectedFolder=files.find(f=>f.id===folder)
 const base=files.filter(f=>f.parent===folder&&f.id!=='trash').map(f=>({...f,size:treeSize(files,f.id)})).sort((a,b)=>b.size-a.size)
 const ranked=(category==='children'?base:files.filter(f=>f.type!=='folder'&&f.parent!=='trash'&&
 (category==='large'?f.bytes>1e7:category==='old'?f.parent==='downloads'&&f.name.includes('Old'):f.duplicate||files.some(x=>x.duplicate===f.id))).map(f=>({...f,size:f.bytes})).sort((a,b)=>b.size-a.size))
 const total=ranked.reduce((a,f)=>a+f.size,0)
 const scanTimer=useRef(null)
 useEffect(()=>()=>clearInterval(scanTimer.current),[])
 const start=()=>{clearInterval(scanTimer.current);setScan(0);let x=0;scanTimer.current=setInterval(()=>{x=Math.min(100,x+20);setScan(x);if(x===100)clearInterval(scanTimer.current)},115)}
 const colors=['#3b82f6','#6366f1','#0ea5e9','#10b981','#f59e0b','#8b5cf6']
 return <div className="native-page space-page">
 <div className="native-page-head"><IconButton icon={ChevronLeft} label={t('返回上级','Up one folder')} disabled={folder==='home'} onClick={()=>setFolder(selectedFolder?.parent||'home')}/><span><Folder size={15}/> {selectedFolder?.name}</span><span className="grow"/><button className="native-btn blue" disabled={scan<100} onClick={start}><RefreshCw size={13} className={scan<100?'spin':''}/>{scan<100?t('分析中','Analyzing')+' '+scan+'%':t('重新分析','Analyze again')}</button></div>
 <div className="metric-strip"><div><small>{t('当前目录占用','Folder size')}</small><strong>{formatSize(treeSize(files,folder))}</strong></div><div><small>{t('文件与状态','Files & status')}</small><b>{base.length}</b><small>{scan<100?t('扫描中','Scanning'):t('示例测量','Demo measurement')}</small></div><div><small>{t('可清理候选估算','Cleanup candidates')}</small><b>{formatSize(ranked.filter(f=>f.id==='old'||f.duplicate).reduce((a,f)=>a+f.size,0))}</b></div><div><small>{t('当前卷可用空间','Available space')}</small><b>154.65 GB</b><small>{t('示例值','Sample value')}</small></div></div>
 <div className="native-tabs"><div className="segmented">{cats.map(([id,zh,en])=><button key={id} className={category===id?'chosen':''} onClick={()=>{setCategory(id);setChosen(null)}}>{t(zh,en)}</button>)}</div><span className="grow"/><button className="native-btn" disabled={!chosen} onClick={()=>{const f=files.find(x=>x.id===chosen);if(f)confirm(t('移到演示废纸篓','Move to demo Trash'),f.name,()=>{onTrash(f.id);setChosen(null)})}}><Trash2 size={14}/>{t('移到废纸篓','Trash')}</button></div>
 <div className="space-split"><div className="treemap">{ranked.slice(0,8).map((f,i)=><button key={f.id} style={{background:`linear-gradient(155deg,${colors[i%colors.length]},rgba(15,23,42,.82))`,flexGrow:Math.max(1,f.size/Math.max(1,total)*10),flexBasis:Math.max(19,f.size/Math.max(1,total)*98)+'%'}} className={chosen===f.id?'chosen':''} onClick={()=>setChosen(f.id)} onDoubleClick={()=>{if(f.type==='folder'){setFolder(f.id);setChosen(null)}}}><strong>{f.name}</strong><span>{formatSize(f.size)}</span></button>)}{!ranked.length&&<div className="pane-empty">{t('暂无项目','No items')}</div>}</div><div className="ranking"><div className="ranking-head"><span>{t('项目','Item')}</span><span>{t('占用估算','Size')}</span></div>{ranked.map(f=><button key={f.id} className={'ranking-row '+(chosen===f.id?'selected':'')} onClick={()=>setChosen(f.id)} onDoubleClick={()=>{if(f.type==='folder'){setFolder(f.id);setChosen(null)}}}><FileGlyph file={f}/><span className="ranking-name">{f.name}</span><span className="ranking-size"><b>{formatSize(f.size)}</b><div className="mini-progress"><i style={{width:(total?100*f.size/total:0)+'%'}}/></div></span></button>)}</div></div>
 <div className="native-footer"><span>{t('双击目录可继续下钻 · 浏览器模拟数据','Double-click folders to drill down · sample data')}</span></div>
 </div>
}
function CleanupPanel({t,confirm,notify}){
 const [items,setItems]=useState(cleanupData),[checked,setChecked]=useState(cleanupData.filter(x=>x.safe).map(x=>x.id)),[category,setCategory]=useState('all'),[scan,setScan]=useState(100),[removed,setRemoved]=useState([])
 const timer=useRef(null);useEffect(()=>()=>clearInterval(timer.current),[])
 const cats=[['all','全部','All'],['dev','开发者工具缓存','Developer caches'],['browser','浏览器缓存','Browser cache'],['apps','应用缓存','App cache'],['logs','系统与应用日志','Logs']]
 const bytes=items.filter(i=>checked.includes(i.id)&&i.safe).reduce((a,i)=>a+i.bytes,0)
 const visible=items.filter(i=>category==='all'||i.cat===category)
 const toggle=id=>setChecked(x=>x.includes(id)?x.filter(k=>k!==id):[...x,id])
 const scanNow=()=>{clearInterval(timer.current);let x=0;setScan(0);timer.current=setInterval(()=>{x=Math.min(100,x+20);setScan(x);if(x===100)clearInterval(timer.current)},135)}
 const clean=()=>confirm(t('确认清理示例项目','Confirm demo cleanup'),t('仅从演示列表移除选中的安全项。不会读取或删除电脑文件。','Only selected safe sample items are removed. No computer files are accessed or deleted.')+' '+formatSize(bytes),()=>{setRemoved(items.filter(x=>checked.includes(x.id)&&x.safe));setItems(old=>old.filter(x=>!checked.includes(x.id)||!x.safe));setChecked([]);notify(t('示例清理完成，可撤销','Demo cleanup complete; undo available'))})
 return <div className="native-page cleanup-page">
   {/* Authentic Finder X Cleanup Hero & Trend Card (matching real macOS app) */}
   <div className="cleanup-trend-banner">
     <div className="cleanup-hero-left">
       <div className="cleanup-orb"><Sparkles size={22} className="accent"/></div>
       <div className="cleanup-hero-copy">
         <h3>{t('准备好深度清理 Mac 了吗？','Ready to deep-clean your Mac?')}</h3>
         <p>{t('融合安全缓存清理、项目构建产物扫描与本地 AI 模型分类，已选','Safe caches, build artifacts & local AI models · selected')} <strong className="accent">{formatSize(bytes)}</strong></p>
       </div>
     </div>
     <div className="cleanup-hero-stats">
       <div><small>{t('累计处理量','Total cleaned')}</small><strong>138.63 GB</strong></div>
       <div><small>{t('累计清理','Sessions')}</small><b>12 {t('次','runs')} · 339 {t('项','items')}</b></div>
       <svg className="cleanup-spark-svg" viewBox="0 0 180 42" aria-hidden="true">
         <defs><linearGradient id="clGrad" x1="0" y1="0" x2="0" y2="1"><stop offset="0%" stopColor="#1e88ff" stopOpacity=".42"/><stop offset="100%" stopColor="#1e88ff" stopOpacity="0"/></linearGradient></defs>
         <path d="M 4 30 C 24 34, 42 36, 62 34 C 78 32, 86 6, 98 6 C 110 6, 118 35, 136 36 C 154 37, 166 35, 176 36 L 176 42 L 4 42 Z" fill="url(#clGrad)"/>
         <path d="M 4 30 C 24 34, 42 36, 62 34 C 78 32, 86 6, 98 6 C 110 6, 118 35, 136 36 C 154 37, 166 35, 176 36" fill="none" stroke="#1e88ff" strokeWidth="2"/>
         <circle cx="98" cy="6" r="3" fill="#0d111a" stroke="#38bdf8" strokeWidth="2"/>
         <circle cx="4" cy="30" r="2.2" fill="#0d111a" stroke="#1e88ff" strokeWidth="1.6"/>
         <circle cx="176" cy="36" r="2.2" fill="#0d111a" stroke="#1e88ff" strokeWidth="1.6"/>
       </svg>
     </div>
   </div>

   <div className="native-actions">
     <button className="native-btn" onClick={()=>setChecked(items.filter(i=>i.safe).map(i=>i.id))}><Check size={14}/>{t('勾选安全项','Select safe')}</button>
     <button className="native-btn" onClick={()=>setChecked([])}>{t('清空勾选','Clear')}</button>
     <span className="grow"/>
     {removed.length>0&&<button className="native-btn" onClick={()=>{setItems(x=>[...x,...removed]);setChecked(removed.map(x=>x.id));setRemoved([])}}><Undo2 size={14}/>{t('撤销','Undo')}</button>}
     <button className="native-btn blue" onClick={scanNow} disabled={scan<100}><Sparkles size={13}/>{scan<100?t('智能扫描中 ','Scanning ')+scan+'%':t('开始智能扫描','Smart scan')}</button>
     <button className="native-btn danger" disabled={!bytes||scan<100} onClick={clean}><Trash2 size={14}/>{t('立即安全清理','Clean safely')} ({formatSize(bytes)})</button>
   </div>

   <div className="cleanup-split">
     <aside className="cleanup-cats">
       <h5>{t('清理分类','Categories')}</h5>
       {cats.map(([id,zh,en])=><button key={id} className={category===id?'selected':''} onClick={()=>setCategory(id)}><span>{t(zh,en)}</span><b>{formatSize(items.filter(x=>id==='all'||x.cat===id).reduce((a,i)=>a+i.bytes,0))}</b></button>)}
     </aside>
     <div className="cleanup-items">
       <div className="ranking-head"><span>{t('具体项目与路径','Item and path')}</span><span>{t('等级 / 占用大小','Safety / size')}</span></div>
       {visible.map(i=><label key={i.id} className={'cleanup-row '+(!i.safe?'blocked':'')}><input type="checkbox" checked={checked.includes(i.id)} disabled={!i.safe} onChange={()=>toggle(i.id)}/><span><b>{i.name}</b><small>{i.path}</small></span><span className="safe-tag">{i.safe?t('安全可清','Safe'):t('仅预览','Protected')}</span><b>{formatSize(i.bytes)}</b></label>)}
       {visible.length===0&&<div className="pane-empty">{t('演示列表已清理','Sample list is clean')}</div>}
     </div>
   </div>
   <div className="native-footer">{t('真实操作需由 Mac App 确认；这里不会清理任何本地数据。','Real cleanup requires the Mac app. This demo never removes local data.')}</div>
 </div>
}
function Sparkline({color='#1d8aff',seed=0}){
 const y=[16,18,15,24,20,17,28,22,25,19,29,21].map((v,i)=>30-v*.65+Math.sin(i+seed)*2.2)
 const points=y.map((v,i)=>i*10+','+v).join(' ')
 return <svg className="spark" viewBox="0 0 110 32" preserveAspectRatio="none"><path d={'M0 32 L'+y.map((v,i)=>i*10+' '+v).join(' L')+' L110 32Z'} fill={color} opacity=".18"/><polyline points={points} fill="none" stroke={color} strokeWidth="1.9" vectorEffect="non-scaling-stroke"/></svg>
}
function StatusPanel({t,notify}){
 const [tab,setTab]=useState('process'),[sort,setSort]=useState('cpu'),[desc,setDesc]=useState(true),[tick,setTick]=useState(0)
 const metrics=[
  {title:t('健康度','Health'),Icon:Sun,num:t('91 优秀','91 Excellent'),meta:'M4 Pro · macOS 27.3.1',foot:t('CPU 负载中等 · 已运行 4天 2小时','Moderate load · Uptime 4d 2h'),color:'green'},
  {title:'CPU',Icon:Cpu,num:(68+tick%9)+'%',meta:'88°C',foot:t('14 核 · 用户 49% · 负载 13.49','14 cores · User 49% · Load 13.49'),kind:'cores',color:'amber'},
  {title:'GPU',Icon:Monitor,num:(92+tick%7)+'%',meta:'78°C',foot:t('高负载','High load'),kind:'spark'},
  {title:t('内存','Memory'),Icon:MemoryStick,num:'70%',meta:t('压力正常','Normal'),metaTone:'green',foot:'33.74 GB / 48 GB · Swap 15.01 GB',kind:'spark'},
  {title:t('电池','Battery'),Icon:BatteryFull,num:'100% ⚡ · 0.4W',meta:t('健康 97%','Health 97%'),foot:t('循环 36 次 · 已接电 · 整机 91.5W','36 cycles · Plugged in · 91.5W'),kind:'bar',percent:100,color:'green'},
  {title:t('磁盘与健康','Disk & Health'),Icon:HardDrive,num:'154.64 GB',meta:t('健康 94% · 994.66 GB','Health 94% · 994.66 GB'),metaTone:'green',foot:t('27°C · 读 6.9 MB/s · 写 1.9 MB/s','27°C · R 6.9 MB/s · W 1.9 MB/s'),kind:'bar',percent:84,barTone:'amber'},
  {title:t('网络','Network'),Icon:Wifi,num:'↓ 110.7 KB/s',meta:'Wi-Fi',foot:t('上传 4.6 MB/s','Up 4.6 MB/s'),kind:'spark'},
  {title:t('风扇与散热','Fan & Cooling'),Icon:Activity,num:(3120+tick*18)+' RPM',meta:t('智能控温 · 88°C','Smart · 88°C'),metaTone:'accent',foot:t('目标转速 3254 RPM · 助手就绪','Target 3254 RPM · Helper ready')},
 ]
 const sorted=[...processData].sort((a,b)=>{const d=sort==='name'?a.name.localeCompare(b.name):a[sort]-b[sort];return desc?-d:d})
 const sortBy=k=>{setSort(k);setDesc(x=>sort===k?!x:true)}
 return <div className="native-page status-page">
   <div className="status-grid">
     {metrics.map((m,i)=><div className="status-card" key={i} onClick={()=>{if([4,5,7].includes(i))notify(t('此处仅展示示例硬件状态','Sample hardware status only'))}}>
       <header><m.Icon size={14}/><b>{m.title}</b><span className={m.metaTone||''}>{m.meta}</span></header>
       <strong className={'status-value '+(m.color||'')}>{m.num}</strong>
       {m.kind==='cores'?<div className="cpu-cores amber">{Array.from({length:14},(_,j)=><i key={j} style={{'--load':((j*19+tick*7)%45+52)+'%'}}/>)}</div>:m.kind==='spark'?<Sparkline seed={tick+i}/>:m.kind==='bar'?<div className={'mini-progress '+(m.barTone||m.color||'')}><i style={{width:m.percent+'%'}}/></div>:<div className="card-gap"/>}
       <small>{m.foot}</small>
     </div>)}
   </div>
   <div className="status-process">
     <div className="native-tabs">
       <div className="segmented">{[['process','进程列表','Processes'],['ports','监听端口','Ports'],['dev','开发负载','Dev load']].map(([id,zh,en])=><button className={tab===id?'chosen':''} key={id} onClick={()=>setTab(id)}>{t(zh,en)}</button>)}</div>
       <span className="muted">(160/160)</span>
       <span className="grow"/>
       <button className="native-btn tiny" onClick={()=>setTick(x=>x+1)}><Activity size={12}/>{t('活动监视器','Activity Monitor')}</button>
     </div>
     {tab==='process'?<div className="process-table">
       <header>{[['name','进程名称','Process'],['mem','内存','Memory'],['cpu','% CPU','% CPU'],['pid','PID','PID']].map(([id,zh,en])=><button key={id} onClick={()=>sortBy(id)}>{t(zh,en)}{sort===id&&(desc?' ↓':' ↑')}</button>)}</header>
       {sorted.map(p=><div key={p.pid}><span><FileGlyph file={{type:'text',name:p.name}}/>{p.name}</span><span>{p.mem} MB</span><span className={p.cpu>=20?'cpu-hot':''}>{p.cpu.toFixed(1)}%</span><span>{p.pid}</span></div>)}
     </div>:tab==='ports'?<div className="process-table alt"><header><span>{t('端口','Port')}</span><span>{t('进程','Process')}</span><span>{t('协议','Protocol')}</span></header>{[['3000','Demo server','TCP'],['5432','Sample database','TCP'],['8080','Preview','TCP']].map(r=><div key={r[0]}>{r.map(x=><span key={x}>{x}</span>)}</div>)}</div>:<div className="dev-load">{['Xcode','Codex','Terminal'].map((name,i)=><div key={name}><Terminal size={15}/><b>{name}</b><Sparkline seed={i}/><small>{[11.2,4.8,1.6][i]}%</small></div>)}</div>}
   </div>
 </div>
}
function AgentPanel({t,notify}){
 const [tab,setTab]=useState('skills'),[query,setQuery]=useState(''),[provider,setProvider]=useState('all'),[selected,setSelected]=useState(null)
 const tabs=[['prompts','历史输入','Prompts'],['skills','Skills','Skills'],['rules','指令','Rules'],['mcp','MCP','MCP'],['artifacts','Artifacts','Artifacts']]
 const items=agentData[tab].filter(x=>(provider==='all'||x.provider===provider)&&(x.name+' '+x.detail).toLowerCase().includes(query.toLowerCase()))
 const item=items.find(x=>x.name===selected)||items[0]
 return <div className="native-page agent-page"><div className="native-page-head"><strong>Agent Hub</strong><span className="grow"/><span className="muted">{t('只读示例 · 不访问配置','Read-only demo · no local configs')}</span></div><div className="agent-overview"><span className="status-dot"/><b>{t('Agent 配置概览','Agent config overview')}</b><span>{t('独立和统一配置均有效','Independent and linked configs are valid')}</span><div className="mini-progress"><i style={{width:'60%'}}/></div></div>
 <div className="native-tabs"><div className="segmented">{tabs.map(([id,zh,en])=><button key={id} className={tab===id?'chosen':''} onClick={()=>{setTab(id);setSelected(null)}}>{t(zh,en)}</button>)}</div><span className="grow"/><select aria-label={t('Agent 筛选','Agent filter')} value={provider} onChange={e=>setProvider(e.target.value)}>{['all','Claude','Codex','Cursor','Gemini','Antigravity'].map(x=><option key={x} value={x}>{x==='all'?t('全部 Agent','All agents'):x}</option>)}</select><div className="small-search"><Search size={14}/><input value={query} onChange={e=>setQuery(e.target.value)} placeholder={t('搜索','Search')}/></div></div>
 <div className="agent-split"><div className="agent-list"><div className="ranking-head"><span>{t('项目','Item')}</span><span>Agent</span></div>{items.map(x=><button key={x.name} className={item===x?'selected':''} onClick={()=>setSelected(x.name)}><FileGlyph file={{name:x.name,type:'text'}}/><span><b>{x.name}</b><small>{x.detail}</small></span><span className="agent-badge">{x.provider}</span></button>)}{!items.length&&<div className="pane-empty">{t('没有匹配项目','No matches')}</div>}</div><div className="agent-detail">{item?<><div className="native-page-head"><strong>{item.name}</strong><span className="grow"/><button className="native-btn" onClick={()=>notify(t('示例内容已选中','Sample content selected'))}>{t('查看','View')}</button></div><pre>{item.content}</pre></>:<div className="pane-empty">{t('请选择项目','Select an item')}</div>}</div></div></div>
}
export function MacAppArtwork({id}){
  if(id==='finder')return <img src="/assets/finderx-icon.png" alt=""/>
  if(id==='chrome')return <svg viewBox="0 0 44 44" width="40" height="40" aria-hidden="true"><rect width="44" height="44" rx="10" fill="#f8fafc"/><circle cx="22" cy="22" r="14" fill="#ef4444"/><path d="M22 22 L36 22 A14 14 0 0 1 15 34.1 Z" fill="#facc15"/><path d="M22 22 L15 34.1 A14 14 0 0 1 10 15 Z" fill="#22c55e"/><circle cx="22" cy="22" r="6.8" fill="#ffffff"/><circle cx="22" cy="22" r="5.2" fill="#2563eb"/></svg>
  if(id==='chatgpt')return <svg viewBox="0 0 44 44" width="40" height="40" aria-hidden="true"><rect width="44" height="44" rx="10" fill="#ffffff"/><g stroke="#18181b" strokeWidth="2.1" fill="none" transform="translate(22 22)">{[0,60,120,180,240,300].map(a=><rect key={a} x="-4.5" y="-11" width="9" height="14" rx="4.5" transform={`rotate(${a})`}/>)}</g></svg>
  if(id==='claude')return <svg viewBox="0 0 44 44" width="40" height="40" aria-hidden="true"><rect width="44" height="44" rx="10" fill="#d97757"/><g stroke="#fff8f1" strokeWidth="2.4" strokeLinecap="round" transform="translate(22 22)">{[0,36,72,108,144,180,216,252,288,324].map(a=><line key={a} x1="0" y1="-3" x2="0" y2="-12" transform={`rotate(${a})`}/>)}</g></svg>
  if(id==='vscode')return <svg viewBox="0 0 44 44" width="40" height="40" aria-hidden="true"><rect width="44" height="44" rx="10" fill="#f8fafc"/><path d="M31 10 L35 12.2 V31.8 L31 34 L16.5 22 Z" fill="#007acc"/><path d="M12 16 L31 30.5 V34 L9.5 18.2 Z" fill="#0098ff"/><path d="M12 28 L31 13.5 V10 L9.5 25.8 Z" fill="#38bdf8"/></svg>
  if(id==='terminal')return <svg viewBox="0 0 44 44" width="40" height="40" aria-hidden="true"><defs><linearGradient id="tmBezel" x1="0" y1="0" x2="0" y2="1"><stop offset="0%" stopColor="#4b5260"/><stop offset="100%" stopColor="#1e222a"/></linearGradient></defs><rect width="44" height="44" rx="10" fill="url(#tmBezel)"/><rect x="2" y="2" width="40" height="40" rx="8.5" fill="#13161c"/><path d="M11 16.5 L17.5 21.5 L11 26.5" stroke="#e9f2ff" strokeWidth="2.5" strokeLinecap="round" strokeLinejoin="round" fill="none"/><line x1="20.5" y1="26.5" x2="29.5" y2="26.5" stroke="#34d399" strokeWidth="2.4" strokeLinecap="round"/></svg>
  if(id==='notes')return <svg viewBox="0 0 44 44" width="40" height="40" aria-hidden="true"><rect width="44" height="44" rx="10" fill="#f9fafb"/><path d="M0 10 Q0 0 10 0 H34 Q44 0 44 10 V13.5 H0 Z" fill="#facc15"/><line x1="6" y1="21" x2="38" y2="21" stroke="#e2e8f0" strokeWidth="1.2"/><line x1="6" y1="28.5" x2="38" y2="28.5" stroke="#e2e8f0" strokeWidth="1.2"/><line x1="6" y1="36" x2="38" y2="36" stroke="#e2e8f0" strokeWidth="1.2"/></svg>
  if(id==='photos')return <svg viewBox="0 0 44 44" width="40" height="40" aria-hidden="true"><rect width="44" height="44" rx="10" fill="#ffffff"/><g transform="translate(22 22)">{[[0,'#ff6b35'],[45,'#ffb800'],[90,'#69c932'],[135,'#15b8a6'],[180,'#2a8cff'],[225,'#6b63f5'],[270,'#b855e8'],[315,'#ff3b6b']].map(([deg,col])=><ellipse key={deg} cx="0" cy="-7.8" rx="4.2" ry="7.4" fill={col} opacity=".85" transform={`rotate(${deg})`}/>)}</g></svg>
  if(id==='settings')return <svg viewBox="0 0 44 44" width="40" height="40" aria-hidden="true"><rect width="44" height="44" rx="10" fill="#8b94a3"/><g transform="translate(22 22)">{[0,30,60,90,120,150,180,210,240,270,300,330].map(a=><rect key={a} x="-1.9" y="-14.5" width="3.8" height="5.2" rx="1.2" fill="#e2e8f0" transform={`rotate(${a})`}/>)}<circle r="11" fill="#cbd5e1" stroke="#525b68" strokeWidth="1.2"/><circle r="6" fill="#475569"/><circle r="3" fill="#e2e8f0"/></g></svg>
  if(id==='downloads')return <svg viewBox="0 0 44 44" width="40" height="40" aria-hidden="true"><rect x="6" y="7" width="32" height="30" rx="5" fill="#93c5fd"/><rect x="9" y="11" width="26" height="24" rx="3" fill="#f8fafc"/><path d="M22 16 V28 M17 23 L22 28 L27 23" stroke="#2563eb" strokeWidth="2.4" strokeLinecap="round" strokeLinejoin="round" fill="none"/></svg>
  return <svg viewBox="0 0 44 44" width="40" height="40" aria-hidden="true"><path d="M11 11 L13.8 36 Q14.2 39 17.5 39 H26.5 Q29.8 39 30.2 36 L33 11 Z" fill="#4b5563" stroke="#9ca3af" strokeWidth="1"/><ellipse cx="22" cy="11" rx="11.5" ry="2.8" fill="#6b7280" stroke="#9ca3af" strokeWidth="1"/></svg>
}
function DockIcon({id,name,t,active,remote,badge,onClick}){
 return <button className="dock-button" aria-label={name} title={name+(remote?' · '+t('另一桌面','Other desktop'):'')} onClick={onClick}><span className={'dock-app '+id}><MacAppArtwork id={id}/>{badge&&<em className="dock-badge">{badge}</em>}</span><i className={active?'running':remote?'remote':''}/></button>
}
export function Rings(){
 return <svg viewBox="0 0 42 42" width="34" height="34" aria-hidden="true">{[[16,'#3489ff',.72],[11,'#34d399',.56],[6,'#a3e635',.38]].map(([r,c,p])=><g key={r}><circle cx="21" cy="21" r={r} stroke={c} strokeOpacity=".22" strokeWidth="3.2" fill="none"/><circle cx="21" cy="21" r={r} stroke={c} strokeWidth="3.2" strokeLinecap="round" fill="none" strokeDasharray={(2*Math.PI*r*p)+' '+(2*Math.PI*r)} transform="rotate(-90 21 21)"/></g>)}</svg>
}
function DesktopDock({t,desk,locations,active,onApp,onStatus,musicPlaying,setMusicPlaying}){
 const apps=[
  ['finder','Finder X'],
  ['settings',t('设置','Settings')],
  ['chrome','Chrome'],
  ['notes',t('备忘录','Notes')],
  ['chatgpt','ChatGPT','1'],
  ['claude','Claude'],
  ['vscode','VS Code'],
  ['terminal',t('终端','Terminal')],
 ]
 return <NativeGlass className="spatial-dock" aria-label="Spatial Dock"><div className="dock-rail">
   {apps.map(([id,name,badge])=><DockIcon key={id} id={id} name={name} badge={badge} active={id==='finder'||locations[id]===desk||['chrome','chatgpt','claude','vscode'].includes(id)} remote={locations[id]&&locations[id]!==desk} t={t} onClick={()=>onApp(id==='chrome'||id==='chatgpt'||id==='claude'||id==='vscode'?'notes':id)}/>)}
   <span className="dock-divider"/>
   <button className="dock-music" aria-label={musicPlaying?t('暂停示例播放状态','Pause sample playback state'):t('继续示例播放状态','Resume sample playback state')} onClick={()=>setMusicPlaying(x=>!x)} title={t('音乐即时展示 · 仅模拟状态，无音频','Now Playing · visual sample, no audio')}>
     <span className={'vinyl mint '+(musicPlaying?'playing':'')}><i/></span>
     <span className="dock-track">
       <strong>Radio (Dum-Du…</strong>
       <small><span className={'eq-bars '+(musicPlaying?'on':'')}><i/><i/><i/><i/></span>{musicPlaying?t('正在播放','Playing'):t('已暂停','Paused')}</small>
     </span>
     <span className="dock-play-circle">{musicPlaying?<Pause size={10} fill="currentColor"/>:<Play size={10} fill="currentColor"/>}</span>
   </button>
   <button className="dock-ring" title={t('系统状态','System status')} aria-label={t('打开系统状态','Open system status')} onClick={onStatus}><Rings/></button>
   <span className="dock-divider"/>
   <DockIcon id="downloads" name={t('下载','Downloads')} t={t} onClick={()=>onApp('finder')}/>
   <DockIcon id="trash" name={t('废纸篓','Trash')} t={t} onClick={()=>onApp('trash')}/>
 </div></NativeGlass>
}
function AppSample({app,t,desk,onClose}){
 const names={terminal:t('终端','Terminal'),notes:t('备忘录','Notes'),photos:t('照片','Photos'),settings:t('设置','Settings')}
 return <section className={'sample-app glass-dialog '+app} data-testid="sample-app" role="dialog" aria-label={names[app]}><div className="dialog-head"><button className="traffic traffic-red" aria-label={t('关闭示例窗口','Close sample window')} onClick={onClose}/><span className="traffic traffic-yellow"/><span className="traffic traffic-green"/><strong>{names[app]}</strong><span className="grow"/><small>{t('桌面','Desktop')} {desk}</small></div>{app==='terminal'?<pre className="demo-terminal">Last login: 09:41{'\n'}<span>finderx-demo</span> ~ % <span>pwd</span>{'\n/Users/demo/Projects/Studio\n\n'}<span>finderx-demo</span> ~ % <span className="terminal-cursor">▌</span>{'\n\n'}{t('此窗口仅为浏览器模拟，不执行命令。','This window is simulated. No commands are executed.')}</pre>:app==='photos'?<div className="sample-photos"><Artwork variant="mountain"/><Artwork variant="ocean"/><Artwork variant="dunes"/></div>:<div className="sample-note"><h3>{names[app]}</h3><p>{t('这是一个示例窗口，用于展示跨桌面 Dock 的交互。','A sample window demonstrating cross-desktop Dock interactions.')}</p><p>{t('没有调用本地应用或系统权限。','No local apps or system permissions are accessed.')}</p></div>}</section>
}
const DESKTOP_SEEDS=[
 {id:'desk-quote',nameZh:'Website quote.pdf',nameEn:'Website quote.pdf',type:'pdf',bytes:1420000,modified:'Today',kind:'pdf',content:'Finder X Pro — Studio Design Quote\nTotal: $0 (Open Source · Apache-2.0)\nIncludes 4-pane workspace, Spatial Dock, Liquid Glass tiling bridge.'},
 {id:'desk-shot',nameZh:'产品截图.png',nameEn:'Product shot.png',type:'image',bytes:3240000,modified:'Today',kind:'image',visual:'mountain'},
 {id:'desk-pack',nameZh:'发布素材.zip',nameEn:'Release assets.zip',type:'archive',bytes:28600000,modified:'Today',kind:'archive',entries:[{name:'FinderX-2.5-arm64.dmg',kind:'file',size:'18.4 MB'},{name:'wallpapers/',kind:'dir',size:'4.2 MB'},{name:'CHANGELOG.md',kind:'md',size:'14 KB'}]},
]
const defaultNotesList=(t)=>[
 {id:'n1',done:true,text:t('恢复液态玻璃高通透度与 1px 顶部高光','Restore Liquid Glass translucency & 1px top rim')},
 {id:'n2',done:true,text:t('支持窗口拖拽移动、边缘缩放与红绿灯最小化','Enable titlebar drag, edge resize & traffic-light minimize')},
 {id:'n3',done:false,text:t('将桌面 Website quote.pdf 拖入 Finder X 分区','Drag Website quote.pdf from desktop into a Finder X pane')},
 {id:'n4',done:false,text:t('拖动双窗中间的液态玻璃胶囊桥实时调节分屏比例','Drag the Liquid Glass capsule bridge to resize tiled windows')},
]
const defaultTermLines=[
 {cls:'cmd',text:'yhy@Mac-mini FinderX % swift build -c release'},
 {cls:'dim',text:'[14/14] Linking FinderX (arm64-apple-macosx26.0)'},
 {cls:'ok',text:'Build complete! (1.84s) · 0 errors, 0 warnings'},
 {cls:'cmd',text:'yhy@Mac-mini FinderX % finderx --bridge-status'},
 {cls:'ok',text:'✓ Liquid Glass Window-Tiling Bridge active (2 windows linked)'},
]
const paneDefaults=()=>['studio','delivery','design','references'].map(folder=>({folder,back:[],forward:[],view:'list'}))
export default function Demo({language,feature,setFeature,theme,setTheme}){
 const t=(zh,en)=>language==='en'?en:zh
 const [files,setFiles]=useState(cloneFiles),[panes,setPanes]=useState(paneDefaults),[layout,setLayout]=useState(4),[active,setActive]=useState(0),[selected,setSelected]=useState('brand')
 const [fileTags,setFileTags]=useState({brand:['#007aff']})
 const [brightness,setBrightness]=useState(100),[ccOpen,setCcOpen]=useState(false),[brightnessHud,setBrightnessHud]=useState(false)
 const [clock,setClock]=useState(()=>{const d=new Date();return String(d.getHours()).padStart(2,'0')+':'+String(d.getMinutes()).padStart(2,'0')})
 const hudTimer=useRef(null)
 useEffect(()=>{const id=setInterval(()=>{const d=new Date();setClock(String(d.getHours()).padStart(2,'0')+':'+String(d.getMinutes()).padStart(2,'0'))},30000);return ()=>{clearInterval(id);clearTimeout(hudTimer.current)}},[])
 const updateBrightness=val=>{const next=Math.max(35,Math.min(100,Number(val)));setBrightness(next);setBrightnessHud(true);clearTimeout(hudTimer.current);hudTimer.current=setTimeout(()=>setBrightnessHud(false),1500)}
 const cycleBrightness=()=>{const steps=[100,74,48];const next=steps[(steps.indexOf(brightness)+1)%steps.length]||74;updateBrightness(next)}
 const [hoveredTag,setHoveredTag]=useState(null)
 const [sidebar,setSidebar]=useState(true),[inspector,setInspector]=useState(false),[preview,setPreview]=useState(null),[shelf,setShelf]=useState([{id:'notes',pinned:false}]),[paused,setPaused]=useState(false)
 const [clips,setClips]=useState(clipItems),[stars,setStars]=useState([]),[internalClipboard,setInternalClipboard]=useState(null),[diffRows,setDiffRows]=useState(diffInitial.map(r=>({...r})))
 const [door,setDoor]=useState(null),[inputValue,setInputValue]=useState(''),[toast,setToast]=useState(''),[appMenu,setAppMenu]=useState(null),[context,setContext]=useState(null),[spotSeed,setSpotSeed]=useState('')
 const [desk,setDesk]=useState(1),[locations,setLocations]=useState({terminal:2,notes:1,photos:2,settings:1}),[sampleApp,setSampleApp]=useState(null),[windowVisible,setWindowVisible]=useState(true),[maximized,setMaximized]=useState(false),[musicPlaying,setMusicPlaying]=useState(true)
 const history=useRef([]),toastTimer=useRef(null),stage=useRef(null)
 const [winRect,setWinRect]=useState(null)
 const [winMinimized,setWinMinimized]=useState(false)
 const [winInteracting,setWinInteracting]=useState(false)
 const [focusedWin,setFocusedWin]=useState('finder')
 const [desktopPos,setDesktopPos]=useState({})
 const [dragDesktop,setDragDesktop]=useState(null)
 const [companion,setCompanion]=useState({open:false,minimized:false,app:'notes',x:540,y:44,w:420,h:460})
 const [notesDone,setNotesDone]=useState({n1:true,n2:true,n3:false,n4:false})
 const [noteDraft,setNoteDraft]=useState('')
 const [termLines,setTermLines]=useState(defaultTermLines)
 const [tilingDrag,setTilingDrag]=useState(null)
 const getStageBox=()=>{const r=stage.current?.getBoundingClientRect();return {w:r?.width||1120,h:r?.height||640}}
 const getFinderRect=()=>{if(winRect)return winRect;const {w,h}=getStageBox();return {x:20,y:38,w:Math.max(460,w-136),h:Math.max(340,h-96)}}
 const openCompanion=app=>{const {w,h}=getStageBox();setFocusedWin('companion');setCompanion(prev=>{if(prev.open&&prev.app===app&&!prev.minimized)return prev;const cw=Math.min(440,Math.max(300,Math.round(w*0.36)));const ch=Math.min(480,Math.max(320,h-124));return {open:true,minimized:false,app,x:prev.open?prev.x:Math.max(24,w-cw-22),y:prev.open?prev.y:48,w:prev.open?prev.w:cw,h:prev.open?prev.h:ch}})}
 const tileWindows=appName=>{const {w,h}=getStageBox();if(w<860){notify(t('请在大屏视图下体验并排分屏','Use desktop viewport to try side-by-side tiling'));return}const padX=16,topY=36,botPad=58,gap=12,usableW=w-padX*2,winH=Math.max(340,h-topY-botPad),leftW=Math.max(460,Math.round((usableW-gap)*0.58)),rightW=Math.max(280,usableW-gap-leftW),finalLeftW=usableW-gap-rightW;setMaximized(false);setWindowVisible(true);setWinMinimized(false);setWinRect({x:padX,y:topY,w:finalLeftW,h:winH});setCompanion(prev=>({open:true,minimized:false,app:appName||(prev.open?prev.app:'notes'),x:padX+finalLeftW+gap,y:topY,w:rightW,h:winH}));setFocusedWin('finder');notify(t('已并排分屏 · 拖动中间液态玻璃胶囊可联动调宽（双击均分）','Tiled side-by-side · Drag the Liquid Glass capsule to resize both (double-click 50/50)'))}
 const startWindowDrag=(which,e)=>{if(e.button!==0)return;if(e.target.closest('button,input,select,textarea,.toolbar-group,.traffic-lights,.companion-switch-tabs'))return;if(which==='finder'&&maximized)return;e.preventDefault();setFocusedWin(which);const {w:sw,h:sh}=getStageBox();const base=which==='finder'?getFinderRect():{x:companion.x,y:companion.y,w:companion.w,h:companion.h};const sx=e.clientX,sy=e.clientY;setWinInteracting(true);const onMove=ev=>{const nx=Math.max(4,Math.min(sw-Math.min(base.w,160),base.x+(ev.clientX-sx)));const ny=Math.max(28,Math.min(sh-110,base.y+(ev.clientY-sy)));const next={...base,x:Math.round(nx),y:Math.round(ny)};if(which==='finder')setWinRect(next);else setCompanion(p=>({...p,x:next.x,y:next.y}))};const onUp=()=>{setWinInteracting(false);window.removeEventListener('pointermove',onMove);window.removeEventListener('pointerup',onUp)};window.addEventListener('pointermove',onMove);window.addEventListener('pointerup',onUp)}
 const startWindowResize=(which,dir,e)=>{if(e.button!==0)return;if(which==='finder'&&maximized)return;e.preventDefault();e.stopPropagation();setFocusedWin(which);const {w:sw,h:sh}=getStageBox();const base=which==='finder'?getFinderRect():{x:companion.x,y:companion.y,w:companion.w,h:companion.h};const minW=which==='finder'?460:280,minH=which==='finder'?320:260,sx=e.clientX,sy=e.clientY;setWinInteracting(true);const onMove=ev=>{const dx=ev.clientX-sx,dy=ev.clientY-sy;let {x,y,w,h}=base;if(dir.includes('e'))w=Math.max(minW,Math.min(sw-x-6,base.w+dx));if(dir.includes('w')){const maxDx=base.w-minW;const cdx=Math.max(6-base.x,Math.min(maxDx,dx));x=base.x+cdx;w=base.w-cdx}if(dir.includes('s'))h=Math.max(minH,Math.min(sh-y-54,base.h+dy));const next={x:Math.round(x),y:Math.round(y),w:Math.round(w),h:Math.round(h)};if(which==='finder')setWinRect(next);else setCompanion(p=>({...p,...next}))};const onUp=()=>{setWinInteracting(false);window.removeEventListener('pointermove',onMove);window.removeEventListener('pointerup',onUp)};window.addEventListener('pointermove',onMove);window.addEventListener('pointerup',onUp)}
 const visibleDesktopIcons=DESKTOP_SEEDS.filter(d=>!files.some(f=>f.id===d.id))
 const startDesktopIconDrag=(seed,idx,e)=>{if(e.button!==0)return;e.preventDefault();e.stopPropagation();const rect=stage.current?.getBoundingClientRect();if(!rect)return;const cur=desktopPos[seed.id]||{x:Math.max(12,rect.width-98),y:14+idx*94};const sx=e.clientX,sy=e.clientY;let lastPane=null;const clearDrops=()=>stage.current?.querySelectorAll('.pane.drop-target').forEach(el=>el.classList.remove('drop-target'));setDragDesktop({id:seed.id,x:cur.x,y:cur.y});const onMove=ev=>{const nx=Math.max(8,Math.min(rect.width-88,cur.x+(ev.clientX-sx)));const ny=Math.max(6,Math.min(rect.height-154,cur.y+(ev.clientY-sy)));setDragDesktop({id:seed.id,x:Math.round(nx),y:Math.round(ny)});clearDrops();const els=document.elementsFromPoint(ev.clientX,ev.clientY);const paneEl=els.find(el=>el.matches&&el.matches('[data-testid^="pane-"]'));if(paneEl){paneEl.classList.add('drop-target');lastPane=Number(paneEl.getAttribute('data-testid').replace('pane-',''))}else lastPane=null};const onUp=ev=>{clearDrops();const nx=Math.max(8,Math.min(rect.width-88,cur.x+(ev.clientX-sx)));const ny=Math.max(6,Math.min(rect.height-154,cur.y+(ev.clientY-sy)));setDragDesktop(null);if(lastPane!==null&&!Number.isNaN(lastPane)&&panes[lastPane]){const targetFolder=panes[lastPane].folder;const fileName=language==='en'?seed.nameEn:seed.nameZh;const newFile={id:seed.id,parent:targetFolder,name:fileName,type:seed.type,bytes:seed.bytes,modified:seed.modified,visual:seed.visual,content:seed.content,entries:seed.entries};apply([...files,newFile]);setActive(lastPane);setSelected(seed.id);notify(t('已从桌面移入 ','Moved from Desktop → ')+(files.find(f=>f.id===targetFolder)?.name||targetFolder)+' · '+fileName)}else{setDesktopPos(p=>({...p,[seed.id]:{x:Math.round(nx),y:Math.round(ny)}}))}window.removeEventListener('pointermove',onMove);window.removeEventListener('pointerup',onUp)};window.addEventListener('pointermove',onMove);window.addEventListener('pointerup',onUp)}
 const tilingSeam=(()=>{if(!windowVisible||winMinimized||maximized||!companion.open||companion.minimized)return null;const f=winRect||null;if(!f)return null;const c={x:companion.x,y:companion.y,w:companion.w,h:companion.h};const overlapY=Math.min(f.y+f.h,c.y+c.h)-Math.max(f.y,c.y);if(overlapY<Math.min(f.h,c.h)*0.55)return null;const fLeft=f.x<=c.x;const L=fLeft?f:c,R=fLeft?c:f;const gap=R.x-(L.x+L.w);if(gap<-12||gap>44)return null;const total=L.w+R.w;const leftPct=Math.round((L.w/total)*100);return {leftKey:fLeft?'finder':'companion',rightKey:fLeft?'companion':'finder',L,R,gap:Math.max(8,gap),x:L.x+L.w+gap/2,y:Math.max(L.y,R.y),h:overlapY,leftPct,rightPct:100-leftPct}})()
 const startBridgeDrag=e=>{if(!tilingSeam||e.button!==0)return;e.preventDefault();e.stopPropagation();const seam=tilingSeam,startX=e.clientX,totalInner=seam.L.w+seam.R.w,minL=seam.leftKey==='finder'?440:270,minR=seam.rightKey==='finder'?440:270;setWinInteracting(true);setTilingDrag({leftPct:seam.leftPct,rightPct:seam.rightPct,snapped:seam.leftPct===50});const onMove=ev=>{const dx=ev.clientX-startX;let nextLW=Math.max(minL,Math.min(totalInner-minR,seam.L.w+dx));let pct=Math.round((nextLW/totalInner)*100);let snapped=false;if(Math.abs(pct-50)<=2&&totalInner/2>=minL&&totalInner/2>=minR){nextLW=Math.round(totalInner/2);pct=50;snapped=true}const nextRW=totalInner-nextLW;const nextRX=seam.L.x+nextLW+seam.gap;if(seam.leftKey==='finder'){setWinRect(p=>({...(p||seam.L),w:Math.round(nextLW)}));setCompanion(p=>({...p,x:Math.round(nextRX),w:Math.round(nextRW)}))}else{setCompanion(p=>({...p,w:Math.round(nextLW)}));setWinRect(p=>({...(p||seam.R),x:Math.round(nextRX),w:Math.round(nextRW)}))}setTilingDrag({leftPct:pct,rightPct:100-pct,snapped})};const onUp=()=>{setWinInteracting(false);setTilingDrag(null);window.removeEventListener('pointermove',onMove);window.removeEventListener('pointerup',onUp)};window.addEventListener('pointermove',onMove);window.addEventListener('pointerup',onUp)}
 const equalizeBridge=()=>{if(!tilingSeam)return;const seam=tilingSeam,totalInner=seam.L.w+seam.R.w,minL=seam.leftKey==='finder'?440:270,minR=seam.rightKey==='finder'?440:270,half=Math.max(minL,Math.min(totalInner-minR,Math.round(totalInner/2))),rightW=totalInner-half,rightX=seam.L.x+half+seam.gap;if(seam.leftKey==='finder'){setWinRect(p=>({...(p||seam.L),w:half}));setCompanion(p=>({...p,x:rightX,w:rightW}))}else{setCompanion(p=>({...p,w:half}));setWinRect(p=>({...(p||seam.R),x:rightX,w:rightW}))}notify(t('已均分双窗比例 50% · 50%','Equalized windows 50% · 50%'))}
 useEffect(()=>()=>clearTimeout(toastTimer.current),[])
 useEffect(()=>{setWindowVisible(true);setContext(null);setAppMenu(null);if(feature!=='dock')setSampleApp(null);if(feature!=='spotlight')setSpotSeed('')},[feature])
 useEffect(()=>{
   const onQuickTry=e=>{
     const act=e.detail
     setWindowVisible(true)
     if(act==='context'){
       setFeature('workspace');setActive(0);setSelected('brand');setPreview(null)
       const target=files.find(f=>f.id==='brand')||files[0]
       const rect=stage.current?.getBoundingClientRect()
       const x=rect?Math.max(196,Math.min(rect.width-264,300)):260
       const y=rect?Math.max(76,Math.min(rect.height-440,124)):110
       setContext({file:target,x,y})
     }else if(act==='quicklook'){
       setFeature('workspace');setContext(null);setActive(0)
       const md=files.find(f=>f.id==='readme')||files.find(f=>f.id==='brand')
       if(md){setSelected(md.id);setPreview(md)}
     }else if(act==='spotlight'){
       setContext(null);setPreview(null);setSpotSeed('1024*24');setFeature('spotlight')
     }else if(act==='dock'){
       setContext(null);setPreview(null);setFeature('dock')
     }
   }
   window.addEventListener('fx:quick-try',onQuickTry)
   return()=>window.removeEventListener('fx:quick-try',onQuickTry)
 },[files])
 const selectedFile=files.find(f=>f.id===selected),activeFolder=panes[active]?.folder||'studio'
 const notify=message=>{setToast(message);clearTimeout(toastTimer.current);toastTimer.current=setTimeout(()=>setToast(''),2400)}
 const apply=next=>{history.current.push(files);if(history.current.length>30)history.current.shift();setFiles(next)}
 const undo=()=>{if(history.current.length){setFiles(history.current.pop());setSelected(null);notify(t('已撤销演示操作','Demo action undone'))}else notify(t('没有可撤销的操作','Nothing to undo'))}
 const navigate=(idx,folder)=>{if(!files.some(f=>f.id===folder&&f.type==='folder'))return;setPanes(p=>p.map((a,i)=>i===idx&&a.folder!==folder?{...a,folder,back:[...a.back,a.folder],forward:[]}:a));setActive(idx);setSelected(null)}
 const back=(idx,dir)=>{setPanes(p=>p.map((a,i)=>{if(i!==idx||!a[dir].length)return a;const from=a[dir].at(-1),other=dir==='back'?'forward':'back';return {...a,folder:from,[dir]:a[dir].slice(0,-1),[other]:[...a[other],a.folder]}}));setSelected(null)}
 const changeLayout=n=>{setLayout(n);setActive(a=>Math.min(n-1,a));setAppMenu(null)}
 const select=(idx,id)=>{setActive(idx);setSelected(id);setContext(null)}
 const open=(idx,file)=>{if(file.type==='folder')navigate(idx,file.id);else setPreview(file)}
 const locate=file=>{setFeature('workspace');navigate(active,file.type==='folder'?file.id:file.parent);setSelected(file.type==='folder'?null:file.id);setPreview(null)}
 const move=(id,target)=>{const f=files.find(x=>x.id===id);if(!f||['home','trash'].includes(id)||f.parent===target||!moveAllowed(files,id,target)){notify(t('无法移动到此位置','Cannot move to this location'));return}
   if(files.some(x=>x.parent===target&&x.name===f.name&&x.id!==f.id)){notify(t('目标位置已有同名项目','An item with that name already exists'));return}
   apply(files.map(x=>x.id===id?{...x,parent:target}:x));setSelected(id);notify((t('已移动 ','Moved ')+f.name+' → '+files.find(x=>x.id===target)?.name))}
 const trash=id=>{const f=files.find(x=>x.id===id);if(!f||f.parent==='trash'||['home','trash'].includes(f.id))return;apply(files.map(x=>x.id===id?{...x,parent:'trash',originalParent:x.parent}:x));setSelected(null);notify(t('已移入演示废纸篓，可撤销','Moved to demo Trash; undo available'))}
 const confirm=(title,desc,action)=>{setContext(null);setDoor({type:'confirm',title,desc,action})}
 const requestTrash=()=>{if(selectedFile)confirm(t('移到废纸篓？','Move to Trash?'),selectedFile.name+' · '+t('仅影响演示数据','Demo data only'),()=>trash(selectedFile.id))}
 const requestDeletePermanent=file=>{if(!file||['home','trash'].includes(file.id))return;confirm(t('彻底删除？','Delete permanently?'),file.name+' · '+t('将从演示列表中立即移除（可按 ⌘Z 撤销）','Removes immediately from demo list (⌘Z to undo)'),()=>{apply(files.filter(x=>x.id!==file.id&&x.parent!==file.id));setSelected(null);notify(t('已彻底删除示例项目','Deleted demo item permanently'))})}
 const restore=()=>{if(selectedFile?.parent==='trash'){apply(files.map(x=>x.id===selectedFile.id?{...x,parent:x.originalParent||'documents'}:x));notify(t('已还原示例文件','Sample file restored'));setSelected(null)}}
 const copyFile=(file=selectedFile)=>{if(file){setInternalClipboard({type:'file',fileId:file.id,cut:false});setClips(old=>[{id:unique(),type:'file',source:'Finder X',title:file.name,content:pathTo(files,file.id).map(f=>f.name).join('/'),fileId:file.id,time:'Now'},...old].slice(0,12));notify(t('已复制至演示剪贴板','Copied to demo clipboard'))}}
 const cutFile=(file=selectedFile)=>{if(file){setInternalClipboard({type:'file',fileId:file.id,cut:true});notify(t('已剪切，按 ⌘V 移动到目标目录','Cut ready — press ⌘V in target folder'))}}
 const copyPath=file=>{if(file){const path=pathTo(files,file.id).map(f=>f.name).join('/');setInternalClipboard({type:'text',content:path});setClips(old=>[{id:unique(),type:'text',source:'Finder X',title:path,content:path,time:'Now'},...old].slice(0,12));notify(t('已复制路径：','Path copied: ')+path)}}
 const copyFileName=file=>{if(file){setInternalClipboard({type:'text',content:file.name});setClips(old=>[{id:unique(),type:'text',source:'Finder X',title:file.name,content:file.name,time:'Now'},...old].slice(0,12));notify(t('已复制文件名：','Name copied: ')+file.name)}}
 const duplicateItem=file=>{if(!file)return;const parent=file.parent;let copyName=file.name.replace(/(\.[^.]+)?$/,m=>' copy'+m),n=2;while(files.some(f=>f.parent===parent&&f.name===copyName))copyName=file.name.replace(/(\.[^.]+)?$/,m=>' copy '+n+++m);const out=[];function dup(f,p,top=false){const id=unique();out.push({...f,id,parent:p,name:top?copyName:f.name,modified:'Now'});files.filter(x=>x.parent===f.id).forEach(child=>dup(child,id))}dup(file,parent,true);apply([...files,...out]);setSelected(out[0].id);notify(t('已制作副本：','Duplicated: ')+copyName)}
 const compressItem=file=>{if(!file)return;const zipName=file.name.replace(/\.[^.]+$/,'')+'.zip';const id=unique();apply([...files,{id,parent:file.parent,name:zipName,type:'archive',bytes:Math.max(2048,Math.round(treeSize(files,file.id)*0.62)),modified:'Now'}]);setSelected(id);notify(t('已压缩为 ','Compressed to ')+zipName)}
 const toggleFileTag=(fileId,color)=>{setFileTags(prev=>{const cur=prev[fileId]||[];const next=cur.includes(color)?cur.filter(c=>c!==color):[...cur,color];return {...prev,[fileId]:next}});notify(t('已更新文件标签','Updated file tag'))}
 const paste=()=>{if(!internalClipboard){notify(t('演示剪贴板为空','Demo clipboard is empty'));return}
   const original=files.find(x=>x.id===internalClipboard.fileId)
   if(internalClipboard.type==='file'&&original){
     if(internalClipboard.cut){move(original.id,activeFolder);setInternalClipboard(null);return}
     if(!moveAllowed(files,original.id,activeFolder)){notify(t('不能复制目录到自身','Cannot copy folder into itself'));return}
     const out=[];let copyName=original.name.replace(/(\.[^.]+)?$/,m=>' copy'+m),n=2;while(files.some(f=>f.parent===activeFolder&&f.name===copyName))copyName=original.name.replace(/(\.[^.]+)?$/,m=>' copy '+n+++m);function duplicate(f,parent,top=false){const id=unique();out.push({...f,id,parent,name:top?copyName:f.name,modified:'Now'});files.filter(x=>x.parent===f.id).forEach(child=>duplicate(child,id))}
     duplicate(original,activeFolder,true);apply([...files,...out]);setSelected(out[0].id);notify(t('已粘贴示例文件','Demo file pasted'))
   }else if(internalClipboard.content){const id=unique();apply([...files,{id,parent:activeFolder,name:'Clipboard.txt',type:'text',bytes:internalClipboard.content.length,content:internalClipboard.content,modified:'Now'}]);setSelected(id);notify(t('已粘贴示例文本','Demo text pasted'))}}
 const newFolder=()=>{setInputValue(t('新建文件夹','New Folder'));setDoor({type:'input',title:t('新建文件夹','New Folder'),action:name=>{if(!name.trim()||files.some(x=>x.parent===activeFolder&&x.name===name)){notify(t('名称为空或重复','Name is empty or already exists'));return}const id=unique();apply([...files,{id,parent:activeFolder,name:name.trim(),type:'folder',modified:'Now'}]);setSelected(id)}})}
 const rename=()=>{if(!selectedFile)return;setInputValue(selectedFile.name);setDoor({type:'input',title:t('重命名','Rename'),action:name=>{if(!name.trim()||files.some(x=>x.id!==selectedFile.id&&x.parent===selectedFile.parent&&x.name===name)){notify(t('名称为空或重复','Name is empty or already exists'));return}apply(files.map(x=>x.id===selectedFile.id?{...x,name:name.trim()}:x));notify(t('已重命名','Renamed demo file'))}});setContext(null)}
 const addShelf=id=>{if(!files.some(f=>f.id===id))return;setShelf(x=>x.some(i=>i.id===id)?x:[...x,{id,pinned:false}]);notify(t('已加入暂存架，源文件保留','Added to shelf; original kept'))}
 const clearShelf=()=>setShelf(x=>x.filter(i=>i.pinned))
 const reuseClip=i=>{setInternalClipboard(i.type==='file'?{type:'file',fileId:i.fileId}:{type:'text',content:i.content??i.title});notify(t('已复用到演示剪贴板','Reused in demo clipboard'))}
 const switchDesk=n=>{setDesk(n);if(sampleApp&&locations[sampleApp]!==n)setSampleApp(null);notify(t('已切换到桌面','Switched to Desktop')+' '+n)}
 const dockApp=id=>{if(id==='finder'){setWindowVisible(true);setSampleApp(null);setFeature('workspace');return}if(id==='trash'){setWindowVisible(true);setFeature('workspace');navigate(active,'trash');return}
  setLocations(x=>({...x,[id]:desk}));setSampleApp(id);notify(t('示例窗口已在当前桌面展示','Sample window shown on current desktop'))}
 const reset=()=>{setFiles(cloneFiles());setFileTags({brand:['#007aff']});setHoveredTag(null);setPanes(paneDefaults());setLayout(4);setActive(0);setSelected('brand');setShelf([{id:'notes',pinned:false}]);setPaused(false);setClips(clipItems);setStars([]);setInternalClipboard(null);setDiffRows(diffInitial.map(x=>({...x})));history.current=[];setSampleApp(null);setPreview(null);setFeature('workspace');setWindowVisible(true);setWinMinimized(false);setMaximized(false);setWinRect(null);setDesktopPos({});setCompanion(p=>({...p,open:false,minimized:false}));setDesk(1);setLocations({terminal:2,notes:1,photos:2,settings:1});notify(t('演示已重置','Demo reset'))}
 const onKeys=e=>{
  if(e.key==='Escape'){if(door)setDoor(null);else if(preview)setPreview(null);else if(context)setContext(null);else if(sampleApp)setSampleApp(null);else if(feature!=='workspace')setFeature('workspace');return}
  if(e.altKey&&e.code==='Space'){e.preventDefault();setFeature('spotlight');return}
  if(e.altKey&&e.shiftKey&&e.code==='KeyS'){e.preventDefault();setFeature('shelf');return}
  if((e.metaKey||e.ctrlKey)&&e.shiftKey&&e.code==='KeyV'){e.preventDefault();setFeature('clipboard');return}
  if(e.target instanceof HTMLElement&&(['INPUT','TEXTAREA','SELECT'].includes(e.target.tagName)||e.target.isContentEditable))return
  if((e.metaKey||e.ctrlKey)&&e.code==='KeyZ'){e.preventDefault();undo()}
  if((e.metaKey||e.ctrlKey)&&e.altKey&&e.code==='KeyC'&&selectedFile){e.preventDefault();copyPath(selectedFile);return}
  if((e.metaKey||e.ctrlKey)&&e.code==='KeyC'){e.preventDefault();copyFile()}
  if((e.metaKey||e.ctrlKey)&&e.code==='KeyX'){e.preventDefault();cutFile()}
  if((e.metaKey||e.ctrlKey)&&e.code==='KeyD'&&selectedFile){e.preventDefault();duplicateItem(selectedFile)}
  if((e.metaKey||e.ctrlKey)&&e.code==='KeyI'&&selectedFile){e.preventDefault();setInspector(true)}
  if((e.metaKey||e.ctrlKey)&&e.code==='KeyV'){e.preventDefault();paste()}
  if(e.key==='F2'&&selectedFile){e.preventDefault();rename()}
  if(e.code==='Space'&&feature==='workspace'&&selectedFile&&(e.target===stage.current||e.target?.closest('[data-file-row]'))){e.preventDefault();setPreview(selectedFile)}
 }
 const contextMenu=(file,e)=>{const rect=stage.current.getBoundingClientRect();setContext({file,x:Math.max(8,Math.min(rect.width-252,e.clientX-rect.left)),y:Math.max(10,Math.min(rect.height-440,e.clientY-rect.top))})}
 const mode=feature||'workspace';const toolsMode=['status','cleanup','space','agent'].includes(mode)
 const sideItems=[['desktop',Monitor,t('桌面','Desktop')],['documents',FileText,t('文稿','Documents')],['downloads',Download,t('下载','Downloads')],['pictures',ImageIcon,t('图片','Pictures')],['studio',Folder,'Studio'],['delivery',Folder,'Delivery']]
 const mainTitle=files.find(f=>f.id===activeFolder)?.name||'Finder X'
 return <GlassTheme.Provider value={theme}><div className={'mac-desktop '+(theme==='dark'?'demo-dark':'demo-light')+(maximized?' maximized':'')+(sidebar?' sidebar-open':' sidebar-closed')+(mode==='dock'?' has-desktop-chrome':'')} style={{'--mac-brightness':brightness}} tabIndex={0} ref={stage} onKeyDown={onKeys} onPointerDown={e=>{if(!e.target.closest('.demo-popup,.menu-anchor,.mac-control-center,.menubar-pill-btn')){setAppMenu(null);setCcOpen(false)}}} aria-label={t('Finder X 交互式浏览器演示','Finder X interactive browser demo')}>
 <div className="mac-wallpaper" aria-hidden="true"/>
 <div className="mac-menu-bar stage-menubar"><img src="/assets/finderx-icon.png" alt=""/><b>Finder X</b>{[['file','文件','File'],['edit','编辑','Edit'],['view','显示','View'],['window','窗口','Window']].map(([id,zh,en])=><button className="menu-anchor" key={id} onClick={()=>setAppMenu(appMenu===id?null:id)}>{t(zh,en)}</button>)}<span className="grow"/><button type="button" className={'menubar-pill-btn menubar-tile-btn '+(tilingSeam?'active':'')} onClick={()=>tileWindows()} title={t('并排分屏并启用液态玻璃连接桥','Tile side-by-side with Liquid Glass bridge')}><Columns2 size={11}/><span>{t('并排分屏','Tile')}</span></button><button type="button" className={'menubar-pill-btn '+(ccOpen?'active':'')} onClick={()=>setCcOpen(x=>!x)} title={t('调节屏幕亮度与外观','Adjust display brightness & appearance')}><Sun size={11}/><span>{brightness}%</span></button><button type="button" className="menubar-pill-btn" aria-label={t('桌面外观','Desktop appearance')} onClick={()=>setTheme(theme==='dark'?'light':'dark')} title={theme==='dark'?t('切换到浅色模式','Switch to Light Mode'):t('切换到深色模式','Switch to Dark Mode')}>{theme==='dark'?<Sun size={11}/>:<Moon size={11}/>}<span>{theme==='dark'?t('深色','Dark'):t('浅色','Light')}</span></button><Wifi size={13}/><BatteryFull size={15}/><span className="menubar-clock">{clock}</span></div>
 {ccOpen&&<div className="mac-control-center" role="dialog" aria-label={t('控制中心','Control Center')}><div className="cc-card"><div className="cc-card-head"><span>{t('显示器亮度','Display Brightness')}</span><small>{brightness}%</small></div><div className="cc-slider-wrap"><Sun size={12} style={{opacity:.6}}/><input type="range" min={35} max={100} value={brightness} style={{'--slider-pct':((brightness-35)/65)*100+'%'}} className="cc-slider" aria-label={t('屏幕亮度','Screen brightness')} onChange={e=>updateBrightness(e.target.value)}/><Sun size={15}/></div><div className="cc-presets">{[45,75,100].map(v=><button key={v} type="button" className={brightness===v?'active':''} onClick={()=>updateBrightness(v)}>{v}%</button>)}</div></div><div className="cc-card"><div className="cc-card-head"><span>{t('桌面外观','Appearance')}</span></div><div className="cc-theme-row"><button type="button" className={theme==='light'?'active':''} onClick={()=>setTheme('light')}><Sun size={12}/>{t('浅色','Light')}</button><button type="button" className={theme==='dark'?'active':''} onClick={()=>setTheme('dark')}><Moon size={12}/>{t('深色','Dark')}</button></div></div></div>}
 {mode==='dock'&&<div className="desktop-controls"><span>{t('当前桌面','Current desktop')}</span>{[1,2].map(n=><button className={desk===n?'chosen':''} onClick={()=>switchDesk(n)} key={n}>{t('桌面','Desktop')} {n}</button>)}</div>}
 {!maximized&&<div className="mac-desktop-icons" aria-label={t('桌面文件','Desktop files')}>
  {visibleDesktopIcons.map((seed,idx)=>{const dragging=dragDesktop&&dragDesktop.id===seed.id;const pos=dragging?{x:dragDesktop.x,y:dragDesktop.y}:desktopPos[seed.id];const style=pos?{left:pos.x,top:pos.y}:{right:16,top:14+idx*94};const label=language==='en'?seed.nameEn:seed.nameZh;return <div key={seed.id} className={'mac-desktop-icon'+(dragging?' is-dragging':'')} style={style} data-desktop-icon={seed.id} title={t('拖动整理桌面，或直接拖入 Finder X 分区','Drag to arrange or drop into any Finder X pane')} onPointerDown={e=>startDesktopIconDrag(seed,idx,e)}><div className={'desk-icon-thumb '+seed.kind}>{seed.kind==='pdf'?<FileText size={20} strokeWidth={1.8}/>:seed.kind==='image'?<ImageIcon size={20} strokeWidth={1.8}/>:<Archive size={20} strokeWidth={1.8}/>}</div><span className="mac-desktop-icon-label">{label}</span></div>})}
 </div>}
 {windowVisible?<div className={'mac-window'+(focusedWin==='finder'?' is-focused':'')+(winInteracting?' is-interacting':'')+(winMinimized?' is-minimized':'')} style={!maximized&&winRect?{left:winRect.x,top:winRect.y,width:winRect.w,height:winRect.h,right:'auto',bottom:'auto'}:undefined} aria-label="Finder X" onPointerDown={e=>{setFocusedWin('finder');if(e.target===e.currentTarget)setContext(null)}}>
 <div className="window-toolbar" onPointerDown={e=>startWindowDrag('finder',e)} onDoubleClick={e=>{if(!e.target.closest('button,input,.toolbar-group,.traffic-lights'))setMaximized(x=>!x)}}><div className="traffic-lights"><button className="traffic traffic-red" aria-label={t('关闭示例窗口','Close window')} onClick={()=>{setWindowVisible(false);setWinMinimized(false)}}/><button className="traffic traffic-yellow" aria-label={t('最小化窗口','Minimize window')} onClick={()=>setWinMinimized(true)}/><button className="traffic traffic-green" aria-label={t('最大化窗口','Maximize window')} onClick={()=>setMaximized(x=>!x)}/></div>
 <ToolGroup className=""><ToolButton icon={PanelLeft} label={t('折叠侧栏','Toggle sidebar')} onClick={()=>setSidebar(x=>!x)}/></ToolGroup>
 <ToolGroup className="back-group"><ToolButton icon={ChevronLeft} label={t('后退','Back')} disabled={!panes[active].back.length} onClick={()=>back(active,'back')}/><ToolButton icon={ChevronRight} label={t('前进','Forward')} disabled={!panes[active].forward.length} onClick={()=>back(active,'forward')}/></ToolGroup>
 <span className="window-title">{['workspace','spotlight','shelf','clipboard','dock'].includes(mode)?mainTitle:(toolsMode?'Finder X':(features.find(f=>f.id===mode)?.[language==='en'?'en':'zh']||'Finder X'))}</span><div className="grow"/>
 <ToolGroup className="wide-actions"><ToolButton icon={FolderPlus} label={t('新建文件夹','New folder')} onClick={newFolder}/><ToolButton icon={Copy} label={t('复制文件','Copy file')} disabled={!selectedFile} onClick={copyFile}/><ToolButton icon={Trash2} label={t('移到废纸篓','Move to Trash')} disabled={!selectedFile} onClick={requestTrash}/></ToolGroup>
 <ToolGroup className=""><ToolButton icon={Eye} label={t('快速预览','Quick Look')} disabled={!selectedFile} onClick={()=>selectedFile&&setPreview(selectedFile)}/><ToolButton icon={PanelRight} active={inspector} label={t('检查器','Inspector')} onClick={()=>setInspector(x=>!x)}/></ToolGroup>
 <ToolGroup className="menu-anchor"><ToolButton icon={layout===1?Square:layout===2?Columns2:Grid2X2} label={t('分区布局','Pane layout')} onClick={()=>setAppMenu(appMenu==='layout'?null:'layout')}/><ChevronDown size={11}/></ToolGroup>
 <ToolGroup className=""><ToolButton icon={Archive} active={mode==='shelf'} label={t('暂存架','File Shelf')} onClick={()=>setFeature(mode==='shelf'?'workspace':'shelf')}>{shelf.length>0&&<span className="shelf-count">{shelf.length}</span>}</ToolButton><ToolButton icon={theme==='dark'?Sun:Moon} label={t('切换深浅色','Toggle appearance')} onClick={()=>setTheme(theme==='dark'?'light':'dark')}/><ToolButton icon={SlidersHorizontal} active={brightness<100} label={t('调节亮度','Adjust brightness')} onClick={cycleBrightness}/><ToolButton icon={Settings} label={t('设置','Settings')} onClick={()=>setAppMenu(appMenu==='settings'?null:'settings')}/></ToolGroup>
 <ToolGroup className="search-group"><ToolButton icon={Search} label={t('增强聚焦','Spotlight')} onClick={()=>setFeature('spotlight')}/></ToolGroup></div>
 <div className="window-body">
 {sidebar&&<aside className="mac-sidebar"><button className="sidebar-link" onClick={()=>{setFeature('workspace');navigate(active,'home')}}><Clock size={15}/>{t('最近使用','Recents')}</button><p>{t('个人收藏','Favorites')}</p>{sideItems.map(([id,Icon,name])=><button key={id} onClick={()=>{setFeature('workspace');navigate(active,id)}} className={'sidebar-link '+(activeFolder===id?'current':'')}><Icon size={15}/>{name}</button>)}
 <p>{t('位置','Locations')}</p>
 <button className="sidebar-link" onClick={()=>{setFeature('workspace');navigate(active,'home')}}><Cloud size={15}/>iCloud Drive</button>
 <button className="sidebar-link sidebar-disk" onClick={()=>{setFeature('workspace');navigate(active,'home')}}>
   <span className="sidebar-disk-top"><HardDrive size={15}/><span>Macintosh HD</span><small>429.09 GB</small></span>
   <span className="mini-progress amber"><i style={{width:'82%'}}/></span>
 </button>
 <button className="sidebar-link" onClick={()=>{setFeature('workspace');navigate(active,'apps')}}><LayoutGrid size={15}/>{t('应用程序','Applications')}</button>
 <button className="sidebar-link" onClick={()=>notify(t('隔空投送已就绪','AirDrop is ready'))}><Wifi size={15}/>{t('隔空投送','AirDrop')}</button>
 <button className="sidebar-link" onClick={()=>{setFeature('workspace');navigate(active,'trash')}}><Trash2 size={15}/>{t('废纸篓','Trash')}</button>
 <p>{t('标签','Tags')}</p>
 <div className="sidebar-tags">{CONTEXT_TAG_COLORS.map(tag=>{const label=t(tag.zh,tag.en);return <button key={tag.color} type="button" className="sidebar-tag-item" onClick={()=>{setFeature('workspace');notify(t('标签筛选：','Tag filter: ')+label)}}><i style={{background:tag.color}}/><span>{label}</span></button>})}</div>
 </aside>}
 <main className="window-main">
 <div className="workspace-tabs">
   <button className={'workspace-tab fx-tab '+(toolsMode?'chosen':'')} onClick={()=>setFeature('status')}><Sparkles size={12}/> Finder X</button>
   <button className={'workspace-tab ws-tab '+(!toolsMode&&mode!=='diff'?'chosen':'')} onClick={()=>setFeature('workspace')}><i className="tab-live-dot" aria-hidden="true"/><Grid2X2 size={12}/>{t('工作区','Workspace')}</button>
   {mode==='diff'&&<button className="workspace-tab chosen"><GitCompare size={12}/>{t('目录对比','Folder diff')}</button>}
   <span className="grow"/>
   {!toolsMode&&mode!=='diff'&&<><button className="native-btn tiny mobile-pane-switch" onClick={()=>{setActive(x=>(x+1)%layout);setSelected(null)}}>{t('切换分区','Switch pane')} {active+1}/{layout}</button><button className="native-btn tiny mobile-move" title={t('移至另一分区','Move to other pane')} aria-label={t('移至另一分区','Move to other pane')} disabled={!selectedFile||layout<2} onClick={()=>move(selectedFile.id,panes[(active+1)%layout].folder)}><ArrowLeftRight size={13}/><span className="mobile-move-label">{t('移至另一分区','Move to other pane')}</span></button><IconButton icon={Plus} label={t('增加分区','Add pane')} onClick={()=>changeLayout(layout===4?1:layout+1)}/></>}
 </div>
 {toolsMode&&<div className="tools-mode-bar">
   <GlassTabs key={theme} aria-label={t('Finder X 工具','Finder X tools')} surface="liquid" size="sm" value={mode} onValueChange={setFeature} options={[{value:'status',label:t('系统状态','System Status')},{value:'cleanup',label:t('垃圾清理','Junk Cleanup')},{value:'space',label:t('空间分析','Space Analysis')},{value:'agent',label:'AI Agent'}]} className="fx-mode-tabs"/>
   <span className="grow"/>
   <div className="tools-volume-pill">
     <span>{t('卷容量','Volume')}</span>
     <span className="mini-progress amber"><i style={{width:'82%'}}/></span>
     <strong>154.65 GB {t('可用','free')}</strong>
   </div>
 </div>}
 {['workspace','spotlight','shelf','clipboard','dock'].includes(mode)?<><div className="workspace-body"><div className={'panes panes-'+layout}>{panes.slice(0,layout).map((pane,i)=><Pane key={i} pane={pane} index={i} active={i===active} files={files} fileTags={fileTags} t={t} selected={selected} onActivate={setActive} onSelect={select} onOpen={open} onNavigate={navigate} onBack={i=>back(i,'back')} onForward={i=>back(i,'forward')} onMove={move} onView={i=>setPanes(p=>p.map((x,j)=>j===i?{...x,view:x.view==='list'?'grid':'list'}:x))} onContext={contextMenu} onOpenSpace={()=>setFeature('space')}/>)}</div>{inspector&&<Inspector file={selectedFile} files={files} t={t} onPreview={setPreview}/>}</div>{(history.current.length>0||mode==='shelf'||selectedFile?.parent==='trash')&&<div className="workspace-bottom"><span>{selectedFile?(selectedFile.name+' · '+formatSize(treeSize(files,selectedFile.id))):t('示例文件 · 选择文件查看详情','Demo files · Select an item')}</span>{selectedFile?.parent==='trash'&&<button className="native-btn tiny" onClick={restore}>{t('还原','Restore')}</button>}<span className="grow"/><button className="native-btn tiny" onClick={undo}><Undo2 size={13}/>{t('撤销','Undo')}</button>{mode==='shelf'&&<button className="native-btn tiny" disabled={!selectedFile} onClick={()=>addShelf(selectedFile.id)}>{t('加入暂存架','Add to shelf')}</button>}</div>}</>:
 mode==='diff'?<DiffPanel t={t} rows={diffRows} setRows={setDiffRows} confirm={confirm} notify={notify}/>:
 mode==='space'?<SpacePanel t={t} files={files} confirm={confirm} onTrash={trash}/>:
 mode==='cleanup'?<CleanupPanel t={t} confirm={confirm} notify={notify}/>:
 mode==='status'?<StatusPanel t={t} notify={notify}/>:<AgentPanel t={t} notify={notify}/>}
  </main></div>{!maximized&&<><div className="win-resize-handle rh-e" onPointerDown={e=>startWindowResize('finder','e',e)}/><div className="win-resize-handle rh-w" onPointerDown={e=>startWindowResize('finder','w',e)}/><div className="win-resize-handle rh-s" onPointerDown={e=>startWindowResize('finder','s',e)}/><div className="win-resize-handle rh-se" onPointerDown={e=>startWindowResize('finder','se',e)}/><div className="win-resize-handle rh-sw" onPointerDown={e=>startWindowResize('finder','sw',e)}/></>}</div>:<button className="open-finder" onClick={()=>{setWindowVisible(true);setWinMinimized(false);setFocusedWin('finder')}}><img src="/assets/finderx-icon.png" alt="Finder X"/><span>{t('打开 Finder X','Open Finder X')}</span></button>}
 {companion.open&&<section className={'companion-window'+(focusedWin==='companion'?' is-focused':'')+(winInteracting?' is-interacting':'')+(companion.minimized?' is-minimized':'')} style={{left:companion.x,top:companion.y,width:companion.w,height:companion.h}} data-testid="companion-window" aria-label={companion.app==='notes'?t('备忘录','Notes'):t('终端','Terminal')} onPointerDown={()=>setFocusedWin('companion')}>
  <div className="companion-titlebar" onPointerDown={e=>startWindowDrag('companion',e)}>
   <div className="traffic-lights"><button type="button" className="traffic traffic-red" aria-label={t('关闭','Close')} onClick={()=>setCompanion(p=>({...p,open:false,minimized:false}))}/><button type="button" className="traffic traffic-yellow" aria-label={t('最小化','Minimize')} onClick={()=>setCompanion(p=>({...p,minimized:true}))}/><button type="button" className="traffic traffic-green" aria-label={t('并排分屏','Tile')} onClick={()=>tileWindows(companion.app)}/></div>
   <span className="companion-title">{companion.app==='notes'?<FileText size={13}/>:<Terminal size={13}/>}{companion.app==='notes'?t('备忘录 · 发布清单','Notes · Release Plan'):t('终端 · FinderX','Terminal · FinderX')}</span>
   <div className="companion-switch-tabs"><button type="button" className={companion.app==='notes'?'active':''} onClick={()=>setCompanion(p=>({...p,app:'notes'}))}>{t('备忘录','Notes')}</button><button type="button" className={companion.app==='terminal'?'active':''} onClick={()=>setCompanion(p=>({...p,app:'terminal'}))}>{t('终端','Terminal')}</button></div>
  </div>
  {companion.app==='notes'?<div className="companion-body"><div className="companion-note-head"><h4>Finder X 2.5 · Liquid Glass</h4><small>{t('今天','Today')} {clock}</small></div><div className="companion-checklist">{defaultNotesList(t).map(item=>{const done=!!notesDone[item.id];return <button key={item.id} type="button" className={'companion-check-item'+(done?' done':'')} onClick={()=>setNotesDone(d=>({...d,[item.id]:!d[item.id]}))}><span className="companion-check-dot">{done&&<Check size={10} strokeWidth={3}/>}</span><span>{item.text}</span></button>})}</div><textarea className="companion-note-area" value={noteDraft} onChange={e=>setNoteDraft(e.target.value)} placeholder={t('在这里随手记录，或拖动两个窗口中间的液态玻璃胶囊桥实时调宽…','Jot a note here, or drag the Liquid Glass capsule between windows…')}/></div>:<div className="companion-terminal"><div className="companion-term-log">{termLines.map((l,i)=><div key={i} className={'companion-term-line '+l.cls}>{l.text}</div>)}</div><div className="companion-term-actions"><button type="button" onClick={()=>setTermLines(l=>[...l,{cls:'cmd',text:'yhy@Mac-mini FinderX % git status --short'},{cls:'ok',text:'✓ Working tree synced · branch main'}])}>git status</button><button type="button" onClick={()=>setTermLines(l=>[...l,{cls:'cmd',text:'yhy@Mac-mini FinderX % swift test --filter LinkedWindow'},{cls:'ok',text:'✓ Executed 29 tests, with 0 failures (0.42s)'}])}>swift test</button><button type="button" onClick={()=>setTermLines(defaultTermLines)}>clear</button></div></div>}
  <div className="win-resize-handle rh-e" onPointerDown={e=>startWindowResize('companion','e',e)}/><div className="win-resize-handle rh-w" onPointerDown={e=>startWindowResize('companion','w',e)}/><div className="win-resize-handle rh-s" onPointerDown={e=>startWindowResize('companion','s',e)}/><div className="win-resize-handle rh-se" onPointerDown={e=>startWindowResize('companion','se',e)}/><div className="win-resize-handle rh-sw" onPointerDown={e=>startWindowResize('companion','sw',e)}/>
 </section>}
 {tilingSeam&&<div className={'fx-tiling-bridge'+(tilingDrag?' is-dragging':'')+(tilingDrag?.snapped?' is-snapped':'')} style={{left:tilingSeam.x,top:tilingSeam.y,height:tilingSeam.h}} data-testid="tiling-bridge" role="separator" aria-orientation="vertical" aria-label={t('液态玻璃分屏连接桥 · 拖动联动调宽，双击均分','Liquid Glass window-tiling bridge · drag to resize, double-click to equalize')} title={t('拖动联动调宽 · 双击均分 50/50','Drag to resize both · Double-click 50/50')} onPointerDown={startBridgeDrag} onDoubleClick={equalizeBridge}><div className="fx-tiling-pill">{(tilingDrag?tilingDrag.leftPct:tilingSeam.leftPct)}% · {(tilingDrag?tilingDrag.rightPct:tilingSeam.rightPct)}%</div><div className="fx-tiling-capsule"><i/><i/><i/></div></div>}
 {mode==='spotlight'&&<Spotlight files={files} t={t} initialQuery={spotSeed} onClose={()=>{setSpotSeed('');setFeature('workspace')}} onLocate={locate} onPreview={setPreview} onNotify={notify}/>}
 {mode==='shelf'&&<Shelf items={shelf} files={files} t={t} onDropFile={addShelf} onPin={id=>setShelf(x=>x.map(i=>i.id===id?{...i,pinned:!i.pinned}:i))} onRemove={id=>setShelf(x=>x.filter(i=>i.id!==id))} onClear={clearShelf} onClose={()=>setFeature('workspace')} paused={paused} setPaused={setPaused}/>}
 {mode==='clipboard'&&<ClipboardDrawer t={t} items={clips} onClose={()=>setFeature('workspace')} onReuse={reuseClip} stars={stars} onStar={id=>setStars(x=>x.includes(id)?x.filter(a=>a!==id):[...x,id])}/>}
 {sampleApp&&<AppSample app={sampleApp} t={t} desk={desk} onClose={()=>setSampleApp(null)}/>}
 {preview&&<QuickLook file={preview} files={files} t={t} onClose={()=>setPreview(null)} onLocate={locate} onSelectFile={f=>{setPreview(f);setSelected(f.id)}} onNotify={notify}/>}
 {context&&<div className="demo-popup context-menu fx-context-menu" role="menu" aria-label={t('增强右键菜单','Enhanced context menu')} style={{left:context.x,top:context.y}}>
   <button type="button" onClick={()=>{open(active,context.file);setContext(null)}}><span>{context.file.type==='folder'?t('打开文件夹','Open Folder'):t('打开 / 预览','Open / Quick Look')}</span></button>
   <button type="button" onClick={()=>{notify(t('打开方式：Cursor / VS Code / 预览','Open With: Cursor / VS Code / Preview'));setContext(null)}}><span>{t('打开方式','Open With')}</span><ChevronRight size={12} className="ctx-arrow"/></button>
   <div className="ctx-sep"/>
   <button type="button" onClick={()=>{cutFile(context.file);setContext(null)}}><span>{t('剪切','Cut')}</span><kbd>⌘X</kbd></button>
   <button type="button" onClick={()=>{copyFile(context.file);setContext(null)}}><span>{t('复制','Copy')}</span><kbd>⌘C</kbd></button>
   <button type="button" onClick={()=>{copyPath(context.file);setContext(null)}}><span>{t('复制路径 (Copy Path)','Copy Path')}</span><kbd>⌥⌘C</kbd></button>
   <button type="button" onClick={()=>{copyFileName(context.file);setContext(null)}}><span>{t('复制文件名','Copy Name')}</span></button>
   <button type="button" disabled={!internalClipboard} onClick={()=>{paste();setContext(null)}}><span>{t('粘贴','Paste')}</span><kbd>⌘V</kbd></button>
   <button type="button" onClick={()=>{duplicateItem(context.file);setContext(null)}}><span>{t('制作副本','Duplicate')}</span><kbd>⌘D</kbd></button>
   <button type="button" onClick={()=>{notify(t('已为 ','Alias created for ')+context.file.name);setContext(null)}}><span>{t('制作替身','Make Alias')}</span><kbd>⌃⌘A</kbd></button>
   <button type="button" className="ctx-featured" onClick={()=>{compressItem(context.file);setContext(null)}}><span>{t('压缩...','Compress...')}</span></button>
   {layout>1&&<button type="button" onClick={()=>{move(context.file.id,panes[(active+1)%layout].folder);setContext(null)}}><span>{t('移至另一分区','Move to other pane')}</span></button>}
   <button type="button" onClick={()=>{addShelf(context.file.id);setFeature('shelf');setContext(null)}}><span>{t('加入文件暂存架','Add to File Shelf')}</span></button>
   <button type="button" onClick={()=>{setFeature('diff');setContext(null)}}><span>{t('与其他文件夹对比...','Compare with Folder...')}</span></button>
   <div className="ctx-sep"/>
   <button type="button" onClick={()=>{setInspector(true);setContext(null)}}><span>{t('显示简介','Get Info')}</span><kbd>⌘I</kbd></button>
   <button type="button" onClick={()=>{notify(t('隔空投送：寻找附近设备…','AirDrop: Searching nearby devices…'));setContext(null)}}><span>{t('隔空投送...','AirDrop...')}</span></button>
   <button type="button" onClick={()=>{notify(t('已打开系统共享面板','System Share sheet opened'));setContext(null)}}><span>{t('共享...','Share...')}</span></button>
   <div className="ctx-sep"/>
   <div className="ctx-tags-row" role="group" aria-label={t('快速标签','Quick tags')} onMouseLeave={()=>setHoveredTag(null)}>
     {CONTEXT_TAG_COLORS.map(tag=>{
       const on=(fileTags[context.file.id]||[]).includes(tag.color)
       return <button key={tag.color} type="button" className={'ctx-tag-dot '+(on?'active':'')} style={{'--tag-color':tag.color}} title={t(tag.zh,tag.en)} aria-label={t(tag.zh,tag.en)} onMouseEnter={()=>setHoveredTag({...tag,on})} onFocus={()=>setHoveredTag({...tag,on})} onClick={e=>{e.stopPropagation();toggleFileTag(context.file.id,tag.color);setHoveredTag({...tag,on:!on})}}/>
     })}
   </div>
   <button type="button" className={'ctx-tag-label-btn '+(hoveredTag?'previewing':'')} onClick={()=>{notify(t('点击上方彩色圆点即可即时打标','Click any color dot above to tag'));setContext(null)}}><span>{hoveredTag?(hoveredTag.on?t(`移除“${hoveredTag.zh}”`,`Remove “${hoveredTag.en}”`):t(`添加“${hoveredTag.zh}”`,`Add “${hoveredTag.en}”`)):t('标签...','Tags...')}</span></button>
   <button type="button" onClick={()=>{notify(t('已有标签：','Existing tags: ')+((fileTags[context.file.id]||[]).length||0));setContext(null)}}><span>{t('已有标签','Existing Tags')}</span><ChevronRight size={12} className="ctx-arrow"/></button>
   <div className="ctx-sep"/>
   <button type="button" onClick={()=>{newFolder();setContext(null)}}><span>{t('新建','New')}</span><ChevronRight size={12} className="ctx-arrow"/></button>
   <button type="button" onClick={()=>{setSampleApp('terminal');setContext(null)}}><span>{t('在终端中打开此文件夹','Open in Terminal')}</span></button>
   <button type="button" onClick={()=>{notify(t('已在 Cursor / VS Code 中打开 ','Opened in editor: ')+context.file.name);setContext(null)}}><span>{t('在编辑器打开','Open in Editor')}</span><kbd>⌥⌘E</kbd></button>
   <button type="button" onClick={()=>{notify(t('已在访达中定位 ','Revealed in Finder: ')+context.file.name);setContext(null)}}><span>{t('在访达中显示','Reveal in Finder')}</span></button>
   <button type="button" onClick={()=>{notify(t('已添加到个人收藏：','Added to Favorites: ')+context.file.name);setContext(null)}}><span>{t('添加到个人收藏','Add to Favorites')}</span></button>
   <button type="button" onClick={()=>{setFeature('status');setContext(null)}}><span>{t('查看占用进程...','Inspect Locking Processes...')}</span></button>
   <div className="ctx-sep"/>
   <button type="button" onClick={rename}><span>{t('重命名 (F2)','Rename (F2)')}</span></button>
   <button type="button" onClick={()=>{requestTrash();setContext(null)}}><span>{t('移到废纸篓','Move to Trash')}</span></button>
   <button type="button" className="ctx-danger" onClick={()=>requestDeletePermanent(context.file)}><span>{t('彻底删除...','Delete Permanently...')}</span></button>
 </div>}
 {appMenu&&<div className={'demo-popup toolbar-menu '+(['file','edit','view','window'].includes(appMenu)?'menu-top':'')} role="menu">
 {appMenu==='layout'||appMenu==='view'?<><b>{t('分区布局','Pane layout')}</b>{[1,2,3,4].map(n=><button key={n} onClick={()=>changeLayout(n)}>{n} {t('分区','panes')} {layout===n&&<Check size={14}/>}</button>)}</>:
 appMenu==='file'?<><button onClick={()=>{newFolder();setAppMenu(null)}}>{t('新建文件夹','New folder')}</button><button onClick={()=>{rename();setAppMenu(null)}}>{t('重命名','Rename')}</button><button onClick={()=>{requestTrash();setAppMenu(null)}}>{t('移到废纸篓','Move to Trash')}</button></>:
 appMenu==='edit'?<><button onClick={()=>{copyFile();setAppMenu(null)}}>{t('复制','Copy')}　⌘C</button><button onClick={()=>{paste();setAppMenu(null)}}>{t('粘贴','Paste')}　⌘V</button><button onClick={()=>{undo();setAppMenu(null)}}>{t('撤销','Undo')}　⌘Z</button></>:
 <><b>{t('演示设置','Demo settings')}</b><button onClick={()=>{setTheme(theme==='dark'?'light':'dark');setAppMenu(null)}}>{t('切换深浅色','Toggle appearance')}</button><button onClick={()=>{setInspector(x=>!x);setAppMenu(null)}}>{t('切换检查器','Toggle Inspector')}</button><button onClick={()=>{setFeature('dock');setAppMenu(null)}}>{t('体验跨桌面 Dock','Try Spatial Dock')}</button><button onClick={()=>{reset();setAppMenu(null)}}>{t('重置演示','Reset demo')}</button></>}</div>}
 {door&&<GlassDialog open modal="trap-focus" onOpenChange={open=>{if(!open)setDoor(null)}}><GlassDialogContent inline dim={.22} tint={.38} blur={8} className="fx-confirm-dialog" aria-label={door.title}><img src="/assets/finderx-icon.png" alt="" width="48"/><GlassDialogTitle>{door.title}</GlassDialogTitle>{door.type==='input'?<input autoFocus value={inputValue} onChange={e=>setInputValue(e.target.value)} onKeyDown={e=>{if(e.key==='Enter'){e.preventDefault();door.action(inputValue);setDoor(null)}}}/>:<GlassDialogDescription>{door.desc}</GlassDialogDescription>}<GlassDialogFooter><GlassDialogClose className="fx-dialog-cancel">{t('取消','Cancel')}</GlassDialogClose><GlassDialogClose className="fx-dialog-confirm" variant="solid" onClick={()=>{door.type==='input'?door.action(inputValue):door.action();setDoor(null)}}>{t('确认','Confirm')}</GlassDialogClose></GlassDialogFooter></GlassDialogContent></GlassDialog>}

 {toast&&<div className="demo-toast" role="status"><Check size={14}/>{toast}</div>}
 {mode==='dock'?<DesktopDock t={t} desk={desk} locations={locations} active={sampleApp} onApp={dockApp} onStatus={()=>setFeature('status')} musicPlaying={musicPlaying} setMusicPlaying={setMusicPlaying}/>:(!maximized&&<div className="mac-stage-dock" aria-label={t('桌面程序坞','Desktop Dock')}>
  <button type="button" className={'stage-dock-btn'+(mode==='workspace'&&windowVisible&&!winMinimized?' active':'')+(windowVisible?' is-running':'')} title="Finder X" onClick={()=>{setFeature('workspace');setWindowVisible(true);setWinMinimized(false);setFocusedWin('finder')}}><MacAppArtwork id="finder"/></button>
  <button type="button" className={'stage-dock-btn'+(mode==='clipboard'?' active':'')} title={t('剪贴板历史','Clipboard History')} onClick={()=>setFeature(mode==='clipboard'?'workspace':'clipboard')}><Clipboard size={20} style={{color:'#3b96ff'}}/></button>
  <button type="button" className={'stage-dock-btn'+(companion.open&&companion.app==='notes'?' is-running':'')} title={t('备忘录','Notes')} onClick={()=>openCompanion('notes')}><MacAppArtwork id="notes"/></button>
  <button type="button" className={'stage-dock-btn'+(companion.open&&companion.app==='terminal'?' is-running':'')} title={t('终端','Terminal')} onClick={()=>openCompanion('terminal')}><MacAppArtwork id="terminal"/></button>
  <button type="button" className={'stage-dock-btn'+(tilingSeam?' is-running':'')} title={t('并排分屏','Tile Side-by-Side')} onClick={()=>tileWindows()}><Columns2 size={18} style={{color:'#60a5fa'}}/></button>
  <button type="button" className="stage-dock-btn" title="Spatial Dock" onClick={()=>setFeature('dock')}><MacAppArtwork id="chrome"/></button>
  <span className="stage-dock-sep"/>
  <button type="button" className="stage-dock-btn" title={t('废纸篓','Trash')} onClick={()=>{setFeature('workspace');setWindowVisible(true);setWinMinimized(false);navigate(active,'trash')}}><MacAppArtwork id="trash"/></button>
 </div>)}
 <div className="mac-brightness-veil" aria-hidden="true"/>
 {brightnessHud&&<div className="mac-brightness-hud" role="status" aria-live="polite"><Sun size={26} strokeWidth={1.6}/><div className="mac-brightness-hud-bars">{Array.from({length:16},(_,i)=><i key={i} className={i<Math.round((brightness/100)*16)?'on':''}/>)}</div><small>{t('显示器亮度','Brightness')} {brightness}%</small></div>}
 <button className="reset-demo" aria-label={t('重置演示数据','Reset demo data')} title={t('重置演示数据','Reset demo data')} onClick={reset}><RefreshCw size={12}/><span>{t('重置','Reset')}</span></button>
 </div></GlassTheme.Provider>
}
