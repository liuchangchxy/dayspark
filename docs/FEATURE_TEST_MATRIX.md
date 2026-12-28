# Feature test matrix / 功能测试矩阵

This matrix maps DaySpark's product areas to automated layers and CI jobs, and
records the gaps that still need a real device, platform host, or manual
acceptance pass. It complements [UI_TESTING.md](UI_TESTING.md) and
[GATES.md](GATES.md).

## Layers

| Layer | Entry | CI job | What it verifies | Known limits |
| --- | --- | --- | --- | --- |
| Unit / provider / database | `test/` (excluding integration) | `flutter-test` | Domain rules, Drift migrations, recurrence, sync, provider state, l10n and architecture guards | Runs without a real app shell or native plugins |
| Widget / journey | `test/ui/`, `test/journeys/` | `flutter-test` | R9/R11 screens, composer, calendar, search, theme, back stack, mobile layout, dock | Uses Flutter test bindings, not native windows |
| Golden visual regression | `test/ui/r9/r9_golden_test.dart` + `test/ui/r9/goldens/{windows,linux}/` | `flutter-test` | Three deterministic R9 screen baselines per host OS with frozen clock and bundled test fonts | Windows and Linux (Ubuntu 24.04 WSL) baselines verified locally; other hosts fall back to Linux baselines; `matchesGoldenFile` has no tolerance knob in this Flutter version |
| Runtime invariants | `test/integration/runtime_invariants_test.dart` | `flutter-test` | Real Shelf server `/health` response + local sync outbox keeps one valid op per record across edits | Not a long-running soak or production staging monitor |
| Two-device sync | `test/integration/two_device_sync_test.dart` | `flutter-test` | Two clients against a real server exchange records through sync | In-process test harness, not two physical devices on a lossy network |
| Recurrence differential | `server/test/rrule_window_differential_test.dart` | `server-test` | Server RRULE window expansion agrees with the shared engine across COUNT/UNTIL/BYDAY/BYMONTHDAY, wall-clock DST gap/fold zones, localized skip filters, `payload.exdates`, cap/truncation and legacy fallback | Legacy events without `payload.timezone` expand in UTC; clients backfill the zone once and self-heal pulled legacy series, so server parity still depends on a client supplying the zone |
| Server / packages | `server/`, `packages/`, `tool/mcp_stdio_wrapper`, `tool/dayspark_cli` tests | `server-test`, `recurrence-test` | Contracts, server, recurrence, MCP wrapper and CLI regressions | — |
| Native macOS UI | `tool/test_ui.sh` → `integration_test/app_test.dart` + `integration_test/notification_native_test.dart` | local macOS only (no hosted CI) | Shipped `DaySparkApp` shell, composer, completion, search, theme persistence, back stack, mobile calendar/dock, native notification acceptance | Requires macOS host; notification acceptance is platform-specific |
| Web real-browser E2E | `e2e/web/tests/smoke.spec.ts`, `e2e/web/tests/offline.spec.ts` (Playwright) | `build-web` | Boot + four tabs, create to-do and reload persistence, complete + undo, search, appearance persistence, plus SW precache/offline reload/offline create+complete/online restore | CI runs Chromium only (`offline.spec.ts` verified locally on Edge/Chromium and Firefox on 2026-12-28; CI SW generation not wired yet); Safari blocked; canvas interactions go through Flutter semantics |
| Mobile native E2E | `patrol_test/day_spark_e2e_test.dart` (Patrol) | CI: `build-android` `e2e` job; iOS: local Mac simulator | Android: to-do create/complete/undo, appearance preferences through real plugin, notification permission/system notification UI/home-resume state; iOS runs the same suite | Requires emulator/simulator. Android 3/3 passed locally on an API 35 x86_64 emulator on 2026-12-22 and in CI; iOS 3/3 passed locally on an iPhone 18 Pro simulator on 2026-12-23; no hosted Apple CI |
| Test-quality guards | `tool/guard_test_tampering.py`, `tool/check_whitespace.py`, `tool/scan_hardcoded_paths.py` | `lint`, `guard-test-tampering` | Blocks assertion deletion, mixed line endings/trailing whitespace, hardcoded local paths | Not mutation testing; mutation tools are intentionally not in the core loop |

## Feature matrix

