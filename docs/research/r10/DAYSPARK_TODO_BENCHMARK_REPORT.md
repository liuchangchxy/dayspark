# DaySpark × Todo清单｜成熟业务逻辑研究与产品差距调查

> 调研日期：2026-12-20
> 对象 A（被研究方）：**Todo清单**（杭州乾夕科技有限公司 / Eve Studio，`com.eve.todolist`，https://todo.evestudio.cn/ ）
> 对象 B（对照方）：**DaySpark**（https://github.com/liuchangchxy/dayspark ，HEAD `3476dc09011b98499f74dcd2f0d749d254c3bf07`，版本 0.34.0+34，2026-12-20）
> 证据根目录（以下相对路径均以此为准）：`D:\Work\AIPlayground\To do清单逆向工程\`
> 交付性质：**研究与差距分析报告**。本轮未修改 DaySpark 任何生产代码；未运行任何 Todo清单二进制。

---

## 0. 阅读指南

### 0.1 证据来源

| 来源 | 位置 | 说明 |
|---|---|---|
| Wave-1 报告 | `todo-re-investigation-wave1\TODO_TECH_STACK_REPORT.md` | Todo清单 Windows 4.1.1（Electron 43.4.0）与 Android 5.0.2/5.0.3 架构结论，直接复用 |
| Todo清单 Windows 解包产物 | `todo-re-investigation-wave1\analysis\win_asar_unpacked\` | `background.js`（主进程，1.78 MB，混淆单文件）、`js\index.94b69e41.js`（渲染进程主包）、`js\calendar.*.js`、`js\tomato.*.js`、`widget.html` 等 |
| Todo清单 Android 反编译 | `wave2\apk_jadx147\sources\`（JADX 1.4.7 全量，6,634 个 .java） | 包 `com.eve.todolist.{acty,db,http,model,net,nlp,service,util,widget,wxapi}`；APK SHA-256 `6a89eed2c550a9696dfea19c83587286895902fe8069677596bea2637187d61b` |
| Todo清单 Android 补反编译 | `wave2\t25.java` | `TaskDBManager` 以 `--show-bad-code --no-inline-anonymous` 重反编译，包含默认反编译跳过的 `AnonymousClass25.run()`（重复任务物化生成器，686–1329 行） |
| DaySpark 源码 | `dayspark\`（只读克隆） | `lib/`、`packages\dayspark_recurrence\`、`packages\dayspark_contracts\`、`server\`、`docs\`、`design\opendesign\v1-r9.1-2026-11-29\R9.1_SPEC.md`、`ROADMAP`、`DECISIONS.md` |

### 0.2 证据标记（用于区分"读到了代码"与"猜的"）

- **[A] 已证实**：在反编译 Java / 解包 JS / DaySpark Dart 源码中直接读到实现逻辑。
- **[B] 客户端可见**：只看到客户端发出的请求、处理逻辑或数据结构；**对端（服务端）实现未证实**。按研究原则，Todo清单的同步/报表/AI 能力均最多到此级别。
- **[C] 设计判断**：基于代码事实的工程/产品判断或开源方案建议，非双方现状。

### 0.3 分级定义

| 级别 | 含义 |
|---|---|
| **S** | 影响核心业务正确性、数据可靠性或产品竞争力 |
| **A** | 明确、显著的用户价值 |
| **B** | 有价值但可延后 |
| **C** | 收益有限，不值得投入 |

### 0.4 DaySpark 现状基线（本报告对照用）

- 栈：Flutter ≥3.11、Riverpod 2.6.1、Drift 2.24（schemaVersion 20，SQLite）、go_router、flutter_local_notifications 21、timezone 0.11.1、alarm 5.1.5、flutter_timezone、home_widget 0.9.2、rrule 0.2.18、enough_icalendar 0.17、archive、connectivity_plus、lunar 1.7.8；本地包 `packages/dayspark_recurrence`（自有 RRULE 校验/展开）、`packages/dayspark_contracts`；`server/` 为 Dart 同步 + MCP 服务端。
- 表结构：`Calendars / Events(+exdates) / Todos / Tags / EventTags / TodoTags / Attachments / Reminders(+offsetSeconds) / SyncOutbox / TaskAllocations / TaskInstanceStates`。
- 定位：local-first（本地 SQLite 为真相源，SyncOutbox → 服务端 LWW → 拉取），与 Todo清单的"服务端账号中心 + 客户端缓存"是两种路线。

---

## 一、核心研究发现

### 1.1 结论总表

| 编号 | 结论 | 分级 | 证据 | 详见 |
|---|---|---|---|---|
| F1 | **中国本地化重复规则缺口**：DaySpark 只接受 RFC5545 的 `FREQ/INTERVAL/BYDAY/BYMONTHDAY/COUNT/UNTIL`，对 `BYSETPOS/BYMONTH/WKST` 直接判 `unsupported`；没有农历每年、法定工作日（含调休）、跳过周末/法定节假日、艾宾浩斯复习、每月最后一天（已有 `BYMONTHDAY=-1` 可覆盖）等表达能力。Todo清单有完整的 10 个预设与对应生成规则，这是中国待办产品的核心差异化能力 | **S** | [A] DaySpark `rrule_validator.dart`、`engine.dart`；Todo清单 `t25.java`、`util/r.java`、`util/e.java` | §2 T1、§3 D1、§9 P0-1 |
| F2 | **桌面端（Windows/Linux/Web）提醒完全不可达**：DaySpark `notification_service.dart:527` 写死 `supportsScheduling => !kIsWeb && (isAndroid || isIOS || isMacOS)`，Windows 上 `notificationPermission()` 返回 `unsupported`、`scheduleNotification` 是无操作。Todo清单 Windows 通过渲染进程 `node-schedule` + Electron `Notification` 真实投递提醒（虽实现脆弱）。若 DaySpark 发布桌面端，这是产品级缺口 | **S**（若桌面为交付目标） | [A] `notification_service.dart:440-575`；Todo清单 `index.94b69e41.js` 提醒管理器、`background.js` `ipcMain.on("notification")` | §3 D2、§7 L3 |
| F3 | **重复任务的"实例级 vs 系列级"编辑语义不完整**：DaySpark 完成单次已要求 `occurrenceId`（好），但 Todo清单在"限期系列会耗尽""组编辑同步内容/分类/子任务并重置子任务完成态""最近/待办箱每重复组只显示 N 条""最后一条显式提示用户续建"这些**用户可感知语义**上做了完整闭环。DaySpark 中未发现"系列即将结束/最后一条"提示与"仅本次/本次及后续"编辑范围 | A | [A] `todo_writer.dart`、`todo_occurrence.dart`；Todo清单 `t25.java`、`TaskDBManager.updateRepeatTasks/deleteRepeatTasks/queryTasksRecently2`、Windows 重复创建函数（末条描述追加提示语） | §2 T2、§3 D3 |
| F4 | **"昨日未完成顺延到今日"引导缺失**：Todo清单 Android/Windows 均有弹窗 + 一键顺延逻辑：同一天已有同 `repeatId` 实例则跳过、提醒时刻平移到今日、按 `set_new_task_top2` 置顶排序并记录 `move_today_tip_date`。DaySpark 的过期未完成只靠虚拟展开的"错过"状态展示，没有结转动作 | A | [A] Todo清单 `TaskDBManager.moveYesterdayUnComTaskToToday`、`z4/f2.java`、Windows `modalTodoReminderYesterday` / `yesterdayTodoList`；DaySpark `todo_occurrence.dart`（`isMissedWithin30Days`） | §2 T3、§3 D6 |
| F5 | **统计 / 复盘 / 工作量维度整体缺失**：Todo清单有"完成率、每日完成数、每日工作量（`snowAssess` 求和）、热力图、周报、昨日总结、番茄报告"，服务端下发图表 DTO（`ReportModel*`）**且**客户端 DAO 也有本地聚合 SQL（`queryTaskNumPerDay/queryCompleteNumPerDay/queryCompleteSnowSumPerDay/queryTasksHeatmapSelectDate`）；任务有"工作量"字段并参与排序。DaySpark 无统计页、无工作量字段（只有 `priority`） | A | [A] Todo清单 `model/ReportModel*.java`、`TaskDao_Impl.java`；DaySpark `lib/`、`l10n` grep 无统计/热力/复盘词条 | §2 T5、§4 L2、§3 D4/D5 |
| F6 | **番茄钟 / 专注计时闭环缺失**：Todo清单有完整的番茄数据模型（`Tomato` 含 `taskId/taskContent` 关联，Room 迁移 1→2、2→3 追加）、状态常量（STOP/RUN/REST）、悬浮窗 `FloatingTomatoService`、桌面/安卓小组件、15 个白噪音与提示音、番茄记录同步与报告。DaySpark 路线图明确把番茄钟列为 P5+ 排除项。这是**产品竞争力**层面的主动取舍，应作为决策重新评估而非默认放弃 | A | [A] Todo清单 `db/Tomato.java`、`TomatoDao_Impl.java`、`service/FloatingTomatoService.java`、`model/TomatoState.java`、`util/d0.java`；DaySpark 计划文档与 `l10n` 无 pomodoro | §2 T12、§4 L1、§3 D3 |
| F7 | **系统日历集成只有导入导出，没有系统日历叠加**：Todo清单 Android 读取 `CalendarContract` 中**其它账号**的事件叠加进日程（虚拟 Task `snowAssess=-1`、带日历色、受 `calendar_subscribe_open` 开关与已关闭日历列表控制），并可将任务提醒**镜像**为本地 `Todo.List` 日历事件由系统触发闹铃（另提供"校正日历提醒/清空日历提醒"）。DaySpark 仅有 ICS 导入导出与 Events 表；`kalender` 在 pubspec 中声明但 `lib/` 未发现引用 | A | [A] Todo清单 `TaskDBManager.getSystemCalendarTask/calendarReminder*`、`util/b.java`；DaySpark `pubspec.yaml`、`lib/domain/services/ics_service.dart` | §2 T11、§4 L4、§3 D7 |
| F8 | **DaySpark 的重复引擎、提醒规划器、闹钟收敛、同步协议整体优于 Todo清单**（详见 §5）。核心差异：Todo清单 Android 采用**创建时一次性物化最多 366 条实体 Task 行**，DaySpark 采用**纯函数 RRULE 展开 + 稀疏 `TaskInstanceStates`**；Todo清单 Windows/Android 提醒分别依赖渲染进程定时器和日历镜像，DaySpark 有纯函数 `ReminderPlanner` + 预算公平调度 + 稳定通知槽位 + 贪睡独立槽位 + 后台 isolate 动作登记 | —（保留项） | [A] 见 §5 全部 W1–W14 | §5 |
| F9 | **同步协议路线不同，DaySpark 更严谨，但 Todo清单有 3 个可吸收的客户端工程点**：(a) 推送确认必须"本地行自推送以来未被修改"才应用（等价 DaySpark `baseRev` 乐观并发）；(b) Excel/批量导入的**可断点续传检查点**（`todo-import:<label>:<sha256>`，总进度/已导入/待确认/行号，≤500 行一批，epoch 失配中止）；(c) 游客数据 `userId=-1` 登录后迁移到账号（`mergeVisitorTaskList`）。**Todo清单的服务端实现不可见，其"版本号差量 + 秒级时间戳比较"的客户端逻辑不足以证明服务端正确性** | B | [A] Windows `background.js` TodoDB、`index.*.js` `executeSyncTodos/pushNoSyncTodos`；Android `TaskDBManager.sync1/2/3DataHandle`；DaySpark `sync_engine.dart`、`server/lib/src/sync/lww.dart` | §2 T10、§5 W9 |
| F10 | **回收站无保留策略**：Todo清单 Android 回收站只保留 7 天（查询 `updateLocalTime >= now-7d` 限 200 条，并删除更早数据），Windows 回收站按删除时间范围分页取；DaySpark 有 `deletedAt` 软删但未发现自动清理/保留期 | B | [A] Todo清单 `TaskDao_Impl.queryRecycleTasks/deleteRecycleTasks`、Windows `getRecycleBin(from,to)`；DaySpark `todos_table.dart`、`todos_dao.dart` | §2 T8、§3 D9 |
| F11 | **子任务：DaySpark 的模型更优，Todo清单的交互可吸收**。DaySpark 子任务是一等 `Todos` 行（`parentId`，可同步、可独立排序）；Todo清单把子任务存成 `standby_str2` 的 JSON 字符串（Android）或 `- [ ]text[end]` 文本（Windows）。但 Todo清单有"拆分结转"`splitTask`：已完成的子任务留在原任务，未完成的复制成一个新任务继续（新 `taskId/status=add`）；以及组编辑时把子任务完成标记重置为父任务状态等规则 | B | [A] Todo清单 `TaskDBManager.splitTask`、`updateSubTaskCom`、`updateRepeatTasks`、`model/SubTask.java`；DaySpark 计划文档提到 AI `taskBreakdown` | §2 T6、§3 D8 |
| F12 | **重复算法的一个已确认缺陷（不要照搬）**：Android 每月第 N 个周 X（`freq=5`）的回绕判断使用 `Calendar.getInstance().get(2)`（**创建时的当前月**）而非起始月，当系列起始月份 ≠ 当前月份（提前创建未来月份开始的系列）时会错误地减 7 天；同时系列长度超过 12 个月后误差可能累积。属于"读到了实现"的一手证据，也说明 Todo清单的日期算法是手写 Calendar 算术、没有时区/DST 模型 | —（反面教材） | [A] `t25.java:876-894` | §6 N2、§8 R-12 |
| F13 | **视图组装与排序的成熟产品规则**：Todo清单有可配置的"过期窗口/即将到来窗口（7 天/30 天/3 个月/1 年）/最大重复实例数"，多排序键（提醒时间、添加时间、工作量升降序，最终 `task_sort` 浮点分数保序），无日期箱独立排序设置，已完成为独立分区；删除的重复组按"仅未完成/整个系列"区分。DaySpark 的 `loadOccurrencePage` 固定"过去 30 个自然日 + 未来 90 天"分页，错过判定 `isMissedWithin30Days` 也是 30 天硬编码，**与 Todo清单做法相比缺少用户可配置性** | B | [A] Windows `background.js` `Lr/yr/kr/Sr/Mr/Tr/xr/Dr`；Android `TaskDBManager.deleteRepeatTasks/queryTasksRecently2`、`l5/c0.java`；DaySpark `todo_occurrence.dart:106,165-191` | §2 T7、§3 D10 |
| F14 | **中文自然语言输入：DaySpark 有确定性离线解析器但覆盖面窄于 Time-NLP**：DaySpark `r9_nlp.dart` 为纯正则 + 规则（今天/明天/后天/大后天/周末/下周X/周X/M月D日/D日 + 时段 + 中文数字 0–十 分钟），显式拒绝非法日期（2 月 31 日）而非钳位；Todo清单 Android 内嵌的是复旦开源 Time-NLP（`TimeNormalizer` + 序列化正则模型 `TimeExp.m`、时段枚举 `RangeTimeEnum`、8 小时偏移哨兵过滤）。可在不抄闭源代码的前提下，基于开源 Time-NLP 或自写规则扩展 DaySpark 解析器 | B | [A] DaySpark `r9_nlp.dart`；Todo清单 `nlp/TimeNormalizer.java`、`nlp/RangeTimeEnum.java` | §2 T13、§4 L9、§7 L6 |
| F15 | **桌面小组件：DaySpark 有良好的命令/快照协议，Todo清单有更成熟的桌面窗口管理**：Todo清单 Windows 支持最多 3 个列表小组件 + 日历小组件，独立窗口状态（位置、尺寸、所选菜单、当前日期）持久化与广播、`alwaysOnTop` 恢复、托盘菜单、编辑窗口"热实例"60 秒空闲销毁、日期选择器瞬态窗口、widget 查询"配方令牌 + epoch/revision 校验"防陈旧读；Android 6 个 widget provider + 2 个 RemoteViews 服务 + 热力图小组件。DaySpark `widget_snapshot` v5（上限 30/30/30/50/8）+ `widget_command` v1（幂等、fail-closed、`commandId` 去重）协议更严谨，但桌面多实例/位置记忆/置顶等桌面专有体验未见到 | B | [A] Todo清单 `background.js` widget 管理区域；DaySpark `home_widget_service.dart`、`widget_command.dart`、`docs/WIDGETS.md` | §2 T14、§4 L6、§5 W11 |
| F16 | **DaySpark 的若干"未验证"项是真实风险**：ROADMAP 自述 Android/iOS 真机通知投递、精确闹钟、重启恢复、通知动作尚未验证（仅 macOS 真机插件验证）；`notification_service.dart` 有 `refreshLocalTimeZone`（G08）与冷启动 `getNotificationAppLaunchDetails`、后台 isolate 读库，但静态分析无法证明真机行为 | A（风险确认） | [A] `ROADMAP`、`notification_service.dart`、`alarm_service.dart` | §9 P1-6 |

### 1.2 最重要的五条（如果只看五条）

1. **F1 中国本地化重复规则是 S 级竞争力缺口**：Todo清单用 10 个预设（每天/每周/工作日/每月某日/每月最后一天/每月第 N 个周 X/每年/每年农历/法定工作日/艾宾浩斯/自定义）覆盖中国用户的心智；DaySpark 的 RFC5545 子集无法表达其中 4 类（农历、法定工作日+调休、跳过节假日/周末、艾宾浩斯）。必须以"自有递归类型 + 确定性展开函数"实现，**不要照搬 Todo清单的"一次性物化 N 条 Task 行"**（见 §6 N1）。
2. **F2 桌面提醒是交付目标决定的 S 或 C**：如果 DaySpark 要发布 Windows/Linux 桌面版，提醒不可达属于"产品名义功能完全失效"；如果只做移动端，则只需在 UI 明示"本平台不支持定时提醒"，避免静默 no-op。
3. **F5/F6 统计复盘与番茄钟是留存型能力**：Todo清单把"完成率 / 工作量趋势 / 热力图 / 周报 / 昨日总结 / 番茄报告"全部围绕 `snowAssess` 与 `Tomato` 记录建成闭环。DaySpark 已有 local-first 数据（完成时间 `completedAt`、`TaskInstanceStates`）足以本地计算，不必依赖服务端报表 DTO。
4. **F3/F4 重复实例与顺延语义是"每天都会碰到"的正确性问题**：Todo清单的"昨日未完成→今日""系列最后一条提示""组编辑只改未完成行""最近视图每重复组最多 2 条"是经验沉淀；DaySpark 需要逐条对照补齐。
5. **F8 DaySpark 已有的优秀设计必须明确保留**：虚拟展开、时区/DST 解析、纯函数提醒规划、闹钟收敛、字段级 LWW + 墓碑规则、备份按 `syncId` 重映射、widget 命令幂等协议。任何"向 Todo清单对齐"的工作都不得以牺牲这些为代价。

---

## 二、Todo清单成熟设计与实现原理（值得吸收）

> 每条格式：**实现机制 → 解决的真实问题 → DaySpark 现状 → 是否真的更好 → 可独立实现的原理 → 收益 / 成本**。

### T1 中国本地化重复预设与生成规则（S）[A]

**Todo清单实现（Android `TaskDBManager.addTask(..., RepeatRule, ...)` → `AnonymousClass25.run()`；Windows 预设函数在 `index.94b69e41.js`）**

`RepeatRule` 字段：`freq`（0=每天 1=每周 2=每月 3=每年 4=艾宾浩斯 5=每月第 N 个周 X 6=法定工作日 7=自定义）、`count`、`weekly_mo..su`、`monthly_num`、`yearly_date`、`isLunar`、`selectMonthLastDay`、`jumpLegalDay`、`jumpWeekend`、`perNum`、`repeatTimeType`（DAY/WEEK/MONTH/YEAR/…）。共享组 ID `repeatId = "repeat_" + userId + rand + now`，写入 `standby_str1`。生成规则逐条（`t25.java:764-1320`）：

| freq | 语义 | 关键规则（边界） |
|---|---|---|
| 0 每天 | `count` 次，每次 `+1 天` | count = 生成条数 |
| 1 每周 | `while(count>0)` 以周为单位：从起始日连续扫 7 天，命中 `isWeekly_xx` 的周几就生成 | **count = 周数**（不是条数）；从起始日开始扫，不是从周首开始 |
| 2 每月某日 | `count` 次生成；每月取 `monthly_num` 日 | **当月没有该日（31 日在 2 月）则整月跳过，不钳位到月末、不消耗 count** |
| 3 每年 | 公历：每年同月同日；农历（`isLunar`）：`yearly_date` 先转农历 `Lunar`，逐次 `lunar.addYear(1)` 再转公历 | 农历按"月/日"锁定；农历某月没有该日（如小月三十）时库的换算行为未显式处理（潜在边界） |
| 4 艾宾浩斯 | 天数偏移：`0,1,2,4,7,15`，之后**每 15 天**一次；预设 count=30 | 用于记忆型待办（复习提醒） |
| 5 每月第 N 个周 X | `i42 = 0..count-1`：起始日 → 加 `i42` 个月 → 取 `calendar7.get(4)` 即 WEEK_OF_MONTH → 设 1 号 → 前进到目标周几 → 再加 `(weekOfMonth-1)*7` 天 | 若目标月第 N 个周 X 不存在（溢出到下月），**减去 7 天落到当月最后一个周 X**。**已确认缺陷**：溢出判断写成 `calendar7.get(2) > (now.get(2)+i42)%12`，用"当前月"而非起始月；起始月 ≠ 当前月时会误减 7 天（见 §8 R-12） |
| 6 法定工作日 | `for i in 0..count-1` 逐日扫描：`Holiday w = e.w(day)`；`w == null` → 周六/周日视为休；否则 `w.isHoliday()` 为真则休 | **count = 扫描的天数**（Android 预设 90 天，Windows 预设 180 天），只有"非休"日被生成；**调休上班日**（周末但 `isHoliday()==false`）会被生成。节假日表来自本地缓存 `last_holiday_data_cache`（服务端 `getHolidayList` 下发） |
| 7 自定义 | `repeatTimeType`（天/周/月/年）× `perNum` 间隔；`monthDaySet` 多选日期；`selectMonthLastDay` 月末哨兵；`jumpWeekend` 跳过周末；`jumpLegalDay` 跳过法定节假日；周起点按设置 `set_week_start_sun` | 迭代次数保护 `i49 > 400` 直接 `break`（防止全被跳过时死循环），意味着极端组合可能静默少于 count |

**Windows 预设**（`index.94b69e41.js` 约 494000 附近）：每天(90)/每周(24)/工作日(Mon–Fri, 24 周)/每月某日(24)/每月最后一天(36，日期用 `99` 作月末哨兵)/每月第 N 个周 X(12 次)/每年(36)/每年农历(36)/法定工作日(180 天)/艾宾浩斯(30)/自定义（弹窗 `modal-todo-repeat-settings`，间隔 1–100，天 max 366、周 48、月 72、年 30）。Windows 创建流程是"对每个实例 dispatch 一次 `todo/addTodo`，共用 repeatId → 删除原任务 → 调 `syncTodos`"。**没有 UNTIL/结束日期、没有无限序列**；系列最后一条的描述会追加"此为重复组中最后一个事件，如需继续重复请手动创建新的重复事件组"。Android 预设首选项默认值见 `repeatSettingsV2`（repeatDays 90/repeatWeeks 24/repeatMonths 36/repeatYears 30）。

**解决的真实问题**：中国用户"每个工作日（法定节假日不上班、调休要上班）""每年农历生日/祭日""每月最后一天交房租/对账""艾宾浩斯复习"这些高频且无法用纯公历 RRULE 表达的计划；同时"选一个系列长度"替代复杂的 UNTIL/COUNT 表单，降低创建门槛。

**DaySpark 现状**：`packages/dayspark_recurrence/lib/src/rrule_validator.dart` 仅接受部件集合 `{FREQ, INTERVAL, BYDAY（序数 ±1..53 仅限 MONTHLY/YEARLY）, BYMONTHDAY（−31..−1/1..31，不能与 WEEKLY 同用）, COUNT（1..10000）, UNTIL}`；不能同时 COUNT+UNTIL；遇到 `BYSETPOS/BYMONTH/WKST` 等以 `RecurrenceRuleErrorKind.unsupported` 拒绝；输入上限 512 字符。引擎 `engine.dart` 用 `rrule` 包展开并按 IANA 时区解析本地时间。**没有**农历、节假日、调休、跳过周末/节假日、艾宾浩斯、每月最后一天预设之外的任何扩展。

**是否真的更好**：在能力覆盖上 Todo清单明显更好（本地化）；在工程质量（时区/DST/确定性/显式失败）上 DaySpark 明显更好（见 §5 W1）。理想方案是 **DaySpark 引擎 + 本地化规则类型的纯函数展开层**，而不是换用 Todo清单的物化实现。

**可独立实现的原理（不抄代码）**：
1. 在 `dayspark_recurrence` 中新增 `RecurrenceKind` 判别（enum/union）：`rrule | lunarYearly | statutoryWorkday | ebbinghaus | customInterval`，持久化到 `Todos.recurrenceKind`（复用/新增列），`rrule` 之外的类型不写 RRULE 字符串，避免污染 ICS 语义；ICS 导出时对不可表达类型导出为 `RRULE:FREQ=DAILY;COUNT=1` + `X-` 扩展或本地注释，并文档化。
2. 纯函数展开接口与现有 `RecurrenceEngine.expand` 同级：输入 `(kind, params, tz, window)` → 输出名义日期 `LocalDate` 列表 + 稳定 `OccurrenceId.forNominal(nominal, tz)`；禁止物化到数据库。
3. 节假日数据源：版本化数据包（离线内置 + 可刷新），接口 `isWorkday(LocalDate) → bool` 与 `holidayName(LocalDate) → String?`，带数据覆盖年份校验（超出范围时按"周末即休"回退并显式标注）。
4. 农历：用项目已依赖的 `lunar` 包（1.7.8）的 `Lunar`/`LunarMonth`/`LunarYear` 做公历↔农历映射，并对"该农历月没有第 N 日"定义明确策略（建议：落到该月最后一日并标记 `adjusted=true`，或跳过并提示，需产品拍板并写进测试）。
5. 预设表：把 10 个预设做成 `RecurrencePreset`（名称、kind、params、默认 count），UI 只展示"重复时长"滑块/选择器，对应 Todo清单的用户语言。

**收益 / 成本**：收益 S 级（核心差异化、可量化地覆盖 Todo清单用户最常用的 4 类规则）；成本中等（引擎扩展 + 数据源 + UI 预设 + 测试约 1–2 周，且不触碰现有 RRULE 路径）。**风险**：节假日数据准确性是外部依赖，必须有刷新与回退机制。

### T2 重复组语义与用户体验闭环（A）[A]

**实现机制**
- 组标识：`standby_str1 = repeatId`；Android `queryRepeatTasks(userId, repeatId[, onlyIncomplete])`；Windows `getByRepeatId(standby_str1, deleted=0)`。
- **组编辑** `TaskDBManager.updateRepeatTasks(handler, userId, task, z10, z11)`：把同 `repeatId` 的行（`z11=true` 时仅未完成行）的 `taskContent / taskDescribe / snowAssess / standbyStr2（子任务 JSON 完成标记重置为该行 isComplete）/ standbyInt1（分类）/ 附件字段` 批量改成新值；**仅被编辑那一行**的 `todoTime` 改变；提醒时间按 `e.L(newTodoTime, reminderTime)` 即"时刻平移到新日期"；每行状态置 `update` 并 anchor 递增。
- **重构系列** `updateTaskAndSetRepeat`：删旧行 + 按新 `RepeatRule` 重新物化。
- **组删除** `deleteRepeatTasks(handler, userId, repeatId, z10)`：`z10` 决定是否只删未完成行；同时删除系统日历镜像事件（`calendarReminderDeleteWithResult`）。
- **系列列表** `queryRepeatGroup`：`SELECT DISTINCT standbyStr1 AS repeatId, taskContent AS content, count(*) ... GROUP BY standbyStr1 ORDER BY createServerTime DESC`，只列至少有一条未完成行的组（供"管理重复事件"页面）。
- **视图内去重展示**：`queryTasksRecently2` 中每个 `repeatId` 最多展示 `set_repeat_task_show_max_num` 条（默认 2）；Windows 主进程视图组装对 `today/tomorrow/dayAfterTomorrow/upcoming` 每段按 `maxRepeat` 键控每个重复组只保留前 N 条（LRU 缓存 8 项/2048 行/1MB 字符）。
- **置顶/置底组** `upOrDownRepeatTask` 把整个系列移到顶部或底部。
- **系列耗尽提示**：Windows 创建系列时最后一条描述追加"此为重复组中最后一个事件，如需继续重复请手动创建新的重复事件组"。

**解决的真实问题**：物化方案下"改一次系列要改所有行"的同步一致性；用户需要看到"一个重复系列"而不是 N 条独立任务；避免长系列把"最近/待办"列表淹没；让用户明白系列会结束并可续建。

**DaySpark 现状**：`todo_writer.dart` 的 `updateTodo` 要求对"影响重复投影的修改"提供 `recurrenceSpec`（即系列级编辑），`recurrenceRevision++`；`setCompletion` 对重复任务要求 `occurrenceId` 并委托 `TaskInstanceWriter.setCompletion`；`applyRemote`/`applyRemoteTombstone`/`applyRemoteHardDelete` 按 `todoSyncId` 清理 `TaskAllocations` 与 `TaskInstanceStates`。单次完成/撤销/贪睡/忽略已具备。**未发现**：(a) "本次 / 本次及后续 / 整个系列"三种编辑范围；(b) 系列"即将结束/最后一条"提示；(c) "最近"类视图对重复实例的每系列截断（DaySpark 有 `loadOccurrencePage` 分页，但没有按系列去重视图的概念）；(d) 删除系列时"只删未完成"选项；(e) 显式"即将结束" → "续建"动作。

**是否真的更好**：在"可感知的系列管理"上 Todo清单更完整；但它的组编辑会**改写历史**（连已过期的行一起改）并且"仅删除未完成"依赖物化行筛选。DaySpark 应吸收**语义**（编辑范围、系列结束提示、视图截断），以**虚拟展开**实现，不吸收物化。

**可独立实现的原理**：
- 编辑范围枚举 `{thisOccurrence, thisAndFollowing, entireSeries}`。`thisOccurrence` = 为该 `occurrenceId` 写一条 `EXDATE`（现有 `exdates` 表已在 Events 上，可平行引入 `TodoExdates` 或复用 `recurrenceOverrides`）并新建单次 Todo；`thisAndFollowing` = 计算该 occurrence 的名义日期，修改当前 Todo 的规则使其在窗口上界截断（建议新增 `UNTIL`），并为后续新建 Todo；`entireSeries` = 现有 `updateTodo`。
- "系列即将结束"：展开窗口上限内若 `COUNT/UNTIL` 触发的最后一个实例 ≤ 当前窗口且总实例数 < 某阈值（如 3），在详情与列表行显示"这是最后一次/还剩 N 次"；提供"继续延长 N 次"（修改 COUNT/UNTIL）。
- 每系列展示截断：在投影层对同一 `todoId` 只保留最近的 K 个候选（K 可配置，默认 2–3），用于"最近/已过期"分区。
- 删除系列选项：删除时提供"删除整个系列 / 仅删除本次及以后"。

**收益 / 成本**：A 级（重复任务日常操作正确性与可预期性）；成本中等（EXDATE/override 表结构迁移 + 写入器 + 系列结束提示 UI + 测试）。

### T3 昨日未完成顺延（A）[A]

**实现机制（Android）**：`TaskDBManager.moveYesterdayUnComTaskToToday(handler, userId)` 取昨日（`e.u(now, -1)`）未完成任务，调用内部方法（`z4/f2.java:1780-2050` 可读到调用与 `move_today_tip_date` 偏好写入）。规则：
- 若某任务属于重复组（`repeatId` 非空）且今天已存在同 `repeatId` 的实例 → **跳过**（避免同系列今天重复出现）；
- 否则把 `todoTime` 改为今天（日期平移），提醒时间按 `e.L(todoTime, reminderTime)` 保留原"时刻"；
- 排序按偏好 `set_new_task_top2`（置顶/不置顶）调用 `e0.S(true, minSort, maxSort)` 取 new task 的 sort 值；
- 记录偏好 `move_today_tip_date`（当天已提示过则不再弹窗）。

**Windows**：主进程视图组装包含 `yesterdayTodoList`；渲染进程在同步完成后若 `Ir(...)` 判定存在昨日未完成则弹 `modalTodoReminderYesterday`（"把昨天未完成移到今天"）。

**解决的真实问题**：待办产品最高频的"昨天的活今天还得做"；用户不想手动改日期；重复任务平移后可能出现同日两份；提醒时间必须保持用户设定的时刻而不是重置或丢失。

**DaySpark 现状**：重复展开有"错过"状态（`ProjectedTaskInstance.isMissedWithin30Days / isEarlierMissed`、`PastWindow` 30 天页），但单次待办过期只是留在过去日期；没有顺延动作，也没有"当天已提示"的状态。**未发现** `moveYesterday` 等价函数或 `move_today_tip_date` 类偏好。

**是否真的更好**：对用户是明确价值（Todo清单把"顺延"做成了引导式习惯）；DaySpark 当前"错过"概念适合回顾但不解决"今天还要做"。

**可独立实现的原理**：`rolloverOverdue(db, tx, now)`：取 `dueDate < 今日零点`、未完成、非删除的非重复待办（重复任务由虚拟展开的今日实例天然承接，无需处理——这比 Todo清单更简单因为不需要去重 `repeatId`）；把 `dueDate` 平移到今天（保持 `dueHasTime` 时刻：若 `dueHasTime` 则保留时:分，否则设为新日期全天/无时刻）；`sortOrder` 置顶并写 outbox upsert；偏好记录 `rolloverPromptDate`；UI 在启动/跨日/同步后提示"昨天有 N 项未完成，移到今天？[全部/选择/忽略]"。重复任务的"错过实例"可提供"补做一次"（完成该 occurrenceId）而不平移主系列。

**收益 / 成本**：A 级；成本低（纯写入器函数 + 一个提示条 + 测试）。注意与 `completedAt`/`completionReversibleUntil`、sync 字段级 LWW 的交互（`dueDate` 修改字段级提升，服务端按字段合并）。

### T4 提醒机制：Todo清单两条路径的得失（吸收"可修复/可校正"模型，不吸收实现）（B）[A]

**实现机制**
- **Android**：不依赖 `AlarmManager`/`WorkManager`/`BOOT_COMPLETED`（wave-1 已确认清单 MANIFEST 无这些）。任务提醒**镜像为本地日历** `CalendarContract` 事件：账户 `account_name="Todo.List"`, `account_type=LOCAL`，`caller_is_syncadapter=true`，提醒提前量偏好 `task_reminder_minutes` 默认 5 分钟；`CalenderEvent` 表记录 `eventId/taskId/taskContent/taskDescribe/startTime/endTime`。`calendarReminderAdd` 在无日历权限（`o.b`）、`reminderTime==0`、已删除、已完成、或时间已过时跳过；增删改各有 `calendarReminderAdd/Delete/DeleteWithResult(2 次重试, 200ms)/Update`；`RepeatManageActivity` 提供菜单**"校正日历提醒"（全删 Todo.List 事件后按 `queryTaskHaveReminder` 重建）与"清空日历提醒"**。同步 `updateTaskFromServer` 时按提醒字段变化分别增/删/改日历事件。
- **Windows**：渲染进程 `node-schedule` 内存任务表 `{jobs: Map<taskId, Job>}`；`addReminder(taskId, fireAt, todo)` 仅在 `fireAt >= now && !deleted && !completed` 时 `_.a.scheduleJob(moment(fireAt).toDate(), cb)`；cb 发 `ipcRenderer.send("notification", {title:"待办事项提醒", body: taskContent, timeoutType, timeoutInterval})` 后移除该 job；主进程 `ipcMain.on("notification")` → `new Notification({title, body, timeoutType}).show()`。`vl(list)` 启动时清空全部并按提醒时间重建；`wl(todo)` 在单条修改时重建。**没有**：错过提醒的补发、贪睡/延后、提醒触发状态持久化（重启后只在 `fireAt>=now` 时重建，已错过的不补）、跨天/跨时区重算；依赖渲染进程存活（设置了 `backgroundThrottling:false`）。

**解决的真实问题**：系统级可靠唤醒（Android 借系统日历 App 的闹铃与通知，避免自研后台唤醒）；Windows 上给出桌面通知。

**DaySpark 现状（明显更好）**：`notification_service.dart` 注册动作 Open/Mark Complete/Snooze（含 iOS/macOS）、`getNotificationAppLaunchDetails` 冷启动点击、headless isolate `notificationTapBackground` 处理后台动作并读库、`refreshLocalTimeZone`（G08）、`scheduleFromReminder` 用 `seriesSlotId(reminder.id, rank)` 稳定槽位、贪睡独立槽位 `snoozeSlotId`（父/实例完成后失效）、`canScheduleExactAlarms` 权限请求、`pendingNotifications` 查平台待触发集。`alarm_service.dart` 有 `AlarmBackend` 抽象、`_toggleTail` 串行化开关、`reconcile(List<AlarmRequest>)` 幂等收敛（停掉多余/旧 ID 方案、同刻跳过）。`ReminderPlanner.plan` 为纯函数（见 §5 W2）。**短板**：`supportsScheduling => !kIsWeb && (isAndroid || isIOS || isMacOS)` 使 Windows/Linux/Web 完全不可用；Android 真机投递/重启恢复/动作未验证（ROADMAP）。

**是否真的更好**：Android 上 DaySpark 架构更好（不污染用户日历、有贪睡与后台动作、有规划器与收敛）；Todo清单 Android 唯一优势是"借系统日历获得跨厂商的可靠闹铃"和"用户可在系统日历里看到/管理提醒"，代价是双份数据漂移、"校正/清空"修复手段成为必需。**值得吸收的是"提醒需要可核对、可修复、可关闭"的运维思路**（DaySpark 已有 reconcile，可再加一个用户可见的"提醒自检/重建"入口与诊断）。

**可独立实现的原理**：保留现有规划器+平台通道；Windows/Linux 增加平台后端（见 §7 L3）；Android 若真机验证发现厂商杀后台严重，可评估"可选镜像到系统日历（默认关闭）"而不是唯一通道；增加"提醒诊断"页：列出 planner 计划 vs 平台 pending 的差异、权限状态、时区、最近一次 reconcile 结果。

**收益 / 成本**：B 级；成本低–中。

### T5 工作量维度 `snowAssess`（A）[A]

**实现机制**：Windows `todos.snow_assess`（`COALESCE(snow_assess,0)`）；Android `Task.snowAssess`；排序模式"工作量 a-z / z-a"（`yr(sortMode)` 把"工作量a-z"映射到 `snow_assess`，视图查询 `kr` 以 `complete ASC, todo_time ASC, yr(sortMode), task_sort ASC` 排序）；统计接口 `SUM(snowAssess)` 与 `queryCompleteSnowSumPerDay`（按日工作量趋势）；xlsx 导出列"工作量"（导入校验为整数）；`getSystemCalendarTask` 的虚拟事件用 `snowAssess=-1` 作哨兵；Android `e0.S(set_new_task_top2,...)` 等不涉。AI 模型 `AiEnhanceParam/Result` 也带 `snow`。

**解决的真实问题**：仅靠"优先级"无法表达"这件事很重/要花很久"；计划当天负荷、看"今天做了多少"需要一个可累加的量化维度；按"轻重"排序能帮助精力有限时挑事做。

**DaySpark 现状**：`todos_table.dart` 有 `priority`、`percentComplete`，无工作量/预计时长字段；`ai_scheduler_service.dart` 用 1 小时固定 slot 做忙闲规划，不以任务工作量估算。

**是否真的更好**：对"待办 + 日程混合"的 DaySpark 而言，工作量比 Todo清单更重要（可用于自动排程的时长估计）。建议不仅加字段，还与日程时长（`ai_scheduler_service` 的 1h slot）打通。

**可独立实现的原理**：新增 `Todos.effortMinutes`（int，可空，0 表示未估）+ `Todos.effortLevel`（可选 1–5 或直接用分钟）；完成时若 `percentComplete` 或状态变更记入统计（`completedAt` 已有）；统计页"本周完成工作量"求和；AI 排程用 `effortMinutes ?? 默认 60` 占用 slot（保持确定性计算，AI 只做排序建议）。同步：字段随 Todos 的字段级 LWW 自动覆盖，需在 outbox `_buildOps` 与服务端 schema 白名单登记（capability 版本递增）。

**收益 / 成本**：A 级（配合统计/排程有复合收益）；成本中（schema 迁移 + 服务端/契约 + UI + 排程接入）。

### T6 子任务结转 `splitTask` 与完成联动（B）[A]

**实现机制**：`TaskDBManager.splitTask(handler, userId, task, list)`：给定任务与子任务列表，若子任务**完成/未完成混合**，则已完成的保留在原任务（更新其 `standbyStr2`），未完成的复制为一个**新任务**：新 `taskId`、`status="add"`、`todoTime` 等其它字段沿用、`standbyStr2 = v.q(incompleteList)`；`updateSubTaskCom`：`UPDATE table_task SET standbyStr2=?, isComplete=? WHERE ...`（父任务完成态随子任务更新）；组编辑 `updateRepeatTasks` 中把每行 `standbyStr2` 的子任务完成标记全部重置为该行 `isComplete`。

**解决的真实问题**："今天这项只做了一半，剩下的明天接着"——用户不想删除重建；子任务与父任务状态一致性。

**DaySpark 现状**：子任务是一等 `Todos`（`parentId`、可同步、独立完成）。**未发现**"拆分/结转未完成子任务到新任务或新日期"的交互（仅 AI `taskBreakdown` 生成子任务）；`setParent` 支持层级调整。

**是否真的更好**：模型 DaySpark 更好；交互 Todo清单更好。但 DaySpark 实现时更简单：不需要复制任务，只需把未完成子任务的 `parentId` 迁到新任务（或把未完成子任务 `dueDate` 改为明天），同步只涉及子任务行的 upsert。

**可独立实现的原理**：`splitUnfinished(parentId, {moveTo: newTodoId | newDate})`：在事务内创建新父任务（复制标题/日历/标签，`dueDate = 目标日`），把未完成子任务的 `parentId` 改为新父并更新 `dueDate`、`sortOrder`，写 outbox（子任务 upsert + 新父 upsert）；原有已完成子任务留在原任务（原任务若全部子任务完成可按设置自动完成）。

**收益 / 成本**：B 级；成本低（复用 `setParent` + `updateTodo` 写入器）。

### T7 视图窗口、排序与分区规则（B）[A]

**Todo清单实现（Windows 主进程 `background.js` 约 1513xxx–1554xxx）**
- 设置键 `Lr = ["showComplete","showNoDate","showCompleteNoDate","sortMode","expiredCompletedTodoRange","expiredUncompletedTodoRange","upcomingTodoRange","maxRepeat"]`。
- 排序 `yr(sortMode)`：提醒时间→`reminder_time ASC`；添加时间 a-z/z-a→`create_time`；工作量 a-z/z-a→`snow_assess`；列表查询 `kr`：`deleted=0 AND day_start BETWEEN dayFrom AND dayTo [AND complete=?] ORDER BY complete ASC, todo_time ASC, <yr>, task_sort ASC`。
- 过期分区 `Sr`：按 `expired*TodoRange` 天回看，`complete=@complete`，`ORDER BY todo_time ASC, task_sort ASC`。
- 即将到来 `Tr(now, range)`：基准 `moment(now).add(3,'days')`，支持 7 天 / 30 天 / 3 个月 / 1 年（默认到 275760 年即无限）。
- 无日期箱 `Mr`：`todo_box` 独立排序 `todoBoxSortMethod`（task_sort / create_time / snow_assess，ASC/DESC）与 `todoBoxCategoryId` 过滤。
- `xr({now, settings, categoryId})` 返回 `{expiredCompleted, expiredUncompleted, today, tomorrow, dayAfterTomorrow, upcoming, noDate}`；`Ar()` 另含 `yesterdayTodoList`、日历视图（±2 个月，`isShowCalendarCompleted`）、todoBox、completed（limit 1000，按 `sync_time DESC`）、recycleBin。
- `maxRepeat`：在 today/tomorrow/dayAfterTomorrow/upcoming 各分区中对同一 `standbyStr1` 只保留前 N 条。
- 排序字段是浮点 `task_sort`：插入顶部 `e0.S(true,min,max)`（min==0→5000；min>600→min−random(100..300)；否则 min/2）；插入底部 max==0→5000，否则 max+random(100..300)；中间 `e0.T(a,b)`=(a+b)/2；`saveTaskSort` 归一化（首 5000，之后每项在 `sort<1e-4` 时 += random(100..300)）。

**解决的真实问题**：不同用户对"过期多久还显示""以后多久的算即将到来""重复任务显示几条""先看未完成还是已完成""按什么排序"有不同偏好；排序需在多次插入/拖拽中保持稳定。

**DaySpark 现状**：`todo_occurrence.dart`：`loadOccurrencePage` 第 1 页 = 过去 30 自然日 + 未来 90 天，后续页 = 每页 30 天过去窗口，`max 100` 条/页；`isMissedWithin30Days` 30 天硬编码；`reminder_planner.dart` 的重复窗口 `[7,30,180,730,3650,18250]` 天，maxOccurrences 200；`reorder()` 用 `updateSortOrders` + outbox。有标签/日历分层、优先级，但上述"窗口/分区/排序模式"未见可配置实现。

**是否真的更好**：Todo清单更可配置；但 DaySpark 的分页+有限窗口对性能和"不展示遥远未来"是合理约束。建议吸收**可配置的过期回看天数**与**每系列截断数**，并把 30 天错过窗口与提醒窗口的常量集中定义、可配。

**可独立实现的原理**：新增用户设置 `overdueLookbackDays`（默认 30，可 7/30/90）、`upcomingDays`（7/30/90/365）、`maxOccurrencesPerSeriesInList`（默认 2）与 `sortMode` 枚举；`loadOccurrencePage` 参数化这些值并在详情/列表投影里按 `todoId` 截断。

**收益 / 成本**：B 级；成本低–中。

### T8 回收站 7 天保留（B）[A]

**实现机制**：Android `queryRecycleTasks(now-7d, limit 200)` 返回，`deleteRecycleTasks(now-7d)` 物理清理更早的（`isDeleting=1 and updateLocalTime >= ? ORDER BY updateLocalTime DESC limit ?`；删除语句按 `updateLocalTime < cutoff`）；Windows `getRecycleBin(from, to)` 按 `update_time` 范围 DESC 分页（`deleted=1`）。

**解决的真实问题**：避免回收站无限膨胀且让"删除可恢复"有明确期限；定期清理降低同步/存储负担。

**DaySpark 现状**：`todos_table.dart` 有 `deletedAt`；`todo_writer.dart` 硬删除流程 `emptyTrash` 相关会 `captureDeletes` 并 `enqueueDelete`（分配/实例状态/Todo），`applyRemoteTombstone` 把远程删除写成 `deletedAt=serverTs` 进回收站。**未发现**按保留期自动清理的任务/设置。

**是否真的更好**：有保留策略更成熟（数据卫生）；但 DaySpark 的 local-first 语义下清理必须走"硬删除 + outbox delete op"，不能只本地删行。

**可独立实现的原理**：设置 `trashRetentionDays`（默认 30 或 7）；应用启动/每日首次前台时执行 `purgeTrashBefore(cutoff)`：对每个 `deletedAt < cutoff` 的 Todo 调用现有硬删除路径（`_deleteTaskAllocations`、`_deleteTaskInstanceStates`、`captureDeletes`→`enqueueDelete`→`hardDelete`），批量事务；保留 `deletedAt IS NULL OR deletedAt >= cutoff`。

**收益 / 成本**：B 级；成本低（复用现有 `emptyTrash` 路径 + 定时触发）。

### T9 Excel 导入/导出与可恢复检查点（B）[A]

**实现机制（Windows `background.js` 约 1616xxx–1620xxx，渲染进程 import 流程）**
- 导出：exceljs 工作簿 sheet "Sheet1"，合并标题行"Todo清单：事件内容"，表头 `["事件编号","日期","分类","标题","描述","子任务","是否完成","工作量","提醒时间"]`。
- 导入：严格校验表头、从第 3 行读；子任务文本不允许包含 `[end]` 哨兵；日期 `YYYY.MM.DD` 或 Excel Date；提醒带 HH:mm；完成值接受 yes/true/1/是 与 no/false/0/否；工作量为整数；返回 `{rows, subtaskCount, hash(sha256 规范化行), sourceHash, sourceTotal}`。渲染进程要求 VIP（"导入事件需要高级账户"）；分类名自动创建（`categoryNames` 映射、`missing` 列表）；每行 `status="add"`；子任务编码为 `- [ ]text[end]`。
- 检查点协议（主进程 TodoDB）：meta 键 `todo-import:<label>:<sha256>` 存 `{total, imported, synced, pendingIds(≤500), sourceTotal, sourceHash, rowIndexes}`；`prepareImportPlan → insertImportBatch(≤500 行, status 'add') → confirmImportBatch(统计 pendingIds 中已为 'sync' 的行) → finishImport`；每个调用带 epoch 校验，失配返回 `{epochMismatch:true}` 中止。即**关闭应用/网络中断后可续传且不重复导入**。

**解决的真实问题**：用户从 Excel/竞品迁移；批量导入中途失败不产生重复数据；大批量导入不与同步冲突。

**DaySpark 现状**：`backup_service.dart` 为全量 ZIP（`db.json` + `attachments/<key>`），`inspect/inspectZip` 校验→摘要→确认→恢复，`restoreData` 单事务按稳定 `syncId` 合并并重映射关系，无 `syncId` 的行不做数字 id 合并；ICS 导入导出。**无** xlsx 导入导出（Excel 是 Todo用户高频诉求，但 DaySpark 的备份/ICS 更适合保真迁移）。

**是否真的更好**：xlsx 互操作对国内用户有真实价值（Todo清单把它做成 VIP 功能）；检查点协议是优秀的工程实践。但 Todo清单的 `[end]` 哨兵与 `standby_str2` 文本子任务不建议学。

**可独立实现的原理**：若做 Excel 导入：选成熟开源 Dart 表格库（见 §7 L8），列定义用 DaySpark 自身字段（标题/日期/是否含时刻/优先级/标签/子任务行）；解析阶段做全量校验并产出 `Plan{hash, rows}`；导入阶段复用"每批 ≤500 行 + 进度持久化（`import_checkpoints` 表或同步 outbox 天然幂等）+ 冲突策略（按标题+日期去重或全部导入）"。DaySpark 已有 outbox 幂等机制，可省掉 `pendingIds` 的轮询确认。

**收益 / 成本**：B 级（xlsx）；检查点思想的直接收益对 DaySpark 现有 ZIP 恢复也适用（大备份恢复可显示进度，但当前单事务可接受）。成本中。

### T10 同步客户端中值得吸收的三个工程点（B）[A/B]

> 声明：以下仅基于 Todo清单**客户端反编译**观察到的协议行为；其服务端如何实现版本号、冲突裁决、墓碑保留**未证实**，不能据此认为 Todo清单服务端优于或等同于 DaySpark 服务端。

1. **乐观确认（expected-fields ack）**：Windows 推送后，仅在"当前本地行与推送时的字段快照仍完全一致"（`vr(currentRow, pushedSnapshot)` 比较除 `status/version/day_start` 外的全部字段，SQL `getExpectedAcknowledgement`）时才 `markSyncedMany({taskId, version, expectedUpdateTime, expectedFields})`；否则不应用 ack，留给下一轮重新推送。DaySpark 已用 `baseRev` 在服务端做等价校验（`sync_engine.dart` push 结果 `applied/duplicate/conflict/rejected`）。**保留 DaySpark 方案**，该思想无需新增。
2. **可恢复批量导入检查点**（见 T9）：如果 DaySpark 增加批量导入（xlsx/ICS 大文件/从其他 Todo应用迁移），应引入持久化进度与来源哈希，防止重复。
3. **游客数据迁移到账号**：Android `mergeVisitorTaskList` 把 `userId=-1` 的游客任务改挂到登录账号。DaySpark 以本地库为真相源，若支持"本地匿名使用→登录账号绑定"的流程，需要核查本地数据与账号的归属切换是否会与服务端已有数据冲突（建议用新设备合并策略：按 `syncId` 去重、`serverRev=0` 重新入 outbox）。**本次未在 DaySpark 读到的同步代码中发现等价的游客迁移逻辑，列为待核查项**。

**其他可留意的协议细节**：Android `status` 生命周期 `add → update/delete → sync`，`queryNeedSyncTask: WHERE userId=? AND status!='sync' ORDER BY anchor ASC`，`querySyncTaskMaxAnchorScopeSync` 取已同步最大 anchor 作为 `maxVersion` 上送；`SyncResult{taskId, succeed, version}`；`updateTaskFromServer` 本地 `updateLocalTime/1000` 与 `server.syncTime/1000` **整秒比较**决定谁胜（旧则整行覆盖，相等则若本地 `status='sync'` 且版本不同则仅更新 anchor），且**按提醒变化驱动日历镜像增删改**。Windows `executeSyncTodos`：`getCurrentVersion` 得 `r = remote - localTodosVersion`；`r<0` 视为服务端重置并告警；`r>0` 拉 `fetchTodos({version:r, isFirst: local==0})` → `mergeOffsetTodos(list, startTime)`（取请求前后时刻；远端行 `updateTime=syncTime`、`status='sync'`；本地存在时仅当 `local.update_time < startTime && local.update_time < remote.syncTime` 才覆盖，否则插入）→ 推送 `pushNoSyncTodos`（多轮×多批、`MAX_NO_PROGRESS_ROUNDS` 无进展保护、`PENALTY_COOLDOWN_MS` 冷却、批大小 `PUSH_BATCH_SIZE`、账号 epoch 守卫、`isSyncing` 排队 `waitForCompletion`）。这些都是**客户端可见逻辑**，其基于"客户端时钟窗口"的合并明显弱于 DaySpark 的字段级 LWW + 服务端 `baseRev`。

### T11 系统日历只读叠加与（可选）任务提醒镜像（A）[A]

**实现机制（Android `util/b.java` + `TaskDBManager`）**
- **读**：`getSystemCalendar(t1, t2)` 查询 `CalendarContract.Events`（`deleted=0`、`account_name != 'Todo.List'`、全天或时间重叠条件），联表 `calendar_displayName`/`calendar_color`，遵守 `CalendarAccountHelper` 记录的"已关闭日历"；`getSystemCalendarTask(day)` 在偏好 `calendar_subscribe_open` 为真时 `transCalenderToTask` 把每条系统事件转成虚拟 `Task{taskId=eventId, todoTime=day, taskContent=title, taskDescribe=description, standbyStr5=ownerAccount, standbyInt5=calendarColor, snowAssess=-1}` 参与日程展示；另有 `transCalenderToMonthListTask` 供月视图。
- **写（镜像）**：见 T4，`calendarReminderAdd/Delete/Update/Correct/ViewRestore`，本地日历账户 `Todo.List`。

**解决的真实问题**：用户希望在一个视图里同时看到"待办"和"其它日历里的会议/日程"（避免重复维护）；读方向是只读叠加，不产生同步冲突；写方向是"让系统日历来帮我响提醒"。

**DaySpark 现状**：有 `Events` 表（含 `exdates`）、`ai_scheduler_service` 合并事件与分配算忙闲、ICS 导入导出；`pubspec` 声明 `kalender ^0.17.0` 但 `lib/` 未发现 import；无 Android `CalendarContract` 接入。

**是否真的更好**：读叠加对 DaySpark 价值高（"日程 + 待办 + AI 排程"是 DaySpark 核心场景，系统日历的会议正是忙闲来源）；写镜像对 DaySpark 优先级低（已有自己的提醒通道），可作为 App 通知不可用时的兜底。

**可独立实现的原理**：
- 读：Android 端通过平台通道/维护中的日历插件读取设备日历事件（需 `READ_CALENDAR` 权限、用户逐日历开关、按窗口查询、只读字段映射到 `Events` 的"外部只读"标记或独立 `device_events` 缓存表，不进入同步 outbox）；`ai_scheduler_service.computeBusyIntervals` 把外部事件纳入忙闲。iOS 对应 EventKit（`READ_CALENDAR` 限 `EKEventStore`）。
- 写：默认关闭；开启时把有提醒的 Todos 以独立日历"DaySpark 提醒"写入，事件带 `X-DaySpark-ReminderId` 备注以便核对；变更/完成/删除/撤销时同步删除或更新（用现有 `ReminderWriter` 的 diff 结果驱动）；APP 启动/权限恢复后对账（reconcile）修复漂移，并提供"重建/清空"入口（借鉴 Todo清单"校正/清空日历提醒"）。
- 隐私：外部日历事件属于敏感数据，只读不云同步；在隐私政策中明示。

**收益 / 成本**：A 级（读）；成本中（原生通道 + 权限 + 缓存 + 忙闲接入 + 开关 UI）。写镜像为 B/C 级可选。

### T12 番茄钟 / 专注计时产品闭环（A）[A]

**实现机制**
- **数据模型**：Android Room 实体 `Tomato{userId, tomatoId, status('add'→'sync'), startTime, endTime, focusDuration, restDuration, isFocus, isRest, taskId, taskContent}`；`AppDatabase` 迁移 1→2 加 `taskId`、2→3 加 `taskContent`（即**番茄与任务关联是后来补上的产品认知，不是一开始就有的**）；`TomatoDao`：`status='add'` 待同步、`updateTomatoStatus='sync'`、统计 `GROUP BY date(endTime...) WHERE isFocus=1`、`getTomatoRecord`；`TomatoLocal{time,count}` JSON 为本地聚合；`model/TomatoState` 常量 `STOP=0/RUN=1/REST=2`；`TodayTomato`。
- **同步**：`util/d0.java` 把待同步番茄记录提交 `/todoList/syncTomato`；API 组 `getTodayTomato / getTomatoRecord / syncTomato / deleteTomatoRecord / editTomatoRecord / getReportTomato`。
- **悬浮窗**：`FloatingTomatoService`（`SYSTEM_ALERT_WINDOW`，type 2038，可拖拽，位置偏好 `floating_location_x/y` 与开关 `set_last_floating_location`，前台通知渠道 `com.eve.todoList.notification.floating_channel`，文本由 intent extras `timeStr / clockState / isFullscreen` 驱动，点击回 `MainActivity`）。
- **小组件**：`TomatoFocusWidget`（app widget）+ Windows `tomato.html` 独立窗口（`show-tomato-floating`、`tomato-floating-*`、`send-tomato-timer-*`、`request-tomato-timer-status`、`start-tomato-drag` IPC）；Windows Vuex `tomato` 模块（localStorage `tomatoState`、`tomatoRecordList`，`postTomatoRecord`、`postTomatoRecordList`、`fetchTodayTomatoCount`、`fetchTomatoRecordList`）。
- **内容**：APK assets 15 个 ogg/mp3 白噪音与提示音。
- **统计**：`getReportTomato` 与报告 DTO。

**解决的真实问题**：任务清单与专注执行脱节——列了任务但不去做；番茄计时提供"现在只做这一件"的执行单元并把专注时长回写成任务履历；悬浮窗让计时可见不被打断；白噪音提供专注环境。

**DaySpark 现状**：`ROADMAP`/计划文档明确将番茄钟列为 P5+ 排除；`l10n` 无番茄词条；`lib/` 无计时器/专注模型；`ai_scheduler_service` 有 `TaskAllocations`（任务时间分配）概念，但无"专注会话记录"。

**是否真的更好**：作为"待办 + 日程"产品的竞争维度，番茄钟是低成本高感知的功能；但其价值取决于 DaySpark 是否要走"个人生产力全能"路线。建议做**最小闭环**而不是全套（不抄 UI 细节，不抄悬浮窗私有 API 的堆叠）。

**可独立实现的原理（建议 MVP）**：
- 新表 `FocusSessions{id, syncId, todoId?, occurrenceId?, startedAt, endedAt, plannedMinutes, actualSeconds, kind: focus|shortBreak|longBreak, interruptionCount?, serverRev, updatedAt, deletedAt}`（本地优先，入 outbox 同步，字段级 LWW）；关联到任务时记录 `todoId+occurrenceId`，完成一次番茄可写入 `TaskInstanceStates`/活动记录（不自动完成任务，除非用户确认）。
- 计时基于**墙上时钟锚点**（`startedAt + plannedMinutes`），前台用 `Timer.periodic` 刷新显示，后台/重启后由 `now - startedAt` 推导剩余，结束用本地通知（复用现有通知通道与 `alarm_service` 的精确闹钟）；不依赖进程常驻计数。
- 休息阶段状态机 `focus → shortBreak → longBreak`，可配置时长；跳过/暂停记 `interruptionCount`。
- 与 `TaskAllocations`/`ai_scheduler_service` 打通："专注中"可显示当前分配任务。
- 统计：按日聚合 `focusSessions`（次数、专注分钟、按任务/标签分布）。
- 可选后置：Android 前台服务/悬浮窗（用维护中的插件或原生通道，需另行验证）、白噪音（`audioplayers`/`just_audio` + 公开授权音源）、widget 快照新增 `focus` 区块（`home_widget_service` 快照版本 +1）。
- 隐私/数据最小化：专注记录不一定需要上云；可作为可选同步实体（capability 门控）。

**收益 / 成本**：A 级（产品竞争力）；MVP 成本低–中（1 张表 + 状态机 + 通知 + 1 个页面 + 统计接入）；悬浮窗/白噪音/小组件为 B 级增量。

### T13 Time-NLP 中文时间解析（B）[A]

**实现机制**：Android `com.eve.todolist.nlp.TimeNormalizer` 是复旦开源 Time-NLP 的实现形态：资源 `assets/TimeExp.m` 被 `ObjectInputStream(GZIPInputStream).readObject()` 反序列化为 `Pattern`；`RangeTimeEnum`（day_break 3、early_morning 8、morning 10、noon 12、afternoon 16、night 18、lateNight 20、midNight 23）；`TimeNormalizer.parse(target[, timeBase])` 返回时间词与目标时间；`filterTimeUnit` 丢弃时间等于 −28800000（UTC+8 偏移哨兵）的 token。用于任务输入时的日期识别。另有服务端 AI 日期接口 `AiDatetimeParam/Result`。

**解决的真实问题**：中文用户习惯说"明天下午三点提醒我交报告""下周三上午开会"；手工点日期选择器慢。

**DaySpark 现状**：`lib/domain/utils/r9_nlp.dart`：`parseR9Nlp(text, {base, forEvent})` 纯确定性正则规则，支持 `r9EventPhrase`、`r9TypePrefixPhrase`、`r9DatePhrase`（今天|明天|后天|大后天|周末|下周X|周X|M月D日|D日）、`r9ClockPhrase`（上午/下午/晚上/中午/早上/傍晚 + 阿拉伯/一..十 + 点/时/半）、`r9ReminderTailPhrase`、英文变体（`r9DatePhraseEn/r9ClockPhraseEn/r9ReminderPhraseEn`）、中文数字 `_cnNumber`；`_isRealDate` 拒绝 2 月 31 日、25:00 等非法日期为 error 而非钳位；只在 `composer_draft.dart` 与 `ai_proposal.dart` 中产生**建议 chips**，从不直接写库。

**是否真的更好**：DaySpark 的"只建议不写库、显式报错"原则更好；覆盖面 Todo清单（借 Time-NLP）更宽（量词时段如"明早""下个月 5 号""3 天后"、年份、星期与相对时间组合等）。Time-NLP 为开源项目，可合法参考/引入或按相同原理自写。

**可独立实现的原理**：保留 `parseR9Nlp` 现有接口与"建议 chips + 不写库"，扩展规则：相对偏移（N 天后/下周/下个月/年底）、具体年月日（2026年12月20日、12/20）、中文数字小时与分钟、时段词与时刻的组合、重复提示词（"每天""每周一"→ 建议 `RecurrenceSpec`）；单元测试表驱动覆盖；歧义时给多个候选而非猜测。

**收益 / 成本**：B 级；成本低（纯 Dart 函数 + 测试）。

### T14 桌面小组件的窗口管理与防陈旧读取（B）[A]

**实现机制（Windows `background.js` 约 1536500–1698800 + 渲染进程）**：widget 状态管理器 `Ye`（create/get/update/delete，字段 `position/size/selectedMenu/menu/currentDate/currentSelection`，变更广播 `widget-state-changed`）；列表小组件最多 3 个（`id=todo-widget-N`），默认 360×400，`alwaysOnTop` 恢复，仅在已登录（localStorage `user`）时恢复，`dom-ready` 后 `restore-widget-state`；托盘菜单（添加日历小组件/添加列表小组件/打开 Todo清单/退出）；编辑窗口"热实例"60 秒空闲超时销毁、失焦 200ms 隐藏（菜单/日期选择器打开时不隐藏）；`show-date-picker` 瞬态窗口及焦点归还；widget 动作桥 `widget-todo-action`（`requestId` + 5 秒超时，重复自定义 35 秒 + 取消）；**数据读取配方令牌**：渲染 `createWidgetTodoQueryRecipe(type, settings, prevToken)` → 主进程 `getWidgetDataSnapshot(request)` → 比对数据库 epoch → 渲染 `validateWidgetTodoQueryRecipe(token, {epoch, revision})`，失配重试最多 3 次（防止主窗口 DB epoch 切换后 widget 读到旧数据）；添加/更新/删除路由回主窗口 store（`update-todo-in-main-store`、`delete-todo-from-main-store`、`add-todo-from-widget`）；同步触发 `window.vuexStore.dispatch('todo/syncTodos', {waitForCompletion:true})`；`get-categories/get-settings` 通过 `executeJavaScript` 读主窗口 Vuex。

**解决的真实问题**：多窗口、热更新、数据一致性、桌面置顶与位置记忆。

**DaySpark 现状**：`home_widget_service.dart`：`widget_snapshot` v5，上限 `_actionCap 30 / _todosTodayCap 30 / inbox 30 / all 50 / _monthItemsCap 8`，Android provider 名称、Apple widget kinds、深链携带 `occurrenceId`、主题取自用户强调色；`widget_command.dart`：v1 命令 `{commandId, action, target('todo'|'taskInstance'), todoId, todoSyncId?, occurrenceId?, sourceAllocationId?, at}` 存 `widget_command_<commandId>`，`CommandExecutionResult{success, alreadyApplied, terminalInvalid, retryable}`，语义幂等 + fail-closed 校验，App 启动/前台 drain。`docs/WIDGETS.md` 声明 widget 不直接读写 SQLite。

**是否真的更好**：两端各有强项。Todo清单的桌面"多实例 + 位置/尺寸/置顶/托盘/瞬态窗口"体验成熟；DaySpark 的命令幂等与 fail-closed 更严谨（Todo清单的 widget action 是即时 RPC，超时 5 秒，没有持久命令队列，主窗口不在线时依赖主进程转发）。若 DaySpark 做桌面端，建议吸收"窗口状态管理 + 系统托盘 + 托盘快速添加"而保留命令协议。

**可独立实现的原理**：桌面端（若支持）使用 Flutter desktop 多窗口/托盘方案（评估 `window_manager`/`tray_manager` 或等价维护中插件），持久化各 widget 实例 `{id, type, position, size, alwaysOnTop, selectedMenu}` 到本地设置并广播变更；数据仍走现有快照 + 命令队列（无需额外令牌协议，因为命令先落盘、App 处理时读取最新快照）。

**收益 / 成本**：B 级（仅桌面端）；成本中。

### T15 "重复组只删未完成"与"重复组置顶/置底"（B）[A]

**实现机制**：`deleteRepeatTasks(..., z10)` 中 `z10=true` 走 `queryRepeatTasks(userId, repeatId, false)`（只取未完成行）软删；`upOrDownRepeatTask` 将同组所有行移到最顶/最底（用 `e0.S/e0.T` 与 `saveTaskSort` 归一化）。

**解决的真实问题**：用户想结束这个习惯但保留已完成记录；想让某系列在列表中显眼/不显眼。

**DaySpark 现状**：重复任务为虚拟展开，删除整个系列即删 Todo（`deletedAt` 软删，未来实例自然消失）；没有"保留已完成历史、仅停止未来"的选项（若要保留历史，可只改 `UNTIL=今天` 即系列结束）。

**可独立实现的原理**：删除系列对话框选项："结束系列（保留历史）"→ 把 `UNTIL` 设为最后一次已完成的 occurrence 日期（或今天前一瞬）；"删除整个系列"→ 现有软删；"仅删除本次"→ EXDATE。系列置顶/置底= 单行 `sortOrder` 修改（无需批量）。

**收益 / 成本**：B 级；成本低。

---

## 三、DaySpark 已确认的业务缺陷与认知盲点

> 说明："确认"指在 DaySpark 当前 HEAD 源码/文档中以静态分析确认的事实；"未发现"指在 `lib/`、`docs/`、`l10n` 等相关位置的检索与阅读中未找到，并已注明检索范围。未修改任何 DaySpark 代码。

### D1 [S] 重复规则无法表达中国本地化规则（能力缺失）

- **事实**：`packages/dayspark_recurrence/lib/src/rrule_validator.dart`：允许的部件集合 `{FREQ, INTERVAL, BYDAY, BYMONTHDAY, COUNT, UNTIL}`；`RecurrenceRuleErrorKind.unsupported` 拒绝 `BYSETPOS/BYMONTH/WKST` 及未知部件。`model.dart`：`RecurrenceSpec{anchor, timeZone, rule}`，`RecurrenceValueType{date,dateTime}`。`engine.dart`：`RecurrenceEngine.expand` 仅消费 `ValidatedRRule`。
- **影响**：无法创建"每个法定工作日""每年农历生日""每月第 N 个周 X 跳过周末""艾宾浩斯复习"等规则；用户只能退化为"每天/每周"并在节假日手动跳过；竞品可直接选。这是**产品竞争力**与**核心业务正确性**（工作日任务在节假日误提醒）双重影响。
- **判级**：S。
- **建议**：见 §9 P0-1；以"自有 RecurrenceKind + 纯函数展开"实现（§2 T1）。

### D2 [S/A，取决于桌面交付目标] 桌面端提醒完全不可达

- **事实**：`lib/infrastructure/platform/notification_service.dart:527` `bool get supportsScheduling => !kIsWeb && (isAndroid || isIOS || isMacOS);`；440–472 行 `notificationPermission()` 在 Windows/Linux/Web 返回 `R9NotificationPermission.unsupported`；499/535/553/573 行 `scheduleNotification / snooze / cancel / pendingNotifications` 均以 `if (!supportsScheduling) return;` 直接返回。即桌面端**没有任何本地通知/提醒投递**，且无用户可见提示。
- **影响**：若 DaySpark 发布 Windows/Linux 桌面版，所有带提醒的任务/事件在桌面端"到点无任何反应"；若不做桌面版，仍应避免静默 no-op（至少 UI 明示不支持并降级为应用内到期提示）。
- **判级**：S（有桌面目标）；否则 A（需明示降级）。
- **建议**：§7 L3 选型 + §9 P0-2（若桌面为目标）/P2-1（否则明示）。

### D3 [A] 重复实例与系列的"可感知语义"不完整

- **事实**：`docs`/`lib` 中已确认：单次完成需 `occurrenceId`（`todo_writer.dart` `setCompletion`）、编辑重复任务需传 `recurrenceSpec`（系列级）、存在 `EXDATE` 仅用于 Events 表（`Events(+exdates)`）而非 Todos；未发现"本次/本次及后续/整个系列"编辑范围、系列"即将结束/剩余次数"提示与续建、列表按系列截断、删除时"仅结束未来保留历史"。`todo_occurrence.dart` `resolveTodoOccurrence` 有 ±2/3 天窗口重算与 `isOccurrenceStillValidForSeries`（保证实例有效性，好设计）。
- **影响**：用户想改一次重复任务的某天时间时只能改整体系列；长系列在"最近"列表中刷屏（每个实例都出现）；系列结束后没有提示导致"习惯突然消失"。
- **判级**：A。
- **建议**：§2 T2/T15 + §9 P1-3。

### D4 [A] 统计、复盘、完成率、热力、周报缺失

- **事实**：对 `lib/` 全量 grep 统计/完成率/热力/周报/复盘/statistic/heatmap 及 `lib/l10n/app_localizations_zh.dart`、`r9_*.dart` 均无相关词条与页面；计划文档 `docs/superpowers/plans/2026-09-22-master-refactor-plan.md` 写明排除 番茄钟/复盘。
- **影响**：缺少"我做得怎么样"的正反馈与回顾闭环；用户无法看到完成趋势、无法发现长期拖延；Todo清单的服务端报表 + 本地 SQL 聚合是明确的留存设计。
- **判级**：A。
- **建议**：本地聚合（`completedAt`、`TaskInstanceStates.completedAt`、`createdAt/updatedAt`、`priority`/工作量）→ 周/月趋势、完成率、热力图、连续完成天数、按日历/标签分布、昨日/上周总结；不依赖服务端。§4 L2、§9 P1-4。

### D5 [A] 无"工作量 / 预计时长"维度

- **事实**：`todos_table.dart` 字段：`id, calendarId, summary, dueDate, dueHasTime, completionReversibleUntil, startDate, priority, status, description, rrule, recurrenceAnchorSource/ValueType/AnchorValue/TimeZone/Rule, recurrenceLegacyState, recurrenceEvidence, recurrenceRevision, completedAt, percentComplete, createdAt, updatedAt, deletedAt, sortOrder, parentId, syncId, icsUid, serverRev`。无 effort/duration/workload。`ai_scheduler_service.dart` 固定 `slotDuration 1h、startHour 9、endHour 18、maxSlots 10`。
- **影响**：排序与统计无法反映任务轻重；AI 排程无法按任务实际耗时占用时间；用户无法形成"今日负荷≈6 小时"的心智。
- **判级**：A。
- **建议**：§2 T5 + §9 P1-5。

### D6 [A] 无"昨日未完成 → 今日"结转引导

- **事实**：`todo_occurrence.dart` 仅提供 `isMissedWithin30Days(DateTime actionDate)` / `isEarlierMissed` / 过去 30 天分页；全库未发现 `moveYesterday`/rollover/顺延 类写入或提示（grep `rollover|moveYesterday|顺延|结转` 无匹配；唯一相近的是 AI `taskBreakdown/拆分`）。重复任务的"错过实例"不能一键补做或平移。
- **影响**：待办最高频场景（昨天没做完）需要用户手动逐条改日期；重复任务的过期实例堆积在过去日期，用户只能完成（记为过去完成）或忽略。
- **判级**：A。
- **建议**：§2 T3 + §9 P1-2。

### D7 [A] 无系统日历（设备日历）读取叠加与可选镜像

- **事实**：`pubspec.yaml` 含 `kalender ^0.17.0`，但 `lib/` 中未 grep 到 `package:kalender` 引用；`lib/domain/services/` 只有 `ics_service.dart`（ICS 导入导出）与 `ical` 目录；`ai_scheduler_service.dart` 的忙闲仅来自本地 Events + TaskAllocations。
- **影响**：用户真实会议/日程在系统日历（Outlook/Google/企业 Exchange/国产手机日历）里，DaySpark 看不到，导致 AI 排程在用户已有会议的时间段仍然推荐"空闲时段"，日程视图也不完整。
- **判级**：A（读）；写镜像 B/C。
- **建议**：§2 T11 + §9 P1-7。

### D8 [B] 子任务"拆分结转"交互缺失

- **事实**：子任务为一等 `Todos` 行（`todos_dao.dart` `watchSubtasks`；`todo_writer.dart` `setParent`）；`l10n` 只有 AI 分解字符串（`taskBreakdown/breakdownFailed`）；未发现把未完成子任务迁移到新任务/新日期的操作。`setParent` 与 `updateTodo` 已具备实现该交互的全部原语。
- **影响**：做了一半的任务无法"把剩下的事带到明天"；用户要么手动逐个改子任务日期，要么重建任务。
- **判级**：B。
- **建议**：§2 T6 + §9 P2-2。

### D9 [B] 回收站无保留期与自动清理

- **事实**：`todos_table.dart` 有 `deletedAt`；`todo_writer.dart` 有 `emptyTrash` 相关硬删除路径与 outbox 捕获；`todos_dao.dart` 未发现按 `deletedAt` 截止的自动清理。
- **影响**：回收站与 `SyncOutbox`、`TaskInstanceStates`、`TaskAllocations` 会随时间膨胀；用户也缺少"已删除会在 N 天后清除"的明确预期。
- **判级**：B。
- **建议**：§2 T8 + §9 P2-3。

### D10 [B] 视图窗口/过期回看/每系列展示数缺少可配置性

- **事实**：`todo_occurrence.dart:165-191` 固定"过去 30 自然日 + 未来 90 天"、每页 30 天、max 100；`isMissedWithin30Days` 30 天；`reminder_planner.dart` 窗口表 `[7,30,180,730,3650,18250]` 天、`maxOccurrences: 200`、`kMaxSeriesSlotsPerReminder` 上限（均为源码常量）。
- **影响**：用户无法选择"过期不显示"或"只看 7 天内即将到来"；每条提醒规则最多 16 个系列槽位（`kMaxSeriesSlotsPerReminder = 16`），即每日重复提醒最多预排约 16 天，之后的实例依赖应用再次前台/同步/重启时重算——若用户长期不打开应用则第 17 天起的提醒不存在；规划器本身是公平的"每个提醒先分最早一个再按最早优先填满预算"，但被截断/未重算时用户无感知，需要"提醒已排到 X 日"之类的可见提示与"重算触发点"核查。
- **判级**：B。
- **建议**：参数化为用户设置并在 UI 展示"提醒已排到 X 日"；§2 T7。

### D11 [A，风险确认] 移动端提醒/闹钟真机行为未验证

- **事实**：`ROADMAP` 自述：Android/iOS 真机通知投递、精确闹钟、重启恢复、通知动作尚未验证，目前仅 macOS 真机插件验证；计划文档提到删除 workmanager 后台同步、客户端内 MCP。`notification_service.dart` 已具备较完整逻辑（时区刷新 G08、冷启动点击、后台 isolate、动作登记、贪心/贪睡槽位），但静态阅读不能替代真机验证。
- **影响**：若真机投递失败（厂商省电策略、权限拒绝、重启后 alarm 丢失、精确闹钟受限），用户会漏提醒；DaySpark 没有 Todo清单 Android 那种"借系统日历兜底"的机制。
- **判级**：A（验证任务）；若验证失败则升级为 S。
- **建议**：§9 P1-6：建立真机验收清单（重启、杀进程、低电量模式、权限拒绝、时区变更、跨夏令时、动作按钮、通知权限被撤回、通知渠道被关闭）并在失败时增加应用内"提醒自检"。

### D12 [B] 中文时间输入覆盖面有限

- **事实**：`r9_nlp.dart` 正则词表见 §2 T13；无"下个月/年底/N 天后/具体年月日/时间段/重复词"等；仅作为 composer 与 AI 提案的建议 chips。
- **影响**：输入体验弱于 Todo清单（Time-NLP）；但错误率低、结果可控。
- **判级**：B。
- **建议**：§2 T13。

### D13 [B] 批量导入缺少"可恢复检查点"与表格互操作

- **事实**：`backup_service.dart` 为整包 ZIP 校验→确认→单事务恢复（设计良好）；未发现 xlsx/CSV 导入或分批判导入进度持久化。
- **影响**：从 Excel 或其它待办应用迁移的用户门槛高；大批量导入（若未来支持）中断需重来。
- **判级**：B（xlsx）/ 设计备选。
- **建议**：§2 T9。

### D14 [C] 业务规则/文档中可进一步澄清的点（不算缺陷，但建议补测试）

- **事实与建议**：
  - `calendarReminderAdd` 类"系统日历镜像"DaySpark 无——不是缺陷（DaySpark 已有自有提醒通道）；但若 Android 真机提醒失败，应把"可选系统日历镜像"作为兜底方案评估（§7 L10）。
  - `rrule` 包在 `engine.dart` 中以 wall-clock 字段喂入再自行 `_resolveLocalDateTime`（DST 处理）——这是正确的规避方式，但需要为"春季跳变 02:30 / 秋季重复 01:30 / 时区中途变更 / 无效 IANA 时区"补齐测试（§8 R-16..R-20）。
  - `recurrenceLegacyState=='knownZoned'` 之前的旧规则要 `requiresLegacyConfirmation`——已有迁移保护，建议测试覆盖 `recurrenceLegacyState` 各枚举值与 `confirmLegacyRecurrence` 的幂等。
  - `server/lib/src/sync/lww.dart` 墓碑裁决以秒级 `server_ts` 比较，平局用 `opId` 字典序——需要测试"同秒删除 vs 更新"与"opId 相等"（不应发生但应防御）。

---

## 四、DaySpark 缺失的高价值功能（按价值排序）

| 编号 | 功能 | 分级 | 为什么有价值（来自 Todo清单的证据） | 与 DaySpark 架构契合度 |
|---|---|---|---|---|
| L1 | **专注计时 / 番茄钟（含任务关联、休息节奏、统计）** | A | Todo清单 `Tomato` 实体（含 `taskId/taskContent`）、`FloatingTomatoService`、`TomatoFocusWidget`、15 个白噪音、`getReportTomato`；DaySpark 明确 P5+ 排除。MVP 不需要悬浮窗/白噪音也能成立 | 高：本地表 + outbox + 通知通道 + `TaskAllocations` 已有，可复用 |
| L2 | **统计与复盘（完成趋势、完成率、热力图、连续天数、周报/昨日总结、工作量求和）** | A | Todo清单服务端报表 DTO（`ReportModelStatistics/Heatmap/BarChart/LineChart/PieChart/RadarChart/ImageText`）+ 本地 SQL 聚合（`queryTaskNumPerDay` 等）+ MPAndroidChart；DaySpark 无 | 高：local-first 数据齐全，纯本地 SQL 聚合即可 |
| L3 | **中国本地化重复（法定工作日/调休、农历、跳过节假日/周末、艾宾浩斯）** | S（竞争力） | Todo清单 10 预设 + `RepeatRule` 规则；§2 T1 | 高：扩展 `dayspark_recurrence` |
| L4 | **设备日历只读叠加 + 忙闲接入** | A | Todo清单 `getSystemCalendar` + 虚拟 Task + 日历颜色 + 账号开关；§2 T11 | 高：Android/iOS 原生通道 + 现有 `Events`/`computeBusyIntervals` |
| L5 | **昨日未完成顺延引导** | A | Todo清单 `moveYesterdayUnComTaskToToday` + `modalTodoReminderYesterday`；§2 T3 | 高：纯写入器函数 + 提示条 |
| L6 | **桌面小组件（多实例、位置/尺寸记忆、置顶、托盘快速添加）** | B（仅桌面端） | Todo清单 Windows 最多 3 列表 + 日历小组件、`alwaysOnTop`、托盘菜单；§2 T14 | 中：需桌面插件 |
| L7 | **子任务拆分结转** | B | Todo清单 `splitTask`；§2 T6 | 高：复用 `setParent`/`updateTodo` |
| L8 | **回收站保留期与自动清理** | B | Todo清单 7 天 + 200 条限制；§2 T8 | 高：复用 `emptyTrash` 路径 |
| L9 | **更强的中文自然语言解析（Time-NLP 级）** | B | Todo清单 `TimeNormalizer` + `TimeExp.m`；§2 T13 | 高：纯 Dart 规则 |
| L10 | **Excel/CSV 导入导出** | B | Todo清单 VIP xlsx 导入导出 + 检查点；§2 T9 | 中：新依赖 + 映射层 |
| L11 | **可选：任务提醒镜像到系统日历（兜底）** | C（默认不需要） | Todo清单 Android 用系统日历当闹钟；DaySpark 已有通知/闹钟通道，仅在真机验证失败时评估 | 中 |
| L12 | **其它 Todo清单 功能但建议不做**：倒数日、便签/社区、邀请/抽奖、学校/习惯互换、可穿戴手表同步（华为/小米/荣耀）、语音输入（讯飞）、指纹锁、白噪音独立库、会员体系 | C | Todo清单 Android 有对应代码/模型，但属于不同产品定位、重型且与 DaySpark 核心无关 | 低 |

---

## 五、DaySpark 已经优于 Todo清单的设计（必须保留）

> 每条给出 Todo清单 对照事实，避免"向 Todo清单 对齐"时破坏 DaySpark 的优势。

### W1 重复引擎：虚拟展开 + RFC5545 校验 + 时区/DST + 显式失败 vs 创建时物化

- **DaySpark**：`ValidatedRRule.parse` 严格校验（长度 ≤512、拒绝 `RRULE:` 前缀、重复部件、不支持的部件、COUNT 上限 10000、COUNT 与 UNTIL 互斥、BYDAY 序数仅限 MONTHLY/YEARLY、BYMONTHDAY 不得为 0 且不能与 WEEKLY 同用）；`RecurrenceEngine.expand(spec, window)` 支持 `LocalDateWindow`/`InstantWindow`，`maximumCalendarPeriodsToScan = 100000` 守卫，`_resolveLocalDateTime` 做本地时间→时区解析，`OccurrenceId.forNominal(nominal, tz)` 保证稳定身份；超过上限或无法展开抛 `RecurrenceExpansionException` 而不是静默截断；`RecurrenceSpec` 携带 IANA `timeZone`。
- **Todo清单**：`AnonymousClass25.run()` 创建时一次性物化 `count` 条 Task（最坏每天 366/每年 30，艾宾浩斯 30 条，Windows 自定义天 max 366）；使用 `java.util.Calendar`/`SimpleDateFormat`/本地时区，无时区/DST 模型；无 ISO 时区；`freq=5` 用当前月判断回绕（§1.1 F12）；自定义模式 400 次迭代上限可能静默少于 count；系列只能有限，结束需手动续建；没有"本次/后续"编辑；组编辑会改写历史行。
- **结论**：DaySpark 保留虚拟展开；本地化规则作为**额外 kind 的纯函数**接入，**绝不引入物化**。

### W2 提醒：纯函数规划器 + 预算公平 + 稳定槽位 + 独立贪睡槽位

- **DaySpark**：`ReminderPlanner.plan({todos, events, reminders, instanceStates, now, budget, strings})` 纯函数（无 IO，可单测）；候选身份 `reminderId + occurrenceId`；参考时间 `todo.dueDate`，偏移规则 `reference − offset`（`offsetSeconds` 优先，否则 `reference − triggerTime`）；重复窗口 `[7,30,180,730,3650,18250]` 天、`maxOccurrences 200`、`kMaxSeriesSlotsPerReminder` 上限；`_select` 公平策略"每个提醒先拿最早一个槽位，再按最早优先填满预算"；稳定槽位 `id = reminderId * 17 + rank`（`kMaxSeriesSlotsPerReminder = 16`、`kReminderSlotStride = 17`、`kMaxReminderId` 防 32 位溢出，`notification_gateway.dart:240-275`）与 `NotificationPayload{parentType, parentId, reminderId, occurrenceId, kind, fireAt}`；平台预算 `platformNotificationBudget()`（Android 128 / iOS·macOS 56）；`isSnoozeStillValid`；贪睡用独立 `snoozeSlotId`（`+16`），父/实例完成后失效；`ReminderReconciler` 与平台 pending 集比对收敛；事件提醒用 `rrule` 库 + 墙上时钟字段 + `exdates` + `_isBoundedRule`；不支持/旧版规则回退锚点 `triggerTime`；精确闹钟权限不可用时自动降级为 inexact。
- **Todo清单**：Windows 渲染进程 `node-schedule` 每任务一个内存 Job，启动时全量重建，无补发、无贪睡、无持久化触发记录、依赖渲染进程存活；Android 把提醒镜像为本地日历事件（5 分钟提前、2 次 200ms 重试、"校正/清空"手动修复）。无纯函数规划/单元测试友好的设计。
- **已知待改进（DaySpark 自身）**：详见 §3 D10（窗口/上限可配置与"提醒即将耗尽"提示）与 G02（`_todoOccurrenceDue` due-anchored 与 start-anchored 的差值处理，见 §8 M-5）。

### W3 闹钟服务：抽象后端 + 串行开关 + 幂等收敛

- **DaySpark** `alarm_service.dart`：`AlarmBackend` 抽象；`_known` 由冷启动恢复；`_toggleTail` 串行化 OFF/ON 顺序避免竞态；`setEnabled` 持久化 `system_alarm_enabled`；`scheduleAlarm/cancelAlarm` ID 规则 `+500000`（事件）`+600000`（待办）；`reconcile(List<AlarmRequest>)` 幂等收敛（停多余项、兼容旧 ID 方案、同刻跳过）；注释记录 `stopAll` 在 12 个闹钟下耗时 190–335 ms 的性能观察。
- **Todo清单**：Android 无 AlarmManager/WorkManager/BOOT_COMPLETED；Windows 无闹钟概念。
- **结论**：保留。

### W4 同步：字段级 LWW + 乐观并发 + 能力门控 + SSE 游标 + outbox 收敛跳过

- **DaySpark**：`server/lib/src/sync/lww.dart`：字段级 upsert（入站 op 设置字段胜出，到达顺序即服务端顺序，不依赖每字段时间戳）；`baseRev` 相等走同一合并路径；删除 vs upsert 墓碑比较 `server_ts` 与 op 服务端接收时间（秒级），平局以入站 `opId` 字典序 `>` `record.last_op_id` 决胜（`decideTombstoneVsUpsert`、`mergeFields`）；`sync_engine.dart`：串行轮次、drain outbox→push→adopt watermark→pull until `!hasMore`、退避 1s→60s、合并触发、`SyncStatus/SyncFailure` 分类（401/403 → authRequired）、未登录 no-op、`syncOutbox` 表变更 50ms 防抖触发、`adoptServerHead` 在 SSE 重连后回卷游标、`_baselineSweep`（`syncId` 为空则入队）、能力协商（`taskAllocationV1/todoRecurrenceV1/taskInstanceStateV1/reminderTagAttachmentV1/calendarV1`）、能力回填从 `roundCursor=0` + `_calendarEntitySweep`、`_buildOps` 与快照 diff 跳过已收敛字段、push 结果在 `RecordScope` 应用（applied/duplicate → `_applyRemote`；conflict → 服务端赢并覆盖本地、丢弃快照 op；rejected → 丢弃并记 `lastRejected`；piggyback records）、`cursorStore`、轮次提交后写能力状态；`sync_applier.dart` 按 `RecordType` 分发、`FormatException` 跳过、`_applyCalendar` 删除后重挂、同名日历预同步归并、唯一默认日历修复 `_repairDefaultCalendar`。`sync_outbox.dart` 的 `captureDeletes`/`_collapse`/`_ensureSyncId`。
- **Todo清单（仅客户端可见）**：Android 整秒比较本地 `updateLocalTime/1000` 与服务器 `syncTime/1000`，旧则整行覆盖；`anchor` 兼作版本与队列序号；Windows 版本差量 `fetchTodos({version:r, isFirst})` + `mergeOffsetTodos` 以客户端时钟窗口 `startTime` 判定覆盖；`pushNoSyncTodos` 的 expected-fields ack 是亮点但依赖整行字段相等；无字段级合并、无能力协商、无墓碑平局规则可见。
- **结论**：保留 DaySpark 方案；仅吸收 T10 的检查点/游客迁移思路（需先核查 DaySpark 是否已有等价物）。

### W5 数据模型：类型化列 + 一对多表 vs 通用备用列 + JSON 字符串

- **DaySpark**：`Todos` 具名类型化列（`priority、status、rrule、recurrence*、completedAt、percentComplete、sortOrder、parentId、syncId、icsUid、serverRev`）；子任务为一等 `Todos` 行；标签为 `Tags/EventTags/TodoTags` 关联表；附件 `Attachments` 表；提醒 `Reminders(+offsetSeconds)` 独立表（一条任务可多提醒）；`TaskAllocations`/`TaskInstanceStates`（`syncId` 唯一，`(todoSyncId, occurrenceId)` 唯一）为独立同步实体。
- **Todo清单**：`todos` 表用 `standby_str1..4/standby_int1` 通用备用列承载 `repeatId`、子任务 JSON、分类 id、附件 JSON 等；Android 子任务为 `standbyStr2` 的 JSON 字符串，Windows 为 `- [ ]text[end]` 文本；标签用任务内容内 `#` 子串 + `LIKE '%#%'` / 正则提取（`TaskDao_Impl.getTaskIdsForTag`、`getAllLabelsWithEarliestTime`）；搜索用 `searchTaskByLike` 拼接 LIKE；一个任务一个 `reminder_time`。
- **结论**：保留 DaySpark 模型；不引入通用 JSON 备用列。

