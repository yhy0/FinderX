# CLI 垃圾清理预览与独立选择（2026-12-27）

## 根因
此前 CandidateSpec 的路径为工具可执行文件，扫描把非目录的 CLI 候选固定成 0B，表格只显示「CLI 执行」，双击实际打开二进制所在目录；没有官方清理预览或可展开明细。Homebrew cleanup 与 autoremove 绑在一个操作中，成功也不读取工具报告的回收量。实机 `/opt/homebrew/bin/docker` 解析为 Podman，而另外一个 Docker 链接失效；把兼容链接直接按 Docker context/builder 调用不能正确执行。Podman 的 builder prune 是 image prune 别名，不能冒充 Docker 的按时间构建缓存专属操作。

## 实现
- 每个原有 owner-tool 操作分别展示状态、估算/占用/未知、只读可展开明细，CLI 行仍默认不勾选。Homebrew 旧版本与缓存、孤立依赖拆为两个独立操作；官方 dry-run 的清单和总量用于预览。文件/记录明细不冒充独立可执行项：原生 owner 命令仅支持整项时，勾选父操作，不能直接删除二进制、缓存目录或任意记录。
- Docker 只在本地 Unix context、引擎确认及 context-owned Docker driver 下查询、执行；拒绝远端/自定义 builder。镜像和构建缓存的共享层大小仅为占用上限，不并入已选可回收估算。
- 实机 Docker 链接为 Podman 时，只适配等义的悬空镜像操作：查询默认 machine 连接、回环 SSH endpoint、运行状态、端口与身份路径，明确固定连接。画像只列未被容器引用的 dangling ID，通过 Podman df 的 unique size 估算独占层；不重复累计巨大的共享虚拟镜像大小。Docker 特有构建缓存操作禁用而非冒险调用不等价命令；不执行 system prune、--all、--external、--build-cache 或卷清理。
- pnpm 只探测已安装工具和实际本地 store，禁止 Corepack 下载。没有精确 dry-run 时展示 store 物理占用（非可回收量）；无有效路径或超时明确未知/不可执行，不直接删除目录。Conda/Micromamba 仅识别其实际 dry-run JSON；不能确认清单不允许执行。
- 实际执行前再次读取预览，验证可执行文件身份、backend/环境/本地作用域、候选身份；变化则要求重新扫描。工具使用固定参数、不调用 shell、不接收外部文本为命令；进程繁忙则保护，读取有上限/时限，停止仅针对自身启动的子进程。只统计工具实际报出的容量，不把估算、镜像物理存储或主卷可用空间变化当作执行回收。
- 任何直接 CLI 清理强制确认，明确选择的每条命令和大小；并注明非废纸篓操作。真实用户删除需本人在界面勾选确认。

## 实机只读证据
Homebrew 官方预览 20.9MB、10条记录，autoremove 无项目；pnpm 当前 store 分配 17,438,474,240 bytes（约17.44GB，不代表可释放）；真实 Docker 路径失效/Podman 别名已识别。未执行真实清理、未移动或删除用户任何文件。

17:02 最终实机只读专项：Podman 本机运行 machine 确认 109 个无容器引用的悬空镜像，可回收独占层估算 13,583,719,972 bytes（约 13.58GB），另外 1 个有容器引用的 dangling 记录不纳入清理；此处不等同宿主卷可用空间变化。其余各工具如上；9 项专项（含真实 inventory、原生 outline 勾选与取消子进程）零失败。实际执行用注入的命令回执检验，不在用户机器执行任何 prune / cleanup / autoremove。

17:09 安全补测：同一 Podman 可执行文件的默认连接改为另一台 machine、或预览后的镜像被停止状态的容器引用，两种可控 fixture 均拒绝旧预览、不调用 prune。Podman 虚拟机内 13.58GB 独占层估算单独标为 VM，不并入宿主卷预计处理量；pnpm 占用同样不计作已知回收量。工具成功报告中的 Podman guest 容量也不累加到宿主回收统计。