| Feature | Automated coverage | E2E coverage | CI trigger | Remaining gap |
| --- | --- | --- | --- | --- |
| To-do capture, CRUD, complete/undo, drafts | Domain/provider tests; R9 widget tests; R9 golden baseline | Patrol Android/iOS create-complete-undo; Playwright create + reload + complete/undo | `flutter-test`; `android_e2e`; `web_build` | Physical-device acceptance of keyboard, IME and gesture edge cases |
| Trash, restore, retention auto-clean | `trash_retention_test.dart` (cutoff boundary `<`, outbox hard-delete facts, allocations/instance states, daily gate, retention 0); `r9_trash_retention_test.dart`; `applier_test.dart` remote hard delete; `two_device_sync_test.dart` purge convergence | — | `flutter-test` | Real long-lived install with multi-day foreground cycles and large trash |
| Subtask carry-over (split unfinished to a new dated parent) | `subtask_carryover_writer_test.dart` (unfinished move / finished stay, tags, outbox upserts, no-op, recurring/deleted rejection, rollback); `r9_subtask_carryover_test.dart` (detail action, dialog, new parent, View snackbar, hidden when nothing unfinished) | — | `flutter-test` | Cross-device convergence of moved subtasks in a real sync session; carry-over inside a recurring occurrence |
| View window prefs, overdue lookback, per-series cap, reminder horizon | `todo_window_prefs_test.dart` (defaults, choices, corrupt fallback); `todo_window_test.dart` (DATE/DATE-TIME lookback boundaries, clamp, paging, 365-day upcoming); `action_projection_lookback_test.dart`; `r9_todo_window_test.dart` (settings rows, hidden old overdue); `reminder_summary_test.dart`; `reminder_reconciler_test.dart`; `r9_notification_settings_test.dart`; `r9_reminder_diagnostics_test.dart` | — | `flutter-test` | Real reminder horizon on a device with limited OS pending-notification budget; desktop widget refresh after pref change |
| Chinese NLP extension (relative/absolute dates, clock periods, repeat words, multi-candidates) | `r9_nlp_test.dart` (122 table-driven cases: relative/absolute dates, invalid dates/clock/repeat errors, Chinese numeral clocks, periods, repeat RRULEs, alternatives, reminders, no-storage guard); `r9_nlp_extended_test.dart` (repeat chip, alternative chips, error banner, L0 hint, AI recurring to-do apply, draft-only apply, stale-title recompute, history JSON round-trip) | — | `flutter-test` | Natural-language phrasing coverage beyond the rule table; real-device IME composition with mixed Chinese/English input |
| Excel/CSV import with checkpoint and idempotent re-import (P2-6, S-09) | `tabular_import_service_test.dart` (CSV zh/en headers and all fields, UTF-8 BOM and GBK, xlsx typed date/time/number/bool cells, CSV and xlsx same-value same hash, row failures with row numbers and reasons, missing title column, same-file duplicate occurrences, preview writes nothing, todos/subtasks/reminders/tags/outbox writes, checkpoint hash/range/syncIds, idempotent re-import, modified-file content dedup, interrupted-import resume, per-calendar independence); `r9_tabular_import_test.dart` (data settings card, CSV preview→confirm→result→re-import, invalid file toast, cancelled calendar picker); `migration_test.dart` (physical v24→v25 keeps data) | — | `flutter-test` | Real `.xls` (BIFF8) and large-workbook files from Excel/WPS; very large CSV memory use; cross-device sync convergence of imported rows |
| xlsx export (P3-5) | `tabular_export_service_test.dart` (headers, subtasks folded into parent cell, export→import lossless round trip for due/priority/description/effort/status/subtasks/reminders/tags, soft-deleted skipped, empty workbook, per-calendar filter, prior-day reminder lead-time encoding); `r9_tabular_import_test.dart` (import and export cards both shown) | — | `flutter-test` | Opening exported workbook in Excel/WPS and sharing sheet on Android/iOS/desktop |
| Voice input (system keyboard guidance, R12 P2) | `r9_voice_input_test.dart` (platform buckets, web precedence, default provider, seven distinct zh/en guidance strings that state no recording, shared label language switch) | — | `flutter-test` | Real-device system keyboard dictation (Gboard mic, iOS dictation, Win + H, macOS Fn) and the L0 compact window mic placement on Windows |
| Windows tray, global hotkey and compact L0 capture window (R12 B3.6) | `capture_window_placement_test.dart` (cursor-relative placement, flips at edges, multi-display negative origin, clamp); `r9_desktop_capture_test.dart` (420×180 compact layout with save reachable, resumed draft, blur dismisses without stealing focus, header drags native window, privacy lock) | — | `flutter-test` | Real Windows tray, global hotkey and multi-display behaviour; blur/drag with a real window |
| Windows desktop floating widget (R10, desktop widget) | `desktop_widget_provider_test.dart` (state JSON round-trip/corrupt fallback, multi-instance upsert, work-area clamp/restore, enabled pref persistence/load, state read/write tolerance, default placement); `home_widget_provider_test.dart` regression | — | `flutter-test` | Native Win32 frameless window + second Flutter engine not compiled or launched on a real Windows desktop; multi-monitor DPI, second-engine plugin registration (`path_provider_windows`/`shared_preferences_windows`), shared SQLite concurrent writes and widget UI rendering |
| Custom keyboard shortcuts (R12 P3) | `shortcuts_provider_test.dart` (serialization, defaults, conflict detection, validation rules, encode/decode, `matchShellShortcut` guards, editing-focus detection, provider persistence); `r9_shortcuts_settings_test.dart` (General settings entry, default list, record/save/apply, conflict rejection, validation hint, reset, hidden on phone) | — | `flutter-test` | Recording feel and key capture with a real Windows keyboard layout; macOS `⌘` labels |
| Recurring management page (R12 P3) | `recurring_overview_test.dart` (grouping, status, next occurrence, end condition, rule classification); `recurring_provider_test.dart` (pause/resume/end writes and outbox, event UNTIL cut and soft delete, batch per-item transactions and failure retention); `r9_recurring_page_test.dart` (empty state, grouped rows, pause/resume/end confirm, batch selection, read-only states) | — | `flutter-test` | Batch reschedule (not implemented; opens the per-series editor); large libraries on a device |
| Search across to-dos/events/tags | R9 search tests; runtime query tests | macOS integration flow; Playwright search flow | `flutter-test`; local Apple; `build-web` | Large-dataset performance and CJK fuzzy matching on real devices |
| Calendar interaction, month/week/day, mobile swipe | R9 calendar/mobile tests (true `PageView` paging, two-level year-overview date picker, Browse Picker back stack); R9 golden baseline; `integration_test/app_test.dart` swipe flow | Patrol/Playwright cover navigation/shell only; no drag/resize native E2E yet | `flutter-test`; local Apple | Native touch/mouse drag gestures, date-picker feel and system-calendar overlay on device |
| Recurrence, occurrences, time zones | `packages/dayspark_recurrence` tests; server differential test (including EXDATE/DST/localized rules); R9 recurrence tests; sync payload timezone test | — | `recurrence-test`; `server-test`; `flutter-test` | Legacy stored events without `payload.timezone` fall back to UTC until a client backfills the zone (one-time sweep + pull self-heal); native device-timezone changes still need real-device checks |
| Appearance, theme style/accent/mode, text size, reduced motion, l10n | Theme, l10n and text-size persistence tests; reduced-motion transition wiring; R9 golden baselines | Patrol prefs plugin flow; Playwright localStorage + reload flow | `flutter-test`; `android_e2e`; `web_build` | Native dark status bar/system theme switching and OS font-scale/reduced-motion interaction on physical devices |
| Notifications, reminders, permissions, reminder ringing | Reminder/alarm unit tests (denied permission still reconciles ringing, no duplicate notification+ring delivery, alarm status/test ring, localized stop button, test ring survives resume reconcile); `notification_native_test.dart` (macOS) | Patrol notification policy, system settings, home/resume and Android back flow; MuMu Android 15 manual Test ringing with lock screen/background | `flutter-test`; `android_e2e`; local Apple | Actual scheduled alarm/ringing delivery (process killed) and notification taps on physical Android/iOS devices; Linux/Web have no local-notification scheduling |
| Sync, accounts, MCP, backup, ICS | Sync/provider tests; `two_device_sync_test.dart`; runtime invariants; server tests; `guest_login_migration_test.dart` (S-10 baseline sweep, server duplicate fold, pull adoption by `icsUid`, payload round-trip); `server/test/record_writer_test.dart` (`icsUid` duplicate/validation) | — | `flutter-test`; `server-test` | Real two-device network loss/conflict scenario, hosted-server soak and large inbox; real account login on a guest-populated device against a hosted server |
| Migrations and platform widgets | Drift migration tests; Android Robolectric widget tests | — | `flutter-test`; `android-unit-test` | iOS/macOS widget extension acceptance |
| Web build | `tool/web_smoke.dart` blank-screen guard; `tool/build_web_sw.mjs` (Workbox SW precache) | Playwright five smoke flows + `offline.spec.ts` on the release bundle | `web_build` (also runs `e2e/*`, `lib/*`, `web/*`, full matrix) | Offline reload implemented & verified locally in Edge/Chromium and Firefox (first load requires network; clearing site data requires reload online); CI `_build-web.yml` SW generation pending confirmation; Safari blocked; file import/export unverified |
| Platform builds and release shapes | `flutter analyze`, platform builds, unsigned release bundles | Native UI/E2E in reusable workflows | full matrix / platform path changes | Release workflow produces Android/Windows/Linux/Web only; Apple builds are local-only on macOS; store-installed artifacts remain release-only |
| Test integrity | Whitespace, hardcoded path, version and assertion-tampering guards | — | `lint`, `guard-test-tampering` | No mutation testing in the core loop (intentional) |

