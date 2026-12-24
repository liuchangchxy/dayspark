import 'dart:convert';

import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/mcp/local_mcp_shuttle.dart';
import 'package:dayspark_contracts/dayspark_contracts.dart';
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
    Map<String, Object?> args,
  ) async {
    final decoded = await rpc('tools/call', <String, Object?>{
      'name': name,
      'arguments': args,
    });
    final result = decoded['result'] as Map<String, dynamic>;
    expect(result['isError'], isNot(true), reason: responseText(result));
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

    final list = await rpc('tools/list');
    final tools = (list['result']['tools'] as List)
        .map((tool) => (tool as Map<String, dynamic>)['name'])
        .toSet();
    expect(tools, hasLength(24));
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

    final created = await callTool('create_task', <String, Object?>{
      'title': 'Buy milk',
      'due': '2026-12-25T10:00:00Z',
      'tags': <String>['shopping'],
      'reminder': '2026-12-25T09:30:00Z',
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
}
