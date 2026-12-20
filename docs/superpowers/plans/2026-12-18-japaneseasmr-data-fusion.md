# JapaneseASMR 新来源数据融合实施方案

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**目标：** 将 JapaneseASMR 接入应用的统一作品库。作品只按规范化 RJ 建立一条主记录；Eara、ASMR.ONE、JapaneseASMR 是向这条记录提供和更新数据的来源适配器，不是彼此隔离的数据库或独立作品库。

**架构：** 各来源适配器只负责请求、解析和来源身份映射，结果统一写入同一份 SQLite 数据库：`works.rj` 是跨来源主键，`source_works` 是同一作品下带来源出处的观测记录，用户状态只存一份。标签、CV、社团以类型化的统一实体和来源别名映射聚合；原始名称与原站链接仍按来源留证。站点 HTML 不视为稳定 API，媒体播放另设接入门槛。

**技术栈：** Flutter/Dart、现有 `http` 与 `sqflite` 仓储、HTML 解析器（选型在访问与页面结构核验后确定）、Flutter 单元及集成测试。

**Spec：** `docs/superpowers/specs/2026-12-17-asmr-client-v1-design.md` 的后续提案；JapaneseASMR 页面证据见下列参考文件与本方案记录。

**依据：** `D:\asmrk\japaneseasmr_analysis\分析报告.md`、`两页差异与资源复用建议.md`、`tag_catalog.md/json`、`front_end_assets.json`；应用现有设计见 `docs/superpowers/specs/2026-12-17-asmr-client-v1-design.md`。

## 全局约束

- JapaneseASMR 网站的应用来源键固定为 `japanese-asmr`，界面名为 `Japanese ASMR`。
- 所有来源共用一份作品库和数据库；来源键用于标明数据出处、请求适配器及可用曲目，不得据此建立来源专属数据库或互不相通的收藏库。
- `works` 是 RJ 归一后的唯一作品主记录；`source_works` 是其来源观测/更新记录，不是另一套可分离的作品库。聚合列表默认按 RJ 去重，来源筛选只是视图筛选。
- 标签、CV、社团通过统一实体 ID 和来源别名跨源查询；保留每个来源的原始名称、分类和链接。只有经规范化后完全一致或已确认的别名才自动映射；模糊相似只给出候选，不自动合并实体。
- Eara 的应用来源键是 `eara`；`earaasmr.com/api/jp-asmr/...` 中的 `jp-asmr` 是 Eara API 路由片段，不能用作 JapaneseASMR 网站来源键。
- 仓库历史上的 `jp-asmr` 数据迁移到 `eara`。不得恢复旧草稿中将 `/api/jp-asmr/search`、`/api/jp-asmr/tracks` 包装成 JapaneseASMR 网站源的实现。
- 作品只凭有效 RJ（去空格、大写并保留数字）跨来源合并；标题、社团、CV、封面或标签相同都不足以合并。
- `Requested` 只作为需忽略的分类标记：不写入作品分类/标签字段，但不能因此丢弃该作品或将其从归档结果中过滤。评级、社团、CV 与作品 Tags 分开识别。Tags 导航下的 `/cv/`、`/circles/` 索引及作品链接都必须保留其站内 URL，并能用于继续浏览相应归档。
- `source_works`、来源实体观测和 `tracks` 保留出处及来源 ID；它们仍属于同一作品库。来源导入只更新对应来源的数据，并重算共享视图，不得覆盖收藏、聆听状态、备注或播放进度。
- 自动同步限于可逆的本地读取、归一、补充和刷新；来源缺项、分页未完成或请求失败均不得删除已有记录。任何远端写操作只在明确支持、能精确映射 RJ 且由用户发起时执行。
- 首页、分页和局部详情读取属于不完整扫描；页面暂时缺失或请求失败时不得删除本地记录。当前不规划全站自动抓取。
- 不绕过 Cloudflare、反盗链、登录或其他访问控制；不抓取广告、评论，不复制站点脚本、样式或完整说明文字。
- 媒体 URL 可见不代表获得嵌入、缓存、下载或再分发许可。未确认稳定性、许可与设备兼容性前，只接入目录和原站链接，不显示可播放状态。
- 这份方案是对 V1 设计中“暂不接 JapaneseASMR 网站源”这一非目标的后续提案；V1 设计原文保持不变，实施前再以本方案为准更新需求基线。

## Review Focus

