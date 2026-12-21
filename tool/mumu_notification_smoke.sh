#!/usr/bin/env bash
# MuMu (Android 15 / API 35) notification smoke helper.
#
# Automates the repeatable parts of the manual notification checklist in
# docs/CONSTRAINTS.md: device sanity, runtime permission grant, optional SDK
# integration test, and system dumps for scheduled notifications / exact alarms
# / BOOT_COMPLETED delivery. Manual delivery checks stay in the checklist.
set -euo pipefail
cd "$(dirname "$0")/.."

ADB="${ADB:-adb}"
SERIAL="${SERIAL:-127.0.0.1:16384}"
PACKAGE="com.dayspark.app"
APK=""
RUN_INTEGRATION=0
REBOOT=0
OUT=""

while [ $# -gt 0 ]; do
  case "$1" in
    --serial) SERIAL="${2:?--serial requires a value}"; shift 2 ;;
    --adb) ADB="${2:?--adb requires a value}"; shift 2 ;;
    --apk) APK="${2:?--apk requires a path}"; shift 2 ;;
    --integration) RUN_INTEGRATION=1; shift ;;
    --reboot) REBOOT=1; shift ;;
    --out) OUT="${2:?--out requires a directory}"; shift 2 ;;
    -h|--help)
      cat <<'USAGE'
usage: tool/mumu_notification_smoke.sh [options]
  --serial SERIAL   adb serial (default 127.0.0.1:16384)
  --adb PATH        adb executable (default $ADB or adb)
  --apk PATH        install/reinstall this APK before checks
  --integration     run integration_test/notification_native_test.dart on device
  --reboot          dump state, reboot, wait for boot, dump again (real device
                    needed for BOOT_COMPLETED; MuMu blocks manifest receivers)
  --out DIR         evidence directory (default .local/mumu-smoke-<timestamp>)
USAGE
      exit 0 ;;
    *) echo "[ERROR] unknown argument: $1" >&2; exit 2 ;;
  esac
done

if [ -z "$OUT" ]; then
  OUT=".local/mumu-smoke-$(date +%Y%m%d-%H%M%S)"
fi
mkdir -p "$OUT"

adb_cmd() { "$ADB" -s "$SERIAL" "$@"; }

echo "[1/5] Checking device $SERIAL ..."
"$ADB" get-state >/dev/null 2>&1 || "$ADB" connect "$SERIAL" >/dev/null 2>&1 || true
if [ "$(adb_cmd get-state 2>/dev/null || true)" != "device" ]; then
  echo "[ERROR] device $SERIAL is not online. Start MuMu and check '$ADB devices'." >&2
  exit 1
fi
adb_cmd shell getprop ro.build.version.release > "$OUT/android_version.txt" 2>&1 || true
adb_cmd shell getprop ro.build.version.sdk >> "$OUT/android_version.txt" 2>&1 || true

if [ -n "$APK" ]; then
  echo "[2/5] Installing $APK ..."
  test -f "$APK" || { echo "[ERROR] APK not found: $APK" >&2; exit 1; }
  adb_cmd install -r "$APK" > "$OUT/install.txt" 2>&1
fi

echo "[3/5] Granting POST_NOTIFICATIONS (must run after every install) ..."
adb_cmd shell pm grant "$PACKAGE" android.permission.POST_NOTIFICATIONS > "$OUT/pm_grant.txt" 2>&1 || {
  echo "[WARN] POST_NOTIFICATIONS grant failed (app installed? Android 13+ only). See $OUT/pm_grant.txt" >&2
}

if [ "$RUN_INTEGRATION" = "1" ]; then
  echo "[4/5] Running native notification integration test on $SERIAL ..."
  # The Flutter test runner reinstalls the app, which resets runtime grants.
  flutter test integration_test/notification_native_test.dart -d "$SERIAL" \
    | tee "$OUT/integration_test.txt"
  adb_cmd shell pm grant "$PACKAGE" android.permission.POST_NOTIFICATIONS \
    > "$OUT/pm_grant_after_test.txt" 2>&1 || true
else
  echo "[4/5] Skipping integration test (pass --integration to run it)."
fi

dump_state() {
  local dir="$1"
  mkdir -p "$dir"
  adb_cmd shell dumpsys notification --noredact > "$dir/dumpsys_notification.txt" 2>&1 || true
  adb_cmd shell dumpsys alarm > "$dir/dumpsys_alarm.txt" 2>&1 || true
  adb_cmd shell dumpsys activity broadcasts > "$dir/dumpsys_broadcasts.txt" 2>&1 || true
  adb_cmd shell dumpsys package "$PACKAGE" > "$dir/dumpsys_package.txt" 2>&1 || true
  adb_cmd shell "run-as $PACKAGE cat shared_prefs/scheduled_notifications.xml" \
    > "$dir/scheduled_notifications.xml" 2>&1 || true
}

echo "[5/5] Collecting system dumps into $OUT ..."
dump_state "$OUT/before"
grep -E "RTC_WAKEUP|ScheduledNotificationReceiver" "$OUT/before/dumpsys_alarm.txt" \
  > "$OUT/before/alarms_summary.txt" || true
grep -E "android.title=|android.text=|DaySpark" "$OUT/before/dumpsys_notification.txt" \
  > "$OUT/before/notifications_summary.txt" || true
grep -E "Skipping delivery to $PACKAGE|BOOT_COMPLETED" "$OUT/before/dumpsys_broadcasts.txt" \
  > "$OUT/before/boot_broadcasts.txt" || true

if [ "$REBOOT" = "1" ]; then
  echo "[reboot] Rebooting $SERIAL and waiting for boot_completed ..."
  adb_cmd reboot
  adb_cmd wait-for-device
  for _ in $(seq 1 60); do
    if [ "$(adb_cmd shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" = "1" ]; then
      break
    fi
    sleep 2
  done
  # Give the boot receiver and exact alarms a short window to fire.
  sleep 15
  dump_state "$OUT/after-reboot"
  grep -E "RTC_WAKEUP|ScheduledNotificationReceiver" "$OUT/after-reboot/dumpsys_alarm.txt" \
    > "$OUT/after-reboot/alarms_summary.txt" || true
  grep -E "android.title=|android.text=|DaySpark" "$OUT/after-reboot/dumpsys_notification.txt" \
    > "$OUT/after-reboot/notifications_summary.txt" || true
  grep -E "Skipping delivery to $PACKAGE|BOOT_COMPLETED" "$OUT/after-reboot/dumpsys_broadcasts.txt" \
    > "$OUT/after-reboot/boot_broadcasts.txt" || true
fi

echo "[DONE] Evidence written to $OUT"
echo "Manual checklist remains authoritative: docs/CONSTRAINTS.md (通知链手工验证清单)."
