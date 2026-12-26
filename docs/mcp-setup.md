# MCP Setup Guide / MCP 服务器配置教程

DaySpark 桌面应用（Windows / macOS / Linux）**内置本机 MCP 服务器**：应用运行时在 `127.0.0.1` 的随机端口提供与自托管后端相同的 26 个工具和 3 个资源，直接读写应用自己的数据库——**只有一份数据，不需要另起服务器，也不需要登录**。Agent 的写入会立刻出现在桌面应用里。
The desktop app (Windows / macOS / Linux) **ships a built-in local MCP server** backed by the app's own database: one data source, no separate server and no login. Changes made by an agent appear live in the app.

自托管后端仍保留同一套 MCP 端点，用于多设备同步、移动端和远程 Connector 场景（见下文“自托管后端模式”）。
The self-hosted backend keeps the same MCP endpoint for multi-device sync and remote connectors (see "Self-hosted server mode" below).

## 桌面应用模式（推荐，零配置）/ Desktop app mode (recommended)

1. 启动 DaySpark 桌面版。应用会把本次运行的地址和临时令牌写入 `%USERPROFILE%\.dayspark\local_mcp.json`（POSIX 为 `~/.dayspark/local_mcp.json`），窗口关闭到托盘时服务继续运行；退出应用时文件自动删除。
2. 在 MCP 客户端配置 stdio 桥，只设置 `DAYSPARK_MCP_LOCAL=1`：

```json
{
  "mcpServers": {
    "dayspark": {
      "command": "dart",
      "args": ["run", "tool/mcp_stdio_wrapper/bin/mcp_stdio_wrapper.dart"],
      "env": {
        "DAYSPARK_MCP_LOCAL": "1"
      }
    }
  }
}
```

桥在每条消息时重新读取发现文件，应用重启换端口/令牌后下一次调用自动恢复；应用未运行时返回明确的 `-32002` 错误并提示启动 DaySpark。
Discovery file overrides: `DAYSPARK_LOCAL_MCP_DISCOVERY`, then `$DAYSPARK_HOME/local_mcp.json`, `$HOME/.dayspark/local_mcp.json`, `%USERPROFILE%\.dayspark\local_mcp.json`.

## 能力 / Capabilities

- **26 个工具 / 26 tools**（新增只读 `claim_next_task`） — 包含 `list_spaces`、有界 recurring occurrence 查询（`list_task_occurrences`）与 task allocation 读写，用返回的 canonical `occurrence_id` 精确完成或重开；其余包含事件与任务读写、`list_tags` / `list_calendars`、搜索、找空档、回收站只读等
- **3 个资源 / 3 resources** — `dayspark://today`、`dayspark://overdue`、`dayspark://inbox`
- **安全姿态** — 无永久删除工具（trash 软删=可恢复，与回收站一致）；读工具 `mcp:read`、写工具 `mcp:write` 分域授权；错误以工具结果返回并带 hint（不吐堆栈）

## Agent 任务通道 / Agent task lane

Agent 通过 MCP 写入的任务会带上保留标签 `Agent`（紫色），应用在任务列表和详情中显示 `Agent` 徽标，并可在筛选面板按该标签筛选，因此人类任务与 Agent 任务一眼可分。Agent 创建或改写任务标签时无法去掉该标签；旧版创建路径漏打的标签由本地 shuttle 自动补齐。

大任务及其子任务：先用 `create_task` 建父任务（`tags: ["Agent"]`），再用返回的 `task_id` 作为 `parent_id` 建子任务；子任务在任务详情页显示为可勾选的子任务，不会混入顶层列表。

```json
{"name": "create_task", "arguments": {"title": "发布前验收", "tags": ["Agent"], "description": "来自 Agent 的跟进清单"}}
{"name": "create_task", "arguments": {"title": "真机验证提醒响铃", "parent_id": "<父任务 task_id>", "tags": ["Agent"]}}
```

本机 Agent 的全局写入规则由 Magpie Library 的共享 instructions 提供；其他机器可在对应 Agent 的全局规则中写明同样的约定。

### AI 可自主 / 需人类参与判定 / AI autonomy judgement

Agent 写入或改写 todo 时，用 `ai_autonomy`（`autonomous` = AI 可自主完成；`human_required` = 需人类参与；`null` 清除）与 `ai_autonomy_reason`（一句话理由）标注该任务能否由 AI 独立完成；`create_task`、`update_task`、`batch_create_tasks` 均接受这两个参数，`taskJson` 输出 `ai_autonomy` / `ai_autonomy_reason`。应用在任务行、详情与筛选面板显示并允许人类修改。

AI 清 todo 的循环：反复调用只读工具 `claim_next_task`，直到返回 `task: null`。它只给出会话空间内 open、非重复、`autonomous` 且父任务不为 open 的待办（高优先级、近截止优先），并在 `skipped` 里列出 `human_required` 项及理由、在 `blocked` 里列出因父任务仍 open 而暂缓的自主子任务（含 `parent_id`、`parent_title`）及理由；Agent 只 `complete_task` 返回的自主项，对 `skipped` / `blocked` 只向用户说明，不调用 `complete_task`。父任务完成、取消或删除后，其自主子任务自动放行；Agent 不要绕过 `claim_next_task` 从 `list_tasks` 自选自主项。