- 同一作品卡片内字段被相邻作品、Featured Posts 或 More Like This 污染 — 任务 1、2 固定卡片和推荐区边界 fixture。
- CV、社团、评级和 `Requested` 被按页面位置误分类，或把带 `Requested` 的作品丢弃 — 任务 1、2 测试目录 URL 匹配及“忽略标记但保留作品”。
- Tags/CV/Circles/说明引用/More Like This 链接丢失或点开错误页面 — 任务 1、2、3 验证目标 URL 与应用内导航。
- 归档页码/`Next` 丢失、错把详情页文章导航当归档翻页，或翻页覆盖已有缓存 — 任务 1、2、3 测试分页链接与失败续读。
- 不同来源标签的大小写、Unicode、空格或已确认别名未归一，或模糊相似导致错误合并 — 任务 3 测试原始值保留、精确映射和候选而非自动合并。
- 静态曲目、广告媒体或 `blob:` 地址被当作音轨 — 任务 1、2、4 测试媒体节点分类和播放门槛。
- 同 RJ 来源更新覆盖用户字段，或来源筛选误变成分开的作品库 — 任务 3 测试幂等聚合、RJ 去重及用户状态保护。

---

## 证据与边界

| 已核对事项 | 方案影响 |
| --- | --- |
| `.site-archive-post` 实际是作品 `<li>`；卡片中可读到 `entry-tagline`、`entry-title`、完整标题和 `CV:` 行，图片可能缺失；HTML 解析器会修复嵌套 `<p>`，使 excerpt 子节点移位 | 以整个 `li.site-archive-post` 为边界，勿只在 `.entry-excerpt` 子树内找字段。`Requested` 分类链接不保存，但作品仍保留；Featured Posts 和 More Like This 不得混入当前作品 |
| Tags 导航提供 CV、Circles 索引；`/cv/` 项链接到 `/tag/{slug}/`，`/circles/` 项链接到 `/category/{slug}/` | 两个索引页当前都直接含有目录项链接，没有归档页码或 `Next`；按实际锚点读取，不硬编码条目数。作品卡片中的 CV 文本没有独立链接，只有在目录/Tags 中找到确定匹配时才补上规范 URL |
| 作品详情的 `Tags:` 有站内链接；`/153115/` 的 Credits 社交网址显示为 `<a target="_blank">文字</a>`，但没有 `href`。`More Like This` 位于 `#yarpp_widget-3 .yarpp-related`，每项有文章 href、标题、封面和日期 | 保留真实 `href` 与无 `href` 的 URL 文本这两种情况；后者不可伪称为站点提供的 href。More Like This 单独保存为推荐作品引用，不并入当前作品或 Featured Posts |
| 标签/社团归档页末有 `nav.navigation.pagination`，其中包含页码及 `.next.page-numbers`；作品详情页另有指向相邻文章的 `rel="next"`/`rel="prev"` | 仅从归档分页容器读取 `pageLinks` 和 `nextPageUri`；绝不将详情页文章导航链接当作归档翻页 |
| 当前 `/tag/girl/` 抽样 14 个作品卡片，其中 11 个带 `Requested` 分类 | 这验证了“忽略 Requested”必须只忽略该分类标记，不能过滤作品记录 |
| `/153115/` 与 `/35977/` 的详情播放器结构不同 | 解析器须覆盖新旧两种页面模板，不能用单个样本推断全站 |
| 新页有 HLS、另一个播放器只显示 `blob:`；旧页有 MP3/M4A | 记录观察到的差异；`blob:` 不当作媒体地址，HLS/MP3/M4A 也须单独验证授权和播放可用性 |
| 新页的 12 个播放器时间点可跳转；正文有 22 条曲目文字。旧页的 13 条曲目是静态文字，没有章节跳转 | 只有绑定到实际音源的章节入口才进入可交互章节模型；静态曲目说明保留为来源详情数据，不伪造成音轨 |
| `/wp-json/` 曾返回 401，部分站内资源请求触发 Cloudflare 挑战 | 不依赖公开 REST API，不自动重试挑战或伪造浏览器访问；先验证普通页面请求及允许的抓取边界 |
| `/tags/` 目录是特定日期的快照，样本作品还出现目录未收录的标签 | `tag_catalog.md/json` 只作为开发样例，不作为静态、完整或永久标签字典 |
| 本地 `tag_catalog.json` 的 `checkedAt` 是 `2026-12-16`；含 12 个分组和 Latin/Japanese 两组索引，没有 CV/Circles 索引数据 | 它只描述 `/tags/` 快照；CV/Circles 必须分别读取 `/cv/` 与 `/circles/`，不能把本地快照当成全站标签清单 |

仓库里旧版 JapaneseASMR 草稿曾使用 Eara 的 `/api/jp-asmr/...` 路由和 `source_key = jp-asmr`。当前 Eara 适配器使用 `source_key = eara`，数据库迁移也会把历史 `jp-asmr` 改为 `eara`。新适配器必须从 JapaneseASMR 公开网页证据开始，不能沿用旧草稿的端点或来源身份。

