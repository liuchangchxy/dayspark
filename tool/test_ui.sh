#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
flutter test --no-pub integration_test/app_test.dart -d macos
flutter test --no-pub integration_test/notification_native_test.dart -d macos
