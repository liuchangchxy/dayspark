# UI test layers

Run `flutter pub get` once after checkout or dependency changes, then run from the repository root on macOS with Flutter and Xcode installed:

| Entry | Purpose |
| --- | --- |
| `tool/test_fast.sh` | All Dart and Flutter tests under `test/` — unit, provider, database, widget, widget integration, journeys, responsive smoke, runtime invariants and R9 golden regression; no native app. New tests join automatically. |
| `test/ui/r9/r9_golden_test.dart` | Three deterministic `matchesGoldenFile` visual baselines per host OS under `test/ui/r9/goldens/{windows,linux}/`; run directly or as part of `flutter test`. Windows and Linux (Ubuntu 24.04 WSL) sets passed locally; other hosts fall back to the Linux set until verified. |
| `test/integration/runtime_invariants_test.dart` | Real Shelf server `/health` check and local sync-outbox invariant check; runs in the normal Flutter test suite. |
| `tool/test_ui.sh` | Native macOS `integration_test` flows using `DaySparkApp`, the production router and an isolated in-memory SQLite database: app shell, composer, completion, search, theme persistence, back stack, mobile calendar swipe, mobile dock reorder, plus native notification acceptance (`integration_test/notification_native_test.dart`). |
| `e2e/web/` (Playwright) | Real-browser Web E2E against `build/web`: five smoke flows (tabs, create + reload persistence, complete + undo, search, appearance persistence). CI builds Web with `--no-web-resources-cdn` and runs Chromium; locally set `PLAYWRIGHT_CHANNEL=msedge` on Windows if Playwright Chromium is not installed. |
| `patrol_test/` (Patrol) | Native mobile E2E for Android/iOS: to-do create/complete/undo/reopen, appearance preferences through the real plugin, and notification permission/system notification UI/home-resume state. Android uses `android/app/src/androidTest/`; iOS uses the `RunnerUITests` Xcode target. |
| `tool/test_full.sh` | Cross-platform local guards, Dart packages analyze/tests, Flutter analyze and full tests. On macOS it also runs native UI flows plus release build/signature; on Linux/Windows a desktop release build runs only with `DAYPARK_FULL_BUILD=1`. |

Full delivery also requires the existing CI jobs for Android, iOS simulator, web, Windows and Linux builds and their platform-specific checks. They cannot all run on one macOS host; the local full command does not claim to replace CI. CI runs the native macOS flows once in the separate `Apple CI` workflow, which also runs the iOS simulator Patrol suite. `Apple CI` is advisory rather than part of the required `test` check, because GitHub-hosted macOS runner queue cancellations have blocked unrelated PRs; Apple changes are accepted with local `tool/test_ui.sh` and simulator Patrol evidence until a stable macOS runner is available, and `release.yml` still builds/signs Apple artifacts. The required `test` check combines the deterministic Ubuntu, Android, Web, Windows and Linux jobs. `_build-android.yml` and `_build-web.yml` run Patrol mobile E2E and Playwright Web E2E when the `changes` job emits `android_e2e` / `web_build`. Timing varies with build caches and machine; the native app build makes UI substantially slower on a cold run.

See [FEATURE_TEST_MATRIX.md](FEATURE_TEST_MATRIX.md) for the feature-by-layer map, exact commands and known gaps.

Widget and journey tests judge state, data and breakpoint behavior. Native integration tests check a few user interactions in a running Flutter app; they use isolated preferences and database and disable home-widget refresh to avoid touching the user's widget data. Human or Agent GUI acceptance judges product experience, visibility, hierarchy, density and wording. See `tool/ui_acceptance/README.md` for that separate acceptance app.