### W6 备份/恢复：校验→摘要→确认→事务合并 + `syncId` 关系重映射

- **DaySpark** `backup_service.dart`：ZIP = `db.json` + `attachments/<key>`；`exportData/exportZip/inspect/inspectZip/restoreZip/restoreFromJson/restoreData`；恢复单事务、优先按稳定 `syncId` 匹配行、无 `syncId` 的行不按数字 id 合并、id 映射重排关系（calendar、todo/event、parent-child、tag、reminder、attachment、allocation、instanceState）；`BackupSummary` 列出 allocations/instanceStates 是否存在。
- **Todo清单**：xlsx 导入导出（带 VIP 门槛与检查点）仅覆盖任务字段，不覆盖附件/番茄/统计原始记录；恢复备份能力在客户端未见到等价设计。
- **结论**：保留 ZIP 备份设计（对大多数人更有保真度）；xlsx 仅作补充而不是替代。

### W7 主数据完整性：occurrenceId 身份 + 稀疏实例状态 + 完成撤销窗口

- **DaySpark**：`OccurrenceId.forNominal(nominal, tz)`；`TaskInstanceStates` 仅存已操作实例（稀疏），未操作实例不落库；`todo_writer.dart` 对重复任务完成要求 `occurrenceId`；非重复任务完成会释放后续 `TaskAllocations` 并设 `completionReversibleUntil = now + 5s`（`completionUndoWindow = Duration(seconds: 5)`，264 行），仅显式撤销才按 completion 身份恢复被释放的分配；`applyRemote` 写入后会因完成/恢复重新解析分配并触发提醒平移（`ReminderWriter.shiftForReferenceChange`）。
- **Todo清单**：实例=物化行，完成即改行；无"完成撤销窗口"概念（可无限反勾，但重复组编辑会重置子任务完成态）；无"完成后释放未来分配"语义。

