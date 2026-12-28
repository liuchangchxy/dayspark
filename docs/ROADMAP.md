# DaySpark 当前状态与待办

本文件记录当前状态和待办，不重复维护产品规则。产品、设计和工程入口见 [START_HERE](START_HERE.md)。

## 当前阶段

**R10：正式产品质量收口（`v0.36.0`，2026-12-22 起）。** 主分支 `main` 已发布 `v0.36.0`（合并提交 `d55c74ca`），CI 与 Release 工作流均通过。本轮冻结新功能扩张：不启动 P2 `FocusSessions`，不重启旧功能 PR；唯一主线是按真实用户流程完成产品验收，并集中修复阻塞正式可用的问题。项目真实状态以本文件与 [验收记录](evidence/r10-product-closure-2026-12-22.md) 为准。

### 2026-12-28 同步方式方向决策、自备存储实现与真机验收

- **方向拍板**：基于 2026-12-26 调研讨论与 2026-12-28 拍板，确立「自备存储（WebDAV / S3 兼容）为无中心首选，自托管 `server/` 降级为可选模式，中继/隧道为备选，消费网盘不优先」（决策见 `DECISIONS.md` `[2026-12-28]`，对比与状态见 [cloud-sync-providers.md](cloud-sync-providers.md)）。
- **已实现与提交**：
  - 共享 LWW 仲裁：`9691256b`（`packages/dayspark_contracts/lib/src/lww.dart`，服务端与客户端共用）。
  - WebDAV Provider + E2E 加密：`60219010`（`CloudSyncSource.webdav`，`isWired=true`，`pointycastle` AES-256-GCM + PBKDF2，条件写 `If-Match`/`If-None-Match` + 412 重试，单文档 `/dayspark/state.json`，本地 HTTP 桩 E2E）。
  - S3 兼容 Provider：`eee4d9d4`（`CloudSyncSource.s3`，`isWired=true`，`aws_common` + `aws_signature_v4` 纯 Dart SigV4，复用 `CloudSyncEngine`/`CloudStateCipher`，`<prefix>/dayspark/state.json`，`If-Match`/`If-None-Match` + 写前 `HEAD` ETag 兜底；本地 moto 5.2.7 实测原生强制条件写）。
  - 后台同步重建与云盘互斥：`c2fcfaed` / `bca794b5`（`workmanager ^0.9.0`，仅服务自托管 `SyncEngine`；云盘源激活时自动取消并跳过）。
  - 自动化验证：`test/domain/sync/cloud/` 56 项通过、全量 `flutter test` 1566 项通过（本地证据 `.local/webdav-3392-20261228-2315/`、`.local/s3-3492-20261228-2330/`，不随仓库分发）。
- **真机双设备与后台同步验收**：本地证据 `.local/sync-accept-20261228-2355/REPORT.md`（不随仓库分发；被测提交 `bca794b5`，自托管 server + Windows 桌面 Debug + MuMu Android 15 Debug）。
  - **PASS 范围**：基础双设备同步（SSE A→B ~29ms、B→A ~86ms）、断网入队与自动重连（以停/启自托管 server 代替桥接模拟器飞行模式）、字段级 LWW 冲突合并（C1 PASS；C2 双端同为墓碑）、600 条大收件箱分页拉取（2.96s）、回前台补同步、重建 Debug APK 后的 WorkManager 后台 Isolate 冷唤醒拉取（含 401 自动 refresh）及 WebDAV / 登出互斥门控。
  - **已知观察**：① 预建旧 `--no-pub` APK 的 `GeneratedPluginRegistrant.java` 缺 `WorkmanagerPlugin` 注册导致初次 F 项 FAIL，执行 `flutter build apk --debug` 重建后 PASS（新增原生插件后避免带 `--no-pub` 构建）；② 基线 `_baselineSweep` 按 DS-001 仅扫描 `sync_id IS NULL` 行，已带 `sync_id` 且无 outbox 的历史记录不会自动上传；③ C2 墓碑态在双端一致（`deleted=1, rev=3`），但本地缓存 `status`/`deleted_at` 快照不完全字节相等（`dc1acd43` 已收敛已删行 `deletedAt`/`updatedAt` 为服务端墓碑时间戳并补 `applier_test.dart` 回归，VM 通过、真机双端未复测）。
- **待办与限制**：真实云厂商 API 联调（AWS S3 / R2 / OSS / COS / 七牛）及外部 WebDAV（Nextcloud / 坚果云 / AList）均未验证，需账号密钥（`human_required`，见 [DEPLOY.md](DEPLOY.md) §8）；六家消费网盘枚举未接线，client ID 与审核属 `human_required`；中继/隧道远程访问待评估（任务 `01a2afeb-35c0`）；WebDAV/S3 后台唤醒不在当前范围（已按现状定案：后台唤醒仅限自托管 Server）；S3 `forcePathStyle` 高级开关与单账号附件配额 `MAX_USER_ATTACHMENT_BYTES` 已实现（`5c7c8f78`，VM 测试通过；真实厂商联调未验证）；搜索大库 50k 查询优化已实现（`211783fc`，宿主实测 DB 中位 14–23ms，Android 真机端到端待复核）；iOS `BGAppRefreshTask` 真机唤醒（需 Mac）与 Android Doze 自然批处理唤醒未测；`r9_workspace_dock_order` 为本地偏好未跨端同步（r13 §7.3）。

### 2026-12-28 安全加固、精确闹钟降级、Web 离线与稳定性修复（分支 `t3/fix-todo-space-filter-r13`，尚未 push）

