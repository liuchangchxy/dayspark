import 'dart:convert';

import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/mcp/local_mcp_shuttle.dart';
import 'package:dayspark_contracts/dayspark_contracts.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase db;
  late LocalMcpShuttle shuttle;
  var nextId = 1;

  Future<Map<String, dynamic>> rpc(
    String method, [
    Map<String, Object?>? params,
  ]) async {
    final id = nextId++;
    final response = await shuttle.handleJsonRpc(
      jsonEncode(<String, Object?>{
        'jsonrpc': '2.0',
        'id': id,
        'method': method,
        if (params != null) 'params': params,
      }),
    );
    expect(response.statusCode, 200, reason: response.body);
    final decoded = jsonDecode(response.body) as Map<String, dynamic>;
    expect(decoded['error'], isNull, reason: response.body);
    return decoded;
  }

  String responseText(Map<String, dynamic> result) {
    final content = result['content'] as List;
    return (content.first as Map<String, dynamic>)['text'] as String;
  }

  Future<Map<String, dynamic>> callTool(
    String name,
    Map<String, Object?> args, {
    String? space,
  }) async {
    final id = nextId++;
    final response = await shuttle.handleJsonRpc(
      jsonEncode(<String, Object?>{
        'jsonrpc': '2.0',
        'id': id,
        'method': 'tools/call',
        'params': <String, Object?>{'name': name, 'arguments': args},
      }),
      space: space,
    );
    expect(response.statusCode, 200, reason: response.body);
    final decoded = jsonDecode(response.body) as Map<String, dynamic>;
    expect(decoded['error'], isNull, reason: response.body);
    final result = decoded['result'] as Map<String, dynamic>;
    if (result['isError'] == true) return result;
    return jsonDecode(responseText(result)) as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> callToolError(
    String name,
    Map<String, Object?> args, {
    String? space,
  }) async {
    final result = await callTool(name, args, space: space);
    expect(result['isError'], isTrue, reason: responseText(result));
    return jsonDecode(responseText(result)) as Map<String, dynamic>;
  }

  setUp(() async {
    nextId = 1;
    db = AppDatabase.forTesting(NativeDatabase.memory());
    shuttle = LocalMcpShuttle(db);
  });

  tearDown(() async {
    await db.close();
  });

  test('initialize and tools/list expose the full server tool surface',
      () async {
    final init = await rpc('initialize', <String, Object?>{
      'protocolVersion': '2025-03-26',
    });
    expect(init['result']['serverInfo']['name'], 'dayspark');
    final instructions = init['result']['instructions'] as String;
    expect(instructions, contains('claim_next_task'));
    expect(instructions, contains('human_required'));
    expect(instructions, contains('autonomous'));

    final list = await rpc('tools/list');
    final tools = (list['result']['tools'] as List)
        .map((tool) => (tool as Map<String, dynamic>)['name'])
        .toSet();
    expect(tools, hasLength(26));
    expect(
      tools,
      containsAll(<String>[
        'create_task',
        'update_task',
        'complete_task',
        'trash_task',
        'create_event',
        'schedule_task',
        'list_tasks',
        'search',
      ]),
    );
  });

  test('MCP sees an existing app task and writes back to the same database',
      () async {
    final calendar = await (db.select(db.calendars)).getSingle();
    await db
        .into(db.todos)
        .insert(
          TodosCompanion.insert(
            calendarId: calendar.id,
            summary: 'Existing app task',
          ),
        );

    final before = await callTool('list_tasks', <String, Object?>{});
    final beforeTasks = before['tasks'] as List;
    expect(beforeTasks, hasLength(1));
    expect((beforeTasks.first as Map)['title'], 'Existing app task');

    final futureReminder = DateTime.now().toUtc().add(const Duration(days: 1));
    final created = await callTool('create_task', <String, Object?>{
      'title': 'Buy milk',
      'due': '2026-12-25T10:00:00Z',
      'tags': <String>['shopping'],
      'reminder': futureReminder.toIso8601String(),
    });
    final taskId = (created['task'] as Map)['task_id'] as String;
    expect(taskId, isNotEmpty);

    final todos = await db.select(db.todos).get();
    expect(todos, hasLength(2));
    final milk = todos.singleWhere((todo) => todo.summary == 'Buy milk');
    expect(milk.syncId, taskId);
    expect(milk.serverRev, 0);
    expect(milk.dueDate?.toUtc(), DateTime.utc(2026, 12, 25, 10));

    final tags = await db.select(db.tags).get();
    expect(tags.map((tag) => tag.name), containsAll(<String>['shopping', 'Agent']));
    final agentTag = tags.singleWhere((tag) => isAgentTagName(tag.name));
    expect(agentTag.color, agentTagColor);
    final links = await db.select(db.todoTags).get();
    expect(
      links.where((link) => link.todoId == milk.id),
      hasLength(2),
    );
    expect(
      links.any((link) => link.todoId == milk.id && link.tagId == agentTag.id),
      isTrue,
    );
    final reminders = await db.select(db.reminders).get();
    expect(reminders.single.parentId, milk.id);
    expect(reminders.single.parentType, 'todo');

    final outbox = await db.select(db.syncOutbox).get();
    expect(
      outbox.any(
        (op) => op.recordId == taskId && op.op == OpType.upsert.name,
      ),
      isTrue,
    );

    // The new task is immediately listable through MCP as well.
    final after = await callTool('list_tasks', <String, Object?>{});
    expect(
      (after['tasks'] as List).map((task) => (task as Map)['title']),
      contains('Buy milk'),
    );
  });

  test('parent_id creates a real subtask and both carry the Agent tag',
      () async {
    final parent = await callTool('create_task', <String, Object?>{
      'title': 'Ship feature',
      'tags': <String>['work'],
    });
    final parentTask = parent['task'] as Map;
    final parentId = parentTask['task_id'] as String;
    expect(parentTask['tags'], ['work', agentTagName]);

    final child = await callTool('create_task', <String, Object?>{
      'title': 'Write tests',
      'parent_id': parentId,
    });
    final childId = (child['task'] as Map)['task_id'] as String;
    expect((child['task'] as Map)['parent_id'], parentId);

    final rows = await db.select(db.todos).get();
    final parentRow = rows.singleWhere((todo) => todo.syncId == parentId);
    final childRow = rows.singleWhere((todo) => todo.syncId == childId);
    expect(childRow.parentId, parentRow.id);

    final agentTag = (await db.select(db.tags).get())
        .singleWhere((tag) => isAgentTagName(tag.name));
    expect(agentTag.color, agentTagColor);
    final linkedTodoIds = (await db.select(db.todoTags).get())
        .where((link) => link.tagId == agentTag.id)
        .map((link) => link.todoId)
        .toSet();
    expect(linkedTodoIds, containsAll(<int>[parentRow.id, childRow.id]));

    final grandchild = await callTool('create_task', <String, Object?>{
      'title': 'Check specs',
      'parent_id': childId,
    });
    final grandchildId = (grandchild['task'] as Map)['task_id'] as String;
    expect((grandchild['task'] as Map)['parent_id'], childId);

    final selfError = await callToolError('update_task', <String, Object?>{
      'task_id': parentId,
      'parent_id': parentId,
    });
    expect(selfError['code'], 'TASK_CYCLE');
    expect(selfError['hint'], contains('acyclic'));

    final descendantError = await callToolError(
      'update_task',
      <String, Object?>{
        'task_id': parentId,
        'parent_id': grandchildId,
      },
    );
    expect(descendantError['code'], 'TASK_CYCLE');
    expect(descendantError['hint'], contains('descendants'));

    final unchanged = await callTool('get_task', <String, Object?>{
      'task_id': parentId,
    });
    expect((unchanged['task'] as Map)['parent_id'], isNull);

    final sibling = await callTool('create_task', <String, Object?>{
      'title': 'Review docs',
    });
    final siblingId = (sibling['task'] as Map)['task_id'] as String;
    final moved = await callTool('update_task', <String, Object?>{
      'task_id': childId,
      'parent_id': siblingId,
    });
    expect((moved['task'] as Map)['parent_id'], siblingId);
  });

  test(
    'update_task parent_id: null clears the parent on the app row and the '
    'read-back rev advances',
    () async {
      final parent = await callTool('create_task', <String, Object?>{
        'title': 'Parent container',
      });
      final parentId = (parent['task'] as Map)['task_id'] as String;
      final child = await callTool('create_task', <String, Object?>{
        'title': 'Nested child',
        'parent_id': parentId,
      });
      final childTask = child['task'] as Map;
      final childId = childTask['task_id'] as String;
      expect(childTask['parent_id'], parentId);
      final parentRow = (await db.select(db.todos).get())
          .singleWhere((todo) => todo.syncId == parentId);

      final cleared = await callTool('update_task', <String, Object?>{
        'task_id': childId,
        'parent_id': null,
      });
      expect((cleared['task'] as Map)['parent_id'], isNull);

      // Read back through MCP: the cleared parent and advanced rev persisted.
      final fetched = await callTool('get_task', <String, Object?>{
        'task_id': childId,
      });
      final fetchedTask = fetched['task'] as Map;
      expect(fetchedTask['parent_id'], isNull);
      expect(fetchedTask['rev'], greaterThanOrEqualTo(1));

      final listed = await callTool('list_tasks', <String, Object?>{});
      final listedTask = (listed['tasks'] as List)
          .cast<Map<String, dynamic>>()
          .singleWhere((task) => task['task_id'] == childId);
      expect(listedTask['parent_id'], isNull);

      // The app row keeps the local parent cleared and the remote baseRev at
      // the last server-acknowledged rev (0 here), while the local MCP rev
      // overlay carries the incremented revision.
      final childRow = (await db.select(db.todos).get())
          .singleWhere((todo) => todo.syncId == childId);
      expect(childRow.parentId, isNull);
      expect(childRow.serverRev, 0);
      expect(parentRow.id, isPositive);
      expect(fetchedTask['rev'], greaterThan((childTask['rev'] as int? ?? 0)));

      // expected_rev matches the rev get_task reports.
      final stale = await callToolError('update_task', <String, Object?>{
        'task_id': childId,
        'title': 'should conflict',
        'expected_rev': 0,
      });
      expect(stale['code'], 'WRITE_CONFLICT');
    },
  );

  test('spaces scope tasks, keep shared visible, and record provenance',
      () async {
    await db.into(db.spaces).insert(
          SpacesCompanion.insert(slug: 'proj-a', name: 'Project A'),
        );
    await db.into(db.spaces).insert(
          SpacesCompanion.insert(slug: 'proj-b', name: 'Project B'),
        );

    final taskA = await callTool(
      'create_task',
      <String, Object?>{'title': 'Project A task'},
      space: 'proj-a',
    );
    final taskB = await callTool(
      'create_task',
      <String, Object?>{'title': 'Project B task'},
      space: 'proj-b',
    );
    final sharedTask = await callTool(
      'create_task',
      <String, Object?>{'title': 'Shared task'},
      space: 'shared',
    );
    final personalTask = await callTool(
      'create_task',
      <String, Object?>{'title': 'Personal task'},
    );
    final mapA = taskA['task'] as Map;
    final mapB = taskB['task'] as Map;
    final idA = mapA['task_id'] as String;
    final idB = mapB['task_id'] as String;
    expect(mapA['space'], 'proj-a');
    expect(mapA['created_by'], 'agent');
    expect(mapA['last_modified_by'], 'agent');
    expect(mapA['tags'], [agentTagName]);
    expect(mapB['space'], 'proj-b');
    expect((sharedTask['task'] as Map)['space'], 'shared');
    expect((personalTask['task'] as Map)['space'], 'personal');

    final listA = await callTool(
      'list_tasks',
      <String, Object?>{'status': 'any'},
      space: 'proj-a',
    );
    expect(listA['session_space'], 'proj-a');
    final titlesA = (listA['tasks'] as List)
        .map((task) => (task as Map)['title'])
        .toSet();
    expect(titlesA, {'Project A task', 'Shared task'});

    final personalList = await callTool(
      'list_tasks',
      <String, Object?>{'status': 'any'},
    );
    expect(
      (personalList['tasks'] as List)
          .map((task) => (task as Map)['title'])
          .toSet(),
      {'Personal task', 'Shared task'},
    );

    final crossUpdate = await callToolError(
      'update_task',
      <String, Object?>{'task_id': idB, 'title': 'Hijacked'},
      space: 'proj-a',
    );
    expect(crossUpdate['code'], 'SPACE_SCOPE');
    final explicitUpdate = await callTool(
      'update_task',
      <String, Object?>{
        'task_id': idB,
        'space': 'proj-b',
        'title': 'Project B renamed',
      },
      space: 'proj-a',
    );
    expect((explicitUpdate['task'] as Map)['title'], 'Project B renamed');
    expect((explicitUpdate['task'] as Map)['last_modified_by'], 'agent');

    final crossComplete = await callToolError(
      'complete_task',
      <String, Object?>{'task_id': idB},
      space: 'proj-a',
    );
    expect(crossComplete['code'], 'SPACE_SCOPE');
    final explicitComplete = await callTool(
      'complete_task',
      <String, Object?>{'task_id': idB, 'space': 'proj-b'},
      space: 'proj-a',
    );
    expect((explicitComplete['task'] as Map)['space'], 'proj-b');

    final ownChild = await callTool(
      'create_task',
      <String, Object?>{'title': 'Project A subtask', 'parent_id': idA},
      space: 'proj-a',
    );
    expect((ownChild['task'] as Map)['space'], 'proj-a');
    expect((ownChild['task'] as Map)['tags'], [agentTagName]);
    final crossParent = await callToolError(
      'create_task',
      <String, Object?>{'title': 'Wrong parent', 'parent_id': idB},
      space: 'proj-a',
    );
    expect(crossParent['code'], 'SPACE_SCOPE');

    final rows = await db.select(db.todos).get();
    final rowA = rows.singleWhere((todo) => todo.syncId == idA);
    final rowB = rows.singleWhere((todo) => todo.syncId == idB);
    final rowShared = rows.singleWhere(
      (todo) => todo.summary == 'Shared task',
    );
    final rowPersonal = rows.singleWhere(
      (todo) => todo.summary == 'Personal task',
    );
    expect(rowA.spaceId, 'proj-a');
    expect(rowB.spaceId, 'proj-b');
    expect(rowShared.spaceId, 'shared');
    expect(rowPersonal.spaceId, 'personal');
    expect(rowA.createdBy, 'agent');
    expect(rowA.lastModifiedBy, 'agent');

    final tags = await db.select(db.tags).get();
    expect(
      tags.where((tag) => tag.name.startsWith('project:')),
      isEmpty,
    );

    final spaces = await db.select(db.spaces).get();
    final projA = spaces.singleWhere((space) => space.slug == 'proj-a');
    expect(projA.syncId, isNotNull);
    expect(projA.syncId, isNotEmpty);

    final listed = await callTool(
      'list_spaces',
      <String, Object?>{},
      space: 'proj-a',
    );
    final slugs = (listed['spaces'] as List)
        .map((space) => (space as Map)['slug'])
        .toSet();
    expect(slugs, containsAll(['personal', 'shared', 'proj-a', 'proj-b']));
    expect(listed['session_space'], 'proj-a');
  });

  test('complete, reopen, update and trash round-trip onto app rows', () async {
    final created = await callTool('create_task', <String, Object?>{
      'title': 'Write report',
      'due': '2026-12-26T08:00:00Z',
    });
    final taskId = (created['task'] as Map)['task_id'] as String;

    await callTool('complete_task', <String, Object?>{'task_id': taskId});
    var todo = await (db.select(
      db.todos,
    )..where((t) => t.syncId.equals(taskId))).getSingle();
    expect(todo.status, 'COMPLETED');
    expect(todo.completedAt, isNotNull);

    await callTool('reopen_task', <String, Object?>{'task_id': taskId});
    todo = await (db.select(
      db.todos,
    )..where((t) => t.syncId.equals(taskId))).getSingle();
    expect(todo.status, 'NEEDS-ACTION');
    expect(todo.completedAt, isNull);

    await callTool('update_task', <String, Object?>{
      'task_id': taskId,
      'title': 'Write final report',
      'priority': 3,
    });
    todo = await (db.select(
      db.todos,
    )..where((t) => t.syncId.equals(taskId))).getSingle();
    expect(todo.summary, 'Write final report');
    expect(todo.priority, 3);

    await callTool('trash_task', <String, Object?>{'task_id': taskId});
    todo = await (db.select(
      db.todos,
    )..where((t) => t.syncId.equals(taskId))).getSingle();
    expect(todo.deletedAt, isNotNull);
  });

  test('events and task allocations are applied to app rows', () async {
    final created = await callTool('create_event', <String, Object?>{
      'title': 'Design review',
      'start': '2026-12-25T14:00:00Z',
      'end': '2026-12-25T15:00:00Z',
      'location': 'Room 3',
      'tags': <String>['work'],
    });
    final eventId = (created['event'] as Map)['event_id'] as String;
    final event = await (db.select(
      db.events,
    )..where((e) => e.syncId.equals(eventId))).getSingle();
    expect(event.summary, 'Design review');
    expect(event.location, 'Room 3');
    expect(event.startDt.toUtc(), DateTime.utc(2026, 12, 25, 14));

    final task = await callTool('create_task', <String, Object?>{
      'title': 'Prepare slides',
    });
    final taskId = (task['task'] as Map)['task_id'] as String;
    final scheduled = await callTool('schedule_task', <String, Object?>{
      'task_id': taskId,
      'start': '2026-12-25T09:00:00Z',
      'end': '2026-12-25T10:00:00Z',
    });
    final allocationId = (scheduled['allocation'] as Map)['allocation_id'] as String;
    final allocation = await (db.select(
      db.taskAllocations,
    )..where((a) => a.syncId.equals(allocationId))).getSingle();
    expect(allocation.todoId, isNotNull);
    expect(allocation.state, 'active');
    expect(allocation.startAt.toUtc(), DateTime.utc(2026, 12, 25, 9));

    await callTool('cancel_task_allocation', <String, Object?>{
      'allocation_id': allocationId,
    });
    final cancelled = await (db.select(
      db.taskAllocations,
    )..where((a) => a.syncId.equals(allocationId))).getSingle();
    expect(cancelled.state, 'cancelledByUser');
  });

  test('resources/read today snapshot reflects the app database', () async {
    await callTool('create_task', <String, Object?>{
      'title': 'Today task',
      'due': '${DateTime.now().toUtc().toIso8601String().substring(0, 10)}T12:00:00Z',
    });
    final decoded = await rpc('resources/read', <String, Object?>{
      'uri': 'dayspark://today',
    });
    final contents = decoded['result']['contents'] as List;
    final text = (contents.first as Map)['text'] as String;
    expect(text, contains('Today task'));
  });

  test('ai autonomy round-trips through the shuttle and claim_next_task',
      () async {
    final created = await callTool('create_task', <String, Object?>{
      'title': 'Fix export overflow',
      'ai_autonomy': 'autonomous',
      'ai_autonomy_reason': 'Code and tests run locally',
    });
    final taskId = (created['task'] as Map)['task_id'] as String;

    final fetched = await callTool('get_task', <String, Object?>{
      'task_id': taskId,
    });
    final fetchedTask = fetched['task'] as Map;
    expect(fetchedTask['ai_autonomy'], 'autonomous');
    expect(fetchedTask['ai_autonomy_reason'], 'Code and tests run locally');

    final listed = await callTool('list_tasks', <String, Object?>{});
    final listedTask = (listed['tasks'] as List)
        .cast<Map<String, dynamic>>()
        .singleWhere((task) => task['task_id'] == taskId);
    expect(listedTask['ai_autonomy'], 'autonomous');
    expect(listedTask['ai_autonomy_reason'], 'Code and tests run locally');

    final claimed = await callTool('claim_next_task', <String, Object?>{});
    expect((claimed['task'] as Map)['task_id'], taskId);
    expect((claimed['task'] as Map)['ai_autonomy'], 'autonomous');
    expect(claimed['session_space'], 'personal');
    expect(claimed['skipped'], isEmpty);

    final outboxBefore = (await db.select(db.syncOutbox).get())
        .map((op) => op.opId)
        .toList();
    final again = await callTool('claim_next_task', <String, Object?>{});
    expect((again['task'] as Map)['task_id'], taskId);
    final outboxAfter = (await db.select(db.syncOutbox).get())
        .map((op) => op.opId)
        .toList();
    expect(outboxAfter, outboxBefore, reason: 'claim_next_task is read-only');

    // The app row carries the judgement, and the outbox payload syncs it.
    final todo = await (db.select(
      db.todos,
    )..where((t) => t.syncId.equals(taskId))).getSingle();
    expect(todo.aiAutonomy, 'autonomous');
    expect(todo.aiAutonomyReason, 'Code and tests run locally');
    final todoOps = (await db.select(db.syncOutbox).get()).where(
      (op) => op.recordId == taskId && op.op == OpType.upsert.name,
    );
    expect(todoOps, isNotEmpty);
    final payload =
        jsonDecode(todoOps.last.payloadJson!) as Map<String, dynamic>;
    expect(payload['aiAutonomy'], 'autonomous');
    expect(payload['aiAutonomyReason'], 'Code and tests run locally');

    // A human-required task is listed in skipped with its reason.
    final human = await callTool('create_task', <String, Object?>{
      'title': 'Check on phone',
      'ai_autonomy': 'human_required',
      'ai_autonomy_reason': 'Needs a real device',
    });
    final humanId = (human['task'] as Map)['task_id'] as String;
    final next = await callTool('claim_next_task', <String, Object?>{});
    expect((next['task'] as Map)['task_id'], taskId);
    final skipped = (next['skipped'] as List).cast<Map<String, dynamic>>();
    expect(skipped, hasLength(1));
    expect(skipped.single['task_id'], humanId);
    expect(skipped.single['title'], 'Check on phone');
    expect(skipped.single['reason'], 'Needs a real device');

    // Clearing the judgement clears the reason on the app row too.
    final cleared = await callTool('update_task', <String, Object?>{
      'task_id': taskId,
      'ai_autonomy': null,
    });
    expect((cleared['task'] as Map)['ai_autonomy'], isNull);
    expect((cleared['task'] as Map)['ai_autonomy_reason'], isNull);
    final clearedTodo = await (db.select(
      db.todos,
    )..where((t) => t.syncId.equals(taskId))).getSingle();
    expect(clearedTodo.aiAutonomy, isNull);
    expect(clearedTodo.aiAutonomyReason, isNull);
  });

  test(
      'claim_next_task returns an autonomous subtask while its parent is '
      'still open; the parent is only listed in skipped', () async {
    final parent = await callTool('create_task', <String, Object?>{
      'title': 'Decide sync direction',
      'ai_autonomy': 'human_required',
      'ai_autonomy_reason': 'Product decision',
    });
    final parentId = (parent['task'] as Map)['task_id'] as String;
    final child = await callTool('create_task', <String, Object?>{
      'title': 'Implement WebDAV provider',
      'parent_id': parentId,
      'ai_autonomy': 'autonomous',
      'ai_autonomy_reason': 'Can be built locally',
    });
    final childId = (child['task'] as Map)['task_id'] as String;

    final first = await callTool('claim_next_task', <String, Object?>{});
    expect((first['task'] as Map)['task_id'], childId);
    final skipped = (first['skipped'] as List).cast<Map<String, dynamic>>();
    expect(skipped.map((s) => s['task_id']), [parentId]);
    expect(first.containsKey('blocked'), isFalse);
  });

  test('rejects past one-shot reminder with invalid_params and zero writes',
      () async {
    final past = DateTime.now().toUtc().subtract(const Duration(hours: 1));
    final response = await LocalMcpShuttle(db).handleJsonRpc(
      jsonEncode(<String, Object?>{
        'jsonrpc': '2.0',
        'id': 99,
        'method': 'tools/call',
        'params': <String, Object?>{
          'name': 'create_task',
          'arguments': <String, Object?>{
            'title': 'Past reminder shuttle',
            'reminder': past.toIso8601String(),
          },
        },
      }),
    );
    expect(response.statusCode, 200);
    final body = jsonDecode(response.body) as Map<String, dynamic>;
    final result = body['result'] as Map<String, dynamic>;
    expect(result['isError'], isTrue);
    final payload =
        jsonDecode((result['content'] as List).first['text'] as String)
            as Map<String, dynamic>;
    expect(payload['code'], 'invalid_params');
    expect(payload['message'], contains('reminder'));
    expect(await db.select(db.todos).get(), isEmpty);
    expect(await db.select(db.reminders).get(), isEmpty);
  });

  test('projects leased todos and agent_runs without leaking errors', () async {
    final calendar = await db.select(db.calendars).getSingle();
    final now = DateTime.utc(2027, 1, 2, 12, 0);
    final expires = now.add(const Duration(minutes: 15));
    final todoId = await db
        .into(db.todos)
        .insert(
          TodosCompanion.insert(
            calendarId: calendar.id,
            summary: 'Leased via shuttle',
            syncId: const Value('todo-leased-shuttle'),
            claimedByAgent: const Value('codex'),
            claimedByModel: const Value('deepseek-slow'),
            claimToken: const Value('secret-token-never-exposed'),
            claimedAt: Value(now),
            claimExpiresAt: Value(expires),
          ),
        );
    await db
        .into(db.agentRuns)
        .insert(
          AgentRunsCompanion.insert(
            syncId: 'run-leased-shuttle',
            todoSyncId: 'todo-leased-shuttle',
            todoId: Value(todoId),
            claimToken: 'secret-token-never-exposed',
            agentName: 'codex',
            modelId: const Value('deepseek-slow'),
            status: 'running',
            startedAt: now,
            leaseExpiresAt: expires,
            updatedAt: now,
          ),
        );

    final listed = await callTool('list_tasks', <String, Object?>{});
    final tasks = (listed['tasks'] as List).cast<Map<String, dynamic>>();
    expect(tasks.map((t) => t['task_id']), contains('todo-leased-shuttle'));
    expect(jsonEncode(listed), isNot(contains('secret-token-never-exposed')));
  });
}
