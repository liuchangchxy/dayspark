import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/records/record_scope.dart';
import 'package:dayspark/domain/sync/sync_applier.dart';
import 'package:dayspark/domain/sync/sync_fold.dart';
import 'package:dayspark/domain/sync/sync_outbox.dart';
import 'package:dayspark/domain/sync/sync_payload.dart';
import 'package:dayspark_contracts/dayspark_contracts.dart';
import 'package:dayspark_server/server.dart' as srv;
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:shelf/shelf.dart' as shelf;

/// One MCP request answered against DaySpark's own database.
///
/// The desktop app owns exactly one persistent SQLite file. The MCP server
/// package (`dayspark_server`) was written around its own `records` table, so
/// instead of keeping a second long-lived database we run it as a short-lived
/// "shuttle" per request:
///
/// 1. project the app rows into an in-memory server database (same payload
///    shapes the sync layer pushes to a cloud server),
/// 2. call the real `McpEndpoint` with a local bearer token so all 29 tools
///    and 3 resources behave exactly like the server,
/// 3. diff the records the tool changed, apply them back to the app database
///    through `SyncApplier` inside `RecordScope`, and enqueue matching
///    outbox operations so the change can still sync to a remote server.
class LocalMcpShuttle {
  LocalMcpShuttle(this.appDb);

  final AppDatabase appDb;

  static const String localUserId = 'local-desktop';
  static const String _rpcEndpoint = 'http://127.0.0.1/mcp';

  /// MCP-visible revision per synced record identity, tracked per database.
  ///
  /// The local row's `serverRev` is deliberately kept at the rev a remote
  /// server last acknowledged (it is the `baseRev` of the next push), so it
  /// cannot double as the revision this local MCP endpoint reports. Without
  /// this overlay every local write re-projected as rev 0 and the rev returned
  /// by `update_task` never matched `get_task` / `expected_rev`.
  static final Expando<Map<String, int>> _localRevs =
      Expando<Map<String, int>>('LocalMcpShuttle.localRevs');

  /// Per-database async mutex so direct concurrent callers serialize within
  /// the process (in addition to `local_mcp_service_io.dart`'s queue).
  static final Expando<Future<void>> _mutex =
      Expando<Future<void>>('LocalMcpShuttle.mutex');

  Future<T> _serialized<T>(Future<T> Function() action) {
    final previous = _mutex[appDb] ?? Future<void>.value();
    final completer = Completer<void>();
    _mutex[appDb] = completer.future;
    return previous.then((_) => action()).whenComplete(() {
      if (!completer.isCompleted) completer.complete();
    });
  }

  Map<String, int> _revs() => _localRevs[appDb] ??= <String, int>{};

  final String _jwtSecret = base64Url.encode(
    List<int>.generate(32, (_) => Random.secure().nextInt(256)),
  );

  Future<LocalMcpHttpResponse> handleJsonRpc(
    String body, {
    String? space,
  }) => _serialized(() => _handleJsonRpcUnlocked(body, space: space));

  Future<LocalMcpHttpResponse> _handleJsonRpcUnlocked(
    String body, {
    String? space,
  }) async {
    final serverDb = srv.AppDatabase(NativeDatabase.memory());
    final auth = srv.Auth(
      srv.Config(dbPath: ':memory:', port: 0, jwtSecret: _jwtSecret),
      serverDb,
    );
    final token = auth.issueAccessToken(localUserId, scope: srv.mcpScopeFull);
    final endpoint = srv.McpEndpoint(
      db: serverDb,
      auth: auth,
      notifySeq: (_, _) {},
    )..scopeChecker = srv.mcpScopeGate;

    try {
      final method = _requestMethod(body);
      final needsData =
          method == 'tools/call' || method == 'resources/read';

      _Projection? before;
      if (needsData) {
        await _ensureSyncIdentities();
        before = await _project(serverDb);
      }

      final request = shelf.Request(
        'POST',
        Uri.parse(_rpcEndpoint),
        headers: <String, String>{
          'authorization': 'Bearer $token',
          'content-type': 'application/json',
          if (space != null && space.isNotEmpty)
            'x-dayspark-space': space,
        },
        body: body,
      );
      final response = await endpoint.handle(request);
      final responseBody = await response.readAsString();

      if (needsData && before != null) {
        final changed = await _changedRecords(serverDb, before);
        if (changed.isNotEmpty) {
          try {
            await _applyChanges(changed, before);
          } on _ClaimCasConflictException catch (conflict) {
            return _claimConflictResponse(body, conflict);
          }
        }
      }
      return LocalMcpHttpResponse(response.statusCode, responseBody);
    } finally {
      await serverDb.close();
    }
  }