- **Server 安全加固方案 A（`9d5038ed` + `ea193344`）**：默认关闭开放注册（`POST /auth/register` 返回 `403 registration_disabled`，需 `ALLOW_OPEN_REGISTER=1` 开启）；`REQUIRE_JWT_SECRET=1` 优先；限流（`register` 5/h、`login` 10/min、`refresh` 30/min、`oauth/register` 5/min，返回 `429` + `Retry-After`）；SSE 连接上限（全局 100 / 单用户 5，超限 `429`）；`TRUSTED_PROXIES` 解析 `X-Forwarded-For`（默认仅信对端地址）；`docker-compose.yml` 透传安全变量；`DEPLOY.md` 已补首次注册指引。验证：`server` 335/335、`dayspark_contracts` 66/66 PASS（`.local/sec-followup-20261228/`）。
- **精确闹钟权限方案 A（`17a36aa1`）**：`AndroidManifest.xml` 仅保留 `SCHEDULE_EXACT_ALARM`（以 `tools:node="remove"` 移除插件声明的 `USE_EXACT_ALARM`）；权限不可用时不排程提醒响铃并降级为普通通知；设置页复用权限提示与跳转按钮。MuMu Android 15 复验 PASS（`.local/alarm-verify-20261228/NOTES.txt`）：拒绝时提示权限且开关保持 `false`；授权后排程 48 条 `gdelataillade` 精确闹钟并取消普通通知；撤权冷启后不排精确闹钟、降级普通通知（`scheduled_notifications.xml` 144 条）；恢复授权后重排 48 条。
- **Web 离线 SW 与 CI 接入（`0afeb796` + `8923e9e8`）**：新增 `tool/build_web_sw.mjs`（Workbox 预缓存 31 文件 / 27.74 MiB，生成 `sw.js` 与 `sw-manifest.json`），`_build-web.yml` 已接入 SW 生成步骤（`.local/web-ci-20261228/verification.txt`）。Playwright `offline.spec.ts` 在本地 Chromium/Edge 与 Firefox PASS（`.local/web-offline-20261228/`）；Mac 真实 Safari 27.3.1 首屏与 SW 注册/停服后刷新渲染 PASS，但鼠标/键盘输入被 macOS TCC 全部拦截（辅助功能/远程自动化未授权，未改系统设置），交互与离线写入按裁定转 `human_required`（需开启 Safari 开发菜单 Allow remote automation 或辅助功能授权或人工点测）；同引擎 Playwright WebKit 27.2 已 PASS 7 项交互/离线流程（仅作补证，不能替代真实 Safari）。
- **备份与恢复修复（`f7cbb4de`）**：备份摘要 `unfinishedTodos` 排除回收站/已完成/已取消项，新增 `trashedTodos`；恢复期间暂停自动系统日历镜像并在提交后合并对账；全新空库复用未使用种子日历且不按名称删除用户日历；保留 `unknownLegacy` 规则状态（`.local/backup-fix-20261228/real_copy_verify.txt`）。
- **系统日历镜像隔离与批处理（`11ba5f11`）**：引入 `AppDatabase.isTesting` + 默认平台通道短路 + `systemCalendarMirrorDisabledProvider` 隔离测试；tabular / ICS / backup 导入经 `SystemCalendarSyncGate` 合并对账；每批 100 条让出、可中断续跑且失败重试不截断；外部日历保持只读不触碰。VM 全量测试 1584/1584 PASS（`.local/cal-mirror-20261228/full_test.log`）；MuMu 真机大备份导入端到端未做。
- **复用重构与文档定位（`f3e6a87a` / `04faeae7` / `2f1944ed` / `38781617` / `7631fd3a`）**：RRULE 编辑器与日期标签复用共享原始解析；SSE 与同步引擎共享指数退避延时 helper；`docs/l10n-outlets.md` 登记 R9 双轨出口与 ARB-first 规则；`pin_hasher.dart` 改用已有 `pointycastle`；`README.md` 定位改为本地优先、自备存储首选（自托管可选），`DEPLOY.md` §8 新增 5 家 S3 与 3 家 WebDAV 自测矩阵（均未验证）。
- **已关闭 / 不做项**：中文模糊匹配（决策不做，关闭）；测试数据处置（裁定全部保留，关闭）；通知调度后台唤醒仅限自托管 Server（WebDAV/S3 云盘源不支持，已按现状定案）。
- **S3 开关与附件配额、搜索 50k 优化（`5c7c8f78` / `211783fc`）**：设置页 S3 高级「路径样式访问」开关（默认开启，读取/测试/保存/清除全链路，修复重建丢 `false` 与清除回弹）；服务端 `MAX_USER_ATTACHMENT_BYTES` 单账号配额（默认 1 GiB，上传原子检查 413 保留已有、`DELETE` 释放、账号隔离，`allowOpenRegister` 仍默认关闭，`server` 341/341）；搜索预解析日历/标签 + 原生 ASCII `LIKE`，50k 宿主 DB 中位 14–23ms（含 debounce 估算 134–143ms），Android 真机端到端未复测。
- **复用重构与次要观察修复（`f3e6a87a` / `04faeae7` / `2f1944ed` / `38781617` / `a434b542`..`cd367686`）**：日期型截止与全天日程跨时区保持民用日（UTC 民用日零点编码，`DATA_CONTRACTS.md` 已记录）；DS-001 登录提示明确历史上传边界；诊断页回前台刷新并区分实际可送达；设置/诊断/日历顶栏 1.6× 不截断；NLP 建议条残留修复；`WIDGETS.md` 6 条差异对齐；macOS Widget 构建号随 `FLUTTER_BUILD_*`（静态核验待 Mac 复验）；搜索框下伸部内边距；`dart analyze lib test` 0 issue。
- **真机与模拟器补验（`8066` / `1898067c` / `84d4` / `81d3`）**：Windows 桌面鼠标拖动/缩放/重启持久化 PASS，发现并修复 Esc 不可取消与月/周视图溢出（`1898067c` 单测 12/12）；MuMu Android 15 竖屏无时间网格（拖动/边缘缩放 SKIPPED），编辑面板改时长/取消/force-stop 持久化 PASS；Mac iOS 模拟器（iOS 27.2，fresh-build `0c1979f3`）通知送达、进程终止后点击进入、通知动作写入（Mark Complete/Snooze）、权限拒绝与允许、Widget 内容/刷新/冷点击、Quick Add 深链写库 6 项 PASS（发现已过时刻一次性提醒被静默保存的观察，建任务 `01a2bd3e` 待人工决定）。

### 2026-12-24 体验修复与文档收口（四批，Android 模拟器测试响铃已复核，真机待验收）

用户于 2026-12-24 依据 [UX 缺陷与功能宣称审计](qa/ux-bug-audit-2026-12-24.md) 授权全量修复：

