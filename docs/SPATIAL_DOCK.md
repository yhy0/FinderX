# Spatial Dock · 空间感知 Dock（实验原型）

目标：每屏按实际屏幕及当前普通桌面窗口归属展示应用；默认保留原生 Dock、不添加录屏权限。模式默认关闭：关闭／仅多屏启用／所有普通桌面；后者包含单屏虚拟桌面和多屏。可选「替代系统 Dock」使用独立可逆租约，仅在空间 Dock 就绪时隐藏原生 Dock。设置 → Dock 与窗口 → 空间感知 Dock（实验）。

## 常驻组件和播放器

在「设置 → Dock 与窗口」启用空间感知 Dock，再打开「常驻组件」勾选「正在播放」。也可以在 Dock 上右键固定、隐藏或恢复自动显示。两个位置共用一份设置，默认保留原来的选择。

- 可以从正在播放、文件传输、文件暂存架、Agent 应用、日历和系统压力中选两项。选满后可直接替换其中一项。拖动组件左侧图标调整顺序。常驻项保留在每个普通桌面的 Dock 上，自动项跟随操作屏幕。可用宽度低于 560 点时只保留排序靠前的一项，低于 320 点时优先保留应用入口。
- 在「设置 → Dock 与窗口 → 音乐显示样式」或音乐胶囊右键菜单可选择智能（默认：自动活动紧凑、常驻活动详细）、紧凑（108pt）和详细（172pt，显示播放器提供的真实曲名和歌手）。显示样式与是否常驻独立，窄屏仍自动收起，三种样式均可悬停展开至 230pt。悬停在唱片或文字上会展开上一首和下一首，直接点击播放键无需等待展开。暂停时唱片和波形停下，曲目信息保留。退出播放器后保留一个可点击的入口。自动模式在暂停约 8 秒后收起。
- QQ 音乐需要 Finder X 已获「辅助功能」权限。后台只读取可信的播放信息：11.11.1 原生播放控制栏，以及 11.12.0 已验证主窗口底部、精确命名的「当前播放」卡片（歌名、作者和辅助提示相互印证，且存在播放状态、下一首和进度结构）；不读取普通网页内容、歌单或歌词。显式控制仍走已验证的原生播放菜单/控制栏。优先使用变化通知，配合 CoreAudio 进程输出状态和 Dock 现有的刷新周期，适应连续切歌、输出设备切换和控制栏重建。无须录屏或录音。
- 本机 QQ 音乐 11.11.1 播放控制栏与新版 11.12.0 已验证卡片均可读取曲名、歌手和播放状态；目前未验证可靠的封面、时长和播放位置。缺少封面时显示黑胶唱片，波形表示播放状态。只有播放器提供有效时长和位置时才显示可拖动的进度条。Apple Music 和 Spotify 的后台查询只使用已运行且已授权的播放器。
- 系统压力活动为 44pt 同心细环，从外到内对应 CPU、RAM、GPU；以系统强调色与中性墨色混合成同系三种明度，非三种品牌色。常驻只显示环，悬停至174pt以三列、两行共同基线显示精确百分比，不再挤三行小字。系统压力独立采用适应深浅外观的半透明内嵌材质与可读字色，音乐黑胶及其它即时活动样式保持原样；原生 Dock 玻璃仍是唯一折射层。未知是虚线和「—」，与真实0%区别；持续压力/严重异常改变外框，详细压力/散热保留在 tooltip/AX，点击打开性能面板。固定、取消、重新固定压力与日历即时协调实时数据提供器，重排不重复订阅；在已有共享采样周期内，仅常驻/报警时请求真实内存及 GPU 数据，普通后台压力检查不增加进程、磁盘或 SMC 扫描。
- 播放器和活动共用 Dock 的玻璃轨道。切歌与暂停只更新原来的控件。悬停展开时文字和按钮保持原比例，按下时以屏幕上实际显示的位置判断。遵循系统「减少动态效果」和「降低透明度」设置。

## 多桌面切换

切换普通桌面时，Dock 等待系统确认目标桌面与可见窗口，再从当前画面开始过渡。过渡使用桌面变化通知，并辅以独立低成本的原生 Space 身份检测，以避免迟到或漏通知；无法获知触控板手势的实时进度。

- 仅切换桌面的显示器播放方向性反光。方向根据该屏幕的桌面排列确定，无法判断方向时从中心亮起。刷新曲名、进度或系统数据不会重播反光。
- 旧图标在 150 毫秒内缩小淡出，新图标从来向轻轻上浮。玻璃、分隔线、保留的图标和播放器用 260 毫秒滑到新位置，玻璃上的反光约 400 毫秒后消散。图标与文字保持原比例。
- 快速反向切换时，从各控件当下可见的位置继续移动。正在退出的图标可以直接回到原来的位置。布局改变期间暂时停止命中，当前位置稳定后恢复点击。
- 开启「减少动态效果」时直接更新目标排列。「降低透明度」或「增强对比度」会关闭额外的反光。全屏边缘唤出时采用同一份全局运行应用入口（跨桌面及显示器去重、保留固定项和资源）。按实测可用宽度选 48–32pt 最大可容纳图标，优先显示全部真实入口；仅真正超宽时保留 30pt 无放大三点溢出。紧凑活动控件始终可用，悬停扩展仅使用剩余空间。点击走原生打开而非搬移至全屏；普通桌面的独立窗口范围和应用图标原有大小保持不变。

## 架构

- `SpatialDockWindowIndex`：共享一次 Core Graphics 公开窗口元数据枚举（PID、窗口 ID、几何、层级），不取得屏幕图像或窗口标题。仅可见应用、普通层级窗口；标题在用户主动打开窗口菜单后才按需通过 AX 读取、不记录。AX 有超时、代际与进程启动身份检查，跨屏/同几何多窗口不能被唯一匹配时不执行动作。窗口索引本身不用私有 SkyLight/CGS、进程注入、Dock 重启或修改屏幕可用区；可选替代租约在开关时重载 Dock。
- `SpatialDockPolicy`：在 Quartz 坐标系按窗口与显示器重叠面积归属，同一窗口唯一归属；跨屏接缝保留 8% 面积回差。每屏按 PID 分组，同一应用在多个屏幕的窗口彼此独立；同屏图标保持稳定顺序，外部拖动后及时更新。
- `SpatialDockController`：按需观察显示器、Space、应用及鼠标松手通知，120ms 合并事件，2s 容错刷新（后台队列），不在全局监听鼠标移动。停用、仅多屏模式切回单屏、睡眠、锁屏、退出释放面板、计时器、事件监视及缓存。显示器变化清空旧归属，普通桌面切换按稳定快照增量提交。原生全屏及不确定的完整屏幕覆盖窗口保守隐藏。
- `SpatialDockBarView`：现有 `GlassSurfaceView(.floatingPill)`，AppKit 原生图标和非激活面板；连续余弦径向放大（最大 2.15 倍），邻项以固定 8pt 图标边距让位，48pt 图标在 64pt 玻璃轨道上从同一底线向上放大，独立运行指示点保持 4pt；图标及玻璃宽度从 presentation layer 重定向 CA 变换，无自建逐帧时钟、动态整窗截屏或逐帧模糊。缩放仅响应面板内指针，减少动效时保持原尺寸；多项溢出菜单。真实命中区域与当前可见图标层对应。
- 单窗口图标点击精确切换；已是该进程焦点窗口时才原生最小化（非全屏）；多窗口菜单仅列本屏可唯一解析的窗口；本功能自己最小化且经 AX 确认的窗口留在原屏，恢复也仅操作同一 AX 句柄；不可识别则保守不操作。没有全局应用隐藏或跨屏聚焦兜底。

## 已知边界

这是窗口级空间栏，默认伴随原生 Dock 略抬高以避免抢占系统边缘；可选替代模式回到底部。已支持固定应用、本地文件/文件夹、废纸篓及即时音乐活动。不承诺完全复刻 Genie 落点、任务栏保留空间、全屏/Stage Manager、所有通知角标。未通过本功能最小化的窗口暂不推断屏幕归属；其它 Space 不显示。用户在同一应用的不同屏幕窗口交错布局时，不能唯一确定的 AX 窗口不执行动作。后续实机验收还需确认外部最小化跟踪和物理多屏拖拽。

## 测试

窗口恢复、窗口速览和拖拽现在统一检查 AppKit 窗口号。0.6.9 的一次主线程崩溃发生在 `SpatialDockWindowIndex.activateScopedApp`，当时 `windowNumber` 为 4,294,967,296，超出了 `CGWindowID` 的取值范围。现在跳过不能精确转换的值，避免崩溃或误选其他窗口。边界值测试在 `SpatialDockScopeTests`。

具备 XCTest 的开发环境可以分开运行以下检查。播放器交互使用本地模拟曲目和非激活面板，最后一项只读检查已运行的 QQ 音乐，不发送播放命令。

```sh
swift test --jobs 4 --filter 'SpatialDock|SpatialQQMusic|SharedDockHover'
FINDERX_SPATIAL_DOCK_RAIL_LIVE=1 FINDERX_DOCK_ACTIVITY_PERF=1 swift test --jobs 4 --filter SpatialDockMediaPillTests
FINDERX_SPATIAL_DOCK_RAIL_LIVE=1 swift test --jobs 4 --filter SpatialDockDesktopMotionTests
FINDERX_QQ_MUSIC_READONLY=1 swift test --jobs 4 --filter SpatialQQMusicTests
```

`SpatialDockDesktopMotionTests` 用原生面板重放桌面成员变化，包含快速往返、等宽重排和跨屏方向判断。它检查可见坐标、旧图标回收、播放器复用和命中恢复。指标记录显示回调间隔与主线程提交耗时，系统最终呈现的帧率还会受到窗口合成和当前机器负载影响。

联合压测可运行 `FINDERX_COMPOSITE_SECONDS=90 bash Tests/run_benchmark.sh --workflows`。先验证各流程，再依次运行基础负载与联合负载。后者同时滚动 2,400 项文件列表、更新临时文件、切换 Dock 成员、播放桌宠动画和刷新系统状态，还会扫描隔离缓存、统计目录空间、搜索定位文件、翻动剪贴板、计算表达式和回放蓝牙信号。重扫描沿用应用的串行调度。所有写入使用临时数据，测试不会清空废纸篓、连接设备、锁屏或切换真实桌面。需要长时间复测时，`bash Tests/run_benchmark.sh --soak` 默认运行 30 分钟联合负载。

