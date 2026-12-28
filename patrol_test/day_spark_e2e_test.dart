import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:patrol/patrol.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/app_harness.dart';

/// Mobile E2E for the flows a widget test cannot finish: real SQLite, real
/// plugin channels, the system permission dialog, and native background /
/// resume. Runs on an Android emulator or iOS simulator through `patrol test`.
/// CI emulators render software-only frames and can stall close to the 10s
/// default finder timeout (one observed `tap` took 9.9s), so visible/resume
/// waits get headroom without changing what is asserted.
///
/// On iOS, Patrol 4.12's native automator only localizes its permission
/// helpers for en, de, fr, pl, ja and ko. Run the simulator in one of those
/// languages (CI uses English); a zh simulator fails inside
/// `isPermissionDialogVisible` before any app code runs.
const _testerConfig = PatrolTesterConfig(
  printLogs: true,
  existsTimeout: Duration(seconds: 30),
  visibleTimeout: Duration(seconds: 30),
  settleTimeout: Duration(seconds: 30),
);

void main() {
  patrolTest('creates, completes and undoes a to-do through the shipped UI', (
    $,
  ) async {
    final db = await launchDaySpark($);
    addTearDown(db.close);

    await $('Jot something down…').tap();
    await $(TextField).enterText('Native E2E task');
    await $('Create to-do').tap();

    await $('Added: Native E2E task').waitUntilVisible();
    await $('To-dos').tap();
    await $('Native E2E task').waitUntilVisible();

    await $(find.bySemanticsLabel('Complete Native E2E task')).tap();
    await $('Undo').waitUntilVisible();
    var rows = await db.select(db.todos).get();
    expect(
      rows.where((row) => row.summary == 'Native E2E task').single.status,
      'COMPLETED',
    );

    await $('Undo').tap();
    await $('Native E2E task').waitUntilVisible();
    rows = await db.select(db.todos).get();
    expect(
      rows.where((row) => row.summary == 'Native E2E task').single.status,
      'NEEDS-ACTION',
    );
  }, config: _testerConfig);

  patrolTest('appearance choices persist through the real preferences plugin', (
    $,
  ) async {
    final db = await launchDaySpark($);
    addTearDown(db.close);

    await $('Me').tap();
    // Manage now lists Spaces between Tags and Todo templates (SPEC §54), so
    // Appearance sits below the fold on a phone; bring it into view first.
    await $('Appearance').scrollTo();
    await $('Appearance').tap();
    await $('Mist').tap();
    await $('Dark').tap();

    await $('THEME STYLE').waitUntilVisible();
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    expect(prefs.getString('theme_style'), 'mist');
    expect(prefs.getString('theme_color'), 'blue');
    expect(prefs.getString('theme_mode'), 'dark');
  }, config: _testerConfig);

  patrolTest(
    'notification permission, system UI and resume reflect real state',
    ($) async {
      final db = await launchDaySpark($);
      addTearDown(db.close);

      await $('Me').tap();
      // The notification entry sits below the fold on taller phones, so bring it
      // into view before tapping instead of relying on the initial viewport.
      await $('Notifications & ringing').scrollTo();
      await $('Notifications & ringing').tap();
      await $('Local notifications available').waitUntilVisible();

      // SPEC §15.8: launch never shows a permission prompt; Settings shows the
      // real OS answer. A fresh emulator has not granted notifications yet, so
      // go through the in-app rationale -> system prompt flow. A device that
      // already granted notifications shows Granted straight away.
      if (!$('Granted').exists) {
        await $('Request notification permission').scrollTo();
        await $('Request notification permission').tap();
        await $('Turn on notifications so reminders arrive').waitUntilVisible();
        await $('Allow notifications').tap();
        await grantNotificationPermission($);
        // The permission row above the Request button now re-reads Granted;
        // the list was scrolled down to reach the button, so scroll back up.
        await $('Granted').scrollTo(scrollDirection: AxisDirection.up);
      }
      await $('Granted').waitUntilVisible();

      if (Platform.isAndroid) {
        // Exercise the system notification shade, then go straight to Home.
        // Calling `pressBack()` here is racy on slow CI emulators: if the shade
        // has not finished taking focus or dismisses early, Back pops the
        // Notifications settings route back to Me before `pressHome()`.
        await $.platform.mobile.openNotifications();
        await $.pump(const Duration(milliseconds: 500));
      }

      await $.platform.mobile.pressHome();
      await $.platform.mobile.openApp();
      // `openApp` re-delivers the launch intent (singleTop) and the slow CI
      // emulator can take several seconds to re-render the resumed page; give
      // the resumed frame a moment and ensure the top capability row is in view.
      await $.pump(const Duration(seconds: 1));
      await $('Local notifications available').scrollTo(
        scrollDirection: AxisDirection.up,
      );
      await $('Local notifications available').waitUntilVisible();
      await $('Granted').waitUntilVisible();

      if (Platform.isAndroid) {
        await $.platform.android.pressBack();
        // Back on the Me list at its previous scroll offset; the notification
        // row sits below Appearance, so make sure the entry is on screen.
        await $('Appearance').scrollTo(scrollDirection: AxisDirection.up);
        await $('Appearance').waitUntilVisible();
      }
    },
    config: _testerConfig,
  );
}
