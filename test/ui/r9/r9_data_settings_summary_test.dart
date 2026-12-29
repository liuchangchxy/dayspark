import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/providers/cloud_sync_provider.dart';
import 'package:dayspark/domain/providers/database_provider.dart';
import 'package:dayspark/domain/providers/sync_client_provider.dart';
import 'package:dayspark/domain/services/backup_service.dart';
import 'package:dayspark/domain/sync/cloud/cloud_sync_settings.dart';
import 'package:dayspark/l10n/r9_settings_strings.dart';
import 'package:dayspark/ui/r9/pages/settings/data_settings.dart';
import 'package:dayspark/ui/r9/pages/settings/settings_common.dart'
    show R9SettingsStatStrip;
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
  Future<void> pumpData(WidgetTester tester, AppDatabase db) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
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
          syncTokenStoreProvider.overrideWithValue(MemoryTokenStore()),
        ],
        child: const MaterialApp(
          locale: Locale('en'),
          home: Scaffold(body: R9DataSettings()),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> disposeTree(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 1));
  }

  testWidgets('current data counts subtasks as todos and keeps trash separate', (
    tester,
  ) async {
    final db = createTestDatabase();
    addTearDown(db.close);
    final calendarId = (await db.select(db.calendars).get()).first.id;
    final parentId = await db.into(db.todos).insert(
      TodosCompanion.insert(calendarId: calendarId, summary: 'Parent'),
    );
    await db.into(db.todos).insert(
      TodosCompanion.insert(
        calendarId: calendarId,
        summary: 'Subtask',
        parentId: Value(parentId),
      ),
    );
    await db.into(db.todos).insert(
      TodosCompanion.insert(
        calendarId: calendarId,
        summary: 'Trashed',
        deletedAt: Value(DateTime.now()),
      ),
    );

    await pumpData(tester, db);
    final strip = tester.widget<R9SettingsStatStrip>(
      find.byType(R9SettingsStatStrip),
    );
    final stats = {for (final (label, value) in strip.stats) label: value};
    final s = R9SettingsStrings(const Locale('en'));
    expect(stats[s.statTodos], 2, reason: 'parent + subtask, trashed excluded');
    expect(stats[s.statTrash], 1);
    expect(find.text(s.currentDataNote), findsOneWidget);
    await disposeTree(tester);
  });

  Future<void> openRestoreSummary(
    WidgetTester tester,
    AppDatabase db,
    Uint8List zipBytes,
  ) async {
    FilePicker.platform = _FakeFilePicker(
      FilePickerResult([
        PlatformFile(name: 'backup.zip', size: zipBytes.length, bytes: zipBytes),
      ]),
    );
    await pumpData(tester, db);
    final s = R9SettingsStrings(const Locale('en'));
    final restoreCard = find.text(s.restoreBackup);
    await tester.ensureVisible(restoreCard);
    await tester.tap(restoreCard);
    // The restore guard awaits sync-state futures; pump fixed frames instead
    // of settling (the guard path keeps a spinner alive until it returns).
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text(s.backupSummaryTitle), findsOneWidget);
  }

  testWidgets('restore summary lists unfinished as its own row and explains trash overlap', (
    tester,
  ) async {
    final source = createTestDatabase();
    addTearDown(source.close);
    final calId = (await source.select(source.calendars).get()).first.id;
    await source.into(source.todos).insert(
      TodosCompanion.insert(
        calendarId: calId,
        summary: 'Open',
        status: const Value('NEEDS-ACTION'),
      ),
    );
    await source.into(source.todos).insert(
      TodosCompanion.insert(
        calendarId: calId,
        summary: 'Trashed',
        status: const Value('NEEDS-ACTION'),
        deletedAt: Value(DateTime.now()),
      ),
    );
    final bytes = Uint8List.fromList(await BackupService(source).exportZip());

    final db = createTestDatabase();
    addTearDown(db.close);
    await openRestoreSummary(tester, db, bytes);

    final s = R9SettingsStrings(const Locale('en'));
    expect(find.text(s.unfinishedTodosLabel), findsOneWidget);
    expect(find.text('1'), findsWidgets); // one unfinished todo
    expect(find.text(s.backupTrashIncludedNote), findsOneWidget);
    expect(find.text(s.restoreConfirmBody), findsOneWidget);
    expect(find.textContaining('spaces, calendars, todos'), findsOneWidget);
    expect(find.text(s.planningLabel), findsOneWidget);
    await disposeTree(tester);
  });

  testWidgets('an older v1 package hides planning rows instead of showing zeros', (
    tester,
  ) async {
    final payload = <String, dynamic>{
      'version': 1,
      'exportedAt': DateTime.utc(2026, 1, 1).toIso8601String(),
      'calendars': [
        {'id': 1, 'name': 'Personal', 'color': '#5F7183', 'isDefault': true},
      ],
      'todos': <Object>[],
      'events': <Object>[],
      'tags': <Object>[],
      'reminders': <Object>[],
      'attachments': <Object>[],
    };
    final jsonBytes = utf8.encode(jsonEncode(payload));
    final archive = Archive()
      ..addFile(ArchiveFile(BackupService.dbEntryName, jsonBytes.length, jsonBytes));
    final bytes = Uint8List.fromList(ZipEncoder().encodeBytes(archive));

    final db = createTestDatabase();
    addTearDown(db.close);
    await openRestoreSummary(tester, db, bytes);

    final s = R9SettingsStrings(const Locale('en'));
    expect(find.text(s.planningLabel), findsNothing);
    expect(find.text(s.instancesLabel), findsNothing);
    expect(find.text(s.olderPackageNote), findsOneWidget);
    await disposeTree(tester);
  });
}