- **第一批（日历与日期选择）**：手机月/周/日改为 `PageView` 真分页（相邻页预构建，消除翻页整页加载闪烁，外部 Browse Date 相邻动画/远跳直切）；日期选择器改为月历 ↔ 年份总览两层（年份总览一屏 12 个小月历、左右滑动切年、点月直接回月历；Browse Picker 默认打开年份总览，PopScope 根/子级返回行为）；恢复平台路由转场、shell 页面淡入滑动切换与 Bottom Sheet 短动画，系统减少动画时即时切换。
- **第二批（可读性与触控）**：`R9Type` 字号整体提升；外观设置新增“标准 / 大 / 特大”（1.0 / 1.12 / 1.25）并持久化，与系统字号相乘 clamp 0.8–1.6；主要按钮、图标按钮（默认 48）、可点击 Chip、分段、日期格与文本动作热区提升；所有相关动画接入减少动画判断；同步更新 Windows golden 基线与字号档位测试。
- **第三批（提醒响铃链路）**：改名“提醒响铃 / Reminder ringing”与页面“通知与响铃”；Android 接入真实 `requestNotificationsPermission()` 并显示请求入口；开启/测试前检查通知权限与 Android 精确闹钟权限；修复权限被拒时跳过响铃对账；开启响铃时不再同时排普通通知避免重复触达（关闭后恢复）；设置页显示已排程数量与下一次响铃时间、提供 3 秒测试响铃；`stopButton` 本地化并随文案变化重写；前台恢复对账不再取消临时测试响铃槽位；补充单元测试覆盖 denied 仍排响铃、无重复触达、状态统计、测试响铃与恢复时保留测试槽位（2026-12-28 方案 A `17a36aa1` 已取代“denied 仍排响铃”行为：改为仅保留 `SCHEDULE_EXACT_ALARM`，权限不可用时不排响铃并降级为普通通知）。
- **第四批（文档）**：README 标注 Linux/Web 无本地通知、Apple 包不再由 release 产出、后台同步未重建、Widget 快速添加为应用内深链、真机响铃待验收；更新 R9.1_SPEC §5.3.1/§15.8/§22.3/§27.2/§27.7、CONSTRAINTS、DESIGN 与本文件；功能测试矩阵同步真实覆盖与缺口。
- **验证**：`dart analyze .`、`flutter test`、pre-commit 钩子通过；MuMu Android 15 上用临时 Patrol 探针（未入库）从设置页实际点击「测试响铃（3 秒后）」：前台响铃时通知与前台 `AlarmService` 正常；锁屏/后台场景发现全屏 Intent 唤醒后前台恢复对账会误停测试响铃，已修复为对账保留 `testAlarmId` 槽位并补单测。修复后复测：锁屏状态下 `AlarmService` 前台启动，`USAGE_ALARM` 音频焦点与 `MediaPlayer` 启动，全屏 Intent 点亮屏幕后声音持续到测试主动停止（约 24 秒）；`dart analyze .` 与 `flutter test --no-pub`（849 项）通过。物理 Android/iOS 真机、杀进程与通知点击仍待验收，`docs/FEATURE_TEST_MATRIX.md` 已同步真实覆盖与缺口。

### 2026-12-26 待办 AI 可自主 / 需人类参与判定（分支 `t3/fix-todo-space-filter-r13`，已推送 PR #145，待新构建验收）

- 用户 2026-12-26 拍板三个设计选项（字段而非标签、写入者判定且人类可改、AI 只自动完成可自主项并说明跳过项），要求实现「写入 todo 时判定是否需人类参与」。
- 规范与范围：R9.1_SPEC §53、`docs/DATA_CONTRACTS.md`「AI 可自主 / 需人类参与判定（2026-12-26）」、`docs/mcp-setup.md`。
- 已实现：schema v26 两列 `todos.ai_autonomy` / `ai_autonomy_reason`（迁移 + 生成快照）；同步字段级 LWW 与能力 `todo_ai_autonomy_v1`（服务端门控、客户端 push/pull 声明）；备份导出/恢复；MCP `create_task` / `update_task` / `batch_create_tasks` 接受 `ai_autonomy` / `ai_autonomy_reason`，`taskJson` 输出两字段；新增只读工具 `claim_next_task`（会话空间内 open、非重复、autonomous 项按优先级/截止/创建排序，并列出 skipped 的 human_required 项）；客户端列表行徽章、详情页徽章与理由、编辑器两枚判定芯片 + 理由输入、待办筛选面板「AI 判定」与 `autonomyFilter`（含已筛选标记、单 chip 移除、持久化）。
- 验证：`dart analyze lib test` 零 issue；`flutter test --no-pub` 1421 项全绿；`server` 下 `dart analyze lib test` 零 issue、`dart test` 317 项全绿；`dayspark_contracts` 下 `dart test` 60 项全绿；`python tool/check_whitespace.py` clean。
- 仍未闭合：用户实机验收待做（2026-12-26 已用当前分支重建 Debug 桌面版并重启，pid 47896）；Linux golden 已随本轮 `2a1c310a` / `7106ff00` 在 Flutter 3.47.3 上刷新，PR #145 已推送。

### 2026-12-26 MCP 任务认领规则固化：父任务阻塞 + instructions 软约束（分支 `t3/fix-todo-space-filter-r13`，PR #145）

- **来源**：用户 2026-12-26 提问「验收未完成却加了新 todo，Agent 怎么判断要不要做」「能不能在 MCP 把规则固定住或给提示词」。
- **硬约束**：`claim_next_task` 在服务端跳过父任务（`parentSyncId`）仍为 open（NEEDS-ACTION）的 autonomous 子任务，列入返回新增的 `blocked` 数组（`task_id`/`title`/`reason`/`parent_id`/`parent_title`）；父任务完成、取消、删除或不存在后自动放行，父任务不在会话空间时不阻塞。`skipped` 保持原样（open 的 `human_required` 项）。
- **软约束**：`McpEndpoint._initialize` 的 `instructions` 追加 Agent 工作规则（只经 `claim_next_task` 认领；只完成返回的自主项，`skipped`/`blocked` 只汇报；如实判定 `ai_autonomy`，决策/真机验收/真实账号密钥/用户确认一律 `human_required`；未拍板父任务下子任务保持 `human_required`；同一范围有未完成 `human_required` 验收项时不开新功能，先汇报并询问）。
- **文档**：R9.1_SPEC §53、`docs/DATA_CONTRACTS.md`「AI 可自主 / 需人类参与判定」、`docs/mcp-setup.md`。
- **验证**：`server` 下 `dart analyze lib test` 零 issue；`dart test test/mcp_tools_test.dart test/mcp_protocol_test.dart` 107 项全绿（新增父任务阻塞、父任务已删/缺失不阻塞、instructions 断言）；`dart analyze lib test` 零 issue；`flutter test --no-pub test/domain/mcp/local_mcp_shuttle_test.dart` 9 项全绿（新增本机 MCP 阻塞/放行与 instructions 断言）；`python tool/check_whitespace.py` clean。
- **2026-12-27 修订（撤回父任务硬阻塞）**：父任务 open 阻塞自主子任务的硬约束会让「R10 收口 / R11 积压」这类保持 open 的容器父任务把其下所有自主项卡住（实测 `claim_next_task` 返回 `task: null`、`blocked: 23`），因此撤回：`claim_next_task` 只按待办自身的 `ai_autonomy` 判定，返回 `task`/`skipped`，不再有 `blocked` 数组；方向未拍板时不启动子任务改由写任务时的判定负责（子任务标 `human_required`）。`instructions` 软约束保留，并按新政策更新（桌面 / 模拟器 / 已连接 Mac、Linux 环境可完成的验收算 `autonomous`；产品决策、真实账号密钥、实体设备体感、用户确认算 `human_required`）。测试改为断言「父任务仍 open 时自主子任务照常返回，父任务只在 `skipped`」；`initialize.instructions` 断言改为含 `autonomous`。
- **已闭合（2026-12-26）**：停止旧 Debug 进程（pid 45756）后 `flutter build windows --debug` 重建并重启（pid 47896，MCP 端口 50263）；经 stdio 包装器（`tool/mcp_stdio_wrapper`）实测：`initialize.instructions` 1142 字符含工作规则，`claim_next_task` 返回 `task: null`、`skipped: 27`、`blocked: 2`（WebDAV 与中继子任务，父任务「DaySpark 同步方式方向决策」仍 open）。CI `flutter-test` 曾失败于既有的 `test/domain/sync/ai_autonomy_sync_test.dart` 跨秒时间戳抖动（Drift `currentDateAndTime` 秒级 vs `isoOf` 毫秒级），已由 `868a4b80` 固定测试行时间戳修复并推送。

