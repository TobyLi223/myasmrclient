# Kikoeru 收藏与设置实现对照

核对日期：2026-12-18  
参考源码：`D:\asmrk\reference\decompiled\kikoeru-cnl-final`

## Kikoeru 收藏/歌单

- `sources/p251q9/C4970c0.java` 构造歌单抽屉：未选择歌单时显示“我的收藏”，其余条目显示歌单；选择状态随歌单 ID 更新。
- `sources/bg/C0806p.java` 的歌单模型包含 `id`、`name`、`description`、创建/更新时间、作品数、最新作品和封面；`__SYS_PLAYLIST_LIKED`、`__SYS_PLAYLIST_MARKED` 是系统歌单。
- `sources/na/AbstractC4341o.java` 将系统歌单 ID 显示成用户可读名称，并提供聆听状态：标记、正在收听、已听完、重听、稍后收听。
- `sources/p010a9/C0072k.java` 创建和编辑歌单元数据；`sources/p251q9/C4986k0.java` 按作品 ID 批量加入或移出歌单；`sources/ba/C0672x0.java` 查询、点赞和删除账户歌单。这些是登录账户的远端 API。
- CNL APK 的 DEX 字符串确认存在 `/api/playlist/get-playlists`、`/api/playlist/get-playlist-works` 和 `/api/playlist/get-work-exist-status-in-my-playlists`。Neiro 解包中的 `sources/J3/C0320p.java` 保留了对应请求实现：歌单列表使用 `filterBy`、`page`、`pageSize`；歌单作品使用 `id`、`page`、`pageSize`，响应分别包含 `playlists`、`works` 和分页数据。
- 收藏工作项仍按作品 ID 关联歌单；迁移到本应用时应使用规范化后的 RJ 作为本地关联键，避免 Eara、ASMR.ONE 的同一作品重复收藏。

## Kikoeru 设置

- `sources/p267r9/AbstractC5226f.java` 将设置分成界面、音乐、歌词、杂项、数据、黑名单、账户和卡片等组。
- `sources/p010a9/C0075n.java` 展开界面设置中的布局、列表布局、推荐、动画、歌单抽屉和背景配置。
- `sources/p011aa/C0084b.java` 保存 `useListLayout`；列表布局开启时配置横向最小宽度（默认 360 dp，范围 150–500），关闭时配置竖向最小宽度（默认 170 dp，范围 100–250）。同组还有卡片背景色和首页推荐开关。
- `sources/na/AbstractC4341o.java` 定义目录排序字段，包括更新、评分、发售日期、评论、下载量、价格、评价、作品 ID、年龄分级和随机；升序/降序是独立选项。

## 本应用映射

- 本应用同时保留两个互不覆盖的收藏体系：SQLite 中按规范化 RJ 保存的本地收藏，以及 ASMR.ONE 账户下同步读取的云端歌单。Eara 来源也可以加入本地收藏，不要求登录。
- `saved_state` 是本地收藏总集和聆听状态的真源；自建分类只维护 RJ membership。ASMR.ONE 云歌单由账户 API 提供，读入歌单作品时只缓存作品源元数据，不自动把作品加入本地收藏。
- 云歌单视图支持重新拉取账户歌单及作品；其中“我喜欢的”和“我的标记”映射成可读名称。作品卡片上的书签按钮单独修改本地 RJ 收藏状态。
- 收藏页复用 `WorkCard`，保留同一套封面比例、字段可见性、字段排序、标签颜色和点击行为。
- 设置页将布局、热门区、主题、默认音源、卡片字段、播放自动下一首等偏好写入 `app_settings`，让首页和收藏页共同读取。
- 收藏排序应支持本地有据可查的维度；作品源元数据可能缺失时保持稳定排序，不能因空值丢失收藏项。

## 当前实现状态

- 卡片字段、特殊标签颜色、布局开关、横竖屏卡片最小宽度和热门区开关已接入设置及首页/收藏页。
- SQLite 本地收藏支持排序、升降序、聆听状态筛选、本地分类创建/改名/删除和 RJ 分类成员关系；云端歌单浏览使用单独的账户 API 状态。
- 本轮尚未运行整合测试、打包或安装；云端歌单的创建、改名、删除及成员编辑入口尚未接入。
