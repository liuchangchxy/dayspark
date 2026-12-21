# R10 事实复核与实施备注（写于 2026-12-21，交接前对 `dayspark` @ `3476dc0` 的只读复核）

> 本文件是对 `DAYSPARK_TODO_BENCHMARK_REPORT.md` 的**补充与更正**。两者冲突时以本文件（更新）为准；两者都与当前源码冲突时以当前源码为准。
> 报告写于 2026-12-20，本轮交接复核时仓库未改动（`git status` 干净）。

## 1. 更正报告中的若干表述

| 报告位置 | 报告原话（摘要） | 复核结论（2026-12-21，`dayspark` @ `3476dc0`） |
|---|---|---|
| §1 F7 / §2 T11 / §3 D7 / §10 | "`kalender` 在 pubspec 声明但 `lib/` 未发现 import" | **成立，且更彻底**：`grep -rn "kalender" lib test packages server --include=*.dart` 零命中；`pubspec.yaml:74` 仍有 `kalender: ^0.17.0`（`docs/CONSTRAINTS.md` 有"kalender 钉 0.17.x minor"约束；是否还有用需广搜 `Kalender`/间接导入，当前 `lib/domain/models/calendar_event_adapter.dart` 不导入 kalender）。`lib/ui` 现为自绘 R9 界面。 |
| §10 表 | `ChineseCalendarService` "当前仅定义，无其它 `lib/` 引用" | **仅 `test/domain/services/chinese_calendar_service_test.dart` 引用**，`lib/` 生产代码零引用。它已封装 `lunar 1.7.8` 的 `HolidayUtil.getHolidayByYmd`（测试已断言 2026-09-20 国庆调休上班、2026-10-01 休、2026-05-01 劳动节），**是本地化重复规则最直接的复用点**。其数据覆盖年份取决于 `lunar` 包版本，超出范围时 `HolidayUtil` 返回 null → 需按报告 R-07 回退"周末即休"并在 UI 标注。 |
| §1 F8 / §5 W1 | 隐含"DaySpark 引擎即全部" | 补充：`packages/dayspark_recurrence/lib/dayspark_recurrence.dart` 只有 `RecurrenceSpec`（`anchor{source start|due, value LocalDate|LocalDateTime}` + `timeZone` + `rule ValidatedRRule`）。`ValidatedRRule` 支持 `FREQ/INTERVAL/BYDAY/BYMONTHDAY/COUNT/UNTIL`，`BYSETPOS/BYMONTH/WKST` 为 `unsupported`；**现成能覆盖**：每月最后一天（`BYMONTHDAY=-1`）、每月第 N 个周 X（`BYDAY=3FR` 等，但"第 5 个不存在时落月末"由 `rrule` 库按 RFC 语义=跳过该月，与 Todo清单"减 7 天"不同，需要产品决策写进测试）、工作日（`BYDAY=MO,TU,WE,TH,FR`，**不含调休/法定节假日**）。**不能覆盖**：农历、法定工作日（调休）、跳过法定节假日/周末修饰、艾宾浩斯、每月某日缺日时的"跳过而不钳位"（rrule 库对 `BYMONTHDAY=31` 在 2 月通常跳过——需写探针测试确认，报告 R-02 要求如此）。 |
| §2 T1 提到的 UI 现状 | 未细述 | 补充：`todo_editor.dart` 与 `event_editor.dart` 共用 `lib/ui/r9/pages/editors/pickers.dart` 的 `showR9RepeatEditor`；`R9RepeatDraft` 只有 `none/daily/weekly/monthly/yearly`、`interval`（1..30）、weekly `BYDAY`、`endMode{never,onDate,afterCount}`；遇到不支持的规则显示为 `unsupportedRule` 并锁定（`lockUnsupported`）。`todo_editor._pickRepeat` 传 `lockUnsupported: false`、保存时 `replaceRecurrence: !_unknownLegacy`。新增重复种类需要同时扩展 `R9RepeatDraft`、`_RepeatDialog`、`_buildSpec`、`TodoRecurrence`、`TodoRecurrenceDto`、`isOccurrenceValidForSpec`、`reminder_planner`、`trigger SUMMARY` 等。 |
| §3 D3 | "未发现本次/后续/整个系列编辑；删除只有整个系列" | **成立**。复核证据：`lib/ui/r9/pages/detail_page.dart:1674,1822,2268,2518`（重复待办删除= `strings.deleteSeries` → `deleteTodoProvider` → `TodoWriter.softDelete` 整行）；`todo_editor.dart` 编辑重复任务走 `updateTodoProvider` + `recurrenceSpec`（整体系列）；`task_instance_writer.dart` 仅有 `setCompletion` 与 `setSkipped`（单次 EXDATE 的稀疏实现：`TaskInstanceStates.status='skipped'`）。Todo 没有 `exdates` 列（只有 `Events.exdates`）。 |
| §3 D2 | 桌面不可达 | **成立**，补充实现背景：`patches/flutter_local_notifications_windows/` 是 `version: 3.0.0-stub` 的纯 Dart 实现（`patches/flutter_local_notifications_windows/lib/flutter_local_notifications_windows.dart`：`initialize => false`、`zonedSchedule/show/pendingNotificationRequests => 空`、`isValidXml => false`），经 `pubspec.yaml:123-124` 的 `dependency_overrides` 接入；原因是 `docs/CONSTRAINTS.md` "Windows Build / Windows release AOT 崩溃"条目（Flutter 3.41.7 / Dart 3.11 gen_snapshot 对 `NativeLaunchDetails` FFI struct 崩溃 MSB8066）。CI 现用 Flutter `3.47.3`（`.github/workflows/ci.yml:29` 等）。`notification_service.dart:100-177` 的 `init()` 已构造 `linuxSettings` 与 `windowsSettings` 并传给插件，但被 stub/平台限制吞掉。 |
| §8 M-05 / §5 W2 | "G02 已知差异点" | 代码注释位于 `lib/domain/records/reminder_planner.dart:471-515` `_todoOccurrenceDue`：due-anchored 的 DATE 用 `due` 的时:分拼到名义日期；DATE-TIME 用引擎解析的 `occurrence.resolvedStartInstant.toLocal()`（注释称避免按设备时区重建）；start-anchored 且 due 不同则 `due - start` 的差值平移到 occurrence。**这是被注释说明为有意行为的实现，不是已确认 bug**；R10 应补测试锁定这三种情况（含跨时区设备）。 |

