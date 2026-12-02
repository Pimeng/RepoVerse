# 数据模型与 JSON

桌面产品版本、CLI JSON 的 `schema_version`、应用索引格式与工作区保存格式分别演进。当前桌面产品为 `v0.6.0-alpha`。对象 ID 和原始 Git 路径字节用于跨查询定位，行号用于当前会话的拓扑、布局、搜索与播放。持久工作区通过完整对象 ID 将记录投影到新会话。索引格式见[仓库索引](repository-index.md)，保存格式见[本地空间工作区](#本地空间工作区)。

所有 JSON 命令输出一行 UTF-8 JSON，封装格式为 `{"schema_version":1,"data":...}`。无结果的集合输出空数组。可选字段使用 JSON `null`，命令失败通过 stderr 和退出码表示。

`ObjectId` 是完整的小写十六进制字符串，由 Git 对象格式决定长度。`Bytes` 对有效 UTF-8 使用 `{"encoding":"utf8","data":"README.md"}`，对其他字节使用标准 Base64，例如 `{"encoding":"base64","data":"/w=="}`。文件名、文件内容、引用名、Git 身份、提交消息和 Patch 均保留原始字节。模式是八进制字符串，如 `"100644"`。

## 命令结构

| 命令 | `data` |
| --- | --- |
| `info` | `git_dir`、`common_dir`、`work_tree`、`is_bare`、`is_shallow`、`object_format`、`head`、`remotes[]` |
| `refs`、`branches`、`tags` | 数组，每项有 `name`、`kind`、`id`、`symbolic_target`、`commit_id` |
| `commits` | `page`、`tips[]`、`commits[]` |
| `graph` | `page`、`tips[]`、`graph` |
| `tree` | 根树 `id` 和 `entries[]`，每项有 `path`、`id`、`kind`、`mode` |
| `show` | `path`、`id`、`kind`、以字节计的 `size`、`content` |
| `diff` | `from_tree`、`to_tree`、`changes[]`、`patch` |

`head.state` 可能为 `attached`（含 `reference` 与 `id`）、`detached`（含 `id`）或 `unborn`（含 `reference`）。每个 remote 有 `name`、`fetch_urls[]` 和 `push_urls[]`。引用的 `kind` 可为 `local_branch`、`remote_branch`、`tag` 或 `other`。`id` 为引用的直接对象 ID，`commit_id` 为递归解引用后的 Commit ID，若无则为 `null`。

每个 Commit 有 `id`、`parents[]`、`tree`、`author`、`committer`、`author_date`、`committer_date`、`message`、`encoding`。身份包含 `name` 和 `email`。日期包含 `unix_seconds` 和 Git 原始时区偏移 `offset`，例如 `"+0530"`。Commit 的 `encoding` 为原始 Git 编码声明或 `null`。`message.encoding` 为字节在 JSON 中的表示方式。

树条目的类型包括 `blob`、`tree`、`symbolic_link`、`submodule`。递归列表含中间目录，路径相对于请求的根树。每个 Diff Change 有 `kind`、`old`、`new`、`similarity`、`additions`、`deletions` 和 `binary`。类型包括 `added`、`deleted`、`modified`、`renamed`、`type_changed`。存在的每一侧提供 `path`、`id`、`mode`、`kind`。重命名时 `similarity` 为 0–100 的 Git 相似度。Git 标记为二进制的变化使用 `null` 行数。空 Patch 是空字节串，省略 Patch 时为 `null`。

## 提交 DAG

`page` 包含 `skip`、`limit`、`has_more`。`tips` 是实际起点的 Commit ID。图中的 `nodes[]` 包含 `id` 和按 Git 对象顺序存储的 `parents[]`。`topological_order[]` 在已加载图中将子节点排在父节点之前。`refs[]` 给出 `name` 与 `tip`，可指向页外节点。

`missing_parents[]` 收集在当前图内没有对应节点的父 ID。来源可能是分页、显式排除、shallow 边界或对象确实缺失。它们不会被当作根。父查询保留这些边，子查询也支持以边界 ID 为起点。可达性查询返回当前图中实际加载的节点。从多个引用读取各自可达的历史，可以覆盖独立根和合并提交。

## 桌面桥接

CLI 沿用 `schema_version: 1`。桌面 GDExtension 使用原生 Godot 数据容器传输结果，无需调用 CLI。任务结果携带 ID、类别、完成状态和结构化负载。历史文件请求携带树对象 ID 和 `PackedByteArray` 路径。显示用字符串会转义无效 UTF-8 和不可见控制字符，对象 ID 始终保留全长。二维图的行、通道、视口与布局边只属于布局和应用状态。

桥接调用返回任务 ID，`poll()` 在尚无有效事件时返回空字典。成功事件有 `id`、`kind`、`ok: true`、`data`。高亮结果另外含顶层 `rows: PackedInt32Array`。失败事件有 `ok: false`、`canceled` 和显示用的 `error`。成功负载中的 `bridge_ms` 是构造 Godot 数据容器的毫秒数。工作区按会话和同类请求 ID 丢弃过期结果。

### 固定快照、索引与搜索

| 负载 | 字段与含义 |
| --- | --- |
| `snapshot` | `count` 为当前已布局行数，`more` 表示窗口以外仍有历史。`covered` 为本次捕获的可搜索提交数，`complete` 表示已覆盖从固定起点可达的全部提交。 |
| 快照中的引用 | `head_state`、`head_ref`、`head` 与 `refs[]` 共同描述捕获时的指向。`refs[].object` 是引用的直接对象，`target` 是解引用后的提交，无提交时为空字符串。 |
| 索引状态 | `cache_bytes` 为当前索引占用，`cache_hits`、`cache_misses` 是此次读取的对象命中数与缺项数，`cache_status` 是状态或降级说明。`manage_cache("clear")` 与 `manage_cache("all")` 返回 `kind = "cache"`。重建由清理和重开组成。 |
| `history` | `entries[]` 的每项包含 `row`、全长 `id`、`title`、`author`、`when`。行号从零开始，`when` 为提交者 Unix 秒。`more` 表示本查询下一页还有命中，`covered` 与 `complete` 描述搜索所用快照。 |

`search_history(text, tip, offset, criteria)` 接受可组合的 `author`、`committer`、`message` 字符串，`start`、`end` 是含端点的提交者 Unix 秒，`merges` 为布尔值。引用条件使用当前快照中的提交起点。`offset` 是已跳过的匹配项数，每页最多 200 项。至少四位的纯十六进制通用输入按对象 ID 前缀匹配，其他通用文本匹配提交消息或身份。原有 `history(text, tip, offset)` 使用相同结果格式和默认条件。

会话内的固定行号可超过图形窗口。`locate(id)` 在已布局图中返回 `Vector2i(lane, row)`，未定位时为 `(-1, -1)`。搜索结果中的 `row` 来自可达顺序，图形可承载的行可通过 `load_more(row + 1)` 载入，再以完整 ID 校验。超过一百万行绘图上限的命中仍可用完整 ID 读取提交详情。搜索范围受捕获上限与临时存储可用性约束，客户端应始终读取 `complete`。可达顺序、持久的不可变对象缓存与当前图形布局各有独立生命周期。[索引格式与覆盖边界](repository-index.md)

### 空间与时间

三维节点沿用二维布局行号。Rust 布局的点为三个有限坐标，连接存储子节点、可选父节点及四个路径点。页外父边保留目标的 Object ID，桥接把缺失端索引编码为 `-1`。空间块包含节点与边的独立包围盒、成员行号、边索引及聚合中心。当前引用位标记为 HEAD、Branch 和 Tag，用于渲染和优先标签。

三种时间顺序分别为 `topology`、`committer` 和 `author`。各自包含 `rows`（事件秩到会话行）、`ranks`（行到事件秩）、`times: PackedInt64Array`（每个事件的 Unix 秒）、`conflicts`（按日历排序早于某个已加载父节点的子行）以及 `merges`（按秩升序的多父提交事件）。拓扑模式的日期来自提交者，父先事件秩决定播放次序。游标是已出现事件数，秩小于游标时该节点已经出现。日历时钟和事件游标分别保存，允许在相邻提交之间选择 UTC 秒。Git 对象及其原始签名日期、偏移仍由核心模型保留。

切片输出匹配行、按行索引的可见性掩码、概览标记、贡献者、活动区间和可用的变更路径统计。没有条件时使用空掩码。有匹配时，`start`、`end` 为提交者日期范围，`author_start`、`author_end` 为作者日期范围，均为包含端点的 Unix 秒。时间轴据此标出筛选命中的跨度。个别节点是否匹配仍由掩码决定。文件变化同时传递用于显示的名称和原始路径字节，用来从空间目录定位到既有文件预览和 Diff。

### 提交拆解

`inspection_changes(from, to, directory, offset)` 返回 `kind = "inspection"`。比较端点使用完整对象 ID，根提交的 `from` 为空。合并提交的 `from` 必须是该提交的一个真实父 ID。目录参数是原始字节，空值表示顶层。负偏移以相同字节参数查询一个已保存的文件。

精确文件查询在完整变化集中无命中时返回空的 `entries` 和 `child_count = 0`，表示该路径没有变化记录。若已超过保留的变化条数或路径字节预算，无法确认有无命中时返回限制错误。

负载回传 `from`、`to`、`directory` 和 `offset`，以及当前层级的 `child_count` 和最多 64 项的 `entries`。目录项有 `directory = true`、`files`、`name` 和 `path`。文件项提供原始 Diff 序号 `index`、显示名、完整路径字节及对应的 Diff 记录。总量字段 `count` 是比较中的文件总数，`retained` 是受层级上限约束的文件数。另有 `added`、`deleted` 和 `binary`。参阅[提交拆解](commit-inspection.md)。

空间节点行上的 `markers` 位 1、2、4 分别表示当前 HEAD、分支、标签指向，允许多位同时置位。聚合组使用布局块的边界与成员行号，选取结果回到原始行或该布局块。探索历史保存选中 ID、相机和工作区设置，仅在所属会话内恢复。相机姿态、时间窗口、搜索页和专注模式均属于展示状态。[交互语义](interaction-design.md)

### 本地空间工作区

工作区保存位于 Godot 用户数据目录下的 `spatial-workspaces/<sha256(repository)>.json`。外层 JSON 有整数 `schema_version`、保存时的 `repository` 身份以及 `workspace`。读取支持 `1` 与 `2`，写入使用 `2`。`repository` 由快照的 `git_directory_key` 原始字节的 Base64、换行和对象格式组成。`git_directory_key` 来自 Git 返回的绝对 Git 目录。`workspace` 使用 Godot 4.6 的原生值 JSON 编码，可保留整型、向量、颜色和原始字节数组。解析时禁用带对象的转换。版本 `2` 加入 `research` 字段，保存书签、笔记和分析参数。该文件服务于桌面端的现场恢复，独立于 CLI 和研究交换文件的 JSON 契约。

解码后的 `workspace` 包含 `active`、`layout` 和 `spaces`。`spaces` 使用用户提供的名称作为键，空名表示主仓库空间。`layout` 是当前的布局配置作用域。内部每个空间包含以下状态。

| 字段 | 内容 |
| --- | --- |
| `members` | 完整提交 ID 到稳定工作台槽位的映射。删除成员会留下可供新成员使用的空位。主仓库空间的成员由固定快照提供。 |
| `selection`、`pins` | 以完整提交 ID 为键的集合。 |
| `offsets` | 布局配置到稀疏位置偏移的映射，每个偏移是有限的三维向量和完整 ID。 |
| `visibility` | `mode` 为 `all`、`only`、`dim` 或 `exclude`，`ids` 记录该操作作用的集合。 |
| `groups` | 用户组名称映射到 `color`、`ids`、`hidden`，用于分组显示和批量操作。 |
| `markers` | 提交 ID 映射到 `title` 和 `notes`。 |
| `changes` | 已保存的变化记录。`commit`、`base` 分别是提交及比较基准，根比较的 `base` 为空。`kind` 为 `file` 或 `structure`，`path` 为原始 `PackedByteArray`。 |
| `observation` | 恢复该空间所需的相机、布局参数和筛选等展示状态。 |

文件上限为 48 MiB。单仓库最多保留六个命名工作台和一个主仓库空间。每个工作区的选择、成员和单一布局的偏移分别最多 10,000 条，最多同时保存八种布局作用域中的 20,000 条偏移。分组最多 32 个，组成员引用合计最多 20,000 条。每空间最多保留 160 个标记和 160 个变化记录，变化路径字节合计最多 512 KiB。撤销历史最长 64 条命令和 40,000 个受影响条目，在运行时保存。工作区 JSON 保存偏移与本地研究状态，基础布局和 Git 对象通过现有会话重新生成。

### 空间选择与比较

桥接 `workspace_edges(rows, internal)` 查询一组会话行受到位置编辑影响的真实父边。返回 `ends`（子行、父行）、`points`（每边四个基础点）和 `limited`。父行 `-1` 表示原布局的边界父对象。`internal` 为真时，只返回两端都属于当前工作台或隔离区域的边，并使用端点线性插值得到紧凑路径。最多返回 32,768 条边。位置偏移通过独立的 GPU 行属性应用。

`select_related(revision, direction)` 返回 `kind = "related"`。`direction` 接受 `ancestors` 和 `descendants`，祖先查询也用于从固定引用目标开始选择。结果包含从起点按广度优先访问的 `rows: PackedInt32Array` 和一一对应的全长 `ids: PackedStringArray`。查询限已加载历史，最多返回 10,000 项。若还有符合条件的已加载节点，`limited` 为 true。浅边界遵守会话采集的遍历范围。

`workspace_availability(ids)` 在工作台清单打开或翻页时检查图形窗口之外的对象，每批至多接受 512 个全长 ID。`kind = "workspace_availability"` 的负载以完整 ID 为键，值表示对象能否由当前仓库识别为对应的 Commit。Git 找不到对象或类型不匹配时标为不可用。查询错误会在清单中显示为可访问性未知。清单按 120 项分页，关闭或切页时取消旧检查。

`compare_workspace(from, to)` 返回 `kind = "comparison"`。两端分别提供完整 `id`、`title`、`author`、提交者原始 Unix 秒 `when` 和父对象数量 `parents`。`seconds` 是目标减去基准的秒数。`relation` 区分同一对象、有方向的直接父关系或间接祖先关系、具有共同祖先的分叉，以及可用历史中找不到共同祖先。`shallow` 表示仓库快照基于浅历史。直接父关系来自原始 Commit 的父对象。

比较负载包含两端树的 Git 差异总计 `count`、`added`、`modified`、`deleted`、`renamed`、`type_changed`、`binary`、`lines_added`、`lines_deleted`，以及原始 Git 顺序中的有界文件预览 `changes`。预览最多 1,000 项或 512 KiB 的原始路径字节。每项分别保留 `old_bytes`、`new_bytes` 及其显示值，同路径判断按原始字节进行，重命名由 Git 的 `R` 状态及 `similarity` 标识。工作台的手动观察关联只记录本次比较中选取的原始路径对。选择文件后通过原有 Diff 工作区读取相应补丁。

### Code World

`set_view(6)` 对应独立的历史代码工作区。以下接口沿用现有异步任务、错误及取消协议，版本参数由当前会话解析为完整 ID。目录与路径参数均使用 `PackedByteArray`，根目录传空数组。显示字符串保留可见 Unicode，转义控制字符和无效字节。精确定位、预览、比较、研究记录以原始字节为准。Code World 通过 GDExtension 传递原生字典，CLI 既有 `tree`、`show` 和 `diff` 仍使用本文的版本 1 JSON 封装。

| 桥接请求 | 结果与范围 |
| --- | --- |
| `code_world(revision, directory, offset)` | `kind = code_world`。当前版本某目录的一个几何页，`comparison = false`。同一目录切到不同提交时，`from` 可包含上一次已展示的版本，用于播放过渡。 |
| `code_layers(from, to, directory, offset)` | 同一 `code_world` 任务槽。两端固定，`comparison = true`，页面包含旧、新条目的联合布局。 |
| `code_search(revision, text, extension, min_bytes, max_bytes, offset)` | `kind = code_search`。按完整显示路径包含的文本、扩展名、含端点的字节范围筛选。负大小表示该端不限，每页至多 64 个结果。 |
| `code_locate(revision, path)` | 同一 `code_search` 槽。按完整路径字节精确查找，返回零或一个定位结果。 |
| `code_path(tip, explicit_oldest_first, limit, stride)` | `kind = code_path`。空数组表示回溯首父，否则验证相邻提交的真实父关系，最后一个 ID 必须等于 tip。界面限值与步长各为 1 至 100,000。 |

**代码帧。** `commit` 和 `to` 是目标完整提交 ID，`root` 是其根树 ID，`parent` 是其原始首父 ID（无父时为空字符串）。`from`、`old_root` 是旧端提交与根树，没有比较或过渡时为空。当前 `directory` 与 `directory_label` 分开传递。页按原始路径字节排序，`offset` 是实际首项的零起始索引，`page_size = 1024`，`total` 为分页前的联合路径数。`file_count` 和 `directory_count` 仅计目标版本该目录的直接子条目，`changed_files` 对当前子树中的变化叶子计数。

每个 `entries[]` 有真实路径 `path`、显示名 `label` 与完整显示路径 `path_label`，以及 `kind`、`mode`、`file_type`、`size` 和 `id`。Godot 中的 `kind` 为 `tree`、`blob`、`symlink` 或 `submodule`，`size = -1` 表示未知，空 Blob 为 0。`position` 是地面中心，`extent` 为宽、高、深，`old_height` 表示旧侧的高度。`status` 允许 `unchanged`、`added`、`deleted`、`modified`、`renamed`、`type_changed`。`changes` 给出该项下受影响的叶子数。旧、新侧分别保留 `old_path` / `new_path` 和 `old_id` / `new_id`。`old_here`、`new_here` 表示该侧是否直接属于当前目录，可用于跨目录重命名。旧侧还传递 `old_kind`、`old_size`、`old_label` 和 `old_path_label`。目标侧在此目录不存在时 `id` 为空，直接显示字段取本页可见的一侧。

**查找与播放。** 搜索返回 `commit`、`root`、`offset`、`total`、`more` 与命中列表，每项的 `directory` 和 `offset` 可直接定位到城市页。`full_tree` 为真时，`file_count` 和 `directory_count` 计算整棵树。精确查找未建立整树索引时只检查父目录，此时两项计数仅涵盖该级直接子条目。播放结果 `ids` 按从旧到新排列，`walked` 是采样前路径内的提交数，`stride` 为步长，`truncated` 表示因长度限制截短了首父路径。路径保留两端，采样间隔两端之间的差异仍由真实 Git 树计算。预览回复对可显示的文本包含 `lines`，按 LF 分隔的逻辑行数计。二进制和超限时该字段缺席。

**本地研究。** `user://code-research/<sha256(repository)>.json` 沿用版本 1 本地保存封装与 48 MiB 上限。`repository` 身份与空间工作区相同。解码后的 `workspace.records[]` 项含 `type = historical_entry`、Git 条目种类 `kind`、完整 `commit` 与 `object`、字节数组 `path` 及显示名 `display`。记录提交时按版本与原始路径去重。打开时重新核对该提交的对应路径，不能访问时保留已有记录。[工作区操作](code-world.md) · [布局定义](code-world-layout.md)

### 历史分析

| 桥接请求 | 结果与范围 |
| --- | --- |
| `file_lifecycle(commit, path)` | `file_lifecycle`。指定快照的文件轨迹，`events` 按首父从新到旧。`selected` 保留锚点路径与对象信息。 |
| `lifecycle_preview(commit, blob, path)` | `lifecycle_preview`。单个历史版本的按需预览，负载与 Files 的 `preview` 相同，取消槽独立。 |
| `repository_analytics(commit, directory, offset, limit, days, start, end)` | `repository_analytics`。目录页条目按原始字节排序。`days` 为 0 表示全部范围，正数表示锚点之前的 UTC 天数，−1 表示用含端点的自定义 Unix 时间。每页最多 1,024 项。 |

共同的 `coverage` 记录 `tree`、`format`、`snapshot_time`、`start` 与 `end`、`traversal = first_parent`、`time_field = committer`、`merges`、`renames` 和 `copies`。`newest` 和 `oldest` 为完整对象 ID，`scanned` 与 `scanned_changes` 是被消费的比较和变化数。`boundary` 可为 `root`、`shallow`、`missing`、`commit_limit`、`change_limit` 或 `event_limit`。只有真实根可与空树比较。`renames_limited` 报告 Git 相似度检测限制，`complete` 同时考虑边界和检测限制。`cache_hits`、`git_batches`、`cache_bytes` 与 `reused` 描述缓存和批量 Diff 活动。

生命周期事件包含完整 `commit` 和 `parent`、`subject`、`time`、`author`、`committer` 及两侧邮箱。`kind` 可为 `created`、`modified`、`renamed`、`copied`、`deleted`、`recreated`、`type_changed` 或 `discontinuous`。`episode` 从当前片段的 0 开始。`old_path`、`new_path` 保存原始字节，`old_blob`、`new_blob` 保存两侧对象全长 ID。`added`、`deleted`、`old_size`、`new_size` 和 `similarity` 在未知或不可用时为 `null`。

分析页的 `entries` 提供 `path`、`directory`、`changes`、`recent`、`added`、`deleted`、`authors`、`bytes`、`created`、`files`、`average`、角色身份列表和 `commits`。可用零值用 0 表示，未知用 `null`。目录指标汇总当前快照中的文件，唯一身份从文件身份集合求并集。`contributors` 与 `committers` 分别按原始姓名和邮箱聚合，列表各返回至多 300 人，`author_count` 和 `committer_count` 传递原始总量。角色记录带有已观察的提交与路径总数、原始路径和提交的有限样本。研究交换数据见[格式说明](research-exchange.md)。
