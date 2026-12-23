# UX 缺陷与功能真实性审计（2026-12-24）

基线：`main` @ `56501f72`。本文只记录代码事实与用户真机反馈，供后续修复和
对照「Todo清单」的交互做法使用。所有文件路径相对仓库根目录。

## 一、UX / 交互缺陷清单（交给逆向 Todo清单项目参照）

### 1. 页面与导航几乎没有转场动画

- **现象**：进入详情、设置、搜索、帮助，返回，切换标签等衔接全部瞬间硬切，
  用户描述为「几乎什么动画都没有」。
- **根因**：`lib/core/theme/app_theme.dart:274` 给 Android / iOS / macOS /
  Windows / Linux 全部平台装了 `_NoAnimationPageTransitionsBuilder`
  （`app_theme.dart:298`），其 `buildTransitions` 直接 `return child`，路由转场
  时长实际为 0。Material / Cupertino 自带的前进、返回、共享轴转场全部被关掉。
- **注意**：`showR9Sheet` 走 Flutter 的 `showDialog` / `showModalBottomSheet`
  （`lib/ui/r9/primitives.dart:1162`），弹窗自身仍有默认动画；缺的是页面级路由
  转场以及列表/选中/展开等局部动效。
- **期望**：恢复符合平台习惯的页面转场（Android 前进/返回预测式或 fade-through，
  桌面端轻量淡入/位移），弹窗、面板展开、完成/撤销、选项切换有一致的微动效，
  并尊重系统「减少动画」设置。

### 2. 日历左右滑动手感差，且月视图切换会整屏闪烁 / 黑屏

- **现象**：
  - 左右滑月份/周/日时，当前页只是被推出去一点，随即跳成新数据，没有相邻页
    跟随手指并排滑入的效果；用户评价「左右滑动的动画好垃圾」。
  - 在主界面月视图直接左右滑，屏幕会黑屏或白屏闪一下。
- **根因**：
  - `R9HorizontalSwipe`（`lib/ui/r9/primitives.dart:1217`）是自定义
    `GestureDetector` + 140ms `AnimationController`。滑动结束后只把当前页
    平移到屏宽的 32%（`primitives.dart:1290`），动画完成才调用 `onNext/onPrevious`
    并瞬间把位移归零，页面内容原地换成新月份；没有 `PageView`、没有相邻页预构建/
    预览、没有跟手翻页和回弹。
  - 月/周/日视图都用它包裹（`lib/ui/r9/pages/calendar_page.dart:290`、`:351`、
    `:417`）。
  - 翻页会改变 `rangeKey`，触发按范围查询的 provider 重新加载；此时
    `eventAsync/allocationAsync/todoAsync/instanceStateAsync` 任一
    `isLoading && !hasValue`，整页就被替换成全屏 `CircularProgressIndicator`
    （`calendar_page.dart:87-94`），旧内容被卸载，所以肉眼就是闪一下/闪黑。
- **期望**：真 `PageView`（或等价跟手分页），左右露出相邻周期内容，松手按速度/
  距离决定翻页或回弹；翻页时保留上一周期内容或局部骨架，不整页替换成 spinner。

### 3. 年月选择层级绕、年份网格不能滑

- **现象**：
  - 月视图点左上角「2027年2月」，先弹出一个更小的月历对话框；再点对话框里的
    「2027年2月」，才进入年份网格。用户认为多此一举。
  - 年份网格只能点左右箭头，不能左右滑动切 12 年。
- **根因**：
  - 日历左上角标题触发 `showR9BrowsePicker`（`calendar_page.dart:568`），它固定
    先展示 `_MonthGrid` 的默认 `days` 面板（`date_pickers.dart:512`、`:135`）；
    标题点击回调 `onTitleTap: _openYears`（`date_pickers.dart:276`）只在第二次
    点击时才把面板切到年份，选年后进月份面板，选月后再回日期面板。
  - 年份网格 `_buildYears`（`date_pickers.dart:330`）只有 `_panelHeader` 的
    左右箭头改 `_yearPageStart`，没有 `R9HorizontalSwipe`；月份网格同样只有箭头。
    只有最内层日期网格有滑动（`date_pickers.dart:278` 起）。