## Commands

```bash
# Flutter unit/widget/golden/invariant suites
flutter test --no-pub

# Server recurrence differential and server suites
cd server && dart pub get && dart test

# Web E2E (after building the release bundle with self-hosted CanvasKit + Workbox SW)
bash tool/build_web.sh                   # or flutter build web --release --no-web-resources-cdn && node tool/build_web_sw.mjs --dir build/web
cd e2e/web && npm ci
npx playwright install chromium          # CI
npm test                                 # set PLAYWRIGHT_CHANNEL=msedge locally on Windows
PLAYWRIGHT_BROWSER=firefox npx playwright test tests/offline.spec.ts
```

Patrol mobile E2E:

```bash
dart pub global activate patrol_cli 4.10.0
export PATH="$PATH:$HOME/.pub-cache/bin"
patrol test -t patrol_test/day_spark_e2e_test.dart
```

The Android job runs on an API 35 `google_apis` x86_64 emulator with KVM and
`androidx.test.orchestrator` and is gated by the `android_e2e` output of the CI
`changes` job. Hosted Apple CI has been removed; run iOS Patrol and macOS UI
tests locally on a Mac.

## Explicit gaps

- Reminder ringing (`package:alarm`) was verified on MuMu Android 15 (API 35) on
  2026-12-24 with the settings page's Test ringing: from background with the
  screen locked, `AlarmService` went foreground, `USAGE_ALARM` audio focus and a
  `MediaPlayer` started, the full-screen intent woke the screen, and playback
  stayed active until the test stopped it. That run exposed and fixed a resume
  reconcile that cancelled the test-ring slot. Physical Android/iOS devices,
  process-killed ringing and notification taps still need real-device
  acceptance before claiming device delivery.
