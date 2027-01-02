import 'package:dayspark/domain/providers/account_provider.dart';
import 'package:dayspark/domain/providers/cloud_sync_provider.dart';
import 'package:dayspark/domain/sync/cloud/cloud_s3_config.dart';
import 'package:dayspark/domain/sync/cloud/cloud_sync_settings.dart';
import 'package:dayspark/domain/sync/cloud/cloud_webdav_config.dart';
import 'package:dayspark/ui/r9/primitives.dart';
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

  // The account form probes GET /health as soon as it is visible; tests never
  // touch the network, so answer with an open-registering server by default.
  var openRegister = true;
  String? probedUrl;
  List<Override> overrides() => [
    cloudSyncBackendFactoryProvider.overrideWithValue((config) => backend),
    cloudS3BackendFactoryProvider.overrideWithValue((config) => backend),
    accountServerHealthProbeProvider.overrideWithValue((baseUrl) async {
      probedUrl = baseUrl;
      return ServerHealth(ok: true, openRegister: openRegister);
    }),
  ];

  Future<void> openAccount(WidgetTester tester) async {
    await tester.tap(find.text('Me'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sync').first);
    await tester.pumpAndSettle();
  }

  Future<void> chooseWebDav(WidgetTester tester) async {
    await tester.tap(find.text('WebDAV'));
    await tester.pumpAndSettle();
  }

  Future<void> chooseS3(WidgetTester tester) async {
    await tester.tap(find.text('S3-compatible'));
    await tester.pumpAndSettle();
  }

  r9TestWidgets('the source picker offers the server, WebDAV and S3-compatible', (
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
    expect(find.text('S3-compatible'), findsOneWidget);

    expect(find.text('Server'), findsOneWidget);
    expect(find.text('Username'), findsOneWidget);
    expect(find.text('e.g. chang or email'), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byType(TextField).at(1)).keyboardType,
      TextInputType.text,
    );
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

  r9TestWidgets('S3 credentials and passphrase stay in secure storage only', (
    tester,
  ) async {
    await pumpR9App(
      tester,
      locale: const Locale('en'),
      overrides: overrides(),
    );
    await openAccount(tester);
    await chooseS3(tester);

    expect(find.text('Endpoint'), findsOneWidget);
    expect(find.text('Region'), findsOneWidget);
    expect(find.text('Bucket'), findsOneWidget);
    expect(find.text('Path prefix'), findsOneWidget);
    expect(find.text('Access key'), findsOneWidget);
    expect(find.text('Secret key'), findsOneWidget);
    expect(find.text('Encryption passphrase'), findsOneWidget);

    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'https://s3.example.com');
    await tester.enterText(fields.at(1), 'ap-east-1');
    await tester.enterText(fields.at(2), 'my-dayspark-bucket');
    await tester.enterText(fields.at(3), 'personal');
    await tester.enterText(fields.at(4), 'ak-test-value');
    await tester.enterText(fields.at(5), 'sk-test-value');
    await tester.enterText(fields.at(6), 's3-e2e-passphrase');
    await tester.pump();
    await tester.ensureVisible(find.text('Save'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    final prefs = await SharedPreferences.getInstance();
    expect(PrefsCloudSyncSourceStore(prefs).read(), CloudSyncSource.s3);
    final config = await PrefsCloudS3ConfigStore(prefs).load();
    expect(config, isNotNull);
    expect(config!.endpoint, 'https://s3.example.com');
    expect(config.region, 'ap-east-1');
    expect(config.bucket, 'my-dayspark-bucket');
    expect(config.pathPrefix, 'personal');
    expect(config.isEncrypted, isTrue);

    expect(prefs.getString('cloud_s3_access_key'), isNull);
    expect(prefs.getString('cloud_s3_secret_key'), isNull);
    expect(prefs.getString('cloud_s3_passphrase'), isNull);
    expect(
      prefs.getKeys().where((k) => prefs.get(k) == 'ak-test-value'),
      isEmpty,
    );
    expect(
      prefs.getKeys().where((k) => prefs.get(k) == 'sk-test-value'),
      isEmpty,
    );
    expect(
      prefs.getKeys().where((k) => prefs.get(k) == 's3-e2e-passphrase'),
      isEmpty,
    );
    expect(
      await const FlutterSecureStorage().read(key: 'cloud_s3_access_key'),
      'ak-test-value',
    );
    expect(
      await const FlutterSecureStorage().read(key: 'cloud_s3_secret_key'),
      'sk-test-value',
    );
    expect(
      await const FlutterSecureStorage().read(key: 'cloud_s3_passphrase'),
      's3-e2e-passphrase',
    );

    // Return to Me page and verify it reflects S3-compatible rather than Local only.
    await tester.tap(find.byIcon(Icons.arrow_back).first);
    await tester.pumpAndSettle();
    expect(find.text('S3-compatible'), findsWidgets);
    expect(find.text('Local only'), findsNothing);
  });

  r9TestWidgets('S3 validates endpoint/required fields and supports test & clear', (
    tester,
  ) async {
    await pumpR9App(
      tester,
      locale: const Locale('en'),
      overrides: overrides(),
    );
    await openAccount(tester);
    await chooseS3(tester);

    await tester.enterText(find.byType(TextField).at(0), 'invalid-endpoint');
    await tester.pump();
    await tester.ensureVisible(find.text('Save'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(
      find.text('The endpoint must be a complete http(s) URL.'),
      findsOneWidget,
    );

    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'https://s3.example.com');
    await tester.pump();
    await tester.ensureVisible(find.text('Save'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(
      find.text('Enter a bucket, access key and secret key.'),
      findsOneWidget,
    );

    await tester.enterText(fields.at(2), 'dayspark-bucket');
    await tester.enterText(fields.at(4), 'ak');
    await tester.enterText(fields.at(5), 'sk');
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

    await tester.ensureVisible(find.text('Save'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Clear S3 settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Clear S3 settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Clear S3 settings').last);
    await tester.pumpAndSettle();

    final prefs = await SharedPreferences.getInstance();
    expect(await PrefsCloudS3ConfigStore(prefs).load(), isNull);
  });

  r9TestWidgets(
    'S3 path-style toggle defaults on, passes through test/save/restore, and resets on clear',
    (tester) async {
      CloudS3Config? lastTestedConfig;
      await pumpR9App(
        tester,
        locale: const Locale('en'),
        overrides: [
          cloudSyncBackendFactoryProvider.overrideWithValue((config) => backend),
          cloudS3BackendFactoryProvider.overrideWithValue((config) {
            lastTestedConfig = config;
            return backend;
          }),
        ],
      );
      await openAccount(tester);
      await chooseS3(tester);

      final toggleLabel = find.text('Path-style addressing (advanced)');
      expect(toggleLabel, findsOneWidget);
      expect(tester.widget<R9Switch>(find.byType(R9Switch)).value, isTrue);

      final fields = find.byType(TextField);
      await tester.enterText(fields.at(0), 'https://s3.example.com');
      await tester.enterText(fields.at(2), 'my-bucket');
      await tester.enterText(fields.at(4), 'ak');
      await tester.enterText(fields.at(5), 'sk');

      // Flip off -> virtual-hosted style.
      await tester.ensureVisible(toggleLabel);
      await tester.pumpAndSettle();
      await tester.tap(toggleLabel);
      await tester.pumpAndSettle();
      expect(tester.widget<R9Switch>(find.byType(R9Switch)).value, isFalse);

      // Test connection must receive forcePathStyle=false.
      await tester.ensureVisible(find.text('Test connection'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Test connection'));
      await tester.pumpAndSettle();
      expect(lastTestedConfig, isNotNull);
      expect(lastTestedConfig!.forcePathStyle, isFalse);

      // Save persists forcePathStyle=false and displays virtual-hosted target URI.
      await tester.ensureVisible(find.text('Save'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      final prefs = await SharedPreferences.getInstance();
      final saved = await PrefsCloudS3ConfigStore(prefs).load();
      expect(saved, isNotNull);
      expect(saved!.forcePathStyle, isFalse);
      expect(
        find.text('https://my-bucket.s3.example.com/dayspark/state.json'),
        findsOneWidget,
      );

      // Leave and reopen Sync: restored switch stays false.
      await tester.tap(find.byIcon(Icons.arrow_back).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sync').first);
      await tester.pumpAndSettle();
      expect(tester.widget<R9Switch>(find.byType(R9Switch)).value, isFalse);

      // Clear resets switch back to default true and clears persisted pref.
      await tester.ensureVisible(find.text('Clear S3 settings'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Clear S3 settings'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Clear S3 settings').last);
      await tester.pumpAndSettle();
      expect(tester.widget<R9Switch>(find.byType(R9Switch)).value, isTrue);
      expect(prefs.getBool('cloud_s3_force_path_style'), isNull);
      expect(await PrefsCloudS3ConfigStore(prefs).load(), isNull);
    },
  );

  r9TestWidgets('account sign-in explains DS-001 baseline sweep boundary (en)', (
    tester,
  ) async {
    await pumpR9App(
      tester,
      locale: const Locale('en'),
      overrides: overrides(),
    );
    await openAccount(tester);

    expect(
      find.textContaining('your own DaySpark server'),
      findsOneWidget,
    );
    expect(
      find.textContaining('not deleted automatically'),
      findsOneWidget,
    );
  });

  r9TestWidgets('account sign-in explains DS-001 baseline sweep boundary (zh)', (
    tester,
  ) async {
    await pumpR9App(
      tester,
      locale: const Locale('zh'),
      initialQuery: const {'open': 'account'},
      overrides: overrides(),
    );
    await tester.pumpAndSettle();

    expect(
      find.textContaining('你自己搭建的 DaySpark 服务器'),
      findsOneWidget,
    );
    expect(
      find.textContaining('不会自动删除'),
      findsOneWidget,
    );
  });

  r9TestWidgets('closed registration disables create-user and explains why', (
    tester,
  ) async {
    openRegister = false;
    await pumpR9App(
      tester,
      locale: const Locale('en'),
      initialQuery: const {'open': 'account'},
      overrides: overrides(),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).at(0), 'https://sync.example.com');
    await tester.pumpAndSettle();

    expect(probedUrl, 'https://sync.example.com');
    final register = find.byKey(const ValueKey('account:register'));
    expect(register, findsOneWidget);
    expect(find.descendant(of: register, matching: find.text('Create server user')), findsOneWidget);
    expect(tester.widget<R9Button>(register).onPressed, isNull);
    expect(
      find.text(
        'This server has closed open registration. Contact the administrator or sign in with an existing account.',
      ),
      findsOneWidget,
    );
    expect(find.text('Sign in'), findsOneWidget);
  });

  r9TestWidgets('a server without openRegister in health keeps create-user enabled', (
    tester,
  ) async {
    probedUrl = null;
    await pumpR9App(
      tester,
      locale: const Locale('en'),
      initialQuery: const {'open': 'account'},
      overrides: [
        cloudSyncBackendFactoryProvider.overrideWithValue((config) => backend),
        cloudS3BackendFactoryProvider.overrideWithValue((config) => backend),
        accountServerHealthProbeProvider.overrideWithValue((baseUrl) async {
          probedUrl = baseUrl;
          return const ServerHealth(ok: true);
        }),
      ],
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).at(0), 'https://old.example.com');
    await tester.pumpAndSettle();

    expect(probedUrl, 'https://old.example.com');
    final register = find.byKey(const ValueKey('account:register'));
    expect(tester.widget<R9Button>(register).onPressed, isNotNull);
    expect(
      find.byKey(const ValueKey('account:registration-disabled-note')),
      findsNothing,
    );
  });

  r9TestWidgets('changing sync source asks for confirmation when sync is configured', (
    tester,
  ) async {
    await pumpR9App(
      tester,
      locale: const Locale('en'),
      initialQuery: const {'open': 'account'},
      overrides: overrides(),
    );
    await tester.pumpAndSettle();
    await chooseS3(tester);

    // Fill and save S3 so the S3 source is configured.
    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'https://s3.example.com');
    await tester.enterText(fields.at(2), 'my-bucket');
    await tester.enterText(fields.at(4), 'ak');
    await tester.enterText(fields.at(5), 'sk');
    await tester.ensureVisible(find.text('Save'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    // Switching to WebDAV with a configured source asks first; cancelling keeps S3.
    await tester.ensureVisible(find.text('WebDAV'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('WebDAV'));
    await tester.pumpAndSettle();
    expect(find.text('Switch sync source?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    final prefs = await SharedPreferences.getInstance();
    expect(PrefsCloudSyncSourceStore(prefs).read(), CloudSyncSource.s3);

    await tester.ensureVisible(find.text('WebDAV'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('WebDAV'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Switch'));
    await tester.pumpAndSettle();
    expect(PrefsCloudSyncSourceStore(prefs).read(), CloudSyncSource.webdav);
    expect(find.text('WebDAV address'), findsOneWidget);
  });
}
