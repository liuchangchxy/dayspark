#!/usr/bin/env bash
# Cross-platform full local gate.
#
# Always runs: guards, Dart packages analyze + tests, Flutter analyze + tests.
# Platform extras:
#   macOS  - native UI flows, release build and codesign verification
#   Linux/Windows - release build only when DAYSPARK_FULL_BUILD=1
#                  (CI already builds each desktop target on its own runner;
#                   local Windows machines may lack the Visual Studio C++ toolchain)
set -euo pipefail
cd "$(dirname "$0")/.."

PYTHON=""
if command -v python3 >/dev/null 2>&1; then
  PYTHON=python3
elif command -v python >/dev/null 2>&1; then
  PYTHON=python
else
  echo "[ERROR] python3/python not found" >&2
  exit 1
fi

"$PYTHON" tool/check_whitespace.py
"$PYTHON" tool/scan_hardcoded_paths.py
"$PYTHON" tool/guard_test_tampering.py
bash tool/check_version_consistency.sh
bash tool/check_version_consistency.sh --selftest

flutter pub get
for package in packages/dayspark_contracts packages/dayspark_recurrence server tool/mcp_stdio_wrapper tool/dayspark_cli; do
  (cd "$package" && dart pub get)
done
for package in packages/dayspark_contracts packages/dayspark_recurrence server; do
  (cd "$package" && dart analyze . && dart test)
done
for package in tool/mcp_stdio_wrapper tool/dayspark_cli; do
  (cd "$package" && dart test)
done

flutter gen-l10n
dart analyze .
flutter analyze --no-pub
flutter test --no-pub

case "$(uname -s)" in
  Darwin)
    bash tool/test_ui.sh
    flutter build macos --release --no-pub
    codesign --verify --deep --strict --verbose=2 build/macos/Build/Products/Release/DaySpark.app
    ;;
  Linux)
    if [ "${DAYPARK_FULL_BUILD:-0}" = "1" ]; then
      flutter build linux --release --no-pub
      bash tool/check_glibc_version.sh build/linux/x64/release/bundle/
    else
      echo "[SKIP] Linux release build (set DAYSPARK_FULL_BUILD=1 to include it)"
    fi
    ;;
  MINGW*|MSYS*|CYGWIN*)
    if [ "${DAYPARK_FULL_BUILD:-0}" = "1" ]; then
      flutter build windows --release --no-pub
    else
      echo "[SKIP] Windows release build (set DAYSPARK_FULL_BUILD=1 with Visual Studio C++ toolchain)"
    fi
    ;;
  *)
    echo "[SKIP] No desktop build target for $(uname -s)"
    ;;
esac