**工程数据模型复核：** 当前 `SourceWork.rj` 必填，且已有 `pageUrl`、`metadataJson`、`tags`；SQLite `works` 以 RJ 为主键，`source_works` 在同一数据库内以 `(source_key, source_id)` 保存来源观测，`tracks` 以来源键和来源 ID 隔离曲目出处，收藏/播放状态另存。因此主库已经是跨来源 RJ 归一结构，并非每个来源各有数据库。现有 `tags_json` 只保存来源原始标签，尚不能表达跨源统一实体；为支持统一标签/CV/社团检索，任务 3 增加最小迁移及实体映射表。站点日期、Tag 链接、Credits 引用和 More Like This 仍放入来源 `metadata_json`；缺 RJ 的归档项用不持久化的 DTO 表示。

## 融合数据规则

| 数据 | 存放与归属 | 合并规则 |
| --- | --- | --- |
| 规范化 RJ | `works.rj` | 唯一跨来源身份；不能确认 RJ 的网页条目不自动导入主作品库 |
| JapaneseASMR 文章编号/路径 | `source_works.source_id` | 取作品页 URL 的稳定路径标识，例如 `/153115/` 的 `153115`；保存规范化原站 `page_url`。它不是 RJ |
| 标题、封面 URL、原始来源标签 | 同 RJ 的来源观测记录 | 只更新 `source_key = japanese-asmr` 的观测；不覆盖其他来源字段。每个来源标题都保留，统一作品标题作为聚合显示值，不因新增来源静默覆盖已有标题 |
| 站点日期、社团、CV、rating、原始完整标题及其站内链接 | `source_works.metadata_json` | 保留显示名和规范化来源 URL；站点日期不冒充 RJ 商品发售日；`Requested` 分类标记不导入，但对应作品照常导入 |
| 作品 Tags、CV、社团及链接 | `source_entity_observations` 保存来源原名、类型、来源链接和可选统一实体 ID；`metadata_json.tagLinks` 保留原始导航链接 | 共用类型化实体目录进行跨源筛选；来源标签与分类分开。仅精确规范化或确认过的别名自动归一；模糊相似仅显示候选。点击时仍打开该来源真实 URL |
| 说明/Credits 中的链接引用 | `metadata_json.descriptionLinks` 保存 `{label, href?, rawUrlText?, context, creditRole?}` | `href` 仅填页面实际提供的属性；无 href 时保留 URL 文本。仅将可严格解析为绝对 HTTP(S) URL 的文本作为用户点击时的外部打开目标，不自动请求或抓取外站 |
| `More Like This` 推荐条目 | `metadata_json.relatedWorks` 保存 `{sourceId, pageUrl, title, siteDate?, coverUrl?}` | 这是推荐关系，不是本作品的分类、来源记录或可合并 RJ；点击后再打开对应 JapaneseASMR 文章，未核实 RJ 前不导入 `works` |
| 实际音轨/文件树 | `tracks`，由 `(source_key, source_id)` 隔离 | 仅保存能从页面确认的媒体节点；空响应、解析失败或未核实的静态曲目文字不触发曲目树清空 |
| 用户收藏、分类、备注、聆听状态、播放进度 | 现有用户状态表，主键仍为 RJ | JapaneseASMR 导入不自动收藏，不改动其他来源或本地状态 |
| 同步进度 | `sync_runs`，来源键为 `japanese-asmr` | 保存运行状态和下一个待读取页面；失败保留进度并允许重试，不执行远端删除推断 |

以上来源记录、归一实体和用户状态都保存在同一 SQLite 数据库中。来源键只是数据出处，不是用户需要手动切换维护的独立数据库。聚合作品详情将展示可用来源、来源字段和音轨；按标签/CV/社团筛选时从统一实体关系查找作品，再按需显示或打开来源详情。

**统一实体的最小数据结构：**

- `catalog_entities(id, kind, canonical_name, normalized_key)`：共享标签、CV、社团身份；`kind` 区分实体类别，避免同名异类误并。
- `source_entity_aliases(source_key, kind, alias_key, entity_id, source_url, is_confirmed)`：将来源原始称呼和 URL 映射到共享实体；仅精确规范化键或人工确认映射可设为已确认。
- `source_entity_observations(rj, source_key, source_id, kind, raw_name, source_url, entity_id, observed_at)`：保留某来源对某作品的原始字段、出处及归一结果，允许实体映射为空，后续可安全补齐。

来源同步采用“读取来源观测 → 更新本来源记录 → 归一实体映射 → 按 RJ 重算聚合视图”的单向流程。请求失败、缺页或来源暂时不再返回某作品时只标记本次同步不完整，不删除作品、别名、用户状态或其他来源记录。ASMR.ONE 云歌单之类远端写入仅在该 RJ 已解析到目标服务的真实作品 ID、接口能力已确认且用户主动操作时执行；不会将 JapaneseASMR 抓取到的字段伪装成 ASMR.ONE 数据并上传。

