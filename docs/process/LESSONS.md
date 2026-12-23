# 工程经验与教训

> 记录真实踩过的坑、根因和可复用规则，只保留会影响后续判断的内容。
> 最近更新：2026-12-23（Apple CI 门禁与跨平台验收一轮）。

## 1. 该轮真实修复

| 现象 | 根因 | 修复 | 落点 |
| --- | --- | --- | --- |
| iOS Patrol 构建失败（xcodebuild exit 65，0 tests） | RunnerUITests 继承了 `Pods-Runner.xcconfig`，测试 runner 运行时加载不到应用侧的 pod 框架（alarm、flutter_fgbg、flutter_secure_storage） | 新增只包含 `Generated.xcconfig` 的 `RunnerUITests.xcconfig`，改 pbxproj 中 RunnerUITests 的 baseConfigurationReference | `ios/Flutter/RunnerUITests.xcconfig`、`ios/Runner.xcodeproj/project.pbxproj` |
| iOS 模拟器用例全部报 `Language 'zh' is not supported` | Patrol 4.12 的 iOS 原生实现只支持 en/de/fr/pl/ja/ko | 模拟器切到 `en` / `en_US`，与 CI 英文环境一致；在测试注释中记录 | `patrol_test/day_spark_e2e_test.dart` |
| 通知设置用例 `tap` 超时 | 入口在首屏以下，不在初始视口 | 先 `scrollTo()` 再 `tap()` | `patrol_test/day_spark_e2e_test.dart` |
| Android E2E 偶发 `Granted` 超时 | 慢模拟器上系统通知权限弹窗在 4 秒内不一定出现 | `isPermissionDialogVisible` 等待由 4 秒放宽到 15 秒 | `patrol_test/support/app_harness.dart` |
| 服务端 recurrence 不识别 EXDATE、不支持墙钟时区 | 契约和实现缺口 | 服务端补齐 EXDATE / 墙钟时区支持并合入 | `5e966b45`，随 `037a4f05` 进入 main |
| GitHub `macos-latest` 反复 cancelled，连累 required `test` 变红 | 共享 macOS runner 排队超过 15 分钟被自动取消；`test` 汇总 `build-apple`，于是跟着失败 | 先拆到独立 advisory 的 `apple.yml`；2026-12-24 因托管 macOS runner 不可用，直接删除 `apple.yml`、`_build-apple.yml` 及 `release.yml` 的 `build-ios` / `build-macos`，CI 与 release 都不再运行 Apple 任务，Apple 改动只在本地 Mac 验收 | `.github/workflows/ci.yml`、`d017f8c7` |

## 2. 误区与教训

1. **把外部资源不可控当成代码问题反复重试。** GitHub 托管 macOS runner 的容量和排队不受项目控制，重复触发不会改变结果。失败先定位在执行器调度、环境配置、测试断言中的哪一层；前两层不是重跑能解决的。
2. **把真机安装当成验收必需。** 免费 Personal Team 不支持 App Groups 和 Time Sensitive Notifications，这是签名能力上限，不是代码缺陷。模拟器上的真实构建和 UI/Patrol 测试已经覆盖界面与流程，应明确记录限制并采用可行验证路径。
3. **把汇总门禁的连带失败拆成多个 bug。** `test` 是汇总检查，上游 `build-apple` cancelled 会让它一起变红。先看 job 依赖关系和上游状态，再做定位。
4. **用管道掩盖命令退出码。** 例如 `git commit ... | tail -3` 会让失败退出码被吞掉，导致推送了旧提交。提交、推送等关键命令不要接管道；需要看输出时先保存退出码。
5. **删分支前要确认内容已进 main。** squash 合并不会让原分支 commits 成为 main 祖先，不能用 `git branch --merged` 判断。要核对 PR 已合并、PR head SHA 等于分支 tip，且合并后分支没有新提交。
6. **不能拿 debug APK 当交付包。** 2026-12-24 给用户验收时提供了 debug 签名 APK。debug 签名与正式版冲突、需要卸载重装并清空数据，也不是可交付产物。用户明确要求：以后不要再用 debug 版本让其安装，验收只用生产签名 release APK。

## 3. 固化规则

- **验收顺序**：本机真实构建与运行、平台原生 UI / Patrol 测试优先；CI 是辅助信号，CI 绿不等于产品验收。
- **必需门禁只放确定性检查**。受共享 runner 池影响的平台检查放独立 advisory workflow，保留运行和报告，但不能阻断合并或 release 的 CI-success 校验。
- **失败先分类**：调度 / runner、环境 / 语言 / 权限、构建配置、真实断言。只有真实断言失败才按代码缺陷修；其余先消除环境差异。
- **平台硬限制写清楚**：签名能力、runner 配额、工具语言支持等，记录限制与替代验证路径，不用重复尝试代替判断。
- **不弱化断言**：放宽等待时间只解决环境时序，不放宽对产品结果的断言。
- **交付给用户的 Android 包必须是生产签名 release APK**。debug / profile / 未签名包只用于本地测试；缺生产签名时停下并说明，不用 debug 包或旧 release 顶替。

## 4. 相关记录

- 门禁与测试入口：[GATES](GATES.md)、[UI_TESTING](UI_TESTING.md)
- 合并记录：PR #143 `037a4f05`、PR #144 `d017f8c7`
- 本地验收：macOS 原生 UI 通过；iPhone 18 Pro 模拟器 iOS Patrol 3/3 通过