## 2. 报告之外、实施前必须知道的现状事实（均已复核）

### 2.1 重复任务与写入器
- `lib/domain/records/writers/todo_writer.dart`：
  - `updateTodo(db, tx, id, data, {recurrenceSpec, replaceRecurrence=false})`：重复任务的 `rrule/startDate/dueDate` 变化必须 `replaceRecurrence: true` 且带完整 `recurrenceSpec`；否则抛 `StateError`；`recurrenceRevision` 递增；非 recurrence 字段修改走普通 `data`。
  - `create`：带 `rrule` 必须带 `recurrenceSpec`。
  - `setCompletion`：重复 Todo 完成必须带 `occurrenceId` → 委托 `TaskInstanceWriter.setCompletion`；非重复完成且释放了未来 `TaskAllocations` 时写 `completionReversibleUntil = now + 5s`；显式 Undo（`restoreReleasedAllocations: true`）按 `completedAt` 身份恢复。
  - `softDelete` 级联子孙并写 `deletedAt`；`restore` 连带恢复父/子；`permanentDelete`/`emptyTrash` 硬删并 `captureDeletes/enqueueDeletes`（分配、实例状态、todo）。
  - `applyRemote`/`applyRemoteTombstone`/`applyRemoteHardDelete` 是同步落地入口；新增列必须在这些路径与 `sync_applier.dart` 一致处理。
  - `TodoRecurrence.fromTodo` 对字段组合**严格校验**（部分持久化抛 `FormatException`）；新增 `recurrenceKind` 等列必须同步改 `TodoRecurrence`、`recurrenceColumns()`、`toJson/fromWire`、`TodoRecurrenceDto`（`packages/dayspark_contracts/lib/src/todo_recurrence_dto.dart` 的 `RecurrenceSpecDto` 只允许键 `{anchor,timeZone,rrule}`，`TodoRecurrenceDto.fromTodoPayload` 只允许 `{recurrenceSpec,recurrenceRevision,recurrenceLegacyState}`，且未知键/缺键会抛 `FormatException` —— **格式加键是破坏性的**，需新能力门控或新字段名）。
  - `lib/domain/sync/sync_payload.dart:30-48`：`dirtyFields` 一旦检测到 recurrence 三键任一变化就三键一起发；`todoToPayload` 字段列表在 `:88-130` 附近（`calendarSyncId, summary, dueDate, dueHasTime, startDate, priority, status, description, rrule, completedAt, completionReversibleUntil, percentComplete, deletedAt, createdAt, updatedAt, sortOrder, parentSyncId, ...`）。