### 2026-12-27 p9 Windows Toast 冷启动验收闭合（分支 `t3/fix-todo-space-filter-r13`，无代码改动）

- **来源**：`dayspark` 待办 `01a2a829-413b`（验证 Windows 未打包 Toast 冷启动激活链）与试验待办 `01a2b3fd-7bba`（Toast 冷启动验收），均由 `claim_next_task` 认领后由 Agent 在本机 Debug 桌面版验收并标 COMPLETED。
- **结论**：`main.cpp` 现有注册（`LocalServer32 = "<exe>" -ToastActivated`）与插件 `UpdateRegistry`/`CustomActivator` 链路有效，无需改代码。已验证：① 应用进程退出后，插件排的计划 Toast 到点由系统成功投递（事件日志 `Microsoft-Windows-PushNotification-Platform/Operational` 2416→2418→3052→3153，tracking 2833/2834/2837，`Scheduled`，session 1）；② 在通知中心真实点击 DaySpark 卡片后，Windows 以 `"...Debug\calendar_todo_app.exe" -ToastActivated -Embedding` 冷启动新进程（pid 26252），应用直接打开试验待办 3b03 详情页（标题「Toast 冷启动验收：点击系统通知应唤起 DaySpark 并打开本待办」）；③ 裸 COM 激活（`Activator.CreateInstance`）也经 `CustomActivator` 拉起同一命令行。
- **过程发现**：04:22/04:25/05:14/05:17 的 4 次 2416→2417（`0x80070490` 找不到元素）为历史状态，之后多轮冷启动复测均未复现，根因未定位；用户机器的勿扰（`QuietHoursServiceState`/`QUNS_BUSY`）会压制横幅，关闭勿扰后（`SHQueryUserNotificationState=5 QUNS_ACCEPTS_NOTIFICATIONS`）通知进入通知中心可点；2560×1440 物理屏（125% DPI）下截屏需用物理像素，否则右下角横幅被裁掉。`SHQueryUserNotificationState=6` 才是 `QUNS_QUIET_TIME`，5 为可自由通知。
- **遗留**：未验证「横幅」直点（本机只验证了通知中心卡片点击，同一 launch payload）；便携/安装版未打包 `windows/app_installer.iss` 的快捷方式未设 AppUserModelId，不影响已注册 AUMID 的日程提醒投递。

### 2026-12-26 CI 收口、入口一致性与窄桌面抽屉（分支 `t3/fix-todo-space-filter-r13`，PR #145）

- **CI 收口（`230f7e4f` 起全绿）**：`58aab8b3` 修复重复日期系列「已结束」判定按宿主时区而非系列时区（UTC 运行 CI 在晚间把上海当天系列误判结束）；`2a1c310a`、`7106ff00` 在 Flutter 3.47.3 刷新 Linux golden 与 15 项设置左栏的 appearance 基线；Patrol 测试改走真实链路（设置页通知说明 → 系统弹窗授权；通知栏关闭改用 `pressBack()`，因 Patrol `closeNotifications()` 在慢模拟器上等待空闲超时时报 500，而返回键实际生效）；列表滚动后先 `scrollTo` 再点击/断言。
- **桌面/手机入口一致性（SPEC §54，`0879aa76`）**：桌面 Settings 左栏新增「统计与复盘」「系统日历」；手机「我的」管理分组新增「空间」；桌面顶栏头像改为菜单（账号与同步 / 我的 / 设置）；手机待办页新增「待安排 N 项」入口；`R9TodoRow` 桌面与手机行均响应右键弹出同一行菜单。
- **窄桌面 Planning 抽屉（SPEC §10.3，`e998399c`）**：1000–1179 宽桌面日历的 Planning 由挤压式栏位改为右侧覆盖抽屉（遮罩点击、关闭按钮、Planning 开关与 Esc 均可关闭），1180–1439 维持固定 272px 栏；同时修英文窄桌面日历头 compact 阈值（`< R9Size.narrowDesktop`）消除 60px 溢出。
- **验证**：CI run 51859519542 全部 job 通过（flutter-test 1441 项、build-android/build-linux/build-web/build-windows、Android Patrol e2e 3/3）；本地 `dart analyze lib test` 零 issue、`python tool/check_whitespace.py` clean。真实桌面视觉与真机验收仍由用户进行。

### 2026-12-26 P3-1 桌面小组件增强：多实例 / 位置尺寸记忆 / 置顶 / 托盘快速添加（分支 `t3/fix-todo-space-filter-r13`，PR #145，`ee3276cf`）

- **来源**：基准报告 P3-1（`docs/research/r10/DAYSPARK_TODO_BENCHMARK_REPORT.md`），待办 `01a2a829-45ce` 与父任务 `01a2a829-4370`；仅 Windows 桌面端。
- **实现**：最多 3 个悬浮窗实例（`primary`、`secondary-1`、`secondary-2`；`kDesktopWidgetMaxInstances = 3`），新增槽位默认在 primary 左侧错开一个窗口宽加边距；每个实例的位置/尺寸/置顶/可见状态独立持久化到 `desktop_widget_state`（`desktopWidgetStateProvider` 为唯一写入者），启动按主屏工作区 clamp 并恢复；`alwaysOnTop` 回调按 id 写回本实例；关闭单个悬浮窗只隐藏该实例，最后一个可见实例关闭才关总开关；`hide` 原生通道支持可选 `{id}`（无参仍隐藏全部）；托盘菜单新增「添加桌面小组件 / Add desktop widget」（`trayAddDesktopWidget`，`DesktopShellService.initialize(onAddDesktopWidget:)`，`main.dart` 调用 `DesktopWidgetRuntime.addInstance()`）；设置 · 通用「桌面小组件」在开关下列出实例（显示/隐藏单实例、移除、添加按钮，满 3 个时禁用并显示「已达 3 个上限」）。
- **规范**：R9.1_SPEC §52 更新为 P3-1 多实例版本；文案在 `r9_desktop_widget_strings.dart` 与 ARB 新键 `trayAddDesktopWidget`（中/英及生成文件手动同步）。
- **验证**：`dart analyze lib test` 零 issue；`flutter test --no-pub` 1457 项全绿（新增 `r9_desktop_widget_runtime_test.dart` 13 项、`r9_desktop_widget_settings_test.dart` 3 项）；`python tool/check_whitespace.py` clean；`flutter build windows --debug` 成功（停止旧 Debug 进程 pid 39780 后重建；旧进程正是本 worktree 的 Debug exe，重建后已重新启动，pid 45756，本地 MCP 26 工具可用）。原生托盘点击与多窗口实机交互未在无头环境验证，待真实 Windows 桌面验收。