现有 `SourceWork.rj` 是必填项，`source_works.rj` 也引用必需的 `works.rj`。因此解析结果要先经过不依赖 RJ 的归档 DTO：文章编号、原站 URL、标题等字段可用于显示和打开原站；只有存在有效 RJ 时才转换成 `SourceWork` 并写入本地作品库。缺失/无效 RJ 的条目不能伪造 RJ 或直接丢失，只作为未关联原站条目显示，不与已有作品合并。

同一 RJ 同时出现在 Eara、ASMR.ONE 和 JapaneseASMR 时，`works` 中仍只有一条作品，`source_works` 保存各自来源条目，曲目树按各自来源独立显示和播放。若 JapaneseASMR 内存在多个文章路径指向同一 RJ，保留各自来源 ID；信息流按 RJ 去重，详情中保留可核实的原站链接。

## 接入阶段

1. **访问与页面契约核验。** 在不绕过挑战的前提下确认首页分页链接、站内搜索/筛选表单是否可复用、RJ 表达方式及新旧详情模板的可读字段；核实站点规则和可使用范围。若未找到稳定的站内搜索形式，应用内搜索保留原站打开入口，不自行猜测查询 URL。若普通请求不稳定或授权边界不清，阶段结果限定为原站链接入口，不启动自动采集。
2. **目录与来源元数据。** 读取首页/分页作品卡片，以及 Tags 导航下 `/cv/`、`/circles/` 两份目录；当前目录页直接提供目录项锚点，没有归档式页码或 `Next`。作品的社团、CV、Tags 链接可继续打开相应站内归档；归档翻页只跟随分页控件真实提供的 URL。详情页补充 Tags、Credits 引用和 More Like This 推荐关系。按需缓存，不后台全量扫描作品。
3. **统一作品与实体归一。** 适配器只做来源读取；所有有效 RJ 写入同一作品主库，同 RJ 在聚合信息流和详情中只出现一次。来源可作为筛选条件和出处标记，不形成隔离的来源作品库。归一标签/CV/社团并保留别名、原文和来源 URL；用户状态按 RJ 唯一保存。保留现有默认来源设置，不擅自切换。
4. **章节/媒体播放（独立门槛）。** 仅在许可、地址稳定性、MIME/Range/CORS、Android 播放兼容性及普通访问方式均验证通过后，规划媒体播放实现。章节起播时间与正文静态曲目清单分开；无法确认的 `blob:`、广告视频和下载入口不进入播放队列。

## 文件职责

- `lib/data/remote/japanese_asmr_repository.dart`：JapaneseASMR 页面请求、分页与详情读取；请求域名固定在 `japaneseasmr.com`，遵守核验后的访问节奏。
- `lib/data/remote/japanese_asmr_parser.dart`：归档卡片、CV/Circles 目录、站内链接、归档分页、More Like This 和新旧详情模板解析；输出可无 RJ 的归档 DTO，并仅在 RJ 有效时转换为 `SourceWork`。
- `test/fixtures/japanese_asmr_archive_*.html`、`japanese_asmr_cv_directory.html`、`japanese_asmr_circles_directory.html`、`japanese_asmr_work_*.html`：覆盖经核验的页面结构；移除广告、评论及不需要的个人数据，保留测试字段。
- `test/data/remote/japanese_asmr_repository_test.dart`：请求 URI、分页续读、状态码和解析错误行为。
- `test/data/remote/japanese_asmr_parser_test.dart`：字段映射、两类详情模板、可选字段、标签/分类分离和章节/静态曲目区别。
- `lib/features/discover/discover_controller.dart`、`lib/features/discover/discover_screen.dart`：添加独立来源选项、加载/翻页和来源错误状态；保持现有 Eara 与 ASMR.ONE 分支不变。
- `lib/main.dart`（或现有生产依赖装配位置）：注入 JapaneseASMR repository，不替换 Eara repository。
- `lib/domain/source_display_name.dart`：将 `japanese-asmr` 显示为 `Japanese ASMR`；`eara` 继续显示为 `Eara`。
- `lib/data/local/work_repository.dart` 与 `lib/data/local/app_database.dart`：在现有 RJ 主库上增加统一实体表与来源观测映射，不创建来源专属数据库；迁移需保留旧 `tags_json` 原文及用户状态。章节起播字段仍另行评估。
- `lib/domain/catalog_entity.dart`、`lib/data/local/catalog_entity_repository.dart`：提供类型化共享实体、来源别名确认及作品实体查询；近似匹配只产出候选，不自动改写已有映射。
- `test/features/catalog_flow_test.dart`、`test/data/local/work_repository_test.dart`：验证来源接入后的跨来源合并和用户状态保护。

