# Spotlight Index Lab — 开发缓存索引实测（2026-12-25）

## 结论

在当前 Mac（Mac16,7，14 个逻辑 CPU，48 GiB 内存，macOS 27.3.1 / 26C91）使用真实系统 Spotlight，对同等合成文件变更负载进行了 6 轮对照。只排除缓存，保留源码，Spotlight 进程族平均占用 **194.67% → 12.20%（下降 93.73%）**，mds_stores 单进程平均 **24.97% → 1.62%（下降 93.51%）**。两轮 A/B 结果一致。200 个源码文件均可搜索；无需把整个代码根目录排除。

不要将 100% 单核占用理解为整台 Mac 的 CPU 比例；不要将合成负载下降比例当作真实所有开发项目的保证。本实验没有直接测温度、功耗、磁盘 I/O，也没有改变用户真实 Spotlight Privacy 配置：采用 Apple 已文档说明的 `.noindex` 目录机制作为可控排除代理，而非断言 Privacy 列表的每个实现细节完全相同。

## 第一阶段：实际可查询性

独立临时 Documents 目录中，每组路径创建相同唯一名称的文本探针，`mdfind -onlyin <test-root> 'kMDItemFSName == "<unique-name>"c'`，每 5 秒检查，共 60 秒。系统磁盘索引启用；无手工 `mdimport`，无重建、无关闭整盘。

| 目录 | 60 秒后 Spotlight 精确文件名查询 |
|---|---|
| source | 1 |
| node_modules/package-a | 1 |
| project/target | 1 |
| project/dist | 1 |
| project/build | 1 |
| project/__pycache__ | 1 |
| project/ordinary-cache | 1 |
| project/marker-cache（事先放置 .metadata_never_index） | 1 |
| project/.git/objects | 0 |
| project/.git/hooks | 0 |
| project/.build | 0 |
| project/.next/cache | 0 |
| project/cache.noindex | 0 |

因此普通子文件夹内放置 `.metadata_never_index` 在本机此次测试未实现排除。隐藏路径搜不到不等于绝无任何 metadata / FSEvents 处理，需结合第二阶段 CPU 证据。单独 `mdls` 对隐藏路径也可返回基本 metadata，不能把该返回当作已被全局索引的证据。

## 第二阶段：六组相同负载

每组使用新目录，创建 200 个源文件、5250 个模拟缓存文件（JS、TS、JSON、TXT、O 后缀），追加修改 400 次，五个波次相隔 3 秒。八组缓存子目录为 `node_modules/package-a`、`node_modules/package-b`、`target/debug`、`dist`、`__pycache__`、`build`、`.build`、`plain`。32 秒观察窗、10 秒间隔，A/B 反向执行复测。

- A1/A2：普通缓存父目录，源文件保留索引。
- B1/B2：缓存放在 `cache.noindex` 父目录，源文件保留索引。
- C1：整个合成项目目录使用 `.noindex`，源码与缓存均不可查。
- D1：缓存负载置于隐藏 `.git` 父目录（仅模拟同名隐藏目录，不是真实 Git 对象写入），源码保持可查。

约 0.5 秒间隔记录系统 `ps -axo pid=,time=,%cpu=,comm=` 的 mds、mds_stores、mdworker、mdworker_shared、mdwrite 等累计 CPU 时间差，合计 CPU-seconds / wall time。短命 worker 若恰好在两次采样间退出可能漏计，因此属于保守的进程族采样；整机其他并发负载、索引延迟可能干扰。查询在 CPU 采样窗结束后进行。百分比为单逻辑核容量。

| 场景 | 进程族均值 | 进程族 P95 | mds_stores 均值 | mds_stores P95 | 可查询缓存文件 | 可查询源文件 |
|---|---:|---:|---:|---:|---:|---:|
| idle-before | 2.61% | 15.81% | 0.52% | 1.77% | — | — |
| B1 | 12.98% | 70.26% | 1.51% | 10.56% | 0 | 200 |
| A1 | 198.18% | 317.25% | 25.75% | 252.83% | 4594 | 200 |
| C1 | 1.89% | 10.52% | 0.56% | 1.79% | 0 | 0 |
| D1 | 12.62% | 73.60% | 1.67% | 8.96% | 0 | 200 |
| A2 | 191.16% | 283.80% | 24.18% | 230.49% | 4594 | 200 |
| B2 | 11.42% | 76.95% | 1.73% | 10.49% | 0 | 200 |
| idle-after | 1.28% | 3.56% | 0.64% | 1.78% | — | — |

A/B 两轮等权平均：

- 进程族 CPU 时间 63.24 → 3.95 CPU 秒（降 93.75%），平均 194.67% → 12.20%（降 93.73%）。
- mds_stores CPU 时间 8.11 → 0.525 CPU 秒（降 93.53%），平均 24.965% → 1.620%（降 93.51%）。
- A 缓存查到 4594/5250，与隐藏 .build 子组的 656 项未返回吻合；B/C/D 查到 0。
- D 与 B CPU 接近；当前系统无需单独为隐藏 .git 添加额外排除。不要把整个 Git worktree 源码隐藏。
- C 很接近空闲水平，但代价是失去 200 个源文件的 Spotlight 查询。B 是更务实的折中。

## 产品实现建议：Developer Index Guard

1. **优先识别可查询、高 churn、可重建的开发产物**：node_modules、项目确认的 Rust target、Python __pycache__、明确框架的 visible cache。build/dist 通用名称不得直接自动排除；可能含用户需检索的交付文件。已经默认不返回的隐藏 .git/.build/.next 降级，不重复处理。
2. 用户选择开发根目录，复用清理模块已有识别能力，限定目录扫描，FSEvents 合并/去抖/限流；不需常驻全盘轮询。显示真实索引 CPU（进程族/单独 mds_stores），可选候选预览及回退。
3. 官方 Search Privacy UI 可添加具体子目录；当前没有已验证的公开稳定自动维护列表 API。不要修改私有索引数据库、不要用 mdutil -E 重建或 mdutil -i off 对整个卷操作；本机 mdutil 手册说明其作用对象是 mounted volumes。不要重命名 node_modules、.git 或直接改造项目结构。
4. 对可配置编译输出路径的工具，可在用户主动选择后使用官方支持的输出路径配置到 .noindex 目录（优先新项目而非迁移已有数据）。对固定路径目录，先提供可复核的路径级 Privacy UI 工作流。实际启用和撤销须另行测试。
5. FinderX 本身已经有 Spotlight + 文件系统流式检索能力；不应声称 Spotlight 查询还能返回已排除文件，如需查找由用户主动启用有界本地文件检索。

Apple 官方出处：
- [Spotlight indexing and search results](https://support.apple.com/en-gb/102321)
- [Prevent Spotlight searches in specific folders or disks](https://support.apple.com/en-ng/guide/mac-help/mchl1bb43b84/mac)
- [Apple developer: locating a missing debug symbol file（.noindex 对 Spotlight 的影响）](https://developer.apple.com/documentation/xcode/locating-a-missing-debug-symbol-file)

## 安全与证据

真实项目、个人文件、系统搜索隐私列表和磁盘索引配置均未修改。仅生成并删除自建临时合成目录（32,715 个文件）；清理后 `mdutil -s /` 仍显示 Indexing enabled。未安装、启动或提交 FinderX 改动。匿名化探针查询、CPU 样本及原始统计见 [SPOTLIGHT_INDEX_LAB_RESULTS.json](SPOTLIGHT_INDEX_LAB_RESULTS.json)。
