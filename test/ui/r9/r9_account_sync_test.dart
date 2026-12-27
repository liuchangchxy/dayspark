import 'package:dayspark/domain/providers/cloud_sync_provider.dart';
import 'package:dayspark/domain/sync/cloud/cloud_sync_settings.dart';
import 'package:dayspark/domain/sync/cloud/cloud_webdav_config.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../domain/sync/cloud/cloud_test_support.dart';
import '../../support/r9_harness.dart';

/// Account & sync is where the user picks between the self-hosted server and
/// WebDAV. These tests drive the real R9 shell against an in-memory backend so
/// the form, secure storage, test-connection, and status reflection across Me
/// and the top bar are exercised end to end.
void main() {
  late MemoryCloudBackend backend;

  setUp(() {
    backend = MemoryCloudBackend();
  });

  List<Override> overrides() => [
    cloudSyncBackendFactoryProvider.overrideWithValue((config) => backend),
  ];

  Future<void> openAccount(WidgetTester tester) async {
    await tester.tap(find.text('Me'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Account & sync').first);
    await tester.pumpAndSettle();
  }

  Future<void> chooseWebDav(WidgetTester tester) async {
    await tester.tap(find.text('WebDAV'));
    await tester.pumpAndSettle();
  }

  r9TestWidgets('the source picker offers the server and WebDAV', (
    tester,
  ) async {
    await pumpR9App(
      tester,
      locale: const Locale('en'),
      overrides: overrides(),
    );
    await openAccount(tester);

    expect(find.text('Sync source'), findsOneWidget);
    expect(find.text('Self-hosted Server'), findsOneWidget);
    expect(find.text('WebDAV'), findsOneWidget);

    expect(find.text('Server'), findsOneWidget);
    expect(find.text('Email'), findsOneWidget);
  });

  r9TestWidgets('WebDAV password and passphrase stay in secure storage only', (
    tester,
  ) async {
    await pumpR9App(
      tester,
      locale: const Locale('en'),
      overrides: overrides(),
    );
    await openAccount(tester);
    await chooseWebDav(tester);

    expect(find.text('WebDAV address'), findsOneWidget);
    expect(find.text('Document path'), findsOneWidget);
    expect(find.text('Username'), findsOneWidget);
    expect(find.text('Password'), findsOneWidget);
    expect(find.text('Encryption passphrase'), findsOneWidget);

    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'https://dav.example.com');
    await tester.enterText(fields.at(1), '/dayspark/state.json');
    await tester.enterText(fields.at(2), 'alice');
    await tester.enterText(fields.at(3), 's3cret');
    await tester.enterText(fields.at(4), 'e2e-passphrase');
    await tester.pump();
    await tester.ensureVisible(find.text('Save'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    final prefs = await SharedPreferences.getInstance();
    expect(PrefsCloudSyncSourceStore(prefs).read(), CloudSyncSource.webdav);
    final config = await PrefsCloudWebDavConfigStore(prefs).load();
    expect(config, isNotNull);
    expect(config!.baseUrl, 'https://dav.example.com');
    expect(config.documentPath, '/dayspark/state.json');
    expect(config.username, 'alice');
    expect(config.isEncrypted, isTrue);

    expect(prefs.getString('cloud_webdav_password'), isNull);
    expect(prefs.getString('cloud_webdav_passphrase'), isNull);
    expect(
      prefs.getKeys().where((key) => prefs.get(key) == 's3cret'),
      isEmpty,
    );
    expect(
      prefs.getKeys().where((key) => prefs.get(key) == 'e2e-passphrase'),
      isEmpty,
    );
    expect(
      await const FlutterSecureStorage().read(key: 'cloud_webdav_password'),
      's3cret',
    );
    expect(
      await const FlutterSecureStorage().read(key: 'cloud_webdav_passphrase'),
      'e2e-passphrase',
    );
  });

  r9TestWidgets('an invalid address is refused before anything is saved', (
    tester,
  ) async {
    await pumpR9App(
      tester,
      locale: const Locale('en'),
      overrides: overrides(),
    );
    await openAccount(tester);
    await chooseWebDav(tester);

    await tester.enterText(find.byType(TextField).at(0), 'not a url');
    await tester.ensureVisible(find.text('Save'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(
      find.text('The address must be a complete http(s) URL.'),
      findsOneWidget,
    );
    final prefs = await SharedPreferences.getInstance();
    expect(await PrefsCloudWebDavConfigStore(prefs).load(), isNull);
  });

  r9TestWidgets('test connection reports reachable empty remote', (
    tester,
  ) async {
    await pumpR9App(
      tester,
      locale: const Locale('en'),
      overrides: overrides(),
    );
    await openAccount(tester);
    await chooseWebDav(tester);

    await tester.enterText(
      find.byType(TextField).at(0),
      'https://dav.example.com',
    );
    await tester.ensureVisible(find.text('Test connection'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Test connection'));
    await tester.pumpAndSettle();

    expect(
      find.text(
        'Connected. No remote sync document yet; it will be created on first sync.',
      ),
      findsOneWidget,
    );
  });

  r9TestWidgets('WebDAV status shows on Me instead of Local only', (
    tester,
  ) async {
    await pumpR9App(
      tester,
      locale: const Locale('en'),
      overrides: overrides(),
    );
    await openAccount(tester);
    await chooseWebDav(tester);

    await tester.enterText(
      find.byType(TextField).at(0),
      'https://dav.example.com',
    );
    await tester.ensureVisible(find.text('Save'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    // Return to Me page and verify it reflects WebDAV rather than Local only.
    await tester.tap(find.byIcon(Icons.arrow_back).first);
    await tester.pumpAndSettle();
    expect(find.text('WebDAV'), findsWidgets);
    expect(find.text('Local only'), findsNothing);
  });
}