### W8 Widget 命令幂等协议 vs 即时 RPC

- **DaySpark** `widget_command.dart`：命令先持久化（`widget_command_<commandId>`）再执行，语义幂等（`alreadyApplied`）、fail-closed 校验（`terminalInvalid`）、可重试（`retryable`）；App 启动/前台 drain；快照带版本（v5）并保留旧版本兼容。
- **Todo清单**：widget 动作经 `widget-todo-action` 即时 RPC（5 秒超时，重复自定义 35 秒，超时取消；主窗口不在线时由主进程尝试转发）；数据读取用"配方令牌 + epoch/revision 校验 + 最多 3 次重试"防陈旧。两者都解决了陈旧/丢失问题，但 DaySpark 的持久队列在 App 被挂起时更可靠。

### W9 附件与 AI 排程的确定性分离

- **DaySpark**：`ai_scheduler_service.dart` 先 `computeBusyIntervals`（合并展开后的 Events 与活跃 `TaskAllocations`）再 `computeFreeSlots(rangeStart, rangeEnd, busy, slotDuration 1h, startHour 9, endHour 18, maxSlots 10)` 确定性算空闲；AI 仅排序/可选建议。NLP 只在 composer 产生建议 chips，不写库。
- **Todo清单**：AI 能力为服务端接口（`http.ai.model.AiEnhanceParam/AiSubtaskParam/AiDatetimeParam/AiInsightParam/AiUsage`，配额接口 `todoList/ai/quotaList`，页面 `ActivityAiUsage/VipSmartActivity`），客户端如何呈现/是否直接写入未逐一确认[仅读模型与接口名]；有本地 Time-NLP 词法解析。
- **结论**：保留"确定性计算 + AI 只建议 + 用户确认"的架构，并把这一原则扩展到番茄/统计/AI 日期解析。