- **期望**：点「2027年2月」直接进入年月快选（年/月同屏或年 → 月一层到底），
  年、月网格都支持水平滑动切页并保留箭头兜底；避免「月历套月历」的重复层级。

### 4. 全应用字号偏小，且没有字体大小设置

- **现象**：手机上看整页正文、按钮、说明、底部导航字都小，页面信息密度高。
- **事实与根因**：
  - 字号集中在 `lib/ui/r9/tokens.dart`：`micro` 10.5、`meta/headMeta/groupLabel`
    11.5、`dockLabel` 11、`button` 12、`fieldLabel` 12.5、`body/fieldValue` 13、
    `planTitle` 13.5、`rowTitle 14.5 / rowTitleMobile 15`
    （`tokens.dart:121-189`）。大部分内容文字在 10.5–13 logical px。
  - `main.dart`、`app_theme.dart` 没有覆盖 `TextScaler`，系统字体放大仍然生效；
    但应用内没有字号档位或缩放设置（`appearance_settings.dart` 只有主题模式、
    风格、强调色等），用户无法在默认系统字号下把应用调大。
- **期望**：移动端正文至少 14–15、说明/元信息不低于 12；提供应用内字号档位
  （标准/大/特大）或全局缩放并保证布局不溢出；触摸区随字号同步变大。

### 5. 可点击目标普遍偏小，手指容易误触

- **现象**：按钮、图标按钮、行内文字操作视觉和热区都小，密集排列下容易点错。
- **根因（代码实测）**：
  - `R9Button` 默认高 32、`small` 28、`large` 36、`tall` 40、显式 `height` 才 44
    （`primitives.dart:122`、`:156`）。
  - `R9IconButton` 默认 `size = 32`，图标 16–17（`primitives.dart:37-47`），
    而日历头部、弹窗关闭、详情页大量使用它。
  - `R9TextAction`（编辑 / 新增 / + 安排时间）最小高 28 且
    `tapTargetSize: shrinkWrap`（`primitives.dart:79-101`）。
  - 仅完成圈例外：视觉 `checkSize = 19` 但有 `checkHit = 44`
    （`tokens.dart:202-203`）。
  - 对照 Material / iOS 最小触摸目标 44–48 dp，大多数按钮只有 28–36。
- **期望**：所有可点击控件热区 ≥ 44–48 dp（可用 `ConstrainedBox` / `padding`
  扩大热区而不必同比放大图标），相邻操作之间留足间距；行内文字操作给整段热区。

### 6. 其他已知交互缺口（与本轮日历问题同源）

- 周视图、日视图的日期切换也走 `R9HorizontalSwipe`，与月视图同款缩进 + 硬切，
  并同样在 `rangeKey` 重新加载时整屏 spinner。
- 日期选择器里只有「日期网格」有滑动，月份网格与年份网格都没有滑动
  （`date_pickers.dart:330-405`）。

## 二、「系统闹钟」真实性审计

**结论：`alarm` 插件是真实接入的，不是 Dart 假实现；但它不是系统时钟那种
「闹钟」，只是提醒的响铃后端。当前链路存在前置条件被静默跳过、无排程反馈、
无真机投递证据的问题，用户开启后完全可能一个闹钟都没有排上。按产品体验属于
「宣称/命名大于实际」，需要重做或明确降级说明。**

已确认为真的部分：

- `lib/infrastructure/platform/alarm_service.dart:54` 封装 `package:alarm`
  （5.2.1），Android 合并清单已带入插件权限与 `AlarmReceiver` / `BootReceiver` /
  `AlarmService`（`build/app/intermediates/merged_manifests/.../AndroidManifest.xml`）。
