# R10 正式产品质量收口验收记录（2026-12-22）

本轮冻结新功能扩张（不启动 P2 FocusSessions），以真实产品验收和阻塞缺陷修复为唯一主线。本记录是当前阶段的状态依据，历史阶段文档只作追溯。

## 1. 结果摘要

- 已真实使用验证并代码/自动化测试闭合：核心日历与待办流程、重复待办作用域、提醒规划与收敛、AI 自然语言创建与安排、外部日历忙闲、数据备份保护、同步冲突与永久删除传播。
- 尚未通过真实使用验证：iOS 真机通知/Widget/系统日历、Android 真机重启提醒与通知动作写入/启动器 Widget、Windows 真实 Toast 动作与冷启动激活、跨设备真实账号同步、macOS Widget 交互、外部深链真机链路。
- 本轮已修复的阻塞正式可用缺陷见第 3 节；仍未修复或只能真机确认的风险见第 4 节。

## 2. 三类清单

### 2.1 已经真正完成的能力

| 能力 | 代码与自动化证据 | 真实产品证据 |
|---|---|---|
| 日历事件创建/编辑/重复/删除（含本次/后续作用域） | 领域 writer、同步与 UI 测试通过 | MuMu Android 15 实际创建、展示、完成待办并撤销；日历系统入口已验证 |
| 待办创建/安排/完成/撤销、重复实例 | writer、occurrence、instance skip/restore、UI 测试通过 | MuMu Android 15 实际创建 `R10 acceptance todo`，在待办页勾选完成并撤销恢复 |
| 重复待办作用域编辑与删除 | `r9_series_scope_test.dart`、`todo_series_writer_test.dart` | 自动化覆盖：提醒相对提前量重算、附件复制、已完成 occurrence 历史保护 |
| 多重提醒与通知生命周期 | `reminder_planner.dart`、`reminder_reconciler.dart`、`reminder_reconciler_test.dart`、`reminder_reconciler_id_only_test.dart`、`notification_background_test.dart` | MuMu Android 15：排期/回读/替换/取消、`dumpsys notification` 可见标题正文与动作、精确闹钟 `RTC_WAKEUP` 已验证；macOS 真实插件排期/报告/取消已验证 |
| AI 自然语言创建与时间安排 | `r9_ai_page_test.dart`、`ai_proposal.dart` | 自动化覆盖：提醒/重复/标签解析、按 `effortMinutes` 与忙闲选时段、Apply 前重新校验冲突 |
| 外部日历只读忙闲与 AI 联动 | 系统日历 Dart 侧、`ai_scheduler_provider`、AI 与统计测试 | MuMu Android 15：系统日历权限弹窗、同意后自动刷新、外部日程只读展示、逐日历开关显隐与持久化 |
| 中国农历/法定工作日/艾宾浩斯/每月第 N 个星期几/昨日顺延 | `packages/dayspark_recurrence` 37 项、本地统计与复盘测试 | 自动化覆盖 |
| 本地统计与复盘（日/周/月、14 天逾期趋势、工作量估算） | `effortMinutes` 全链路与统计测试 | 自动化覆盖 |
| 数据同步核心语义 | 服务端 282 项、客户端同步引擎/配置测试 | 本机未连接真实远端账号；仅代码与自动化验收 |
| 数据备份与恢复保护 | 备份/恢复服务与设置页测试 | 自动化覆盖：已登录同步账号时拒绝恢复并提示先退出 |

### 2.2 尚未通过真实使用验证的能力

| 能力 | 当前状态 | 需要的真实验证 |
|---|---|---|
| iOS 通知投递、权限、冷启动与 Snooze/Mark Complete 动作 | 代码已修 UIScene 通道注册；本机无 iOS 构建/真机 | iOS 真机（或 macOS Xcode 模拟器构建 + 真机）全流程 |
| iOS Widget 三尺寸、Quick Add 深链、Widget 勾选命令 | Dart 侧与深度链接测试通过 | iOS 真机 Widget 与主 App 联调 |
| iOS 系统日历只读权限与外部忙闲 | Dart 侧与平台代码存在；本机无法编译验证 Swift 改动 | iOS 真机授权/拒绝/刷新 |
| Android 重启后提醒恢复 | MuMu 对 `BOOT_COMPLETED` 派发有限制，未验收 | Android 真机重启后检查提醒槽位 |
| Android 通知动作点击写入（Mark Complete / Snooze） | 自动化测试覆盖业务路径；未在真机点击系统通知 | Android 真机锁屏/通知栏点击并核对数据库 |
| Android 桌面 Widget 启动器布局与交互 | Widget 数据与命令测试通过；未在真实启动器操作 | Android 真机添加三尺寸 Widget 并操作 |
| Windows 真实 Toast 展示、动作按钮、冷启动激活、Ctrl+K | Windows 构建门禁通过；本轮修复动作参数编码，未在 Windows 桌面实机点击 Toast | Windows 打包/未打包运行 exe，锁定后触发提醒并点击动作与 Toast |
| 跨设备同步冲突与离线合并 | 服务端与同步引擎测试通过；未用两个真实设备/账号验证 | 两台设备登录同一账号，断网修改、重连、核对合并结果 |
| 恢复备份到真实设备 | 保护逻辑与测试通过；未在真实数据文件上验证 | 真实备份文件导出/恢复与错误文件拒绝 |
| 外部深链、Widget 创建、平台外部入口 | 路由与深链映射测试通过 | Android/iOS/Windows 真机从 Widget 与外部链接进入 |
| 后台同步 | 当前仅前台触发与手动 Sync Now，未重建后台同步 | 明确是否列入后续版本；本机只验证前台同步状态与失败提示 |

