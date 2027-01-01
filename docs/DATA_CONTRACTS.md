# 数据、同步与集成契约

本文是 R9.1 产品规格之外的数据、同步和集成行为的现行规范。用户可见流程与交互由 [R9.1 规格](../design/opendesign/v1-r9.1-2026-11-29/R9.1_SPEC.md) 定义；本文负责其背后的数据完整性与互操作边界。共享协议的字段、枚举及序列化由 [`dayspark_contracts`](../packages/dayspark_contracts/lib/) 定义；重复规则的格式与算法由 [`dayspark_recurrence`](../packages/dayspark_recurrence/lib/) 定义。修改这些行为须先更新相应权威来源，再更新测试和实现。历史快照不是现行规范；不把以下目标误认为所有路径都已验收，状态看 [ROADMAP](ROADMAP.md)。

## 同步与账号隔离

- 本地可离线读写，恢复连接后通过持久 outbox 推送和服务器游标拉取。记录拥有稳定同步身份、类型、载荷、版本、删除标记和服务端时间。push 以 `opId` 幂等，逐项返回结果；pull 使用单调游标，不以客户端时间当游标。SSE 仅通知游标，不传业务载荷。
- 普通字段采用服务端排序的 LWW（最后写入者生效）；重复规则是整体冲突单元，不能逐字段拼出新的规则。删除事实通过 tombstone（删除标记）传播。软删进入回收站并保留可恢复关系；永久删除 Todo/Event 时，除父记录硬删除外还须为提醒、附件、标签关联、Allocation 和实例状态等已同步子记录入队删除事实，不能依赖本地数据库级联代替同步操作；服务端对已永久删除的父记录必须拒绝后续过期 upsert（返回冲突并保持删除），不能让过期写入使永久删除的记录复活。回收站保留期（偏好 `trash_retention_days`，默认 30，`0` 为永不）到期后由启动/每日首次前台清理复用同一硬删除路径：仅处理 `deletedAt` 严格早于截止时刻的行，边界时刻保留；每日一次由 `trash_retention_last_run` 记录本机民用日。
- 新记录类型和不兼容载荷必须有明确能力声明（capability）。未声明能力的旧客户端不得收到无法解析的类型；被过滤的记录仍推进原始扫描游标。能力从不可用变为可用时从游标 0 回扫当前记录及删除标记，完整成功后才记录能力已启用；服务端不支持的出站操作不能丢弃。实际 wire 字段与能力名以共享协议为准。
- 账号身份是规范化服务器地址与用户 ID 的组合；切换身份时不得把旧账号 outbox、游标或同步快照用于新账号，也不得清除已有记录的同步身份后把它们当新数据全量上传。相同身份重新登录保留连续性。设备注册身份按账号隔离；服务端记录和附件访问必须限定所属账号。切换时本地已有记录并不会因上述重置自动删除；不要把本地显示隔离误称为已经实现的物理分库。
- 导入 ICS 的日程与待办须走正式领域写入、取得稳定身份并进入同步；导入和导出使用用户选择的日历。默认日历与日历身份必须持久化并同步，不能以第一个日历替代用户选择。
- 游客/本地数据登录迁移（S-10）：首次登录（服务端游标为 null）的全量基线扫描为所有尚无 `syncId` 的可同步记录分配稳定 `syncId`（日历、事项、待办、标签、空间、标签关联、提醒、附件），以 `serverRev=0` 入 outbox，不产生领域事件；附件仅在其父记录有效且已同步时入队。`event`/`todo` 同步载荷携带 `icsUid`；服务端处理新建 `event`/`todo` 时，若同一账号同类型未删除记录已存在相同非空 `icsUid`，返回 `duplicate` 并附规范记录，不新建副本；`icsUid` 只接受字符串或 null，否则返回 `errValidation`。客户端收到该 `duplicate` 或拉取到服务端带 `icsUid` 的记录、而本地已有同 `icsUid` 的游客行时，把本地行重键为规范 `syncId`（`serverRev=0`）并应用服务端内容，再把提醒（保留提前/延后量并按新参考时间重算触发时刻）、附件、标签关联（以规范身份重新入队）、Allocation、实例状态（确定性 `syncId`）和子任务改挂到规范记录，丢弃旧身份的 outbox 操作；旧身份已被服务端确认过（有同步快照或同轮已确认）的，入队删除事实以清除服务端孤立记录。子记录的父引用在载荷中无法解析而本地行已有父链接时，保留本地链接，不用陈旧载荷断开父子关系。

## Todo、安排与重复身份