- `assetAudioPath: null` 时插件使用系统默认闹钟铃声（`alarm-5.2.1` README 与
  `AudioService.kt`），`loopAudio`、`vibrate`、全屏 Intent 均由插件处理。
- 真机相关的单元测试 `test/infrastructure/alarm_service_test.dart` 只覆盖 fake
  `AlarmBackend` 的 init/OFF/ON/恢复顺序，不验证系统实际响铃。

为什么用户「开了闹钟却没有系统闹钟提醒」：

1. **没有独立闹钟入口**：应用内没有任何「新建闹钟」界面；必须先在待办/日程的
   提醒里设置一个未来的提醒时刻，开关打开后才会由
   `ReminderReconciler` 把提醒计划同步为系统闹钟
   （`lib/domain/records/reminder_reconciler.dart:272`）。只打开开关、没有提醒，
   或提醒时间已过，就不会排任何闹钟，界面也不会提示「当前没有已排程闹钟」。
2. **通知权限被拒时，闹钟被整体跳过**：`_reconcile()` 在
   `notificationPermission() == notGranted` 时直接 `return`
   （`reminder_reconciler.dart:71-72`），而 `_reconcileSystemAlarms` 在函数末尾
   才调用（`:202`）。于是 Android 13+ 没给通知权限时，开「系统闹钟」也完全不会
   排闹钟；设置页又没有系统闹钟排程状态提示。
3. **Android 设置页没有请求通知权限的按钮**：`showsApplePermission` 只对
   iOS/macOS 为真（`lib/ui/r9/pages/settings/notification_settings.dart:79-92`），
   Android 只显示权限状态文字；首次弹窗拒绝后，用户只能自己去系统设置，页面
   不会解释「因此闹钟也不会响」。精确闹钟权限行也只在系统返回不可用时才出现
   （`:141`）。
4. **未做过真实系统闹钟投递验收**：`docs/FEATURE_TEST_MATRIX.md:33` 明确把
   “Actual scheduled alarm delivery … on physical Android/iOS devices” 列在
   Remaining gap；已有 MuMu 验证记录只证明了普通通知与 `RTC_WAKEUP` 排程，
   不是 `alarm` 插件的响铃 / 全屏闹钟链路。
5. **小问题**：`stopButton: 'Stop'` 硬编码英文（`alarm_service.dart:168`、`:254`），
   未本地化；开关文案「系统闹钟」让人以为是系统时钟闹钟，而不是提醒响铃方式。

建议判定：要么把它重做/明确定位为「提醒响铃（使用系统闹钟铃声）」并补齐：
打开前检查通知 + 精确闹钟权限、显示已排程数量/下一次响铃时间、提供响铃测试、
去掉「系统闹钟」这种会让人以为是独立闹钟的命名；要么直接移除该开关，只保留
本地通知，避免继续误导。修复后必须做一次真实 Android 锁屏/后台/杀进程响铃测试。

## 三、「宣称已做但实际是假的/不完整」审计

全仓 `lib/` 未发现 TODO / stub / mock 生产实现（`Mock`/`Fake` 仅在测试与
`InMemoryWidgetCommandTransport` 测试接缝里）。逐项核对 README、ROADMAP、
changelog、SPEC 的宣称：

