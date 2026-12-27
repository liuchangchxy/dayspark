# DaySpark：AI 工作入口

开始任何工作先读 [接续入口](docs/START_HERE.md)，按任务读取其中列出的权威资料。`CLAUDE.md` 是工程操作补充；两者不复制业务或视觉规格。

## 工作原则

- 理解实际目标，核对源码、真实运行结果和用户要求；报告、旧代码、历史决定都需要结合当前证据判断。及时纠正错误路线，达到目标后收口。
- DaySpark 的产品定位和业务规范见 [SPEC.md](SPEC.md)，视觉和交互基准见 [DESIGN.md](DESIGN.md)，开发状态和待办见 [ROADMAP](docs/ROADMAP.md)。改变业务语义时先更新对应规范，再改测试和实现。
- 旧 Flutter 表现层及 `ds.dart` 不享有默认保留权；可重写不符合目标的视觉组件。保留有效业务能力，优先复用领域、数据、同步、服务端、MCP 和原生能力；确有业务缺陷或规则冲突可修复。不要为视觉一致删功能，也不要为旧实现降低视觉质量。
- 产品验收以真实 Flutter 产品的实际表现和交互为准；测试或 CI 通过不等于视觉验收通过。根据风险选择测试和审查强度，不机械要求多 Agent、多报告或多轮审查。
- 动日历、数据库、Provider、通知或同步前读 [工程约束](docs/CONSTRAINTS.md)；涉及本地化时读 [文案出口](docs/l10n-outlets.md)。安全、迁移、同步、签名和跨平台要求不能因重做界面而忽略。
- 不得未经用户明确许可物理删除用户数据、覆盖受保护配置、密钥、签名或改写 Git 历史。遇到用户纠正或开发习惯偏好，在 `docs/CONSTRAINTS.md` 对应领域追加 Why / Date；业务或架构决定按需更新规范或决策记录。
- 优先使用现有工具和成熟能力；写代码前主动搜索适合的现成方案。代码改动后执行 `dart analyze .`（零 issue）和 `flutter test`（全绿），并按风险补充服务端、平台与真实产品验证。文档或资产变更选择针对性验证。
- 用户授权自动执行整段流程时，收尾披露行为、范围或代价级裁定，格式为 `裁定 → 判错的代价`；长期决定记录在 [DECISIONS.md](DECISIONS.md)。
- 所有 DaySpark 的开发、构建、QA 脚本、截图、备份、调查和临时产物只放在 DaySpark 项目目录内（仓库内被 git 忽略的 `.local/` 等位置）。禁止在 `D:\Work\Code` 等仓库外位置创建 `dayspark-*` 工作目录、构建目录、worktree 或调查目录，也不要改动同级其他项目的目录。
- 在 T3 Code 中开发本项目时，主 Agent 使用 **DeepSeek**（`remote-magpie/group/deepseek-v4.1-flash`，已设为 dayspark 项目默认模型）。**优先使用 sub-agent** 执行实现、检索、大范围只读调查、日志/文档整理等重活，主 Agent 只做架构判断、决策、验收和关键总结。sub-agent 模型优先用 **hy-free**（`delegate_task` 显式传 `target: {"providerInstanceId":"claudeAgent","model":"remote-magpie/group/hy-free"}`）；hy-free 不可用、返回 `model_unavailable` 或限流（429）时，回退到 **deepseek-slow**（`remote-magpie/group/deepseek-slow[1m]`）；**deepseek-slow** 也不可用时回退到 **deepseek-fast**（`{"providerInstanceId":"claudeAgent","model":"group/deepseek-fast"}`，注意其模型 ID 无 `remote-magpie/` 前缀）；**deepseek-fast** 也不可用时回退到 **Gemini Helium**（`{"providerInstanceId":"antigravity_paid","model":"gemini-helium"}` 显示名 paid-pro，或 `{"providerInstanceId":"antigravity","model":"gemini-helium"}` 显示名 trail-pro；Paid 与 Trial 两者皆可，任一处不可用时用另一个）。按此顺序逐级回退，不要在链路内自行改用未列出的模型。派发任务必须含六字段合约与交付格式（见下方「任务执行约束」）。
- **Trial 额度使用（2026-12-28 起，优先规则）**：在 sub-agent 最多 4 个的前提下，**优先使用 Gemini Helium Trial**（`{"providerInstanceId":"antigravity","model":"gemini-helium"}`，显示名 trail-pro）跑 sub-agent，把 Trial 额度用完；同时按 **1:1** 搭配 **DeepSeek Slow**（`{"providerInstanceId":"claudeAgent","model":"remote-magpie/group/deepseek-slow[1m]"}`）——即每派 2 个 sub-agent：1 个 Gemini Helium Trial + 1 个 DeepSeek Slow（优先顺序是 Trial 在前，不是回退时才用）。Trial 用尽或不可用时，这一席改用 paid（`antigravity_paid`）或回退链（hy-free → deepseek-slow → deepseek-fast → Gemini Helium）中的可用模型，并在报告里写明。上述回退链仅在所选模型不可用/限流时触发。

## 任务执行约束（DeepSeek 等易过度思考的模型）

- 先计划后动手：动手之前先写一份最简计划并直接告诉人类——要做什么、从哪开始、到哪结束（含不改动的范围和验收命令）；人类已授权整段执行时说完即做，否则等人类确认后再动手。禁止不说计划就直接开工。DeepSeek 系模型（含 sub-agent）必须严格执行。
- 任务合约：动手前核对六项——目标结果、修改范围、禁止事项、验收命令、停止条件、交付物。缺项时按最小假设取默认并继续，在最终报告写「假设 → 判错的代价」；不要为同一前提反复验证。
- 时间盒：接任务后 30 分钟内必须落第一个文件（失败测试、骨架或最小实现）。只读调研超 30 分钟或连续 20 次工具调用无写入，立即改为最小实现或标 BLOCKED 交回。
- 停止边界：验收命令通过且改动已提交即停。范围外的新发现记入父任务描述，不顺手修；同一验收失败 2 次即停，附错误原文交回。
- 决策项不代拍：需要产品决策的事项必须带「选项 + 推荐 + 默认值」；没有默认值就标 BLOCKED，不自行决定，也不反复权衡。
- 不扩任务：只做用户确认的任务清单。新发现记入父任务描述，由用户决定是否立项；禁止自行派生新任务。
- 子代理任务书（`delegate_task`）必须含上述六项和交付格式；禁止「调研一下」「优化一下」这类开放指令。
- 环境事实写死：本机 UAC 未提升、Windows Developer Mode 关闭、安装器需要管理员——已知环境限制不靠每次现场试探。
- 验收手段：Agent 可用桌面 Debug 应用、MuMu 模拟器（`MuMuManager` 启动，adb 连接）和 T3 Code 链接的 `chang的MacBook Pro`（environmentId `83424400-6338-4afc-8135-2601dc68810d`，full-access）做验收，模拟器结果可作验收结论；人类只保留真实账号/密钥、实体设备体感与产品决策。macOS/iOS 项（Swift 编译、EventKit、Safari）派到 Mac 环境执行，不等同于「Windows 做不了」。