- 截止时间是截止事实，不是计划时段；安排、改期、取消或完成不得静默改写截止时间。一个 Todo 可有多个独立 Allocation（计划时段）；普通 Todo 完成与未来安排失效应在同一事务及同步写入组中完成，已结束或正在执行的时段保持原状态。即时撤销遵循 R9.1：仅恢复本次完成释放的未来安排；普通重开不恢复历史安排。
- 重复 Todo 使用完整 `RecurrenceSpec`（起点类型与本地值、IANA 时区和规则）作为系列真值，旧字段只作兼容投影。无可靠时区的旧系列不得猜测；须明确确认或显示不支持。DATE 是日历日期，不是午夜时间点；DATE-TIME 的身份使用名义本地时间和系列时区，不随设备时区或计划时段移动而改变。旧身份须兼容读取。存在开始日期时以它为身份起点，否则使用截止日期；两者均无时不能创建实例级安排。开始日期不得晚于截止日期。DATE 的当前 key 不含时区，旧版 DATE key 仍须兼容。
- 时区跳变的不存在时刻（gap）按跳变前 offset 解释；重复时刻（fold）取较早的实际时间，身份仍保留原名义时间。展开须使用有限窗口与上限，无法解析或超出支持范围时明确失败，不能伪装成空列表或完整结果。重复实例的完成、撤销和安排必须携带准确 occurrence ID；不影响系列及其他实例。修改系列规则不得猜测重绑已有安排。未解析父项或无效记录不得作为正常日历或忙碌投影；有关 orphan 的有效时段需保留并按领域规则处理。
- 空闲计算来自展开的 Event occurrence 与有效 Allocation，截止日期本身不占用时间。时间区间使用半开区间；安排的开始和结束是实际时间点，不改变重复实例身份。
- 日期型截止（`dueHasTime == false`，或遗留 `dueHasTime == null` 且为本地午夜）与全天日程（`isAllDay == true`）在同步与备份载荷中统一编码为 UTC 民用日零点（`YYYY-MM-DDT00:00:00.000Z`），解码为本机民用日零点；跨时区（如 Asia/Shanghai 与 America/Los_Angeles）保持同一日期。带时间项（含 `dueHasTime == true` 的 `00:00`）保留瞬时语义。旧客户端已上传的非 UTC 零点历史载荷不含 `timezone` 字段，无法反推原写作时区。

### 多层 Todo 层级与展示契约（2026-12-29）

- 待办页「全部」视图默认平铺展示全部层级的未删除 Todo，并提供「仅顶层」切换；Today、待安排、到期等现有视图范围保持不变。本轮不做可展开树形列表。
- 列表行与详情子任务行对存在下级的项展示后代进度徽标：统计口径为该项的全部未删除后代（递归聚合，排除自身）；「未完成」定义为 `status` 非 `COMPLETED` 且非 `CANCELLED`。
- 子任务行展示父级路径（按根→直接父方向或由 UI 格式化），来源于同一份全层级响应式查询与共享内存索引（禁止逐行订阅 `watchSubtasks()`）。
- 数据模型保留嵌套 `parentId` 结构，不设数据库层级硬上限、不做历史数据迁移；Agent 建档默认按「根→阶段→执行项」三级组织。
- 父子关系必须无环，且禁止跨空间挂载（`spaceId` 归一化后须一致）。读取与聚合遇到缺失父项、已删除父项或循环引用时，必须停止路径追溯、不挂死、不将自身计入后代，并保留有效的未删除任务行；若存量异常数据存在父子跨空间，路径展示不得泄漏跨空间父标题。
- 父项处于 `COMPLETED`/`CANCELLED` 不得使未完成后代失去列表可见性，也不得从父项的后代总数或未完成计数中剔除这些后代。
- 平铺模式下暂关闭跨层级自定义拖拽排序。

### 重复 Event 的服务端展开与 EXDATE（2026-12-22）

- Event 同步载荷的 `startDt`/`endDt` 是绝对 UTC 时刻；可选 `timezone` 字段（IANA 名称）记录写入时的墙钟时区，供服务端还原重复规则的本地锚点。服务端窗口展开（忙碌计算、MCP 事件列表与资源）在 `timezone` 合法时按共享 `dayspark_recurrence` 语义解释该时区的本地日期时间，包括 DST gap 取跳变前 offset、fold 取较早时刻，以及本地化规则；缺失或非法 `timezone` 的旧载荷按 UTC 兼容展开。客户端升级后对已同步的重复事件做一次性回填，并在拉取到缺少可用 `timezone` 的重复事件时入队只含 `timezone` 的 upsert 自愈（字段级 LWW 合并，保留其余旧字段）；判定规则与服务端一致，不新增迁移。无效或不受支持的 RRULE 仍记入 `invalidRruleIds` 并回退为原始区间单次实例。
- Event 的 `exdates` 为换行分隔的 ISO-8601 时间列表，表示只排除单次发生而不改变系列规则。服务端按该系列时区的名义本地时间匹配并过滤 occurrence：无偏移的墙钟值直接按名义时间匹配，带 `Z` 或偏移的值先换算到系列时区；非法行忽略。匹配粒度与客户端幂等过滤一致到分钟。服务端折叠/展开必须与客户端及共享 recurrence 向量在窗口、COUNT/UNTIL 与 EXDATE 上保持一致。
- 服务端返回的 occurrence 是解析后的绝对时刻；调用方按半开区间 `[from, to)` 重叠判断。单次上限截断时设置 `truncated`，不得把截断结果当作完整结果。

### 重复待办的稀疏实例状态与作用域写入（R10）

