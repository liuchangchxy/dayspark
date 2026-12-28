# DaySpark / 灵光

[![License: GPLv3](https://img.shields.io/badge/License-GPLv3-blue.svg)](LICENSE)
[![Flutter](https://img.shields.io/badge/Flutter-3.41+-02569B?logo=flutter)](https://flutter.dev)
[![Platform](https://img.shields.io/badge/Platform-Android%20%7C%20Windows%20%7C%20Linux%20%7C%20Web-green)](#)
[![Status](https://img.shields.io/github/v/release/liuchangchxy/dayspark?include_prereleases&label=Status&color=orange)](https://github.com/liuchangchxy/dayspark/releases)

**灵光一闪，日程了然。**
*A flash of insight, your schedule at a glance.*

开源、自托管优先的日历与待办应用（对标 Todo清单 的执行向体验）。Flutter 客户端，数据同步与 AI 接口由你自己的服务器掌控；官方发布产物为 Android、Windows、Linux、Web，iOS/macOS 保留源码与本地构建。
An open-source, calendar & todo app with self-hosted sync and first-class AI control. Built with Flutter; official release artifacts cover Android, Windows, Linux and Web, while iOS/macOS remain source-buildable locally.

---

## 功能 / Features

- **日历 / Calendar** — 月/周/日视图，手机三视图左右滑动真分页，RRULE 重复日程，节气/调休标记，点日期直接建事件 / Month/week/day views with smooth mobile paging, recurring events, solar-term & work-shift markers
- **待办 / Todos** — 子任务、标签、优先级、回收站、隐藏已完成 / Subtasks, tags, priorities, trash
- **自托管同步 / Self-hosted Sync** — 自研 Dart 同步后端（Docker 单容器）：幂等推送、字段级冲突合并、SSE；客户端同步由前台事件与手动 Sync Now 触发（后台同步尚未重建） / Own Dart sync backend in Docker: idempotent push, field-level merge, SSE; client sync runs on foreground events and manual Sync Now (background sync is not rebuilt yet)
- **AI 接口 / MCP Server** — 后端内置 MCP：日历/任务工具（含有界 recurring occurrence 查询），OAuth 2.1 双轨（本地 Agent 走登录令牌，ChatGPT/Codex 走 OAuth）；配套 stdio 桥与 `dayspark` CLI / Built-in MCP with tools including bounded recurring occurrence discovery, OAuth 2.1, stdio bridge and CLI
- **桌面小组件 / Widgets** — Android 三变体（今日/近七日/月点阵）+ iOS/macOS WidgetKit，勾选与快速添加（快速添加是打开应用内新建页的深链，不是组件内直接写入；真机交互待验收） / Three Android variants + iOS/macOS widgets with toggle and quick-add (quick-add deep-links into the in-app composer rather than writing inline; real-device interaction awaits acceptance)
- **提醒 / Reminders** — 本地通知（Android/iOS/macOS/Windows；Linux/Web 不支持）与可选的“提醒响铃”（使用系统闹钟铃声，不是独立闹钟），完成/改期/恢复全生命周期调度；真机响铃投递仍待设备验收 / Local notifications (Android/iOS/macOS/Windows; unavailable on Linux/Web) plus optional reminder ringing with the system alarm sound (not a standalone alarm clock), with full lifecycle scheduling (complete, reschedule, restore); on-device ringing still awaits physical-device acceptance
- **标签与搜索 / Tags & Search** — 彩色标签组织，全文搜索 / Colored tags, full-text search
- **ICS 导入/导出 / Import/Export** — 日历数据交换 / Calendar data interchange
- **国际化 / i18n** — 中文 + English（欢迎贡献更多语言）
- **离线优先 / Offline-first** — Drift 本地 SQLite 为权威存储，联网后增量同步 / Local SQLite is the source of truth; incremental sync when online
- **跨平台 / Cross-platform** — 发布产物：Android、Windows、Linux、Web；iOS/macOS 仅本地构建（2026-12-24 起发布流程不再产出 Apple 包） / Release artifacts: Android, Windows, Linux, Web; iOS/macOS are local-only builds (Apple packages are no longer produced by the release workflow as of 2026-12-24)

## 架构 / Architecture

```
Flutter 客户端（发布：Android/Windows/Linux/Web）  ⇄  DaySpark 同步后端（NAS Docker）
  ├ 本地 SQLite（离线优先）      ├ 同步：游标 + 幂等 push + 字段级 LWW + SSE
  ├ 日历/待办/设置界面           ├ AI：MCP（OAuth 2.1）+ 同源数据
  └ 桌面小组件                   └ SQLite 单文件存储
```

契约包 `dayspark_contracts` 是客户端与服务端共享的协议唯一真相源。详细设计见 [SPEC](SPEC.md)、[ROADMAP](docs/ROADMAP.md)、[约束与踩坑](docs/CONSTRAINTS.md)。

## 开始使用 / Getting Started

### 前置条件 / Prerequisites

- Flutter SDK ≥ 3.41（macOS/iOS 需 Xcode；Android 需 Android SDK）
- 自托管同步：Docker（可选，见 [部署指南](docs/DEPLOY.md)）

### 运行 / Run

```bash
flutter pub get
flutter run -d chrome     # Web
flutter run -d macos      # macOS
flutter test              # 测试 / Run tests
```

### 构建 / Build

```bash
# 发布流程产出的目标 / Targets produced by the release workflow
flutter build apk --release
flutter build windows --release
flutter build linux --release
flutter build web --release --no-web-resources-cdn
# 生成离线 Service Worker（Workbox 预缓存静态资源）
bash tool/build_web.sh   # 等价于上面的 build + node tool/build_web_sw.mjs --dir build/web

# Apple 平台仅本地构建（需要 macOS + Xcode；不在 release.yml 中）
# Apple targets are local-only builds on macOS + Xcode (not in release.yml)
flutter build macos --release
flutter build ios --release --no-codesign
```

> 新增或升级原生插件后不要用 `--no-pub` 构建：被 gitignore 的 `GeneratedPluginRegistrant` 不会刷新，旧注册文件会缺少新插件（实测 `workmanager` 缺注册导致后台同步报 `channel-error`）。先 `flutter pub get` 或直接运行上面的构建命令。详见 [CONSTRAINTS](docs/CONSTRAINTS.md)「新增原生插件后不要用 `--no-pub` 构建」。
> Do not build with `--no-pub` after adding/upgrading a native plugin: the gitignored `GeneratedPluginRegistrant` is not regenerated and misses the new plugin. Run `flutter pub get` or the plain build commands above.

## 平台能力说明 / Platform notes

- **通知**：Android、iOS、macOS、Windows 支持本地通知；Linux 与 Web 不支持，设置页会如实显示不可用。
- **提醒响铃**：通过 `package:alarm` 使用系统闹钟铃声/震动/全屏 Intent，只是提醒的响铃方式，不是独立闹钟；开启或测试前会检查通知权限与 Android 精确闹钟权限。锁屏/后台/杀进程的真实响铃仍需真机验收。
- **同步**：后台同步尚未重建，当前依赖前台触发与手动 Sync Now；自托管服务端见 [部署指南](docs/DEPLOY.md)。
- **小组件**：快速添加通过 `dayspark://quick-add` 打开应用内新建页；Android widget 布局与 iOS widget / Quick Add 真机交互仍待验收。
- **Apple 产物**：托管 Apple CI 与 release 中的 iOS/macOS 构建已于 2026-12-24 移除；Apple 包只能在本地 Mac 构建。
- **Web 离线**：通过 `web/flutter_bootstrap.js` 与 `tool/build_web_sw.mjs`（Workbox 预缓存静态资源）生成 `sw.js` / `sw-manifest.json`。首次访问需联网加载并激活 Service Worker；之后断网可重载并读写本地 Drift SQLite/localStorage 数据。清除站点数据后需重新联网加载。不缓存 API、认证、同步或附件请求；新版本完整缓存后等待旧标签页关闭再切换。CI `_build-web.yml` 尚未接入 SW 生成步骤（待确认）。

## 配置 / Configuration

- **AI（客户端自然语言创建）** — 设置 → AI 配置：任意 OpenAI 兼容 API，见 [AI 配置教程](docs/ai-setup.md)
- **AI（MCP：让 ChatGPT/Claude/Codex 操作你的日程）** — 部署后端后见 [MCP 配置教程](docs/mcp-setup.md)
- **多设备同步** — 设置 → 账号：注册/登录你的自托管服务器，见 [部署指南](docs/DEPLOY.md)

## 文档 / Documentation

- [接续入口 / START HERE](docs/START_HERE.md) — 新会话从这里开始 / Start here for new sessions
- [功能路线图 / Roadmap](docs/ROADMAP.md)
- [AI 配置 / AI Setup](docs/ai-setup.md)
- [MCP 配置 / MCP Setup](docs/mcp-setup.md)
- [部署指南 / Self-hosting & Deploy](docs/DEPLOY.md)
- [技术约束 / Constraints](docs/CONSTRAINTS.md) · [决策记录 / Decisions](DECISIONS.md) · [需求规范 / Spec](SPEC.md)
- [手工验收清单 / QA checklists](docs/qa/)

## 贡献 / Contributing

欢迎提交 Issue 和 Pull Request。详见 [贡献指南](CONTRIBUTING.md)。

## 更新日志 / Changelog

见 [GitHub Releases](https://github.com/liuchangchxy/dayspark/releases)。发布说明会标注各平台签名状态、首次运行放行步骤与 SHA-256 校验值 / Release notes list per-platform signing status, first-run steps and SHA-256 checksums.

## 致谢 / Acknowledgments

- [OpenCode](https://github.com/opencode-ai/opencode) · Claude Code · [Superpowers](https://github.com/claude-plugins) — 开发过程中使用的 AI 编码工具 / AI coding tools used in development
- AI 模型 / Models: DeepSeek、GLM (智谱)、小米 MiMo、Claude — 开发过程中使用的 AI 模型
- [kalender](https://pub.dev/packages/kalender) (KDAB) · [lunar](https://pub.dev/packages/lunar) — 关键开源依赖 / key open-source dependencies

## 许可证 / License

[GPLv3](LICENSE)