- `lib/domain/records/writers/task_instance_writer.dart`：`setCompletion`、`setSkipped` 都要求 `TodoRecurrence.fromTodo(todo).spec != null` 且 `isOccurrenceValidForSpec(spec, occurrenceId)`；`TaskInstanceStates.syncId = taskInstanceStateRecordId(todo.syncId, occurrenceId)`；完成会 `_invalidateAllocations`（只处理同 `todoId + occurrenceId` 的 active 分配）。
- `packages/dayspark_recurrence/lib/src/identity.dart`：`OccurrenceId.forNominal`：DATE → `v2:DATE:YYYY-MM-DD`；DATE-TIME → `v1:DT:<canonical>@<IANA>`。本地化重复若用 DATE 类型，ID 可复用 `forNominal(LocalDate, tz)`（DATE 不含时区）。
- `packages/dayspark_recurrence/lib/dayspark_recurrence.dart` 顶层 `isOccurrenceValidForSpec(spec, occurrenceId)`：用 `RecurrenceEngine().expand(spec, window=±2/3 天, limit: 10000)` 判断 occurrence 是否仍属于系列——新增 `RecurrenceKind` 时它是核心校验点。
- `lib/domain/records/todo_recurrence.dart`：`TodoRecurrenceLegacyState{knownZoned, unknownLegacy}`；`LegacyRecurrenceEvidence` 校验来源枚举固定（`ics/legacyApp/sync`）。