- 重复待办不物化发生：系列只存规则，单次发生的事实（完成、跳过/排除）存为稀疏实例状态（`TaskInstanceStates`），以 `{todoSyncId, occurrenceId}` 为唯一身份，经 `task_instance_state_v1` 同步。完成与跳过是同一张表的不同 `status`，不是 EXDATE 文本列；任何派生视图（Today、日历、提醒、忙碌计算、系列剩余次数）都必须过滤已跳过发生，而不是把它当作待完成。
- 编辑作用域“本次”= 原 occurrence 写跳过状态 + 新建一条无重复规则的单次 Todo（新同步身份，复制用户修改后的字段与提醒/标签/附件）。系列规则不变，原系列其余发生不受影响。复制提醒必须保留相对父参考时间的提前/延后量，并按新 Todo 的截止时间重算触发时刻，不得复制旧发生日期的绝对触发时刻。
- 编辑作用域“本次及后续”= 原系列规则加 `UNTIL` 截断在目标发生之前（COUNT 与 UNTIL 不能并存，COUNT 系列改写成等价的 UNTIL），再新建一个系列 Todo 锚定目标发生、带剩余次数。两个系列各有独立同步身份；拆分前已完成的实例状态按发生日期归属到对应系列并复制到新系列，历史不得丢失。新系列同样复制原系列的提醒（按新系列参考时间重算）与附件。
- 删除“本次”与跳过同一事实；“仅删除本次及以后”“结束系列（保留历史）”都是 `UNTIL` 截断（目标为首次时软删系列）；“删除整个系列”是软删，进入回收站。结束系列不可 Undo，延长通过再次修改规则实现。已完成发生的完成状态是历史，不得被“跳过本次”覆盖；界面不提供对已完成发生的跳过动作，写入边界也拒绝把 completed 改为 skipped。
- 系列剩余次数由规则上限与已跳过的发生计算，是展示信息，不持久化。
- 列表“每系列最多 N 条”只是展示截断，不改变投影、提醒与同步数据。
- 子任务拆分结转只改子任务行的 `parentId`、`dueDate`、`dueHasTime`、`sortOrder` 并新建一个非重复父待办行；已完成/已取消子任务留在原父待办，原父待办状态不变。新父待办复制父待办的日历、优先级、空间与标签；提醒不复制、计划不迁移。所有改动经 `TodoWriter` 入 outbox，被移动子任务与新建父待办均为普通 upsert。
- 视图窗口偏好 `todo_overdue_lookback_days`（默认 30，可选 7/30/90）、`todo_upcoming_days`（默认 90，可选 7/30/90/365）、`todo_series_cap`（默认 2，可选 0/1/2/3）只存本地 `SharedPreferences`，不属于同步数据；缺失或非法值回退默认值。它们只决定逾期/遗漏的统计起点、重复实例选择器未来展开天数与每系列展示上限，不修改记录本身。
- 中文 NLP 建议不产生持久化数据：`parseR9Nlp` 的 `repeatRule` 是裸 RRULE 字符串，只在用户应用 chip 后进入 `R9ComposerDraft.repeatRule`，或作为 `R9ProposalItem.repeatRule` 存入本机提案历史 JSON（`r9_ai_proposals_v1`，不参与同步）。AI 提案应用时待办经 `createTodoProvider` 写入完整 `RecurrenceSpec`（锚点为 due，DATE 或 DATE-TIME 与截止类型一致，时区 `tz.local`）；事件只写标准 RRULE 到 `events.rrule`。数据库 schema 与同步 DTO 不变。

### 本地化重复规则与昨日顺延（R10 P1）

- 本地化重复类型（农历每年、法定工作日、艾宾浩斯、每月第 N 个星期几）和跳过过滤器（周末/节假日）编码为 `rrule` 字符串内的 `X-DS-KIND` / `X-DS-SKIP` 组件；数据库列、`TodoRecurrence` 与同步 DTO 形状不变，不需要迁移。旧客户端遇到未知组件必须判为 `unsupported` 并保留原值，不得猜测或清空规则。本地化规则不导出 RRULE 到 ICS（仅导出锚点）。
- 昨日顺延只写入普通 Todo 的 `dueDate` / `dueHasTime` / `sortOrder`，经 `TodoWriter` 与 outbox 同步；重复系列与已跳过实例不改写。顺延提示日期是本地偏好，不进入数据库或同步。
- 统计与复盘只在本地聚合 `Todos.completedAt` / `createdAt` / `dueDate` / `effortMinutes` 与 `TaskInstanceStates`，不新增服务端报表 DTO。
- 工作量估算 `Todos.effortMinutes`（R10 P1）：可空整数分钟，规范值为 `null`（未估）或正整数，写入边界将 `0` 归一为 `null`、拒绝负数与非整数。客户端 outbox 以既有 Todo 字段级 LWW 发送 `effortMinutes`，推送声明 `todo_effort_v1` 能力；服务端在 Todo payload 规范化/白名单中校验该字段，推送携带 `effortMinutes` 但未声明该能力时按 `VALIDATION` 拒绝。旧客户端忽略未知 payload 字段，旧服务端按普通字段合并保留。MCP `create_task` / `update_task` / `batch_create_tasks` 接受 `effort_minutes`（`null` 清除，0 视为未估），`taskJson` 输出 `effort_minutes`。备份导出/恢复携带该字段，旧备份缺失时恢复为 `null`。

### 外部系统日历与双向同步（R10 P1 / R11，2026-12-22 修订）