### 2026-12-26 R13 待修清单收口（分支 `t3/fix-todo-space-filter-r13`，已推送，待真实桌面/真机验收）

- R13-1…R13-7 七项已在分支提交并由主线程复核，DaySpark 对应子任务已标 COMPLETED；`dart analyze lib test` 零 issue，`flutter test --no-pub` 1390 项全绿。
- 关键批次：`1cd72d43` R13-3 AI 开关/单配置入口、R13-5 页头紧凑标题与英文溢出、待办空间筛选入工作区；`479bf56f` R13-2 搜索事件时间、R13-6 撤销、R13-4 优先级与单筛选；`dc61ed20` R13-1 单一“今天”时钟、跨零点 Today 事件过滤、browseDate 跟随跨日与冷启动回今天；`fbb7549e` R13-7 手机周总览/日视图新建时段、周/日初滚、composer 草稿持久化；`c02e610d` R13-4 P2-5 特大字号与 1600 宽标题、子任务短元信息、生命周期观察改为 WidgetsBindingObserver；`76132552` R13-5 英文日抽屉溢出与手机日头不截断回归测试。
- 仍待真实环境验收：Windows 桌面版需用当前分支代码重新构建（12-24 的旧 Release 只支持 schema v23，打不开当前用户库 v25）；Linux golden 基线 `test/ui/r9/goldens/linux/` 未随本轮 Windows 刷新（CI 的 Ubuntu 测试需要按 `0e14b2a4` 的临时 workflow 方式刷新）；本地 MCP 验证走 12-25 Debug 构建（支持 v25）成功，旧发现文件在应用重启后由桥自动重读。
### 2026-12-25 R13 UI/UX 实机对比报告（DaySpark 0.36.0 vs Todo清单 5.0.3）待修清单

- 来源：用户 2026-12-25 提供的 `DaySpark-R13-UIUX-REA.zip`（实测 2026-12-24 23:20–12-25 01:15，Windows 桌面 pid 48184 + MuMu Android 15；主报告解压到 `D:\Work\tmp\r13_report_extract`）。9 条 P1 + 9 条 P2，无 P0。
- 主线程已对照 HEAD `845d8c5f` 复核：仍复现——P1-1 跨零点 Today 右栏错日期事件/“Happening now 00:00–10:00”、P1-2 搜索→事件详情 00:00、P1-3 AI 开关语义、P1-4 优先级旗子不可辨、P1-5 重复入口（待办双筛选 / AI 双配置 / 手机 AI 双标题）、P1-6 英文日历顶栏溢出 7.7px、P1-7 手机日历页头日期截断、P1-8 跨零点桌面待办页头与 composer 锚点停在昨天、P1-9 1600 宽今天页左栏标题被 Agent pill 压扁、P2-1..P2-8。已失效或部分过期：搜索回车已打开选中结果（`search_page.dart:172-175`）、列表行完成已有撤销、桌面设置已拆通用/外观（R9.1_SPEC §15.1）；P2-9 桌面“待安排 15”代码上也是未安排数（`todo_page.dart:482`），疑报告误读，待实测确认。报告 §6.3 未验证项不构成结论。
- 已录入 DaySpark（根任务 `01a2ad33-4271-7bcb-a748-1bcfe695fdd3`，7 条子任务）：R13-1 日期与“今天”单一数据源（P1-1/P1-8/P2-2/P2-8）；R13-2 搜索→事件详情时间（P1-2）；R13-3 AI 开关语义与入口收敛（P1-3/P1-5 AI 部分，保留常驻入口方案 b）；R13-4 待办可读性/重复筛选/空态/术语（P1-4/P1-9/P2-5/P1-5 待办/P2-1/P2-9）；R13-5 日历页头响应式与设置分组（P1-6/P1-7/P2-6/P2-7）；R13-6 子任务与快速录入撤销（P2-4）；R13-7 手机周/日视图区分与新建时段入口（P2-3）。相关旧任务已追加关联备注（`40fc954cb28e`、`20c4a6ea95bd`、`c0c8932a8b57`、`f758ac19daf4`、`13d2cbabf0bf`、`cb50b3e7bfd5`）。

### 2026-12-25 基准 P2/P3 与 R12 遗漏项收口批次（快捷键、重复管理、Windows 桌面悬浮窗、桌面/手机一致性、语音输入等）

