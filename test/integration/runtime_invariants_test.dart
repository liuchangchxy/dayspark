import 'dart:convert';
import 'dart:io';

import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/sync/sync_outbox.dart';
import 'package:dayspark_contracts/dayspark_contracts.dart';
import 'package:dayspark_server/server.dart' as srv;
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

/// Lightweight runtime invariants that do not need a device:
///  * the real server answers its HTTP health endpoint with ok + version;
///  * the local outbox keeps at most one op per record, collapses repeated
///    edits, turns a pending upsert into a delete, and stores valid payloads.
///
/// These complement the functional sync tests by checking invariants that
/// would otherwise only surface after a bad push or a wedged queue.
void main() {
  late srv.AppServer app;
  late HttpServer http;
  late Directory tempDir;
  late String baseUrl;

  setUp(() async {
    final local = Directory('.local');
    await local.create(recursive: true);
    tempDir = await local.createTemp('dayspark_health_');
    app = srv.AppServer(
      srv.Config(
        dbPath: '${tempDir.path}/server.db',
        port: 0,
        jwtSecret: 'health-secret',
        attachmentDir: '${tempDir.path}/attachments',
      ),
    );
    http = await app.serve();
    baseUrl = 'http://127.0.0.1:${http.port}';
  });

  tearDown(() async {
    await http.close(force: true);
    await app.close();
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  test('real server /health responds ok with the shipped version', () async {
    final client = HttpClient();
    try {
      final request = await client.getUrl(Uri.parse('$baseUrl/health'));
      final response = await request.close();
      final body = await response.transform(utf8.decoder).join();
      final json = jsonDecode(body) as Map<String, dynamic>;

      expect(response.statusCode, 200);
      expect(json['ok'], isTrue);
      expect(json['version'], srv.serverVersion);
    } finally {
      client.close(force: true);
    }
  });

  test('local sync outbox keeps one valid op per record across edits', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final calendarId = await db
        .into(db.calendars)
        .insert(CalendarsCompanion.insert(name: 'Personal'));

    late int eventId;
    late int todoId;
    await db.transaction(() async {
      eventId = await db
          .into(db.events)
          .insert(
            EventsCompanion.insert(
              calendarId: calendarId,
              summary: 'Draft v1',
              startDt: DateTime.utc(2026, 10, 5, 9),
              endDt: DateTime.utc(2026, 10, 5, 10),
            ),
          );
      await SyncOutbox.enqueueUpsert(db, RecordType.event, eventId);
    });
    final first = await db.select(db.syncOutbox).getSingle();
    final firstOpId = first.opId;

    await db.transaction(() async {
      await (db.update(db.events)..where((t) => t.id.equals(eventId))).write(
        const EventsCompanion(summary: Value('Draft v2')),
      );
      await SyncOutbox.enqueueUpsert(db, RecordType.event, eventId);
    });
    final afterEdit = await db.select(db.syncOutbox).get();
    expect(afterEdit, hasLength(1));
    expect(afterEdit.single.opId, isNot(firstOpId));
    expect(afterEdit.single.recordId, first.recordId);
    expect(afterEdit.single.createdAt, first.createdAt);
    expect(afterEdit.single.op, OpType.upsert.name);
    final eventPayload =
        jsonDecode(afterEdit.single.payloadJson!) as Map<String, dynamic>;
    expect(eventPayload['summary'], 'Draft v2');

    await db.transaction(() async {
      await (db.update(db.events)..where((t) => t.id.equals(eventId))).write(
        EventsCompanion(deletedAt: Value(DateTime.now())),
      );
      await SyncOutbox.enqueueDelete(db, RecordType.event, eventId);
    });
    final afterDelete = await db.select(db.syncOutbox).get();
    expect(afterDelete, hasLength(1));
    expect(afterDelete.single.recordId, first.recordId);
    expect(afterDelete.single.op, OpType.delete.name);
    expect(afterDelete.single.payloadJson, isNull);

    await db.transaction(() async {
      todoId = await db
          .into(db.todos)
          .insert(
            TodosCompanion.insert(
              calendarId: calendarId,
              summary: 'Keep me',
            ),
          );
      await SyncOutbox.enqueueUpsert(db, RecordType.todo, todoId);
    });
    final entries = await db.select(db.syncOutbox).get();
    expect(entries, hasLength(2));
    expect(entries.map((entry) => entry.recordId).toSet(), hasLength(2));

    // Invariants every persisted outbox row must satisfy.
    final seen = <String>{};
    for (final entry in entries) {
      expect(seen.add(entry.recordId), isTrue, reason: 'duplicate outbox row');
      expect(
        OpType.values.map((op) => op.name),
        contains(entry.op),
        reason: 'unknown op ${entry.op}',
      );
      expect(entry.type, isNotEmpty);
      expect(entry.recordId, isNotEmpty);
      if (entry.payloadJson != null) {
        expect(
          () => jsonDecode(entry.payloadJson!),
          returnsNormally,
          reason: 'payload must be JSON',
        );
      }
    }
  });
}