- 非 DaySpark 的外部系统日历事件由 Android CalendarContract / iOS EventKit 只读实时读取；不建立外部事件缓存表，不进入 outbox、数据库或云同步。逐日历开关（`system_calendar_disabled_ids`）只存本地偏好，跨设备不共享。
- 原生通道 `com.dayspark.app/system_calendar` 的只读方法 `status` / `requestAccess` / `listCalendars` / `listEvents` 对所有日历可用；写入、修改、删除方法（`ensureDedicatedCalendar` / `deleteDedicatedCalendar` / `createEvent` / `updateEvent` / `deleteEvent`）只允许作用于 DaySpark 专用本地日历（名称 DaySpark，本地账户类型，Android 同时校验 `ACCOUNT_NAME = DaySpark`；iOS 校验本地 source 且标题为 DaySpark），不得修改用户个人或第三方同步日历。调度 busy 计算可合并已启用外部事件，但不把外部事件写成 DaySpark 记录。
- 以下「系统日历双向同步」条款按 R9.1_SPEC §27.4 生效，与 R10 P1 的只读约束不再并存两套口径。
- 同步对象为 DaySpark Event 与有效 TaskAllocation。TaskAllocation 写入系统日历时标题带「待办：」/「Todo: 」前缀并在备注写来源行，回写时据此识别并还原标题。提醒不写入系统事件。
- 同步映射与上次同步快照保存在本地数据库（新 Drift 表，具体列在实现迁移时定义）：每条映射至少含 DaySpark 身份（Event id/syncId 或 Allocation id/occurrence）、`system_calendar_id`、`system_event_id`、快照（标题、起止、全天、备注、地点）与 `last_synced_at`。映射与快照不进入 outbox、云同步或备份；外部事件不写入该表。
- 本地偏好：`system_calendar_sync_enabled`（开关，默认关闭）、`system_calendar_sync_mode`（`source_of_truth` 默认 / `write_only` / `ask_on_conflict`）、`system_calendar_id`（专用日历 id），均不跨设备共享。
- 重复事项统一展开为未来 90 天内最多 60 个单次实例逐条写入并映射（不写系统 RRULE），实例级回写不改系列规则。
- 系统端修改或删除回写到 DaySpark 时走既有领域写入器（EventWriter / TaskAllocationWriter）与 outbox，保持同步、回收站与 Undo 语义；失败逐条记录并可重试。

### AI 可自主 / 需人类参与判定（2026-12-26）

- Todo 新增可空字段 `aiAutonomy`（`autonomous` | `human_required` | `null` = 未判定）与 `aiAutonomyReason`（可空，trim 后 1–500 字符）。规范化为 `null` 的判定必须同时把理由置 `null`；非字符串或未知 token 的判定、非字符串或超长理由在写入边界按 `VALIDATION` 拒绝，读边界（旧载荷/旧本机行）按“未判定”容错。未知 token 不得被猜测或映射到最近值。
- 同步：字段级 LWW；客户端 outbox 以既有 Todo 字段级 LWW 发送这两个字段，推送声明能力 `todo_ai_autonomy_v1`；推送携带 `aiAutonomy` 或 `aiAutonomyReason` 但未声明该能力时按 `VALIDATION` 拒绝。旧客户端忽略未知载荷字段，旧服务端按普通字段合并保留。MCP `create_task` / `update_task` / `batch_create_tasks` 接受 `ai_autonomy` 与 `ai_autonomy_reason`；`ai_autonomy: null` 清除判定与理由。`taskJson` 输出 `ai_autonomy` 与 `ai_autonomy_reason`。备份导出/恢复携带两字段，旧备份缺失时恢复为 `null`。
- AI 清 todo：MCP `claim_next_task` 是只读工具，仅返回会话空间内 status 为 NEEDS-ACTION、未删除、非重复（`rrule == null`）且 `aiAutonomy == autonomous` 的待办，按优先级降序、截止时间升序（无截止在后）、创建时间升序、record id 升序排列。返回 `task`（无可自主项时为 `null`）与 `skipped`（会话空间内其余 open 的 `human_required` 项 id/标题/理由）。判定只按待办自身字段计算，不做父任务阻塞：父任务仍为 NEEDS-ACTION 时其 autonomous 子任务照常返回（容器父任务保持 open 是常态；方向未拍板时不启动子任务由写任务时的判定—子任务标 `human_required`—负责）。工具不写库、不改状态、不产生 outbox。
- MCP 规则下发：`initialize` 的 `instructions` 携带 Agent 工作规则（只经 `claim_next_task` 认领；只完成返回的自主项，`skipped` 只汇报；`create_task`/`update_task`/`batch_create_tasks` 如实给 `ai_autonomy` 判定：产品决策、真实账号/密钥、实体设备体感、用户确认一律 `human_required`，桌面应用 / 模拟器 / 已连接 Mac、Linux 环境可完成的验收为 `autonomous`；父任务是未拍板的决策时子任务保持 `human_required`；同一范围内仍有未完成的 `human_required` 验收项时不主动开新功能）。规则为软约束，随每次 MCP 连接下发；不做硬阻塞。
- 本机人工整理遗留：2026-12-26 对本机 54 条 open 任务一次性追加标签 `AI可自主` / `需人类参与` 并在描述追加 `【AI/人类 判定】` 行；该标签只是历史整理标记，不是正式字段，不参与筛选，也不得被当作 `aiAutonomy` 的替代。

## 提醒投递与系统通知