- Linux and Web have no local-notification scheduling (`supportsScheduling == false`);
  README and the settings page state this instead of promising reminders.
- Background sync is not rebuilt; client sync relies on foreground triggers and
  manual Sync Now. Widget quick-add deep-links into the in-app composer.
- Patrol's Android suite passed 3/3 locally on an API 35 `google_apis` x86_64
  emulator on 2026-12-22 (including native permission dialog, notification
  shade, home/resume and Android back stack) and passed in GitHub Actions.
  The iOS Patrol suite passed 3/3 locally on an iPhone 18 Pro simulator on
  2026-12-23; there is no hosted Apple CI to rerun it.
- Golden baselines are stored per host OS because Skia text rasterization
  differs slightly between Windows and Linux. Both the Windows and Linux
  (Ubuntu 24.04 under WSL) sets passed locally on 2026-12-22; the first
  GitHub Ubuntu CI run still needs to confirm the Linux set there. Do not add
  pixel tolerance to hide platform differences; regenerate and review the
  affected platform's baseline instead.
- The server RRULE differential test covers shared vectors, wall-clock DST
  gap/fold zones, localized skip filters, EXDATE matching/conversion,
  cap/truncation and legacy prefix/naive-UNTIL normalization. Legacy events
  without `payload.timezone` still expand in UTC until a client backfills the
  zone; upgraded clients sweep their synced recurring events once and enqueue
  a timezone-only upsert for pulled legacy series, and the client supplies its
  pinned local zone on event sync payloads.
- Playwright smoke flows run in Chromium/Edge. Safari/Firefox and real mobile
  browsers are outside this matrix.
- No mutation testing or external commercial QA platform is part of the core
  loop.
