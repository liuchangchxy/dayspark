# 2026-12-24 用户反馈审计 · UX 缺陷与旧版遗留只读调查

- 状态：**已调查待汇总，暂不修改产品代码，等待 Todo清单第二轮逆向结果返回后统一汇总**
- 来源：用户本轮 14 项反馈（含思维导图分类线索）与只读源码调查
- 产品代码是否修改：否（仅创建 `docs/feedback/README.md` 与本文件）
- 调查基线：`main` 分支当前工作区，当前 HEAD `7a8ee978`（`2026-12-24` 已完成一轮 UX 修复 `bde90ff4`）
- 说明：本文件只记录源码事实、根因定位与验证条件；所有项暂不排期、不修改 `lib/`、`test/`、`android/` 等产品代码。修复方向仅供下一轮统一汇总时决策。

## 思维导图分类

```text
2026-12-24 用户反馈（14 项）
├─ A. 视觉渲染与几何布局
│  ├─ A1 日期选择器年视图：12 个迷你月历过密/过小、深色灰暗看不清 (#1)
│  ├─ A2 Composer chip 不对齐：「无优先级」与截止/时间/重复错位 (#2)
│  ├─ A3 按钮与圆形头像区域彩虹纹噪点 (#3)
│  ├─ A4 主题风格卡片圆点颜色全部相同 (#4)
│  ├─ A5 统计/复盘 5 个指标卡固定窄宽、左侧挤堆留白 (#6)
│  ├─ A6 英文分段控件 Unscheduled 溢出白框被遮挡 (#8)
│  ├─ A7 待安排搜索框出现放大镜 + 内层 Title 边框的嵌套输入框 (#9)
│  └─ A8 手机周视图右下角 + 悬浮按钮重复创建入口 (#10)
├─ B. 信息架构、导航与文案
│  ├─ B1 底部导航拖拽换序无说明，启动页面与导航顺序不联动 (#5)
│  ├─ B2 「我的」页泄漏内部开发说明文字 (#11)
│  ├─ B3 「界面语言」「启动页面」放在「外观」分组 (#12)
│  ├─ B4 账号与同步机制说明不清 (#13)
│  └─ B5 AI 配置页双返回按钮，且返回跳到旧版「通用」页 (#14)
└─ C. 平台能力验证
   └─ C1 MuMu 模拟器安装 Google 组件验证系统日历写入 (#7)
```

---

## A. 视觉渲染与几何布局

### F-01 日期选择器年视图：12 个迷你月历字小、过密、深色灰暗

- 位置：`lib/ui/r9/pages/pickers/date_pickers.dart`
  - 年视图面板：`_MonthGridPanel.years`、`_buildYears`（535–576）、`_buildYearPage`（578–613）、`_miniMonth`（615–673）、`_miniCell`（675–716）。
  - 密度常量：`_miniRowHeight = 15`、`_miniMonthHeight = 108`、`_miniRowGap = 6`（146–150）；年视图总高 `108*4 + 6*3 + 4 = 454`（149–150）。
  - 每格：`Container(width: 15, height: 14)`（694–695），文字 `fontSize: 10, height: 1`（708），7 列用 `Expanded` 平分（652–668）。
  - 颜色：非本月日期 `ds.faint.withValues(alpha: 0.45)`（688）；本月普通日 `ds.ink2`；今天/选中用 `ds.primary`/`ds.ink`（686–702）。
- 根因：
  1. 迷你月历被压进 108px 高、约 100px 宽的格子（手机 360dp 时每列仅约 14px），却用固定 `15×14` 的日期单元和 10px 字号；`Expanded` 约束下 15px 宽单元还会互相触碰/重叠，2 位数日期余量极小，放大字号（全局字号偏好 1.12/1.25，见 `theme_provider.dart` 的 `TextScaleOption`）时固定 14px 行高更容易裁切。
  2. 深色模式底色 `darkBackground #131311`（`lib/core/theme/app_colors.dart`；实际取 `ds.faint`，dark 为 `#6E7069`），叠加 `alpha: 0.45` 后非本月日期对比度极低，呈现「灰暗看不清」；同时迷你月历没有星期列标题，只靠 10px 数字辨认。
  3. `_miniMonth` 标题 12px（643–646），整块没有最小触控/可读尺寸约束；年视图由标题点击进入（`_openYears` 218）或 `startInYearView`（833）打开，没有响应式列数（桌面/手机都是 3×4）。
- 隐藏根因/遗留：年视图是 `bde90ff4` 新增的「二级日期选择器」功能，但沿用了原月视图的固定像素写法，未接入 `R9Type` 最小可读档位与 `textScale` 响应式布局；`ds.primary` 今日高亮只体现在月标题和淡色底块，选中的深色格仅 15×14，视觉权重很低。
- 结论/建议方向（未实施）：提高迷你格与行高/月高、使用可读字号下限并在小屏改 2 列或加宽月份、提高非本月日期与深色模式对比度、让固定格子随文字缩放。

### F-02 Composer「无优先级」chip 与同行其他 chip 垂直不对齐

- 位置：`lib/ui/r9/pages/composer.dart:423-450`（优先级 chip 用 `PopupMenuButton<int>` 包裹 `R9Chip`）；`lib/ui/r9/primitives.dart:229-321`（`R9Chip`）。
- 根因：
  - `R9Chip` 当 `onTap != null` 时返回 `MouseRegion → GestureDetector → Padding(padding: EdgeInsets.symmetric(vertical: large ? 4 : 6), child: content)`（`primitives.dart:307-318`），总高 32+12=44。
  - 而 `PopupMenuButton` 的 `child` 是 `R9Chip(onTap: null)`（`composer.dart:434-449` 未传入 onTap），命中 `if (onTap == null) return content;`（`primitives.dart:307`），总高仅 32px，且没有 6px 上下留白与点击态。
  - 外层是 `Wrap(spacing: 5, runSpacing: 5)`（`composer.dart:554-561`），默认 `crossAxisAlignment: WrapCrossAlignment.start`，所以「无优先级」比「设置截止 / 安排时间 / 重复」整体上浮 6px。
  - 附加观察：该 chip 的选中条件写成 `selected: draft.priority == 1`（`composer.dart:441`），只有「低」优先级会显示为选中态，与本注释「始终显示当前级别」不一致。
- 隐藏根因/遗留：`R9Chip` 把「点击热区留白」耦合到 `onTap` 是否存在，导致所有用 `PopupMenuButton`/无回调包裹 chip 的位置都存在同类高度差；这是共享原语的接口缺陷，不是 composer 单独排版问题。
- 结论/建议方向（未实施）：把 chip 的可视高度与热区留白分离（或让 `PopupMenuButton` 也走统一 chip 容器），并修正优先级选中语义。

### F-03 按钮 / 圆形头像区域出现彩虹纹噪点（左右滑、上下拉时）

- 位置：
  - 全局 splash：`lib/core/theme/app_theme.dart:75` `splashFactory: InkSparkle.splashFactory`（`ThemeData` 全局设置）。
  - 复用 `Material/InkWell` 的按钮与头像：`lib/ui/r9/primitives.dart:122-222`（`R9Button`：`Material` + `InkWell`，187–190）、`primitives.dart:37-77`（`R9IconButton`，`Material` + `InkWell`，59–62）、`lib/ui/r9/shell.dart:1097-1136`（`_AvatarButton`：`InkWell` + `customBorder: CircleBorder()`，1113–1123）、`shell.dart:112-130` 顶栏各区（搜索/AI/设置按钮均 `InkWell`）。
  - 日历手机 FAB：`lib/ui/r9/pages/calendar_page.dart:2014-2042`（`Material(shape: CircleBorder)` + `InkWell(customBorder: CircleBorder)`）；其它圆形点/头像容器见 `me_page.dart:277,314`、`settings_common.dart:523` 等。