## 实施任务

### 任务 1：冻结访问与 HTML 解析契约

**文件：**
- 新建：`test/fixtures/japanese_asmr_archive_*.html`
- 新建：`test/fixtures/japanese_asmr_cv_directory.html`
- 新建：`test/fixtures/japanese_asmr_circles_directory.html`
- 新建：`test/fixtures/japanese_asmr_work_*.html`
- 参考：`D:\asmrk\japaneseasmr_analysis\分析报告.md`
- 参考：`D:\asmrk\japaneseasmr_analysis\两页差异与资源复用建议.md`

**接口：** 本任务不改运行代码；产出可解析页面字段表、目录与归档分页规则、缺失 RJ 的显示/导入边界、访问失败降级行为及两种详情模板的脱敏 fixture。

- [ ] 逐项核对普通页面请求可读取的归档页、`/cv/`、`/circles/` 和两种作品详情模板；REST 401、Cloudflare 挑战或访问规则不允许时记录为不可自动读取。
- [ ] 固定 fixture 中 `source_id`、有效/无效 RJ、标题、站点日期、rating、社团、CV、封面与标签的预期值；带 `Requested` 的卡片仍产生归档条目，但该分类不进入作品字段。
- [ ] 固定索引链接规则：`/cv/` 目录项指向 `/tag/{slug}/`，`/circles/` 目录项指向 `/category/{slug}/`；按实际锚点读取，不依赖固定数量或虚构目录分页。
- [ ] 固定卡片边界：以 `li.site-archive-post` 为单位读取字段；兼容 HTML 解析器对嵌套 `<p>` 的修复，不只查 `.entry-excerpt` 子树。Featured Posts、广告、评论、More Like This 和相邻卡片不得污染当前作品。
- [ ] 固定归档页 `nav.navigation.pagination` 中的页码和 `.next.page-numbers`；作品详情的 `rel=next/prev` 只表示相邻文章，不作为归档 cursor。
- [ ] 固定作品 Tags 和 More Like This 推荐条目的目标 URL；说明/Credits 保存真实 `href` 或明确标注无 href 的 URL 文本，不跟踪抓取外站。
- [ ] 在 fixture 中分别标出播放器实际章节时间点与静态曲目文本；确认只有前者有可跳转起点。
- [ ] 通过门槛：无需绕过挑战即可稳定读取公开 HTML，且所需字段在两个模板中可定位；否则只保留原站链接阶段，暂停自动解析实现。

### 任务 2：JapaneseASMR 页面解析与来源仓储

**文件：**
- 新建：`lib/data/remote/japanese_asmr_parser.dart`
- 新建：`lib/data/remote/japanese_asmr_repository.dart`
- 新建：`test/data/remote/japanese_asmr_parser_test.dart`
- 新建：`test/data/remote/japanese_asmr_repository_test.dart`
- 修改：`pubspec.yaml`（仅当选用的 HTML 解析器依赖尚未存在）

**接口：**
- `JapaneseAsmrRepository.loadArchive(Uri pageUri) -> Future<JapaneseAsmrPage>` 返回 `items: List<JapaneseAsmrArchiveItem>`、`pageLinks: List<Uri>` 和 `nextPageUri: Uri?`；归档条目 DTO 保存 `sourceId/pageUrl/title` 等列表字段，`rj` 可空。只有有效 RJ 的条目才可转换为 `SourceWork` 并写入 `source_works`。
- `JapaneseAsmrRepository.loadWork(Uri pageUri) -> Future<JapaneseAsmrDetail>` 返回归档条目、可选的有效 `SourceWork`、More Like This 关系及能被证据确认的媒体树；没有有效 RJ 时保留原站条目，不写入 RJ 主作品库。
- `JapaneseAsmrDirectoryEntry` 保存 `{name: String, sourceUrl: Uri}`；`loadCvDirectory()` 解析 `/cv/` 名称与 `/tag/{slug}/` 来源链接，`loadCircleDirectory()` 解析 `/circles/` 名称与 `/category/{slug}/` 来源链接。当前观察到的目录页直接含目录锚点，无页码/`Next`。
- `loadArchive` 接受核验过的首页、标签、社团和分页归档 URL；`loadWork` 仅接受作品页 URL。所有请求固定 `https://japaneseasmr.com` 主机，不跟随抓取说明中的外站链接。
- 每个作品使用 `sourceKey: 'japanese-asmr'`；`sourceId` 来自稳定文章路径；RJ 通过 `normalizeRj` 校验。
- 只有任务 1 核实站内搜索表单后才实现站内搜索；否则 Discover 显示原站搜索入口，不臆造 WordPress 查询参数。