```json
{"name": "create_task", "arguments": {"title": "修复导出按钮溢出", "tags": ["Agent"], "ai_autonomy": "autonomous", "ai_autonomy_reason": "代码与测试在本机即可完成"}}
{"name": "claim_next_task", "arguments": {}}
```

服务端通过 MCP `initialize` 的 `instructions` 随每次连接下发同一组 Agent 工作规则（硬约束 + 软约束）：

- **硬约束（工具行为）**：`claim_next_task` 只返回 `autonomous` 且父任务不为 open 的待办；仍 open 的父任务下自主子任务只出现在 `blocked`。
- **软约束（instructions，写入每位连接 Agent 的上下文）**：只经 `claim_next_task` 认领；只完成返回的自主项，`skipped` / `blocked` 只汇报；写入任务时如实给 `ai_autonomy`（决策、真机/真实环境验收、真实账号/密钥、用户确认一律 `human_required`）；未拍板父任务下的子任务保持 `human_required`；同一范围内仍有未完成的 `human_required` 验收项时，不主动开新功能，先汇报并询问。


### Agent 任务描述模板（六字段）

Agent 创建或认领任务时，`description` 按以下六字段书写，把「问答题」变成可执行的清单；字段含义与 `AGENTS.md` 的「任务执行约束」一致：

```text
目标：<可验证的结果，一句话>
范围：<允许改的文件/模块>
禁止：<不能动的：schema / 签名 / 同步协议 / 其他端>
验收：<命令 + 期望输出>
停止：<做到 X 即停；同一验收失败 2 次 → BLOCKED，附错误原文>
交付：<一次 commit 说明 + 证据文件路径>
```

- 标题 = 动词 + 交付物，避免「评估一下」「优化一下」「完善」这类没有终点的词。
- 需要产品决策的事项标题前缀「待用户决策：」，描述必须写选项、推荐、默认值；Agent 不得自行开工。
- Agent 的排查结论写入父任务描述或报告，不自动 `create_task` 派生新任务。
- 一个任务对应一次提交；完成后在任务描述追加提交 hash 与验收证据路径。
- `effort_minutes` 填写估算；超时 2 倍即按「停止」字段交回，不继续消耗时间。
- 子任务本身必须是可独立验收的交付项，不写「调研/整理」类不可验证步骤。

## 显式空间 / Explicit spaces

DaySpark 用显式空间组织任务，空间是 Todo 的同步字段而不是标签：

- 内置 `personal`（日常/个人）与 `shared`（共享收件箱）。项目空间由人类在应用“设置 → 空间”创建、改名或删除；Agent 只有 `list_spaces` 等任务工具，没有创建/删除空间或移动任务空间的权限，只能建议人类操作。
- stdio 桥为每个请求解析调用空间并通过 `x-dayspark-space` 发送（旧客户端可用 `x-dayspark-project` 别名）。优先级：环境变量 `DAYSPARK_SPACE`（兼容 `DAYSPARK_PROJECT`）→ 最近的 `.dayspark-space` 或 `.dayspark/project` 标记文件 → 最近的 git 仓库根目录名 → 最近项目清单所在目录名（`pubspec.yaml`/`package.json`/`Cargo.toml`/`go.mod`/`pyproject.toml`）→ 回退 `personal`。普通目录不会按文件夹名猜项目空间；需要固定空间时设置 `DAYSPARK_SPACE=<slug>` 或在项目根放置 `.dayspark-space`。未知空间会返回 `SPACE_NOT_FOUND`。
- 默认读取范围是会话空间加 `shared`，所以共享收件箱对所有空间可见。工具可传 `space: "<slug>"` 显式访问另一个空间；读取可用 `space: "all"`，写入不允许 `all`。超出范围的任务、子任务父项与 Allocation 返回 `SPACE_SCOPE`。响应包含任务 `space`、`session_space`；`list_spaces` 返回全部空间、任务计数与会话状态。事件与日历在所有空间共享。
- 来源与确认：Agent 创建的任务记录 `created_by=agent`、`last_modified_by=agent`，人类在应用内编辑后回到 `human`。`update_task`、`snooze_task`、调整/取消 Allocation 遇到 `lastModifiedBy=human` 时需 `confirm: true` 或匹配当前 `rev` 的 `expected_rev`，否则返回 `CONFIRMATION_REQUIRED`；过期 `expected_rev` 返回 `WRITE_CONFLICT` 与 `current_rev`。`trash_task` 删除人类创建或会话空间之外的任务需 `confirm: true`；取消非 Agent 创建或跨空间的 Allocation 也需 `confirm: true`。重新读取并合并后再写是推荐做法。
- 旧版 `project:<slug>` 标签在本地数据库 v24 迁移时转换为项目空间；迁移后标签只作分类展示。

