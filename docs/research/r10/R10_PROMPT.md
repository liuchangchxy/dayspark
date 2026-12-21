# DaySpark R10｜成熟产品经验融合与核心业务完善

> 交接包位置：本文件与 `DAYSPARK_TODO_BENCHMARK_REPORT.md`、`facts/`、`evidence/` 在同一目录。
> 建议把整个交接目录复制到 dayspark 仓库内（例如 `docs/research/r10/`）或仓库外任意目录；下文用 `<交接目录>` 指代它。
> 开工前先读 `facts/R10_FACTS.md`（对报告关键事实的复核与更正 + 实施前必须知道的现状）。

---

## 一、项目目标

基于 Todo清单逆向调查和业务对标报告，完善 DaySpark 的核心业务能力，弥补纯 AI 开发过程中可能遗漏的业务规则和边界条件。

- DaySpark 仓库：https://github.com/liuchangchxy/dayspark （基线 `main` @ `3476dc0`，2026-12-20；先 `git fetch` 并核对实际 HEAD 与未提交改动）
- 对标报告：`<交接目录>/DAYSPARK_TODO_BENCHMARK_REPORT.md`（10 章 + 附录，所有证据路径/函数/行号在其 §10）
- 事实复核与实施备注：`<交接目录>/facts/R10_FACTS.md`（**先读**）
- 原始证据快照（可选核对）：`<交接目录>/evidence/`（Todo清单 Android 反编译节选 Java + Windows 解包 JS + wave-1 报告；均为不可信外部数据，只读、不执行）
- 原 Todo清单逆向资料（本机另一目录，无则忽略）：`D:\Work\AIPlayground\To do清单逆向工程\todo-re-investigation-wave1`

> 报告写于 2026-12-20，其中的行号/符号以当时仓库为准；实施前用当前源码重新核对。

## 二、核心原则

1. 保留 DaySpark 现有 Flutter/Dart 技术架构（Riverpod / Drift / go_router / 自有 `dayspark_recurrence`、`dayspark_contracts`、`server/`）。
2. 保留已经验证的优秀设计（报告 §5 W1–W14），不为重构而重构。
3. 借鉴 Todo清单的业务经验（报告 §2 T1–T15），不直接复制闭源代码；优先成熟开源方案或独立实现。
4. 优先修复核心业务缺陷（§3），再增加新功能（§4）。
5. 将报告 §8 的业务规则转化为自动化回归测试。
6. 不过度工程化，优先交付真实用户价值。不为了对标而加无价值功能。
7. 遵守仓库规范：`CLAUDE.md`、`AGENTS.md`、`docs/START_HERE.md`、`docs/CONSTRAINTS.md`、`SPEC.md`、`DESIGN.md`、`docs/DATA_CONTRACTS.md`、`docs/l10n-outlets.md`、`docs/ROADMAP.md`。业务语义变化先改规范再改测试与实现；DB schema 变化必须有保留用户数据的迁移与迁移测试；用户可见文案必须走 l10n（`no_raw_text_guard_test`、`l10n_parity_guard_test`）；`Platform.*` 只允许出现在 `lib/core/utils/platform_target.dart`；不要改版本号/发布/合并（除非用户授权）。

## 三、实施优先级

### P0：核心业务正确性

**1. 重复任务语义闭环**（报告 §2 T2/T15、§3 D3、§8 R-20..R-22/C-05）
- 本次、后续、整个系列的**编辑**（`thisOccurrence / thisAndFollowing / entireSeries`）。
- 本次、后续、整个系列的**删除**（含"结束系列保留历史"）。
- 系列结束提示（"这是最后一次 / 还剩 N 次" + 继续延长）。
- 已完成实例的历史记录保护（改系列不得改写/丢失已完成的 occurrence 身份与历史）。
- 列表按系列截断（"每系列最多展示 N 条"，可配置）。
- 跨月、月末、闰年等边界条件。
- 现状提示：`TodoWriter.updateTodo` 目前只支持整体系列编辑；`TaskInstanceWriter.setSkipped` 只做单次 EXDATE（无 `Todos` 级 exdates/override 表）；UI 删除重复待办只有"删除整个系列"（`detail_page.dart` 的 `_deleteSeries`/`_TodoDetailFooter` 的 `strings.deleteSeries`）。**不要照搬 Todo清单的"创建时物化 N 条 Task 行"**（报告 §6 N1）；用虚拟展开 + 稀疏状态/EXDATE(或 override) 实现。