### W10 ICS / iCalendar 互操作与 exdates

- **DaySpark**：`enough_icalendar 0.17`、`ics_service.dart`、Events 有 `exdates` 表、`icsUid` 字段、`FormatException` 跳过坏记录。
- **Todo清单**：Android 有日历读写（CalendarContract）但未发现 ICS 导入导出（有 JXL Excel、Qiniu 附件）；Windows xlsx。
- **结论**：保留 ICS；如需与其他日历互通这是正确基础。

### W11 数据迁移的防御式写法

- **DaySpark** `app_database.dart`：schemaVersion 20，`_addColumnIfMissing` 先查 `PRAGMA table_info` 再 `ALTER TABLE`，迁移 3→20 逐步幂等；`_markFirstCalendarDefault`。
- **Todo清单** Android：Room `AppDatabase` v3，迁移 1→2、2→3 合理但简单；Windows 用 `CREATE TABLE IF NOT EXISTS`。
- **结论**：保留。

### W12 搜索相关性、标签/日历分层与优先级

- **DaySpark**：`search_relevance.dart`、`searchCandidates`、标签关联表、Prioriy 字段、`Calendars` 多日历（唯一默认日历修复）。
- **Todo清单**：`searchTaskByLike` 为 LIKE 匹配 + 时间范围过滤；标签内嵌在标题 `#标签`；分类 id 在 `standby_int1`；无优先级字段（优先级由排序/工作量/置顶代理）。
- **结论**：保留。