- 已观察事实：
  - 全 `lib/ui/r9` 没有图片、渐变、`ShaderMask`、`BackdropFilter`、`CustomPaint` 填充或自定义 shader（检索 `Image.`/`Gradient`/`ClipRRect`/`ShaderMask` 只命中 `stats_page.dart:307` 的进度条裁剪等少量位置）。
  - 按钮和圆形头像共同点都使用 Material 的 `InkWell`，因而共享全局 `InkSparkle` 水波纹 shader；`InkSparkle` 依赖片段着色器（`ink_sparkle.frag`），在部分 Android 模拟器（尤其 MuMu 的虚拟 GPU/软件 GL）或 Impeller/Skia 后端上会产生彩色噪点/彩虹纹类渲染伪影。
  - `android/app/src/main/AndroidManifest.xml:23` 开启 `hardwareAccelerated="true"`；仓库未显式配置 Impeller 开关。
- 待验证假设（区分于已确认事实）：最可能触发点是全局 `InkSparkle` shader 与模拟器/渲染后端的兼容性，其次才是 Impeller/GPU 驱动本身；仅凭静态源码无法判定属于哪一层，需在 MuMu 与真机做 A/B：
  1. 临时把 `splashFactory` 换成 `InkRipple.splashFactory` 或 `NoSplash.splashFactory` 复测同滑动手势；
  2. 在 MuMu 与物理机分别用 Skia/Impeller 启动对比；
  3. 若禁用 splash 后噪点消失，则可确认与 `InkSparkle` 相关。
- 隐藏根因/遗留：这是全应用统一主题行为，不是单个头像组件问题；若确认，所有 `InkWell` 按钮/列表行都可能出现，且容易在模拟器截图里被误判为「单页面 bug」。
- 结论/建议方向（未实施）：等 A/B 验证后，优先考虑全局改用稳定 splash 或按平台降级 `InkSparkle`，并补充真机回归。

### F-04 主题风格 4 个卡片圆点颜色全一样，未体现各自风格配色

- 位置：
  - 卡片渲染：`lib/ui/r9/pages/settings/appearance_settings.dart:49-64`（`AppThemeStyle.values` 生成 `_StyleChoice`）、`196-289`（`_StyleChoice`）；圆点取色 `color: palette.primary`（**245**），圆点 7×7（241–247）。
  - 调色板定义：`lib/core/theme/app_colors.dart:407-582` 的 `mistLight/mistDark`（407/436）、`sageLight/sageDark`（465/494）、`plumLight/plumDark`（523/552）全部用 `DsColors.light/dark.copyWith(...)` 覆盖纸面/表面/墨色/语义色，但**没有覆盖 `primary`**；`DsColors.light.primary` 固定为 `AppColors.lightAccent #C2410C`（197 / 28），`DsColors.dark.primary` 固定为 `#E0703C`（233 / 61）。
  - 风格与强调色耦合：`lib/domain/providers/theme_provider.dart:74-86` 每个 `AppThemeStyle` 带 `accentId` 和 `suggestedAccent`（87）；`setStyle`（125–134）切风格时额外把 `suggestedAccent` 写入 `themeColorProvider`（`setAccent(style.suggestedAccent)`，131–133）；`ThemeColorNotifier` 再单独持久化 `theme_color`（164 起）。`AppTheme._buildTheme`（`lib/core/theme/app_theme.dart:21-27`）在 `accentOverride != base.primary` 时用 `base.withAccent(accentOverride)` 叠加强调色（`app_colors.dart:341-361`）。
- 根因：风格预览色板本身 `primary` 未按风格定义，4 套 `palette.primary` 都等于默认陶土色，导致 `_StyleChoice` 的圆点全部显示同一种橙红；风格真正改变的是纸面/墨色/语义色等 token（差异很小），且卡片预览只看 `bg` 和 `primary`。同时「主题风格」和「强调色」是两套独立偏好：切风格会强制改强调色，但改了强调色后风格预览圆点仍按 `palette.primary` 显示，并不能反映当前强调色或风格建议色。
- 隐藏根因/遗留：`AppThemeStyle` 与 `AppAccent` 两套枚举各自维护颜色 id 映射；`DsColors` 风格色板漏掉 `primary` 覆盖，导致「风格调色板」与「建议强调色」语义分裂，且 `_StyleChoice` 没有使用 `option.suggestedAccent` 或应用后的完整色板。
- 结论/建议方向（未实施）：统一风格色板的 primary 定义，或卡片预览明确取自 `suggestedAccent.resolve(brightness)`，并重新梳理「切风格是否覆盖强调色」的产品规则。

### F-05 统计与复盘 5 个指标框未占满宽度、挤在左侧

- 位置：`lib/ui/r9/pages/stats_page.dart`
  - 页面主体约束：`Align(topCenter) + ConstrainedBox(maxWidth: 720)`（143–149）。
  - 指标区：`_SummaryGrid` 使用 `Wrap(spacing: 10, runSpacing: 10)`（168–190）；`_StatCard` 固定 `width: 160`（239–256，`width: 160` 在 **248**）。
  - 5 个指标卡：`stats:completed`、`stats:due`、`stats:rate`、`stats:effort`、`stats:overdue`（180–236）。
- 根因：5 张卡宽度固定 160，`Wrap` 默认左对齐且不拉伸；手机可用宽度约 360dp 时 `160+10+160=330` 超过内宽（约 328），每行只能放 1 张，右侧留出约 160dp 空白；更宽的手机/桌面每行 2–3 张，同样在右侧留下大片空白。卡片本身不随 `Expanded`/网格列宽自适应。
- 隐藏根因/遗留：统计页使用与其它页不同的布局范式（固定像素 + Wrap），既没有复用响应式网格，也没有按日/周/月适配 5 列/2+3 分布；`stats_page.dart` 是 R10 新补的本地统计页（`4edcf4e7`），未经过完整响应式回归。
- 结论/建议方向（未实施）：使用 `LayoutBuilder`/等宽网格或 `Expanded` 行布局，让卡片按可用宽度平分。

### F-06 英文界面分段控件 `Unscheduled | All | Due` 文字溢出白框被遮挡

- 位置：
  - 手机入口：`lib/ui/r9/pages/todo_page.dart:370-397` `_mobileFilters`，`R9Segmented<R9TodoMode>(expanded: true)`（376–386），选项文案来自 `lib/l10n/r9_strings.dart:74-76`（`unplanned` = `Unscheduled`，`allTodos` = `All`，`due` = `Due`）。
  - 控件实现：`lib/ui/r9/primitives.dart:336-412`（`R9Segmented`，`expanded` 时每个选项包 `Expanded`，380–403）；`414-478`（`_Segment`）：`AnimatedContainer` 内水平 padding 11（446），内部 `Row(mainAxisSize: MainAxisSize.min)`（454–455），`Text(label)` 无 `maxLines`/`overflow`/`FittedBox`（468–476）。