- **可自定义快捷键（R12 P3）**：桌面设置 → 通用新增「应用内快捷键」录制页；`N` / `E` / `Ctrl/Cmd+K` / `Esc` 可改、冲突与非法组合拒绝、本机持久化、恢复默认；顶栏搜索徽标与搜索页提示按平台显示 `Ctrl+K` / `⌘K`；修正输入框焦点判定（`EditableTextState` 祖先）避免输入时误触发。规范 R9.1_SPEC §50；测试 `shortcuts_provider_test.dart`、`r9_shortcuts_settings_test.dart`。
- **重复任务统一管理页（R12 P3）**：我的 → 管理 → 「重复管理」列出全部重复待办与日程，按进行中/已暂停/需要确认/已结束分组，支持暂停、恢复、结束系列（确认后保留历史）与批量暂停/恢复/结束（逐项事务，失败项保留）；旧版未确认规则只读。规范 R9.1_SPEC §51；测试 `recurring_overview_test.dart`、`recurring_provider_test.dart`、`r9_recurring_page_test.dart`。批量改期未实现（进入单系列编辑器）。
- **Windows 桌面悬浮窗（R10 桌面小组件）**：设置 → 通用开关；原生 Win32 无边框置顶窗口 + 第二 Flutter 引擎（`windows/runner/desktop_widget_window.{h,cpp}`，入口 `desktopWidgetMain`），显示今日/逾期/今日完成、勾选完成、快速添加、置顶、缩放、隐私锁占位与「打开 DaySpark」；位置尺寸置顶状态本机持久化，模型预留多实例（P3-1）。规范 R9.1_SPEC §52；测试 `desktop_widget_provider_test.dart`。**已在本机编译并在真实桌面实测**：首帧在视图按最终尺寸创建后不呈现（空白）已改为视图初始小 1px 触发 reparent 后的 WM_SIZE；`windowManager.setSkipTaskbar` 因未调用 `waitUntilReadyToShow` 空指针崩溃（退出码 139）已在 `desktop_shell_service_windows.dart` 补齐初始化；同时修复设置页 `R9SettingsScroll` 无控制器 `Scrollbar` 的滚动异常。实测通过：开关显示/隐藏、快速添加、勾选完成、置顶、拖动、右下角缩放、关闭、重开恢复位置尺寸、打开主窗口、主/小组件数据同步（完成数 52→53）。
- **桌面/手机一致性**：桌面设置左栏 AI 的 Esc/返回回到 AI 页；手机 Me/Today/Calendar 与桌面 Today 补滚动位置恢复键（`PageStorageKey`）；搜索排序补 `id` 稳定次序，消除同秒并列时的偶发顺序漂移。排查发现的其余差异（桌面 stats/systemCalendar 入口、手机 Spaces 入口、窄桌面 Planning 抽屉、桌面 Me 可达性、手机 Todo 待安排/行菜单、桌面 Calendar 滚动键）记录为 `dayspark` 子任务，本批未实现。
- **Windows Toast 冷启动注册**：runner `main.cpp` 启动时写入 `HKCU\Software\Classes\CLSID\{A1B2C3D4-E5F6-7890-ABCD-EF1234567890}\LocalServer32 = "<exe>" -ToastActivated`；通知响应在壳层未就绪时缓冲、就绪后投递（`notification_pending_launch_test.dart`）。
- **macOS Widget 打开链接**：`WidgetLinks.todo/event/detail` 携带 `occurrence` / `occurrenceStart`，与 Dart `widgetDeepLinkLocation` 对齐（仅代码核对，macOS 未构建）。
- **验证**：`dart analyze .` 零 issue；`flutter test --no-pub` 1353 项通过；`test/architecture` 14 项通过；`server` 307 项、`dayspark_contracts` 60 项通过；`python tool/check_whitespace.py` 256 个改动/新增文本文件干净；Windows 与 Linux golden 基线已更新（搜索徽标 `Ctrl+K`）。

### 2026-12-25 基准报告 P2/P3 补齐（P3-4 S-10 游客登录迁移、P2-6 导入、P3-5 xlsx 导出、R12 P2 语音输入）

- **游客/本地数据登录迁移（P3-4，S-10）**：首次登录基线扫描为所有无 `syncId` 的可同步记录（日历、事项、待办、标签、空间、标签关联、提醒、附件）分配身份并入 outbox（`serverRev=0`，不产生领域事件）；`event`/`todo` 载荷带 `icsUid`，服务端同账号同类型未删除记录同 `icsUid` 时返回 `duplicate` + 规范记录；客户端把本地游客行重键为规范身份并应用服务端字段，改挂提醒（保留提前/延后量并重算触发时刻）、附件、标签关联、Allocation、实例状态与子任务，丢弃旧身份 outbox 操作，旧身份已确认过时入队删除事实。规范见 R9.1_SPEC §49 与 DATA_CONTRACTS「同步与账号隔离」；测试 `guest_login_migration_test.dart` 与 `server/test/record_writer_test.dart`。
- **语音输入（R12 P2）**：不自研识别、不新增录音权限；L0 速记与 L1/L2 Composer 标题框新增麦克风按钮，点击只显示当前平台系统语音输入方式的说明条（Win + H / Gboard 麦克风 / 听写等）并声明不录音、不上传。规范见 R9.1_SPEC §48 与 CONSTRAINTS「语音输入只做系统键盘引导」；测试 `r9_voice_input_test.dart` 12 项通过。
- **验证**：`flutter test --no-pub test/domain/sync/ test/domain/mcp/` 96 项通过；`cd server && dart test` 307 项通过；改动文件 `dart analyze` 与 `python tool/check_whitespace.py` 干净。真实账号登录与托管服务器跨设备归并、真机系统语音输入仍待真实环境验收。

### 2026-12-24 体验反馈修订：AI 统一入口、桌面标签排序、图标与子任务前置

- **AI 统一入口**：新增共享 `R9AiEntryButton`；桌面顶栏（AI 胶囊按钮）与手机 Today/待办/日历/我的页头常驻同一个 AI 入口，未配置或关闭 AI 开关时也不隐藏；桌面设置主导航补回 AI 助手配置入口。保存 AI 配置自动开启开关，关闭开关只停用生成与对话，避免“已配置但无入口”。
- **桌面/手机导航排序一致**：桌面顶栏 Today/待办/日历与手机底部导航共用 `R9Workspace.dockOrder` 与 `r9_workspace_dock_order`，桌面支持直接拖拽标签换序并保留隐藏的“我的”槽位，点击仍切换工作区。
- **图标统一**：Windows `app_icon.ico` 由 Flutter 默认图标替换为手机端星芒蓝底图标（16/24/32/48/64/128/256 七档），托盘同步；Web favicon 与 PWA 图标统一，maskable 图标改为满底渐变并保留安全区。
- **子任务前置**：待办详情把「子任务」及完成计数、AI 拆解、添加入口移到标题与状态之后、「时间」之前，手机与桌面无需长滚动即可看到。
- **隐私锁桌面失焦修复**：桌面端窗口失去焦点（`inactive` / `hidden`）不再显示应用切换遮盖或锁屏，内容保持可见；应用切换遮盖只在 Android / iOS 且隐私锁启用时出现；桌面端 `paused` / `detached` 且未在认证时仍正常锁定；隐私锁关闭时所有平台忽略生命周期变化。
- **验证**：`dart analyze .`、`python tool/check_whitespace.py` 通过；相关 widget/provider 测试新增 AI 入口常驻、桌面拖拽排序、手机子任务首屏可见、桌面失焦不遮盖且暂停仍锁定用例；Windows 与 Linux golden 基线已更新。

### R11 日历交互与系统日历双向同步（2026-12-22 起，进行中）

用户已确认日历交互方案并授权启动本轮（先更新规范，再按批次实施），排在 R10 遗留项之前。