`swift test --jobs 4 --filter SpatialDockTests`：合成三屏（含左侧和上方负坐标）、跨屏窗口、稳定顺序、最小化归属、碰撞保护、连续放大、溢出面板及默认关闭。

`FINDERX_SPATIAL_DOCK_LIVE=1 swift test --jobs 4 --filter SpatialDockTests`：真实 Mac 公开 WindowServer 元数据采样，30 次、8 个窗口，P50 4.76ms/P95 14.81ms（2026-12-25 单屏 120Hz）。这是后台元数据查询时间，非帧率或完整 App CPU/RSS。实际多显示器和签名 App 的 AX 操作仍需验收。

`FINDERX_SPATIAL_DOCK_LIFECYCLE=1 swift test --jobs 4 --filter SpatialDockTests/testLiveEnabledModeStartsAndStopsNativePanel`：可选隔离测试域真实面板生命周期，只显示并关闭，不执行任何外部窗口动作或修改磁盘偏好。

隔离验证：从 HEAD `2f14c52` 复制源码并仅合入 Spatial Dock 模块与四处接线；避免影响并行进行中的 Gemini 暂存/动画改动。Mac 实际 1 块 1728×1117pt / 120Hz 显示器。实机原生面板试用入口显示 1 块面板，停止后面板/采样 timer/鼠标监视均归零，偏好仍关闭。专项 26 项零失败；真实采样复测 30 次，8 个窗口，P50 1.49ms/P95 7.41ms。未更换已安装 App、未执行用户窗口的 AX 切换或真实最小化、未录屏。尚不能声称实际合成稳定 120fps、物理多屏验证或资源全链路实测完成。

## 原生比例及性能迭代（21:00–21:18）

- 用户实际截图确认初版图标相对玻璃过小、运行点错误在上方、1.38 倍放大不够明显；修改成 48pt 静态、64pt 玻璃、2.15×（最大 103.2pt），固定 8pt 图标几何间隔和 12pt 玻璃首尾留白（图标自身透明像素不计入几何边距），底线 y=10pt、独立运行点 y=3pt。放大的图标可超过玻璃上沿，不再被其剪裁。只有进入/离开时改变小面板外框；空白上方不作为图标命中区域。保留 Reduce Motion。
- 首版 8 图标实际原生面板 120.00 callback/s，P95 8.38ms；24 图标 94.17 callback/s，P95 25.58ms；真实静置 CPU 0.56%（单核）、关闭 0.06%。这些是 CADisplayLink 机会和进程 CPU，不是 GPU 实际提交帧率。后续测试确认系统整体 WindowServer CPU 高波动（15–93%），不同轮原始 callback 数不能简单归因于代码。
- 原生比例初版实际 CA backing layer 的 anchor 为左下角，位置补偿导致放大底边错移 27.6pt；改为按照真实 layer.anchorPoint 计算位移，实际 presentation frame 验证最大图标 103.2pt、底边 10.0pt、指示点 3.0pt。固定图标间距、玻璃首尾贴合也加入实测断言。图标源提前生成 256×256 有界缓存，动画合成中不生成原始大图。
- 性能实验可重跑：`FINDERX_SPATIAL_DOCK_PERF=1 FINDERX_WINDOWSERVER_PID=$(pgrep -x WindowServer | head -1) swift test --jobs 4 --filter SpatialDockMotionBenchmarkTests`。真实静置/关闭和 8/24 图标原生渲染分别测量；合成指针样本直接进入测试面板，不移动真实鼠标、不执行真实窗口切换、不采集屏幕像素。WindowServer 数字是全系统的累计 CPU/RSS 差分，不可扣出本功能专属用量。多物理屏、实际视频呈现与主 App 长驻资源仍需另行验收。

最终原生几何与压力复测（21:17–21:19，隔离 HEAD + Spatial Dock）：
- 图标位置/边距/指示点的原生 presentation layer 断言通过（8 和 24 图标，不依赖理论几何；2.15×、实际 103.2pt、底线 10.0pt、点 3.0pt、固定 8pt 间隙、玻璃边缘 12pt、点与图标中心一致）。空白透明上方不命中。
- 玻璃从改变 AppKit frame 改为固定原生材质布局上的合成层宽度变换：8 图标指针更新 P95 **5.224 → 0.526ms**，8 图标连续放大 CPU **25.43% → 8.74%**（单核，独立两轮，其他系统负载有变化）；最终回调 118.50/s、P95 18.23ms，24 图标 101.94/s、P95 19.56ms，不能宣称每帧稳定 120Hz。静置真实 Dock CPU 0.45%，关闭 0.07%。基线其他进程 WindowServer 整体 CPU 约 58–77%，非 Dock 独占成本。
- 资源清理：源图标用有界 256px CGImage，关闭/移除清空图标 backing contents、动画、点击闭包及 tracking area，断开原生玻璃宿主，限按屏所需缓存。实际 6 次开关 footprint 18.11→18.53 MiB（+0.42 MiB），先前每次约 +4 MiB 的增长不再出现；6 次原生独立 fixture 16.39→16.81 MiB，弱引用面板和图标栏均已释放。该值是隔离 XCTest 进程总 footprint，非安装版 Finder X 的独占内存。未更改实际 Dock 偏好、未替换运行 App。

## 空间感知升级（21:25 用户确认）

- 统一 `SpatialDockMode`，默认 off；旧试验版 Boolean true 迁移为 multipleDisplays，不会传播到单屏。allDesktops 允许单屏普通 Spaces 常驻，多屏仍按每个显示器当前普通桌面的实际窗口过滤。无系统 Dock 偏好修改、无私有 Space ID、无 SIP/注入/录屏。
- 原生 Space 通知不包含目标 Space 标识。通知到达立即取消在途 AX 请求和陈旧最小化句柄，现有视觉保持、禁止旧图标点击；在至少 280ms 过渡门槛内，连续两个相隔至少 100ms 的相同窗口身份+显示器归属+全屏阻塞集合才提交。忽略 Z 序变化；快速连续切换重新开始代际。120ms 重试限 1.2s，仍不确定时隐藏陈旧控件并恢复 2s 容错刷新。共享图标保留对象和稳定顺序，变更屏幕用局部 180ms 合成层移位/短淡入退场；未变化屏幕不重建面板。切换期间不可点击陈旧图标，变化屏幕额外等局部退场完成才恢复交互。
- 普通桌面 vs 原生全屏：仅对完整覆盖屏幕或符合全屏 Split View 候选的窗口，在后台限时读取有唯一几何匹配的公开 AXFullScreen 属性。明确 false 的最大化或平铺窗口不隐藏 Dock；明确 true 的对应屏幕隐藏；不可判断时仅完整覆盖该屏保守隐藏，半屏平铺不凭几何推断。候选证据短期缓存并随 Space/显示变化失效，普通窗口不做持续 AX 探测。面板不设置 fullScreenAuxiliary。不会获取其他 Space 的所有窗口或私自重建系统 Mission Control；之前本地最小化句柄在 Space 更换时主动弃用，宁可不显示也不误切到旧桌面。
- 实机单屏 120Hz、测试进程模式 allDesktops 启用后直接显示 1 个面板（不是 preview）；本进程发送原生名称的 Space 切换通知验证观测链路，过渡期间 0 个可交互面板，稳定后恢复 1 个，关闭清理。不主动切换用户真实桌面或进入真实全屏，也未获得其他物理屏幕；实际系统桌面滑动/全屏退出与外接显示器仍需用户实机试用。原始固定图标设置暂不因无法获取稳定 Space ID 而虚构桌面编号或绑定。
最终隔离专项 33 项（32 通过、1 opt-in 跳过），全量 301 项（281 通过、20 opt-in 跳过），零失败；遗留 Boolean 迁移、非法模式安全关闭、三种启用范围、全屏证据/普通平铺、跨屏归属稳定、连续 Space 通知去陈旧、共享视图身份及过渡期间点击隔离均有回归。并行 Gemini 工作区仍独立修改暂存相关模块，本次在 HEAD + Spatial Dock 改动隔离源码编译，未覆盖其文件、未发布或安装。

## 固定入口与即时活动（21:38 用户确认）

- 一个统一 rail：全局固定 App ｜本屏当前普通桌面窗口｜即时活动（正在播放）｜全局固定文件/文件夹与废纸篓。使用路径/无歧义 bundle ID 匹配固定 App 与本屏实际窗口并合并，不重复图标；未运行固定项无点，在其他空间运行显示次要点，明确选择「前往已打开的应用」才由原生激活（可能切换 Space）。本屏窗口仍按既有 AX 唯一匹配，仅操作本屏句柄。
- 初次真实启用时，通过公开 CFPreferences 只读兼容解析未文档化的 `com.apple.dock/persistent-apps` / `persistent-others`，包括系统 Finder、用户原有顺序、文件夹/文件及右侧内置废纸篓。实机得到 9 个应用入口（含 Finder）和 2 个文件夹，不输出私人路径。独立 `FinderX.spatialDock.pins.v1` 本地偏好；首次导入后自定义不被系统列表覆盖，空列表视为用户明确取消全部固定。（当前正式模式首次导入后直接写入本栏独立配置；已移除临时试用入口。）右键固定/取消，原生拖动会话用于本栏排序及固定动态 App，从 Finder 拖入文件 URL 验证类型并添加引用，不移动或删除原件。废纸篓仅打开，绝不因为拖入栏而删除。多项溢出保留可操作菜单。
- 媒体：`SpatialDockMediaService` 复用原 HUD 的 Apple Music/Spotify 分布式通知，两种订阅共享唯一监听。HUD 仍保持通知式行为；只有 Dock 首个订阅尝试在已有 Automation 权限时读取正在播放状态，未经用户点击不弹权限请求、不启动播放器、不新增持续轮询。实际点击走受限 AppleScript 命令、只针对仍运行的白名单播放器；本机 Music 脚本字典验证 playpause/next/previous/player position，Spotify 未实机播放验证。音轨时长/进度只有已知真实数据才显示/寻址。Apple Music 本地授权 artwork 或通知携带的有限图片可缩至 96px，缺失时回退播放器图标，不请求外部图片、音频或私有 MediaRemote；小波形是状态形变（不是实时音频分析）。
- 自动模式下胶囊从 108pt 扩展至 230pt，暂停约 8 秒后收起。常驻模式下默认宽度为 172pt，空间不足时收窄至 108pt，暂停后仍然显示。支持上一首、播放/暂停、下一首及可用的进度定位。本栏所有项使用固定 8pt 图标边距、原生玻璃外框合成，以及原视觉命中坐标上的动画/控件逆映射；媒体宽度只在状态切换和悬停时变化。
- 验证：实机只读真实导入 9 app + 2 resources；原生合成 fixture 媒体 108→230pt，模拟点击成功派发 toggle（不是实际播控，未暂停用户音乐）。导入解析/独立持久化/固定和动态合并/同区排序/外部 URL 粘贴板/溢出/媒体状态及参数/本地图像限幅/混合栏几何、现有 Space 与原生 Dock 行为均有专项测试。实体 Finder 拖放、实际应用 Automation 授权、Spotify 与多物理显示器仍待安装版体验。并行 Gemini 的未完成文件不覆盖、不安装、不提交。