### W13 服务端与共享契约包

- **DaySpark**：`server/`（Dart 同步 + MCP）与 `packages/dayspark_contracts` 共享契约，能力协商版本化。
- **Todo清单**：客户端请求模型（`ServerTask/SyncResult/SyncRequest` 等）可读，但服务端是闭源 Java 服务（接口 `/todoList/*`，Android 101 个、Windows 52 个），本报告不对其服务质量做任何结论。
- **结论**：保留。

### W14 提醒/时区刷新与冷启动恢复

- **DaySpark**：`refreshLocalTimeZone`（G08）在应用恢复/时区变化时重读设备时区、`ensureTimeZoneInitialized`、`getNotificationAppLaunchDetails` 处理冷启动点击、headless `notificationTapBackground` 在后台处理动作与贪睡时读 DB。
- **Todo清单**：Windows 未发现时区刷新后重建提醒的逻辑（`vl` 仅在启动/修改时重建）；Android 时区变化由系统日历事件自然处理（但提醒提前量按事件的绝对时间）。
- **结论**：保留，并补真机测试。

---

## 六、不值得借鉴的实现与技术债

| 编号 | Todo清单做法 | 问题 | DaySpark 应怎样做 |
|---|---|---|---|
| N1 | **Android 重复任务创建时物化 N 条实体行**（`AnonymousClass25.run()`，最坏 366 条/系列） | 数据膨胀；每条独立同步（`status='add'` 逐条推送）；组编辑/删除依赖全表扫描 `standbyStr1`；修改历史行；无"本次/后续"；系列耗尽无提示；计数语义混乱（freq=1 的 count 是"周数"、freq=2 是"条数"、freq=6 是"扫描天数"） | 保持虚拟展开 + 稀疏 `TaskInstanceStates`；新规则也用纯函数展开；统一 "count 表示生成实例数"（法定工作日另设 `lookaheadDays` 语义并在 UI 明示） |
| N2 | `java.util.Calendar`/`SimpleDateFormat` + 本地时区手写日期算术；`freq=5` 用 `Calendar.getInstance().get(2)` 判断回绕；`freq=3` 农历按 `Lunar.addYear(1)` 连续换算 | 无时区/DST 语义；已确认缺陷（起始月≠当前月时 `freq=5` 误减 7 天）；跨时区/旅行场景行为不确定；农历小月三十边界未显式处理 | 用 `timezone` + `LocalDate/LocalDateTime` + 现有 `_resolveLocalDateTime`；农历用 `lunar` 包并显式定义"缺日"策略；测试覆盖 §8 |
| N3 | 通用备用列 `standby_str1..4 / standby_int1`，子任务 JSON 字符串（Android）与 `- [ ]text[end]`（Windows），标签 `#tag` 内嵌 + `LIKE` 搜索 | 无类型约束、无外键、无法按子任务/标签建索引、跨端格式不兼容（Android JSON vs Windows 文本）、`standbyStr5/Int5` 被系统日历虚拟事件复用造成语义混用 | 保持类型化表与关联表 |
| N4 | Windows 提醒：渲染进程 `node-schedule` 内存 Job，启动时全量重建 | 错过即丢（无补发）；无贪睡；无触发状态持久化；渲染进程崩溃/被挂起即失效；依赖 `backgroundThrottling:false` | 保持 `ReminderPlanner + AlarmService + 平台调度`；补"提醒自检" |
| N5 | Android 把任务提醒镜像到本地日历 `Todo.List`，并配"校正/清空"手动修复 | 双份数据必然漂移，需要重试、校正、清空三个额外的修复路径；污染系统日历账户列表；提前量固定 5 分钟（按任务粒度无法不同）；任务删除/完成/取消的每次变更都要联动日历且没有事务性 | 自有通知/闹钟通道为主；若未来做镜像，必须默认关闭、可一键核对/重建、且只作为兜底 |
| N6 | 客户端同步：Android 秒级 `updateLocalTime/1000` vs `syncTime/1000` 整行覆盖；Windows `mergeOffsetTodos` 用客户端请求前后的时钟窗口判覆盖 | 依赖客户端时钟且解析度低（同秒冲突不确定）；无字段级合并（两台设备各改不同字段会互覆盖）；"服务端重置"仅靠 `r<0` 告警 | 保持字段级 LWW + `baseRev` + 服务端 `server_ts` |
| N7 | 服务端下发报表 DTO（`ReportModel*` 带 `layoutId/backColor/jumpUrl/ChartPoint` 等 UI 字段） | 把客户端呈现与业务计算耦合到服务端 JSON，离线不可用，改版成本高，无法本地验证 | 本地聚合计算，图表只依赖本地数据模型 |
| N8 | 监听器式 `Handler`/`Executor`/匿名内部类混合的 `TaskDBManager`（2,597 行 + 25+ 匿名类），R8 混淆致 `RepeatLocalUtil` 主类丢失、`AnonymousClass25.run()` 默认反编译失败 | 可维护性差（对逆向也是障碍）；单类职责过重 | 不模仿；DaySpark 已有分层 writer/engine |
| N9 | Windows 主进程 `background.js` 1.78 MB 单文件 + 渲染进程 Vue 2.7 + React 18 双运行时桥接（4 个 1–2 MB 的 chunk） | 包体/维护/启动成本 | 不模仿 |
| N10 | xlsx 作为导入载体用 `[end]` 哨兵编码子任务、`99` 作月末哨兵、`snowAssess=-1` 作虚拟事件哨兵 | 魔法值易冲突（工作量合法值为负？月末日 99 与用户输入 99 日校验？） | 新字段用显式类型/枚举，哨兵只存在于内部常量 |
| N11 | Android 无 AlarmManager/WorkManager/BOOT_COMPLETED，完全依赖日历镜像 | 系统日历通知被用户关闭/日历权限被拒时提醒失效（`calendarReminderAdd` 直接跳过） | DaySpark 保持直接调度 + 权限请求 + 失败可见 |
| N12 | 个人版/高级版功能门槛（Excel 导入需 VIP） | 产品策略问题，不是技术债；仅提示：若 DaySpark 未来做导入，是否设门槛需产品决定 | — |

---

## 七、推荐成熟算法 / 开源库 / 工程方案

> 以下均为 [C] 设计建议；标注"需验证"的条目在动手前必须先核实所选包在当前版本、当前平台上的行为。

### L1 重复规则扩展（对应 §2 T1）
- 基础：保留 `rrule 0.2.18` + 自有 `ValidatedRRule` / `RecurrenceEngine`。
- ICS 互操作补全（可选）：在 `ValidatedRRule` 增加 `BYSETPOS`（与 BYDAY BYMONTH/YEARLY 组合）、`BYMONTH`、`WKST`、负 `BYMONTHDAY` 已有；`rrule` 包对这些部件支持情况需先写探针测试确认。
- 本地化规则：**不写入 RRULE 字符串**，用 `RecurrenceKind` + 独立纯函数展开器：
  - `statutoryWorkday`: 输入起始日 + 扫描天数（或生成实例数，建议后者），依赖 `WorkdayCalendar` 接口（内置数据包 + 可刷新）。
  - `lunarYearly`: 输入农历月/日 + 时区；用 `lunar 1.7.8` 的 `Lunar.fromYmd(year, month, day)`/`LunarYear.fromYear(y).getLeapMonth()` 等换算；需核对包内节假日/农历数据覆盖年份（建议至少覆盖未来 10 年，并提供数据更新）。
  - `ebbinghaus`: 偏移表 `[0,1,2,4,7,15]` 然后每 15 天，count 默认 30。
  - `skipWeekend`/`skipHoliday`：作为所有规则的统一后置过滤器（**定义清楚：跳过是否消耗 count**，建议"过滤后计数"并在 UI 说明）。
- 节假日数据：类似 Todo清单 `last_holiday_data_cache` 的"本地缓存 + 服务端/公开数据刷新"模型；离线内置 + 版本号 + 校验年份范围；数据缺失时显式回退为"周末即休"。
- 测试：§8 R-01..R-15 表驱动。