  String? _requestMethod(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map && decoded['method'] is String) {
        return decoded['method'] as String;
      }
    } on FormatException {
      // Let McpEndpoint answer the protocol error.
    }
    return null;
  }

  Object? _requestId(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map) return decoded['id'];
    } on FormatException {
      // Ignore malformed JSON.
    }
    return null;
  }

  LocalMcpHttpResponse _claimConflictResponse(
    String requestBody,
    _ClaimCasConflictException conflict,
  ) {
    final errorText = jsonEncode(<String, Object?>{
      'code': mcpCodeClaimConflict,
      'message': conflict.message,
      'details': conflict.details,
    });
    final payload = jsonEncode(<String, Object?>{
      'jsonrpc': '2.0',
      'id': _requestId(requestBody),
      'result': <String, Object?>{
        'content': <Map<String, String>>[
          <String, String>{'type': 'text', 'text': errorText},
        ],
        'isError': true,
      },
    });
    return LocalMcpHttpResponse(200, payload);
  }

  // ---------------------------------------------------------------------------
  // App database -> in-memory server records
  // ---------------------------------------------------------------------------

  /// Rows created before sync existed have no sync UUID. Assign one through
  /// the normal outbox path so the projected graph has stable identities and a
  /// later push to a cloud server references the same ids.
  Future<void> _ensureSyncIdentities() async {
    await RecordScope.run(appDb, (_) async {
      var calendars = await appDb.select(appDb.calendars).get();
      if (calendars.isEmpty) {
        await appDb
            .into(appDb.calendars)
            .insert(
              CalendarsCompanion.insert(
                name: 'Personal',
                color: const Value('#5F7183'),
                isDefault: const Value(true),
              ),
            );
        calendars = await appDb.select(appDb.calendars).get();
      }
      for (final calendar in calendars) {
        if (calendar.syncId == null) {
          await SyncOutbox.enqueueUpsert(
            appDb,
            RecordType.calendar,
            calendar.id,
          );
        }
      }
      for (final spaceRow in await appDb.select(appDb.spaces).get()) {
        if (spaceRow.syncId == null &&
            !isBuiltInSpaceSlug(spaceRow.slug) &&
            spaceRow.deletedAt == null) {
          await SyncOutbox.enqueueUpsert(appDb, RecordType.space, spaceRow.id);
        }
      }
      for (final event in await appDb.select(appDb.events).get()) {
        if (event.syncId == null && event.deletedAt == null) {
          await SyncOutbox.enqueueUpsert(appDb, RecordType.event, event.id);
        }
      }
      for (final todo in await appDb.select(appDb.todos).get()) {
        if (todo.syncId == null && todo.deletedAt == null) {
          await SyncOutbox.enqueueUpsert(appDb, RecordType.todo, todo.id);
        }
      }
      for (final tag in await appDb.select(appDb.tags).get()) {
        if (tag.syncId == null) {
          await SyncOutbox.enqueueUpsert(appDb, RecordType.tag, tag.id);
        }
      }
      for (final allocation in await appDb.select(appDb.taskAllocations).get()) {
        if (allocation.syncId == null) {
          await SyncOutbox.enqueueUpsert(
            appDb,
            RecordType.taskAllocation,
            allocation.id,
          );
        }
      }
      for (final reminder in await appDb.select(appDb.reminders).get()) {
        if (reminder.syncId == null) {
          await SyncOutbox.enqueueUpsert(appDb, RecordType.reminder, reminder.id);
        }
      }
      for (final row in await appDb.select(appDb.eventTags).get()) {
        if (row.syncId == null) {
          await SyncOutbox.enqueueTagAssociationUpsert(
            appDb,
            parentType: 'event',
            parentId: row.eventId,
            tagId: row.tagId,
          );
        }
      }
      for (final row in await appDb.select(appDb.todoTags).get()) {
        if (row.syncId == null) {
          await SyncOutbox.enqueueTagAssociationUpsert(
            appDb,
            parentType: 'todo',
            parentId: row.todoId,
            tagId: row.tagId,
          );
        }
      }
      // S-10: attachment metadata of rows that predate sync. The parent
      // must be a live row with an identity (created above).
      for (final row in await appDb.select(appDb.attachments).get()) {
        if (row.syncId != null) continue;
        if (row.parentType == 'event') {
          final parent = await (appDb.select(
            appDb.events,
          )..where((t) => t.id.equals(row.parentId))).getSingleOrNull();
          if (parent == null ||
              parent.deletedAt != null ||
              parent.syncId == null) {
            continue;
          }
        } else if (row.parentType == 'todo') {
          final parent = await (appDb.select(
            appDb.todos,
          )..where((t) => t.id.equals(row.parentId))).getSingleOrNull();
          if (parent == null ||
              parent.deletedAt != null ||
              parent.syncId == null) {
            continue;
          }
        } else {
          continue;
        }
        await SyncOutbox.enqueueUpsert(appDb, RecordType.attachment, row.id);
      }
    });
  }

  Future<_Projection> _project(srv.AppDatabase serverDb) async {
    final companions = <srv.RecordsCompanion>[];
    final before = <String, _Snapshot>{};
    var seq = 0;
    final now = DateTime.now().toUtc();

    void add(
      String id,
      RecordType type,
      Map<String, Object?> payload, {
      required int storedRev,
      DateTime? serverTs,
    }) {
      seq += 1;
      final local = _revs()[id];
      final rev = local != null && local > storedRev ? local : storedRev;
      final payloadJson = jsonEncode(payload);
      companions.add(
        srv.RecordsCompanion.insert(
          userId: localUserId,
          id: id,
          type: type.wireName,
          payloadJson: payloadJson,
          rev: rev,
          deleted: false,
          serverTs: (serverTs ?? now).toUtc(),
          seq: Value(seq),
          lastOpId: Value('local-seed-$seq'),
        ),
      );
      before[id] = _Snapshot(
        type: type,
        rev: rev,
        storedRev: storedRev,
        payloadJson: payloadJson,
      );
    }

    for (final spaceRow in await appDb.select(appDb.spaces).get()) {
      final syncId = spaceRow.syncId;
      if (syncId == null || syncId.isEmpty) continue;
      if (isBuiltInSpaceSlug(spaceRow.slug)) continue;
      if (spaceRow.deletedAt != null) continue;
      add(
        syncId,
        RecordType.space,
        spaceToPayload(spaceRow),
        storedRev: spaceRow.serverRev,
        serverTs: spaceRow.updatedAt,
      );
    }

    final calendars = await appDb.select(appDb.calendars).get();
    final calendarSyncIds = <int, String>{};
    for (final calendar in calendars) {
      final syncId = calendar.syncId;
      if (syncId == null || syncId.isEmpty) continue;
      calendarSyncIds[calendar.id] = syncId;
      add(
        syncId,
        RecordType.calendar,
        calendarToPayload(calendar),
        storedRev: calendar.serverRev,
        serverTs: calendar.lastSyncedAt,
      );
    }

    final events = await appDb.select(appDb.events).get();
    final eventSyncIds = <int, String>{};
    for (final event in events) {
      final syncId = event.syncId;
      if (syncId == null || syncId.isEmpty) continue;
      eventSyncIds[event.id] = syncId;
      add(
        syncId,
        RecordType.event,
        await eventToPayload(appDb, event),
        storedRev: event.serverRev,
        serverTs: event.updatedAt,
      );
    }

    final todos = await appDb.select(appDb.todos).get();
    final todoSyncIds = <int, String>{};
    for (final todo in todos) {
      final syncId = todo.syncId;
      if (syncId == null || syncId.isEmpty) continue;
      todoSyncIds[todo.id] = syncId;
      add(
        syncId,
        RecordType.todo,
        await todoToPayload(appDb, todo),
        storedRev: todo.serverRev,
        serverTs: todo.updatedAt,
      );
    }

    for (final state in await appDb.select(appDb.taskInstanceStates).get()) {
      add(
        state.syncId,
        RecordType.taskInstanceState,
        taskInstanceStateToPayload(state),
        storedRev: state.serverRev,
        serverTs: state.updatedAt,
      );
    }

    for (final run in await appDb.select(appDb.agentRuns).get()) {
      add(
        run.syncId,
        RecordType.agentRun,
        agentRunToPayload(run),
        storedRev: run.serverRev,
        serverTs: run.updatedAt,
      );
    }

    for (final allocation in await appDb.select(appDb.taskAllocations).get()) {
      final syncId = allocation.syncId;
      if (syncId == null || syncId.isEmpty) continue;
      final todoSyncId =
          allocation.todoSyncId ??
          (allocation.todoId == null
              ? null
              : todoSyncIds[allocation.todoId!]);
      if (todoSyncId == null || todoSyncId.isEmpty) continue;
      final payload = taskAllocationToPayload(allocation)
        ..['todoSyncId'] = todoSyncId;
      add(
        syncId,
        RecordType.taskAllocation,
        payload,
        storedRev: allocation.serverRev,
        serverTs: allocation.updatedAt,
      );
    }

    for (final reminder in await appDb.select(appDb.reminders).get()) {
      final syncId = reminder.syncId;
      if (syncId == null || syncId.isEmpty) continue;
      var parentSyncId = reminder.parentSyncId;
      if (parentSyncId == null || parentSyncId.isEmpty) {
        parentSyncId = reminder.parentType == 'event'
            ? eventSyncIds[reminder.parentId]
            : todoSyncIds[reminder.parentId];
      }
      if (parentSyncId == null || parentSyncId.isEmpty) continue;
      final payload = reminderToPayload(reminder)
        ..['parentSyncId'] = parentSyncId;
      add(
        syncId,
        RecordType.reminder,
        payload,
        storedRev: reminder.serverRev,
        serverTs: now,
      );
    }

    final tags = await appDb.select(appDb.tags).get();
    final tagSyncIds = <int, String>{};
    for (final tag in tags) {
      final syncId = tag.syncId;
      if (syncId == null || syncId.isEmpty) continue;
      tagSyncIds[tag.id] = syncId;
      add(syncId, RecordType.tag, tagToPayload(tag), storedRev: tag.serverRev);
    }

    for (final row in await appDb.select(appDb.eventTags).get()) {
      final parentSyncId = eventSyncIds[row.eventId];
      final tagSyncId = tagSyncIds[row.tagId];
      if (parentSyncId == null || tagSyncId == null) continue;
      final id = 'tagassoc_event_${parentSyncId}_$tagSyncId';
      add(
        id,
        RecordType.tagAssociation,
        tagAssociationToPayload(
          parentType: 'event',
          parentSyncId: parentSyncId,
          tagSyncId: tagSyncId,
        ),
        storedRev: row.serverRev,
      );
    }
    for (final row in await appDb.select(appDb.todoTags).get()) {
      final parentSyncId = todoSyncIds[row.todoId];
      final tagSyncId = tagSyncIds[row.tagId];
      if (parentSyncId == null || tagSyncId == null) continue;
      final id = 'tagassoc_todo_${parentSyncId}_$tagSyncId';
      add(
        id,
        RecordType.tagAssociation,
        tagAssociationToPayload(
          parentType: 'todo',
          parentSyncId: parentSyncId,
          tagSyncId: tagSyncId,
        ),
        storedRev: row.serverRev,
      );
    }

    if (companions.isNotEmpty) {
      await serverDb.batch((batch) {
        batch.insertAll(serverDb.records, companions);
      });
    }
    await serverDb
        .into(serverDb.revisions)
        .insertOnConflictUpdate(
          srv.RevisionsCompanion.insert(userId: localUserId, seq: seq),
        );
    return _Projection(before);
  }

  Future<List<srv.RecordRow>> _changedRecords(
    srv.AppDatabase serverDb,
    _Projection projection,
  ) async {
    final before = projection.before;
    final rows = await serverDb.select(serverDb.records).get();
    final changed = <srv.RecordRow>[];
    for (final row in rows) {
      final previous = before[row.id];
      if (previous == null ||
          previous.rev != row.rev ||
          previous.payloadJson != row.payloadJson ||
          row.deleted) {
        changed.add(row);
      }
    }
    return changed;
  }

  // ---------------------------------------------------------------------------
  // Server records -> app database
  // ---------------------------------------------------------------------------

  Future<void> _applyChanges(
    List<srv.RecordRow> changed,
    _Projection projection,
  ) async {
    changed.sort((a, b) => _applyRank(a.type).compareTo(_applyRank(b.type)));
    await RecordScope.run(appDb, (tx) async {
      // Optimistic CAS check: if another process (e.g. CLI) altered a todo's
      // lease tuple after `_project`, abort before writing any row so two
      // agents can never both win the same claim.
      await _verifyTodoLeaseCas(changed, projection);
      final applier = SyncApplier(appDb);
      final applied = <srv.RecordRow>[];
      final obsoleteSyncIds = <String>{};
      for (final row in changed) {
        final type = _recordTypeFromWire(row.type);
        if (type == null) continue;
        try {
          final payload =
              Map<String, dynamic>.from(jsonDecode(row.payloadJson) as Map);
          final record = SyncRecord(
            id: row.id,
            type: type,
            payload: payload,
            rev: row.rev,
            deleted: row.deleted,
            serverTs: row.serverTs.toUtc(),
          );
          final result = await applier.applyDetailed(record, tx);
          if (result != null) {
            applied.add(row);
            final duplicate = result.duplicate;
            if (duplicate != null &&
                !row.deleted &&
                (type == RecordType.event || type == RecordType.todo)) {
              // S-10: a server record matched a local row through icsUid;
              // fold the duplicate's children onto the canonical identity.
              obsoleteSyncIds.addAll(
                (await completeDuplicateFold(
                  appDb,
                  tx,
                  type: type,
                  fold: duplicate,
                  canonicalSyncId: row.id,
                )).keys,
              );
            }
          }
        } on Object catch (error) {
          debugPrint('local mcp: skip apply ${row.id}: $error');
        }
      }
      for (final row in applied) {
        if (obsoleteSyncIds.contains(row.id)) continue;
        final previous = projection.before[row.id];
        try {
          await _requeueOutbox(row, previous);
        } on Object catch (error) {
          debugPrint('local mcp: requeue failed ${row.id}: $error');
        }
      }
      await _ensureAgentTagForCreatedTodos(changed, projection);
    });
  }

  /// Every task created through MCP belongs to the agent lane. Server-side
  /// `replaceTags` can only tag what the caller asked for; this guarantees
  /// the reserved [agentTagName] tag on new todos in the app database even
  /// when an agent forgets to pass `tags: ['Agent']`.
  Future<void> _ensureAgentTagForCreatedTodos(
    List<srv.RecordRow> changed,
    _Projection projection,
  ) async {
    final createdSyncIds = <String>[
      for (final row in changed)
        if (row.type == RecordType.todo.wireName &&
            !row.deleted &&
            !projection.before.containsKey(row.id))
          row.id,
    ];
    if (createdSyncIds.isEmpty) return;

    var agentTag = await (appDb.select(
      appDb.tags,
    )..where((t) => t.name.equals(agentTagName))).getSingleOrNull();
    if (agentTag == null) {
      final id = await appDb
          .into(appDb.tags)
          .insert(
            TagsCompanion.insert(
              name: agentTagName,
              color: const Value(agentTagColor),
            ),
          );
      await SyncOutbox.enqueueUpsert(appDb, RecordType.tag, id);
      agentTag = await (appDb.select(
        appDb.tags,
      )..where((t) => t.id.equals(id))).getSingle();
    } else if (agentTag.color != agentTagColor) {
      final tagId = agentTag.id;
      await (appDb.update(appDb.tags)..where((t) => t.id.equals(tagId))).write(
        TagsCompanion(color: Value(agentTagColor)),
      );
      await SyncOutbox.enqueueUpsert(appDb, RecordType.tag, tagId);
    }
    final tagId = agentTag.id;

    for (final syncId in createdSyncIds) {
      final todo = await (appDb.select(
        appDb.todos,
      )..where((t) => t.syncId.equals(syncId))).getSingleOrNull();
      if (todo == null || todo.deletedAt != null) continue;
      final link = await (appDb.select(appDb.todoTags)..where(
            (t) => t.todoId.equals(todo.id) & t.tagId.equals(tagId),
          ))
          .getSingleOrNull();
      if (link != null) continue;
      await appDb
          .into(appDb.todoTags)
          .insert(TodoTagsCompanion.insert(todoId: todo.id, tagId: tagId));
      await SyncOutbox.enqueueTagAssociationUpsert(
        appDb,
        parentType: 'todo',
        parentId: todo.id,
        tagId: tagId,
      );
    }
  }

  /// Keeps the app's sync bookkeeping honest after an MCP write: the row's
  /// local `serverRev` returns to the rev that remote servers actually know,
  /// and one pending outbox op carries the MCP change to a future cloud sync.
  Future<void> _requeueOutbox(
    srv.RecordRow row,
    _Snapshot? previous,
  ) async {
    // `serverRev` is the base for the NEXT remote push, so it must return to
    // the rev a remote server acknowledged — never the local MCP rev reported
    // to agents (that lives in [_revs]).
    final prevRev = previous?.storedRev ?? 0;
    final currentRev = _revs()[row.id];
    if (currentRev == null || row.rev > currentRev) {
      _revs()[row.id] = row.rev;
    }
    final type = _recordTypeFromWire(row.type);
    if (type == null) return;

    switch (type) {
      case RecordType.event:
        final local =
            await (appDb.select(appDb.events)
                  ..where((t) => t.syncId.equals(row.id)))
                .getSingleOrNull();
        if (local == null) return;
        await (appDb.update(appDb.events)
              ..where((t) => t.id.equals(local.id)))
            .write(EventsCompanion(serverRev: Value(prevRev)));
        if (local.deletedAt != null) {
          await SyncOutbox.enqueueDelete(appDb, RecordType.event, local.id);
        } else {
          await SyncOutbox.enqueueUpsert(appDb, RecordType.event, local.id);
        }
      case RecordType.todo:
        final local =
            await (appDb.select(appDb.todos)
                  ..where((t) => t.syncId.equals(row.id)))
                .getSingleOrNull();
        if (local == null) return;
        await (appDb.update(appDb.todos)
              ..where((t) => t.id.equals(local.id)))
            .write(TodosCompanion(serverRev: Value(prevRev)));
        if (local.deletedAt != null) {
          await SyncOutbox.enqueueDelete(appDb, RecordType.todo, local.id);
        } else {
          await SyncOutbox.enqueueUpsert(appDb, RecordType.todo, local.id);
        }
      case RecordType.calendar:
        final local =
            await (appDb.select(appDb.calendars)
                  ..where((t) => t.syncId.equals(row.id)))
                .getSingleOrNull();
        if (local == null) {
          if (row.deleted) {
            await SyncOutbox.enqueueDeletes(appDb, [
              OutboxTarget(
                type: RecordType.calendar,
                recordId: row.id,
                baseRev: prevRev,
              ),
            ]);
          }
          return;
        }
        await (appDb.update(appDb.calendars)
              ..where((t) => t.id.equals(local.id)))
            .write(CalendarsCompanion(serverRev: Value(prevRev)));
        await SyncOutbox.enqueueUpsert(appDb, RecordType.calendar, local.id);
      case RecordType.space:
        final local =
            await (appDb.select(appDb.spaces)
                  ..where((t) => t.syncId.equals(row.id)))
                .getSingleOrNull();
        if (local == null) {
          if (row.deleted) {
            await SyncOutbox.enqueueDeletes(appDb, [
              OutboxTarget(
                type: RecordType.space,
                recordId: row.id,
                baseRev: prevRev,
              ),
            ]);
          }
          return;
        }
        await (appDb.update(appDb.spaces)
              ..where((t) => t.id.equals(local.id)))
            .write(SpacesCompanion(serverRev: Value(prevRev)));
        if (local.deletedAt != null) {
          await SyncOutbox.enqueueDelete(appDb, RecordType.space, local.id);
        } else {
          await SyncOutbox.enqueueUpsert(appDb, RecordType.space, local.id);
        }
      case RecordType.taskInstanceState:
        final local =
            await (appDb.select(appDb.taskInstanceStates)
                  ..where((t) => t.syncId.equals(row.id)))
                .getSingleOrNull();
        if (local == null) {
          if (row.deleted) {
            await SyncOutbox.enqueueDeletes(appDb, [
              OutboxTarget(
                type: RecordType.taskInstanceState,
                recordId: row.id,
                baseRev: prevRev,
              ),
            ]);
          }
          return;
        }
        await (appDb.update(appDb.taskInstanceStates)
              ..where((t) => t.id.equals(local.id)))
            .write(TaskInstanceStatesCompanion(serverRev: Value(prevRev)));
        await SyncOutbox.enqueueUpsert(
          appDb,
          RecordType.taskInstanceState,
          local.id,
        );
      case RecordType.taskAllocation:
        final local =
            await (appDb.select(appDb.taskAllocations)
                  ..where((t) => t.syncId.equals(row.id)))
                .getSingleOrNull();
        if (local == null) {
          if (row.deleted) {
            await SyncOutbox.enqueueDeletes(appDb, [
              OutboxTarget(
                type: RecordType.taskAllocation,
                recordId: row.id,
                baseRev: prevRev,
              ),
            ]);
          }
          return;
        }
        await (appDb.update(appDb.taskAllocations)
              ..where((t) => t.id.equals(local.id)))
            .write(TaskAllocationsCompanion(serverRev: Value(prevRev)));
        await SyncOutbox.enqueueUpsert(
          appDb,
          RecordType.taskAllocation,
          local.id,
        );
      case RecordType.reminder:
        final local =
            await (appDb.select(appDb.reminders)
                  ..where((t) => t.syncId.equals(row.id)))
                .getSingleOrNull();
        if (local == null) {
          if (row.deleted) {
            await SyncOutbox.enqueueDeletes(appDb, [
              OutboxTarget(
                type: RecordType.reminder,
                recordId: row.id,
                baseRev: prevRev,
              ),
            ]);
          }
          return;
        }
        await (appDb.update(appDb.reminders)
              ..where((t) => t.id.equals(local.id)))
            .write(RemindersCompanion(serverRev: Value(prevRev)));
        await SyncOutbox.enqueueUpsert(appDb, RecordType.reminder, local.id);
      case RecordType.tag:
        final local =
            await (appDb.select(appDb.tags)
                  ..where((t) => t.syncId.equals(row.id)))
                .getSingleOrNull();
        if (local == null) {
          if (row.deleted) {
            await SyncOutbox.enqueueDeletes(appDb, [
              OutboxTarget(
                type: RecordType.tag,
                recordId: row.id,
                baseRev: prevRev,
              ),
            ]);
          }
          return;
        }
        await (appDb.update(appDb.tags)
              ..where((t) => t.id.equals(local.id)))
            .write(TagsCompanion(serverRev: Value(prevRev)));
        await SyncOutbox.enqueueUpsert(appDb, RecordType.tag, local.id);
      case RecordType.tagAssociation:
        await _requeueTagAssociation(row, prevRev);
      case RecordType.attachment:
        final local =
            await (appDb.select(appDb.attachments)
                  ..where((t) => t.syncId.equals(row.id)))
                .getSingleOrNull();
        if (local == null) {
          if (row.deleted) {
            await SyncOutbox.enqueueDeletes(appDb, [
              OutboxTarget(
                type: RecordType.attachment,
                recordId: row.id,
                baseRev: prevRev,
              ),
            ]);
          }
          return;
        }
        await (appDb.update(appDb.attachments)
              ..where((t) => t.id.equals(local.id)))
            .write(AttachmentsCompanion(serverRev: Value(prevRev)));
        await SyncOutbox.enqueueUpsert(appDb, RecordType.attachment, local.id);
      case RecordType.agentRun:
        final local =
            await (appDb.select(appDb.agentRuns)
                  ..where((t) => t.syncId.equals(row.id)))
                .getSingleOrNull();
        if (local == null) {
          if (row.deleted) {
            await SyncOutbox.enqueueDeletes(appDb, [
              OutboxTarget(
                type: RecordType.agentRun,
                recordId: row.id,
                baseRev: prevRev,
              ),
            ]);
          }
          return;
        }
        await (appDb.update(appDb.agentRuns)
              ..where((t) => t.id.equals(local.id)))
            .write(AgentRunsCompanion(serverRev: Value(prevRev)));
        await SyncOutbox.enqueueUpsert(appDb, RecordType.agentRun, local.id);
    }
  }

  Future<void> _verifyTodoLeaseCas(
    List<srv.RecordRow> changed,
    _Projection projection,
  ) async {
    for (final row in changed) {
      if (row.type != RecordType.todo.wireName || row.deleted) continue;
      final previous = projection.before[row.id];
      if (previous == null) continue;
      final prevMap = jsonDecode(previous.payloadJson) as Map<String, dynamic>;
      final nextMap = jsonDecode(row.payloadJson) as Map<String, dynamic>;
      if (!_leaseStateDiffers(prevMap, nextMap)) continue;
      final live = await (appDb.select(
        appDb.todos,
      )..where((t) => t.syncId.equals(row.id))).getSingleOrNull();
      if (live == null) {
        throw _ClaimCasConflictException(
          'Task was removed before the claim update could be applied.',
          <String, Object?>{'task_id': row.id},
        );
      }
      final prevToken = normalizeClaimTokenRead(prevMap['claimToken']);
      final prevAgent = normalizeAgentNameRead(prevMap['claimedByAgent']);
      final prevExpiresAt = _epochSeconds(parseIso(prevMap['claimExpiresAt']));
      final liveToken = normalizeClaimTokenRead(live.claimToken);
      final liveAgent = normalizeAgentNameRead(live.claimedByAgent);
      final liveExpiresAt = _epochSeconds(live.claimExpiresAt);
      if (liveToken != prevToken ||
          liveAgent != prevAgent ||
          liveExpiresAt != prevExpiresAt) {
        throw _ClaimCasConflictException(
          'Task lease changed concurrently; retry claim_next_task.',
          <String, Object?>{
            'task_id': row.id,
            'claimed_by_agent': liveAgent,
            'claimed_by_model': normalizeModelIdRead(live.claimedByModel),
            'claim_expires_at': isoOf(live.claimExpiresAt),
          },
        );
      }
    }
  }

  static int? _epochSeconds(DateTime? dt) =>
      dt == null ? null : dt.toUtc().millisecondsSinceEpoch ~/ 1000;

  static bool _leaseStateDiffers(
    Map<String, dynamic> prev,
    Map<String, dynamic> next,
  ) {
    if (normalizeClaimTokenRead(prev['claimToken']) !=
        normalizeClaimTokenRead(next['claimToken'])) {
      return true;
    }
    if (normalizeAgentNameRead(prev['claimedByAgent']) !=
        normalizeAgentNameRead(next['claimedByAgent'])) {
      return true;
    }
    if (normalizeModelIdRead(prev['claimedByModel']) !=
        normalizeModelIdRead(next['claimedByModel'])) {
      return true;
    }
    if (_epochSeconds(parseIso(prev['claimedAt'])) !=
        _epochSeconds(parseIso(next['claimedAt']))) {
      return true;
    }
    if (_epochSeconds(parseIso(prev['claimExpiresAt'])) !=
        _epochSeconds(parseIso(next['claimExpiresAt']))) {
      return true;
    }
    return false;
  }

  Future<void> _requeueTagAssociation(srv.RecordRow row, int prevRev) async {
    final payload = jsonDecode(row.payloadJson) as Map<String, dynamic>;
    final parentType = payload['parentType'] as String? ?? '';
    final parentSyncId = payload['parentSyncId'] as String? ?? '';
    final tagSyncId = payload['tagSyncId'] as String? ?? '';
    final tag = await (appDb.select(
      appDb.tags,
    )..where((t) => t.syncId.equals(tagSyncId))).getSingleOrNull();
    final int? eventId;
    final int? todoId;
    if (parentType == 'event') {
      eventId = (await (appDb.select(
        appDb.events,
      )..where((e) => e.syncId.equals(parentSyncId))).getSingleOrNull())?.id;
      todoId = null;
    } else {
      eventId = null;
      todoId = (await (appDb.select(
        appDb.todos,
      )..where((t) => t.syncId.equals(parentSyncId))).getSingleOrNull())?.id;
    }
    final parentId = eventId ?? todoId;
    if (tag == null || parentId == null) {
      if (row.deleted) {
        await SyncOutbox.enqueueDeletes(appDb, [
          OutboxTarget(
            type: RecordType.tagAssociation,
            recordId: row.id,
            baseRev: prevRev,
          ),
        ]);
      }
      return;
    }

    if (parentType == 'event') {
      final link =
          await (appDb.select(appDb.eventTags)..where(
                (t) => t.eventId.equals(parentId) & t.tagId.equals(tag.id),
              ))
              .getSingleOrNull();
      if (link == null) {
        await SyncOutbox.enqueueDeletes(appDb, [
          OutboxTarget(
            type: RecordType.tagAssociation,
            recordId: row.id,
            baseRev: prevRev,
          ),
        ]);
        return;
      }
      await (appDb.update(appDb.eventTags)
            ..where(
              (t) => t.eventId.equals(parentId) & t.tagId.equals(tag.id),
            ))
          .write(EventTagsCompanion(serverRev: Value(prevRev)));
      await SyncOutbox.enqueueTagAssociationUpsert(
        appDb,
        parentType: 'event',
        parentId: parentId,
        tagId: tag.id,
      );
    } else {
      final link =
          await (appDb.select(appDb.todoTags)..where(
                (t) => t.todoId.equals(parentId) & t.tagId.equals(tag.id),
              ))
              .getSingleOrNull();
      if (link == null) {
        await SyncOutbox.enqueueDeletes(appDb, [
          OutboxTarget(
            type: RecordType.tagAssociation,
            recordId: row.id,
            baseRev: prevRev,
          ),
        ]);
        return;
      }
      await (appDb.update(appDb.todoTags)
            ..where((t) => t.todoId.equals(parentId) & t.tagId.equals(tag.id)))
          .write(TodoTagsCompanion(serverRev: Value(prevRev)));
      await SyncOutbox.enqueueTagAssociationUpsert(
        appDb,
        parentType: 'todo',
        parentId: parentId,
        tagId: tag.id,
      );
    }
  }

  int _applyRank(String wireType) => switch (wireType) {
    'space' => 0,
    'calendar' => 0,
    'tag' => 1,
    'event' => 2,
    'todo' => 3,
    'agent_run' => 4,
    'task_instance_state' => 4,
    'task_allocation' => 5,
    'reminder' => 6,
    'attachment' => 7,
    'tag_association' => 8,
    _ => 9,
  };

  RecordType? _recordTypeFromWire(String value) => switch (value) {
    'event' => RecordType.event,
    'todo' => RecordType.todo,
    'task_allocation' => RecordType.taskAllocation,
    'task_instance_state' => RecordType.taskInstanceState,
    'agent_run' => RecordType.agentRun,
    'reminder' => RecordType.reminder,
    'tag' => RecordType.tag,
    'tag_association' => RecordType.tagAssociation,
    'attachment' => RecordType.attachment,
    'calendar' => RecordType.calendar,
    'space' => RecordType.space,
    _ => null,
  };
}

class LocalMcpHttpResponse {
  const LocalMcpHttpResponse(this.statusCode, this.body);

  final int statusCode;
  final String body;
}

class _Projection {
  const _Projection(this.before);

  final Map<String, _Snapshot> before;
}

class _Snapshot {
  const _Snapshot({
    required this.type,
    required this.rev,
    required this.storedRev,
    required this.payloadJson,
  });

  final RecordType type;

  /// Rev projected into the in-memory server (local MCP rev overlay applied).
  final int rev;

  /// Rev stored on the local row (a remote server's last acknowledged rev).
  final int storedRev;
  final String payloadJson;
}

class _ClaimCasConflictException implements Exception {
  const _ClaimCasConflictException(this.message, this.details);

  final String message;
  final Map<String, Object?> details;
}