- 提醒的领域规则是「相对父记录参考时间的提前/延后量」：`trigger = 父参考时间 − offset`。提醒行保存这条显式规则（`offsetSeconds`）与它此刻的绝对投影；父行改期、提醒改写与跨设备同步三者的到达顺序不得改变最终时刻。只有没有显式规则的历史行才按当前父/提醒二元组推断。
- 重复事项的提醒必须按权威 occurrence 时刻展开：DATE-TIME 使用重复引擎在该系列 IANA 时区解析出的绝对时刻，不得用 `DateTime(...)` 在本机时区重建名义时间；DATE 按日期的当地使用时刻。EXDATE、完成、跳过、恢复和规则变更都通过「重新计算目标集合」体现，不依赖上一次的内存状态。
- 系统通知是派生态，由数据库事实重新计算：每次重算都对比「期望集合」与平台实际 pending 集合，幂等收敛。应用重启、事务提交但排期失败、取消失败、权限变化、时区变化、回到前台和同步批次之后都必须能重新收敛；插件返回的 pending 列表只代表已请求，不代表已送达。
- 通知身份必须稳定且可恢复：同一提醒规则的每个 occurrence 槽位、Snooze 槽位、系统闹钟槽位互不复用，也不得使用未处理的哈希。载荷须携带规则 id、父记录、occurrence 身份和触发时刻；通知动作执行前必须校验当前数据仍存在且该 occurrence 仍有效，旧通知不得作用于新记录。
- 预排期受平台全局容量约束，按「每条规则至少一个最近槽位，其余按时间最早优先」分配，并为 Snooze 与系统闹钟留出容量；稀疏规则不得因固定窗口被永久忽略。平台不支持排期时如实报告为不可用，不以本地开关假装已排期。
- Snooze 是独立事实：有自己的槽位与生命周期，父记录或 occurrence 完成/跳过/删除/过期时撤销；不得与普通预排期共用槽位，也不得在 occurrence 失效后继续响起。
- 提醒排期范围（horizon）取 `ReminderPlan.desired` 与贪睡槽中最大的未来 `fireAt`：`ReminderPlan.horizonAt`、`ReminderSummary.lastAt`、`ReminderDiagnostics.horizonAt` 与 `ReconcileReport.horizonAt` 使用同一含义；无排程或平台不支持时为 null。该值仅用于“已排到 X”展示，不写入数据库、不同步。

## MCP 与 AI 写入

- 服务端 MCP 读写与正式领域、同步及账号授权共用数据；读写 scope 分开校验。工具定义、输入和响应的精确 wire 格式以服务端 MCP 实现及其测试为准，不以工具数量作为契约。不得提供绕过回收站和同步语义的物理删除接口。
- Agent 任务通道使用保留标签 `Agent`（常量见 `packages/dayspark_contracts` 的 `agentTagName`/`agentTagColor`）：经 MCP 创建或改写标签的 Todo 必须保留该标签，供用户在列表徽标、详情与标签筛选中区分 Agent 任务与人类任务；子任务通过 `parent_id` 建立父子关系（同步载荷 `parentSyncId`）。本地 MCP shuttle 对新建但未带该标签的 Todo 兜底补打，并修正标签颜色。
- 任务归属使用显式空间（Space），不再用可变标签模拟隔离。内置 `personal`（日常/个人）与 `shared`（共享收件箱）始终存在；人类在应用设置中创建、改名、配色和删除项目空间。Todo 的 `spaceId` 是同步字段（旧载荷缺省为 `personal`），标签只作分类与展示（包括 Agent 通道标签 `Agent`）。空间是独立同步记录类型 `space`，由能力 `space_v1` 控制下发；Agent 没有创建、改名、删除空间或移动任务到其他空间的工具，只能建议人类在应用里操作。删除项目空间时，其中的任务迁回 `personal` 并保留可同步身份，空间记录进入删除事实。
- MCP 会话空间来自 `x-dayspark-space` 请求头（兼容旧别名 `x-dayspark-project`），缺省为 `personal`。stdio 桥解析顺序为：环境变量 `DAYSPARK_SPACE`（兼容旧 `DAYSPARK_PROJECT`）→ 最近的 `.dayspark-space` 或 `.dayspark/project` 标记文件 → 最近 git 仓库根目录名 → 最近项目清单目录名（`pubspec.yaml`/`package.json`/`Cargo.toml`/`go.mod`/`pyproject.toml`）→ 否则 `personal`；普通目录不会按文件夹名臆造项目。会话空间必须是已知空间：未知空间除 `list_spaces` 外一律返回 `SPACE_NOT_FOUND`。
- 默认读取范围为会话空间加 `shared`；显式 `space: "<slug>"` 只作用于该空间；读取可用 `space: "all"`，写入拒绝 `all`。越出当前范围的任务、子任务父项和 Allocation 返回 `SPACE_SCOPE`；Allocation 的归属跟随父 Todo，父子任务必须同空间。响应和 `list_spaces` 暴露 `session_space`、任务空间与计数，供 Agent 判断下一步。事件与日历仍为所有空间共享，不按空间过滤。
- Todo 与 TaskAllocation 记录来源字段 `createdBy`/`lastModifiedBy`（`human` 或 `agent`）：Agent 写入标记为 `agent`，人类编辑恢复 `human`；Allocation 的来源字段经同步载荷兼容可选字段传输。`update_task`、`snooze_task`、调整/取消 Allocation 覆盖 `lastModifiedBy=human` 的记录时，需要 `confirm: true` 或与当前 `rev` 匹配的 `expected_rev`，否则返回 `CONFIRMATION_REQUIRED`；不匹配的 `expected_rev` 返回 `WRITE_CONFLICT` 与 `current_rev`。`trash_task` 删除人类创建或会话空间之外的任务需 `confirm: true`；取消非 Agent 创建或跨空间的 Allocation 需 `confirm: true`。重复实例完成/重开同样校验 `expected_rev`。
- 安排、调整、取消、列出 Allocation 是明确的独立操作。重复 Todo 必须显式提供有效 occurrence ID，普通 Todo 不得传入该 ID。新增安排不覆盖已有安排；修改必须指定目标。自动化排程默认检查 Event occurrence 和有效 Allocation 冲突，仅调用方显式允许冲突才可覆盖；调整时排除自身，并在写入时重新校验。
- 支持幂等键的写入：相同键与相同请求重放返回稳定结果；同键不同请求拒绝，重放判定先于会被首次写入改变的状态校验。客户端 AI 使用确定性忙闲计算，模型不作为忙闲真值；用户明确选择事项、实例和时段并确认后才写入，不能后台自主批量排程。AI 的“安排”提议必须按目标 Todo 的 `effortMinutes`（缺失按 60 分钟）从本地 Event、有效 Allocation 与已启用系统日历事件计算空档；Apply 前重新校验目标时段仍空闲，冲突则该项失败且不写 Allocation。