最终混合栏原生性能：固定项 + 本屏窗口 + 音乐胶囊的 4 秒持续指针扫动第一轮 85.94 次显示回调/s（重复掠过胶囊会频繁改变面板尺寸）。加入 130ms 有意悬停门槛、快速经过不展开；外框复用原有合成层变换。复测 120.00 callback/s、P95 8.65ms，指针更新 P95 0.555ms，测试进程 CPU 6.79%（单核），footprint 19.94→20.33 MiB。真实原生测试胶囊 108→230pt，形变中按实际可见坐标逆映射，模拟播放/暂停点击正确到达一次；未向真实播放器发送命令。上述仅是单屏显示回调率、测试进程资源而非呈现帧率或已安装 App 独占资源。

## 合并工作区验收（22:22）

- 合入双方全部代码变化后的真实工作区：`swift test --jobs 4` 共 320 项，298 通过、22 个显式 opt-in 跳过、0 失败。修复用量卡片继承 final class、折叠暂存架悬停接口及缩略图身份类型的编译问题；缩略图清空时使旧异步结果失效。
- `FINDERX_MOTION_BENCHMARK=1 swift test --jobs 4 --filter MotionWorkspaceBenchmarkTests`：实机发现连续弹簧引入分屏反转位置跳变及输入遮罩超时；使用已捕获的实际 presentation 几何作为起点，保留有界速度继承并将物理弹簧加速至 0.28 秒交互预算，恢复原生分屏稳定布局与点击释放；专项全部断言通过。120Hz 压力轮回调：静置 116.85/s、布局/聚焦 79.87/s、目录/视图 85.15/s；此轮系统其他进程及旧安装版 Finder X 负载明显，不能归因于新代码或承诺稳定 120Hz。
- `FINDERX_SPATIAL_DOCK_RAIL_LIVE=1 swift test --jobs 4 --filter SpatialDockRailTests` 单独重测 11/11 通过：120.00 callback/s、P95 8.40ms、指针 P95 0.664ms、CPU 9.63% 单核、测试进程 footprint 23.24→23.58 MiB；确认原生导入 9 app + 2 resources、胶囊 108→230pt、模拟播控动作派发。真实外部播放器控制和多物理屏仍未验证；不修改已安装 App。

## 原生 Dock 临时替代（23:00–23:05）