- 根因：手机宽 360dp 时，外层 `Row` 中过滤按钮占 44 + 间距 8 + 两侧 padding 24，剩余约 284dp 由 3 个 `Expanded` 平分，每段约 94.7dp；`Unscheduled` 在 13px（`R9Type.button`）下文本宽约 85px 加水平 padding 22px ≈ 107px，超过段宽，`Row(mainAxisSize.min)` 溢出；选中态白底来自 `AnimatedContainer` 自身宽约 95px，文字向右溢出白框并被下一段盖住或裁切。该 Tab 行只此一处强制 `expanded: true` 并直接放英文长词，无响应式降级。
- 隐藏根因/遗留：`R9Segmented` 的 `expanded` 模式假设标签不超过段宽，但所有页面共用同一基础控件（桌面 `_head` 未 expanded 时也可能在其他窄容器溢出）；英文列比中文长 2–3 倍的问题没有统一的文案长度约束/自动省略机制。
- 结论/建议方向（未实施）：expanded 段内文本加 `FittedBox`/省略或减少 padding，或在英文下缩短标签/允许横向滚动/调整布局。

### F-07 待安排页面出现「放大镜 + Title 边框输入框」的嵌套输入框

- 位置：
  - 主题定义的全局输入装饰：`lib/core/theme/app_theme.dart:139-161`（`inputDecorationTheme` 设置了 `filled: true`、`border: OutlineInputBorder`、**`enabledBorder` 151–154**、**`focusedBorder` 155–158**、`contentPadding` 143–146）。
  - 桌面待安排栏：`lib/ui/r9/pages/planning_panel.dart:176-201`（外层 34px 高带边框 `Container`，内含 `Icon(Icons.search)` 183 和 `TextField` 184–199）；`TextField` 的 `InputDecoration` 仅写 `isDense: true`、`border: InputBorder.none`（190–198），**未设置 `enabledBorder`/`focusedBorder`**。
  - 手机待安排 Sheet：`planning_panel.dart:621-646`（外层 38px 边框 `Container`，`Icon(Icons.search)` 628，`TextField` 632–644）同样只写 `border: InputBorder.none`（637）。
  - 文案：`lib/l10n/r9_calendar_strings.dart:138-139`，提示词 `标题` / `Title`。
- 根因：Flutter `InputDecoration` 中 `enabledBorder`/`focusedBorder` 的优先级高于 `border`；主题层设置了全局 `enabledBorder`/`focusedBorder`，单个 `TextField` 只写 `border: InputBorder.none` 并不能移除它们，于是外层 `Container` 边框 + 内层主题 `OutlineInputBorder`（还带 `filled`、主题 `contentPadding`）同时出现，左侧放大镜在外层、右侧 `Title` 输入框又画出一圈边框，形成嵌套。相同正确用法（同时写 `border/enabledBorder/focusedBorder/disabledBorder: InputBorder.none`）可见 `composer.dart:266-269`、`composer.dart:725-728`、`search_page.dart:498-501`、`editors.dart:480-483`、`settings_common.dart:432-434`。
- 系统性同源点：`lib/ui/r9/pages/ai_review.dart:643-649` 的 `_textField` 也只写了 `border: InputBorder.none`，同样会受全局 `enabledBorder/focusedBorder` 影响而出现额外边框（尚未被用户单独点名）。
- 隐藏根因/遗留：主题全局边框与 `InputBorder.none` 的契约未文档化，5 处正确规避、3 处遗漏，属于跨页面共享样式约定不一致。
- 结论/建议方向（未实施）：统一封装无边框输入组件或修正这两处 missing enabled/focusedBorder；同时审查 `ai_review.dart`。

### F-08 手机周视图右下角 `+` 悬浮按钮回归，且与其他创建入口重复

- 位置：`lib/ui/r9/pages/calendar_page.dart`
  - `build` 中手机判断：`if (context.r9Desktop) return body;` 后无条件用 `Stack` 叠放 FAB（140–158）：`Positioned(right: 14, bottom: 122, child: _CalendarFab(...))`；`_CalendarFab` 定义在 2014–2042，48px 圆形 + `R9Shadows.one` + `Icon(Icons.add, size: 20)`（2039）。
  - 触发动作：点击 FAB 调用 `openR9Composer(... kind: R9ComposerKind.event, origin: calendar, date: browse, fresh: true ...)`（151–157）。
  - 已存在的创建入口：同一 `body` 底部 `R9ComposerSlot(origin: R9ComposerOrigin.calendar, fallbackDate: browse)`（138）；`R9ComposerBar`（`lib/ui/r9/widgets.dart:793-895`）自带 `Icon(Icons.add, size: 14)`（828）与「记一件事……」文案（`lib/l10n/r9_strings.dart:45-46`），点击同样打开 composer；桌面端顶栏还有 `onAdd` 加号按钮（`calendar_page.dart:1843-1848`）。手机端 `_CalendarHeader` 注释也明确「creating an event lives in the floating + (`.m-fab`)」（1852–1854），说明手机端刻意隐藏了头部加号。
- 根因：`_CalendarFab` 位于「手机非桌面」分支，未限定视图模式，因此月/周/日三个视图都会出现（用户感知为周视图回归）；它来自原型 `mobile.js .m-fab` 的设计（注释 142、2012–2013），与底部 `R9ComposerSlot` 的「记一件事」创建入口同时存在，两个入口都调 `openR9Composer`（一个是 event 默认、一个是 `origin: calendar` 也默认 event），形成重复创建入口。位置 `bottom: 122` 只是硬编码避让，不感知键盘、规划栏（week/day 底部 `_MobilePlanningBar`）或 composer 展开高度。
- 隐藏根因/遗留：`02b`/`03beae3b` 附近原型对齐时保留了 `.m-fab`，但后续统一底栏 composer 后又叠加了一个入口；手机端「新建」入口语义不一致（顶栏无加号、底部有 composer 输入条、悬浮又有 + 按钮）。历史：`git log -S "_CalendarFab"` 显示由 `03beae3b` 引入，`bde90ff4` 仍保留。
- 结论/建议方向（未实施）：确认产品规则后删除或仅保留一个创建入口（周/日/月一致），若保留 FAB 则处理与规划栏/composer 的遮挡和重复问题。

---

## B. 信息架构、导航与文案

### F-09 底部导航可拖拽换序，但设置无说明；「启动页面」未与底部导航顺序联动

- 位置：
  - 导航顺序状态：`lib/ui/r9/state.dart:44` `dockOrder`（默认 `[today, todo, calendar, me]`，45–50），持久化 key `r9_workspace_dock_order`（159/177/230–231），`_parseDockOrder` 容错（239–253），`reorderDock`（255–267）。
  - 拖拽 UI：`lib/ui/r9/shell.dart:827-885` `_dock`，`ReorderableListView.builder`（844）+ `ReorderableDelayedDragStartListener`（858，长按拖拽），只在手机 dock 渲染（537）；桌面顶栏固定顺序（730 起）。
  - 启动页面：`lib/domain/providers/default_tab_provider.dart:4-31`，独立 preference `default_tab`，枚举 `AppTab { action, calendar, todos }`（6），**没有 `Me`**；设置 UI 在 `lib/ui/r9/pages/settings/appearance_settings.dart:110-121`，仅展示 `今天/待办/日历` 三个选项。应用启动时 `shell.dart:142-150` 直接读取 `prefs.getString('default_tab')` 映射到 `R9View`。
  - 设置文案：`lib/l10n/r9_settings_strings.dart:114-123`，`startupNote` 仅说「下次打开应用时落在该页面」；全 `lib/l10n` 与 `lib/ui/r9` 检索不到任何「底部导航 / 拖拽换序 / 长按排序」的用户说明或重置入口（`rg "底部导航|拖拽|dock"` 无 UI 文案命中）。
