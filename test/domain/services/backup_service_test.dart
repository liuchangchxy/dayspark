import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:drift/drift.dart' show Value;
import 'package:path/path.dart' as p;

import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/records/todo_template.dart';
import 'package:dayspark/domain/records/writers/todo_template_writer.dart';
import 'package:dayspark/domain/services/attachment_files.dart';
import 'package:dayspark/domain/services/backup_service.dart';
import 'package:dayspark/domain/utils/due_semantics.dart';

void main() {
  late AppDatabase db;
  late BackupService service;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    service = BackupService(db);
  });

  tearDown(() => db.close());

  test('BackupService exports and restores all private DaySpark data roundtrip', () async {
    // 1. Seed full database state across all tables
    final calId = await db.into(db.calendars).insert(
      CalendarsCompanion.insert(
        name: 'Personal',
        syncId: const Value('cal-sync-1'),
      ),
    );

    final eventId = await db.into(db.events).insert(
      EventsCompanion.insert(
        calendarId: calId,
        summary: 'Dentist appointment',
        startDt: DateTime.utc(2026, 11, 10, 9),
        endDt: DateTime.utc(2026, 11, 10, 10),
        location: const Value('Dental Clinic'),
        syncId: const Value('event-sync-1'),
        icsUid: const Value('uid-event-123'),
      ),
    );

    final todoId = await db.into(db.todos).insert(
      TodosCompanion.insert(
        calendarId: calId,
        summary: 'Buy groceries',
        dueDate: Value(DateTime.utc(2026, 11, 10, 18)),
        startDate: Value(DateTime.utc(2026, 11, 10, 12)),
        syncId: const Value('todo-sync-1'),
        icsUid: const Value('uid-todo-456'),
      ),
    );

    final tagId = await db.into(db.tags).insert(
      TagsCompanion.insert(
        name: 'Health',
        color: const Value('#10B981'),
        syncId: const Value('tag-sync-1'),
      ),
    );

    await db.into(db.eventTags).insert(
      EventTagsCompanion.insert(
        eventId: eventId,
        tagId: tagId,
        syncId: const Value('tagassoc-event-1'),
      ),
    );

    await db.into(db.todoTags).insert(
      TodoTagsCompanion.insert(
        todoId: todoId,
        tagId: tagId,
        syncId: const Value('tagassoc-todo-1'),
      ),
    );

    final reminderId = await db.into(db.reminders).insert(
      RemindersCompanion.insert(
        parentType: 'event',
        parentId: eventId,
        triggerTime: DateTime.utc(2026, 11, 10, 8, 30),
        syncId: const Value('rem-sync-1'),
        parentSyncId: const Value('event-sync-1'),
      ),
    );

    final attachmentId = await db.into(db.attachments).insert(
      AttachmentsCompanion.insert(
        parentType: 'event',
        parentId: eventId,
        filePath: '/storage/x-ray.pdf',
        fileName: 'x-ray.pdf',
        fileSize: const Value(1024),
        mimeType: const Value('application/pdf'),
        syncId: const Value('att-sync-1'),
        parentSyncId: const Value('event-sync-1'),
        serverFileRef: const Value('server-ref-789'),
      ),
    );

    // 2. Export full backup JSON
    final jsonString = await service.exportJson();
    expect(jsonString, contains('Dentist appointment'));
    expect(jsonString, contains('Buy groceries'));
    expect(jsonString, contains('Health'));
    expect(jsonString, contains('x-ray.pdf'));
    expect(jsonString, contains('server-ref-789'));

    // 3. Clear database completely
    await db.delete(db.attachments).go();
    await db.delete(db.reminders).go();
    await db.delete(db.eventTags).go();
    await db.delete(db.todoTags).go();
    await db.delete(db.tags).go();
    await db.delete(db.events).go();
    await db.delete(db.todos).go();
    await db.delete(db.calendars).go();

    expect(await db.select(db.events).get(), isEmpty);
    expect(await db.select(db.todos).get(), isEmpty);
    expect(await db.select(db.reminders).get(), isEmpty);
    expect(await db.select(db.tags).get(), isEmpty);
    expect(await db.select(db.attachments).get(), isEmpty);

    // 4. Restore from JSON
    await service.restoreFromJson(jsonString);

    // 5. Verify restored rows and relationships
    final restoredEvents = await db.select(db.events).get();
    expect(restoredEvents, hasLength(1));
    expect(restoredEvents.first.id, eventId);
    expect(restoredEvents.first.summary, 'Dentist appointment');
    expect(restoredEvents.first.location, 'Dental Clinic');
    expect(restoredEvents.first.syncId, 'event-sync-1');
    expect(restoredEvents.first.icsUid, 'uid-event-123');

    final restoredTodos = await db.select(db.todos).get();
    expect(restoredTodos, hasLength(1));
    expect(restoredTodos.first.id, todoId);
    expect(restoredTodos.first.summary, 'Buy groceries');
    expect(restoredTodos.first.syncId, 'todo-sync-1');
    expect(restoredTodos.first.icsUid, 'uid-todo-456');

    final restoredReminders = await db.select(db.reminders).get();
    expect(restoredReminders, hasLength(1));
    expect(restoredReminders.first.id, reminderId);
    expect(restoredReminders.first.triggerTime.toUtc(), DateTime.utc(2026, 11, 10, 8, 30));
    expect(restoredReminders.first.parentSyncId, 'event-sync-1');

    final restoredTags = await db.select(db.tags).get();
    expect(restoredTags, hasLength(1));
    expect(restoredTags.first.id, tagId);
    expect(restoredTags.first.name, 'Health');

    final restoredEventTags = await db.select(db.eventTags).get();
    expect(restoredEventTags, hasLength(1));
    expect(restoredEventTags.first.eventId, eventId);
    expect(restoredEventTags.first.tagId, tagId);

    final restoredAttachments = await db.select(db.attachments).get();
    expect(restoredAttachments, hasLength(1));
    expect(restoredAttachments.first.id, attachmentId);
    expect(restoredAttachments.first.fileName, 'x-ray.pdf');
    expect(restoredAttachments.first.serverFileRef, 'server-ref-789');
    // The recorded path points at a file this device does not have, so it
    // is cleared rather than restored as a dangling path.
    expect(restoredAttachments.first.filePath, isEmpty);
  });

  test('an excluded occurrence survives a backup round trip', () async {
    // "Delete just this one" on a recurring event is stored as an EXDATE on
    // the series row. A backup that drops the column resurrects the
    // occurrence the user deleted, which is silent data loss.
    final calId = await db
        .into(db.calendars)
        .insert(CalendarsCompanion.insert(name: 'Personal'));
    final eventId = await db
        .into(db.events)
        .insert(
          EventsCompanion.insert(
            calendarId: calId,
            summary: 'Daily standup',
            startDt: DateTime.utc(2026, 10, 1, 9),
            endDt: DateTime.utc(2026, 10, 1, 9, 30),
            rrule: const Value('FREQ=DAILY;COUNT=5'),
            exdates: const Value(
              '2026-10-03T09:00:00.000Z\n2026-10-04T09:00:00.000Z',
            ),
          ),
        );

    final json = await service.exportJson();
    expect(
      json,
      contains('exdates'),
      reason: 'the export has to carry the field at all',
    );

    await db.delete(db.events).go();
    await service.restoreFromJson(json);

    final restored = await (db.select(
      db.events,
    )..where((t) => t.id.equals(eventId))).getSingle();
    expect(
      restored.exdates,
      '2026-10-03T09:00:00.000Z\n2026-10-04T09:00:00.000Z',
      reason: 'the excluded dates are part of the series, not decoration',
    );
    expect(restored.rrule, 'FREQ=DAILY;COUNT=5');
  });

  test('a repeating todo survives a backup round trip as itself', () async {
    // The recurrence lives in nine columns, not one: the RRULE, the anchor it
    // counts from, and the state that says whether it has been reconciled.
    // Sync carries the whole set; a backup that carries only `rrule` restores
    // a todo the recurrence engine can no longer expand — it reads as a
    // one-off the user never asked for.
    final calId = await db
        .into(db.calendars)
        .insert(CalendarsCompanion.insert(name: 'Personal'));
    final todoId = await db
        .into(db.todos)
        .insert(
          TodosCompanion.insert(
            calendarId: calId,
            summary: 'Weekly report',
            dueDate: Value(DateTime.utc(2026, 10, 5)),
            rrule: const Value('FREQ=WEEKLY;BYDAY=MO'),
            recurrenceAnchorSource: const Value('due'),
            recurrenceValueType: const Value('date'),
            recurrenceAnchorValue: const Value('2026-10-05'),
            recurrenceTimeZone: const Value('UTC'),
            recurrenceRule: const Value('FREQ=WEEKLY;BYDAY=MO'),
            recurrenceLegacyState: const Value('knownZoned'),
            recurrenceRevision: const Value(3),
            percentComplete: const Value(40),
            sortOrder: const Value(7),
          ),
        );

    final json = await service.exportJson();
    expect(json, contains('recurrenceRule'));

    await db.delete(db.todos).go();
    await service.restoreFromJson(json);

    final restored = await (db.select(
      db.todos,
    )..where((t) => t.id.equals(todoId))).getSingle();
    expect(restored.rrule, 'FREQ=WEEKLY;BYDAY=MO');
    expect(restored.recurrenceAnchorSource, 'due');
    expect(restored.recurrenceValueType, 'date');
    expect(restored.recurrenceAnchorValue, '2026-10-05');
    expect(restored.recurrenceTimeZone, 'UTC');
    expect(restored.recurrenceRule, 'FREQ=WEEKLY;BYDAY=MO');
    expect(restored.recurrenceLegacyState, 'knownZoned');
    expect(restored.recurrenceRevision, 3);
    expect(restored.percentComplete, 40);
    expect(restored.sortOrder, 7);
  });

  test('a todo from before the recurrence columns restores as a one-off', () async {
    // Old packages have no recurrence keys. Restoring one must leave a plain
    // todo rather than throw on a missing field.
    final calId = await db
        .into(db.calendars)
        .insert(CalendarsCompanion.insert(name: 'Personal'));
    final json =
        '{"version":1,"exportedAt":"2026-01-01T00:00:00.000Z",'
        '"calendars":[{"id":$calId,"name":"Personal","color":"#2563EB",'
        '"timezone":"UTC","isActive":true,"sortOrder":0,"syncId":null}],'
        '"todos":[{"id":1,"calendarId":$calId,"summary":"Old task",'
        '"description":null,"dueDate":null,"startDate":null,"status":null,'
        '"completedAt":null,"priority":0,"parentId":null,"deletedAt":null,'
        '"syncId":null,"icsUid":null}]}';

    await service.restoreFromJson(json);

    final restored = await db.select(db.todos).getSingle();
    expect(restored.summary, 'Old task');
    expect(restored.rrule, isNull);
    expect(restored.recurrenceRule, isNull);
    expect(restored.percentComplete, 0);
  });

  test('a backup from before the column restores with it unset', () async {
    // Old packages have no `exdates` key. Restoring one must leave the series
    // with no exclusions rather than throw on a missing field.
    final calId = await db
        .into(db.calendars)
        .insert(CalendarsCompanion.insert(name: 'Personal'));
    final json =
        '{"version":1,"exportedAt":"2026-01-01T00:00:00.000Z",'
        '"calendars":[{"id":$calId,"name":"Personal","color":"#2563EB",'
        '"timezone":"UTC","isActive":true,"sortOrder":0,"syncId":null}],'
        '"events":[{"id":1,"calendarId":$calId,"summary":"Old series",'
        '"description":null,"startDt":"2026-10-01T09:00:00.000Z",'
        '"endDt":"2026-10-01T09:30:00.000Z","isAllDay":false,"location":null,'
        '"rrule":"FREQ=DAILY;COUNT=5","deletedAt":null,"syncId":null,'
        '"icsUid":null}]}';

    await service.restoreFromJson(json);

    final restored = await db.select(db.events).getSingle();
    expect(restored.summary, 'Old series');
    expect(restored.exdates, isNull);
  });

  group('zip package', () {
    late Directory sourceDir;
    late Directory restoreDir;
    late BackupService zipper;
    late BackupService restorer;

    setUp(() {
      sourceDir = Directory.systemTemp.createTempSync('dayspark_backup_src');
      restoreDir = Directory.systemTemp.createTempSync('dayspark_backup_dst');
      zipper = BackupService(
        db,
        files: AttachmentFileStore(root: () async => sourceDir),
      );
      restorer = BackupService(
        db,
        files: AttachmentFileStore(root: () async => restoreDir),
      );
    });

    tearDown(() {
      for (final dir in [sourceDir, restoreDir]) {
        if (dir.existsSync()) dir.deleteSync(recursive: true);
      }
    });

    Future<(int, Uint8List)> seedAttachment() async {
      final calId = await db.into(db.calendars).insert(
        CalendarsCompanion.insert(name: 'Personal'),
      );
      final todoId = await db.into(db.todos).insert(
        TodosCompanion.insert(calendarId: calId, summary: 'Scan receipt'),
      );
      final attId = await db.into(db.attachments).insert(
        AttachmentsCompanion.insert(
          parentType: 'todo',
          parentId: todoId,
          filePath: '',
          fileName: 'receipt.pdf',
          syncId: const Value('att-sync-zip'),
        ),
      );
      // Non-UTF8 bytes on purpose: a text-shaped body would survive an
      // accidental String round trip and hide a broken package.
      final bytes = Uint8List.fromList(
        List<int>.generate(2048, (i) => (i * 7) % 256),
      );
      final path = await AttachmentFileStore(
        root: () async => sourceDir,
      ).write(
        key: attachmentFileKey(attId),
        fileName: 'receipt.pdf',
        bytes: bytes,
      );
      await (db.update(
        db.attachments,
      )..where((t) => t.id.equals(attId))).write(
        AttachmentsCompanion(
          filePath: Value(path),
          fileSize: Value(bytes.length),
        ),
      );
      return (attId, bytes);
    }

    test('carries attachment bodies and restores them to disk', () async {
      final (attId, bytes) = await seedAttachment();

      final zip = await zipper.exportZip();

      // Wipe everything, including the original file.
      await db.delete(db.attachments).go();
      await db.delete(db.todos).go();
      await db.delete(db.calendars).go();
      sourceDir.deleteSync(recursive: true);

      await restorer.restoreZip(zip);

      final restored = await db.select(db.attachments).getSingle();
      expect(restored.id, attId);
      expect(restored.fileName, 'receipt.pdf');
      expect(restored.fileSize, bytes.length);
      expect(restored.filePath, startsWith(restoreDir.path));
      expect(File(restored.filePath).existsSync(), isTrue);
      expect(await File(restored.filePath).readAsBytes(), bytes);
      expect(
        (await db.select(db.todos).getSingle()).summary,
        'Scan receipt',
      );
    });

    test('a row whose file is already gone exports without bytes', () async {
      final (attId, _) = await seedAttachment();
      File(
        (await (db.select(
          db.attachments,
        )..where((t) => t.id.equals(attId))).getSingle()).filePath,
      ).deleteSync();

      final zip = await zipper.exportZip();
      await db.delete(db.attachments).go();
      await restorer.restoreZip(zip);

      final restored = await db.select(db.attachments).getSingle();
      expect(restored.fileName, 'receipt.pdf');
      // Fileless, not dangling: the row reads as "fetch from the server"
      // instead of pointing at a path that does not exist.
      expect(restored.filePath, isEmpty);
    });

    test('a package without db.json is rejected', () async {
      await expectLater(
        restorer.restoreZip(const <int>[0, 1, 2, 3]),
        throwsA(isA<Exception>()),
      );
    });

    group('attachment restore safety', () {
      late Directory sandbox;
      late Directory root;
      late File outsideFile;
      late AttachmentFileStore store;
      late BackupService svc;
      late int todoId;
      late String todoSyncId;

      Future<void> setUpSandbox() async {
        sandbox = Directory.systemTemp.createTempSync(
          'dayspark_backup_safety',
        );
        root = Directory(p.join(sandbox.path, 'attachments'))
          ..createSync(recursive: true);
        outsideFile = File(p.join(sandbox.path, 'outside.txt'))
          ..writeAsStringSync('secret-outside');
        store = AttachmentFileStore(root: () async => root);
        svc = BackupService(db, files: store);
        final calId = await db
            .into(db.calendars)
            .insert(CalendarsCompanion.insert(name: 'Safety'));
        todoSyncId = 'todo-safety';
        todoId = await db.into(db.todos).insert(
          TodosCompanion.insert(
            calendarId: calId,
            summary: 'Safety task',
            syncId: Value(todoSyncId),
          ),
        );
      }

      tearDown(() {
        if (sandbox.existsSync()) sandbox.deleteSync(recursive: true);
      });

      Future<Map<String, dynamic>> backupJson() async {
        final data = await svc.exportData();
        final todoBackupId = (data['todos'] as List).first['id'] as int;
        data['attachments'] = <Map<String, dynamic>>[
          {
            'id': 501,
            'parentType': 'todo',
            'parentId': todoBackupId,
            'filePath': '',
            'fileName': 'secret.txt',
            'fileSize': 14,
            'mimeType': 'text/plain',
            'syncId': null,
            'parentSyncId': todoSyncId,
            'serverFileRef': null,
          },
        ];
        return data;
      }

      Uint8List zipOf(
        Map<String, dynamic> data, {
        Map<String, List<int>> bodies = const {},
      }) {
        final archive = Archive();
        final json = utf8.encode(jsonEncode(data));
        archive.addFile(ArchiveFile(BackupService.dbEntryName, json.length, json));
        for (final entry in bodies.entries) {
          archive.addFile(ArchiveFile(entry.key, entry.value.length, entry.value));
        }
        return ZipEncoder().encodeBytes(archive);
      }

      Future<void> wipe() async {
        await db.delete(db.attachments).go();
        await db.delete(db.todos).go();
        await db.delete(db.calendars).go();
      }

      for (final kind in <String>[
        'parent-dotdot',
        'nested-dotdot',
        'absolute-outside',
      ]) {
        test('refuses untrusted recorded path ($kind)', () async {
          await setUpSandbox();
          final data = await backupJson();
          final path = switch (kind) {
            'parent-dotdot' => p.join('..', 'outside.txt'),
            'nested-dotdot' =>
              p.join(root.path, 'sub', '..', '..', 'outside.txt'),
            _ => outsideFile.path,
          };
          (data['attachments'] as List).first['filePath'] = path;
          await wipe();

          await svc.restoreZip(zipOf(data));

          final restored = await db.select(db.attachments).getSingle();
          expect(restored.filePath, isEmpty);
          expect(outsideFile.readAsStringSync(), 'secret-outside');
        });
      }

      test('keeps a recorded path only when it lives inside the store', () async {
        await setUpSandbox();
        final written = File(
          await store.write(
            key: attachmentFileKey(501),
            fileName: 'secret.txt',
            bytes: utf8.encode('local-body'),
          ),
        );
        final data = await backupJson();
        (data['attachments'] as List).first['filePath'] = written.path;
        await wipe();

        await svc.restoreZip(zipOf(data));

        final restored = await db.select(db.attachments).getSingle();
        expect(p.equals(restored.filePath, written.path), isTrue);
        expect(restored.fileSize, utf8.encode('local-body').length);
      });

      test('rolled-back restore removes staged attachment bodies', () async {
        await setUpSandbox();
        final data = await backupJson();
        final body = utf8.encode('package-body');
        final entryName = BackupService.attachmentEntryName(
          id: 501,
          fileName: 'secret.txt',
        );
        // A second attachment row fails after the first body has been staged.
        (data['attachments'] as List).add({
          'id': 502,
          'parentType': 'todo',
          'parentId': todoId,
          'filePath': '',
          'fileName': 123,
          'fileSize': 0,
          'mimeType': null,
          'syncId': null,
          'parentSyncId': todoSyncId,
          'serverFileRef': null,
        });
        await wipe();

        await expectLater(
          svc.restoreZip(zipOf(data, bodies: {entryName: body})),
          throwsA(anything),
        );

        expect(await db.select(db.attachments).get(), isEmpty);
        expect(root.listSync(), isEmpty);
        final destination = p.join(
          root.path,
          store.pathFor(key: attachmentFileKey(501), fileName: 'secret.txt'),
        );
        expect(File(destination).existsSync(), isFalse);
      });

      test('committed restore renames staged body and leaves no temp file', () async {
        await setUpSandbox();
        final data = await backupJson();
        final body = utf8.encode('package-body');
        final entryName = BackupService.attachmentEntryName(
          id: 501,
          fileName: 'secret.txt',
        );
        await wipe();

        await svc.restoreZip(zipOf(data, bodies: {entryName: body}));

        final restored = await db.select(db.attachments).getSingle();
        expect(File(restored.filePath).readAsStringSync(), 'package-body');
        expect(restored.fileSize, body.length);
        expect(
          root.listSync().whereType<File>().where(
            (f) => p.basename(f.path).startsWith('.restore-'),
          ),
          isEmpty,
        );
      });
    });
  });

  test('planning and per-occurrence completion survive a round trip', () async {
    final calId = await db.into(db.calendars).insert(
      CalendarsCompanion.insert(
        name: 'Personal',
        syncId: const Value('cal-planning'),
        isDefault: const Value(true),
      ),
    );
    final todoId = await db.into(db.todos).insert(
      TodosCompanion.insert(
        calendarId: calId,
        summary: 'Weekly review',
        dueDate: Value(DateTime.utc(2026, 12, 12)),
        dueHasTime: const Value(false),
        syncId: const Value('todo-planning'),
      ),
    );
    final allocationId = await db.into(db.taskAllocations).insert(
      TaskAllocationsCompanion.insert(
        todoId: Value(todoId),
        todoSyncId: const Value('todo-planning'),
        startAt: DateTime.utc(2026, 12, 12, 9),
        endAt: DateTime.utc(2026, 12, 12, 10),
        syncId: const Value('allocation-1'),
      ),
    );
    final instanceId = await db.into(db.taskInstanceStates).insert(
      TaskInstanceStatesCompanion.insert(
        syncId: 'inst-1',
        todoSyncId: 'todo-planning',
        todoId: Value(todoId),
        occurrenceId: 'v2:DATE:2026-12-12',
        completedAt: Value(DateTime.utc(2026, 12, 12, 8)),
      ),
    );

    final bytes = await service.exportZip();
    await db.close();
    db = AppDatabase(NativeDatabase.memory());
    service = BackupService(db);
    await service.restoreZip(bytes);

    final restoredTodo = (await db.select(db.todos).get()).single;
    expect(restoredTodo.dueHasTime, isFalse);
    // The Default Calendar is configuration, not decoration: losing it
    // silently re-points every default write after the restore.
    final restoredCalendar = await (db.select(
      db.calendars,
    )..where((c) => c.id.equals(calId))).getSingle();
    expect(restoredCalendar.isDefault, isTrue);

    final allocations = await db.select(db.taskAllocations).get();
    expect(allocations, hasLength(1));
    expect(allocations.single.id, allocationId);
    expect(allocations.single.startAt, DateTime.utc(2026, 12, 12, 9));
    expect(allocations.single.endAt, DateTime.utc(2026, 12, 12, 10));
    expect(allocations.single.syncId, 'allocation-1');

    final instances = await db.select(db.taskInstanceStates).get();
    expect(instances, hasLength(1));
    expect(instances.single.id, instanceId);
    expect(instances.single.occurrenceId, 'v2:DATE:2026-12-12');
    // Instance timestamps are read back as local DateTime; compare instants.
    expect(
      instances.single.completedAt!.toUtc(),
      DateTime.utc(2026, 12, 12, 8),
    );
  });

  test('a summary distinguishes a package that carries planning from one that does not',
      () async {
    final calId = await db.into(db.calendars).insert(
      CalendarsCompanion.insert(name: 'Work'),
    );
    await db.into(db.todos).insert(
      TodosCompanion.insert(calendarId: calId, summary: 'Open item'),
    );
    await db.into(db.todos).insert(
      TodosCompanion.insert(
        calendarId: calId,
        summary: 'Done item',
        status: const Value('COMPLETED'),
      ),
    );
    final bytes = await service.exportZip();
    final inspected = await service.inspectZip(bytes);
    expect(inspected.summary.events, 0);
    expect(inspected.summary.todos, 2);
    expect(inspected.summary.unfinishedTodos, 1);
    expect(inspected.summary.coversPlanning, isTrue);

    // A package from before planning existed must be reported as such, not as
    // a complete backup with zero blocks.
    final legacy = <String, dynamic>{
      'version': 1,
      'exportedAt': DateTime.utc(2026, 1, 1).toIso8601String(),
      'calendars': [],
      'events': [],
      'todos': [],
    };
    final summary = BackupService.inspect(legacy);
    expect(summary.coversPlanning, isFalse);
  });

  test('an unreadable package is refused before anything is written', () async {
    await db.into(db.calendars).insert(
      CalendarsCompanion.insert(name: 'Keep me'),
    );
    final bytes = utf8.encode('not a zip');
    await expectLater(service.restoreZip(bytes), throwsA(anything));
    final calendars = await (db.select(
      db.calendars,
    )..where((c) => c.name.equals('Keep me'))).get();
    expect(calendars, hasLength(1));
  });

  test('restore resolves identity and remaps every relation onto another device',
      () async {
    // Source device: stable sync ids, local ids that will collide on the
    // target. This is the §19.3 failure mode — writing the backup ids verbatim
    // overwrites whatever happened to occupy them.
    final sourceCal = await db.into(db.calendars).insert(
      CalendarsCompanion.insert(
        name: 'Source calendar',
        syncId: const Value('cal-a'),
      ),
    );
    final sourceEvent = await db.into(db.events).insert(
      EventsCompanion.insert(
        calendarId: sourceCal,
        summary: 'Source event',
        startDt: DateTime.utc(2026, 12, 2, 9),
        endDt: DateTime.utc(2026, 12, 2, 10),
        syncId: const Value('event-a'),
      ),
    );
    final parent = await db.into(db.todos).insert(
      TodosCompanion.insert(
        calendarId: sourceCal,
        summary: 'Parent',
        syncId: const Value('todo-parent'),
      ),
    );
    await db.into(db.todos).insert(
      TodosCompanion.insert(
        calendarId: sourceCal,
        summary: 'Child',
        parentId: Value(parent),
        syncId: const Value('todo-child'),
      ),
    );
    final tag = await db.into(db.tags).insert(
      TagsCompanion.insert(name: 'Source tag', syncId: const Value('tag-a')),
    );
    await db.into(db.eventTags).insert(
      EventTagsCompanion.insert(eventId: sourceEvent, tagId: tag),
    );
    await db.into(db.todoTags).insert(
      TodoTagsCompanion.insert(todoId: parent, tagId: tag),
    );
    await db.into(db.reminders).insert(
      RemindersCompanion.insert(
        parentType: 'event',
        parentId: sourceEvent,
        triggerTime: DateTime.utc(2026, 12, 2, 8, 30),
        syncId: const Value('rem-a'),
        parentSyncId: const Value('event-a'),
      ),
    );
    await db.into(db.taskAllocations).insert(
      TaskAllocationsCompanion.insert(
        todoId: Value(parent),
        todoSyncId: const Value('todo-parent'),
        startAt: DateTime.utc(2026, 12, 2, 14),
        endAt: DateTime.utc(2026, 12, 2, 15),
        syncId: const Value('alloc-a'),
      ),
    );
    await db.into(db.taskInstanceStates).insert(
      TaskInstanceStatesCompanion.insert(
        syncId: 'inst-a',
        todoSyncId: 'todo-parent',
        todoId: Value(parent),
        occurrenceId: 'v2:DATE:2026-12-02',
        completedAt: Value(DateTime.utc(2026, 12, 2, 8)),
      ),
    );
    final json = await service.exportJson();

    // Target device has its own unrelated rows occupying the same local ids.
    await db.close();
    db = AppDatabase(NativeDatabase.memory());
    service = BackupService(db);
    final otherCal = await db.into(db.calendars).insert(
      CalendarsCompanion.insert(
        name: 'Unrelated calendar',
        syncId: const Value('cal-other'),
      ),
    );
    final otherEvent = await db.into(db.events).insert(
      EventsCompanion.insert(
        calendarId: otherCal,
        summary: 'Unrelated event',
        startDt: DateTime.utc(2026, 12, 3, 9),
        endDt: DateTime.utc(2026, 12, 3, 10),
        syncId: const Value('event-other'),
      ),
    );
    final otherTodo = await db.into(db.todos).insert(
      TodosCompanion.insert(
        calendarId: otherCal,
        summary: 'Unrelated todo',
        syncId: const Value('todo-other'),
      ),
    );

    await service.restoreFromJson(json);

    // Unrelated rows are untouched.
    expect(
      (await (db.select(
        db.calendars,
      )..where((c) => c.id.equals(otherCal))).getSingle())
          .name,
      'Unrelated calendar',
    );
    expect(
      (await (db.select(
        db.events,
      )..where((e) => e.id.equals(otherEvent))).getSingle())
          .summary,
      'Unrelated event',
    );
    expect(
      (await (db.select(
        db.todos,
      )..where((t) => t.id.equals(otherTodo))).getSingle())
          .summary,
      'Unrelated todo',
    );

    final restoredCal = await (db.select(
      db.calendars,
    )..where((c) => c.syncId.equals('cal-a'))).getSingle();
    expect(restoredCal.id, isNot(otherCal));

    final restoredEvent = await (db.select(
      db.events,
    )..where((e) => e.syncId.equals('event-a'))).getSingle();
    expect(restoredEvent.id, isNot(otherEvent));
    expect(restoredEvent.calendarId, restoredCal.id);

    final restoredParent = await (db.select(
      db.todos,
    )..where((t) => t.syncId.equals('todo-parent'))).getSingle();
    expect(restoredParent.id, isNot(otherTodo));
    expect(restoredParent.calendarId, restoredCal.id);
    final restoredChild = await (db.select(
      db.todos,
    )..where((t) => t.syncId.equals('todo-child'))).getSingle();
    expect(restoredChild.parentId, restoredParent.id);

    final restoredTag = await (db.select(
      db.tags,
    )..where((t) => t.syncId.equals('tag-a'))).getSingle();
    final eventLink = await (db.select(
      db.eventTags,
    )..where((row) => row.eventId.equals(restoredEvent.id))).getSingle();
    expect(eventLink.tagId, restoredTag.id);
    final todoLink = await (db.select(
      db.todoTags,
    )..where((row) => row.todoId.equals(restoredParent.id))).getSingle();
    expect(todoLink.tagId, restoredTag.id);

    final reminder = await (db.select(
      db.reminders,
    )..where((r) => r.syncId.equals('rem-a'))).getSingle();
    expect(reminder.parentId, restoredEvent.id);
    expect(reminder.parentType, 'event');

    final allocation = await (db.select(
      db.taskAllocations,
    )..where((a) => a.syncId.equals('alloc-a'))).getSingle();
    expect(allocation.todoId, restoredParent.id);

    final instance = await (db.select(
      db.taskInstanceStates,
    )..where((i) => i.syncId.equals('inst-a'))).getSingle();
    expect(instance.todoId, restoredParent.id);
    expect(instance.todoSyncId, 'todo-parent');
  });

  test('effortMinutes survives a backup round trip and old backups restore null', () async {
    final calId = await db
        .into(db.calendars)
        .insert(CalendarsCompanion.insert(name: 'Personal'));
    await db.into(db.todos).insert(
      TodosCompanion.insert(
        calendarId: calId,
        summary: 'Estimate 45',
        effortMinutes: const Value(45),
        syncId: const Value('todo-effort-sync'),
      ),
    );

    final jsonString = await service.exportJson();
    expect(jsonString, contains('effortMinutes'));

    await db.delete(db.todos).go();
    await db.delete(db.calendars).go();
    await service.restoreFromJson(jsonString);

    final restored = (await db.select(db.todos).get()).single;
    expect(restored.effortMinutes, 45);

    // A backup written before the field existed has no effortMinutes key.
    final decoded = jsonDecode(jsonString) as Map<String, dynamic>;
    for (final todo in (decoded['todos'] as List<dynamic>)) {
      (todo as Map<String, dynamic>).remove('effortMinutes');
    }
    await db.delete(db.todos).go();
    await db.delete(db.calendars).go();
    await service.restoreFromJson(jsonEncode(decoded));

    final legacyRestored = (await db.select(db.todos).get()).single;
    expect(legacyRestored.summary, 'Estimate 45');
    expect(legacyRestored.effortMinutes, isNull);
  });

  test('aiAutonomy and reason survive a backup round trip and old backups restore null', () async {
    final calId = await db
        .into(db.calendars)
        .insert(CalendarsCompanion.insert(name: 'Personal'));
    await db.into(db.todos).insert(
      TodosCompanion.insert(
        calendarId: calId,
        summary: 'Agent can finish',
        aiAutonomy: const Value('autonomous'),
        aiAutonomyReason: const Value('  local tests only  '),
        syncId: const Value('todo-autonomy-sync'),
      ),
    );
    await db.into(db.todos).insert(
      TodosCompanion.insert(
        calendarId: calId,
        summary: 'Unjudged',
        syncId: const Value('todo-unjudged-sync'),
      ),
    );

    final jsonString = await service.exportJson();
    final exported = jsonDecode(jsonString) as Map<String, dynamic>;
    final exportedTodos = (exported['todos'] as List<dynamic>)
        .cast<Map<String, dynamic>>();
    final exportedJudged = exportedTodos.singleWhere(
      (t) => t['syncId'] == 'todo-autonomy-sync',
    );
    expect(exportedJudged['aiAutonomy'], 'autonomous');
    expect(exportedJudged['aiAutonomyReason'], '  local tests only  ');
    final exportedUnjudged = exportedTodos.singleWhere(
      (t) => t['syncId'] == 'todo-unjudged-sync',
    );
    expect(exportedUnjudged.containsKey('aiAutonomy'), isTrue);
    expect(exportedUnjudged['aiAutonomy'], isNull);
    expect(exportedUnjudged.containsKey('aiAutonomyReason'), isTrue);
    expect(exportedUnjudged['aiAutonomyReason'], isNull);

    await db.delete(db.todos).go();
    await db.delete(db.calendars).go();
    await service.restoreFromJson(jsonString);

    final restored = await db.select(db.todos).get();
    final judged = restored.singleWhere((t) => t.syncId == 'todo-autonomy-sync');
    expect(judged.aiAutonomy, 'autonomous');
    expect(judged.aiAutonomyReason, 'local tests only');
    final unjudged = restored.singleWhere(
      (t) => t.syncId == 'todo-unjudged-sync',
    );
    expect(unjudged.aiAutonomy, isNull);
    expect(unjudged.aiAutonomyReason, isNull);

    // A backup written before the fields existed has no such keys.
    final decoded = jsonDecode(jsonString) as Map<String, dynamic>;
    for (final todo in (decoded['todos'] as List<dynamic>)) {
      final map = todo as Map<String, dynamic>;
      map.remove('aiAutonomy');
      map.remove('aiAutonomyReason');
    }
    await db.delete(db.todos).go();
    await db.delete(db.calendars).go();
    await service.restoreFromJson(jsonEncode(decoded));

    final legacyRestored = await db.select(db.todos).get();
    expect(legacyRestored, hasLength(2));
    for (final todo in legacyRestored) {
      expect(todo.aiAutonomy, isNull);
      expect(todo.aiAutonomyReason, isNull);
    }
  });

  test('restore tolerates malformed aiAutonomy values and drops the reason with it', () async {
    final calId = await db
        .into(db.calendars)
        .insert(CalendarsCompanion.insert(name: 'Personal'));
    await db.into(db.todos).insert(
      TodosCompanion.insert(
        calendarId: calId,
        summary: 'Source',
        aiAutonomy: const Value('human_required'),
        aiAutonomyReason: const Value('needs a real device'),
        syncId: const Value('todo-malformed-sync'),
      ),
    );
    final decoded = jsonDecode(await service.exportJson()) as Map<String, dynamic>;
    final todo = (decoded['todos'] as List<dynamic>).cast<Map<String, dynamic>>().single;
    // Unknown token: not judged, so the reason must not survive on its own.
    todo['aiAutonomy'] = 'probably_autonomous';
    await db.delete(db.todos).go();
    await db.delete(db.calendars).go();
    await service.restoreFromJson(jsonEncode(decoded));
    var restored = (await db.select(db.todos).get()).single;
    expect(restored.aiAutonomy, isNull);
    expect(restored.aiAutonomyReason, isNull);

    // Valid judgement with an overlong reason: reason reads as no reason.
    todo['aiAutonomy'] = ' human_required ';
    todo['aiAutonomyReason'] = 'x' * 501;
    await db.delete(db.todos).go();
    await db.delete(db.calendars).go();
    await service.restoreFromJson(jsonEncode(decoded));
    restored = (await db.select(db.todos).get()).single;
    expect(restored.aiAutonomy, 'human_required');
    expect(restored.aiAutonomyReason, isNull);
  });

  test('todo templates survive a backup round trip and remap their calendar', () async {
    final sourceCal = await db
        .into(db.calendars)
        .insert(
          CalendarsCompanion.insert(
            name: 'Source calendar',
            syncId: const Value('cal-source'),
          ),
        );
    final activeId = await TodoTemplateWriter.create(
      db,
      title: '周复盘',
      notes: '总结本周',
      priority: 2,
      effortMinutes: 90,
      calendarId: sourceCal,
      tagNames: const ['工作', '复盘'],
      subtasks: const [
        TodoTemplateSubtask(title: '列提纲', priority: 1, effortMinutes: 30),
      ],
      sortOrder: 4,
    );
    final deletedId = await TodoTemplateWriter.create(
      db,
      title: '已删模板',
      calendarId: sourceCal,
    );
    await TodoTemplateWriter.softDelete(db, deletedId);

    final exported = await service.exportData();
    final rawTemplates = exported['todoTemplates'] as List<dynamic>;
    expect(rawTemplates, hasLength(2));
    final exportedActive = rawTemplates
        .cast<Map<String, dynamic>>()
        .firstWhere((row) => row['id'] == activeId);
    expect(exportedActive['title'], '周复盘');
    expect(exportedActive['calendarId'], sourceCal);
    expect(exportedActive['priority'], 2);
    expect(exportedActive['effortMinutes'], 90);
    expect(decodeTemplateTags(exportedActive['tagsJson'] as String), [
      '复盘',
      '工作',
    ]);
    expect(exportedActive['subtasksJson'], contains('列提纲'));
    expect(exportedActive['sortOrder'], 4);
    expect(exportedActive['deletedAt'], isNull);
    expect(BackupService.inspect(exported).templates, 2);

    final jsonString = jsonEncode(exported);
    await db.close();
    db = AppDatabase.forTesting(NativeDatabase.memory());
    service = BackupService(db);
    final blockerCal = await db
        .into(db.calendars)
        .insert(
          CalendarsCompanion.insert(
            name: 'Unrelated',
            syncId: const Value('cal-other'),
          ),
        );
    await service.restoreFromJson(jsonString);

    // The target already occupies id 1, so the source calendar lands on a new
    // local id and the template follows the remapped calendar.
    final restoredCal = await (db.select(
      db.calendars,
    )..where((c) => c.syncId.equals('cal-source'))).getSingle();
    expect(restoredCal.id, isNot(blockerCal));

    final templates = await db.todoTemplatesDao.listAll();
    expect(templates, hasLength(2));
    final active = templates.firstWhere((t) => t.title == '周复盘');
    expect(active.calendarId, restoredCal.id);
    expect(active.notes, '总结本周');
    expect(active.priority, 2);
    expect(active.effortMinutes, 90);
    expect(decodeTemplateTags(active.tagsJson), ['复盘', '工作']);
    expect(decodeTemplateSubtasks(active.subtasksJson).single.title, '列提纲');
    expect(active.sortOrder, 4);
    expect(active.deletedAt, isNull);
    final deleted = templates.firstWhere((t) => t.title == '已删模板');
    expect(deleted.deletedAt, isNotNull);
    expect(deleted.calendarId, restoredCal.id);
  });

  test('restoring templates into occupied ids appends new rows', () async {
    await TodoTemplateWriter.create(db, title: 'Backup template');
    final jsonString = await service.exportJson();
    await db.close();
    db = AppDatabase.forTesting(NativeDatabase.memory());
    service = BackupService(db);
    final localId = await TodoTemplateWriter.create(db, title: 'Local template');
    expect(localId, 1);

    await service.restoreFromJson(jsonString);

    final templates = await db.todoTemplatesDao.listAll();
    expect(templates.map((t) => t.title).toList(), [
      'Local template',
      'Backup template',
    ]);
    expect(templates.first.id, 1);
    expect(templates.last.id, isNot(1));
  });

  test('a backup without todoTemplates restores and keeps local templates', () async {
    await TodoTemplateWriter.create(db, title: '本地模板');
    final legacy = Map<String, dynamic>.from(await service.exportData())
      ..remove('todoTemplates');
    await TodoTemplateWriter.create(db, title: '之后加的模板');

    final summary = BackupService.inspect(legacy);
    expect(summary.templates, 0);

    await service.restoreFromJson(jsonEncode(legacy));
    final titles = (await db.todoTemplatesDao.listAll())
        .map((t) => t.title)
        .toList();
    expect(titles, containsAll(['本地模板', '之后加的模板']));
  });

  test('template rows with a missing calendar or missing fields restore safely', () async {
    final json = jsonEncode({
      'version': 2,
      'exportedAt': DateTime.utc(2026, 12, 1).toIso8601String(),
      'calendars': <dynamic>[],
      'todoTemplates': [
        {
          'id': 1,
          'title': 'Orphan',
          'notes': 'kept',
          'priority': 1,
          'effortMinutes': 0,
          'calendarId': 42,
          'tagsJson': '["b","a"]',
          'subtasksJson': '[]',
          'sortOrder': 3,
          'createdAt': '2026-12-01T00:00:00.000Z',
          'updatedAt': '2026-12-02T00:00:00.000Z',
          'deletedAt': null,
        },
        {'id': 2, 'title': 'Minimal'},
      ],
    });

    await service.restoreFromJson(json);

    final rows = await db.todoTemplatesDao.listAll();
    expect(rows, hasLength(2));
    final orphan = rows.firstWhere((r) => r.title == 'Orphan');
    expect(orphan.calendarId, isNull);
    expect(orphan.notes, 'kept');
    expect(orphan.priority, 1);
    expect(orphan.effortMinutes, isNull);
    expect(orphan.tagsJson, '["b","a"]');
    expect(orphan.sortOrder, 3);
    expect(orphan.deletedAt, isNull);
    final minimal = rows.firstWhere((r) => r.title == 'Minimal');
    expect(minimal.notes, isNull);
    expect(minimal.priority, 0);
    expect(minimal.effortMinutes, isNull);
    expect(minimal.calendarId, isNull);
    expect(minimal.tagsJson, '[]');
    expect(minimal.subtasksJson, '[]');
    expect(minimal.sortOrder, 0);
  });

  test('a backup with only templates is not empty and reports the count', () {
    final summary = BackupService.inspect({
      'version': 2,
      'todoTemplates': [
        {'title': 'A'},
        {'title': 'B'},
      ],
    });
    expect(summary.templates, 2);
    expect(summary.isEmpty, isFalse);
  });

  test('backup preserves project spaces and task/allocation provenance', () async {
    final calId = await db.into(db.calendars).insert(
      CalendarsCompanion.insert(name: 'Personal'),
    );
    await db.into(db.spaces).insert(
      SpacesCompanion.insert(
        slug: 'dayspark',
        name: 'DaySpark',
        description: const Value('Main app'),
        kind: const Value('project'),
        color: const Value('#123456'),
        sortOrder: const Value(2),
        syncId: const Value('space-sync-1'),
      ),
    );
    final todoId = await db.into(db.todos).insert(
      TodosCompanion.insert(
        calendarId: calId,
        summary: 'Project task',
        spaceId: const Value('dayspark'),
        createdBy: const Value('agent'),
        lastModifiedBy: const Value('human'),
        syncId: const Value('todo-sync-space'),
      ),
    );
    await db.into(db.taskAllocations).insert(
      TaskAllocationsCompanion.insert(
        todoId: Value(todoId),
        todoSyncId: const Value('todo-sync-space'),
        startAt: DateTime.utc(2026, 11, 10, 9),
        endAt: DateTime.utc(2026, 11, 10, 10),
        createdBy: const Value('agent'),
        lastModifiedBy: const Value('human'),
        syncId: const Value('alloc-sync-space'),
      ),
    );

    final exported = jsonDecode(await service.exportJson()) as Map<String, dynamic>;
    final spaces = exported['spaces'] as List<dynamic>;
    expect(spaces.any((sp) => sp['slug'] == 'dayspark'), isTrue);
    final exportedTodo = (exported['todos'] as List<dynamic>).single as Map;
    expect(exportedTodo['spaceId'], 'dayspark');
    expect(exportedTodo['createdBy'], 'agent');
    expect(exportedTodo['lastModifiedBy'], 'human');

    await db.delete(db.taskAllocations).go();
    await db.delete(db.todos).go();
    await (db.delete(db.spaces)..where((sp) => sp.slug.equals('dayspark'))).go();

    await service.restoreData(exported);
    final restoredSpace = (await db.select(db.spaces).get()).firstWhere(
      (sp) => sp.slug == 'dayspark',
    );
    expect(restoredSpace.name, 'DaySpark');
    expect(restoredSpace.color, '#123456');
    final restoredTodo = await db.select(db.todos).getSingle();
    expect(restoredTodo.spaceId, 'dayspark');
    expect(restoredTodo.createdBy, 'agent');
    expect(restoredTodo.lastModifiedBy, 'human');
    final restoredAllocation = await db.select(db.taskAllocations).getSingle();
    expect(restoredAllocation.createdBy, 'agent');
    expect(restoredAllocation.lastModifiedBy, 'human');
  });

  test('summary counts active unfinished todos separately from trash while keeping total', () async {
    final calId = await db
        .into(db.calendars)
        .insert(CalendarsCompanion.insert(name: 'Personal'));
    await db.into(db.todos).insert(
      TodosCompanion.insert(calendarId: calId, summary: 'Open active'),
    );
    await db.into(db.todos).insert(
      TodosCompanion.insert(
        calendarId: calId,
        summary: 'Completed active',
        status: const Value('COMPLETED'),
      ),
    );
    await db.into(db.todos).insert(
      TodosCompanion.insert(
        calendarId: calId,
        summary: 'Cancelled active',
        status: const Value('CANCELLED'),
      ),
    );
    await db.into(db.todos).insert(
      TodosCompanion.insert(
        calendarId: calId,
        summary: 'Open trashed',
        deletedAt: Value(DateTime.utc(2026, 12, 20)),
      ),
    );
    await db.into(db.todos).insert(
      TodosCompanion.insert(
        calendarId: calId,
        summary: 'Completed trashed',
        status: const Value('COMPLETED'),
        deletedAt: Value(DateTime.utc(2026, 12, 21)),
      ),
    );
    await db.into(db.events).insert(
      EventsCompanion.insert(
        calendarId: calId,
        summary: 'Trashed event',
        startDt: DateTime.utc(2026, 12, 20, 9),
        endDt: DateTime.utc(2026, 12, 20, 10),
        deletedAt: Value(DateTime.utc(2026, 12, 21)),
      ),
    );

    final bytes = await service.exportZip();
    final inspected = await service.inspectZip(bytes);
    expect(inspected.summary.todos, 5);
    expect(inspected.summary.unfinishedTodos, 1);
    expect(inspected.summary.trashedTodos, 2);
    expect(inspected.summary.trashItems, 3);
    expect(inspected.summary.events, 1);
  });

  test('restoring into a fresh unused seed database reuses seed row with single default', () async {
    // Case 1: explicit default calendar from real-shaped backup
    final explicitJson = jsonEncode({
      'version': 2,
      'exportedAt': '2026-12-28T00:00:00.000Z',
      'calendars': [
        {
          'id': 7,
          'name': '个人',
          'color': '#2563EB',
          'timezone': 'UTC',
          'isActive': true,
          'sortOrder': 0,
          'isDefault': true,
          'syncId': 'cal-real-1',
        },
      ],
      'todos': [
        {
          'id': 10,
          'calendarId': 7,
          'summary': 'Imported task',
          'status': 'NEEDS-ACTION',
          'syncId': 'todo-real-1',
        },
      ],
    });

    await db.close();
    db = AppDatabase.forTesting(NativeDatabase.memory());
    service = BackupService(db);
    await service.restoreFromJson(explicitJson);

    var calendars = await db.select(db.calendars).get();
    expect(calendars, hasLength(1));
    expect(calendars.single.name, '个人');
    expect(calendars.single.syncId, 'cal-real-1');
    expect(calendars.single.isDefault, isTrue);
    var todos = await db.select(db.todos).get();
    expect(todos.single.calendarId, calendars.single.id);

    // Case 2: legacy single-calendar backup missing isDefault
    final legacySingleJson = jsonEncode({
      'version': 1,
      'exportedAt': '2026-01-01T00:00:00.000Z',
      'calendars': [
        {
          'id': 3,
          'name': '个人',
          'color': '#2563EB',
          'timezone': 'UTC',
          'isActive': true,
          'sortOrder': 0,
          'syncId': null,
        },
      ],
      'todos': [
        {
          'id': 1,
          'calendarId': 3,
          'summary': 'Legacy task',
          'status': 'NEEDS-ACTION',
          'syncId': null,
        },
      ],
    });

    await db.close();
    db = AppDatabase.forTesting(NativeDatabase.memory());
    service = BackupService(db);
    await service.restoreFromJson(legacySingleJson);

    calendars = await db.select(db.calendars).get();
    expect(calendars, hasLength(1));
    expect(calendars.single.name, '个人');
    expect(calendars.single.isDefault, isTrue);
    todos = await db.select(db.todos).get();
    expect(todos.single.calendarId, calendars.single.id);

    // Case 3: multi-calendar backup without isDefault uses lowest sortOrder
    final legacyMultiJson = jsonEncode({
      'version': 1,
      'exportedAt': '2026-01-01T00:00:00.000Z',
      'calendars': [
        {
          'id': 1,
          'name': '工作',
          'color': '#10B981',
          'timezone': 'UTC',
          'isActive': true,
          'sortOrder': 2,
          'syncId': 'cal-work',
        },
        {
          'id': 2,
          'name': '生活',
          'color': '#2563EB',
          'timezone': 'UTC',
          'isActive': true,
          'sortOrder': 0,
          'syncId': 'cal-life',
        },
      ],
      'todos': <dynamic>[],
    });

    await db.close();
    db = AppDatabase.forTesting(NativeDatabase.memory());
    service = BackupService(db);
    await service.restoreFromJson(legacyMultiJson);

    calendars = await db.select(db.calendars).get();
    expect(calendars, hasLength(2));
    expect(calendars.any((c) => c.name == 'Personal'), isFalse);
    final defaults = calendars.where((c) => c.isDefault).toList();
    expect(defaults, hasLength(1));
    expect(defaults.single.syncId, 'cal-life');
  });

  test('non-empty database merge keeps user calendar and existing default when backup lacks isDefault', () async {
    final seed = await db.select(db.calendars).getSingle();
    // Add a user todo referencing the seed calendar so it is no longer unused.
    await db.into(db.todos).insert(
      TodosCompanion.insert(
        calendarId: seed.id,
        summary: 'Existing local task',
        syncId: const Value('local-todo-1'),
      ),
    );

    final backupWithoutDefault = jsonEncode({
      'version': 1,
      'exportedAt': '2026-01-01T00:00:00.000Z',
      'calendars': [
        {
          'id': 1,
          'name': '个人',
          'color': '#2563EB',
          'timezone': 'UTC',
          'isActive': true,
          'sortOrder': 0,
          'syncId': 'cal-backup-1',
        },
      ],
      'todos': [
        {
          'id': 2,
          'calendarId': 1,
          'summary': 'Backup task',
          'status': 'NEEDS-ACTION',
          'syncId': 'backup-todo-1',
        },
      ],
    });

    await service.restoreFromJson(backupWithoutDefault);

    final calendars = await db.select(db.calendars).get();
    expect(calendars, hasLength(2));
    final keptLocal = calendars.singleWhere((c) => c.id == seed.id);
    final imported = calendars.singleWhere((c) => c.syncId == 'cal-backup-1');
    expect(keptLocal.name, 'Personal');
    expect(keptLocal.isDefault, isTrue);
    expect(imported.isDefault, isFalse);

    final todos = await db.select(db.todos).get();
    expect(
      todos.singleWhere((t) => t.syncId == 'local-todo-1').calendarId,
      keptLocal.id,
    );
    expect(
      todos.singleWhere((t) => t.syncId == 'backup-todo-1').calendarId,
      imported.id,
    );

    // Updating the default local calendar from an old backup omitting isDefault
    // must keep isDefault=true instead of dropping it to zero defaults.
    await (db.update(db.calendars)..where((c) => c.id.equals(keptLocal.id)))
        .write(const CalendarsCompanion(syncId: Value('cal-local-sync')));
    await service.restoreFromJson(
      jsonEncode({
        'version': 1,
        'exportedAt': '2026-01-02T00:00:00.000Z',
        'calendars': [
          {
            'id': 9,
            'name': 'Personal Renamed',
            'color': '#5F7183',
            'timezone': 'UTC',
            'isActive': true,
            'sortOrder': 0,
            'syncId': 'cal-local-sync',
          },
        ],
        'todos': <dynamic>[],
      }),
    );

    final updatedCalendars = await db.select(db.calendars).get();
    final updatedDefault = updatedCalendars.singleWhere(
      (c) => c.syncId == 'cal-local-sync',
    );
    expect(updatedDefault.name, 'Personal Renamed');
    expect(updatedDefault.isDefault, isTrue);
    expect(updatedCalendars.where((c) => c.isDefault), hasLength(1));
  });

  test('legacy unknownLegacy recurrence row (id=79 shape) round-trips losslessly', () async {
    final calId = await db
        .into(db.calendars)
        .insert(CalendarsCompanion.insert(name: '个人', isDefault: const Value(true)));
    await db.into(db.todos).insert(
      TodosCompanion.insert(
        id: const Value(79),
        calendarId: calId,
        summary: 'R13·重复·每日晨跑',
        rrule: const Value('RRULE:FREQ=DAILY;INTERVAL=1'),
        recurrenceLegacyState: const Value('unknownLegacy'),
        recurrenceEvidence: const Value(
          '{"source":"sync","timeSemantic":"unknown"}',
        ),
        recurrenceRevision: const Value(0),
        syncId: const Value('todo-legacy-79'),
      ),
    );

    final bytes = await service.exportZip();
    await db.close();
    db = AppDatabase.forTesting(NativeDatabase.memory());
    service = BackupService(db);
    await service.restoreZip(bytes);

    final restored = await (db.select(
      db.todos,
    )..where((t) => t.syncId.equals('todo-legacy-79'))).getSingle();
    expect(restored.id, 79);
    expect(restored.summary, 'R13·重复·每日晨跑');
    expect(restored.rrule, 'RRULE:FREQ=DAILY;INTERVAL=1');
    expect(restored.recurrenceAnchorSource, isNull);
    expect(restored.recurrenceValueType, isNull);
    expect(restored.recurrenceAnchorValue, isNull);
    expect(restored.recurrenceTimeZone, isNull);
    expect(restored.recurrenceRule, isNull);
    expect(restored.recurrenceLegacyState, 'unknownLegacy');
    expect(
      restored.recurrenceEvidence,
      '{"source":"sync","timeSemantic":"unknown"}',
    );
    expect(restored.recurrenceRevision, 0);
  });

  test(
    'legacy date-only due date in non-UTC backup restores without a clock',
    () async {
      final calId = await db
          .into(db.calendars)
          .insert(CalendarsCompanion.insert(name: 'Personal'));
      await db
          .into(db.todos)
          .insert(
            TodosCompanion.insert(
              calendarId: calId,
              summary: 'Legacy date-only',
              dueDate: Value(DateTime(2026, 10, 5)),
              syncId: const Value('todo-legacy-date-only'),
            ),
          );
      final raw = await service.exportJson();
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      final todos = (decoded['todos'] as List<dynamic>)
          .cast<Map<String, dynamic>>();
      final legacyLocalMidnightUtc = DateTime(2026, 10, 5).toUtc();
      todos.single['dueDate'] = legacyLocalMidnightUtc.toIso8601String();
      todos.single['dueHasTime'] = null;

      await db.delete(db.todos).go();
      await service.restoreFromJson(jsonEncode(decoded));

      final restored = await (db.select(
        db.todos,
      )..where((t) => t.syncId.equals('todo-legacy-date-only'))).getSingle();
      expect(restored.dueHasTime, isNull);
      expect(restored.dueDate, DateTime(2026, 10, 5));
      expect(
        dueHasClock(restored.dueDate, explicit: restored.dueHasTime),
        isFalse,
      );

      // Explicit civil-day (dueHasTime: false) uses UTC calendar day.
      todos.single['dueDate'] = DateTime.utc(2026, 10, 5).toIso8601String();
      todos.single['dueHasTime'] = false;
      await db.delete(db.todos).go();
      await service.restoreFromJson(jsonEncode(decoded));
      final civil = await (db.select(
        db.todos,
      )..where((t) => t.syncId.equals('todo-legacy-date-only'))).getSingle();
      expect(civil.dueHasTime, isFalse);
      expect(civil.dueDate, DateTime(2026, 10, 5));

      // Explicit timed midnight (dueHasTime: true) preserves the exact instant.
      todos.single['dueDate'] = legacyLocalMidnightUtc.toIso8601String();
      todos.single['dueHasTime'] = true;
      await db.delete(db.todos).go();
      await service.restoreFromJson(jsonEncode(decoded));
      final timed = await (db.select(
        db.todos,
      )..where((t) => t.syncId.equals('todo-legacy-date-only'))).getSingle();
      expect(timed.dueHasTime, isTrue);
      expect(timed.dueDate?.toUtc(), legacyLocalMidnightUtc);
      expect(dueHasClock(timed.dueDate, explicit: timed.dueHasTime), isTrue);
    },
  );

  test('exportZip skips attachment paths outside the attachment store',
      () async {
    final storeDir = Directory.systemTemp.createTempSync('dayspark_bk_owned');
    final extDir = Directory.systemTemp.createTempSync('dayspark_bk_ext');
    addTearDown(() {
      if (storeDir.existsSync()) storeDir.deleteSync(recursive: true);
      if (extDir.existsSync()) extDir.deleteSync(recursive: true);
    });
    final outsideFile = File(p.join(extDir.path, 'secret.txt'))
      ..writeAsStringSync('outside-secret');

    final calId = await db
        .into(db.calendars)
        .insert(CalendarsCompanion.insert(name: 'Personal'));
    final todoId = await db
        .into(db.todos)
        .insert(TodosCompanion.insert(calendarId: calId, summary: 'Task'));
    await db
        .into(db.attachments)
        .insert(
          AttachmentsCompanion.insert(
            parentType: 'todo',
            parentId: todoId,
            filePath: outsideFile.path,
            fileName: 'secret.txt',
          ),
        );

    final svc = BackupService(
      db,
      files: AttachmentFileStore(root: () async => storeDir),
    );
    final zipBytes = await svc.exportZip();
    final archive = ZipDecoder().decodeBytes(zipBytes);
    final attachmentEntries = archive.files
        .where((f) => f.name.startsWith('${BackupService.attachmentDir}/'))
        .toList();
    expect(attachmentEntries, isEmpty);
  });

  test('malformed backup fields raise FormatException instead of TypeError',
      () async {
    expect(
      () => BackupService.inspect({'version': 'two'}),
      throwsFormatException,
    );
    expect(
      () => BackupService.inspect({'todos': 'not-a-list'}),
      throwsFormatException,
    );
    expect(
      () => BackupService.inspect({'events': [123]}),
      throwsFormatException,
    );
    await expectLater(
      service.restoreData({
        'version': 2,
        'calendars': [
          {'id': 'bad', 'name': 'Personal'},
        ],
      }),
      throwsFormatException,
    );
    await expectLater(
      service.restoreData({
        'version': 2,
        'calendars': [
          {'id': 1, 'name': 'Personal'},
        ],
        'todos': [
          {
            'id': 1,
            'calendarId': 1,
            'summary': 'Bad due',
            'dueDate': 'not-a-date',
          },
        ],
      }),
      throwsFormatException,
    );
    await expectLater(
      service.restoreData({
        'version': 2,
        'calendars': [
          {'id': 1, 'name': 'Personal'},
        ],
        'todos': [
          {
            'id': 1,
            'calendarId': 1,
            'summary': 'Bad flag',
            'dueHasTime': 'yes',
          },
        ],
      }),
      throwsFormatException,
    );
  });
}
