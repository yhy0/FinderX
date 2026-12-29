export const features = [
  {id:'workspace',icon:'layout',zh:'多分区工作区',en:'Workspace',titleZh:'一个窗口，多个独立目录。',titleEn:'One window. Multiple workspaces.',hintZh:'双击文件夹进入；拖动文件跨分区移动，或按 Space 预览。工具栏切换 1–4 分区。',hintEn:'Open folders, drag files between panes, or press Space to preview. Switch between 1–4 panes in the toolbar.'},
  {id:'spotlight',icon:'search',zh:'增强聚焦',en:'Spotlight',titleZh:'想找什么，直接输入。',titleEn:'Find exactly what you need.',hintZh:'搜索 roadmap、图片或 review；选择文件后按回车定位，按空格预览。',hintEn:'Search roadmap, images or review. Enter locates a result; Space previews it.'},
  {id:'shelf',icon:'shelf',zh:'暂存架',en:'Shelf',titleZh:'跨应用的文件中转站。',titleEn:'A temporary home for files.',hintZh:'把文件拖入暂存架，固定重要文件。清空架子不会删除原文件。',hintEn:'Drag files onto the shelf and pin important items. Clearing it never deletes original files.'},
  {id:'clipboard',icon:'clipboard',zh:'剪贴板历史',en:'Clipboard',titleZh:'找回刚刚复制的内容。',titleEn:'Pick up where you copied.',hintZh:'筛选文本、图片、文件与色值，收藏或点击复用。这里仅使用示例剪贴板。',hintEn:'Filter text, images, files and colors. Star or reuse an item in the sample clipboard.'},
  {id:'diff',icon:'diff',zh:'目录对比',en:'Folder diff',titleZh:'看清差异，再同步。',titleEn:'Compare first. Sync with confidence.',hintZh:'查看内容不同、仅左侧和仅右侧文件；选择箭头查看同步确认。',hintEn:'Inspect changed and unique files, then choose a direction and review the sync.'},
  {id:'space',icon:'chart',zh:'空间分析',en:'Space analysis',titleZh:'文件占用，一眼可见。',titleEn:'See where your storage goes.',hintZh:'从 treemap 下钻，切换大文件、旧下载和重复文件；所有数据均为示例。',hintEn:'Explore the treemap and switch to large, old or duplicate files. Everything is simulated.'},
  {id:'cleanup',icon:'clean',zh:'垃圾清理',en:'Cleanup',titleZh:'只清理你选择的项目。',titleEn:'Clean what you choose.',hintZh:'扫描示例缓存、勾选安全项，预览清理估算；清理和撤销只影响演示。',hintEn:'Scan sample caches, select safe items, and review the estimate. Cleanup and undo stay in the demo.'},
  {id:'status',icon:'activity',zh:'系统状态',en:'System status',titleZh:'系统状态，从容掌握。',titleEn:'Your Mac at a glance.',hintZh:'八张原生风格状态卡；切换进程、监听端口或开发负载。图表为模拟遥测。',hintEn:'Eight metric cards and sortable process/port views. Charts display simulated telemetry.'},
  {id:'agent',icon:'agent',zh:'AI Agent 管理',en:'Agent Hub',titleZh:'五大 Agent，一个入口。',titleEn:'One hub for your agents.',hintZh:'切换 Skills、Rules、MCP 或 Artifacts，搜索并查看示例配置。网页不会改动本地配置。',hintEn:'Browse Skills, Rules, MCP and Artifacts. The web demo never touches local configuration.'},
  {id:'dock',icon:'dock',zh:'空间感知 Dock',en:'Spatial Dock',titleZh:'在当前桌面继续工作。',titleEn:'Stay on your current desktop.',hintZh:'切换桌面，点击 Dock 中的终端；示例窗口会跟随当前桌面。',hintEn:'Change desktops, then click Terminal in the Dock. The sample window follows your current desktop.'},
];
export const initialFiles = [
  {id:'home',parent:null,name:'Demo Home',type:'folder'},
  {id:'desktop',parent:'home',name:'Desktop',type:'folder'},
  {id:'documents',parent:'home',name:'Documents',type:'folder'},
  {id:'downloads',parent:'home',name:'Downloads',type:'folder'},
  {id:'pictures',parent:'home',name:'Pictures',type:'folder'},
  {id:'apps',parent:'home',name:'Applications',type:'folder'},
  {id:'studio',parent:'documents',name:'Studio',type:'folder'},
  {id:'delivery',parent:'documents',name:'Delivery',type:'folder'},
  {id:'design',parent:'studio',name:'Design',type:'folder'},
  {id:'references',parent:'studio',name:'References',type:'folder'},
  {id:'drafts',parent:'delivery',name:'Drafts',type:'folder'},
  {id:'trash',parent:'home',name:'Trash',type:'folder'},
  {id:'readme',parent:'studio',name:'README.md',type:'md',bytes:2480,modified:'Today 09:41',content:'# Finder X\n\n> 当前版本：**v0.7.1** · GPL-3.0 开源 · macOS 13+\n> 纯原生 macOS 多分区文件管理器、系统状态与空间清理、AI Agent 管理、剪贴板历史及桌面小组件工具（Swift + AppKit + QuickLookUI + SQLite3 + libarchive + IOKit），支持液态玻璃与深浅色主题切换。\n\n## 安装与使用\n\n- 前往 GitHub Releases 下载最新版 DMG（Apple Silicon / Intel），将 `Finder X.app` 放入「应用程序」。\n- 支持在预览窗口左上角一键切换 **预览 / 源码**，按 `←` `→` 连续切换同目录文件。\n\n```bash\nbrew tap yhy0/finderx https://github.com/yhy0/FinderX\nbrew install --cask yhy0/finderx/finder-x\n```'},
  {id:'roadmap',parent:'studio',name:'Project roadmap.md',type:'md',bytes:8310,modified:'Today 09:22',content:'# Project roadmap\n\nDecember · Review the desktop experience.\n\n1. File workspace\n2. Quick Look and search\n3. Ship a clean release.'},
  {id:'brand',parent:'studio',name:'Brand guidelines.pdf',type:'pdf',bytes:2410000,modified:'Yesterday',content:'Finder X · Design system\n\nBlue is used for active selection. Secondary text is quiet, and controls follow the native Mac hierarchy.'},
  {id:'hero',parent:'studio',name:'Hero concept.png',type:'image',bytes:4800000,modified:'Yesterday',visual:'mountain'},
  {id:'notes',parent:'studio',name:'Client notes.txt',type:'text',bytes:1320,modified:'Dec 24',content:'Review the landing page with the team.\n\nMake the app the hero. Use the real interface, not a decorative mockup.'},
  {id:'theme',parent:'studio',name:'Theme.swift',type:'code',bytes:12500,modified:'Dec 23',content:'import AppKit\n\n// Liquid Glass surface tokens\nstruct Theme {\n    let accent = NSColor.controlAccentColor\n    let cornerRadius: CGFloat = 12\n    let blurRadius: CGFloat = 28\n}\n'},
  {id:'assets',parent:'design',name:'Assets.json',type:'code',bytes:3200,modified:'Today',content:'{\n  "theme": "liquidGlass",\n  "panes": 4,\n  "spacing": [4, 8, 12, 16, 24]\n}'},
  {id:'preview-html',parent:'design',name:'Landing.html',type:'html',bytes:4820,modified:'Today 10:15',content:'<!DOCTYPE html>\n<html lang="zh-CN">\n<head>\n  <meta charset="utf-8" />\n  <title>Finder X Preview</title>\n</head>\n<body>\n  <article class="card">\n    <span class="badge">Safe Preview · Scripts Blocked</span>\n    <h1>Finder X Liquid Glass</h1>\n    <p>离线安全渲染 HTML，支持一键切换源码视图。</p>\n  </article>\n</body>\n</html>'},
  {id:'poster',parent:'design',name:'Poster.png',type:'image',bytes:1200000,visual:'ocean',modified:'Today'},
  {id:'wall',parent:'references',name:'Alpine reference.jpg',type:'image',bytes:6800000,visual:'mountain',modified:'Dec 20'},
  {id:'delivery-note',parent:'delivery',name:'Release notes.md',type:'md',bytes:4200,modified:'Today 10:03',content:'# Release notes · v0.7.1\n\n- 新增 Markdown / HTML / 脚本空格增强预览\n- 支持 `←` / `→` 同目录连续切换预览\n- 支持 `libarchive` 免解压查看压缩包目录'},
  {id:'release-script',parent:'delivery',name:'release.sh',type:'script',bytes:1940,modified:'Today 09:58',content:'#!/usr/bin/env bash\nset -euo pipefail\n\n# Build Universal macOS binary\nAPP_VERSION="0.7.1"\necho "Building Finder X ${APP_VERSION}..."\nswift build -c release --arch arm64 --arch x86_64\ncodesign --deep --force --options runtime "Finder X.app"'},
  {id:'mock',parent:'delivery',name:'Preview.png',type:'image',bytes:3410000,modified:'Yesterday',visual:'ocean'},
  {id:'zip',parent:'delivery',name:'Review package.zip',type:'archive',bytes:18200000,modified:'Dec 24',entries:[
    {name:'Finder X.app/',size:'14.8 MB',kind:'dir'},
    {name:'README.md',size:'2.2 KB',kind:'md'},
    {name:'release.sh',size:'1.9 KB',kind:'script'},
    {name:'Assets/AppIcon.icns',size:'1.4 MB',kind:'image'},
    {name:'Checksums.sha256',size:'420 B',kind:'text'},
  ]},
  {id:'draft1',parent:'drafts',name:'First draft.txt',type:'text',bytes:680,modified:'Dec 24',content:'A work in progress.'},
  {id:'dmg',parent:'downloads',name:'Finder-X-demo.dmg',type:'archive',bytes:59000000,modified:'Dec 22'},
  {id:'old',parent:'downloads',name:'Old project.zip',type:'archive',bytes:250000000,modified:'Nov 02'},
  {id:'duplicate1',parent:'downloads',name:'Alpine copy.jpg',type:'image',bytes:6800000,visual:'mountain',duplicate:'wall',modified:'Dec 20'},
  {id:'shot',parent:'desktop',name:'Screenshot.png',type:'image',bytes:2100000,visual:'dunes',modified:'Today'},
  {id:'image1',parent:'pictures',name:'Quiet coast.jpg',type:'image',bytes:3400000,visual:'ocean',modified:'Dec 19'},
  {id:'image2',parent:'pictures',name:'Desert light.jpg',type:'image',bytes:1900000,visual:'dunes',modified:'Dec 19'},
];
export const cloneFiles = () => initialFiles.map(f=>({...f}));
export const typeNames = {folder:['文件夹','Folder'],md:['Markdown','Markdown'],html:['HTML 网页','HTML'],script:['Shell 脚本','Shell script'],pdf:['PDF 文稿','PDF'],image:['图像','Image'],text:['文本文稿','Text'],code:['源代码','Source code'],archive:['压缩包','Archive']};
export const clipItems = [
  {id:'c1',type:'text',source:'Codex',title:'Make the app the hero.',content:'Make the app the hero. Use the real interface, not a decorative mockup.',time:'09:41'},
  {id:'c2',type:'image',source:'Preview',title:'Alpine reference.jpg',visual:'mountain',time:'09:32'},
  {id:'c3',type:'file',source:'Finder X',title:'Project roadmap.md',content:'~/Documents/Studio/Project roadmap.md',fileId:'roadmap',time:'09:20'},
  {id:'c4',type:'color',source:'Design',title:'#0A84FF',content:'#0A84FF',time:'09:02'},
  {id:'c5',type:'text',source:'Terminal',title:'git status --short',content:'git status --short',time:'08:54'},
];
export const diffInitial = [
  {id:'a',name:'Assets.json',left:'21 B',right:'43 B',state:'changed',leftText:'{"version":1}',rightText:'{"version":2}'},
  {id:'b',name:'README.md',left:'2.2 KB',right:'2.4 KB',state:'changed',leftText:'# Finder X\nOld description',rightText:'# Finder X\nNew description'},
  {id:'c',name:'Theme.swift',left:'12.5 KB',right:'12.5 KB',state:'same'},
  {id:'d',name:'Release notes.md',left:'4.2 KB',right:'4.8 KB',state:'changed',leftText:'0.7.0',rightText:'0.7.1'},
  {id:'e',name:'App.swift',left:'8.5 KB',right:null,state:'left'},
  {id:'f',name:'Launch manifest.md',left:null,right:'3.2 KB',state:'right'}
];
export const cleanupData = [
  {id:'cache1',cat:'dev',name:'Xcode DerivedData',path:'~/Library/Developer/Xcode/DerivedData',bytes:2400000000,safe:true},
  {id:'cache2',cat:'dev',name:'Homebrew downloads',path:'~/Library/Caches/Homebrew',bytes:830000000,safe:true},
  {id:'cache3',cat:'browser',name:'Browser disk cache',path:'~/Library/Caches/Browser',bytes:620000000,safe:true},
  {id:'cache4',cat:'apps',name:'Application cache',path:'~/Library/Caches/DemoApp',bytes:420000000,safe:true},
  {id:'cache5',cat:'logs',name:'Old application logs',path:'~/Library/Logs/DemoApp',bytes:180000000,safe:true},
  {id:'cache6',cat:'dev',name:'Active development build',path:'~/Projects/Studio/.build',bytes:1200000000,safe:false,blocked:true},
  {id:'cache7',cat:'apps',name:'App runtime data',path:'~/Library/Application Support/DemoApp',bytes:590000000,safe:false,blocked:true},
];
export const agentData = {
  prompts:[{name:'Review current changes',provider:'Codex',detail:'Recent user prompt · today',content:'Review current changes and verify the real entry points.'},{name:'Improve the spacing',provider:'Claude',detail:'User prompt · yesterday',content:'Preserve the native glass and make the layout more readable.'}],
  skills:[{name:'design-review',provider:'Claude',detail:'Skill · independent configuration',content:'# Design review\nInspect real UI layouts, verify contrast, and preserve native behavior.'},{name:'file-workflow',provider:'Codex',detail:'Skill · linked to ~/.agents',content:'# File workflow\nValidate normal, error, cancel and recovery paths.'},{name:'code-review',provider:'Gemini',detail:'Skill · independent configuration',content:'# Code review\nRead-only example skill.'}],
  rules:[{name:'AGENTS.md',provider:'Codex',detail:'Rule · independent configuration',content:'# Agent instructions\nUse real source files. Test real entry points. Preserve user data.'},{name:'CLAUDE.md',provider:'Claude',detail:'Rule · linked',content:'# Project instructions\nKeep the UI native and accessible.'}],
  mcp:[{name:'filesystem',provider:'Claude',detail:'MCP · example configuration',content:'{\n  "mcpServers": {\n    "filesystem": { "command": "example", "args": [] }\n  }\n}'},{name:'browser',provider:'Cursor',detail:'MCP · example configuration',content:'{\n  "name": "browser",\n  "enabled": true\n}'}],
  artifacts:[{name:'Review summary.md',provider:'Antigravity',detail:'Artifact · 17 KB',content:'# Review summary\nNo local files or agent settings are accessed by this demo.'},{name:'Design notes.md',provider:'Codex',detail:'Artifact · 8 KB',content:'# Design notes\nKeep the focus on the product.'}]
};
export const processData = [
  {name:'WindowServer',mem:430,cpu:16.4,pid:380},{name:'Finder X',mem:252,cpu:7.2,pid:2100},{name:'Safari',mem:351,cpu:5.3,pid:2112},{name:'Terminal',mem:88,cpu:2.1,pid:2130},{name:'Preview',mem:77,cpu:1.0,pid:2211},{name:'SystemUIServer',mem:57,cpu:0.4,pid:332}
];
export const formatSize = n => n==null?'—':n>=1e9?(n/1e9).toFixed(n%1e9?2:0)+' GB':n>=1e6?(n/1e6).toFixed(1)+' MB':n>=1e3?(n/1e3).toFixed(0)+' KB':n+' B';
export const treeSize = (files,id) => {const f=files.find(x=>x.id===id);if(!f)return 0;if(f.type!=='folder')return f.bytes||0;return files.filter(x=>x.parent===id).reduce((sum,x)=>sum+treeSize(files,x.id),0)};
export const moveAllowed=(files,id,parent)=>{if(id===parent)return false;let p=parent;let seen=new Set();while(p&&!seen.has(p)){if(p===id)return false;seen.add(p);p=files.find(f=>f.id===p)?.parent}return true};
export const pathTo=(files,id)=>{let result=[],seen=new Set();let p=id;while(p&&!seen.has(p)){seen.add(p);const f=files.find(x=>x.id===p);if(!f)break;result.unshift(f);p=f.parent}return result};