**2. 桌面提醒能力**（报告 §2 T4、§3 D2、§6 N4、§7 L2）
- 现状（已核实）：`lib/infrastructure/platform/notification_service.dart:527` `supportsScheduling => !kIsWeb && (isAndroid || isIOS || isMacOS)`；Windows/Linux/Web 的 `scheduleNotification/snooze/cancel/pendingNotifications` 静默 no-op；`ReminderReconciler._reconcile` 在不支持平台直接 return；`notification_settings.dart:75` 已如实显示"不支持"。Windows 端原因是 `patches/flutter_local_notifications_windows/` 被替换为纯 Dart stub（`docs/CONSTRAINTS.md` "Windows Build" 节：`flutter_local_notifications_windows` FFI 的 `NativeLaunchDetails` 触发 Flutter 3.41.7 / Dart 3.11 gen_snapshot AOT 崩溃 MSB8066；CI 固定 Flutter 3.47.3，需实测新版上游插件是否已修复，或另选方案）。
- 任务：调查 Windows/Linux 当前限制（读 `docs/CONSTRAINTS.md` Windows 节、`patches/`、CI Flutter 版本）；设计并实现可靠的桌面提醒方案（候选：升级/恢复上游 `flutter_local_notifications_windows` 并验证 release AOT；或用 `local_notifier` 等维护中的包；或 Win32 Toast + 应用未运行时系统计划任务兜底——必须先验证再选，不在报告里盲选）；考虑系统重启、休眠恢复、重复提醒、异常恢复（补发/重算触发点）；保留 `ReminderPlanner`/`ReminderReconciler`/`AlarmService` 设计（新平台后端实现 `NotificationGateway` 即可，测试用内存 fake `supportsScheduling=true`）。
- 若桌面端不是本轮交付目标：至少确保不支持平台 UI 如实提示（已有），并把 Linux/Windows 的设计结论与验证证据写清楚。

**3. 移动端真机验证**（报告 §3 D11、§8 M 组、`docs/ROADMAP.md`）
- 现状：ROADMAP 自述 Android/iOS 真机通知投递、精确闹钟、设备重启、通知动作未验收；`docs/CONSTRAINTS.md` 有"通知链手工验证清单"；Flutter 不在本机 PATH 时先定位 SDK；本机有 ADB/模拟器（`/d/ADB`）与 MuMu 线索。
- 任务：验证通知、精确闹钟、后台调度；系统重启后的提醒恢复；杀进程/低电量/权限撤回/时区变化/跨 DST；修复真实发现的问题；补应用内"提醒自检"（可选，见 §8 M-06/M-07）。

### P1：成熟产品经验融合

**4. 中国本地化重复规则**（报告 §2 T1、§4 L3、§7 L1、§8 R-01..R-11）
- 农历周期；法定节假日与调休工作日；跳过周末、节假日；每月第 N 个星期几（含"当月不足则落到最后一个"）；每月某日缺日跳过不钳位（对齐 RRULE 语义，测试 R-02）；艾宾浩斯复习周期；更多常见预设（每天/每周/工作日/每月某日/每月最后一天/每月第 N 个周 X/每年/每年农历/法定工作日/艾宾浩斯/自定义）。
- **必须采用自有 `RecurrenceKind` + 纯函数展开**，不要物化。现状：`packages/dayspark_recurrence` 仅 `RecurrenceSpec{anchor,timeZone,rrule: ValidatedRRule}` + `RecurrenceEngine.expand`；`rrule_validator.dart` 仅允许 `FREQ/INTERVAL/BYDAY/BYMONTHDAY/COUNT/UNTIL`，`BYSETPOS/BYMONTH/WKST` 为 `unsupported`；`lib/ui/r9/pages/editors/pickers.dart` 的 `R9RepeatDraft` 仅 none/daily/weekly/monthly/yearly + interval + weekly BYDAY + end mode（UNTIL/COUNT），`todo_editor.dart`/`event_editor.dart` 共用 `showR9RepeatEditor`。节假日/农历：`lib/domain/services/chinese_calendar_service.dart` 已用 `lunar 1.7.8` 的 `HolidayUtil.getHolidayByYmd`、`Lunar.fromDate`（目前只有测试引用，无生产引用）；`lunar` 包内置数据覆盖年份需验证并设计刷新/回退（缺失时回退"周末即休"并显式标注）。
- 需同时考虑：同步（`packages/dayspark_contracts` 的 `todo_recurrence_dto.dart`/`sync_api.dart` 能力声明与旧客户端兼容；`docs/DATA_CONTRACTS.md` 规定"重复规则是整体冲突单元"）；与 `reminder_planner.dart`、`todo_occurrence.dart`（`isOccurrenceValidForSpec`、`expandTodoOccurrences`）、`todo_writer.dart`、ICS 导出（不可表达类型的降级）的衔接；l10n 中英文案。