- 规范：R9.1_SPEC §27（另见 §5.3.1、§13.9.1）；DATA_CONTRACTS「系统日历双向同步（R11）」；CONSTRAINTS「系统日历双向同步约束（R11）」。
- 第四批（2026-12-22，代码与测试完成，待真机/桌面视觉验收）：补齐用户 9 项清单（§27.6）——主题风格整套配色（暖纸/雾蓝/松绿/暮紫，浅深色完整 token）、Toast 改表面+正文色非反相样式、手机底部导航长按拖拽排序并持久化、页内跨页跳转返回栈（Android 返回/桌面 Esc 回来源页，直接切标签清栈）、提醒与闹钟入口（“通知与闹钟”“添加提醒”“提醒 · 系统闹钟”与说明）、手机 Today 隐藏 0 计数空分组、清理“今天的时间/应用到应用/相对锚点/打开 Planning/带 Apply 的时段编辑器”等文案。`dart analyze .`、`python tool/check_whitespace.py`、`flutter test --no-pub`（833 项）通过。
- 第一批（代码与测试完成，待提交/真机验收）：手机三视图左右滑动翻页、日期选择器年月快选与滑动切月、去掉“远跳”标题、Calendar 搜索入口、头部“今天”文字按钮、日视图空白时段文案、手机头部搜索按钮对齐。
- 第二批（代码与测试完成，待提交/真机验收）：主日历只读叠加系统日历事件、筛选分组、系统事件只读详情与“在系统日历中打开”、已映射专用日历事件不重复显示。
- 第三批（代码与测试完成，原生编译已验证，待真机验收）：Android `WRITE_CALENDAR`、专用本地 DaySpark 系统日历、Drift schema v22 `system_calendar_links` 迁移与测试、三种回写规则与冲突解决、待办安排写入、重复事项 90 天/60 实例展开、清理专用日历。Android `flutter build apk --debug --no-pub` 与 `:app:compileDebugKotlin` 通过；iOS 在 MacBook Pro（Xcode 27.2，Flutter 3.47.3）以提交 `f3af76dc` 执行 `flutter build ios --release --no-codesign` 通过（exit 0，8m59s，Runner.app 31.8 MB，`com.dayspark.app/system_calendar` 与 `EKEventStore` 符号已编译进 arm64 Runner）；真机权限、读写回环与提醒投递仍需真实设备验收。

### 当前版本状态（2026-12-22）

- **已合并交付**：R9.1 正式 Flutter 重建（PR #123/#124）、R10 P0 核心业务加固（PR #137，`v0.35.0`）、R10 P1（PR #139，`v0.36.0`，含 `effortMinutes` 全链路）。
- **发布**：`v0.36.0+36` 已发布；当时上传了 Android APK、Windows 未签名安装包、macOS ad-hoc DMG、Linux、Web 与 `SHA256SUMS.txt`，iOS IPA 因缺少 Apple 签名 secrets 跳过。2026-12-24 起 `release.yml` 只产出 Android/Windows/Linux/Web，macOS/iOS 改为仅本地构建。
- **工程门禁**：`test` 聚合门禁包含单元测试、防篡改扫描、macOS 与 Windows 构建；待合并门禁补强（#130 GLIBC 失败关闭、#134 whitespace 自测）已纳入本轮收口。
- **下一步**：真实产品验收与关键缺陷修复；已验收与未验收项见 [验收记录](evidence/r10-product-closure-2026-12-22.md)。

### R9.1 已收口（2026-12-19，随 PR #124 合并）

按真实源码与 `dart analyze .`、`flutter test`（642 项）复核后关闭：

- **工具栏与布局**：日历头在月/周/日间共享同一布局；标题固定宽度，待安排开关预留位置，切换视图不再跳动。
- **同步状态**：顶栏、账号页、设置与「我的」共用 `R9SyncState`，待上传队列计入 Pending；顶栏与「我的」显示同一真实状态，失败点可直达账号页。
- **反馈生命周期**：所有 SnackBar 走 `showR9SnackBar`，新反馈替换旧反馈且不再持久驻留；可操作消息 5 秒、普通成功 2 秒，无障碍模式下延长；切换语言时清空遗留提示；Undo 捕获 `ProviderContainer`，跨页/切标签后仍可撤销。
- **完成与撤销语义**：只有明确的 Undo 恢复本次完成释放的 Allocation，普通取消完成不再复活历史计划；恢复按完成身份（completion timestamp）精确匹配，不会恢复更早完成或用户后来取消/改期的计划。
- **优先级层级**：行、详情、Composer 统一用旗帜图标与高/中/低语义色；Priority 不再只用颜色或 `!` 表达，且与逾期状态分开。
- **符号语义**：事件、计划执行、截止、提醒、重复、优先级、待办各用固定图标；账号用人物轮廓、帮助用问号；完成圆圈只承担完成。
- **月历时间**：月格内事件与计划执行都显示同一时钟格式；计划执行使用实心点，不再出现无含义的空心方框。
- **草稿与详情上下文**：新入口不再静默清空已填草稿；继续、新建、确认覆盖三种意图由用户选择；打开设置/账号不清空已选详情。
- **时间语义**：全天事件存储为排他结束、界面按最后一天显示，深链/提醒带入的结束日期按含当日解释，修复 +1 天偏移；Composer 默认时间向上取整到下一个半点，不再落到 00:00；Event Time Picker 对非法结束给出明确原因。
- **安排占用**：Schedule Picker 的“当天已有安排”包含全部 Event 与全部有效 Allocation（其他 Todo、其他日历、重复实例），不再截断为 5 条；计划建议基于该占用计算空闲，并按 occurrence 重新校验。
- **计数与筛选**：待办标题计数、日期条计数、分组与筛选列表来自同一集合；隐藏日历不再产生入口数量与列表内容不一致。
- **重复事项**：从某次 occurrence 打开、安排与 AI 拆分都携带实例身份；occurrence 选择器可回看更早实例；截止与重复规则冲突时先解释并由用户确认调整或保留。
- **重复提醒**：改为「纯规划 + 平台差分」投递：稳定槽位、全局容量、滚动预排期、独立 Snooze、显式提前量规则与 schema v20 迁移；无进程内推进计时器，重启/回前台/同步批次都重新收敛。完成或跳过一次后取消该次提醒，并按正确 occurrence 身份安排下一次。实施与最终验收见 [证据](evidence/r9.1-2026-12-08-recurring-reminder-acceptance.md)。
- **加载/失败/空态**：Today、待办、Planning、设置统计、回收站与搜索区分首次加载、真正为空、刷新失败与“有旧数据但刷新失败”；失败保留旧数据并提供重试。
- **AI 写入**：Apply 在一个事务内完成，失败整体回滚并恢复可重试状态；允许部分成功时提供整体 Undo 与失败项；AI 拆分子任务由用户勾选，所选子项原子写入。
- **保存可靠性**：编辑器在读取日历等异步依赖前就进入保存态，阻止重复提交；数据库提交后不再因附件上传/清理失败误报“未保存”；附件上传失败显示 local-only 并可重试。
- **通知权限**：通知设置读取系统真实权限状态，从系统设置返回后重新读取，不再用本地开关假装已授权。

### R10 P0（2026-12-21，`v0.35.0`）