- [ ] 先写解析器测试：卡片边界、CV/Circles 索引、社团 URL 匹配、CV 与 Tags 链接保存、`Requested` 标记忽略但卡片保留、说明/Credits 的 href 与纯 URL 文本、More Like This 的标题/文章路径/日期/封面、新旧详情模板、缺失/无效 RJ、章节时间戳和静态曲目文本。
- [ ] 运行定向测试，确认新解析行为尚未实现时失败。
- [ ] 实现归档、CV/Circles 索引与详情解析；保留标签/社团/CV 的来源 URL 和链接文字，只忽略 `Requested` 分类字段而保留作品，不把网页日期写成商品发售日期。
- [ ] 先写仓储测试：仅跟随归档分页控件给出的页码与 `Next` href，不将详情页 `rel=next` 当分页；验证评级/CV/社团/Tag 归档打开、RJ 参数/路径保真、HTTP 错误停止当前同步、非站点主机 URL 被拒绝。
- [ ] 实现有限并发、逐页同步和可续读 cursor；任何失败都保留已有缓存和未完成 cursor。
- [ ] 运行 `flutter test test/data/remote/japanese_asmr_parser_test.dart test/data/remote/japanese_asmr_repository_test.dart`，确认通过。

### 任务 3：RJ 融合、来源选择与状态保护

**文件：**
- 修改：`lib/features/discover/discover_controller.dart`
- 修改：`lib/features/discover/discover_screen.dart`
- 修改：`lib/main.dart` 或实际生产依赖装配文件
- 修改：`lib/domain/source_display_name.dart`
- 修改：`lib/data/local/app_database.dart`、`lib/data/local/work_repository.dart`
- 新建：`lib/domain/catalog_entity.dart`、`lib/data/local/catalog_entity_repository.dart`
- 测试：`test/features/catalog_flow_test.dart`
- 测试：`test/data/local/work_repository_test.dart`
- 新建测试：`test/data/local/catalog_entity_repository_test.dart`、`test/data/local/app_database_migration_test.dart`

**接口：**
- Discover 对 `selectedSource == 'japanese-asmr'` 调用 JapaneseASMR adapter；Eara 仍调用 `EaraRepository`，ASMR.ONE 仍调用 `AsmrOneRepository`。
- 导入仍经 `WorkRepository.upsertSourceWork(SourceWork)`，规范化 RJ 是跨来源唯一连接键。
- 同 RJ 来源观测各自保留 `sourceKey/sourceId/title/raw tags/metadata/tracks`；`works` 只保留一条 RJ 主记录，聚合 UI 在一份作品详情中展示来源出处，不把来源选择当作数据库分区。
- 新增 `CatalogEntityRepository.resolveObservation({required String sourceKey, required String sourceId, required String kind, required String rawName, Uri? sourceUrl}) -> Future<CatalogEntityResolution>`；结果含 `{int? entityId, bool isConfirmed, List<CatalogEntityCandidate> candidates}`。先做 Unicode NFC、首尾裁剪、连续空白折叠和 Latin 大小写规范化；唯一精确键或已确认别名命中时复用，首次出现的键建立暂定共享实体，冲突和模糊相似只返回候选并保留未归一观测。
- 新增共享实体查询：按已归一实体查找关联 RJ，并返回各来源原始名称及 URL；原始标签继续写入 `tags_json`/来源元数据，保证映射可逆。
- 无有效 RJ 的 `JapaneseAsmrArchiveItem` 保留为可打开原站的未关联列表项，不调用 `upsertSourceWork`，也不创建占位 RJ。
- JapaneseASMR 卡片与详情保留社团、CV、Tags 链接；点击站内链接打开其对应归档。Credits 的真实 href 可外部打开；没有 href 的绝对 HTTP(S) URL 文本只在用户点击时作为外部目标，不自动抓取。
- Discover 提供 `/cv/` 与 `/circles/` 目录入口，点选目录项后以其实际链接展示关联作品；目前只对归档列表使用页码和 `nextPageUri`。
- 作品详情把 More Like This 显示为独立推荐列表，保留标题、原站文章路径、日期和可选封面；不将推荐条目当作当前来源作品导入或与当前 RJ 合并。

