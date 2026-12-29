import 'dart:typed_data';

import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/providers/cloud_sync_provider.dart';
import 'package:dayspark/domain/providers/database_provider.dart';
import 'package:dayspark/domain/providers/sync_client_provider.dart';
import 'package:dayspark/domain/services/backup_service.dart';
import 'package:dayspark/domain/sync/cloud/cloud_s3_config.dart';
import 'package:dayspark/domain/sync/cloud/cloud_sync_settings.dart';
import 'package:dayspark/domain/sync/cloud/cloud_webdav_config.dart';
import 'package:dayspark/l10n/r9_settings_strings.dart';
import 'package:dayspark/ui/r9/pages/settings/data_settings.dart';
import 'package:drift/drift.dart' show Value;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../domain/sync/sync_test_support.dart';
import '../../helpers/test_database.dart';

class _FakeFilePicker extends FilePicker {
  _FakeFilePicker(this.result);

  final FilePickerResult? result;

  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = true,
    int compressionQuality = 30,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
  }) async => result;
}

void main() {
  Future<void> pumpAndTapRestore(
    WidgetTester tester, {
    required List<Override> overrides,
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: overrides,
        child: const MaterialApp(
          locale: Locale('en'),
          home: Scaffold(body: R9DataSettings()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final strings = R9SettingsStrings(const Locale('en'));
    final restoreCard = find.text(strings.restoreBackup);
    await tester.ensureVisible(restoreCard);
    await tester.tap(restoreCard);
    await tester.pumpAndSettle();
    expect(find.text(strings.restoreSignOutFirst), findsOneWidget);
    // Unmount and advance past Drift's 0ms stream-query close timers.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 1));
  }

  testWidgets('blocks restore when syncConfiguredProvider is true',
      (tester) async {
    final db = createTestDatabase();
    addTearDown(db.close);
    SharedPreferences.setMockInitialValues({});

    await pumpAndTapRestore(
      tester,
      overrides: [
        databaseProvider.overrideWithValue(db),
        syncConfiguredProvider.overrideWithValue(true),
      ],
    );
  });

  testWidgets('blocks restore when WebDAV sync is configured asynchronously',
      (tester) async {
    final db = createTestDatabase();
    addTearDown(db.close);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();

    await pumpAndTapRestore(
      tester,
      overrides: [
        databaseProvider.overrideWithValue(db),
        syncConfiguredProvider.overrideWithValue(false),
        syncSettingsProvider.overrideWith(
          (ref) async => SyncSettings(
            prefs: prefs,
            baseUrl: null,
            deviceId: 'dev-1',
            source: CloudSyncSource.webdav,
          ),
        ),
        cloudWebDavConfigProvider.overrideWith(
          (ref) async => const CloudWebDavConfig(
            baseUrl: 'https://dav.example.com',
            documentPath: '/dayspark/state.json',
          ),
        ),
      ],
    );
  });

  testWidgets('blocks restore when S3 sync is configured asynchronously',
      (tester) async {
    final db = createTestDatabase();
    addTearDown(db.close);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();

    await pumpAndTapRestore(
      tester,
      overrides: [
        databaseProvider.overrideWithValue(db),
        syncConfiguredProvider.overrideWithValue(false),
        syncSettingsProvider.overrideWith(
          (ref) async => SyncSettings(
            prefs: prefs,
            baseUrl: null,
            deviceId: 'dev-1',
            source: CloudSyncSource.s3,
          ),
        ),
        cloudS3ConfigProvider.overrideWith(
          (ref) async => const CloudS3Config(
            endpoint: 'https://s3.example.com',
            bucket: 'dayspark',
            accessKey: 'ak',
            secretKey: 'sk',
          ),
        ),
      ],
    );
  });

  testWidgets('blocks restore when self-hosted refresh token exists',
      (tester) async {
    final db = createTestDatabase();
    addTearDown(db.close);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();

    await pumpAndTapRestore(
      tester,
      overrides: [
        databaseProvider.overrideWithValue(db),
        syncConfiguredProvider.overrideWithValue(false),
        syncSettingsProvider.overrideWith(
          (ref) async => SyncSettings(
            prefs: prefs,
            baseUrl: 'https://sync.example.com',
            deviceId: 'dev-1',
            source: CloudSyncSource.daysparkServer,
          ),
        ),
        syncTokenStoreProvider.overrideWithValue(
          MemoryTokenStore(access: 'a', refresh: 'r'),
        ),
      ],
    );
  });

  testWidgets('fails closed when reading sync settings throws', (tester) async {
    final db = createTestDatabase();
    addTearDown(db.close);
    SharedPreferences.setMockInitialValues({});
    final strings = R9SettingsStrings(const Locale('en'));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          syncConfiguredProvider.overrideWithValue(false),
          syncSettingsProvider.overrideWith(
            (ref) async => throw StateError('storage unavailable'),
          ),
        ],
        child: const MaterialApp(
          locale: Locale('en'),
          home: Scaffold(body: R9DataSettings()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final restoreCard = find.text(strings.restoreBackup);
    await tester.ensureVisible(restoreCard);
    await tester.tap(restoreCard);
    await tester.pumpAndSettle();
    expect(find.text(strings.restoreSyncCheckFailed), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 1));
  });

  testWidgets('re-checks sync state after confirmation before restoring', (
    tester,
  ) async {
    final sourceDb = createTestDatabase();
    addTearDown(sourceDb.close);
    final calId = await sourceDb
        .into(sourceDb.calendars)
        .insert(CalendarsCompanion.insert(name: 'Backup Cal'));
    await sourceDb
        .into(sourceDb.todos)
        .insert(
          TodosCompanion.insert(
            calendarId: calId,
            summary: 'From backup',
            status: const Value('NEEDS-ACTION'),
          ),
        );
    final backupBytes = Uint8List.fromList(
      await BackupService(sourceDb).exportZip(),
    );

    final db = createTestDatabase();
    addTearDown(db.close);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final tokens = MemoryTokenStore();
    FilePicker.platform = _FakeFilePicker(
      FilePickerResult([
        PlatformFile(
          name: 'backup.zip',
          size: backupBytes.length,
          bytes: backupBytes,
        ),
      ]),
    );

    final strings = R9SettingsStrings(const Locale('en'));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          syncConfiguredProvider.overrideWithValue(false),
          syncSettingsProvider.overrideWith(
            (ref) async => SyncSettings(
              prefs: prefs,
              baseUrl: 'https://sync.example.com',
              deviceId: 'dev-1',
              source: CloudSyncSource.daysparkServer,
            ),
          ),
          syncTokenStoreProvider.overrideWithValue(tokens),
        ],
        child: const MaterialApp(
          locale: Locale('en'),
          home: Scaffold(body: R9DataSettings()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final restoreCard = find.text(strings.restoreBackup);
    await tester.ensureVisible(restoreCard);
    await tester.tap(restoreCard);
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text(strings.backupSummaryTitle), findsOneWidget);

    // Simulate signing in while the confirmation dialog is open.
    await tokens.saveTokens(accessToken: 'a', refreshToken: 'r');
    await tester.tap(find.text(strings.restoreBackup).last);
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(find.text(strings.restoreSignOutFirst), findsOneWidget);
    expect(await db.select(db.todos).get(), isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 1));
  });
}