| 功能 | 宣称来源 | 实际核查 | 判定 |
| --- | --- | --- | --- |
| AI 助手 / 自然语言 | README：「AI 接口（客户端自然语言创建）」 | `ai_provider.dart` 真实 `Dio` 调 `${baseUrl}/chat/completions`；设置页可配任意 OpenAI 兼容端点/Key/模型。界面明确区分：提案页是本地规则解析（不联网），对话页才是远端模型（`r9_ai_strings.dart:12, 39, 56`）。 | **真实**（提案不是 LLM，但 UI 已如实说明，不算假） |
| 自托管同步 / MCP Server | README：「自研 Dart 同步后端…断线重连」「MCP Server」 | `server/` 有真实实现、契约与测试；客户端有 outbox、SSE、同步引擎。 | **实现真实**，但 README 的「自动重连/同步」偏乐观：`docs/ROADMAP.md:66` 明确「后台同步仍未重建，当前依赖前台触发与手动 Sync Now」 |
| 提醒 / 本地通知 | README：「本地通知与精确闹钟，完成/改期/恢复全生命周期调度」 | Android / iOS / macOS / Windows 有真实插件调用与对账；Linux/Web 的 `supportsScheduling == false`（`notification_service.dart:590-591`），设置页显示不支持。 | **有条件真实**：README 没标注 Linux/Web 不可用；Android 真机重启恢复、iOS 真机冷启动仍列为未验收 |
| **系统闹钟** | README：「精确闹钟」；设置页「系统闹钟：在提醒时刻用系统闹钟响铃」 | 见第二节：是真实插件但只是提醒响铃后端，非独立闹钟；通知权限被拒时静默跳过；无排程 UI/反馈；无真机响铃验收。 | **命名与体验上近似「假闹钟」**，需要重做或改名补权限/反馈/验收 |
| 系统日历双向同步 | ROADMAP R11 称代码与测试完成、待真机验收；README 未列 | Android `CalendarContract`（MainActivity.kt）与 iOS `EventKit`（AppDelegate.swift）均有真实实现与 Drift schema；Android 模拟器只验证了读取；写入回环与 iOS 真机未验收。 | **代码真实，验收未闭环**；不应对外称「已完成」 |
| 桌面小组件（Android 三变体 + iOS/macOS WidgetKit） | README：「勾选与快速添加」 | Android 三个 Provider、iOS/macOS Widget extension target 均真实存在；「快速添加」实际是 `dayspark://quick-add` 深链打开应用内新建页，不是组件内直接写入；ROADMAP:63 将 widget / Quick Add 交互列为仍需真机证据。 | **大部分真实**；「快速添加」是跳转不是内联写入，真机交互待验收 |
| 六大云盘同步 | `docs/changelog.md:133-136` 记录了用户需求，但同处标注「未实现，任务未完成」；`docs/cloud-sync-providers.md` 只是官方 API 能力核查 | `lib/` 与 `server/` 搜不到 OneDrive / Google Drive / Dropbox / WebDAV / 百度 / 115 实现；夸克判定无官方第三方 API。 | **明确未实现**（文档已如实标注，不应在别处宣称已做）；README 也未列 |
| Apple 平台产物 | README 顶部平台列表、构建命令仍含 macOS / iOS | 2026-12-24 已从 `release.yml` 删除 iOS/macOS 构建并移除托管 Apple CI；当前 release 只出 Android / Windows / Linux / Web。 | **文档与发布产物不一致**：README 仍暗示可发布 Apple 包 |
| 备份 / ICS / 统计与复盘 / 重复规则 / 标签搜索 | README、changelog | 均有对应真实服务/页面/测试（`backup_service.dart`、`ics_service.dart`、`todo_stats.dart`、`dayspark_recurrence` 等）。 | **真实** |
| FocusSessions / 专注时长统计 | 未在 README 宣称；ROADMAP 明确未包含 | 无实现。 | **未宣称，不算假功能** |

### 需要优先处理的「真假」问题（按用户感知排序）

1. **系统闹钟**：改名/重构交互或移除；补权限前置、排程反馈、真机响铃验收。
2. **README 平台与能力表述**：补 Linux/Web 通知不可用、Apple 包不再随
   release 产出、后台同步仅前台触发；避免「跨平台 / 精确闹钟」造成期待落差。
3. **系统日历双向同步**：真机完成写入/删除/冲突验收后再称完成。
4. **云盘同步**：保持现状（未实现），不要在 UI/README 中新增入口。