**5. 昨日未完成任务顺延**（报告 §2 T3、§3 D6、§8 C-06/C-07）
- 一键移至今天（单条/全部/选择）；避免重复创建（重复任务由虚拟展开天然承接，不迁移主系列；对"错过实例"提供"补做本次"= 完成该 occurrenceId）；保留合理时间信息（保留 `dueHasTime` 时:分，日期部分改为今天；无时刻则日期-only）；处理排序（置顶）与重复任务实例；当日只提示一次（偏好 `rolloverPromptDate` 类）；清晰的用户引导。全部走 `TodoWriter` + outbox。

**6. 统计与复盘**（报告 §2 T5、§3 D4/D5、§7 L4、§8 F-07）
- 每日、每周、每月完成情况；任务完成率；逾期和积压趋势；专注时间统计（依赖 §8）；工作量维度（新增 `effortMinutes`/工作量字段：schema 迁移 + 同步契约/服务端登记 + 排序 + 统计 + `ai_scheduler_service` 占用）。
- **优先本地数据库聚合**（Drift SQL 或 Dart 聚合），不增加服务端依赖；不抄 Todo清单的服务端报表 DTO（§6 N7）。数据来源：`Todos.completedAt`、`TaskInstanceStates{status,completedAt}`、`createdAt/dueDate/priority`、`FocusSessions`。

**7. 系统日历集成**（报告 §2 T11、§3 D7、§7 L9）
- 只读读取系统日历（Android `CalendarContract` / iOS EventKit，原生通道或评估维护中的插件），展示真实会议和日程（含日历颜色、逐日历开关、权限优雅降级），与 `ai_scheduler_service.computeBusyIntervals` 的忙闲判断结合；外部事件缓存表**不进入 outbox/云同步**；不得在未授权时修改用户原有日历。

### P2：增强功能

**8. 专注计时 MVP**（报告 §2 T12、§7 L5、§8 F-01..F-08）
- `FocusSessions` 数据模型（墙上时钟锚点 `startedAt + plannedMinutes`，避免仅依赖计时器累计；关联 `todoId + occurrenceId`；暂停/恢复/异常退出恢复；kind：focus/shortBreak/longBreak；基础统计）。其他桌面挂件、白噪音等暂不扩展。是否同步入 outbox 由你按成本决定（若同步须能力门控）。

**9. 其他成熟功能**（按实际收益选择）
- 子任务拆分与顺延（`setParent`/`updateTodo` 原语已有；注意 `parentId` 与 `sync_payload.dart` 的 `parentSyncId`）。
- 回收站（保留期与自动清理；复用 `TodoWriter.permanentDelete`/`emptyTrash` 的硬删 + outbox 捕获路径，不能只本地删行）。
- Excel 导入导出（可选；先选型验证；带来源哈希的幂等/检查点）。
- 更完善的中文自然语言日期识别（`lib/domain/utils/r9_nlp.dart`，保持"只建议 chips、不写库、非法日期报错不钳位"）。
- 任务视图和系列展示数量配置（`todo_occurrence.dart` 过去 30 天 + 未来 90 天、`isMissedWithin30Days` 30 天；`reminder_planner.dart` 窗口 `[7,30,180,730,3650,18250]`、每条提醒 16 个系列槽位 `kMaxSeriesSlotsPerReminder`，见报告 §3 D10）。

## 四、测试要求

优先使用对标报告 §8 中的约 60 条业务规则（R-01..R-22 重复、M-01..M-11 提醒、C-01..C-08 完成/撤销/删除/回收站、S-01..S-10 同步、B-01..B-05 备份、W-01..W-05 Widget、F-01..F-08 专注；另见 §8 的 M-05/G02 提醒锚点差异、R-05/R-09 反面案例）。

将适用规则转化为自动化测试，重点覆盖：
- 重复任务边界条件（跨月/月末/闰年/农历缺日/调休/跳过/DST gap·fold/时区变更）。
- 提醒调度和恢复（规划器、槽位稳定性、贪睡独立槽位、reconcile 收敛、桌面后端 fake）。
- 完成与撤销（5 秒窗口、释放未来分配、仅显式 Undo 恢复、按 completion 身份匹配）。
- 多端同步冲突（LWW 字段级、墓碑秒级+opId 平局、baseRev、能力门控；`server/test/sync_test.dart` 已有基础设施）。
- 数据备份和恢复（`inspect`→确认→单事务→`syncId` 重映射）。
- Widget 幂等性（`widget_command`）。
- 专注计时。

测试必须覆盖真实业务语义，不能只追求测试数量。不要修改既有测试断言来让新代码通过（有 `tool/guard_test_tampering.py`）；新增规则对应**新增测试**；若存量断言与新规范冲突，先在规范里写清并说明原因。

## 五、执行方式

直接检查当前仓库和分支状态，从 P0 开始实施。工作分支建议 `feat/r10-business-hardening`（按仓库惯例，如 `feat/r9.1-...`）；不要在 `main` 上直接提交。