- 根因：
  1. 顺序偏好两套：`R9Workspace.dockOrder`（4 项视图）与 `defaultTabProvider`/`AppTab`（3 项页面，preference `default_tab`）互相独立，后者甚至与 `R9View` 是不同枚举、需要 shell 手工映射；拖拽 reorder 只改 dockOrder，不会更新 `default_tab`，也不会改变「启动页面」的选项顺序或可用项。
  2. 底部导航的长按拖拽没有发现性提示、设置页没有对应分组/说明/恢复默认；`AppTab` 缺少 `me`，所以启动页面原本也不可能选「我的」。
- 隐藏根因/遗留：`AppTab` 是旧导航模型的遗留枚举（3 个 tab）；`R9View` 是重建后的 4 视图模型。启动页 `shell.dart:142-150` 绕过 provider 直接读 raw SharedPreferences，形成「provider 状态 / workspace 状态 / raw prefs」三处来源。
- 结论/建议方向（未实施）：统一 `dockOrder` 与启动页逻辑（或明确启动页可选 dock 中任意视图并随顺序联动），在设置中增加拖拽换序说明/恢复默认，并清理 `default_tab` 双轨。

### F-10 「我的」设置页底部泄漏内部开发说明文字

- 位置：
  - 渲染：`lib/ui/r9/pages/me_page.dart:218-222`（`Text(s.meHubNote, ...)`）；同时页尾硬编码 `'DaySpark R9.1'`（me_page.dart:227，属于开发代号展示）。
  - 文案：`lib/l10n/r9_me_strings.dart:46-49`：
    - 中文：`每个入口进入独立子页；返回后回到这里原来的位置。「通用」不是移动端入口。`
    - 英文：`Each entry opens its own sub-page and returns you here. “General” is not a hub entry.`
- 根因：`meHubNote` 是写给开发者/迁移说明的注释，被直接作为 `R9SettingsNote` 式页脚渲染；「通用不是移动端入口」是信息架构决策说明，不是用户文案。
- 同类内部说明/元文案排查（全部在用户可见位置）：
  - `lib/l10n/r9_settings_strings.dart:58-60` `generalIntro`：「六项状态总览与快捷入口；具体控件在各自分类里。」——旧版「通用」页头说明，典型开发/原型注释口吻（本批 #14 跳转目标页）。
  - `lib/l10n/r9_settings_strings.dart:550-553` `specNote`：「实现依据《DaySpark R9.1 最终产品交互规格》；视觉沿用 R9。」——实现依据，不是用户内容（`about_settings.dart:229` 渲染）。
  - `lib/l10n/r9_settings_strings.dart:525-528` `updateNote`：「检查更新会读取项目的公开发布记录；没有更新服务时也会如实说明。」——测试/实现口径说明（`about_settings.dart:230` 渲染）。
  - `lib/l10n/r9_settings_strings.dart:539-542` `licensesNote`：「…不加载远程字体或第三方图标库。」——工程实现细节。
  - `lib/l10n/r9_settings_strings.dart:417-420` `notificationsPermissionNote`：「…这里只展示平台实际提供的入口。」——元说明语气。
  - `lib/l10n/r9_strings.dart:98-99` `versionLine`：「DaySpark R9.1 · Flutter 重建」——内部重建版本口径（当前未在 UI 命中，仍属遗留文案）。
  - `lib/ui/r9/pages/me_page.dart:227` `'DaySpark R9.1'` 与 `lib/l10n/r9_me_strings.dart:45` `meAboutLabel => 'R9.1'` 把内部版本号作为用户可见「关于」值。
- 结论/建议方向（未实施）：删除/改写面向开发者的说明，统一用户文案审查，并将内部版本号改为真实产品版本。

### F-11 「界面语言」和「启动页面」放在「外观」分组

- 位置与当前信息架构：
  - Section 枚举与导航：`lib/ui/r9/pages/settings/settings_common.dart:13-58`，`R9SettingsSection { general, appearance, todo, calendar, tags, data, notifications, trash, about, account, ai }`，`inPrimaryNav => index < 9`（29）——桌面左侧为通用/外观/待办/日历/标签/数据/通知与响铃/回收站/关于 9 项；`account` 与 `ai` 不在主导航（`settings_page.dart:165-168` 过滤）。
  - 手机入口：`lib/ui/r9/pages/me_page.dart:75-183` 的「我的」四组：
    - 账号与服务：账号与同步（`R9Overlay.account`）、AI 助手（`R9Overlay.ai`）
    - 管理：统计与复盘、系统日历、日历、标签、回收站
    - 偏好：外观、待办、通知与响铃
    - 数据与应用：数据、关于
  - 外观页内容：`lib/ui/r9/pages/settings/appearance_settings.dart:31-122`：主题（跟随系统/浅色/深色）、主题风格（暖纸/雾蓝/松绿/暮紫）、强调色（7 个预设）、字号（标准/大/特大）、**界面语言**（跟随系统/简体中文/English）、**启动页面**（今天/待办/日历）。
  - 通用页（旧版）：`lib/ui/r9/pages/settings/general_settings.dart:73-190`：头部「通用」+「六项状态总览与快捷入口…」，卡片内 7 行概览（主题、主题风格、强调色、界面语言、启动页面、默认日历、已完成待办，均跳转到各自 section），AI 开关 + 「AI 配置与审核」，数据概览统计条（待办/日程/日历/标签/回收站）。
  - 其余分组内容：
    - 待办：显示已完成待办、列表显示日历名、列表显示截止时间、六件事模式、每系列最多显示、待办排序（`todo_settings.dart:27-76`）。
    - 日历：我的日历列表、新建/编辑（名称/颜色/默认/删除）、删除说明（`calendar_settings.dart:30-75, 562-638`）。
    - 标签：全部标签、新建/编辑（名称/颜色/删除）（`tag_settings.dart:38-92, 458-497`）。
    - 数据：导入 ICS、导出 ICS、导出备份、从备份恢复、当前数据概览（`data_settings.dart:69-175`）。
    - 通知与响铃：平台能力/通知权限申请、提醒响铃开关与测试响铃、精确闹钟权限、提醒列表（`notification_settings.dart:117-191`）。
    - 回收站：待办/日程列表、恢复/作为独立待办恢复、清空回收站（`trash_settings.dart:36-100`）。
    - 关于：版本/检查更新、链接（GitHub/反馈）、开源许可、规格/更新说明（`about_settings.dart:125-230`）。
    - 账号与同步 / AI 助手：分别为 `account_settings.dart` 与 `ai_settings.dart`（AI 配置目前同时作为 settings section `ai`，非主导航）。
- 根因：`appearanceIntro`（`r9_settings_strings.dart:92-95`）也明确写着「…语言与启动页面」，说明是设计时把语言/启动页归入外观的显式取舍，而非误挂；但「语言」影响整套文案、「启动页面」影响启动路由，都不是视觉外观维度，用户认为分组不合理。同时「通用」页又重复展示外观 5 项作为概览，形成双入口信息架构。
- 隐藏根因/遗留：旧版「通用」概览页（见 F-14）与新的直接分组并存，导致设置信息架构双轨；`about` 等分组在移动端从「我的」直达，而桌面还有左侧导航，信息架构未统一。
- 结论/建议方向（未实施）：统一决定语言/启动页面归属（如新建「语言与启动」或移入「通用/偏好」），并决定旧版通用页去留。