## Agent 轮询调度与模型×Agent 效率评估（2027-01-02）

共享常量、校验函数、状态枚举、错误码与加权效率纯算法统一定义于 `packages/dayspark_contracts/lib/src/agent_dispatch.dart`，两端共用单一来源。服务端继续复用文档型 `records` 表，零 SQLite schema 升级；客户端在后续 Drift v27 落地表结构与同步接入。

### Todo 租约热字段

- `todos` 新增 5 个可空热字段：`claimedByAgent`（`claimed_by_agent`，trim 后 1–100 字符）、`claimedByModel`（`claimed_by_model`，trim 后 1–120 字符）、`claimToken`（`claim_token`，1–128 字符不透明令牌）、`claimedAt`（`claimed_at`，UTC 秒级时间戳）、`claimExpiresAt`（`claim_expires_at`，UTC 秒级时间戳）。
- 默认租约 `kDefaultAgentLeaseSeconds = 900`（15 分钟），合法范围 `kMinAgentLeaseSeconds = 60` 至 `kMaxAgentLeaseSeconds = 7200`（1 分钟至 2 小时）。
- 不变量：5 列要么全为 `NULL`（未认领），要么 `claimedByAgent`、`claimToken`、`claimedAt`、`claimExpiresAt` 同时非空（`claimedByModel` 可为 `NULL`）。完成、取消、主动释放、强制释放或超时回收时一次性清空为 `NULL`。历史行迁移后保持全 `NULL`，不回填。`claimExpiresAt <= now` 视为可回收的过期租约。

### `agent_runs` 执行历史记录

- 独立同步记录类型 `RecordType.agentRun = 'agent_run'`。每次有效认领（非 `dry_run`）创建一条记录；续租更新 `leaseExpiresAt` 与 `updatedAt`；结束时冻结终态与效率快照。
- 字段：`syncId`（稳定 UUID）、`todoSyncId`、`todoId`（本地行 ID 缓存，可空）、`claimToken`、`agentName`、`modelId`（缺省聚合时归为 `'unknown'`）、`spaceId`（认领时空间快照，默认 `'personal'`）、`tagsJson`（认领时标签名数组快照）、`effortMinutesSnapshot`（优先取完成时刻最新 `effortMinutes`，缺省取认领快照）、`actualMinutes`（优先取调用方显式传入的有限正数，未传则在完成结算时按耗时兜底）、`status`、`outcomeNotes`（trim 后 1–1000 字符）、`startedAt`、`leaseExpiresAt`、`endedAt`、`updatedAt`、`serverRev`。
- 状态枚举 `AgentRunStatus`（wire 值）：`running`、`completed`、`failed`、`released`、`blocked`、`expired`、`force_released`。除 `running` 外均为终态；`released`、`blocked`、`expired`、`force_released` 计为中止类（`aborted`）。
- LWW 冲突裁决：终态不可变回 `running` 或被更早心跳覆盖（终态优先于同/更早时间的 `running`；相同终态按 `updatedAt` 与 `opId` 裁决）。
- 删除语义：软删 Todo 进入回收站时**保留**关联 `agent_runs` 历史样本；永久删除（硬删）Todo 时**连带删除/墓碑化**关联 `agent_runs`，不遗留孤儿同步记录。

### 同步能力门控

- 新增能力 `SyncCapability.agentDispatchV1 = 'agent_dispatch_v1'`。
- `/sync/capabilities` 返回 `agent_dispatch_v1`；`/sync/push` 对 `op.type == RecordType.agentRun` 或携带任一租约键（`claimedByAgent` / `claimedByModel` / `claimToken` / `claimedAt` / `claimExpiresAt`）但未声明 `agent_dispatch_v1` 的操作返回 `OpStatus.rejected`（`VALIDATION`）；`/sync/pull` 与 piggyback 对未声明该能力的旧客户端过滤掉 `agent_run` 记录并仍推进原始扫描游标。
- 租约字段按字段级 LWW 合并；仅本地变动时随 dirty diff 发送，避免无关字段编辑误清租约。

### MCP 协议、安全边界与并发语义