- [ ] 写集成测试：同一 RJ 从 Eara 和 JapaneseASMR 导入后只产生一条 Work 和两条来源记录，曲目树互相独立。
- [ ] 写测试：无 RJ 的归档 DTO 仍显示并能打开原站，但不会创建 `works` 或 `source_works` 记录。
- [ ] 写回归测试：JapaneseASMR 重新导入或请求失败时，既有收藏、备注、聆听状态、播放进度及 Eara 曲目均不变。
- [ ] 写测试：重复导入同一站点路径幂等；同来源不同路径但同 RJ 不产生两张信息流卡片。
- [ ] 写统一实体测试：精确规范化的跨源标签归一到同一实体；显式确认别名后跨源查询命中同一批 RJ；仅模糊相似时保留独立实体并返回候选。
- [ ] 写迁移测试：从 schema v9 升级后，旧 `tags_json` 原文、作品 RJ、收藏/备注/聆听状态及播放进度全部保留。
- [ ] 接入聚合信息流、来源出处/筛选、下一页加载和详情打开；默认信息流按 RJ 去重且不按来源分库；仅在任务 1 证实 URL 规则时接入站内搜索，否则提供原站搜索入口。首次接入不改变默认来源值。
- [ ] 写 UI 测试：CV、社团、作品 Tag 链接打开正确的 JapaneseASMR 归档；Credits 的 href/纯 URL 文本按各自来源打开；More Like This 各项打开其自身文章；`Next` 请求准确的归档下一页并追加结果，不重置当前过滤归档。
- [ ] 验证 `sourceDisplayName('japanese-asmr') == 'Japanese ASMR'`、`sourceDisplayName('eara') == 'Eara'`，并确认旧 `jp-asmr` 迁移仍只指向 Eara。
- [ ] 运行来源解析、仓储及目录流程定向测试。

### 任务 4：章节与播放能力的单独验收

**文件：**
- 修改（如确有必要）：`lib/domain/track_node.dart`、`lib/data/local/app_database.dart`、`lib/data/local/work_repository.dart`
- 修改（如确有必要）：`lib/features/work/work_detail_screen.dart`、`lib/features/player/playback_controller.dart`
- 测试：相关 track/parser、迁移、详情和播放器测试

**接口：** 静态曲目仍是说明数据，不加入 `audioTracksForSource`；章节节点必须关联到一条已确认可播放的来源音轨，并有明确起始毫秒值。若现有 `extraJson` 无法安全表达播放跳转，再新增显式 `startOffsetMs` 并增加 SQLite 迁移。

- [ ] 对 HLS、MP3/M4A 与站点播放器逐项验证许可、有效期、MIME、Range/seek、CORS 和 Android 解码；不把一次 DOM 可见当作长期可用证明。
- [ ] 仅对已验证媒体添加测试：静态曲目不入队，章节点定位正确且不自动播放。
- [ ] 若需数据库迁移，测试升级前后数据、RJ 收藏/播放状态保留及章节毫秒精度。
- [ ] 未通过接入门槛时保留原站打开入口，并明确无应用内播放能力；不通过伪造 Referer、Cookie 或挑战绕过补齐播放。

## 验收标准

- Eara 的 `eara` 身份、路由、默认设置及既有记录不受 JapaneseASMR 接入影响；`jp-asmr` 不再作为 JapaneseASMR 来源键。
- Eara、ASMR.ONE、JapaneseASMR 的有效同 RJ 数据汇入同一条 Work；来源观测和曲目出处可追溯，用户状态只有一份。
- 经确定性规范化或确认的同义标签/CV/社团可跨源查询；未确认的模糊匹配不自动合并，原始标签与来源链接可恢复。
- 同步具备分页续读、幂等写入和失败保留；没有完整权威快照时不删除远端未出现的本地记录。
- 作品卡片与详情中的社团、CV、Tags 链接均保留并可打开对应归档；目录链接可浏览相关作品；归档页末 `Next` 按当前归档地址加载后续页。带 `Requested` 的作品仍出现在结果中，只不保存该分类标记。
- More Like This 条目单独保留并可打开，不混入当前作品、Featured Posts 或 RJ 合并关系。
- rating、被忽略的 `Requested` 分类标记与作品 Tags、站点日期与 RJ 发售日期、播放器章节与说明文本均有不同字段语义；无效 RJ 条目可浏览原站但不写入 `SourceWork`。
- 普通 HTML 访问或许可条件不满足时，应用退化为原站链接，不能把受挑战页面误当作品数据或播放器。
- `flutter test`、`flutter analyze`、`git diff --check` 通过；若发生数据库迁移，再额外验证旧版本升级及用户状态保留。

## CV、社团、标签、推荐关系与分页解析

**复核记录（2026-12-18）：** 使用普通页面 GET 和右侧 in-app browser 核对 `/tags/`、`/cv/`、`/circles/`、`/tag/girl/`、`/category/072labo/`、`/153115/`、`/153271/`、`/35977/`。用户说明其常用浏览器装有反广告插件；本次右侧浏览器抽查的 More Like This 控件仍可见。广告位可能随扩展变化，不作为字段边界。下列数量和页面内容只是本次快照，不作为固定常量。