### F-12 「账号与同步」说明不清：当前同步机制是什么

- 位置：
  - 说明文案：`lib/l10n/r9_settings_strings.dart:557-561` `accountIntro`：「登录后可在设备之间同步。不登录也能完整使用本地功能。」；`603-606` `localOnlyNote`：「本地优先：未登录时全部编辑能力仍可用，只是不会同步到其他设备。」；`607-610` `accountSignInNote`：「登录会把本机已有数据作为首次同步的基线；换账号时会重置同步游标…」；`account_settings.dart:61` 渲染头部，`166-168`、`250-262` 渲染说明。
  - 实际机制（源码与文档）：
    - 本地权威存储：Drift/SQLite；写操作经领域 writer + `RecordScope` 登记后进入持久 outbox（`docs/DATA_CONTRACTS.md:5-10`；`lib/domain/sync/sync_engine.dart`）。
    - 后端：项目自带 Go?/Dart 自托管同步服务器（`server/` 目录，Dart 包，Docker 单容器；`server/docker-compose.yml`、`server/Dockerfile`；README 20/27/76 行：自研 Dart 同步后端、幂等 push、字段级 LWW、SSE）。客户端在 `PrefsSyncConfigStore` 保存用户填写的 `sync_base_url`（`lib/domain/sync/sync_config.dart:11-39`，`lib/domain/providers/sync_client_provider.dart:31-36`）；未配置 baseUrl 时 `syncEngineProvider` 返回 null（48–49）。
    - 账号：注册/登录自托管服务器的邮箱+密码（`account_provider.dart:116-118` 调 `api.register/login`），JWT access/refresh token 存本机安全存储（`flutter_secure_storage`，`sync_config.dart` 的 `SyncTokenStore`）；身份为「规范化服务器地址 + userId」，切换身份重置游标/outbox 隔离（`account_provider.dart:51-56, 170-177`；DATA_CONTRACTS 10）。
    - 同步轮次：push outbox（`opId` 幂等）+ pull 服务器单调游标；普通字段服务端 LWW、删除 tombstone、重复规则整体冲突（DATA_CONTRACTS 7–10）；SSE 只通知游标（`sync_client_provider.dart:53-70`）；前台 15s 轮询兜底（80–133）；后台同步尚未重建，当前依赖前台事件与手动「立即同步」（README 76 行；`account_settings.dart:215-225`）。
    - 云盘 Provider（Google Drive/OneDrive/Dropbox/WebDAV/百度/115/夸克）：仅在 `docs/cloud-sync-providers.md` 做过能力核查，除自托管 Server 标「已完成」外其余均未接入代码（「未做/需要 client ID」）。
- 根因：页面文案只写「登录后可在设备之间同步」，没有说明**同步到哪个服务器、如何部署/注册、是否云端账号、是否本地优先、离线/后台行为、冲突规则**；且未登录时服务器地址输入框与注册/登录按钮同时出现，用户容易误以为是官方云账号。说明与实现（自托管 + 本地优先 + 前台增量同步）不匹配用户直觉。
- 隐藏根因/遗留：账号页在 `R9AccountPage`（`lib/ui/r9/pages/account_page.dart:12-16`）与 Settings section `account`（`account_settings.dart`）被两处复用，后者实际上不可从 UI 导航到达（见 F-13/F-14）；`docs/DATA_CONTRACTS.md:44-54` 中还保留了系统日历旧「只读」描述与 R11「双向同步」修订并存的章节。
- 结论/建议方向（未实施）：用简洁用户语言说明「本地优先；可选登录你自己的 DaySpark 自托管服务器（服务器地址）；离线可用，联网/回前台/手动同步；未配置服务器即仅本机」，并处理服务器地址/注册引导与未登录首屏。

### F-13 AI 助手配置页双返回按钮，且返回跳到旧版「通用」设置页

- 位置与调用链：
  - AI 助手页：`lib/ui/r9/pages/ai_page.dart:25-32` `R9AiPage`，`_header`（210–263）顶栏左侧 `R9IconButton(Icons.arrow_back)`（246–250），点击 `closeOverlay()` 关闭 AI overlay。
  - 进入 AI 配置：提案/对话区「配置」按钮 `_openAiSettings`（182–186，调用点 407、441）→ `openOverlay(R9Overlay.settings, settingsSection: 'ai')`。
  - 设置页对 `ai` section 的渲染：`lib/ui/r9/pages/settings_page.dart`：section 解析（37、42–43），`_back`（63–67）对 `!section.inPrimaryNav` 跳 `R9SettingsSection.general`；头部箭头调用 `_back`（100–104）；`_mobileBody`（203–213）对非主导航 section 额外插入 `_crumb`（186–201，`R9Button(label: s.back, icon: Icons.arrow_back, variant: ghost, onPressed: _select(general))`）；桌面 `_desktopBody` 同样插 `_crumb`（126）。`R9SettingsSection.ai` 在 `settings_common.dart:18-22, 29` 中 `index=10` → `inPrimaryNav=false`。
  - 系统返回联动：`lib/ui/r9/shell.dart:612-624` `_closeSettingsSubpage` 对非主导航 section 先把 `settingsSection` 设回 `general`，再关 overlay。
  - 旧版「通用」页：`lib/ui/r9/pages/settings/general_settings.dart:18-190`，标题 `s.sectionGeneral`（73），intro `generalIntro` 即「六项状态总览与快捷入口；具体控件在各自分类里。」（`r9_settings_strings.dart:58-60`），内含 7 项快捷概览、AI 配置入口和数据概览（F-11 已列）。
- 根因：
  1. `ai`（以及 `account`）被建模成「旧版通用页的子页面」：非主导航 section 的返回目标硬编码为 `general`；但 AI 配置实际从「我的 → AI 助手 / 顶栏 AI 按钮 → AI 页配置按钮」进入，并不经过通用页，因此点返回到达一个用户从未去过的旧版「通用」页。
  2. 手机端 `R9SettingsPage` 外层 `_header` 已渲染一个返回箭头（100–104），`_mobileBody` 又为非主导航 section 加 `_crumb`（186–201、210），于是 AI 配置页同时出现顶栏 `←` 和内容区 `← 返回` 两个返回按钮；二者都调用 `_back`/`_select(general)`，目标相同且冗余。桌面端也有 crumb + 无外层 header 的差异，但同属一套 `_crumb` 逻辑。
  3. 同样的缺陷也作用于 `R9SettingsSection.account`（`settings_page.dart:240`）：该 section 没有 UI 入口（「我的」用 `R9Overlay.account`），只可能由深链 `/settings?section=account` 到达，仍按非主导航处理而返回旧版通用页。
- 隐藏根因/遗留（旧版设置/组件遗留清单）：
  - `general_settings.dart` 整页旧版「通用」概览：移动端「我的」无入口，仅桌面主导航首项及上述非主导航返回目标可达；其 `generalIntro` 是内部说明文案。
  - `R9SettingsSection.account` 在 `settings_common.dart:20,41,55` 与 `settings_page.dart:240` 保留，但没有任何入口调用它（`rg "R9SettingsSection.account"` 仅定义处命中，无 `onTap/onJump`）；真实账号页是 `R9AccountPage`（`lib/ui/r9/pages/account_page.dart`）。
  - `R9SettingsPage._back` / `_crumb` / `shell._closeSettingsSubpage` 三处重复维护「非主导航 section → general」规则（`settings_page.dart:63-67,186-201`；`shell.dart:612-624`），边界不统一。
  - AI 配置 `R9AiSettings`（`lib/ui/r9/pages/settings/ai_settings.dart:13-158`）同时作为设置 section 和「AI 页 → 配置」目标；从 AI 页进入时没有独立路由栈记录来源，只能返回通用。
  - 旧版路由重定向仍在 `lib/core/router/app_router.dart:14-99`（`/settings`、`/ai-chat`、`/account` 等映射到 query 参数），其中 `/settings?section=account` 仍会落到无人使用的 `account` section。
  - `default_tab`/`AppTab` 旧导航模型（F-09）；`AppColors` 旧别名（`app_colors.dart:84-127`，注释「legacy aliases (kept so call sites compile during the rewrite)」）与 `app_spacing.dart`/`app_typography.dart` 旧 token 仍被 Material 主题兜底引用。
