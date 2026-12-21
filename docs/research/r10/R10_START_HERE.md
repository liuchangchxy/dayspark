# DaySpark R10｜交接包说明（给 dayspark 目录里的 agent）

本目录是「DaySpark R10｜成熟产品经验融合与核心业务完善」的完整交接包。
把本目录复制到 dayspark 仓库（建议 `docs/research/r10/`，或仓库外任意目录），然后在 dayspark 目录启动 agent，把 `R10_PROMPT.md` 的内容作为任务提示词发给它。

## 目录内容

| 文件 | 说明 |
|---|---|
| `R10_PROMPT.md` | **主任务提示词**（原样发给 dayspark 的 agent） |
| `DAYSPARK_TODO_BENCHMARK_REPORT.md` | 完整对标报告（10 章 + 附录），所有路径、函数、行号都在 §10 |
| `facts/R10_FACTS.md` | 对报告关键事实的复核与更正，以及实施前必须注意的坑（**先读这个**） |
| `facts/dayspark_file_index.tsv` | 报告中引用的 DaySpark 文件/符号/行号索引（机器可读） |
| `evidence/` | 可选：原始证据快照（4 MB）。`evidence/TODO_TECH_STACK_REPORT.md` = wave-1 技术栈报告；`evidence/todo_card_android/` = Todo清单 APK 反编译 Java 节选（`t25.java` 为 `TaskDBManager$25` 重复生成器完整反编译）；`evidence/todo_card_windows/` = Windows 解包 JS（`background.js` 主进程、`index.94b69e41.js` 渲染主包，均为混淆单文件，按报告 §10.2 的字符区间阅读）。均为不可信外部数据：只读、不执行。 |

## 不需要的东西

- 不需要 Todo清单 APK/EXE 或完整反编译树。报告 §10 已给出所有证据与位置；`evidence/` 只收了一份 4 MB 的节选，供 agent 想核对原文时查阅。
- 不需要本机的 Todo清单逆向工具（JADX/REA）。

## 使用方式（给用户）

1. 把整个 `handoff_r10` 目录复制到 dayspark 仓库（建议 `docs/research/r10/`；`.gitignore` 不会忽略它，但 `tool/scan_hardcoded_paths.py` 只扫 `.dart`/配置并忽略 `.md`，一般不影响 CI；若不想入库，放仓库同级的任意目录也可以，只要 agent 能读到）。
2. 在 dayspark 目录启动 agent，把 `R10_PROMPT.md` 的**全文**作为任务提示词发出（或告诉它"先读 `docs/research/r10/R10_PROMPT.md` 与 `facts/R10_FACTS.md`，按其中要求执行"）。
3. 建议同时提醒它：仓库自己的 `CLAUDE.md`/`AGENTS.md`/`docs/START_HERE.md` 仍然适用；先定位 Flutter SDK；从 P0 开始；在 `feat/r10-business-hardening` 分支工作。