- 已实现：重复待办语义闭环（本次/本次及后续/整个系列编辑与四种删除作用域、系列结束提示与延长、虚拟展示上限）、Windows 桌面提醒恢复、MuMu Android 15 通知投递/精确闹钟验证与迁移可靠性修复；详见 `docs/changelog.md` `v0.35.0+35`。
- 未验收：Android 重启后提醒恢复（模拟器限制）、iOS 真机投递/冷启动、通知动作点击写入等真实设备场景见下方「已知问题与待确认」。

### R10 P1（2026-12-21，`v0.36.0`）

- 已实现：中国本地化重复规则（P1-8）、昨日未完成顺延（P1-9）、本地统计与复盘（P1-10：完成数/完成率/趋势 + `effortMinutes` 工作量估算与完成工作量求和）、系统日历只读集成（P1-11）以及 CI/工具升级（Windows 必过门禁、防篡改基线比较、setup-hooks CRLF 修复、跨平台 test_full、MuMu 冒烟脚本、Release 无付费签名降级发布与发布说明/校验值）。
- 未包含：专注时间统计依赖 P2 `FocusSessions`。
- 真机验收：MuMu Android 15 已验证系统日历权限弹窗、同意后自动刷新、真实外部日程只读展示、逐日历开关显隐与持久化；iOS 真机在 Windows 本机无法验收。P0 遗留真机验收（iOS 真机、Windows Ctrl+K/WinRT 手动验证等）按要求暂缓。

## 已知问题与待确认

以下为仍需真实设备或特定环境才能闭合的问题，不是范围上限：

- **平台实测**：Android widget 未覆盖尺寸/点击路径仍待补；iOS 通知送达/动作/权限/Widget/Quick Add 模拟器补验已 PASS（`81d3`，真机锁屏投递与声音仍人工）；Mac 真实 Safari 交互/离线转 `human_required`（TCC 拦输入；同引擎 WebKit 27.2 补证 PASS）；Windows 桌面 + MuMu 原生拖动/调整时长/取消/重启持久化补验已完成（`8066`，桌面 Esc 取消与溢出已由 `1898067c` 修复）；Windows 安装版验收属条件自主；实体机 Gboard 中文组合输入需人工补验。旧 CI 或构建通过不代表这些交互已验收。
- **原生入口**：外部深链、通知动作与 Widget 创建的端到端路径需在真实设备上复验；本轮已修正代码侧的身份与失败保留契约，但平台层仍待证据。通知的排期/报告/取消已在 macOS 用真实插件验证；Android（MuMu Android 15）已验证排期/回读/替换/取消、精确闹钟（`RTC_WAKEUP`，`exactAllowReason=policy_permission`）、真实投递（`dumpsys notification` 可见标题、正文与动作）与 `17a36aa1` 精确闹钟权限方案 A（deny/allow/撤权冷启降级普通通知/恢复重排 48 条），详见 [CONSTRAINTS](CONSTRAINTS.md)「Android 真机（MuMu）验证记录」及 `.local/alarm-verify-20261228/NOTES.txt`。MuMu 无系统日历查看器导致「在系统日历中打开」环境受限；大备份导入在 MuMu 端到端未做。**仍未验收**：Android 设备重启后提醒恢复（MuMu 对清单接收器跳过 `BOOT_COMPLETED` 派发，属模拟器策略限制）与厂商后台策略（人工）、iOS 真机投递与外部日历账号（人工）、通知动作点击写入、权限撤回/时区变化/跨 DST 真机行为。
- **跨设备同步**：自托管 server 的双设备真机矩阵已完成验收（Windows 桌面 Debug + MuMu Android 15 Debug：SSE 基础同步、停/启 server 断网入队与重连、LWW 冲突合并、600 条大收件箱分页拉取、回前台补同步均 PASS，详见上方「2026-12-28」小节与本地证据 `.local/sync-accept-20261228-2355/REPORT.md`，不随仓库分发）；`dc1acd43` 已修复已删行墓碑时间戳收敛（VM 回归通过，真机双端未复测）。**仍未测**：iOS `BGAppRefreshTask` 真机唤醒（需 Mac）、Android Doze 自然批处理、真实物理飞行模式切换、5 家 S3 云厂商（AWS S3 / R2 / OSS / COS / 七牛）与 3 家外部 WebDAV（Nextcloud / 坚果云 / AList）账号联调（`human_required`，见 [DEPLOY.md](DEPLOY.md) §8）及消费网盘 OAuth。
- **Windows 桌面悬浮窗（剩余项）**：本机真实桌面已验证显示/隐藏、快速添加、勾选完成、置顶、拖动、缩放、关闭、重开恢复、打开主窗口与主/小组件数据同步；**未验证**：隐私锁开启时的锁定占位（需先设 PIN）、多显示器/不同 DPI 切换下的位置校正、第二引擎的 `path_provider_windows`/`shared_preferences_windows` 插件注册（本机 debug 构建下均正常工作，但 release 构建未实测）、高并发写下的 SQLite 锁竞争。P3-1 多实例/托盘快速添加已实现（`ee3276cf`，2026-12-26 小节），待真实桌面多窗口/托盘点击验收。
- **后台同步**：已重建（移植自 `2cafec98`，2026-12-28），只走系统调度（Android WorkManager / iOS BGAppRefreshTask，15 分钟最小间隔，不接推送）；**已按现状定案**：后台唤醒仅限自托管 `SyncEngine`，`cloud_sync_source` 为云盘源（`webdav`、`s3`）时自动取消并跳过，不支持后台唤醒。Android WorkManager 已在重建后的 Debug APK 上经 `jobscheduler run -f` 强制触发冷唤醒与门控验收 PASS；**仍未测**：iOS `BGAppRefreshTask` 真机唤醒（需 Mac）与 Android Doze 自然批处理唤醒。
- **同步路线待办**：中继/隧道远程访问评估（任务 `01a2afeb-35c0`，备选轻量方向）；5 家真实云厂商 S3 与 3 家外部 WebDAV（Nextcloud / 坚果云 / AList）联调（[DEPLOY.md](DEPLOY.md) §8）及六家消费网盘 client ID/审核（`human_required`）。

Phase 3 / PR #123 的差异清单与阶段证据（`docs/evidence/r9.1-phase3-*`、`docs/evidence/r9.1-integration/`）是历史资料，不再作为当前验收清单；其中仍然真实的缺陷已并入上述问题域。其他历史待办保留在 [历史路线图](archive/baseline-2026-12/ROADMAP-legacy.md)，状态可能过期。

## 历史资料

A2、D Final、v030 和旧阶段的设计、计划、审查及截图是历史资料，不是现行视觉或任务指令。原始业务规范与 Core UX 快照位于 `docs/archive/baseline-2026-12/`；其他历史证据保留在原位置或 Git 历史。设计冻结资产中的修复报告是原型历史，不是现行产品规格。