- 结论/建议方向（未实施）：让 AI 配置页成为一个独立 overlay 或直接返回 AI 页（记录来源），删除重复 crumb/返回；将旧版通用页从移动端返回链中移除；清理不可达的 `account` section 与旧路由残留。

---

## C. 平台能力验证

### F-14 MuMu 模拟器安装 Google 组件验证系统日历写入

- 当前实现（Android）：
  - 原生通道：`android/app/src/main/kotlin/com/dayspark/app/MainActivity.kt`
    - 通道名 `com.dayspark.app/system_calendar`（26），方法 `status/requestAccess/writeStatus/requestWriteAccess/listCalendars/listEvents/ensureDedicatedCalendar/deleteDedicatedCalendar/createEvent/updateEvent/deleteEvent/getEventsByIds/openInSystemCalendar`（62–128）。
    - 权限：`READ_CALENDAR`、`WRITE_CALENDAR`（`AndroidManifest.xml:10-11`）；运行时通过 `requestPermissions` 请求（`MainActivity.kt:169-194`），Android M+ 检查（149–159）。
    - 写入目标严格限定为 DaySpark 专用**本地日历**：`ACCOUNT_TYPE_LOCAL`、账户名/日历名 `DaySpark`（31–32, 290–318）；`ensureDedicatedCalendar`（320–357）先按 LOCAL+DaySpark 查重，再用带 `CALLER_IS_SYNCADAPTER=true` 及 account 参数的 `Calendars.CONTENT_URI` 插入，失败则回退直接向 `Calendars.CONTENT_URI` 插入；`createCalendarEvent/updateCalendarEvent/deleteCalendarEvent`（481–520）先校验 `isDaySparkCalendarByNameAndAccount`，再写 `CalendarContract.Events`（使用 `Events.CALENDAR_ID`，不写提醒 `HAS_ALARM=0`）。
    - 读取外部日历通过 `CalendarContract.Instances` 查询（570–628）；不落库、不同步，外部日历只读（`docs/DATA_CONTRACTS.md:44-54`，其中 44 行为旧只读描述，47 起为 R11 双向同步修订）。
  - Dart 侧：`lib/domain/services/system_calendar_service.dart:115-270`（通道封装，`ensureDedicatedCalendar` 217、`createEvent` 264）；`lib/domain/services/system_calendar_sync.dart:245-...`（`SystemCalendarSyncEngine.syncNow` 309、`ensureDedicatedCalendar` 337、`createEvent` 719/740/1190）；`lib/domain/providers/system_calendar_provider.dart:134-230`（sync prefs，默认 `enabled=false`、`mode=sourceOfTruth`、`calendarId`），285–407 runtime；UI `lib/ui/r9/pages/system_calendar_page.dart:219-420`（开关先检查/请求写权限，失败提示 `writePermissionMissing`，再调用 runtime sync；模式 source_of_truth / write_only / ask_on_conflict）。
  - 开关默认关闭；需在「我的 → 系统日历」打开「同步到系统日历」并授予读写日历权限；`ensureDedicatedCalendar` 创建专用日历后写入 Event/有效 TaskAllocation（待办写入标题带「待办：」前缀，提醒不写入系统事件）。
- 在 MuMu（Android 15/API 35）上验证写入所需条件：
  1. **系统 CalendarProvider 存在且可用**：写入依赖 `com.android.providers.calendar`（CalendarProvider），不是 Google 日历 UI 本身；MuMu 无 GMS 时 AOSP CalendarProvider 可能被裁剪或禁用，需先确认（`adb shell pm list packages | grep -iE "calendar|providers.calendar"`、`adb shell pm list packages -d`、`adb shell dumpsys package com.android.providers.calendar | grep -E "enabled|versionName"`）。若缺失/禁用，仅安装 Google 日历 APK 不足以提供 provider；需要可用的系统镜像/开启 CalendarProvider（MuMu 设置里安装 Google 服务只能补 GMS/Google Calendar，仍要确认 provider 存在）。历史 changelog 已记录 MuMu Android 15 上只读系统日历曾验证通过（权限弹窗、外部日历读取），说明当时环境 provider 可用；写入仍需重新核实。
  2. **本地日历插入能力**：必须允许携带 `WRITE_CALENDAR` 的应用插入 `ACCOUNT_TYPE_LOCAL` 日历（`ensureDedicatedCalendar`）；若 provider 要求存在同步适配器账户，第一条 syncadapter URI 可能失败，代码有回退直接插入（352–357），但某些 ROM 仍拒绝无账户建本地日历。可在 adb 侧先验证 provider 可写（需 root `adb root` 或 `run-as` 不适用于 provider）：`adb shell content query --uri content://com.android.calendar/calendars --projection _id:calendar_displayName:account_type:calendar_access_level` 确认读；写入后查 `content://com.android.calendar/events` 中 `calendar_displayName='DaySpark'` 的事件。
  3. **运行时权限**：安装签名 release APK 后，在应用「系统日历」页授予 READ_CALENDAR + WRITE_CALENDAR；或 `adb shell pm grant com.dayspark.app android.permission.READ_CALENDAR` / `WRITE_CALENDAR`（需先有 manifest 声明，已有）。MuMu 若提供「模拟器权限管理」需允许日历。
  4. **不依赖 Google 账号**：写入目标是 LOCAL 日历而非 Google 账户日历；Google 组件/账号不是写入的前提，只要 CalendarProvider 正常工作即可。若验证「系统日历 App 里能看到刚写入的事件」，MuMu 需要有一个能显示本地日历的系统日历/日历应用（AOSP Calendar 或 Google Calendar）；这是展示条件，不是写入 API 的前提。
  5. **验证步骤**：打开同步开关 → 等待 `lastSyncedAt` 更新 / `status.error` 为空；用 `adb logcat` 看 `CalendarProvider`/`SystemCalendar` 异常（`SecurityException` 会走 fallback 返回空列表而非崩溃，见 `runCalendarTask` 220–238）；检查应用内系统日历 overlay 与 `adb shell content query --uri content://com.android.calendar/events --where "calendar_id IN (...)"`；再用系统日历 App 打开确认可见；删除/冲突可验证 write_back 与 `cleanupDedicatedCalendar`（`system_calendar_sync.dart:1234` 附近）。
  6. **版本/签名**：按项目规则使用生产签名 release APK 验收，不使用 debug/unsigned 包。
- 隐藏根因/遗留：`docs/DATA_CONTRACTS.md:44-54` 同一小节内「只读、不得写」旧规则与 R11「双向同步」新修订并存，属于规范残留需清理；`MainActivity` 以 `isDaySparkCalendarByNameAndAccount`（只按名称+LOCAL 类型）校验写入目标，未校验 `OWNER_ACCOUNT` 或 `calendarId` 是否唯一（同名本地日历可能被误认）；`calendarWriteStatus` 在从未请求写权限但已请求读权限时返回 `denied`（161–167），首次进入显示口径需留意。