### 2.3 阻止正式可用的关键缺陷（本轮已修）

1. **重复待办作用域编辑丢提醒提前量与附件**：编辑本次/本次及后续时只复制附件的问题已修；提醒按新截止时间与相对 offset 重算，附件在两个作用域都复制（`todo_editor.dart`、`r9_series_scope_test.dart`）。
2. **跳过或删除本次及后续抹掉已完成历史**：详情页对已完成 occurrence 隐藏跳过/删除入口，写入层拒绝 completed→skipped 与按作用域删除已完成实例（`detail_page.dart`、`task_instance_writer.dart`、`todo_series_writer.dart`）。
3. **AI 安排绕过忙闲与工作量**：AI 提议改用统一 `suggestTimeSlotsProvider` 和 `effortMinutes`，Apply 前重新校验时段；冲突时不写 Allocation（`ai_proposal.dart`、`r9_ai_page_test.dart`）。
4. **永久删除同步未传播子记录删除事实**：Todo/Event 永久删除与清空回收站为提醒、附件、标签关联入队删除 op；服务端对已硬删除 Todo 的过期 upsert 返回冲突并保持删除（`todo_writer.dart`、`event_writer.dart`、`server/lib/src/data/record_writer.dart`）。
5. **同步能力回填损坏游标与清理遗漏**：calendar capability 首次回填将游标回卷到 0；`PrefsSyncCursorStore.clear()` 清除 calendar key；recurrence 冲突落败的同一 op 仍合并普通字段（`sync_engine.dart`、`sync_config.dart`、`record_writer.dart`）。
6. **已登录同步账号恢复备份可能被远端覆盖**：恢复前检查刷新令牌，已登录时拒绝并提示先退出同步（`data_settings.dart`、`r9_settings_strings.dart`）。
7. **稀疏无界重复事件丢失锚点提醒**：规划器有界/无界判断反转已修；无界且超出展开窗口的规则保留 anchor 提醒，有界已结束规则保持静默（`reminder_planner.dart`、`reminder_reconciler_test.dart`）。
8. **Windows id-only 贪睡槽不随父状态失效**：贪睡槽校验改用 `ReminderPlanner.isSnoozeStillValid`，父 Todo 完成、取消或软删后收敛取消（`reminder_reconciler.dart`、`reminder_reconciler_id_only_test.dart`）。
9. **Widget 排队命令只在数据库写入时消费**：`homeWidgetAutoRefreshProvider` 在挂载冷启动与 App 回到前台时触发刷新与命令消费（`home_widget_provider.dart`、`home_widget_provider_test.dart`）。
10. **iOS UIScene 下 AppDelegate 通道未注册**：改为在 `didInitializeImplicitFlutterEngine` 通过插件注册表 messenger 注册 `widget_commands` 与 `system_calendar`（`ios/Runner/AppDelegate.swift`）；本机无法编译 Swift，需 iOS CI/真机确认。
11. **Windows 通知动作参数与 payload 不匹配导致动作静默失效**：Windows action arguments 改为编码 `action|payload`，响应解码同时兼容普通点击与动作；事件提醒不再提供无效的 Mark Complete（`notification_service.dart`、`notification_background_test.dart`）。

## 3. 项目状态清理记录

- `docs/ROADMAP.md` 顶部阶段已从旧的 PR #124 更新为 R10 正式产品质量收口，版本状态、已交付范围与未验收项与 `v0.36.0` 对齐。
- #130（GLIBC 检查失败关闭）与 #134（whitespace 自测）已纳入 `chore/r10-gates-roadmap` 分支，避免长期悬空。
- 已关闭 16 个已被主分支覆盖或过期的 PR：#128、#127、#126、#122、#121、#120、#119、#118、#117、#116、#115、#114、#113、#107、#98、#131；每个均留言说明替代关系。

## 4. 本轮未修/需真机确认的风险

- **Windows 未打包 Toast 冷启动激活链**：应用完全退出后点击 Toast 的系统激活依赖 AUMID/CLSID/本地服务器注册；本轮未改 Windows 原生打包/注册链，需在 Windows 真机验证。
- **macOS Widget 打开链接的 occurrence 身份**：iOS 路径已携带 occurrence，macOS 原生 Widget 链接构造仍需在 macOS 环境核对。
- **iOS Swift 改动编译验证**：本机为 Windows，`AppDelegate.swift` 改动只能通过仓库 iOS 构建门禁或 Mac 构建确认。
- **跨设备真实同步与后台同步**：仍以真实服务器/账号与两台设备为准，后台同步尚未重建。

## 5. 自动化验证记录（2026-12-22）

| 检查 | 结果 |
|---|---|
| `dart analyze .` | PASS：No issues found |
| `flutter test --no-pub` | PASS：793 项全部通过 |
| `cd server && dart test` | PASS：282 项全部通过 |
| `packages/dayspark_contracts` `dart test` | PASS：57 项全部通过 |
| `packages/dayspark_recurrence` `dart test` | PASS：37 项全部通过 |
| `python3 tool/check_whitespace.py` | PASS：1165 个文本候选干净 |
| `python3 tool/scan_hardcoded_paths.py` | PASS |
| `bash tool/check_version_consistency.sh` | PASS：5 个标记与 `pubspec.yaml` 一致 |
| `python3 tool/guard_test_tampering.py` | PASS |

自动化通过只代表代码路径和测试断言满足，不代表第 2.2 节平台真实交互已经验收。