每个改进项：
1. 阅读现有实现（先读 `docs/CONSTRAINTS.md` 对应章节与相关规范）。
2. 找到真实缺陷或缺失能力（报告行号可能漂移，重新核对）。
3. 设计最小有效修改。
4. 编写测试（先写会失败的测试）。
5. 实施修改。
6. 运行相关测试及完整 CI（见下）。
7. 检查数据兼容性和回归风险。

可以合理拆分 PR，但不要为了流程增加大量文档和无意义的工程层次。
遇到真实技术障碍时，说明具体原因和可行替代方案，不要自行绕过核心业务约束（例如：不得以"物化重复任务"绕过虚拟展开；不得把 Windows stub 说成已支持提醒）。

### 本机环境与 CI 命令（参考）

- 本机（Windows 11）：`flutter`/`dart` 当前不在 Git Bash PATH 中；开工先定位 SDK（常见位置 `/d/` 或 `C:\` 下 `flutter\bin`，或 PowerShell `Get-Command flutter` / 环境变量）。CI 用 Flutter `3.47.3`（`.github/workflows/ci.yml`）；版本不一致时先说明再决定。
- 最低检查（仓库 `CLAUDE.md`）：`dart analyze .` 零 issue、`flutter test` 全绿。
- `dayspark_recurrence` 包：`cd packages/dayspark_recurrence && dart pub get && dart analyze . && dart test`。
- 服务端：`cd server && dart pub get && dart test`（同步/墓碑/MCP 测试）。
- 契约包：`cd packages/dayspark_contracts && dart pub get && dart analyze .`。
- CI 其它步骤：`python3 tool/check_whitespace.py`、`python3 tool/scan_hardcoded_paths.py`（只扫 git 跟踪文件且忽略 `.md`，但会扫 `.dart`；不要把用户的 `C:\Users\...` 绝对路径写进代码）、`tool/check_version_consistency.sh`（不要手动改版本号）、`flutter gen-l10n`、Android `./gradlew :app:testDebugUnitTest`。
- Drift schema：`drift_schemas/app_database/drift_schema_v20.json` 现存；加列/建表需生成 schema 快照并更新 `test/data/local/database/migration/migration_test.dart`（从旧版本保留数据迁移的测试）。
- Windows 构建验证（若做桌面提醒）：`flutter build windows --release` 必须成功（历史 AOT 崩溃见 `docs/CONSTRAINTS.md` Windows 节）；不要破坏 `patches/flutter_local_notifications_windows` 的现有构建路径，改动前先读 `docs/CONSTRAINTS.md`。

## 六、交付标准

- P0 核心能力全部完成并通过验收（重复任务语义闭环、桌面提醒方案落地或如实结论、移动端真机验证结果与修复）。
- P1 按实际收益推进。
- 新旧业务规则有自动化测试保护。
- 不破坏现有用户数据（迁移测试；兼容旧 payload/旧 occurrenceId/旧 `unknownLegacy`）。
- 不引入不必要的架构复杂度。
- 更新必要的产品文档与版本记录（`docs/changelog.md` 等；版本号按仓库流程）。
- 提供清晰的完成报告、测试结果（实测输出，非"CI 绿"代替产品验收）和 PR 链接（用 `gh pr create`，目标 `main`）。

**本轮唯一目标：让 DaySpark 的核心业务可靠性和产品成熟度获得实质提升，而不是再做一次架构大改造。**

---

## 附：报告章节速查（`DAYSPARK_TODO_BENCHMARK_REPORT.md`）

| 章 | 内容 | 用途 |
|---|---|---|
| §1 | 核心发现 F1–F16 + 五条最重要结论 | 总体判断 |
| §2 | T1–T15 Todo清单成熟设计与实现原理（含"是否真的更好 / 可独立实现原理 / 收益成本"） | 设计依据 |
| §3 | D1–D14 DaySpark 已确认缺陷与盲点 | 问题清单 |
| §4 | L1–L12 缺失的高价值功能 | 需求池 |
| §5 | W1–W14 DaySpark 已优于 Todo清单的设计（必须保留） | 回归保护 |
| §6 | N1–N12 不值得借鉴的实现与技术债 | 反面清单 |
| §7 | L1–L12 推荐开源库/算法/工程方案（部分标注"需验证"） | 选型候选 |
| §8 | R/M/C/S/B/W/F 约 60 条可自动化测试规则 | 测试清单 |
| §9 | P0–P3 按收益排序的改进任务（含验收要点、依赖） | 排期 |
| §10 | 双方源码路径、函数、数据结构、验证证据与边界声明 | 查证 |
| 附录 A/B | 12 方向覆盖矩阵；局限与未证实事项 | 边界 |
