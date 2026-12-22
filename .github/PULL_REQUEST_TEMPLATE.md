## Description / 描述

Brief description of what this PR does. / 简要描述这个 PR 做了什么。

## Type of Change / 变更类型

- [ ] Bug fix / Bug 修复
- [ ] New feature / 新功能
- [ ] Breaking change / 破坏性变更
- [ ] Documentation / 文档
- [ ] Refactoring / 重构
- [ ] Test / 测试

## Checklist / 检查清单

- [ ] `flutter analyze` — zero issues / 零问题
- [ ] `flutter test` — all tests pass / 所有测试通过
- [ ] New user-facing strings have l10n keys (both `app_en.arb` + `app_zh.arb`) / 新增文本有 l10n key
- [ ] If changed Drift tables/DAOs: ran `dart run build_runner build` / 如改了 Drift，重新运行了 build_runner
- [ ] If changed `.arb` files: ran `flutter gen-l10n` / 如改了 .arb，运行了 gen-l10n
- [ ] If this PR changes native code, plugins, build config, or is otherwise risky: add the `ci:full` label to run the full platform matrix / 涉及原生、插件、构建配置或其他高风险改动时，加 `ci:full` 标签跑全平台矩阵（`lib/` 改动也会跑 Web Playwright 与 Android/iOS Patrol E2E）
- [ ] If this PR changes Web or mobile flows: E2E evidence recorded (Playwright `cd e2e/web && npm test`; Patrol `patrol test -t patrol_test/day_spark_e2e_test.dart` where a device/simulator is available) / 如改动 Web 或移动流程，记录 E2E 证据

## Related Issues / 相关 Issues

Closes # (if applicable / 如适用)