---

## 汇总：发现的旧版遗留 / 隐藏系统性问题清单

| # | 问题 | 位置 | 类型 | 关联反馈 |
| --- | --- | --- | --- | --- |
| L-1 | 旧版「通用」概览页在移动端无入口但作为非主导航 section 的统一返回目标 | `lib/ui/r9/pages/settings/general_settings.dart:18-73`；`lib/ui/r9/pages/settings_page.dart:63-67,186-201,210`；`lib/ui/r9/shell.dart:612-624` | 旧版遗留/路由 | #14 |
| L-2 | `R9SettingsSection.account` 无任何 UI 导航入口，仅深链可达；真实账号页是 `R9AccountPage` | `settings_common.dart:20,41,55`；`settings_page.dart:240`；`account_page.dart` | 死代码/双轨 | #13 #14 |
| L-3 | AI 配置从 AI 页进入却返回旧版通用页，且手机端 header 返回 + 内容区 crumb 双返回 | `ai_page.dart:182-186,210-250`；`settings_page.dart:63-67,100-104,186-213` | 导航缺陷 | #14 |
| L-4 | 启动页 `AppTab`（旧 3 tab 模型）与 `dockOrder`（4 视图）双轨，shell 直接读 raw prefs `default_tab` | `default_tab_provider.dart:4-31`；`state.dart:44,159,255-267`；`shell.dart:142-150,827-885` | 旧模型遗留/状态源不一致 | #5 |
| L-5 | 全局 `inputDecorationTheme` 的 `enabledBorder/focusedBorder` 覆盖单字段 `border: InputBorder.none`，待安排栏/Sheet 与 AI 审核字段出现嵌套边框，另有 5 处手工规避 | `app_theme.dart:139-161`；`planning_panel.dart:190-198,635-643`；`ai_review.dart:643-649` | 共享主题契约缺陷 | #9 |
| L-6 | 四套主题风格调色板均未覆盖 `primary`，风格卡片预览圆点全部取默认陶土色；切风格又独立改写强调色 | `app_colors.dart:407-582`；`appearance_settings.dart:245`；`theme_provider.dart:74-134`；`app_theme.dart:21-27`；`app_colors.dart:341-361` | 主题 token 分裂 | #4 |
| L-7 | `R9Chip` 的点击留白只在 `onTap != null` 时存在，所有无 `onTap`（如 `PopupMenuButton` child）的 chip 会矮 12px；优先级选中条件为 `== 1` | `primitives.dart:229-321`；`composer.dart:423-449` | 共享原语接口不对称 | #2 |
| L-8 | `R9Segmented(expanded: true)` 不处理长文案，无省略/缩放；英文 `Unscheduled` 溢出 | `primitives.dart:336-478`；`todo_page.dart:370-397`；`r9_strings.dart:74-76` | 组件响应式/英文 i18n | #8 |
| L-9 | 统计指标卡固定 160px + Wrap 左对齐，未做响应式；统计页是 R10 后补页面 | `stats_page.dart:168-190,248` | 布局硬编码 | #6 |
| L-10 | 手机日历 FAB 无条件叠加在全部视图，与统一 composer bar、桌面头部加号构成三套创建入口；`bottom:122` 硬编码 | `calendar_page.dart:138-158,1843-1854,2014-2042`；`widgets.dart:793-895` | 原型遗留/重复入口 | #10 |
| L-11 | 日期选择器迷你月历固定 15×14 单元/10px 字/固定高度，不响应字号偏好，深色非本月日期 45% 透明导致对比度不足 | `date_pickers.dart:146-150,615-716` | 硬编码/无障碍对比度 | #1 |
| L-12 | 内部/开发说明与实现口径泄漏到用户可见文案：`meHubNote`、`generalIntro`、`specNote`、`updateNote`、`licensesNote`、`notificationsPermissionNote`、内部版本 `DaySpark R9.1`/`versionLine` | `r9_me_strings.dart:45-49`；`r9_settings_strings.dart:58-60,417-420,525-528,539-542,550-553`；`r9_strings.dart:98-99`；`me_page.dart:221,227` | 文案泄漏 | #11 #14 |
| L-13 | 设置信息架构双轨：外观页含语言/启动页、旧通用页重复概览；「我的」四组与桌面九 section 映射不一致 | `appearance_settings.dart:31-122`；`general_settings.dart:73-190`；`me_page.dart:75-183`；`settings_common.dart:13-58` | 信息架构/旧版遗留 | #12 |
| L-14 | 账号与同步文案只说「登录后设备间同步」，未说明自托管服务器、本地优先、增量同步/前台轮询；云盘 Provider 仅文档调研未接入 | `account_settings.dart:61,166-168`；`r9_settings_strings.dart:557-561,603-610`；`docs/cloud-sync-providers.md`；`README.md:20,27,76` | 文案与能力不透明 | #13 |
| L-15 | 全局 `splashFactory: InkSparkle.splashFactory` 面向所有按钮/头像 InkWell；疑为模拟器彩虹纹噪点来源，需 A/B | `app_theme.dart:75`；`primitives.dart:187-190,59-62`；`shell.dart:1113-1123`；`calendar_page.dart:2014-2042` | 渲染层待验证 | #3 |
| L-16 | 旧导航重定向/旧 token 别名残留：`app_router.dart:14-99` 的 `/settings`、`/ai-chat`、`/account` 等；`AppColors` legacy aliases（`app_colors.dart:84-127`）；`AppSpacing`/`AppTypography` 仅剩 Material 兜底 | `app_router.dart:14-99`；`app_colors.dart:84-127` | 旧版遗留 | #13 #14 |
| L-17 | 系统日历规范冲突：`docs/DATA_CONTRACTS.md:44` 旧只读条款与 `47-54` R11 双向同步条款并存；`MainActivity` 写入目标仅按键名+LOCAL 校验 | `docs/DATA_CONTRACTS.md:44-54`；`MainActivity.kt:290-298,481-520` | 规范/校验遗留 | #7 |
| L-18 | 默认导航与桌面 tab 顺序、`AppTab`/`R9View`/`R9TodoMode` 等枚举分散；`versionLine` 等死文案仍保留 | `state.dart:11-13,44-50`；`default_tab_provider.dart:6`；`r9_strings.dart:98-99` | 旧模型/死代码 | #5 #11 |

## 本批结论与待办

- 14 项反馈均已完成源码级只读调查，**全部状态：已调查待汇总**。
- 本批**未修改任何产品代码**：`lib/`、`test/`、`android/`、`ios/`、`macos/`、`windows/`、`linux/`、`web/`、`server/` 均保持原样；仅新增 `docs/feedback/README.md` 与本文件。
- 等待「Todo清单第二轮逆向结果」返回后，再统一汇总为修复计划/优先级，并按 `docs/feedback/README.md` 的状态流转更新各项。

---

## 复核结果（2026-12-24 晚，基线 `728d620d`）

依据 `89f19a85`（`refactor: drop settings dual track, retire legacy routes, fix UI contracts`）与当前源码逐项核对：