- 错误码常量：`CLAIM_CONFLICT`（任务被其他有效租约持有或 CAS 复核失败）、`CLAIM_INVALID_TOKEN`（令牌不匹配）、`CLAIM_EXPIRED`（租约已过期或已被回收/释放）。
- 令牌安全边界：`claim_token` **仅**在 `claim_next_task` 加锁成功响应的 `claim.claim_token` 中返回一次，**禁止**出现在 `taskJson`、`list_tasks`、`get_task` 或 `leased` 列表输出中。`taskJson` 仅在持锁时暴露不含令牌的 `active_claim`（`agent_name`、`model_id`、`claimed_at`、`claim_expires_at`、`is_expired`）。
- `claim_next_task` 权限与兼容：未传 `agent_name` 或 `dry_run: true` 时**必须保持只读**且仅需 `mcp:read`（不加锁、不回收、不写库）；传入 `agent_name` 且非 `dry_run` 时动态要求 `mcp:write`，在事务内回收过期租约、跳过有效租约任务并原子认领首条候选。
- 配套工具：`heartbeat_task_claim`（仅续租未过期且令牌匹配的租约）、`release_task_claim`（`released`/`failed`/`blocked`；`force: true` 需 `confirm: true`）、`complete_task`（扩展可选 `claim_token`/`actual_minutes`/`outcome_notes`/`confirm`；存在未过期租约且无匹配令牌时除非 `confirm: true` 否则返回 `CLAIM_CONFLICT`）、`get_agent_efficiency`（只读查询聚合与推荐）。
- 三端并发边界：自托管 Server MCP 通过 SQLite 事务提供强原子防撞单；桌面 Local MCP 单进程内串行化 HTTP 请求，多进程（App + CLI）经 `LocalMcpShuttle` 写回前乐观 CAS 复核，失配返回 `CLAIM_CONFLICT`；WebDAV/S3 离线多端同步仅保证最终一致，不提供强分布式锁。

### 加权效率公式、置信度与推荐回退

- 统计仅包含终态记录（忽略 `running`），按 `(agentName, modelId)` 分组；`modelId` 缺省归一为 `'unknown'`。
- 有效效率样本：`status == 'completed'` 且 `effortMinutes > 0` 且 `actualMinutes` 为有限正数。缺失 `effortMinutes` 的已完成任务仍计入 `completed`、`success_rate`、`completion_rate` 与 `avg_actual_minutes`，但**不进入**效率分子分母，避免用臆造默认值污染模型。
- 聚合效率（加权均值，防极短任务畸变）：`efficiency = ΣeffortMinutes ÷ ΣactualMinutes`（无有效样本时为 `null`）。
- 成功率：`success_rate = completed / (completed + failed)`（分母为 0 时为 `null`）；完成率：`completion_rate = completed / (completed + failed + aborted)`（分母为 0 时为 `null`）。
- 置信度（默认 `minSamples = 3`）：`efficiencySamples == 0` → `none`；`< minSamples` → `low`；`< 10` → `medium`；`>= 10` → `high`。
- 任务推荐回退：按 `(spaceId + overlapping tags)` → `spaceId` → `global` 依次匹配，仅考虑 `efficiencySamples >= minSamples` 的组合，按 `efficiency * (0.5 + 0.5 * success_rate)` 降序选择；各层均无达标样本时返回 `null`（`insufficient_samples`），**绝不编造分数**。

## 附件、备份与数据安全

- 附件元数据通过记录同步，本体通过独立二进制附件接口，服务端按账号命名空间隔离。先建立记录再保存文件并尽力上传；未上传是可恢复状态。删除记录后清理本地文件及远端文件，远端清理失败不得使记录复活。其他账号不能通过猜测引用读取或删除附件。
- 备份包包含 `db.json` 与本机可读取的附件文件；也须兼容旧 JSON 备份。`db.json` 同时包含本地待办模板 `todoTemplates`（仅本地存储、不参与同步；旧备份缺少该键时恢复为空）。恢复待办模板时保持软删除标记，并把 `calendarId` 按日历重映射结果改写，目标日历缺失时置 `null`。恢复前验证并展示摘要，用户确认后恢复并给出结果；缺少 `db.json` 的 ZIP 必须拒绝。备份摘要的 `todos` 保留全部待办记录总数，`unfinishedTodos` 排除软删除、已完成与已取消项，`trashedTodos` 与 `trashItems` 单列回收站数量。恢复到可确认全新、未使用、无关联的种子库时复用初始种子日历行（禁止按名称删除用户日历）；优先恢复备份明确默认项，旧备份单日历自动设默认，多日历缺省时按既有 `sortOrder` 兜底，非空库保留已有有效默认。已登录同步账号时必须先退出同步再恢复备份：恢复直接写数据库而不产生 outbox，不能把恢复内容留在已配置同步的客户端上等待被远端覆盖。备份同时携带项目空间定义及 Todo/TaskAllocation 的空间与来源字段；恢复按 slug 合并项目空间，未知空间的任务回落到 `personal`。恢复按稳定 `syncId` 匹配并重映射日历、事项、父子关系、标签、提醒、附件、Allocation 和实例状态，不能用其他设备的本地整数 ID 覆盖无关记录。缺失文件不得沿用不可用的旧本地路径；缺失本体的记录须如实呈现，不能宣称已备份本机不存在的文件。没有同步身份的本地记录不得仅凭备份里的整数 ID 与目标库无关记录合并；重复恢复此类记录可能产生副本。界面措辞和完整性要求遵循 R9.1 §19.3。
- 数据库升级保留用户数据并提供迁移；凭据和签名密钥不得进入普通业务数据或仓库。用户数据、受保护配置和密钥不得未经明确授权物理删除或覆盖。

### 本地数据库升级与版本标记