### 2.2 重复展开与提醒
- `lib/domain/records/todo_occurrence.dart`：`expandTodoOccurrences(todo, {startInclusive, endExclusive, maxOccurrences=100})` → `TodoOccurrenceExpansion{status: expanded|notRecurring|requiresLegacyConfirmation|unsupported, occurrences}`；`loadOccurrencePage` 第 1 页 = 过去 30 自然日 + 未来 90 天（`endExclusive: civilDateAddDays(today, 91)`），每页 30 天；`projectTodoOccurrenceStates` 只查窗口内 occurrence 的稀疏状态；`TodoOccurrenceStateProjection{occurrence, status}`。
- `lib/domain/records/reminder_planner.dart`：`ReminderPlanner.plan({todos, events, reminders, instanceStates, now, budget, strings})` 纯函数；重复提醒窗口逐级 `[7,30,180,730,3650,18250]` 天增长（`:237`），`maxOccurrences: 200`（`:240-244`）；`kMaxSeriesSlotsPerReminder = 16`（`lib/infrastructure/platform/notification_gateway.dart:241`），`kReminderSlotStride = 17`，`seriesSlotId = reminderId*17+rank`，`snoozeSlotId = reminderId*17+16`，`kMaxReminderId = (0x7FFFFFFF-16)~/17`；`platformNotificationBudget()`：Android 128 / iOS·macOS 56 / 其它 0（`:11-16`）。
- `lib/domain/records/reminder_reconciler.dart`：`reconcileAll()` 串行队列；`_reconcile` 在不支持平台直接 return（`:65`）；未授权（notGranted）时取消全部 pending；先校验贪睡再规划系列；`reconcileAll` 触发点：`lib/domain/providers/record_bus_provider.dart:25`（记录写入后）、`lib/ui/r9/pages/settings/data_settings.dart:238`、`lib/ui/r9/shell.dart:308` 与 `:332`。**未发现进程内周期 Timer 推进**（与 ROADMAP "无进程内推进计时器，重启/回前台/同步批次都重新收敛"一致）——做桌面/滚动预排期时注意需要重新触发点（例如下次最早 fireAt 后的定时 reconcile，或应用生命周期/系统调度）。
- `lib/infrastructure/platform/notification_service.dart:527`：`supportsScheduling => !kIsWeb && (isAndroid || isIOS || isMacOS)`；`notification_settings.dart:75` 用 `NotificationService().supportsScheduling` 显示"不可用"；`_scheduleMode()` 精确闹钟不可用时降级 `inexactAllowWhileIdle`。
- `lib/infrastructure/platform/alarm_service.dart`：`_supported => isNativeMobile || debugForceNative`（仅移动端）；`AlarmRequest{id,dateTime,title,body}`；`AlarmBackend` 可替换；`reconcile(List<AlarmRequest>)`。

### 2.3 同步契约与服务端
- `packages/dayspark_contracts/lib/src/sync_api.dart`：`SyncCapability.taskAllocationV1='task_allocation_v1'`、`todoRecurrenceV1='todo_recurrence_v1'`、`taskInstanceStateV1='task_instance_state_v1'`、`reminderTagAttachmentV1='reminder_tag_attachment_v1'`、`calendarV1='calendar_v1'`。
- `server/lib/src/routes/sync.dart:28-32` 声明上述能力；`:72,83,94` 按能力拒绝旧客户端 push 新类型。`server/lib/src/sync/lww.dart` 的 `decideTombstoneVsUpsert`/`mergeFields`；`server/lib/src/data/record_writer.dart`；测试 `server/test/sync_test.dart` 等。
- 新增同步字段/记录类型：改 `dayspark_contracts`（DTO/能力）→ `server`（routes/record_writer/DB schema；`server/lib/src/schema.dart`、`db.dart`）→ 客户端 `sync_payload.dart`/`sync_applier.dart`/`sync_engine.dart`。`docs/DATA_CONTRACTS.md` 是权威契约，先改它。
- `server/lib/src/mcp/` 有 MCP 工具；若新字段影响任务查询/写入，检查 `test/mcp_*`。

### 2.4 数据与迁移
- `lib/data/local/database/app_database.dart:49` `schemaVersion => 20`；`onUpgrade` 用 `_addColumnIfMissing`（`PRAGMA table_info`）；已有 `drift_schemas/app_database/drift_schema_v20.json`；迁移测试：`test/data/local/database/migration/migration_test.dart`（从 v1 建库）、`test/drift/app_database/migration_test.dart`。
- 表文件在 `lib/data/local/database/tables/`：`attachments_table.dart, calendars_table.dart, event_tags_table.dart, events_table.dart, reminders_table.dart, sync_outbox_table.dart, tags_table.dart, task_allocations_table.dart, task_instance_states_table.dart, todo_tags_table.dart, todos_table.dart`。`Events` 有 `exdates`（文本列），`Todos` **没有**。
- `Todos` 列（`todos_table.dart`）：`id, calendarId, summary, dueDate, dueHasTime, completionReversibleUntil, startDate, priority, status('NEEDS-ACTION'), description, rrule, recurrenceAnchorSource, recurrenceValueType, recurrenceAnchorValue, recurrenceTimeZone, recurrenceRule, recurrenceLegacyState, recurrenceEvidence, recurrenceRevision, completedAt, percentComplete, createdAt, updatedAt, deletedAt, sortOrder, parentId, syncId, icsUid, serverRev`。无工作量/专注/统计字段。
- `Reminders{id, parentType, parentId, triggerTime, offsetSeconds, isTriggered, syncId, parentSyncId, serverRev}`。