| 项 | 当前状态 | 依据 |
| --- | --- | --- |
| F-01 年视图迷你月历 | 已修复（待真机视觉复测） | `date_pickers.dart:146-150,633-652` 行高/月高与字号已上调 |
| F-02 Composer chip 对齐 | 已修复 | `primitives.dart` 无 `onTap` chip 同样保留内边距 |
| F-03 彩虹纹噪点 | 已修复（待真机复测） | `app_theme.dart:75` 改用 `InkRipple.splashFactory` |
| F-04 主题风格圆点 | 已修复 | `89f19a85` 修正风格强调色 |
| F-05 统计指标卡 | 已修复 | `stats_page.dart:225` 改为 `LayoutBuilder` 响应式网格 |
| F-06 英文分段溢出 | 已修复 | `primitives.dart:425,444` 分段文本可省略 |
| F-07 嵌套输入框边框 | 已修复 | `planning_panel.dart:193-194,641-642` 补齐 `enabledBorder/focusedBorder` |
| F-08 手机日历重复 + 按钮 | 已修复 | `calendar_page.dart` 已移除 `_CalendarFab` |
| F-09 导航顺序与启动页 | 已修复 | 启动页统一为 `R9View`（含「我的」），与 `dockOrder` 共享顺序并在「通用」页按拖拽顺序展示；`default_tab` 旧值自动映射；提供恢复默认顺序（`lib/domain/navigation/start_view.dart`、`general_settings.dart`、`state.dart`） |
| F-10 内部文案泄漏 | 已修复 | `meHubNote` 已改写，页尾改为 `DaySpark`，不再显示 `R9.1` |
| F-11 语言/启动页分组 | 已修复 | 新增「通用」设置分组（桌面左栏第 1 项、手机「我的 → 通用」），界面语言、启动页面与导航顺序移出「外观」（`general_settings.dart`、`r9_settings_strings.dart`） |
| F-12 账号与同步文案 | 已修复 | `r9_settings_strings.dart` 已说明本地优先、自托管服务器、前台同步 |
| F-13 AI 配置双返回 | 已修复 | `settings_page.dart` 已去掉重复面包屑，`ai` section 直达 `R9AiSettings` |
| F-14 MuMu 系统日历写入 | 已验收 | 专用本地日历 `DaySpark`（id=1）存在，事件 `111` 已写入 `content://com.android.calendar/events`；未安装 Google 组件也可写 |

### 仍未做

- Windows 桌面小组件（桌面悬浮窗）未实现。
- 真机验收未闭合：物理 Android/iOS 提醒投递与冷启动、Android widget、iOS widget。
- 后台同步未重建：同步依赖前台 SSE + 15s 轮询与手动同步。
- 云盘同步 Provider（Google Drive/OneDrive/Dropbox/WebDAV 等）仅文档调研，未接入代码。
- ~~CI 失败~~（已修复，`65a18d62`、`e8573e6b`）：Linux 构建补齐 `libkeybinder-3.0-dev`、`libayatana-appindicator3-dev`；Web 移动端冒烟改为检查底部 Composer 入口和 `Select To-dos` 分组；Linux golden 在 Linux runner 重新生成。`e8573e6b` 的 CI run `51579426620` 全部通过。
- ~~文档冲突 L-17~~（已修复）：`docs/DATA_CONTRACTS.md` 合并为单一「外部系统日历与双向同步」条款；Android `isDaySparkCalendarByNameAndAccount` 增加 `ACCOUNT_NAME = DaySpark` 校验且 `ensureDedicatedCalendar` 忽略调用方名称；iOS 创建专用日历时固定标题 `DaySpark`；`CONSTRAINTS.md` 与 R9.1_SPEC §13.9 同步修订。
- 本轮另外修复：AI 助手「检测模型」把 OpenAI 兼容 `/models` 的 `{"data":[...]}` 当作裸数组解析导致失败（`728d620d`），已在 MuMu 上验证可列出模型、对话调用本机模型返回正确结果。

## 追加反馈（2026-12-24 晚）

| 项 | 当前状态 | 依据 |
| --- | --- | --- |
| G-01 配置后缺少全局统一 AI 入口 | 已修复并复测（Windows 宿主与 MuMu Android 均已安装新包） | `lib/ui/r9/ai_entry.dart` 的 `R9AiEntryButton` 在桌面顶栏与 Today/待办/日历/我的四个手机页头常驻，未配置或关闭 AI 开关时也不隐藏；保存配置自动启用；关闭开关只停用生成与对话。桌面设置左侧导航补回 AI 助手配置入口；`r9_ai_page_test.dart` 覆盖桌面与手机入口及保存流程。宿主安装 23:51 构建后，桌面顶栏可见 `AI` 胶囊，点击打开 AI 助手页；模拟器日历页头可见星芒入口 |
| G-02 桌面顶栏 Today/待办/日历不能拖拽换序 | 已修复（widget 测试与 golden） | 桌面 `ReorderableListView` 与手机 dock 共用 `dockOrder` 与 `r9_workspace_dock_order`，保留隐藏 Me 槽位；`r9_experience_fixes_test.dart` |
| G-03 桌面与手机图标不一致 | 已修复（资源已统一；Windows 安装包待安装后目视复测） | `windows/runner/resources/app_icon.ico` 7 档尺寸、Web favicon/PWA/maskable 均由 `assets/icon/icon.png` 生成 |
| G-04 详情页子任务位置过深 | 已修复（widget 测试覆盖手机首屏可见） | `detail_page.dart` 子任务区移到标题/状态后、时间前；`r9_subtask_test.dart` |
| G-05 “实现真正的多主题”等历史遗留未写入 DaySpark | 已核对并补齐（通过 MCP 写入 `dayspark` 空间，未读取本地数据库） | 依据现有 45 条 `dayspark` 任务、主对话历史（2026-12-21/23 主题反馈）、R11/R12 报告与当前源码：确认四套 `AppThemeStyle` 只是有限配色叠加且与强调色联动，用户要求的“完整主题系统”仍未实现；同时发现 R12 P2/P3 与 R11 建议项未入库。已通过本地 MCP 创建父任务「DaySpark R12/R13 遗漏任务补齐与体验一致性（2026-12-24 审计）」及 15 个子任务（多主题、搜索筛选、首启引导、桌面速记收口、语音输入、Android shortcuts、ACTION_SEND、#标签、置顶/排序、子任务自动完成/默认提醒、自定义快捷键、重复任务管理、提醒权限前置与下一次响铃、动效常量与减少动画、桌面/手机一致性回归）。另核实 `kalender` 依赖已由 `44fb22c3` 移除、`check_whitespace.py --selftest` 已接入 CI，已通过 MCP 将两条既有任务标记完成。 |
| G-06 桌面端窗口失焦后内容消失 | 已修复并复测（provider/widget 测试通过；Windows 宿主安装新包后切到“设置”窗口，PrintWindow 抓取 DaySpark 仍显示完整 Today 内容） | `privacy_lock_provider.dart` 关闭隐私锁时忽略生命周期；仅 Android/iOS 在 `inactive`/`hidden`/`detached` 显示应用切换遮盖；桌面端失焦不遮盖不锁定，`paused`/`detached` 且未认证时仍锁定；`PrivacyLockGate` 仅在 `enabled && showAppSwitcherCover` 时显示遮盖。`privacy_lock_provider_test.dart`、`r9_privacy_lock_test.dart` 覆盖 |
| G-07 桌面端 AI 入口实际不可见 | 已修复并复测（根因：旧实现按 `feature_aiAssistant`/配置门控，且宿主安装包早于修改） | 入口改为全平台常驻，不依赖开关或配置；已重新构建并安装 Windows 与 Android 包，桌面 `AI` 胶囊可见且可打开 AI 助手 |