- **归档卡片：** 当前 DOM 中作品节点是 `<li class="site-archive-post ...">`，包含 `entry-tagline`、`entry-title` 和完整标题/CV 文字。日期取 `<time datetime>`；文章编号取作品链接路径（如 `/153271/`）；封面从卡片内图片的 `data-src` 读取，字段可缺失。完整标题含展示编号、社团和 RJ；`[261214]`、文章路径 ID、`RJ01794071` 是不同标识。HTML 中 excerpt 的嵌套段落会被浏览器解析器重排，因此字段搜索必须限制在当前 `li`，不能只依赖 `.entry-excerpt` 子树。
- **`Requested`：** 只忽略这个分类字段，不删除带该分类的作品。当前 `/tag/girl/` 页 14 张作品卡片中有 11 张含 `Requested`，是防止误过滤的回归样本。
- **CV 目录与 CV 文本：** `/cv/` 的目录项链接到 `/tag/{slug}/`；本次页面报告 2,158 项，链接可在同页 DOM 中检出，没有归档式页码或 `Next`。卡片 `CV:` 行与详情 `#voice_actors` 是纯文本而非独立链接，需保留原名和顺序。只有在 `/cv/` 目录或作品 `Tags:` 中找到确定的对应 Tag URL 时才填写 CV URL；不能从名字自行拼 slug。目录数量会变化，不写死。
- **社团与分类：** `/circles/` 项链接到 `/category/{slug}/`；本次页面报告 2,812 项，同样没有归档式页码或 `Next`。评级按 `/category/rating/...` 识别，`Requested` 分类忽略但保留作品；其他社团候选须与目录项规范化 URL 精确匹配。保留全部匹配的社团链接，不按分类链接最后一段猜测。
- **作品 Tags：** 详情 `Tags:` 区每项保留显示名和实际目标 URL。JapaneseASMR 站内链接用于继续打开对应归档；CV 目录与普通作品 Tags 共用 `/tag/` 路径，因此用目录链接成员关系识别 CV。
- **说明与 Credits：** `/153115/` 中插画、声优、协力、Logo 等角色说明及 URL 文本都在作品介绍中；多个 URL 外观的 `<a target="_blank">` 实际没有 `href`。结构保存为 `descriptionLinks: [{label, href?, rawUrlText?, context, creditRole?}]`：原样记录真实 href；缺 href 时保留文本并标记来源，不伪造站点链接。只有显式、可严格解析为绝对 HTTP(S) 的 URL 文本，才可在用户点击时交给外部浏览器；不请求外链，不把这些 Credits 误归类为 CV 或社团。
- **More Like This：** 详情页中的 `#yarpp_widget-3 .yarpp-related` 是独立推荐区；每个 `li` 包含 `a[rel~="bookmark"]`、标题、`img[data-src]` 和 `.crp_date`。本次两篇详情均显示四条推荐。将其保存为 `metadataJson.relatedWorks: [{sourceId, pageUrl, title, siteDate?, coverUrl?}]` 并在详情中独立展示；该区没有可确认 RJ，不从标题或封面 URL 推断 RJ，也不自动导入或抓取推荐文章。
- **分页：** 归档页末使用 `nav.navigation.pagination` 内的页码和 `.next.page-numbers`；例如 `/tag/girl/` 的 Next 指向 `/tag/girl/page/2/`。详情页的 `rel="next"`/`rel="prev"` 是相邻作品导航，不能作为归档 cursor。只接受 JapaneseASMR 主机，翻页失败时保留缓存和 cursor。`/cv/`、`/circles/` 当前是目录页，不虚构分页。
- **持久化字段：** `source_works.tags_json` 保存作品 Tags 名称；`metadataJson` 保存 `siteDate`、`rating: {name, sourceUrl}`、`circles: [{name, sourceUrl}]`、`cv: [{name, sourceUrl?}]`、`rawArchiveTitle`、可无歧义解析的 `embeddedDisplayCode`、`tagLinks`、`descriptionLinks` 和 `relatedWorks`。`Requested` 分类不保存，但所属作品保留。
- **RJ 边界与样本：** 现有 `SourceWork.rj` 必填，因此缺失/无效 RJ 的归档 DTO 仍可显示和打开原站，但不能写入 `works/source_works`。`/153115/` CV 为 Sakura Tange、Korisu；`/153271/` CV 原文为 Rio Fujimura、赤井るーと；旧模板 `/35977/` CV 为 Korisu。测试分开断言归档作品、Tags、Credits、章节、Featured Posts、More Like This 和评论的边界。

## 待确认事项

- JapaneseASMR 公开页面在目标环境中的普通请求是否持续可读，以及站点规则是否允许此类目录索引。
- 音频、封面、作品说明和离线缓存分别有哪些许可；这些确认决定媒体阶段能否启动。
- JapaneseASMR 在合并库的标题是否继续沿用现有首条导入标题；本方案默认不覆盖 `works.title`，来源页面始终展示该来源自己的标题。