### 2.5 其他相关模块（位置）
- 设置：`lib/ui/r9/pages/settings/{about,account,ai,appearance,calendar,data,general,notification,tag,todo,trash}_settings.dart`；`lib/domain/providers/todos_ui_prefs_provider.dart`。
- 页面：`lib/ui/r9/pages/{today_page,todo_page,calendar_page,detail_page,composer,ai_page,ai_proposal,ai_review,me_page,search_page,planning_panel,sheets}.dart`、`editors/{todo_editor,event_editor,pickers}.dart`。
- 文案：`lib/l10n/r9_editor_strings.dart`（`String get repeatDaily => zh ? '每天' : 'Every day';` 风格，`zh` 由 locale 决定）、`r9_date_strings.dart`、`r9_settings_strings.dart`、`r9_calendar_strings.dart`、`r9_ai_strings.dart`、`r9_me_strings.dart`、`app_zh.arb/app_en.arb`（键集必须一致，`test/architecture/l10n_parity_guard_test.dart`；`lib/` 内不得出现面向用户的中文字面量，`test/architecture/no_raw_text_guard_test.dart` 白名单在测试内）。
- AI 排程：`lib/domain/services/ai_scheduler_service.dart`（`computeBusyIntervals`、`computeFreeSlots(..., slotDuration 1h, startHour 9, endHour 18, maxSlots 10)`）；`lib/domain/providers/ai_scheduler_provider.dart`、`task_allocations_provider.dart`。
- 备份额外：`lib/domain/services/ics_service.dart`、`ical/`；`lib/core/utils/platform_target.dart` 提供 `isAndroid/isIOS/isNativeMobile/isWindows/isMacOS`（`Platform.*` 唯一读点）。
- 已有研究：`research/todo-qingdan/Todo清单-功能复刻说明书.md`（2026-10-02 基于截图的 UI 功能规格，**不是代码/业务规则权威**）、`接续-待办重做.md`、`待截清单.md`。`.gitignore:93-97` 忽略 `research/todo-qingdan/{screenshots,tools/scratch,tools/*.png,docs/,tools/*.md}`。
- `docs/ROADMAP.md` 当前阶段：PR #124 R9.1 收口；已知问题：Android/iOS 真机通知/精确闹钟/重启/动作未验收；后台同步未重建（前台触发 + 手动 Sync Now）；Windows Android 验收与 APK 构建优先派到 Windows 环境。`docs/changelog.md` 最新 v0.34.0+34。

### 2.6 CI 与检查（`.github/workflows/ci.yml`）
- 顺序：`python3 tool/check_whitespace.py` → `python3 tool/scan_hardcoded_paths.py` → `tool/check_version_consistency.sh [--selftest]` → `bash tool/check_apk_signer.sh --selftest` → Flutter `3.47.3` → `flutter pub get`（以及 `packages/dayspark_contracts`、`server`、`tool/mcp_stdio_wrapper`、`tool/dayspark_cli` 的 `dart pub get`）→ `packages/dayspark_recurrence`: `dart analyze .` + `dart test` → `flutter gen-l10n` → `flutter analyze` → `flutter test` → Java 17 → `flutter build apk --debug --config-only` → `android: ./gradlew :app:testDebugUnitTest`。随后 iOS simulator、其它平台 job（见文件）。
- `tool/scan_hardcoded_paths.py` 只扫 git 跟踪文件，忽略 `.md` 及若干扩展名，但 `.dart` 中不得出现 `C:\Users\...`、`/home/xxx/` 等。
- `tool/guard_test_tampering.py` 在 `scripts/setup-hooks.sh` 里作为钩子运行，检查 diff 中删除/改动既有断言；新测试用新增文件，不改旧断言。
- 既有测试分布（便于找落脚点）：`test/domain/records/{todo_recurrence_writer_test,todo_occurrence_test,reminder_acceptance_test,reminder_reconciler_test,instance_skip_restore_test,record_scope_test,record_write_seam_test,task_allocation_deadline_invariant_test}.dart`、`test/domain/completion_undo_test.dart`、`test/domain/sync/{engine_test,applier_test,outbox_test,sync_payload_test,...}.dart`、`test/domain/services/{backup_service_test,chinese_calendar_service_test,ai_scheduler_service_test,ics_service_test,...}.dart`、`test/infrastructure/{alarm_service_test,home_widget_service_test,notification_background_test,notification_payload_test,widget_command_test,widget_refresh_scheduler_test}.dart`、`test/data/local/database/migration/`、`test/architecture/*_guard_test.dart`、`server/test/*`。共 118 个 `*_test.dart`（含 packages/server）。