参考 [Tungsten Edge](https://github.com/moonbai-studio/tungsten-edge)（调研版本 d6a0d52）：利用 `autohide=true` 与有限的长唤出延迟（999 秒）避免原生 Dock 与第三方栏冲突，再重载 Dock。其恢复默认操作会将自动隐藏关闭、删除原唤出延迟、重置弹跳，可能不符合用户原值。对方 GPL-3.0，Finder X 为 MIT；本实现独立编写，只借鉴系统偏好机制，不复用其源码。

- 设置 → Dock 与窗口 → 空间感知 Dock → **替代系统 Dock**（默认关闭）。需要已启用持久空间 Dock、辅助功能授权、非沙盒环境且普通屏幕均已有可见栏；右键栏内项目可直接恢复。正常 Space/原生全屏切换不反复重载，单屏回落、取消开关、关闭空间 Dock、退出均释放租约。自绘栏在替代状态靠屏幕底线 8pt，恢复伴侣模式时回到原位置；0.20 秒过渡中暂时禁用命中，结束恢复，遵循 Reduce Motion。
- 独立 `SpatialNativeDockLease`：只处理 `autohide` 与 `autohide-delay` 两键，保留精确的原始布尔、数值与缺键状态。写前原子记录，文件锁防止多实例抢占，批量修改后只重启 Dock 一次；读取确认、部分失败回滚，恢复失败保留日志，下次启动补偿。没有改固定项目、位置、缩放、最小化动画等其他系统配置。系统没有公开的实时修改唤出延迟或保留工作区 API，仍会有一次短暂系统 Dock 重载；不能承诺原生 Dock 真正被卸载或接管系统工作区。
- 轻量 headless 子进程持有租约，阻塞等主进程管道 EOF（0 定时器）；正常退出/崩溃/SIGKILL 同样触发恢复。如果守护进程自身异常结束，主进程立即尝试恢复一次；双进程均异常中断则在下次启动依据磁盘日志修复。用户通过系统设置或 ⌥⌘D 改变相关偏好时，原有刷新周期低频后台识别并释放租约，绝不反复强制覆盖用户修改。
- 实机 Mac 原始设置为 `autohide=0, autohide-delay=999`。普通释放和独立测试父进程 SIGKILL 两轮均验证：设为 `1,999`、原生 Dock 真正消失；结束恢复 `0,999`、原生 Dock 可见、恢复记录已清除。底部 900×82pt 局部截屏核实了隐藏→恢复，而不只检查偏好值。守护进程等待时 CPU 0.0%（单次采样），RSS 9,632 KiB。当前系统已恢复测试前状态。未替换安装版、未改变实际空间 Dock 开关；多物理屏和用户实际 Settings 点击还需安装版验收。
- 回归：8 项租约、异常恢复、缺键、外部覆盖、权限/屏幕覆盖门槛测试；全量 328 项，306 通过、22 个 opt-in 跳过、0 失败。另有实机 rail 几何切换/输入恢复测试；合并专项 19/19 通过，静态伴侣位置→原生替代底线 8pt→伴侣位置，两个方向点击恢复正常。混合栏本轮 119.50 callback/s、P95 19.18ms，CPU 8.94%，测试进程 footprint 23.17→23.52 MiB。

## 点击恢复：Stage Manager（23:17–23:24）

用户报告图标在鼠标经过时放大，但点击 App 无响应。实际 Mac 已开启台前调度（Stage Manager）。读-only 诊断当前可见的六个 App：微信、ChatGPT、Warp、Finder X、Finder 的 Quartz CG 窗口是左侧约 100–150pt 缩略卡片，而 AX 返回原始约 900–1500pt 窗口；旧 8pt 坐标匹配因此失败。实际 Finder 的 NSRunningApplication.launchDate 为 nil、但同用户 proc_pidinfo 可取得有效进程启动时间。两条都是实机复现的失败原因。

- 参考 Tungsten Edge 调研提交 d6a0d52 的 AXWindowIDBridge、AccessibilitySource：它用 CGWindowID、AX 句柄缓存和私有 SkyLight 前置/make-key 激活。Finder X 独立实现一个按需、动态符号解析的只读 `_AXUIElementGetWindow` ID 桥，仅意图点击时查询。当前 macOS 27.3.1 实机七个标准窗口均成功关联到准确 CG ID（包含被台前调度缩小的卡片）；不依赖私有 SkyLight 激活、SIP 变化或模拟输入。符号缺失/调用失败时使用公开唯一几何匹配；有明确 ID 时不允许按几何切错窗口。
- 进程身份在 launchDate 缺失时使用 kernel start stamp，保持 PID 复用防御。精确选择后使用 AXMain、AXFrontmost、AXRaise，并在后台有界确认真正的前台和焦点窗口；日志记录选择、无匹配及焦点结果（PID/ID/计数，不记录窗口内容/标题）。仅针对显式 App 图标点击、且全部可见窗口确实在同一个显示器时允许应用级降级；右键窗口精确选择不得跨屏或回退到任意兄弟窗。固定 App 没本屏窗口时左键按原生 Dock 直达（有可能切换 Space），右键保留菜单。多窗口组左键直接激活本屏最前可见窗口，右键选择指定窗口；单窗口保留聚焦再点最小化。
- 实机创建临时 A（两个标准窗口）、B（前台）测试 App，A 实际显示为 94×106pt 台前调度缩略窗口；`testLiveStageManagerFixtureActivation` 映射 2/2，激活指定 CGWindowID 后验证实际前台 PID 与 AXFocusedWindow ID 一致（专项全过程 0.165 秒，非单次点击延迟指标）。测试仅操作临时窗口并清理，未改变实际 Stage Manager 或 Dock 偏好；另通过 NSPanel.sendEvent → hitTest → 图标点击回调的原生面板测试，11/11 通过。全量 332 项，309 通过、23 opt-in 跳过、0 失败。当前安装版仍是用户此前构建，需重新构建才能体验新版。

## 原生文件夹堆栈、Finder 去重与系统桌面快捷键（23:25–23:34）

- 实机原生 Dock 的 Downloads 和 Applications 都是 stack（`displayas=0`），非蓝色文件夹；下载按添加日期（`arrangement=2`）、应用按名称（`arrangement=1`），显示偏好分别为 fan / automatic。只读导入这三项；旧独立 pin 存储仅补齐对应文件夹的显示元数据，不重新导入已取消固定的项目，不改变原有顺序。
- `SpatialDockFolderStacks`：在低优先级、有界并发后台读取直接子项，最多 2048 条、350ms 扫描预算、120 个展示项；最多 12 个已固定文件夹事件监听，不递归、不按刷新帧扫磁盘。最多前三个本地图像以 ImageIO 有限尺寸解码，其他使用 macOS 自带文件/App 图标。透明 256px 栅格从后向前堆叠；缓存按文件夹更新，现有 Tile 原地替换图像。Applications 合并 /Applications 与 /System/Applications 的直接子项（含本地化名称），与 Finder 的系统/用户安装应用视图一致。空目录或不可读时保留真实文件夹图标。
- 点击堆栈可快速查看内容：automatic 大组及 grid 使用原生 AppKit transient popover 网格，fan/list 使用现有液态玻璃纵向浏览（不是完全复刻系统的弧线 fan）；内容点击打开，文件夹入口走 Finder X 已有的外部路径打开模式。关闭、切 Space 时释放浮层；原生 Dock 偏好不写入。
- 用户确认不在 Spatial Dock 中展示系统 Finder：基于精确 bundle identifier / 系统路径过滤固定和动态 Finder（不改变原生 Dock 或终止 Finder）。如果旧固定区有系统 Finder 且 Finder X 已经固定，仅删除重复入口；否则在原 Finder 位置以真实 Finder X bundle 替换。已取消 Finder X 固定的用户不会被反复添加。其他 App 不按显示名误过滤。
- macOS 系统本身支持 Control+←/→ 切换 Spaces、Control+↑ 打开 Mission Control、触控板左右滑；本机 79/81 两项原生快捷键已启用。沿用 NSWorkspace.activeSpaceDidChangeNotification 异步查询当前屏幕/Space，切换过程失效旧点击、普通桌面稳定后更新，不注册重复键、不模拟键盘、不接管 Mission Control。系统用户自定义的快捷键也可正常工作；无须模仿 Windows。来源：[Apple 使用多个空间](https://support.apple.com/en-sg/guide/mac-help/mh14112/27/mac/27)、[Apple Dock 中的文件夹](https://support.apple.com/en-mide/guide/mac-help/mchl231f08fb/mac)。
- 验证：实机只读导入两项，2/2 生成内容堆栈预览；Applications 栈首真实为备忘录，与系统原生实机局部截图一致（紫色后层）。18 文件真实 AppKit 网格成功打开及关闭；实机原生名通知 fixture 切换前/后 1 面板且过渡期交互为零（不是实际系统快捷键切换）。临时文件夹直接子项/隐藏过滤、文件监听事件刷新、固定项迁移及精确 Finder 去重通过。全量 337 项，312 通过、25 opt-in 跳过、0 失败；专项实机 6/6。未安装新版本、未修改用户系统 Dock/键盘设置。

## 悬停名称、单普通桌面完整运行列表、真实 Space 归属及崩溃（00:04–00:16）

- 用户附图同时显示原生 Dock 的 25 个运行入口和空间 Dock 的少量入口；不是宽度溢出。旧 `CGWindowList(.optionOnScreenOnly)` 只统计当前正在合成的窗口，台前调度折叠、最小化、隐藏及窗口未打开的 App 因而被漏掉。现场 WindowServer 实际拓扑：单物理屏、2 个普通 Space、6 个原生全屏 Space；此前对「单桌面」按单屏/可见窗口理解不充分。实测普通桌面（Space 切回时）24 个常规运行进程、仅 6 个可见窗口所属 App，但真实当前 Space 归属 19 个 App；另一普通桌面 1 个。真实归属后台样本 4.51ms。原生 Dock 显示所有运行 App，空间 Dock 在多普通桌面时不应该混入其他 Space。
- `SpatialDockSpaceScope`：动态解析可用时的只读 SkyLight 窗口/Space 元数据接口（`SLSCopyManagedDisplaySpaces`、`SLSCopySpacesForWindows`；非公开，缺失时继续使用公开可见窗口路径）。当前普通桌面只有一个且仅一个物理屏时，直接补齐全部 regular running App，包含无窗口应用；原生全屏 Space 不计普通桌面数，进入原生全屏仍不绘制栏。多普通桌面、多屏按实际当前 Space ID、显示器 UUID、App 窗口真实归属补齐，保留原可见窗口组与固定项，空窗口组不是伪造窗口、仍标记运行。每次随原有后台刷新读取、按 PID 批量查询，无新增定时器、无屏幕录制，无私有切桌面或写系统偏好。Space 变化时重新核对拓扑，过渡比较当前 Space ID 和补充归属，避免过渡陈旧点击。
- 点击补充的 App 重新验证实时进程身份和 Scope；优先 AX ID 精确选择当前普通 Space 的实际隐藏/最小化窗口；单屏明确 App 图标点击可在找不到窗口时走系统 app reopen（含无窗口 App），多屏不随意牵动其他窗口。系统 Finder 排除仍按原来的精确识别规则。
- 用户贴的 00:02 SIGTRAP 与机器上的两份 FinderX 当时崩溃报告均在 `com.local.FinderX.spatialDock.windows` 队列，`AXUIElementSetAttributeValue` 进入本进程 AppKit `makeKeyAndOrderFront` 并断言 Must only be used from the main thread。修复：本进程的窗口标题读取、激活/最小化/恢复全走主线程上的真实 NSWindow，后台窗口解析和激活拒绝本进程 PID；外部窗口 AX 串行队列沿用。实机自有测试窗口点击与标题通过主线程，未再引发该断言。AX 执行精确外部窗口的既有方案依旧。
- 悬停名称使用一块原生 toolTip 材质的小圆角气泡带向下指示尖角，跟随真实展示图标几何、名称不携带窗口计数。单个非激活、完全点击穿透的窗口，140ms 有意停留门槛、可见时 100ms 合并定位，跨图标快速扫过不重复创建/移动标签窗口。离开、点击、拖动、切 Space、关闭栏即隐藏/释放；实际 magnify 前命中确定名称，防止扩展面板坐标改变误标相邻图标。性能实测 119.74 CADisplayLink 回调/s、P95 8.53ms、指针处理 P95 0.985ms、CPU 11.36% 单核；这是测试面板回调与测试进程资源，非 GPU 呈现帧率。
- 验证：真实普通桌面与全屏时的 Scope 查询、后台线程读取、实际原生面板名称正确位置/隐藏、自己的真实 AppKit 窗口主线程路径均通过；另原生 rail 及标签 12/12。外部隐藏临时 App 的 opt-in 运行尝试时客户端处于原生全屏，无法将该测试 App 置于活动普通 Space，故该真实外部隐藏点击验收暂未完成（已有前一轮外部 Stage Manager 窗口准确激活测试），不声称实测所有多物理屏环境。

## 边缘毛刺与透明窗口阴影审计（00:32–00:39）

用户截图在浅色背景上显示：玻璃上沿、放大后伸出玻璃的系统图标顶边有连成一条的深色硬轮廓。以真实 Retina 2×、白色受控背景、实际 macOS App 图标、原生 AppKit 浮动 Dock 做同位置 A/B：开启 NSPanel.hasShadow 时，WindowServer 根据整窗 alpha 合成轮廓产生高对比外缘，凸出的所有图标也被连成一个阴影体；只关闭窗口阴影，图标外的黑边立即消失（图标素材本身的柔和投影仍保留）。这不是重新绘制系统 App 图标能解决的问题。

- 空间 Dock 窗口永久关闭整窗阴影。用既有 `FloatingGlassPillView` 包装原生 GlassSurfaceView，将软阴影限制在玻璃条的明确圆角 `shadowPath`；图标层仍为独立兄弟层，不再加入阴影轮廓。12pt 透明边缘留给柔和阴影自然衰减；真实栏底线、原有图标大小、放大倍率、间距、原有命中矩形不变。宿主在阴影留白区域不返回可点击图标。
- Dock 的普通边框独立采用 1 个物理像素的细光学轮廓，Retina 2× 为 0.5pt；尊重提高对比度设置，保留原生材质、深浅主题及已有高光。浮窗边界对齐实际显示器像素网格，图标与玻璃层开启边缘抗锯齿；动态放大继续连续 CA 合成变换，不把每一帧量化成台阶状移动。没有全局改变其他 GlassSurfaceView 的设计 token。
- 悬停名称同样去除整窗阴影，改用独立圆角/尾尖路径的软阴影，7pt 透明留白；气泡仍然完全点击穿透，实际可见矩形及锚点保持原位。
- 实机分别捕获修改后浅色、深色玻璃覆盖白色背景的诊断截图，黑色尖刺消失、玻璃条有柔和深度、系统图标自然突出。原生 rail 点击及悬停气泡专项均通过；最终混合栏 120.00 callback/s，P95 8.60ms，指针更新 P95 1.567ms，测试进程 CPU 9.32% 单核，footprint 23.45→24.17 MiB。不是 GPU 实际合成帧率。全量 345 项，315 通过、30 opt-in 跳过、0 失败；截图与性能均来自受控实机测试，未替换已安装 App。


## 真实桌面归属、Dock 原生交互与玻璃细节（00:50–01:05）

- 同一台 Mac 的两个普通桌面，Claude 实际工作窗的 Stage Manager 卡片仅归属 Space 249，而另外两块 900×700 辅助表面由 reverse window→Space API 报为同时归属 249 和 3。直接查询每个当前 Space 的工作窗口清单（可选只读 `SLSCopyWindowsWithOptionsAndTags` option 2）排除这两个辅助层；实机另一桌面没有 Claude 的实际窗口。单物理屏＋单普通桌面的全部运行应用规则和全局固定项不变；不支持此接口的版本回落为公开可见窗口路径，不伪造跨桌面归属。
- 复用一次 Quartz 全窗口元数据、以真实 Space 窗口 ID 顺序组装可动作窗口，不再每个 App 反向 IPC。核对新、旧两次拓扑，过渡陈旧数据拒绝提交。实际空间 ID 改变且有权威数据时，直接提交目标布局，并从当前画面启动玻璃过渡。旧系统或无法验证拓扑的样本继续使用保守稳定判定。仍运行的 App 图标跨 Space 保持缓存（上限 96 后裁剪）；仅完成真实拖拽才触发窗口刷新，普通点击由已有 App 事件及 2s 定时兜底；物理几何不变的屏幕通知不销毁栏。
- 23 个实际 regular App，仅 6 个当前 CG 可见 App；真实普通桌面成员分别 2、17。20 组同机测试：直接窗口归属 IPC 中位 0.066ms，旧逐 App 反向查询 0.531ms（8 倍差异）；整个含 CG 元数据采样新 P50 9.23ms、P95 25.57ms，旧 P50 9.32ms、P95 21.42ms。后台查询并非帧时间，不能据此声称整体稳定 120fps。实际系统切桌面滑动未自动接管用户的键盘；做了真实 AppKit 通知链路、交互失效及恢复测试。
- 移除 20 秒试用按钮、定时器及所有临时模式路径。仅保留三种正式模式与原生 Dock 替代开关，没有新增设置。
- 原生 AppKit NSMenu：右键/Ctrl-click，当前桌面确切窗口列表、选项（保留/移除、在访达中显示）、运行时隐藏/显示、正常退出、文件夹排序/叠放/视图等；菜单项动作校验进程身份，不模拟或调用第三方应用私有 Dock 菜单。实机运行 App 的右键真实菜单观测 8 项。第三方应用自定义快捷菜单未声称完全复刻。
- 原生和空间 Dock 共用悬停窗口列表服务（同一延迟、面板、选择窗口、拖拽路径、已有辅助功能权限和排除列表），强制当前普通桌面的真实窗口归属，名称气泡互斥；原生列表为系统气泡保留空隙。原生 Dock 替代生效时不额外做原生悬停 AX 查询。重复点击收起遵循同一启用/模式/排除/回退设置；空间 Dock 对当前 Scope 的精确窗口执行原生最小化，隐藏模式遵守既有规则。Finder X 自身窗口仍在主线程处理。
- 玻璃栏独立于应用全局材质和清晰度，固定 native .clear、最高通透、无额外白/灰 tint，Respect Reduce Transparency；旧系统使用 behind-window 兼容材质。仅 Dock 生效，不改变其他控件。保留既有柔和轮廓路径阴影，48pt 图标/64pt 栏上下各 8pt，运行点 2pt 底距，分隔线等距。真实彩色受控背景的深浅模式原生截图已核对通透度和边缘。
- 设置壳：原生不透明蓝选择覆盖的问题由单个玻璃滑动 capsule 修复；图标光学对齐及设备感知符号尺寸统一，内容实际 behind-window material，遵循全局外观选择与无障碍；7 个设置回归、深浅模式实机截图通过。暂存架：保持图片 aspect，44×34pt 固定槽、128px Retina、有界中心裁切超长图而非压扁、保留 3MiB 缓存和两后台 worker，7 项专项回归及原生渲染核对通过。
- 最终全量 358 项（324 通过、34 opt-in 跳过、0 失败）；实际混合 rail + 共用悬停专项 14/14（实际共用面板呈现/关闭、音乐测试命令、几何与导入），117.98 display-link callback/s、P95 16.37ms、指针 P95 0.765ms、测试进程 CPU 11.36% 单核、footprint 27.99→28.52 MiB，未声称 GPU 满帧。专项原生材质/Space/右键 13 通过、1 opt-in 跳过。
- 额外真机最小化限制：实际 Stage Manager 的临时双窗外部 fixture 中，独立执行 `AXMinimized=true` 与 `AXMinimizeButton AXPress` 均返回 success，却始终报告两个窗口可见（测试非用户窗口）。因此组收起必须复核 AX 真实状态、未确认不能冒报成功，也不擅自回退隐藏；追加了原生能力预检的 opt-in 双窗最小化恢复测试。该环境下真实外部最小化/恢复链路仍待支持此行为的实际窗口验收，窗口定位/切换与悬停已经实机验证。

## 窗口归属统一模型（01:11–01:18）

- 去除生产路径的 PID → 多 Space 反向归属推断。以真实工作区 window ID 列表、Quartz window 元数据、PID/启动身份生成唯一窗口所有权。若工作区明确只有一个当前显示器，空间证据优先于隐藏/缩略代理的几何；若同一窗口 ID 同时出现在多个当前显示器工作区（共享 Space 或 sticky 窗口），只在候选显示器中按重叠面积与原有迟滞选一个，无几何证据则不猜测。可见窗口、补充运行 App、窗口组、点击、悬停、拖拽均使用同一所有权模型，不存在应用名称白名单/黑名单，也不按 PID 反向并集伪造归属。
- 动态 App 在不同桌面拥有不同真实窗口时应在两边分别出现；全局固定和单屏单普通桌面全运行应用策略仍保留。共享同一 Space 的多显示器只查询一次 Space 窗口清单；原生全屏不加入普通桌面。兼容旧系统缺少读取符号时仅使用实际可见窗口，拒绝猜测隐藏窗口的 Space。
- 窗口及 App 组携带 Space ID；实际操作前重新核对进程、当前 Space 和 window ID，失败不重定向到任意窗口。单屏多桌面的显式动态图标仅在本应用所有真实工作窗口确实局限当前 Space 时允许应用级 reopen；全局固定入口仍可显式跨 Space 打开。
- 已确认最小化记录按原始 window ID/Space/display 保存，上限仍为 32；切 Space 时取消所有交互及未确认/无归属记录，非当前 Space 不轮询 AX，回到原 Space 才重新核实，进程退出、Space 消失或移到其他屏幕后丢弃。自身 NSWindow 的范围读核对放后台，实际 AppKit 操作只在主线程。
- 实机独立诊断（不进入产品后台循环）：23 个 regular App、两个普通 Space；旧反向归属算法的普通 Space 虚假重复仅复现 Claude（返还 [249,3]），正向实际工作窗口清单仅 [249]；18 个 AXStandardWindow ID 与普通 Space 工作窗口清单对应，未观测到额外隐藏/已最小化实际窗口样本。另一普通桌面 2 个 App，当前普通桌面 17 个。20 次同机采样正向归属 IPC 中位 0.112ms，对比反向逐 App 1.052ms；全后台样本新 P50 9.99ms / P95 33.83ms，旧 P50 11.58ms / P95 40.40ms。本机只有一块实体显示器，多屏共享 Space、重复窗口 ID、真实多窗、代理几何冲突、离屏未知等由三屏 100 组 × 40 窗口模型不变量测试覆盖，不视为物理多屏验收。
- 全量 361 项（327 通过、34 opt-in 跳过、0 失败）；实机范围、共用悬停、桌面通知交互恢复专项 13 通过、2 外部最小化/隐藏 fixture opt-in 跳过。并未操纵用户真实桌面或重装 App，前一轮外部最小化系统行为限制仍如上所述。

## 即时活动组件的早期验证记录（2026-12-26）

- Dock 保留原生图标、液态玻璃、空间归属和常驻区，在当前活动显示器上按实际状态最多展示两个即时活动。空闲时不占空间；右键活动或 Dock 空白处固定、隐藏、恢复默认，拖动组件左侧图标调整顺序；窄屏自动让位。悬停延迟展开，最多一个展开，不叠加玻璃层。持续传输/音乐由可见 Dock 活动承接，顶部 HUD 保留瞬态通知与不可见时的回退。
- 传输和暂存架直接复用已有事件与真实状态，拖入暂存架仅记录原文件引用；压力采样复用现有系统监控时钟，空闲时不采集全量指标；日历只在实际授权后读取临近事件时间，不读取或显示标题、地点、参与者。AI 入口仅表示已打开的 Agent 应用，固定后可快速切换，不假装知道任务是否运行。
- QQ 音乐（本机 11.12.0）通过公开 CoreAudio 进程输出状态事件和原生 AX 播放控制菜单接入，不录音、不轮询媒体文件、不需要新权限。已验证菜单可用及 CoreAudio 监听注册/移除成功；停播、锁屏情况下未实际发送播放控制。QQ 顶部菜单栏项只有 AXPress/Cancel，未暴露标题/值/描述；公共 MPNowPlayingInfoCenter 是播放器自身发布接口，其他 App 的曲目不能据此保证可读。未接入私有 MediaRemote，不伪造曲名、封面、时长和进度；实际播放/展开菜单可访问性仍待解锁后验证。
- 120Hz 机器的独立原生 AppKit 双活动压力 fixture：12 图标、两活动、4 秒内 32 次合成状态更新，119.50 显示回调/秒，回调间隔 P95 8.55ms，指针处理 P95 1.168ms，测试进程 CPU 16.42%（单核为 100%），footprint 17.31→21.05 MiB。此为显示回调与 fixture 进程数据，不是实际播放器/GPU 帧率或 Finder X 全进程资源。原生双活动布局与悬停互动通过；锁屏时截图测试跳过。全量 382 项，344 通过、38 跳过、0 失败。

## 2026-12-26 17:40 续测：播放器与活动更新

- 保留已有空间切换、玻璃反光、图标伸缩、唱片/EQ 与胶囊过渡。相同窗口成员、活动种类与宽度的内容更新走原地刷新，不重复计算图标栏几何；文件夹预览、尺寸或成员变化仍进入正常渲染。普通活动进度更新只重新设置进度填充，保留原有补间动画。
- 修复媒体进度拖动释放后、播放器尚未确认时改变胶囊宽度会闪回旧进度的问题。等待期间保留用户选择的位置，播放器返回新状态或一秒超时后才重新使用真实时钟。不向 QQ 音乐提供未经验证的 seek 能力。
- 新增 `testContentOnlyActivityRefreshPreservesRailGeometryAndRejectsMembershipChange` 与 `testPendingSeekSurvivesCapsuleResizeUntilPlayerAcknowledges`。在这台 Mac 配套本地 XCTest 运行器上全量 433 项（373 通过、60 条件跳过、0 失败）；开启原生面板和性能选项的定向 52 项（45 通过、7 跳过、0 失败）。真实 QQ 音乐 CoreAudio 只读监听启动/释放通过；AX 菜单与实际换曲仍需具备辅助功能权限后验收。
- 隔离同一 AppKit rail 对 12 图标、播放器和传输活动交替更新各 300 次：完整布局 P50 0.0545ms、P95 0.0805ms，原地更新 P50 0.0100ms、P95 0.0140ms（P95 减少约 83%；不是整窗帧率）。14 次快速往返桌面面板模拟在 60Hz 显示器上回调约 60/s；480 次播放器内容刷新 P95 0.825ms，24 次创建/释放后 footprint 31.56→31.70 MiB。
- 同一 12 秒联合负载按原版→优化版、优化版→原版两次交错执行。原版回调 43.83/21.72/s，优化版 37.36/21.14/s；两者波动明显且仍有超过一帧的间隔，不能把局部布局节省当作整机流畅度提升，也不能凭这两次判定全局退化。后续需在固定系统负载下继续对 WindowServer/主线程与并发扫描进行长时分析。未替换正在运行的 App 或改变实际系统 Dock 设置。

## 2026-12-26 17:52 续测：Liquid Glass 细节及 WindowServer 采样

- 文件侧边栏沿用 `NSSplitViewItem(sidebarWithViewController:)` 的原生侧栏及现有 `GlassSelectionCapsuleView`，表格仅改为 `.plain` + `.none`，避免现代 AppKit `.sourceList` 自带的选中底色与自绘胶囊重叠；拖拽高亮跟随具体行视图并在复用/离开时清除。选中项中心、28pt 行高、组标题不可选及取消选中测试通过。未换色、改布局或移除选中滑动动画。
- 文件列表 Quick Look 原生打开/退出，以请求文件实际可见的 17×17 图标为缩放锚点，不再以整行横向矩形、其他选中行作为动画目标；不可见或截断的图标回退到系统默认淡出。原生临时图片 fixture 实测打开、不同文件锚点、不可见行及关闭全部通过。关闭过程中保留弱来源回调，避免动画还未结束就丢失锚点。
- QQ 音乐已接受的上一首/下一首在 1 秒内有限复查异步到达的曲名/歌手，避免暂停状态等待普通慢轮询；同曲目、变化、到期测试通过。实机 QQ Audio CoreAudio 监听启动及释放通过，AX 菜单与实际切歌测试因测试进程没有辅助功能信任而跳过；不要把该结果误认为 `/Applications/Finder X.app` 一定没有权限。
- 对同一 28 秒联合负载在前后各采 16 秒、5ms 间隔。优化前 2,509 份主线程样本中 1,443 份位于 CADisplayLink 的系统显示状态查询等待，另有 Dock 可见区域查询和 Spotlight 重复展开进入 SkyLight/WindowServer。优化后 2,271 份样本中仍有 1,250 份在该系统查询路径；不能把采样占比解释为应用独占 CPU 或 GPU FPS。Spotlight 展开路径样本 89→1（避免同目标结果更新重启几何/动画 generation）；Dock 普通活动直接用上一轮权威可用范围及既有 rail，只在活动种类或成员变化时回退完整 render。
- 相同 28 秒负载，启用 `FINDERX_COMPOSITE_ACTIVITY_ONLY=1` 模拟生产活动刷新路径：207 次内容原地更新；Dock 普通主线程提交 P95 3.068→0.197ms、>16ms 6→0 次，快速切桌面提交 P95 61.181→55.839ms。总回调 20.03→21.53/s、P95 间隔 75.80→67.67ms，仍存在明显等待，不能宣称全局丝滑或以单次差分代表最终 GPU 呈现。回到单独浏览器约 58/s。
- 全量回归 438 项（376 通过、62 条件跳过、0 失败）。定向原生面板/Spotlight/侧栏/预览/QQ 测试 43 项（41 通过、2 跳过、0 失败），另加真实 Quick Look 退出 1 项、联合负载及五项扩展压力测试均通过。扩展测试：工作区布局/聚焦约 55.14 回调/s、列表/网格 55.43/s、检查器选择 59.43/s、Dock 复杂活动 58.11/s，虚拟三屏模型 360 窗口 P95 1.986ms。剪贴板连续滚动/键盘导航 26.86/24.54 回调/s、打开含加载 693ms，仍是下一轮应重点采样的路径。所有数字为本机原生测试夹具的回调/提交耗时，不代表安装版在任意机器的实际 GPU 帧率。
- 原安装版与系统偏好未改；未主动切换用户正在播放的 QQ 曲目。真实 QQ 控制需在得到辅助功能权限的新版 Finder X 进程验收。原生玻璃整体材质和动画设计保持不变。
- 稳定几何后的受控原生文件侧栏实拍（浅色/深色均成功）发现浅色胶囊仍带额外 62% 白色 tint、外层 0.75pt 自绘边框。文件侧栏现单独使用无额外 tint/边框的原生玻璃；设置侧栏彩色选择、标签指示器及非原生/降低透明度回退保持原样。使用 `NSSplitViewItem`、相同 `.plain` 表格、28pt 行高的原生本机截图对比确认，浅色不再是白色卡片，深色边缘由原生玻璃绘制。设置面板受控背景的浅色/深色系统实拍测试亦通过。

## 2026-12-26 18:33 独立全屏应用区（用户确认）

- 普通窗口仍按各显示器当前普通 Space 隔离；原生 type-4 全屏 Space 另行维护全局分类，所有普通桌面的 Dock 可见。全屏画面本身继续隐藏自定义 Dock，避免覆盖视频、会议或游戏。固定应用与当前普通窗口的语义不变；同一 App 可同时有普通窗口入口与独立全屏入口。在拥挤栏中尽量保留一个全屏入口，其他仍可从更多菜单访问；悬停文本明确标识全屏，不把异 Space 窗口交给普通悬停速览。
- 实机验证发现 type-4 正向 Workspace 窗口顺序可能只出现全屏合成容器的 Window ID，真实原生窗口另有 ID。后台快照仅对已有同 PID 正向全屏证据、相同全屏几何、未归入普通桌面的候选补充有限反向查询；必须恰好归入同一已知全屏 Space、屏幕可唯一确认。多个合成候选在 Dock 仍为同一 App 分类，提示按 Space 数量而非容器数计数。
- 点击仅解析实时仍属于相同 Space/显示器/PID 的准确 AX Window ID，并确认 AXFullScreen；本进程使用精确原生 NSWindow。只有一个实际窗口时直接切换，多实际窗口时使用准确窗口名称菜单。采用系统公开窗口置前/选择机制请求自然切换，不私自切 Space、不隐藏/最小化、不全局重开或误选普通桌面窗口。无法确认目标时安全失败。
- 本机临时真实 NSWindow 进入 type4 Space 后，已验证全屏屏幕被标记阻止 Dock、普通 Space 仍列出真实全屏窗口且不污染普通窗口列表，以及通过同一原生激活入口切回准确 Space。`FINDERX_SPATIAL_DOCK_FULLSCREEN_LIVE=1` 可复测实际临时 Space，避免在用户文档或 App 上直接测试。确定性覆盖另包含双屏/Split View、普通窗口/固定项隔离、全屏容器别名、过期与模糊 ID、溢出和精确点击目标。物理多屏及第三方目标 AX 权限仍以真实环境验收为准。

## 2026-12-26 18:51 固定图标：在点击的桌面打开（历史方案，以下规则已被 19:02 用户纠正替代）

- 固定应用的主点击为当前普通 Space 的意图：已有本地窗口继续精确切换；本地有隐藏、外部最小化或 Stage Manager 窗口则按当前 Workspace 的真实 ID 恢复，禁止全局 reopen 回退。未运行应用按常规启动；已运行而本地没有窗口时，不先激活其他 Space 的应用，而尝试明确启用、支持 AXPress 的原生标准「新建窗口」菜单。没有任何窗口的运行应用可请求无激活的 reopen；不自动按 New Tab、New Document、私密窗口或模态命令，不反复重发不确定的 AX 操作。
- 在现有 SkyLight 只读拓扑/Workspace ID 上保存起始 Space 和所有已有窗口 ID。后台请求后以有界间隔确认新的窗口 ID 归属仍然在原始屏幕/普通 Space；仅一个确证新窗口时才精确聚焦。如果多个窗口确实在本地出现，不猜测应激活哪一个。向应用发起后台菜单操作不代表 macOS 或应用承诺在此 Space 创建窗口；如果不支持、应用自己切换 Space、或无法确认，不再主动跨 Space 选择或重开。右键提供「前往已有窗口（可能切换桌面）」作为明确的全局导航。全屏独立区仍是刻意的全屏跳转。
- Finder X 自己的固定入口使用专门的 `openNewWindowOnCurrentDockDesktop(screen:)`，不复用另一 Space 的同目录窗口，按点击显示器放置独立窗口后才激活；普通外部 reveal 行为不变。临时原生全屏测试已确认全屏目标可返回，并从普通 Space 触发固定应用本地新建路径时旧全屏窗口仍保留，新的窗口 ID 确认在原始普通 Space。此测试不证明所有第三方单窗应用都支持该交互，外部实际 AX 操作仍需应用支持及辅助功能权限。
- 本轮 449 项全量回归（386 通过、63 条件跳过，0 失败），42 项 Space/Dock/menu 定向测试（33 通过、9 条件跳过、0 失败）；真实临时全屏与固定图标组合 fixture 独立通过。`FINDERX_SPATIAL_DOCK_FULLSCREEN_LIVE=1 FINDERX_SPATIAL_DOCK_PINNED_HERE_LIVE=1` 可复测，真实新窗口在起始桌面、旧全屏 Space 未迁移，测试结果为 `.createdHere`，不宣称测试进程一定取得键盘焦点。外部应用行为仍需实际单独验收。


## 2026-12-26 19:02 固定图标：窗口跟随当前桌面

- 固定 App：当前普通桌面有窗口时优先精确聚焦；没有则从所有普通桌面查找已存在的真实窗口，优先最近聚焦、同物理屏幕、原生窗口顺序。搬移的是原窗口 ID，并保留窗口内容、位置和状态；不通过新建代替搬移，也不把失败或未知当作无窗口。
- 原生全屏窗口不搬移或退出全屏；只有全屏窗口的 App 应从独立全屏区明确跳转，不创建副本。仅确证所有桌面都无普通/全屏窗口时，才尝试在当前桌面新建（未运行则正常启动）。
- 搬移通过可选 WindowServer 原生兼容操作提交，不改变 SIP、系统 Dock 配置或注入其他进程。操作前核对 PID 和进程启动身份、窗口 ID、来源及当前普通 Space，操作后确认真实目标 Space，再聚焦。系统能力不可用或归属不明确时保持当前桌面，不回退为跨桌面激活或新建。兼容桥为非公开系统接口，按版本动态检查，第三方 App 的 AX 权限和行为仍需实机验收。
- Native fixture 可用 FINDERX_SPATIAL_DOCK_PINNED_MOVE_LIVE=1 验证两个普通桌面间搬移原 NSWindow、保留唯一未保存文本和窗口 ID、重复点击不创建、当前 Space 不变。

## 2026-12-26 19:21 常驻组件与原生菜单定位

- 文件侧栏保持单个原生玻璃胶囊，图标左右与上下完整落在选中形体内，深浅色实机 11 行几何及渲染核对通过。
- NSMenu 的模型尺寸包含隐藏的 Option 备用项，旧定位多算 48pt；原生菜单同内容 fixture 实拍到图标净距 63→15pt，重新读取异步数据返回时的实际呈现图标位置，不改变菜单内容或原生渲染。
- 固定播放器保持真实曲名/歌手、暂停及五段 CA 律动；没有授权元数据时仅展示已检测到的运行播放器和等待信息，不将未知等同于播放或暂停。低频恢复漏通知，补到曲名、歌手或封面不会抢占当前来源；没有额外音频采集。
- 固定系统压力复用既有采样，显示真实 CPU 百分比、最多八条真实观测的微型趋势、原有动画进度及展开的内存/散热状态；不新增计时器，不将正常常驻数据提升为自动告警。
- 全量回归 463 项（399 通过、64 条件跳过，0 失败）；定向 107 项（88 通过、19 跳过，0 失败）。真实普通桌面 fixture 原窗口 ID、未保存文本、重复点击后无创建及当前桌面不变均通过；真实全屏 fixture 验证关闭普通窗口遗留的 Quartz ID 不被重新显示，唯一全屏仍在原空间，固定入口返回 fullscreenOnly。QQ 实机只读 CoreAudio 输出监听返回 true、释放成功，测试进程 AX 信任不足，未发送播放/切歌操作。
- 追加 QQ 元数据排查：本机 11.11.1 的 QQMianWindow 确有可访问原生播放控制栏、状态专用按钮与“歌曲名：… - 歌手名：…”文本。发现逻辑按当前主窗口实际控件顺序优先播放栏，失败继续其他窗口；严格限定已命名的原生面板及少量内部结构，修复缓存和观察器绑定，未读取推荐页、歌单、音频流或歌词。后台有限预算、缓存成功后的轻量刷新不阻塞主线程。播放器专项 36 项（30 通过、6 条件跳过，0 失败）。
- 补充原生零窗口 fixture：只调用一次新建闭包，真实新窗口位于原桌面，当前桌面未改变，结果为 createdHere。
- 最终实机定位：QQMianWindow 精确命中的播放控制栏和其直接子控件均可使用 AXUnknown 等非标准角色。仅对已确认主窗口内精确命名播放栏、显式歌曲/歌手与播放/暂停标签做兼容，不遍历未知子树或 Web/列表。安装后的正式进程确认 song=true、toggle=true，真实歌名、歌手、节奏条与实时 CPU 曲线均在 Dock 渲染；未主动控制 QQ 播放。完整回归 465 项（401 通过、64 条件跳过，0 失败），末次直接控件兼容专项 37 项（31 通过、6 条件跳过，0 失败），签名新版本与安装版文件一致且正常重启，没有保留备份。

## 2026-12-26 常驻日历与正式固定入口第三方验收

- 常驻日历不再以静态日历按钮占位：当前日期与星期两行紧凑显示，无需 EventKit 读取权限。临近日程沿用匿名倒计时/状态，保留日期；共享采样、日历跨日/时区/时钟与唤醒通知更新，无新计时器。正式安装版实拍确认日期和星期完整显示，音乐常驻不变。
- 用户实际反馈的固定入口错误由正式安装版的同一个 openPinnedHere 控制器在独立外部 AppKit fixture 上复现：远端窗口的 AXWindows 可以无返回，而 Quartz 有一个确定属于普通 Space 的原窗口及一个双向明确没有 Space 归属的内部表面。此时仅选择全部普通空间双向核实、PID/身份一致、唯一真实且有合理几何的窗口；忽略的是明确无正向且反向已知空的 detached surface，不将未知视作无窗口或新建理由。移动后再检查当前桌面与精确 AX 句柄；不合作的 fixture 可确认已移动但未确认焦点，不强制跳 Space。
- 最终签名安装版的实际 openPinnedHere 控制器，用标准运行循环的独立 AppKit 测试 App（唯一临时窗口、唯一未保存文本、无用户 pin 改动）实测：AX 枚举为空后走确证 Quartz 搬移，原窗口从其他普通桌面返回当前，真实 focusConfirmed、sameWindowID=true、currentDesktopUnchanged=true、frontmost=true，关闭时未保存文本仍一致。截图验证焦点。此实验证明正式外部窗口路径，不代表截图中未具名的具体 App 已逐一验收，仍需按该 App 复点核对日志。
- 全量回归 467 项（403 通过、64 条件跳过、0 失败）；最后安全聚焦改动定向 90 项（73 通过、17 条件跳过、0 失败）。签名和安装版校验一致，正常重启，无保留备份。

## 2026-12-26 20:33 数据优先的即时组件与原生回退（按用户明确更改）

- 固定 App 先尝试本桌面聚焦或搬移，失败时立即采用正常 macOS 应用打开/激活行为，由系统决定是否切换 Space，不再弹失败 HUD 或提示音。原因仅记日志；发出原生回退前取消旧交互 token，迟到或重复回调不能再打开一次；已搬移、已创建、已聚焦、已取消的请求不重复回退。明确选中具体窗口的菜单仍保持 exact-target 语义，失败记录日志。
- 用户确认 Winc 已可搬移；真实旧版日志多次 Quartz 原窗口搬移后聚焦耗时约 55–192ms。新路径首 250ms 每 25ms 检查移动归属、后续退让为 100ms；已确证的唯一可见本地窗口仅一次原生激活，精确 AX 路径只执行需要的选择/前置操作。新正式版标准双窗口夹具精确聚焦步骤耗时 27ms，归属首次探测确认，不能把夹具耗时或静态图宣称为真实 Winc 视觉闪烁已消失。
- 真实旧日志还定位到 Gemini（64×64 双向无 Space 的内部代理，不应搬移）和 VS Code（两个真实窗口同在 Space 914，AX 列表缺失）。通用规则：当前桌面有正向及反向确证的真实窗口优先，不拉走其它桌面的同 App 窗口；若所有可搬的真实窗口均在同一个非当前普通 Space，则选择原生 WindowServer 前后顺序中的最前一个，多个不同 Space 的歧义仍回退系统，不任意选择。
- 正式安装版实际入口的两个隔离夹具通过：2 个原始窗口同在 Space 914，正确选原生最前窗口搬到 Space 1、精确聚焦，另一个仍留在原 Space，两个 ID 及未保存文本不变；窗口为空且 AX 清单无法读取的独立 fixture 只记录一次 nativeAppFallback，原生 App 成功前置，当前桌面保持。没有改用户固定列表或移动真实用户文档。
- 按用户否决装饰图标后的最终设计：除音乐黑胶外所有即时组件去掉图标、彩色圆底或纯装饰渐变；保持原胶囊尺寸、亮白主要数据及清楚的次级信息。只有真实传输/CPU 进度、真实 CPU 采样曲线与有效紧急状态使用功能性视觉；日历日期星期始终可见。原生控件在深浅背景、有效/空闲、展开样例均实拍，实际安装版日历无图标、音乐仍正常动态显示。
- 全量 473 项（408 通过、65 条件跳过、0 失败），定向 98 项（79 通过、19 跳过、0 失败）。安装签名与构建一致，正常替换重启，无保留备份。实际 Winc 闪烁及用户自身 Gemini/Code 复点仍需检验。

## 2026-12-26 20:47 Warp 单击聚焦与 Chrome 台前调度

- 真实 Warp 日志：原窗口移动确认后，单独 app.activate 在 500ms 内未确认前置；下一次本地准确窗口点击可立即聚焦。现在搬移后优先解析精确本地 AX 窗口；只有短暂等待后确实无精确句柄才尝试一次已核实的单窗口激活。未确认的激活允许同一交互内再解析精确窗口，必要时有条件纠正一次 AXRaise 或前置，不无条件重复 App 激活；窗口一旦确认到达，CG 元数据短暂延迟不会误报搬移失败并触发第二次全局打开。
- 真实 Chrome 日志：台前调度启用，同一个普通桌面内 3 个真实正向/反向候选（缩略图约 146×138）及 2 个只存在于反向归属的辅助表面（559×218、1050×89）。后者必须有明确同一个远端普通桌面的单一归属才可忽略，永不作为搬移对象。仅原生正向顺序中的双向确证 ID 可选择；未知、跨 Space、全屏及矛盾身份仍拒绝。台前调度仅在显式交互读取系统已有配置，允许受压缩但双向确证的原始窗口尺寸（≥64×48 且最大边≥88），普通模式维持原尺寸阈值；不修改系统偏好。
- 最终实际安装版受控测试保持用户台前调度开启：独立标准单窗 fixture 一次点击原窗口 ID 到达当前桌面、准确聚焦 15ms，当前 desktop 不变；独立 3 个真实窗口+2 个反向辅助表面的 Chromium-like fixture 按原生最前 ID 迁移，其他两个原 ID 与两个辅助表面留在原 Space，准确 AX 聚焦 58ms，当前桌面不变，未保存文本完整。此为真实正式入口的隔离实测，不是假称已逐一操作用户 Warp/Chrome。
- 全量 475 项（410 通过、65 条件跳过，0 失败），专项 100 项（81 通过、19 条件跳过，0 失败）。签名构建与安装版摘要一致，正常替换重启，无保留备份。真实 Warp 和 Chrome 仍需用户实际复点确认。

### Native Trash artwork and live state

The resource tile uses AppKit's actual `NSImage.trashEmptyName` and
`NSImage.trashFullName`, not a permanent empty-bucket raster. A single
coalesced, off-main probe serves all displays: it stops at the first direct
entry in Home Trash, ignores only Finder's `.DS_Store` bookkeeping, and
checks other visible local mounted volumes when needed. Home directory events
debounce to 120 ms; the existing two-second Dock tick and mount/unmount events
cover external changes. Unreadable is not empty: retain the last known
artwork, or show a neutral glyph until state is known. Finder Automation
fallback never requests a new permission. The same tile's picture layer is
updated in-place with implicit actions disabled; no window enumeration,
magnification, glass geometry, or tile identity changes solely for Trash.

Synthetic regressions cover empty, metadata-only, hidden files, multiple
roots, inaccessible/invalid roots, asynchronous empty-to-full-to-empty
watcher transitions, native full/empty assets, and repeated rendering without
replacing the tile. These tests do not modify the user's actual Trash.

### Lower-latency Space transition handoff

A Space notification used to add a fixed 40 ms delay before submitting
a snapshot to the same serial utility queue as AX interactions. A slow
third-party window could hold that queue while an otherwise inexpensive
WindowServer read waited. Exact current-Space membership now has its own
user-initiated read-only queue and starts on the next main-run-loop turn
(no 40 ms wait). It still verifies topology before and after the complete
workspace projection, including fullscreen groups. A possible local
parked/minimized window no longer holds up the entire new rail: its
unverified proxy and any app with only that evidence are omitted from the
first wave. Other independently verified windows are presented immediately,
and the serial AX reconciliation adds verified remaining windows in one
quiet batch without replaying the desktop glass sweep. Unsupported topology
or failed membership falls back to the existing serial path; there is no
guessed membership, foreign AX handle access or cached-window reassignment
in the fast path. Epoch
checks discard superseded requests. Brief 45 ms retries look for the
authoritative destination during the initial compositor slide, while the
conservative 280 ms fallback confirmation is unchanged.

The underlying glass and icon movement retain their geometry and motion
curve but finish in 200 ms (previously 260 ms); incoming icons begin their
fade sooner. Hit testing remains shielded through membership motion.
Ordinary app-activation refreshes cannot interrupt this geometry morph;
a new Space event immediately supersedes it. The regular serial model
reconciles after the short animation.

On the test Mac, ten read-only native snapshots took 14–33 ms on an idle
serial queue. With a deliberate simulated occupied interaction queue,
the actual read-only authoritative transition result returned in 39.8 ms
while the serial snapshot completed at 387.0 ms (347.2 ms difference).
The same synthetic native panel interaction benchmark on the same Mac
reported input-ready P50 283.34 ms → 233.32 ms (P95 300.01 → 233.35 ms),
with three cycles per version. These are queue-blocking and native panel
benchmarks, not measured end-to-end macOS gesture latency. Installed
debug logging records `spaceProbe` and `spaceCommit` timings for
real user-initiated desktop transitions without collecting window titles.

The file-shelf activity reuses File Shelf's actual next-expiration deadline.
Compact display separates the item count (in the title) and the live, tabular
remaining duration (on the second line), so even hour-long durations fit
without changing the capsule width. Paused, pinned-only and keep-forever
states do not invent a countdown. Both the standalone shelf and Dock share
one demand-leased, one-second display clock (separate from the authoritative
one-shot expiration timer); per-second ticks reuse cached transfer and count
data and only refresh the in-memory deadline and changed capsule text.

### Dock edge reveal and ordinary work-area avoidance

Native fullscreen Spaces are still separate from the ordinary rail. With
the native-Dock replacement lease active, a passive bottom-edge dwell
shows a nonactivating fullscreen auxiliary rail with global pins,
fullscreen targets and activities; leaving the rail retreats again. No
edge window intercepts pointer input when the rail is hidden. Unsupported
or unverified fullscreen state retains the native fallback.

The custom Dock is an application window, not the system Dock: macOS does
not offer a public API for reserving global work area for third-party
applications. Finder X therefore uses a stable logical work area based on
`NSScreen.visibleFrame` and only the coverage of the resting 64-point rail.
Hover magnification never modifies this area. Explicit Finder X split/snap
operations use this area rather than tiling under the rail. An already
edge-aligned, full-height or bottom-half standard window in the exact
current ordinary Space can be adjusted once: only its height changes, with
its top edge, width, x-position and existing seam preserved. The exact
Quartz/AX window, process identity, Space, resizability, pre-write frame
and readback are validated. Fully covered background windows, freeform
windows, minimized/fullscreen windows, or a window being dragged are not
automatically resized. When the rail overlaps exposed content, it retreats
until the content clears or the user deliberately dwells at the edge.
If a window refuses the safe size, leave it alone and use retreat rather
than repeatedly fight the app.

Regression fixtures cover native/system work-area accounting, hover-height
invariance, visible left/right split windows, overlapping background
windows, freeform exceptions, and two disposable native bottom input fields
that remain above the Dock after a safe adjustment. No real user documents
are opened or test files moved.

## 常驻应用跨 Space 打开：macOS 27.3 兼容

macOS 27.3 起，WindowManager 拒绝第三方发出的 `SLSBridgedMoveWindowsToManagedSpaceOperation`。该 void 异步调用可无异常返回，但窗口仍在原 Space，不能用提交结果当搬移成功。当前 macOS 27.3.1（26C91）实机日志及一次性自有窗口实验均确认该限制。保留 SIP、既有系统设置和不注入 Dock 的边界。

常驻应用点击使用设置 → Dock 与窗口 → 跨桌面打开应用的策略：

- 自动适配：在仍支持单窗口桥接的较早 macOS 上保持单窗口语义；27.3+ 默认整个应用进程。在更旧系统上，若单窗口桥接类/签名不存在，则按可用的进程分配接口适配。
- 较早系统可以选择单个窗口或整个进程，按运行时符号/ABI 检查实际能力。升级后旧选择保留，但若系统已知拒绝单窗口桥接则不再尝试该路径。
- 整个进程通过动态解析的既有 SkyLight `SLSProcessAssignToSpace`；同一 PID 的普通窗口、以及之后新建窗口的 Space 归属都会受影响。不写 Dock 永久绑定、不修改系统偏好。仅在当前桌面没有该应用窗口、能确定唯一进程且全部已附着窗口同属于当前物理屏的其它普通 Space 时迁移。全屏、粘性/不明、跨屏等不安全状态不执行进程迁移。明确无任何归属的辅助表面不作为迁移对象；台前调度缩略图仍可按真实成员关系验证。
- 进程分配后验证所有原窗口 ID 已到达且仍处于点击时的 Space，再获取准确 AX 窗口聚焦。只有确认整个进程窗口均在本地时，才允许一次原生重开恢复界面；提交成功不等于聚焦成功。已提交但未证实到达的情况不立即盲目激活应用。
- Finder X 自身不能分配整个 PID（全局面板、Dock、HUD 必须保留）。优先现有本地窗口，否则暂时使用目标普通 AppKit 窗口的 moveToActiveSpace 特性，有限等待确认，必要时在当前屏幕打开新窗口。

相关上游实测：<https://github.com/asmvik/yabai/issues/2853>。本机独立外部 AppKit 测试进程的两个现有窗口，在两普通 Space 之间往返成功，原 ID 均保留，实际活动 Space 不变；归属变化约 8–9ms，不代表应用完全聚焦和界面呈现耗时。进程分配会影响后续新窗口归属。该机制是私有 API，后续系统变化仍需动态检查与实际成员关系验证。

实际入口验收（macOS 27.3.1，SIP 开启）：运行 `FINDERX_SPATIAL_DOCK_PROCESS_MOVE_LIVE=1 swift test --filter SpatialDockProcessMoveLiveTests`，独立临时进程两个窗口先迁移至另一普通 Space，再执行正式 `openRunningPinnedAppHere` 的整个进程模式。结果 focused，调用至完成 259ms，两个原窗口 ID 均保留、活动 Space 不变、测试 PID 真实前置且原窗口可见；1 项通过，无跳过/失败。定向集成测试（含音乐胶囊及 rail 原生 opt-in）63 项，54 通过、9 条件跳过、0 失败。未安装/重启实际 Finder X，也未移动真实用户应用。

## 全局应用与真实窗口归属

全局应用入口不等于把同一个窗口复制给每块显示器。显式系统 Dock 的「所有桌面」绑定（只读 `com.apple.spaces/app-bindings=AllSpaces`），或同一个真实普通窗口同时具备所有普通 Space 的双向成员证据，均将该运行 App 的入口补充到每个普通桌面；窗口仍唯一归属实屏。点击全局入口优先使用已核实的精确窗口（包括全局窗口），不重新分配整个 PID；无确切窗口时只对显式全局绑定允许原生重开，不任意激活远端兄弟窗口。快速 Space 过渡不能仅因 AX 最小化复核而删掉已确证全局入口。

实机一次性测试窗口 `canJoinAllSpaces` 及测试进程 `SLSProcessAssignToAllSpaces` 均具有普通 Space 3/249 双向归属；原生最小化会暂时去掉运行时窗口的全局标签并使成员关系只剩当前 Space，因此没有显式全局绑定、也没有可核实全局成员时不能凭旧记录无限保留。当前主机未读到系统 app-bindings 键；未改真实用户绑定，也不把 Electron 的反向多 Space 辅助表面、浮动面板或全屏窗口误认为全局普通窗口。

正式安装版验收（2026-12-26 23:29，本机 macOS 27.3.1）：全量回归 508 项（436 通过、72 条件跳过、0 失败），arm64 Release 构建与签名校验通过；正常退出旧版后替换并重启，安装二进制 SHA-256 与构建一致。真实 QQ 音乐胶囊连续两次点击确认准确聚焦；真实 Warp 固定项点击后进程窗口归属 21ms 确认到达，随后精确 AX 聚焦成功，搬移请求至结果约 211ms，期间没有 Space 切换。用户随后确认功能可用。全局绑定及音乐样式的安装版进一步视觉验收留待专项体验。

### 2026-12-27: 全屏原生 Dock 独立唤出机制

- 用户截图显示同一全屏底边出现两层 Dock。现场只读检查已有 FinderX 租约守护进程运行，系统 `com.apple.dock` 的 `autohide=1`、`autohide-delay=999` 正确，但 `digduration-duration` 不存在，并非原租约失效。
- 当前 macOS 27.3.1 (26C91) 的系统 Dock Mach-O 字符串存在 `digduration-duration`、`digduration-angle`、`digduration-perframe` 和独立 DIGDURATION 计时器信息。另参见 [SpaceJumper 的系统机制说明](https://github.com/alberti42/SpaceJumper#the-hidden-dock)：普通桌面停留与原生全屏持续推向边缘的手势分别读取不同唤出时长。独立实现扩充已有**用户主动启用替代 Dock**的租约，批量记录和设置 `autohide`、`autohide-delay=999`、`digduration-duration=999`，仅在原有租约获取/释放时重载一次，不在 Space 切换或每次呼出时重载，不劫持鼠标、不移动指针。该设置为非公开偏好，未验证所有系统版本，不能仅凭设置写入就宣称原生 Dock 不会出现。
- 恢复记录仍使用既有文件位置，schema v2 显式记录全屏时长；v1 记录恢复只读写旧两键，不会误删用户此前独立设定的全屏值。原值/缺键、外部变更、部分写入以及异常重载的回滚受隔离 fixture 覆盖。回退旧二进制前必须让新版守护进程正常退出并确认租约日志已清除；如新版异常中止且保留 v2 记录，先用新版 headless recovery 入口恢复，旧二进制不能解释新版记录，避免丢失全屏键原始值。
- `swift test --jobs 4 --filter SpatialNativeDockVisibilityTests` 12 项全通过（包括 legacy 三种值、全屏键外部修改、全屏键部分写入、用户此前自行抑制普通 Dock 的保留）。本轮只读取了实际系统偏好、进程与二进制；没有写入系统偏好、重启 Dock、触发实际 Space 切换或安装。签名新版安装后，以实际全屏窗口持续推向底边并检查 CG/截图的原生 Dock 可见性、自绘命中、撤销替代后的系统 Dock 恢复作为验收，另在受支持的旧系统实测。有限长延迟不等于永久禁止系统原生 Dock/系统级快捷键。