- `user_version` 只是提示，物理 schema 才是真值：Drift 把任何版本差（包括降级）都当 upgrade 并在回调后重写 `user_version`，旧构建曾把已是 v16 的物理结构标回 v9。打开现有库且 `user_version != schemaVersion` 时先核对物理 schema（目标表、列名、列可空性、主键、声明类型与期望索引定义）：严格等于当前目标时只修版本标记、不跑 DDL；物理结构等于已知旧版本时执行带存在性守卫的幂等迁移链；缺失之外若还有多余对象或不匹配项则 fail closed；`user_version > schemaVersion` 拒绝打开且不改标记、不执行 DDL。
- 迁移 DDL 与 `PRAGMA user_version` 必须在同一事务提交，任一步失败整体回滚；迁移后按同一套「缺失、多余、不匹配」校验复验，不通过即回滚。迁移链 v1–v26 的每一步必须幂等：`CREATE TABLE/INDEX IF NOT EXISTS`，增删列前查 `PRAGMA table_info`；v11 仅当 `task_allocations` 缺 `todo_sync_id`/`occurrence_id`/`sync_id`/`server_rev` 时才重建，重建复制旧表所有现存列（缺失的新列填 NULL/默认值），存在未知列或遗留 `task_allocations_v10` 时 fail closed，不得丢弃其中的数据；v12 的 legacy 标记只作用于 `rrule IS NOT NULL AND recurrence_legacy_state IS NULL` 的行，不覆盖已有 recurrence 状态；v20 的 `offset_seconds` 回填只补 NULL。
- v24 引入显式空间与来源：创建 `spaces` 表并写入内置 `personal`/`shared`，为 Todo 增加 `space_id`（默认 `personal`）与 `created_by`/`last_modified_by`（默认 `human`），为 TaskAllocation 增加同两列；把旧 `project:<slug>` 标签转换为项目空间并迁移对应任务的 `space_id`（带 `Agent` 标签的旧任务识别为 `agent` 来源），移除旧项目标签关联后入队相应同步操作。所有新增时间列使用整数秒时间戳；v11 的 `task_allocations` 重建目标列白名单包含新增来源列。迁移测试覆盖 v10/v11 等历史版本直达 v24 及物理 v23 升级。
- v25 引入本机导入检查点表 `import_checkpoints`：列 `id`、`source_hash`、`format`、`source_name`、`calendar_id`、`total_rows`、`row_start`（默认 0）、`row_end`（默认 0）、`sync_ids_json`（默认 `'[]'`）、`completed`（默认 false）、`created_at`、`updated_at`，唯一索引 `import_checkpoints_source_calendar (source_hash, calendar_id)`。该表只存本机，不进备份 ZIP、不进同步 outbox，也不参与跨设备合并。迁移 v24→v25 只建表与索引，不改动已有数据；迁移测试覆盖 v24→v25 物理升级保留数据。
- v26 引入 Todo 的 AI 自主判定：为 `todos` 增加可空 `ai_autonomy` 与 `ai_autonomy_reason` 两列（旧行保持 NULL = 未判定，不回填、不猜测）；迁移 v25→v26 只增列、不改动已有数据；迁移测试覆盖 v25→v26 物理升级保留数据。
- Excel/CSV 导入的幂等契约（S-09）：有效行规范化为 `canonicalJson` 后 `sourceHash = SHA-256(各行按文件顺序以 \n 连接)`；行身份 `icsUid = dayspark-import-<contentHash 前 32 位>-<occurrence>-c<calendarId>@dayspark`；检查点以 `(sourceHash, calendarId)` 为键记录 `[0, rowEnd)` 已提交行范围与已入 outbox 的 `todoSyncId`/`subtaskSyncIds`/`reminderSyncIds`。每行写入与检查点推进同事务提交；同一文件重复导入产生 0 新行、0 新 outbox 操作；检查点不覆盖（改了文件）时按 `icsUid` 跳过已有内容。导入产生的 Todo、子任务、提醒、标签与标签关联全部走既有 outbox 记录类型，payload 与手工创建一致。
- xlsx 导出（P3-5）：`TabularExportService.exportXlsx` 输出单表「待办清单」，表头 `标题/日期/时间/提醒/描述/优先级/状态/工作量/标签/子任务`；只导出未删除的父待办，子任务折入父行、标签 `;` 连接、跨日提醒写 `提前 N 分钟`。导出是只读投影，不写 outbox、不改检查点；与导入器互逆，导出文件可再导入。
- 数据层对降级抛出 `DatabaseDowngradeException`，对混合、多余或不匹配 schema 抛出 `DatabaseSchemaMismatchException`，不得把失败伪装成空结果。降级拒绝只对包含该修复的构建生效；旧构建仍可能把标记写小，新构建通过物理 schema 核对自愈；升级后不要再用旧构建打开该库。

## Widget 与派生态

- Android/iOS 原生 Widget 使用版本化快照渲染，不直接读写业务 SQLite；快照字段以正式生产者和平台消费者的兼容契约为准。当前快照版本为 5，需保留对已发布旧版本数据的兼容，不能把旧 v3 示例当作现行结构。Widget 的尺寸与用户交互由 R9.1 §20.2 定义。
- 完成操作使用独立 `widget_command_<commandId>` 命令，v1 包含 `commandId`、`action`、`target`、`todoId`、可选 `todoSyncId`、`occurrenceId`、`sourceAllocationId` 和 UTC `at`；按时间及命令 ID 确定顺序，由 App 排空后经正式领域写入器处理并确认；不得直接改写共享快照。重复待办实例必须携带精确 occurrence ID，只有系列 ID 时不得猜选实例。事件深链保留 occurrence 身份。无效和重复命令安全处理，瞬时失败可重试。
- 业务事务经 `RecordScope` 登记变化，提交后发布，回滚不发布；提醒重排和 Widget 刷新依据提交后的真实数据。远端同步应用登记派生态变化，但不得回灌 outbox。软删时保留恢复所需的提醒关系并撤销不应再触发的系统通知；恢复后按当前有效状态重排。跨进程写入不受进程内事件总线覆盖，依赖冷启动或回前台重算，不能声称实时通知。