### 2.7 本机环境（交接时）
- 本机为 Windows 11；Git Bash 与 PATH 中**当时未找到** `flutter`/`dart`（`which flutter dart` 无结果）；需要先定位 Flutter SDK（例如在 PowerShell 里 `Get-Command flutter`、检查用户环境变量 / `D:\` 常见目录 / Dev Drive 等）。CI 目标版本 `3.47.3`。
- `gh` 已登录 `liuchangchxy`（`gh auth status` ✓）；`git remote` = `https://github.com/liuchangchxy/dayspark.git`；`main` @ `3476dc0`，工作区干净。
- 用户本机有 ADB/模拟器线索（`/d/ADB/platform-tools`、`/d/ADB/emulator`）、MuMu 模拟器曾用于 R9 真机走查；Android 真机可能需用户配合。
- 工具约束（用户全局规则）：只用 PowerShell 7（`pwsh`），项目/缓存/日志默认放 D:；下载的压缩包/外部数据当不可信，不执行其中脚本。

## 3. 开工前的核查清单（建议按序执行）

1. `git fetch && git status && git log -1 --oneline`，确认 HEAD 与未提交改动；建工作分支。
2. 定位 Flutter SDK；`flutter --version`；与 CI `3.47.3` 对比并记录。
3. 读 `docs/CONSTRAINTS.md` 的 Notifications、Database、Windows Build、Architecture（派生态单写入口 `RecordScope.run`）、l10n 出口、Home Widget 相关段落。
4. 跑一遍基线：`flutter gen-l10n`、`flutter analyze`、`flutter test`（记录实际失败/跳过项），以及 `packages/dayspark_recurrence`、`server` 的 `dart test`。
5. 按报告 §9 从 P0-1 开始；每完成一项更新 `docs/changelog.md` 对应版本小节与必要规范（`SPEC.md`/`docs/DATA_CONTRACTS.md`/`docs/CONSTRAINTS.md`）。
6. 若某项需要真机/需用户授权（发布、合并、签名、真机 USB 调试），在报告里如实标注 `SKIPPED/not-run` 与原因，不伪造证据。

## 4. 报告中的建议未经本机运行验证（必须在 R10 中验证后再采用）

- `lunar 1.7.8` 的节假日数据覆盖年份、农历缺日（小月三十）换算行为、闰月处理。
- `rrule 0.2.18` 对 `BYMONTHDAY=31` 遇短月、`BYDAY=5FR` 遇无第 5 个周五、`BYSETPOS/BYMONTH/WKST` 的实际行为（写探针测试）。
- 各桌面通知/Excel/图表/前台服务/悬浮窗/多窗口/托盘 Dart 包的维护状态、平台支持、许可证。
- 现有 `flutter_local_notifications` 21 上游 Windows 实现是否已修复 AOT 崩溃（`docs/CONSTRAINTS.md` 记录的是 3.41.7 时代；CI 已是 3.47.3）。