### L2 提醒与通知（对应 §2 T4、§3 D2/D11）
- 移动端：保持 `flutter_local_notifications 21` + `alarm 5.1.5` + 现有 `ReminderPlanner/Reconciler/AlarmService`。
- 桌面端（若交付）：首先验证 `flutter_local_notifications` 当前版本是否提供 Windows 实现及其定时投递/权限/点击回调行为；备选方案包括 `windows_notification`、`local_notifier`，或通过 `win32`/PowerShell Toast 并在应用未运行时用系统计划任务补发（需验证）。Linux 需评估 libnotify/桌面通知规范支持。
- 真机验收矩阵（§9 P1-6）。

### L3 时间/时区与农历
- 已用 `timezone 0.11.1`、`flutter_timezone`、`lunar 1.7.8`；不要引入新的日期库。
- 农历边界：`LunarYear.fromYear(y).getLeapMonth()` 判断闰月；农历某月天数用 `LunarMonth.fromYm(y, m).getDayCount()`。

### L4 统计与图表
- 聚合：Drift 自定义 SQL（`GROUP BY date(completedAt/1000,'unixepoch','localtime')` 风格）或 Dart 内存聚合（数据量小）；日粒度聚合查询 + 必要时物化 `daily_stats` 表。
- 图表：`fl_chart`（MIT，Flutter 生态主流）用于折线/柱状/饼/雷达；热力图可用 `CustomPainter` 或 `github.com/...` 热力图包（需验证维护状态），几行自定义绘制即可（周×月网格）。
- 指标建议：完成条数/日、创建条数/日、完成率 = 完成/(完成+过期未完成+今日到期)、连续完成天数（streak，按 `completedAt` 本地日）、工作量求和（配合 §2 T5）、按日历/标签分布、番茄专注分钟（配合 §4 L1）、周报（自然周对比上周，时区按用户设置）、昨日总结。
- 不依赖服务端；如未来要云同步汇总，可只同步日聚合小表或由客户端上传聚合值（不要服务端生成 UI DTO）。

### L5 番茄钟 / 专注计时（对应 §2 T12、§4 L1）
- 计时：`Stopwatch`/`DateTime` 锚点 + `Timer.periodic` 仅做显示刷新；持久化 `{startedAt, plannedMinutes, phase}` 到 DB/prefs 以便崩溃恢复；结束提醒复用 `AlarmService`/本地通知通道（精确闹钟权限）。
- 平台：Android 前台服务可用 `flutter_foreground_task`（需验证当前维护状态与 targetSdk 兼容）或原生通道；悬浮窗 `flutter_overlay_window`（需验证）；白噪音 `audioplayers` 或 `just_audio` + 自备/CC0 音源。
- 数据：新表 `FocusSessions` 入 outbox 同步（capability `focusSessionV1`），或本地 only 由产品决定；关联 `todoId + occurrenceId` 使"专注完成了某任务的哪一次"可追溯。
- 状态机：`idle → focus → (completed|cancelled) → shortBreak|longBreak → idle`；暂停累计 `interruptionCount`；应用被杀后从 `startedAt` 恢复。
- 测试：§8 F-01..F-08。

### L6 中文时间解析（对应 §2 T13）
- 保留 `parseR9Nlp` 接口与"建议 chips 不写库"；扩展规则表：相对日期（N 天后、下周、下个月、月底、年底）、绝对日期（YYYY年M月D日、M月D日、M/D）、中文数字时间、时间段（上午/下午/晚上 + 点/半/刻）、重复词（每天/每周X/每月D号/工作日 → 映射到 `RecurrenceSpec`/本地化 kind）。
- 可选：参考复旦 Time-NLP（开源）的规则结构或直接作为规范参考自写；不复制 GPL 代码（确认许可证后再决定是否引入）。

### L7 同步协议
- 维持现有 LWW + `baseRev`；建议补：
  - 服务端 `decideTombstoneVsUpsert` / `mergeFields` 的属性测试与边界测试（§8 S-01..S-08）。
  - 批量导入/恢复的检查点（§2 T9）：若实现 Excel 导入，用"来源哈希 + 行号区间 + 已入 outbox 的 syncId"记录进度。
  - 游客→账号迁移：核查 DaySpark 本地匿名库登录后的归属切换（若未支持则设计为"登录后为本地无 `syncId` 行分配新 `syncId`，以 `serverRev=0` 入 outbox 增量推送"）。
  - 多设备时钟无意义——不要在客户端引入基于本地时间的冲突判断（Todo清单的教训）。

### L8 表格导入（xlsx/CSV，对应 §2 T9）
- 开源候选：`excel`（Dart，读写 xlsx，MIT，需验证维护状态与流式大文件能力）、`csv`（CSV）。导出作为补充，不替代 ZIP 备份。

### L9 系统日历（对应 §2 T11）
- Android：`CalendarContract` 查询/写入（原生平台通道最可控）；评估 `device_calendar` 等插件的维护状态后决定；Android 14+ 需注意权限与部分日历权限（`READ_CALENDAR`）。
- iOS：EventKit（通过原生通道/插件）。
- 桌面（若支持）：Windows 无统一本地日历存储，可忽略或通过 ICS 文件订阅。

### L10 备份/恢复
- 现有 `archive` + ZIP 方案；可增加导出为 ICS（已有）/CSV（可选）；恢复进度 UI。

### L11 排序
- 保留 `sortOrder` 整数重排（`updateSortOrders`）；无需 Todo清单的随机浮点分数（其随机间距是为多次插入不重排，DaySpark 批量写 `sortOrder` 已足够）。

### L12 Widget
- 现有 `home_widget` 快照 + 命令队列；桌面端多实例管理若做，评估 `window_manager`/`tray_manager`（需验证维护状态）。

---

## 八、可转换为自动化测试的业务规则与边界条件

> 格式：`编号 | 规则（期望行为） | 来源/依据 | 建议测试类型`。
> 标注 **[采纳]** = 把 Todo清单规则作为 DaySpark 规格吸收；**[保留]** = 锁定 DaySpark 现有正确行为；**[反面]** = 记录对方缺陷作为回归用例的"不要这样做"。

### 8.1 重复规则（R）

| 编号 | 规则 | 来源 | 类型 |
|---|---|---|---|
| R-01 [采纳] | 艾宾浩斯预设：从起始日起偏移 `0,1,2,4,7,15`，之后每 15 天（30,45,…），共 30 次 | Todo清单 `t25.java:842-869`；Windows 预设 | 单测（golden list） |
| R-02 [采纳] | "每月某日"在当月无该日（如 31 日遇 2 月）时**跳过整月**，不钳位到月末，且不消耗 COUNT（生成的实例数不变） | Todo清单 `t25.java:817-839` | 单测 + 边界表（1/30 天月、2 月闰平年） |
| R-03 [采纳] | "每月最后一天"= 每月实际最后一日（Todo清单用哨兵 99；DaySpark 用 RRULE `BYMONTHDAY=-1` 或自家 kind），2 月为 28/29 | Todo清单 Windows 预设 lastDayOfMonthly；RFC 5545 | 单测 |
| R-04 [采纳] | "每月第 N 个周 X"：若当月不足 N 个周 X（如第 5 个周五），**落到当月最后一个周 X**，不溢出到下月 | Todo清单 `t25.java:871-894` | 单测（表驱动 2026 各月） |
| R-05 [反面] | "每月第 N 个周 X"从未来月份开始（起始月 ≠ 创建时当前月）仍得到正确日期（不应像 `t25.java:887` 那样用当前月判断回绕） | §1.1 F12 | 单测（回归防护） |
| R-06 [采纳] | 法定工作日：节假日表标记的休息日（含周末与法定假）不生成；**调休上班日（周末但标记为工作日）生成**；`count` 语义需明确（DaySpark 建议为"生成实例数"，Todo清单为"扫描天数"） | Todo清单 `t25.java:895-917`、`util/e.w()`、`model/Holiday` | 单测（构造节假日表：春节/国庆/调休周六） |
| R-07 [采纳] | 节假日表缺失（null）时回退为"周六周日休息、工作日上班" | 同上 | 单测 |
| R-08 [采纳] | 跳过双休日 / 跳过法定节假日（自定义模式的 `jumpWeekend`/`jumpLegalDay`）：命中的日期不生成 | Todo清单 `t25.java:965,1075,1182,1238` | 单测 |
| R-09 [反面] | 自定义模式在大量跳过时不得静默返回少于请求的数量：Todo清单有 `i49>400` 直接 `break`；DaySpark 达到上限应抛 `RecurrenceExpansionException` 或返回带 `truncated` 标志的结果 | `t25.java:927-931`；DaySpark `engine.dart` | 单测 |
| R-10 [采纳] | 农历每年：按农历月/日锁定，逐年换算为公历；**农历小月没有"三十"** 时按显式策略（建议落到该月最后一日并标记 adjusted，或该年跳过并提示） | 待定产品策略 | 单测（列出 2026–2036 每年农历腊月天数） |
| R-11 [采纳] | 农历闰月：默认不跟随闰月（每年仅取正/常规月），若用户选中的年份该月为闰月需定义策略 | 设计 | 单测 |
| R-12 [保留] | RRULE 校验：拒绝 `RRULE:` 前缀、重复部件、未知/不支持部件（`BYSETPOS/BYMONTH/WKST` 在支持前）、`COUNT`+`UNTIL` 同用、BYMONTHDAY=0、WEEKLY+BYMONTHDAY、BYDAY 序数用于 DAILY/WEEKLY、长度 >512；COUNT 1..10000 | `rrule_validator.dart` | 单测（每个 `RecurrenceRuleErrorKind` 至少一例） |
| R-13 [保留] | 展开上限：`maximumCalendarPeriodsToScan = 100000` 触发 `RecurrenceExpansionException`，不静默截断 | `engine.dart:18,218` | 单测 |
| R-14 [保留] | `OccurrenceId.forNominal(nominal, tz)` 在同一名义日期+时区下稳定，跨时区不同；`resolveTodoOccurrence(todo, occurrenceId)` 在 ±2/3 天窗口重算 | `identity.dart`、`todo_occurrence.dart:365` | 单测 |
| R-15 [保留] | `recurrenceLegacyState != 'knownZoned'` 的旧规则展开前要求 `requiresLegacyConfirmation`；`confirmLegacyRecurrence` 幂等 | `todo_occurrence.dart`、`todo_writer.dart` | 单测 |
| R-16 [保留] | DST 春季跳变：本地时间 02:30 不存在的那天 → 按 `_resolveLocalDateTime` 规则（需在规格中写明，例如顺延到 03:30 或跳过当天） | `engine.dart` `_resolveLocalDateTime` | 单测（America/New_York 2026-03-08、Europe/Berlin） |
| R-17 [保留] | DST 秋季回拨：本地时间 01:30 出现两次 → 取第一次（或规格规定值），不产生两次实例 | 同上 | 单测（America/New_York 2026-11-01） |
| R-18 [保留] | 时区中途变更（`refreshLocalTimeZone`）后，已有系列的下一次展开按新时区的墙上时间还是同一瞬时？——需明确规格并测试 | `notification_service.dart` G08、`model.dart` | 规格 + 单测 |
| R-19 [保留] | 展开窗口：`LocalDateWindow` 与 `InstantWindow` 边界包含性（闭区间/半开区间）测试；`maxOccurrences` 上限 | `engine.dart`、`todo_occurrence.dart:180,191` | 单测 |
| R-20 [保留] | 重复任务完成必须带 `occurrenceId`；不带时抛错/拒绝（`todo_writer.dart` `setCompletion`） | `todo_writer.dart` | 单测 |
| R-21 [保留] | 重复任务编辑修改投影字段时必须传 `recurrenceSpec`，`recurrenceRevision` 递增 | `todo_writer.dart` `updateTodo` | 单测 |
| R-22 [采纳] | 系列最后一个实例 ≤ 窗口上限（或剩余 ≤3）时 UI 标记"即将结束/最后一条"，并提供延长 | §2 T2 | 组件/状态测试 |

### 8.2 提醒与通知（M）

| 编号 | 规则 | 来源 | 类型 |
|---|---|---|---|
| M-01 [保留] | 偏移提醒：触发 = 参考时间 − offset（`offsetSeconds` 优先，否则 `reference − triggerTime`）；偏移过期（触发 < now）不排程 | `reminder_planner.dart` | 纯函数单测 |
| M-02 [保留] | 预算公平：预算 < 候选数时，每条提醒至少分到最早一个槽位，剩余按最早优先填满 | `reminder_planner.dart` `_select` | 纯函数单测 |
| M-03 [保留] | 稳定槽位：同一 `(reminderId, rank)` 的 `id = reminderId * kReminderSlotStride + rank` 稳定，不因其它提醒增删而漂移；`kMaxSeriesSlotsPerReminder = 16`、`kReminderSlotStride = 17`；`reminderId` 超出 `kMaxReminderId = (0x7FFFFFFF − 16) ~/ 17` 抛 `ArgumentError`（保证 Android 32 位通知 ID 不溢出） | `notification_gateway.dart:240-275`、`reminder_planner.dart:619` | 单测（边界 reminderId、rank 0 与 15、越界抛错） |
| M-04 [保留] | 贪睡独立槽位：`snoozeSlotId = reminderId * 17 + 16` 不与系列槽位冲突；父任务/实例完成、跳过、删除、过期后 `isSnoozeStillValid` 为 false 并撤销 | `notification_gateway.dart:261`、`reminder_planner.dart:105`、`reminder_reconciler.dart:112` | 单测 + 集成 |
| M-05 [保留/修复] | 重复待办的提醒参考：due-anchored 与 start-anchored 的差值计算（代码中已知差异点 G02）——需明确规格并测试：due 带时刻的重复实例，提醒应锚定到该实例的 due 时刻而非 start | `reminder_planner.dart` `_todoOccurrenceDue` | 单测 |
| M-06 [保留] | `platformNotificationBudget()`：Android 128、iOS/macOS 56（为贪睡与系统通知留余量，注释引 iOS/macOS 64 上限与三星 500 闹钟上限/Doze）、其它平台 0；`notificationBudget` 在 `supportsScheduling=false` 时为 0 并返回空计划 | `notification_gateway.dart:11-16`、`notification_service.dart:527-535` | 单测（平台 fake） |
| M-07 [保留] | `pendingNotifications()` 将平台 `pendingNotificationRequests()` 映射为 `{id, title, body, NotificationPayload.tryParse(payload)}`；不支持调度的平台返回空列表（用于 reconciler 与计划集比对收敛） | `notification_service.dart:534-550` | 集成 |
| M-08 [保留] | 精确闹钟降级：`_scheduleMode()` 依据 `canScheduleExactAlarms()` 选择 `exactAllowWhileIdle` 或 `inexactAllowWhileIdle`；贪睡时间早于当前时刻则忽略；同一份 `_notificationDetails(withActions: true)` 供首次投递与贪睡共用（含 Android 动作按钮） | `notification_service.dart:566-600` | 单测（权限开/关两态、过去时间贪睡） |
| M-09 [采纳] | 提醒时间平移：任务日期变更后，提醒保留原"时:分"平移到新日期（`e.L` 等价）；提前偏移提醒保留偏移量 | Todo清单 `util/e.L`；DaySpark `ReminderWriter.shiftForReferenceChange` | 单测 |
| M-10 [采纳] | 事件/任务完成或删除后，其所有未触发的系列槽位与贪睡槽位被撤销 | Todo清单 Windows `removeReminder`；DaySpark reconciler | 集成 |
| M-11 [采纳] | 提醒补发策略：应用启动/回前台发现"计划触发时间已过且未触发"的提醒——明确"补发一次并标记已读"或"不补发"（Todo清单不补发；DaySpark 需写规格） | Todo清单 Windows `yl`/`vl` | 规格 + 单测 |

### 8.3 完成 / 撤销 / 删除 / 回收站（C）

| 编号 | 规则 | 来源 | 类型 |
|---|---|---|---|
| C-01 [保留] | 非重复任务完成：设 `completionReversibleUntil = now + 5s`，释放未来 `TaskAllocations`；5 秒内撤销恢复被释放的分配且仅按 completion 身份匹配 | `todo_writer.dart:264,310` | 单测（fake clock） |
| C-02 [保留] | 超 5 秒后不可隐式撤销；再次修改任务会关闭撤销窗口 | `todo_writer.dart` | 单测 |
| C-03 [保留] | 删除为软删（`deletedAt`）；硬删（`emptyTrash`）捕获分配/实例状态/Todo 的删除并 `enqueueDelete`，远端 `applyRemoteHardDelete` 按 `todoSyncId`/`todoId` 清理 | `todo_writer.dart`、`applyRemoteHardDelete` | 单测 + 同步集成 |
| C-04 [采纳] | 回收站自动清理：`deletedAt < now − retentionDays` 的行调用硬删路径并入 outbox；保留期边界（恰等于截止时刻）按 `<` 处理 | §2 T8 | 单测 |
| C-05 [采纳] | 系列删除选项："结束系列（保留历史）"→ 设 UNTIL；"删除本次"→ EXDATE；"删除整个系列"→ 软删 | §2 T15 | 单测 |
| C-06 [采纳] | 昨日顺延：仅取 `dueDate < 今日 00:00` 且未完成且未删除的非重复待办；保留 `dueHasTime` 时刻；写 outbox；偏好 `rolloverPromptDate` 同日不再弹 | §2 T3 | 单测 |
| C-07 [保留] | 重复任务"错过"判定：`isMissedWithin30Days` 窗口内 / `isEarlierMissed` 区分；窗口常量可配置后测试两端边界 | `todo_occurrence.dart:106` | 单测 |
| C-08 [采纳] | 子任务拆分结转：未完成子任务迁到新父任务/新日期，已完成留在原任务；原任务全部子任务完成是否自动完成遵循现有规则 | §2 T6 | 单测 |

### 8.4 同步与 LWW（S）

| 编号 | 规则 | 来源 | 类型 |
|---|---|---|---|
| S-01 [保留] | 字段级合并：入站 op 设置的字段覆盖本地，未设置字段保留；合并底层字段（`_underlying`）不随 op 变更而丢失 | `server/lib/src/sync/lww.dart` | 单测 |
| S-02 [保留] | `baseRev == record.rev` 与 `baseRev` 不等走同一合并路径（无特殊快速路径差异） | 同上 | 单测 |
| S-03 [保留] | 删除 vs 更新墓碑：`server_ts` 更大者胜；相等时入站 `opId > record.last_op_id` 则更新胜，否则删除胜 | 同上 `decideTombstoneVsUpsert` | 单测（含同秒、opId 边界） |
| S-04 [保留] | `_buildOps` 与快照 diff：字段已收敛不产 op；重复推送幂等（duplicate） | `sync_engine.dart` | 集成 |
| S-05 [保留] | push 结果处理：applied/duplicate → `_applyRemote`；conflict → 服务端赢、覆盖本地、丢弃快照 op；rejected → 丢弃并记 `lastRejected` | `sync_engine.dart` | 集成 |
| S-06 [保留] | 能力协商：服务端无某 capability 时，该类型数据不推送/不拉取；能力补齐后从 `roundCursor=0` 回填 + `_calendarEntitySweep` | `sync_engine.dart` | 集成 |
| S-07 [保留] | SSE 重连 `adoptServerHead` 回卷游标；pull 直到 `hasMore == false`；退避 1s→60s | `sync_engine.dart` | 集成 |
| S-08 [保留] | `RecordType` 应用时 `FormatException` 跳过不阻塞整批；`_applyCalendar` 同名日历预同步归并、唯一默认日历修复 | `sync_applier.dart` | 单测 |
| S-09 [采纳] | 批量导入检查点：来源哈希 + 行范围 + 已入 outbox 的 syncId；重复执行不产生重复行（幂等） | §2 T9 | 集成 |
| S-10 [评估] | 游客/本地数据在登录后的归属迁移：无 `syncId` 行分配新 `syncId` 后以 `serverRev=0` 入 outbox；与服务端已有同 `icsUid` 的记录按规则去重 | §2 T10 | 集成 |

### 8.5 备份 / 恢复（B）

| 编号 | 规则 | 来源 | 类型 |
|---|---|---|---|
| B-01 [保留] | `inspect/inspectZip` 不修改数据库；校验失败返回错误摘要 | `backup_service.dart` | 单测 |
| B-02 [保留] | 恢复优先按 `syncId` 匹配；无 `syncId` 的行不按数字 id 合并（生成新行，关系经 id 映射重排） | 同上 | 单测 |
| B-03 [保留] | 恢复在单事务内：任一行失败整体回滚 | 同上 | 单测 |
| B-04 [保留] | 备份包含附件二进制 `attachments/<key>`；缺失附件时摘要报告 | 同上 | 单测 |
| B-05 [保留] | 恢复后 `TaskAllocations`/`TaskInstanceStates` 若存在则一并恢复并重映射 `todoId→syncId` | 同上 | 单测 |

### 8.6 Widget 命令（W）

