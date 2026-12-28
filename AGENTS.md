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

## 主控与验收

- 多步任务、用户投诉和接续工作先读 [主控 Skill](.agents/skills/dayspark-controller/SKILL.md)。以用户能观察到的结果定义完成。动手前简报目标、范围、禁区、验收命令、停止条件、交付物。已授权即做，缺项按最小假设推进并披露「假设 → 判错的代价」。产品决策缺授权时列选项、推荐和默认值，暂停相关部分。
- T3 日常主控用 DeepSeek Slow，不依赖 Astra。重活优先派 hy-free → deepseek-slow → Gemini Helium Trial，禁用 Fast 和 Paid。用量临近重置且剩余多时可优先 Trial（t3 usage limits）。派发标识见下表。
- 子任务复用六项简报并约定交付格式。按编排器 next 核实启动与完成，starting 不算运行。无活动且确认未启动时取消再改派。并行写入须在项目允许的隔离目录，否则单写多读。
- 实现任务 30 分钟内落首个有效文件。调研超过 30 分钟或连续 20 次工具调用无写入，转最小实现或报告阻塞。只读任务保持只读。同一验收失败两次停止，附原文。范围外发现按授权记入原任务，不自行立项。
- 收口前按 [验收 Skill](.agents/skills/dayspark-acceptance/SKILL.md) 对照原目标。高风险或证据冲突时优先由未参与实现的低成本代理独立复核。无法派发时主控复测并注明自验。通过后按授权提交即停。
- 本机未提升、开发者模式关闭、安装器需管理员。桌面 Debug、MuMu 可验证适用行为。Apple 平台任务派到关联 Mac（83424400-6338-4afc-8135-2601dc68810d）。真实账号、实体体感与未授权产品决定留给用户。

| 模型 | providerInstanceId | model |
| --- | --- | --- |
| hy-free | claudeAgent | remote-magpie/group/hy-free |
| deepseek-slow | claudeAgent | remote-magpie/group/deepseek-slow[1m] |
| Gemini Helium Trial | antigravity | gemini-helium |