## 自托管后端模式（多设备 / 远程）/ Self-hosted server mode

1. 部署 DaySpark 后端并可从 Agent 访问（本机或 NAS）→ 见 [DEPLOY.md](DEPLOY.md)
2. ChatGPT 远程接入需公网 HTTPS（反代/Tailscale，见 DEPLOY §3/§4）

## 双轨认证 / Two Auth Tracks（不可混用）

| 使用者 | 轨道 | 取得令牌 |
|--------|------|---------|
| **本地 Agent**（Claude Code / Codex / Hermes 经 stdio 桥） | 登录轨 | `tool/dayspark_cli` 执行 `dayspark login --server URL --email you`（密码交互输入，存 `~/.dayspark/credentials.json` 0600）→ 取 access token |
| **ChatGPT Connector 等远程客户端** | OAuth 轨 | 走标准 OAuth 2.1（PKCE-S256、动态注册、浏览器同意页）；Bearer 访问令牌**不能**调同步 API，反之亦然（双轨互斥，设计如此） |

## Claude Code 配置 / Claude Code

**方式 A（推荐，stdio 桥）：**

凭证文件模式（自动刷新，推荐）：先 `dayspark login` 生成 `~/.dayspark/credentials.json`（Windows 为 `%USERPROFILE%\.dayspark\credentials.json`），stdio 桥读取其中的 `accessToken` / `refreshToken`；遇到 HTTP 401 时自动向 `/auth/refresh` 轮换令牌、原子写回凭证文件并重试请求一次。

```json
{
  "mcpServers": {
    "dayspark": {
      "command": "dart",
      "args": ["run", "tool/mcp_stdio_wrapper/bin/mcp_stdio_wrapper.dart"],
      "env": {
        "DAYSPARK_MCP_URL": "http://localhost:8787/mcp"
      }
    }
  }
}
```

凭证定位顺序：`DAYSPARK_CREDENTIALS_PATH` → `$DAYSPARK_HOME/credentials.json` → `$HOME/.dayspark/credentials.json` → `%USERPROFILE%\.dayspark\credentials.json`。

静态令牌模式（兼容，不刷新）：设置 `DAYSPARK_MCP_TOKEN` 后 bridge 只使用该令牌，401 直接报错。

```json
{
  "mcpServers": {
    "dayspark": {
      "command": "dart",
      "args": ["run", "tool/mcp_stdio_wrapper/bin/mcp_stdio_wrapper.dart"],
      "env": {
        "DAYSPARK_MCP_URL": "http://localhost:8787/mcp",
        "DAYSPARK_MCP_TOKEN": "<你的 access token>"
      }
    }
  }
}
```

**方式 B（HTTP 直连）：** `claude mcp add dayspark --transport http http://localhost:8787/mcp --header "Authorization: Bearer <token>"`

## Codex 配置 / Codex

`~/.codex/config.toml`：

```toml
[mcp_servers.dayspark]
command = "dart"
args = ["run", "/path/to/dayspark/tool/mcp_stdio_wrapper/bin/mcp_stdio_wrapper.dart"]
[...]
# 或用环境变量注入（视 Codex 版本的 env 语法）
```

（stdio 桥需要 `DAYSPARK_MCP_URL`，以及 `DAYSPARK_MCP_TOKEN` 或 `dayspark login` 生成的凭证文件；凭证文件模式下令牌过期会自动刷新。）

## ChatGPT Connector / OpenAI

1. 后端需公网 HTTPS（DEPLOY.md：nginx 反代**必须**设置 `proxy_set_header X-Forwarded-Proto $scheme;`，否则 OAuth 元数据会错报 http）
2. 在 ChatGPT → Settings → Connectors → Add custom connector，填入你的服务器 MCP 地址，完成浏览器内 OAuth 同意
3. 需要 Developer Mode 才暴露全量读写工具（OpenAI 侧要求）

## 验证 / Verify

1. MCP Inspector：`npx @modelcontextprotocol/inspector` → 传输选 HTTP → URL `http://<host>:8787/mcp` → 填 Bearer → `tools/list` 应见 26 个工具
2. 完整手工清单（含各客户端连通、OAuth 全链路、双轨互斥）见 [docs/qa/p3-mcp-qa.md](../qa/p3-mcp-qa.md)

## 硬性约束 / Hard Rules（详见 CONSTRAINTS.md「MCP / AI 接口」）

- 日期参数：ISO 8601 + 必要处 `timezone`（IANA）；拒收无时区裸时间串
- RRULE 必须结构化对象 `{freq, interval, ...}`，不收裸字符串
- `get_events` 默认 now→+7 天，窗口上限 366 天
- `list_tasks` 的 `filter=today` 按可选 `timezone`（IANA，缺省 UTC）的本地日期分桶；`overdue` / `upcoming` 仍按 UTC 瞬时比较
- 业务错误一律 `isError` 工具结果（带 code/message/hint），绝不走 JSON-RPC error