| 编号 | 规则 | 来源 | 类型 |
|---|---|---|---|
| W-01 [保留] | 同一 `commandId` 重复执行返回 `alreadyApplied`，不重复完成任务 | `widget_command.dart` | 单测 |
| W-02 [保留] | 命令校验失败（未知 target/缺字段/引用的 todo 不存在）→ `terminalInvalid`，不再重试 | 同上 | 单测 |
| W-03 [保留] | 暂不可执行（DB 未就绪/锁）→ `retryable`，保留待 drain | 同上 | 单测 |
| W-04 [保留] | 命令经正式 writer 执行（不直写 SQLite），完成走 `TaskInstanceWriter.setCompletion` | `docs/WIDGETS.md` | 集成 |
| W-05 [保留] | 快照上限：`_actionCap 30 / _todosTodayCap 30 / inbox 30 / all 50 / _monthItemsCap 8`；快照版本 v5 兼容旧版 | `home_widget_service.dart` | 单测 |

### 8.7 专注计时（F，若采纳 §4 L1）

| 编号 | 规则 |
|---|---|
| F-01 | 计时以 `startedAt` 锚点计算，进程被杀后重启恢复剩余时间正确 |
| F-02 | 完成后写入一条 `FocusSessions`（`plannedMinutes/actualSeconds/kind`）并入 outbox（若同步） |
| F-03 | 暂停/继续累加 `interruptionCount`，暂停时长不计入 `actualSeconds` |
| F-04 | 休息阶段结束不自动开始下一轮，除非用户设置自动循环 |
| F-05 | 关联 `(todoId, occurrenceId)` 失效（任务被删/实例被跳过）时，会话保留但关联置空 |
| F-06 | 跨日/跨时区会话归属日按 `startedAt` 本地日 |
| F-07 | 同日多会话聚合 = sum(actualSeconds)、count、按任务/标签分组 |
| F-08 | 权限被拒时专注本身仍可运行，仅结束通知降级为应用内提示 |

---

## 九、按实际收益排序的改进任务清单

> 排序原则：先 S（正确性/竞争力），再 A（显著用户价值），再 B，最后 C。成本为粗略工程估算（含测试），供排期参考；所有任务均不改变 DaySpark 技术栈。

### P0 — S 级

| 编号 | 任务 | 分级 | 收益 | 成本 | 依赖 | 验收要点 |
|---|---|---|---|---|---|---|
| P0-1 | **本地化重复规则扩展**：`RecurrenceKind`（`lunarYearly`、`statutoryWorkday`、`ebbinghaus`、`skipWeekend/skipHoliday` 过滤器）+ 节假日数据源（内置+刷新+回退）+ 10 个预设 UI + `recurrenceKind` 列迁移 + 同步/outbox 字段登记 + 服务端 capability `localizedRecurrenceV1` | **S** | 补齐中国用户最核心的重复场景；直接对标 Todo清单 4 类独有规则 | 1.5–2.5 周 | 无 | R-01..R-15 全绿；旧数据 `recurrenceLegacyState` 迁移不回归；ICS 导出对不可表达类型有明确降级 |
| P0-2（仅当桌面为交付目标） | **桌面端提醒投递**：为 Windows（及 Linux）实现平台通知后端并接入 `ReminderPlanner`/`AlarmService` 收敛；应用未运行时兜底（系统计划任务/常驻托盘，二选一验证后定）；不支持平台 UI 明示 | **S**（有桌面目标）/ A（否则明示降级） | 桌面端提醒从"完全无反应"到可用 | 1–2 周（含平台验证） | §7 L2 选型验证 | Windows 上任务/事件提醒按时弹出、点击打开正确任务、重启后仍有效；`supportsScheduling` 覆盖新平台并有单测 |

### P1 — A 级

| 编号 | 任务 | 分级 | 收益 | 成本 | 依赖 | 验收要点 |
|---|---|---|---|---|---|---|
| P1-1 | **重复实例语义闭环**：编辑范围（本次/本次及后续/整个系列，需 `TodoExdates`/override 或等价）、系列"即将结束/剩余 N 次"提示与"继续延长"、列表按系列截断（设置项，默认 2）、删除选项（结束系列保留历史/删除整个系列/删除本次）、系列置顶/置底 | A | 重复任务日常操作可预期；长系列不刷屏；习惯不会"突然消失" | 1–1.5 周 | 无（为 P0-1 复用） | R-20..R-22、C-05 全绿；虚拟展开方式实现，无物化 |
| P1-2 | **昨日未完成顺延引导**：启动/跨日/同步后提示条或多选弹窗；保留时刻；写 outbox；`rolloverPromptDate` 去重；重复任务提供"补做本次" | A | 最高频场景一键完成 | 2–3 天 | 无 | C-06/C-07 全绿 |
| P1-3 | **统计与复盘（本地）**：完成数/创建数趋势、完成率、热力图、连续天数、按日历/标签分布、周报对比、昨日总结 | A | 留存/正反馈闭环；体验"数据复盘" | 1–1.5 周 | 建议在 P1-4 后加工作量趋势 | 聚合 SQL/函数单测；空数据、跨时区、完成撤销（`completionReversibleUntil` 后统计不变）边界 |
| P1-4 | **工作量/预计时长字段**：`effortMinutes`（可空）迁移 + 同步 + UI + 排序 "按工作量" + 统计求和 + AI 排程占用 slot | A | 排序/统计/排程复合收益 | 4–6 天 | 契约/服务端字段登记 | 迁移测试；LWW 同步测试；`ai_scheduler_service` 用 `effortMinutes ?? 60` 的确定性测试 |
| P1-5 | **专注计时 MVP**：`FocusSessions` 表 + 锚点计时 + 状态机 + 结束通知 + 任务/实例关联 + 基础统计卡片（悬浮窗/白噪音/小组件后置） | A | 产品竞争力；把 AI 排程的 `TaskAllocations` 变为可执行 | 1–1.5 周 | P1-3 统计基础设施（可并行） | F-01..F-08 全绿；不引入后台常驻计数依赖 |
| P1-6 | **移动端提醒/闹钟真机验收与加固**：按 §8.2 与 §7 L2 矩阵在 Android/iOS 真机验证投递、重启、杀进程、权限拒绝/撤回、时区变更、跨 DST、通知动作（完成/贪睡/打开）、精确闹钟权限；失败项修复；增加应用内"提醒自检"页 | A（风险关闭） | 消除"代码看起来完备但真机漏提醒"的风险 | 3–5 天（不含修复） | 真机设备 | 验收矩阵全绿并留下记录；自检页显示 planner 计划 vs 平台 pending 差异 |
| P1-7 | **系统日历只读叠加**：Android `CalendarContract` / iOS EventKit 读取（权限申请、逐日历开关、窗口查询、外部事件缓存表不云同步）、日程视图叠加显示（含日历色）、纳入 `computeBusyIntervals` | A | 日程视图完整；AI 排程不再在真实会议时间推荐空闲 | 1–2 周 | 原生通道 | 无权限时优雅降级；关闭某日历后不显示；外部事件不进入 outbox；忙闲区间单测（含全天事件、跨日事件） |

### P2 — B 级

| 编号 | 任务 | 分级 | 收益 | 成本 | 依赖 | 验收要点 |
|---|---|---|---|---|---|---|
| P2-1 | 非桌面目标时：不支持提醒的平台 UI 明示 + 应用内到期提示 | B | 消除静默失败 | 0.5 天 | — | 文案/逻辑测试 |
| P2-2 | 子任务拆分结转 | B | 做了一半的任务可带到明天 | 2–3 天 | 无 | C-08 全绿 |
| P2-3 | 回收站保留期与自动清理（设置 + 启动/每日触发 + 硬删路径 + outbox） | B | 数据卫生 | 2 天 | 无 | C-03/C-04 全绿 |
| P2-4 | 视图窗口/过期回看/每系列展示数可配置 + "提醒已排到 X 日"提示 | B | 个性化与避免提醒耗尽无感知 | 3–4 天 | 无 | 越界参数校验；旧偏好默认值兼容 |
| P2-5 | 中文 NLP 扩展（相对/绝对日期、时段、重复词建议、多候选） | B | 输入体验 | 3–5 天 | 无 | 表驱动单测 ≥60 例；绝不写库 |
| P2-6 | Excel/CSV 导入 + 检查点（可选导出） | B | 迁移门槛降低 | 1 周 | §7 L8 选型 | S-09 全绿；重复导入幂等 |
| P2-7 | 系列删除"仅结束未来保留历史"（若未随 P1-1 完成） | B | 保留完成记录 | 0.5 天 | P1-1 | C-05 |
| P2-8 | 提醒自检/诊断页（计划 vs pending、权限、时区、最近 reconcile） | B | 可运维性 | 1–2 天 | P1-6 | 展示数据与 reconciler 一致 |

### P3 — B/C（桌面或差异化可选）

| 编号 | 任务 | 分级 | 收益 | 成本 | 依赖 | 验收要点 |
|---|---|---|---|---|---|---|
| P3-1 | 桌面小组件多实例/位置尺寸记忆/置顶/托盘快速添加（仅桌面端） | B（桌面） | 桌面体验 | 1–2 周 | 桌面端发布 | 窗口状态持久化与恢复；命令队列仍走现有协议 |
| P3-2 | 专注计时增强：Android 前台服务/悬浮窗、白噪音、番茄小组件快照区块 | B | 专注场景完整性 | 1–2 周 | P1-5 | 前台服务权限与省电策略验证；快照向后兼容 |
| P3-3 | 系统日历"可选镜像"（默认关闭，带核对/重建/清空） | C | 仅当自有通知不可靠时的兜底 | 1 周 | P1-6 失败时再评估 | 不默认开启；不污染主日历；可一键清理 |
| P3-4 | 游客/本地数据登录迁移核查与补齐 | B/C | 登录转化路径数据安全 | 2–3 天 | 核查结果 | S-10 |
| P3-5 | xlsx 导出（面向 Excel 用户） | C | 弱需求（ZIP/ICS/CSV 已够） | 2 天 | P2-6 | — |
| P3-6 | 不建议做：倒数日、便签/社区、邀请/抽奖、可穿戴同步、语音输入、指纹锁、白噪音库/番茄全套 UI 照搬 | C | 与 DaySpark 定位无关 | — | — | — |

### 建议执行顺序（最小依赖路径）

1. **P0-1 本地化重复**（独立，最高竞争力）→ P1-1 重复实例语义闭环（复用同一组 UI 与模型）。
2. **P2-1 / P0-2 桌面提醒决策**（先确认桌面是否为交付目标，再决定是否投入）。
3. **P1-6 真机验证**（风险关闭，尽早做，失败项可能触发 P3-3 评估）。
4. **P1-2 顺延** 与 **P1-4 工作量字段**（小而独立，可并行）→ **P1-3 统计复盘** → **P1-5 专注计时 MVP**。
5. **P1-7 系统日历只读叠加**（中等成本，与 AI 排程协同）。
6. **P2 系列**按价值/余力推进。

---

## 十、双方源码路径、函数、数据结构与验证证据

> 所有 Todo清单 Android 路径相对于 `wave2\apk_jadx147\sources\`（除 `wave2\t25.java`）；Windows 路径相对于 `todo-re-investigation-wave1\analysis\win_asar_unpacked\`；DaySpark 路径相对于 `dayspark\`。

### 10.1 Todo清单 Android（反编译 Java，[A]）

| 主题 | 文件 | 函数 / 结构 / 行号 |
|---|---|---|
| 重复任务物化 | `com/eve/todolist/db/TaskDBManager.java`；`wave2\t25.java` | `addTask(handler, userId, content, desc, todoTime, reminderTime, snow, RepeatRule, subTask, categoryId, fileJsonList)`（`TaskDBManager.java:2464`）→ `AnonymousClass25.run()`（`t25.java:686-1329`）：freq 0（772-783）、1（784-816）、2（817-839）、3 公历/农历（1240+）、4 艾宾浩斯（842-869）、5 第 N 个周 X（871-894，缺陷行 887）、6 法定工作日（895-917）、7 自定义（919-1240，保护 927-931，周起点 937/1019/1050/1057/1064/1167，跳过 965/1075/1182/1238）；`addRepeatTask(...)`（`:84`）：`repeatId="repeat_"+userId+e0.n()+now`、`taskId=e0.d`、`status "add"`、`anchor=maxAnchor+1`、`reminderTime=e.L(todoTime, reminderTime)`、`taskSort=e0.S(set_new_task_top2,min,max)` |
| 重复组操作 | 同上 | `queryRepeatTasks(handler,userId,repeatId[,onlyIncomplete])`（`:1157, :2515`）；`updateRepeatTasks(handler,userId,task,z10,z11)`（`:2327-2418`，`updateSubTaskCom` 调用 `:2399`）；`updateTaskAndSetRepeat(handler,userId,task,RepeatRule,z10)`（`:2420`）；`deleteRepeatTasks(handler,userId,repeatId,z10)`（`:828-880`）；`queryRepeatGroup(handler,userId)`（`:1116`）；`updateIsCompleteById/ByTaskId`（`:2267, :2297`）；`queryTasksRecently2(boolean)`（`:1562`） |
| 子任务 | 同上；`model/SubTask.java`；`util/v.java` | `splitTask(handler,userId,task,List<SubTask>)`（`:1980-2054`）；`updateSubTaskCom`（`:2399` 附近 SQL）；`SubTask{isComplete, subtaskContent}`；`v.u(String)` 解析 / `v.q(List)` 序列化 |
| 顺延 | 同上；`z4/f2.java`、`l5/c0.java` | `moveYesterdayUnComTaskToToday(handler,userId)`（`:1007-1018` + 私有重载）；`z4/f2.java:1780-2050`（偏好 `move_today_tip_date`）；`l5/c0.java:1000-1136`（回调门面 `a/b/d/f/k/h/l/m`，`maxRepeat` 与分类过滤） |
| 系统日历镜像/读取 | 同上；`util/b.java` | `calendarReminderAdd/Delete/DeleteWithResult/Update/Correct/ViewRestore`（`TaskDBManager.java:120` 起）；`getSystemCalendarTask(long)`（`:966`）；`transCalenderToTask/transCalenderToMonthListTask`；偏好 `task_reminder_minutes`、`calendar_subscribe_open`、`last_holiday_data_cache`；`CalenderEvent` 实体；虚拟 Task `standbyStr5/standbyInt5/snowAssess=-1` |
| 同步客户端（仅客户端可见 [B]） | 同上 | `sync1DataHandle`（`:2056`）、`sync2DataHandle`（`:2072`）、`sync3DataHandle`（`:2158`）、`insertTaskFromServer`（`:299`）、`updateTaskFromServer`（`:511`）、`queryNeedSyncTask`/`querySyncTaskMaxAnchorScopeSync`（`TaskDao_Impl.java` SQL）；`mergeVisitorTaskList`（模型层） |
| 日期/节假日工具 | `com/eve/todolist/util/e.java` | `F` 本地零点、`q` 日终、`L(todoTime, reminderTime)` 时刻移植、`J` 同一天、`C` 周几 1..7、`K` 周末、`I` 节假日、`w` 节假日查表（`f6191a`）、`u` 加天、`y` 次日零点、`H` 夜间时段、`B` 倒计时文案、`a` 日差、`z` 02:00 边界 |
| 预设 | `com/eve/todolist/util/r.java`；`model/RepeatRule.java`、`model/RepeatTimeType.java` | `r.a(...)` 预设（每天 90/每周 24/工作日 24/每月某日 24/每月最后一天 36/每月第 N 周 X 36/每年 36/每年农历 36/法定工作日 90/艾宾浩斯 30/自定义）；`RepeatRule{ freq, count, weekly_mo..su, monthly_num, yearly_date, isLunar, selectMonthLastDay, jumpLegalDay, jumpWeekend, perNum, repeatTimeType, monthDaySet }`；常量 `REPEAT_PER_DAY=0..REPEAT_CUSTOM_REPEAT=7`；`RepeatTimeType{DAY(90,365), WEEK(24,48), MONTH(36,72), YEAR(36,72)}`；`RepeatGroup{repeatId, content, count}` |
| 排序工具 | `com/eve/todolist/util/e0.java` | `d(userId)` taskId、`S(setTop,min,max)` 顶部插入、`T(a,b)` 中间值 `(a+b)/2`、`l(100,300)` 随机、`j(t)` yyyy-MM-dd |
| 数据库与 SQL | `db/TaskDao_Impl.java`、`db/AppDatabase.java`、`db/Task.java` | 105 条 SQL（`queryNeedSyncTask`、`queryMaxAnchor`、`queryRecycleTasks/deleteRecycleTasks`、`queryRepeatGroup`、`updateSubTaskCom`、`updateTaskStatus`、统计 `queryTaskNumPerDay`/`queryCompleteNumPerDay`/`queryCompleteSnowSumPerDay`/`queryTasksHeatmapSelectDate`/`getTaskIdsForTag`/`getAllLabelsWithEarliestTime`、`searchTaskByLike`）；Room v3 迁移 1→2（`tomato.taskId`）、2→3（`tomato.taskContent`） |
| 番茄钟 | `db/Tomato.java`、`db/TomatoDao_Impl.java`、`service/FloatingTomatoService.java`、`model/TomatoState.java`、`model/TomatoLocal.java`、`util/d0.java` | 实体字段见 §2 T12；`TomatoState{STOP=0,RUN=1,REST=2}`；`d0.a(k)` → `/todoList/syncTomato`；API 组 `getTodayTomato/getTomatoRecord/syncTomato/deleteTomatoRecord/editTomatoRecord/getReportTomato` |
| NLP | `nlp/TimeNormalizer.java`、`nlp/RangeTimeEnum.java`、assets `TimeExp.m` | `TimeNormalizer.parse(target[, timeBase])`、`filterTimeUnit`（−28800000 哨兵）、`RangeTimeEnum` |
| 系统日历工具 | `util/b.java`、`model/CalendarAccount.java`、`CalendarScheme.java` | 见 §2 T11 |
| 报表 DTO | `model/ReportModel*.java` | `ReportModelStatistics/Heatmap/BarChart/LineChart/PieChart/RadarChart/ImageText/VipGuide`，`ChartPoint`；API `getReportTask/getReportTomato/getReportWeek/getReportYesterdaySummary` [B] |
| AI 模型 | `http/ai/model/*.java` | `AiEnhanceParam/Result`、`AiSubtaskParam/Result`、`AiDatetimeParam/Result`、`AiInsightParam`、`AiUsage`；API `todoList/ai/quotaList` [B] |
| 其它模型 | `model/ServerTask.java`、`SyncResult.java`、`Holiday.java`、`Lunar.java`、`Solar.java`、`ListData.java`、`TodayTomato.java` | `ServerTask{taskId,userId,createTime,syncTime,version,delete,complete,todoTime,taskContent,taskDescribe,snowAssess,reminderTime,taskSort,standbyStr1..4,standbyInt1}`；`SyncResult{taskId,succeed,version}`；`Holiday.isHoliday()` |

### 10.2 Todo清单 Windows（解包 JS，[A] 除注明）

| 主题 | 文件（相对 `win_asar_unpacked\`） | 位置 / 符号 |
|---|---|---|
| TodoDB（主进程 SQLite 封装） | `background.js` 约 1513xxx–1536xxx | 语句：upsert（ON CONFLICT(task_id) DO UPDATE）、`insertImport`、`getById`、`getTaskState`、`getExpectedAcknowledgement`（除 `status/version/day_start` 外全字段 `IS` 匹配）、`markSyncedExpected`、`hardDelete`、`getMeta/setMeta/deleteMeta`、`upsertMany` 事务；`fr(reason, changedTaskIds, deletedTaskIds, taskChanges)` 递增 revision 并广播 `todos-changed`；`pr()` 动态列表查询；`mergeOffsetTodos(list, startTime)`；`clearAll`（epoch++）；`getByRepeatId`；快照 `getListSnapshot/getCalendarWidgetSnapshot/getTaskStateSnapshot/getWidgetDataSnapshot`；`getRecycleBin(from,to)`；`getCompleted(limit=1000)`；`getNoSync/countNoSync/countTodoBox/searchCandidates(limit 2000)/getTaskSortBounds/getReminderTodos(before)/count/getDayTodoList/getViews/getViewsForReconcile`；`getDatabaseState(){epoch,revision}` |
| 导入检查点 | `background.js` 约 1513xxx–1536xxx（TodoDB 方法） | `prepareImportPlan`、`insertImportBatch`（≤500 行、`status='add'`）、`confirmImportBatch`（统计 `pendingIds` 已为 `sync`）、`finishImport`、`epochMismatch` 守卫；meta `todo-import:<label>:<sha256>` 检查点结构 `{total, imported, synced, pendingIds(≤500), sourceTotal, sourceHash, rowIndexes}` |
| 视图组装/排序 | `background.js` 约 1513xxx–1554xxx | `Lr`（设置键）、`yr(sortMode)`、`kr`（日列表 SQL 排序 `complete ASC, todo_time ASC, yr, task_sort ASC`）、`Sr`（过期分区）、`Mr`（无日期）、`Tr(now, range)`（7 天/30 天/3 个月/1 年，基准 `+3 天`）、`xr(...)`（返回 expiredCompleted/expiredUncompleted/today/tomorrow/dayAfterTomorrow/upcoming/noDate）、`Ar()`（含 `yesterdayTodoList`、日历 ±2 月、todoBox、completed、recycleBin）、`Dr({type,params,settings,now})`（widget 数据）、`maxRepeat` 截断、LRU 缓存（8 项/2048 行/1MB 字符） |
| xlsx 导出/导入 | `background.js` 约 1616xxx–1620xxx | 导出（exceljs，`Sheet1`，表头 `ks=["事件编号","日期","分类","标题","描述","子任务","是否完成","工作量","提醒时间"]`）；导入校验（表头、`[end]` 禁用、`YYYY.MM.DD`/Excel Date、HH:mm、是/否集合、整数工作量、`hash/sourceHash/sourceTotal/subtaskCount`） |
| 通知投递 | `background.js` 约 1706400–1707500（`ipcMain.on("notification")`）；`js/index.94b69e41.js` 约 297900–300000 | `new Notification({title, body, timeoutType}).show()`，毫秒超时关闭；渲染 `yl = {jobs: new Map()}`、`addReminder(taskId, fireAt, todo)`（`node-schedule`，仅 `fireAt>=now && !delete && !complete`）、`removeReminder`、`clearAllReminders`、`getActiveReminderCount`、`vl(list)`（启动全量重建）、`wl(todo)`（单条重建）、`Sl()` |
| 同步（渲染进程，客户端可见 [B]） | `js/index.94b69e41.js` 约 265000–276000 | `syncTodos`、`executeSyncTodos`、`pushNoSyncTodos`；`getTodosVersion`（`/todoList/getCurrentVersion`）→ `r = remote - localTodosVersion` → `fetchTodos({version:r, isFirst})` → `mergeOffsetTodos(rows.map(Pn), startTime)` → `useOffsetTodosToUpdateOrCreateTodos` → `setTodosVersion/setMeta('todosVersion')`；推送：`ot.pushTodos({todos})` → `vr(currentRow, pushedSnapshot)` 一致才 `markSyncedMany({taskId, version, expectedUpdateTime, expectedFields: Pn(row)})` → `applySyncAcknowledgements`；常量 `MAX_PUSH_ROUNDS/MAX_PUSH_BATCHES/PUSH_BATCH_SIZE/MAX_NO_PROGRESS_ROUNDS/PENALTY_COOLDOWN_MS`（`An`）；节流 `cr/ur`；`isSyncing` 排队 `waitForCompletion`；`modalTodoReminderYesterday`/`Ir(...)`；DTO 映射 `Pn`/`lr`/`cr`（`day_start = todoTime ? startOf('day') : 0`）
| 重复预设与弹窗 | `js/index.94b69e41.js` 约 437500–443500、约 494000、约 154160–160000 | `modal-todo-repeat-settings`（间隔 1–100；天 366/周 48/月 72/年 30；月末哨兵 99；`jumpWeekend/jumpLegalDay` 开关；信息链接 `https://www.evetech.top/?p=143`）；预设函数 daily(90)/weekly(24)/weekdays(24)/monthly(24)/lastDayOfMonthly(36)/monthlySpecificWeekDay(12)/yearly(36)/lunar-yearly(36)/statutory-workdays(180)/ebbinghaus(30)/custom；末条描述追加"此为重复组中最后一个事件，如需继续重复请手动创建新的重复事件组"；`todo/addTodo` 逐条 dispatch → 删除原任务 → `syncTodos`（"正在创建重复事件…"） |
| Vuex 模块 | `js/index.94b69e41.js` | `auth, todo, tomato, repeatSettings, category, settings, contextMenu, sidebar, ui, nui, fileManager, config, repeatSettingsV2, tempSettings, tag, taskTemplate`；`repeatSettingsV2` 默认值 `{isSet:true,type:1,repeatDays:90,repeatWeeks:24,repeatMonths:36,repeatYears:30,selectedWeekDays:[],selectedDayOfMonth:1,selectedMonthAndDayOfYear}`；`tomato` 模块（`postTomatoRecord/postTomatoRecordList/fetchTodayTomatoCount/fetchTomatoRecordList`）；tomato IPC `show-tomato-floating/tomato-floating-*/send-tomato-timer-*/request-tomato-timer-status/start-tomato-drag` |
| Widget 窗口管理 | `background.js` 约 1536500–1698800、1708400–1717400 | 状态管理器 `Ye`；`widget-state-changed`；最多 3 个列表小组件（`todo-widget-N`）、默认 360×400、`alwaysOnTop`、仅登录后 `restore-widget-state`；托盘菜单；编辑窗口热实例 60 秒空闲销毁、失焦 200ms 隐藏（菜单/日期选择器打开时不隐藏）；`show-date-picker` + `adjust-date-picker-size`；`widget-todo-action`（`requestId` + 5 秒超时，重复自定义 35 秒 + 取消）；查询令牌 `createWidgetTodoQueryRecipe` → `getWidgetDataSnapshot` → `validateWidgetTodoQueryRecipe(token,{epoch,revision})` 重试 ≤3；`goto-main-window-and-select-todo`、`update-todo-in-main-store`、`delete-todo-from-main-store`、`add-todo-from-widget`；`sync-todos-to-server` → `window.vuexStore.dispatch('todo/syncTodos',{waitForCompletion:true})`；`get-categories/get-settings` 经 `executeJavaScript` 读主窗口 store |
| 其它 | `background.js` | `themeMode/themeColor` 白名单 + `appearance-updated`；`app://` 协议（Range 支持）；单实例二次启动激活 + "应用已在运行"通知；附件下载目录 `EveTodoList <User> Files`；下载管理器 revision 取消；`memory` 指标；win mica；macOS vibrancy/tray |

### 10.3 DaySpark（Dart 源码）

| 主题 | 路径 | 关键符号 / 行号 |
|---|---|---|
| 重复校验 | `packages/dayspark_recurrence/lib/src/rrule_validator.dart` | `ValidatedRRule.parse`（`:15`）、`_maximumInputLength = 512`（`:30`）、`RecurrenceRuleErrorKind.unsupported`（`:3, :81, :103`） |
| 重复引擎 | `packages/dayspark_recurrence/lib/src/engine.dart` | `RecurrenceExpansionException`（`:5`）、`maximumCalendarPeriodsToScan = 100000`（`:18`）、`_resolveLocalDateTime`（`:92` 附近）、守卫（`:218`） |
| 重复模型/身份/解析 | `.../model.dart`、`.../identity.dart`、`.../resolver.dart` | `RecurrenceSpec`、`RecurrenceAnchorSource`、`RecurrenceValueType`、`LocalDate/LocalDateTime`；`OccurrenceId.forNominal(nominal, tz)` |
| 重复实例投影 | `lib/domain/records/todo_occurrence.dart` | `ProjectedTaskInstance`、`isMissedWithin30Days`（`:106`）、`loadOccurrencePage`（`:165-191`，过去 30 天 + 未来 90 天、每页 30 天、max 100）、`expandTodoOccurrences`（`:262-324`）、`resolveTodoOccurrence`（`:365`）、`isOccurrenceStillValidForSeries`、`TodoOccurrenceExpansionStatus` |
| 提醒规划 | `lib/domain/records/reminder_planner.dart`、`reminder_reconciler.dart`、`lib/data/local/database/tables/reminders_table.dart`、`lib/domain/records/writers/reminder_writer.dart` | `ReminderPlanner.plan`（`:58-61`）、窗口（`:240-244`：`[7,30,180,730,3650,18250]`、`maxOccurrences: 200`）、`kMaxSeriesSlotsPerReminder`（`:272, :355, :597`）、`_todoOccurrenceDue`、`_select`、`seriesSlotId`、`snoozeSlotId`、`isSnoozeStillValid`；`ReminderWriter.shiftForReferenceChange` |
| 通知服务 | `lib/infrastructure/platform/notification_service.dart` | `notificationTapBackground`（headless）、`refreshLocalTimeZone`（G08）、`ensureTimeZoneInitialized`、`getNotificationAppLaunchDetails`、`handleBackgroundResponse`、`canScheduleExactAlarms`、`requestExactAlarmsPermission`、`notificationPermission`（`:440-472` 返回 `unsupported`）、`supportsScheduling`（`:527`）、`scheduleFromReminder`（`:503` 用 `seriesSlotId(reminder.id, 0)`）、`snooze`（`:566-590`，独立 `snoozeSlotId`，过去时刻忽略，共用含动作按钮的 `_notificationDetails(withActions: true)`）、`_scheduleMode`（`canScheduleExactAlarms` → `exactAllowWhileIdle`/`inexactAllowWhileIdle`）、`pendingNotifications`（`:534-550`）、`NotificationPayload{parentType,parentId,reminderId,occurrenceId,kind,fireAt}`；`lib/infrastructure/platform/notification_gateway.dart`：`platformNotificationBudget()`（`:11-16`，Android 128 / iOS·macOS 56 / 其它 0）、`kMaxSeriesSlotsPerReminder = 16`、`kReminderSlotStride = 17`、`kMaxReminderId`、`seriesSlotId`（`:251`）、`snoozeSlotId`（`:261`）、`NotificationActions{markComplete, snooze}` |
| 闹钟服务 | `lib/infrastructure/platform/alarm_service.dart` | `AlarmService`、`AlarmBackend`、`_known`、`_toggleTail`、`setEnabled`（pref `system_alarm_enabled`）、`scheduleAlarm/cancelAlarm`（ID `+500000`/`+600000`）、`reconcile(List<AlarmRequest>)` |
| 写入器 | `lib/domain/records/writers/todo_writer.dart` | `updateTodo`（要求 `recurrenceSpec`，`recurrenceRevision++`，关闭撤销窗口）、`create`、`confirmLegacyRecurrence`、`importRow`、`setCompletion`（重复需 `occurrenceId` → `TaskInstanceWriter.setCompletion`；非重复设 `completionReversibleUntil` `:310`，常量 `completionUndoWindow = 5s` `:264`）、`reorder`、`setParent`、`clearSyncState`、`applyRemote`、`applyRemoteTombstone`、`applyRemoteHardDelete`、`emptyTrash`（`:519`；永久删除流程 `:540-700`，`todos_dao.dart:350`、`event_writer.dart:126` 同有 `emptyTrash`）、`_invalidateAllocationsAfterCompletion`、`_deleteTaskAllocations/_deleteTaskInstanceStates`、`_resolveTaskAllocations` |
| 实例状态 | `lib/domain/records/writers/task_instance_writer.dart`、`lib/data/local/database/tables/task_instance_states_table.dart` | `TaskInstanceStates{syncId unique, todoSyncId, occurrenceId, status default 'completed', completedAt, unique(todoSyncId, occurrenceId)}` |
| 同步引擎 | `lib/domain/sync/sync_engine.dart`、`sync_applier.dart`、`sync_outbox.dart` | 见 §5 W4；`SyncOutbox.enqueueUpsert/enqueueDelete/enqueueDeletes/enqueueTagAssociationUpsert/Delete/captureDeletes/clearAll/_collapse/_ensureSyncId` |
| 服务端 LWW | `server/lib/src/sync/lww.dart` | `decideTombstoneVsUpsert`、`mergeFields` |
| 数据模型 | `lib/data/local/database/tables/todos_table.dart`、`app_database.dart`（schemaVersion 20、`_addColumnIfMissing` PRAGMA 守卫、`_markFirstCalendarDefault`）、`daos/todos_dao.dart`（`updateSortOrders`、`setParent`、`watchSubtasks`、`emptyTrash`） | 字段见 §3 D5 |
| 备份 | `lib/domain/services/backup_service.dart` | `exportData/exportZip/inspect/inspectZip/restoreZip/restoreFromJson/restoreData/BackupSummary` |
| 农历/节气 | `lib/domain/services/chinese_calendar_service.dart`（49 行） | `solarTerm`（`Lunar.getJie/getQi`）、`holiday(date)`（`HolidayUtil.getHolidayByYmd` → `HolidayMark{name, isWorkday}`，memoized）；**当前仅定义，无其它 `lib/` 引用** |
| NLP | `lib/domain/utils/r9_nlp.dart`（370 行）、`lib/ui/r9/composer_draft.dart:492`、`lib/ui/r9/pages/ai_proposal.dart:368` | `parseR9Nlp(text, {base, forEvent})`（`:148`）、`_isRealDate`（`:39`）、`_cnNumber`（`:135`）、正则见 `:57-103`、`R9NlpResult`（`:17`） |
| AI 排程 | `lib/domain/services/ai_scheduler_service.dart` | `computeBusyIntervals`、`computeFreeSlots(rangeStart, rangeEnd, busy, slotDuration 1h, startHour 9, endHour 18, maxSlots 10)` |
| Widget | `lib/infrastructure/platform/home_widget_service.dart`、`widget_command.dart`、`docs/WIDGETS.md` | snapshotVersion 5；`_actionCap 30 / _todosTodayCap 30 / inbox 30 / all 50 / _monthItemsCap 8`；`buildSnapshot/buildActionBlock/buildTodosBlock/monthCalendar/decodePendingTaps`；`WidgetCommand{commandId, action, target('todo'|'taskInstance'), todoId, todoSyncId?, occurrenceId?, sourceAllocationId?, at}`；`CommandExecutionResult{success, alreadyApplied, terminalInvalid, retryable}` |
| 到期语义 | `lib/domain/utils/due_semantics.dart` | `dueHasClock`、`dueKindFor`、`dueValueFor` |
| 依赖/忽略 | `pubspec.yaml` | `kalender ^0.17.0` 声明但 `lib/` 未发现引用；`rrule 0.2.18`、`rrule_generator`、`enough_icalendar 0.17`、`lunar 1.7.8`、`alarm 5.1.5`、`flutter_local_notifications 21`、`home_widget 0.9.2`、`drift 2.24`、`riverpod 2.6.1` |
| 文档 | `ROADMAP`、`DECISIONS.md`、`docs/DATA_CONTRACTS.md`、`docs/CONSTRAINTS.md`、`docs/WIDGETS.md`、`design/opendesign/v1-r9.1-2026-11-29/R9.1_SPEC.md`、`docs/superpowers/plans/2026-09-22-master-refactor-plan.md` | 关键声明：提醒为派生状态与平台 pending 集 diff；稳定 ID 不复用；预排预算每个提醒至少一个最近槽位再最早优先；贪睡独立槽位并在父/实例完成、跳过、删除、过期时撤销；widget 不直读 SQLite；快照版本化兼容旧版；`widget_command_<commandId>` 经正式 writer drain；重启/前台/同步重算；ROADMAP 承认移动端通知/闹钟/重启/动作未真机验证、后台同步未重建（前台触发 + 手动 Sync Now）；计划文档排除 番茄钟/复盘、CalDAV 导出层、E2EE；删除 workmanager 后台同步与客户端内 MCP |

### 10.4 验证方式与边界声明

1. **验证方式**：全部结论来自静态阅读——JADX 1.4.7 全量反编译输出 + 对 `TaskDBManager` 的 `--show-bad-code --no-inline-anonymous` 补反编译（`t25.java`）+ Windows `app.asar` 解包 JS 的定向阅读 + DaySpark 源码/文档阅读。未运行 Todo清单 Windows 应用或 Android APK；未运行 DaySpark 测试（本轮为只读对照）。
2. **服务端边界**：Todo清单的同步合并、报表生成、AI 接口、节假日下发、番茄同步均为**客户端可见行为 [B]**；本报告不据此断言其服务端实现质量，也不把它当作"已证实服务端设计"来推荐。
3. **R8 混淆边界**：JADX 1.4.7 全量反编译报 6 个错误（如 `TaskDBManager$25.run()` 默认失败、`RepeatLocalUtil` 主类缺失只剩 `$1`）；相关结论仅基于可读到的代码，已在文中标注位置。
4. **DaySpark 边界**：`kalender` 是否被间接使用仅检查了 `lib/` 的直接 import；"未发现 X"均指在 `lib/`、`docs/`、`l10n` 的阅读与 grep 范围内未找到，不排除非直接命名或由其它层实现。
5. **未修改任何 DaySpark 生产代码**；本目录下 `wave2\` 为分析草稿与反编译产物。

---

## 附录 A：12 个重点研究方向覆盖矩阵

| # | 方向 | 关键发现 | 分级 | 位置 |
|---|---|---|---|---|
| 1 | 任务数据模型 / 生命周期 / 状态 | DaySpark 类型化列与独立表优于 Todo清单 `standby_*` + JSON 字符串；Todo清单 `status` 三态生命周期（客户端可见）；DaySpark 保留自身模型 | —（保留）/ B | §5 W5、§2 T10、§3 D5 |
| 2 | 重复规则 / 实例生成 / 历史 / 边界 | F1/F3/F12；10 预设规则表；"不物化"结论；§8 R-01..R-22 | **S** | §2 T1/T2/T15、§6 N1/N2 |
| 3 | 多设备同步 / 离线 / 冲突 / 删除传播 | DaySpark 字段级 LWW + baseRev + 墓碑规则更优；Todo清单 expected-fields ack、导入检查点、游客迁移可吸收 | B（DaySpark 已优） | §2 T10、§5 W4、§8 S |
| 4 | 提醒调度 / 后台运行 / 崩溃恢复 | F2/F16（桌面不可达 + 移动真机未验证）；DaySpark 规划器/闹钟优于 Todo清单；"提醒自检"建议 | **S/A** | §2 T4、§3 D2/D11、§5 W2/W3 |
| 5 | 日期 / 时间 / 时区 / 跨日 / 过期 | Todo清单 `util/e.java` 规则（时刻移植 `L`、周几 `C`、周末 `K`、节假日 `I/w`）；DaySpark 时区/DST 更优；配置化窗口 | B | §2 T1/T3/T7、§5 W1/W14、§8 R-16..R-19 |
| 6 | 排序 / 拖拽 / 分类 / 标签 / 子任务 | Todo清单浮点 `task_sort` + 多维排序 + 每系列截断 + 子任务拆分结转；DaySpark 子任务/标签模型更优 | B | §2 T6/T7、§3 D8/D10、§5 W5/W12 |
| 7 | 番茄钟 / 专注计时与任务关联 | F6：Todo清单完整闭环；DaySpark 缺失（计划排除）；§7 L5 给 MVP 设计 | A | §2 T12、§4 L1、§7 L5 |
| 8 | 日历 / 时间规划 / 任务联动 | F7：系统日历只读叠加 + 可选镜像；DaySpark `computeFreeSlots` 确定性排程 + ICS 已有但无设备日历 | A | §2 T11、§3 D7、§7 L9 |
| 9 | 统计 / 完成率 / 历史 | F5：Todo清单服务端报表 DTO + 本地聚合 SQL + `snowAssess`；DaySpark 全无 → 本地聚合方案 | A | §2 T5、§3 D4/D5、§4 L2、§7 L4 |
| 10 | 桌面小组件 / 托盘 / 移动小组件 / 系统集成 | F15：Todo清单 Windows 多实例/置顶/托盘 + Android 6 widgets + 悬浮番茄；DaySpark 快照 + 命令幂等协议更严谨；桌面窗口管理可借鉴 | B | §2 T14、§5 W8、§3 D2 |
| 11 | 持久化 / 备份恢复 / 数据库迁移 / 性能 | DaySpark ZIP 备份按 `syncId` 重映射 + PRAGMA 守卫迁移更优；Todo清单 Excel 检查点与 7 天回收站可吸收；DaySpark 回收站无清理 | B | §2 T8/T9、§3 D9、§5 W6/W11、§6 N3/N8/N9 |
| 12 | UI / UX / 交互细节 / 成熟可用性 | 昨日顺延（T3/T4）；重复组最后一条提示（T2）；"最近"每系列最多 N 条；删除仅未完成；"校正/清空日历提醒"的可修复心理模型；NLP 建议 chips | A/B | §2 T2/T3/T4/T13、§3 D3/D6/D12 |

## 附录 B：局限与未证实事项

1. Todo清单服务端实现（同步合并、报表计算、AI 推理、节假日数据内容、番茄同步）均未可见；本报告只描述客户端如何调用与处理。
2. Todo清单 Windows 的重复任务创建是否对"本次/后续"有任何隐含处理仅在预设函数与存储层确认了"逐条 dispatch + 共享 repeatId"，未逐一阅读编辑弹窗的所有分支；Android 侧确认只有"整组（全部/仅未完成）+ 整组重建"两种。
3. Android 番茄计时器的倒计时状态机代码主要在混淆的 Activity/工具类中（`widget/ba.java` 等仅为门面），本报告只确认了数据模型、状态常量、悬浮窗服务、同步与接口，未逐行还原计时逻辑（对结论无影响）。
4. 农历某月缺"三十"时 `m.b(Lunar)` 换算的具体库行为未运行验证，DaySpark 实现时需自行定义并测试（§8 R-10）。
5. `lunar` 1.7.8 包内置节假日数据的覆盖年份未在本轮核对（未运行 Dart），依赖它之前需验证并设计刷新机制。
6. 桌面通知库的候选（`flutter_local_notifications` Windows 实现、`windows_notification`、`local_notifier`、`flutter_foreground_task`、`flutter_overlay_window`、`window_manager`、`tray_manager`、`excel`、`fl_chart` 等）的维护状态、当前版本能力与许可证需在选型时逐一验证；本报告仅提供候选与验证方向。
7. DaySpark 的 `rrule` 包是否已支持 `BYSETPOS/BYMONTH/WKST` 未探测；若要在 ICS 互操作中支持需先写探针测试。
8. 本轮未对 DaySpark 运行任何测试或静态分析器（如 `flutter analyze`/`dart test`），所有 DaySpark 结论来自源码与文档阅读。
