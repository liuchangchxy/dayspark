import 'dart:async';

import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/providers/cloud_sync_provider.dart';
import 'package:dayspark/domain/providers/task_allocations_provider.dart';
import 'package:dayspark/domain/providers/todo_batch_provider.dart';
import 'package:dayspark/domain/providers/todos_provider.dart';
import 'package:dayspark/domain/records/writers/todo_batch_writer.dart';
import 'package:dayspark/domain/sync/cloud/cloud_webdav_config.dart';
import 'package:dayspark/ui/r9/pages/detail_page.dart';
import 'package:dayspark/ui/r9/primitives.dart';
import 'package:dayspark/ui/r9/widgets.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../domain/sync/cloud/cloud_test_support.dart';
import '../../support/r9_harness.dart';

class _GatedCloudSyncController extends CloudSyncController {
  _GatedCloudSyncController(
    super.ref, {
    this.syncCompleter,
    this.clearError,
  });

  final Completer<bool>? syncCompleter;
  final Object? clearError;
  int syncCalls = 0;

  @override
  Future<void> saveWebDav(CloudWebDavConfig config) async {}

  @override
  Future<bool> syncNow() async {
    syncCalls++;
    if (syncCompleter != null) return syncCompleter!.future;
    return true;
  }

  @override
  Future<void> clearWebDav() async {
    if (clearError != null) throw clearError!;
  }
}

Future<Todo> _readTodo(AppDatabase db, int id) =>
    (db.select(db.todos)..where((t) => t.id.equals(id))).getSingle();

void main() {
  r9TestWidgets(
    'detail toggle Undo works after closing the detail pane (no disposed ref)',
    (tester) async {
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      final db = await pumpR9App(
        tester,
        locale: const Locale('en'),
        desktop: true,
      );
      final id = await seedTodo(db, summary: 'Close before undo', dueDate: today);
      await tester.pumpAndSettle();

      await tester.tap(find.text('Close before undo'));
      await tester.pumpAndSettle();
      expect(find.byType(R9DetailPane), findsOneWidget);

      await tester.tap(
        find.descendant(
          of: find.byType(R9DetailPane),
          matching: find.widgetWithText(R9Button, 'Complete'),
        ),
      );
      await tester.pumpAndSettle();
      expect((await _readTodo(db, id)).status, 'COMPLETED');

      // Close detail pane so _TodoDetailBody is unmounted and its WidgetRef disposed.
      await tester.tap(
        find.descendant(
          of: find.byType(R9DetailPane),
          matching: find.byTooltip('Close'),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect((await _readTodo(db, id)).status, 'NEEDS-ACTION');
    },
  );

  r9TestWidgets(
    'detail remove subtask Undo works after closing the detail pane',
    (tester) async {
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      final db = await pumpR9App(
        tester,
        locale: const Locale('en'),
        desktop: true,
      );
      final calId = (await db.select(db.calendars).get()).first.id;
      final parentId = await seedTodo(db, summary: 'Parent task', dueDate: today);
      final childId = await db
          .into(db.todos)
          .insert(
            TodosCompanion.insert(
              calendarId: calId,
              summary: 'Subtask alpha',
              parentId: Value(parentId),
            ),
          );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Parent task'));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Delete subtask'));
      await tester.pumpAndSettle();
      expect((await _readTodo(db, childId)).deletedAt, isNotNull);

      await tester.tap(
        find.descendant(
          of: find.byType(R9DetailPane),
          matching: find.byTooltip('Close'),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect((await _readTodo(db, childId)).deletedAt, isNull);
    },
  );

  r9TestWidgets(
    'detail delete Undo failure shows error snackbar via captured messenger',
    (tester) async {
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      final db = await pumpR9App(
        tester,
        locale: const Locale('en'),
        desktop: true,
        overrides: [
          restoreTodoProvider.overrideWithValue(
            (_) async => throw StateError('restore boom'),
          ),
        ],
      );
      await seedTodo(db, summary: 'Fail undo item', dueDate: today);
      await tester.pumpAndSettle();

      await tester.tap(find.text('Fail undo item'));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('More actions'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Move to trash'));
      await tester.pumpAndSettle();

      expect(find.text('Undo'), findsOneWidget);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('That did not complete. Retry.'), findsOneWidget);
    },
  );

  r9TestWidgets(
    'detail cancel plan disables button while in flight',
    (tester) async {
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      final completer = Completer<void>();
      var calls = 0;
      final db = await pumpR9App(
        tester,
        locale: const Locale('en'),
        desktop: true,
        overrides: [
          cancelTaskAllocationProvider.overrideWithValue((_) {
            calls++;
            return completer.future;
          }),
        ],
      );
      final todoId = await seedTodo(db, summary: 'Planned item', dueDate: today);
      await db
          .into(db.taskAllocations)
          .insert(
            TaskAllocationsCompanion.insert(
              todoId: Value(todoId),
              startAt: DateTime(today.year, today.month, today.day, 10),
              endAt: DateTime(today.year, today.month, today.day, 11),
            ),
          );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Planned item').first);
      await tester.pumpAndSettle();

      final cancelButton = find.byTooltip('Cancel this block');
      expect(cancelButton, findsOneWidget);
      await tester.tap(cancelButton);
      await tester.pump();

      expect(calls, 1);
      final iconBtn = tester.widget<R9IconButton>(
        find.ancestor(of: cancelButton, matching: find.byType(R9IconButton)),
      );
      expect(iconBtn.onPressed, isNull);

      await tester.tap(cancelButton, warnIfMissed: false);
      await tester.pump();
      expect(calls, 1);

      completer.complete();
      await tester.pumpAndSettle();
    },
  );

  r9TestWidgets(
    'recurring todo occurrence locks show lock icons and unified snackbar',
    (tester) async {
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      final db = await pumpR9App(
        tester,
        locale: const Locale('en'),
        desktop: true,
      );
      await seedRecurringTodo(
        db,
        summary: 'Locked daily',
        start: DateTime(today.year, today.month, today.day, 9),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('To-dos').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Locked daily').first);
      await tester.pumpAndSettle();

      final pane = find.byType(R9DetailPane);
      // Multiple lock icons represent locked series fields visible above the fold
      // (title pill, due, repeat, reminders, calendar, priority).
      expect(
        find.descendant(of: pane, matching: find.byIcon(Icons.lock_outline)),
        findsAtLeastNWidgets(5),
      );
      // Only "Planned execution" remains editable with a chevron on an occurrence.
      expect(
        find.descendant(of: pane, matching: find.byIcon(Icons.chevron_right)),
        findsOneWidget,
      );

      // Tapping locked Notes shows the unified lock hint instead of silence.
      await tester.scrollUntilVisible(
        find.descendant(of: pane, matching: find.text('Write something…')),
        200,
        scrollable: find
            .descendant(of: pane, matching: find.byType(Scrollable))
            .first,
      );
      expect(
        find.descendant(of: pane, matching: find.byIcon(Icons.lock_outline)),
        findsAtLeastNWidgets(1),
      );
      await tester.tap(
        find.descendant(of: pane, matching: find.text('Write something…')),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('belongs to the whole series'), findsOneWidget);
    },
  );

  r9TestWidgets(
    'recurring event occurrence locked title, calendar and notes show hint',
    (tester) async {
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      final db = await pumpR9App(
        tester,
        locale: const Locale('en'),
        desktop: true,
      );
      final calId = (await db.select(db.calendars).get()).first.id;
      final eventId = await db
          .into(db.events)
          .insert(
            EventsCompanion.insert(
              calendarId: calId,
              summary: 'Weekly standup',
              startDt: DateTime(today.year, today.month, today.day, 10),
              endDt: DateTime(today.year, today.month, today.day, 11),
              rrule: const Value('FREQ=DAILY;COUNT=5'),
            ),
          );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Weekly standup').first);
      await tester.pumpAndSettle();
      expect(eventId, greaterThan(0));

      final pane = find.byType(R9DetailPane);
      final paneScroll = find
          .descendant(of: pane, matching: find.byType(Scrollable))
          .first;
      // Title tap shows lock snackbar.
      await tester.tap(
        find.descendant(of: pane, matching: find.text('Weekly standup')),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Title belongs to the whole series'), findsOneWidget);

      // Calendar tap shows lock snackbar.
      await tester.scrollUntilVisible(
        find.descendant(of: pane, matching: find.text('Personal')),
        120,
        scrollable: paneScroll,
      );
      await tester.tap(
        find.descendant(of: pane, matching: find.text('Personal')).first,
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Calendar belongs to the whole series'), findsOneWidget);

      // Notes tap shows lock snackbar.
      await tester.scrollUntilVisible(
        find.descendant(of: pane, matching: find.text('Write something…')),
        200,
        scrollable: paneScroll,
      );
      await tester.tap(
        find.descendant(of: pane, matching: find.text('Write something…')),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Notes belongs to the whole series'), findsOneWidget);
    },
  );

  r9TestWidgets(
    'single-line text input dialog submits on Enter and disposes cleanly',
    (tester) async {
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      final db = await pumpR9App(
        tester,
        locale: const Locale('en'),
        desktop: true,
      );
      final id = await seedTodo(db, summary: 'Old name', dueDate: today);
      await tester.pumpAndSettle();

      await tester.tap(find.text('Old name'));
      await tester.pumpAndSettle();

      await tester.tap(
        find.descendant(
          of: find.byType(R9DetailPane),
          matching: find.text('Old name'),
        ),
      );
      await tester.pumpAndSettle();

      final field = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      );
      await tester.enterText(field, 'New name');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();

      expect(find.byType(AlertDialog), findsNothing);
      expect((await _readTodo(db, id)).summary, 'New name');
      expect(tester.takeException(), isNull);
    },
  );

  r9TestWidgets(
    'todo batch buttons disable while batch action is in flight',
    (tester) async {
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      final completer = Completer<TodoBatchResult>();
      var calls = 0;
      final db = await pumpR9App(
        tester,
        locale: const Locale('en'),
        overrides: [
          batchCompleteTodosProvider.overrideWithValue((_) {
            calls++;
            return completer.future;
          }),
        ],
      );
      await seedTodo(db, summary: 'Batch A', dueDate: today);
      await seedTodo(db, summary: 'Batch B', dueDate: today);
      await tester.pumpAndSettle();

      await tester.tap(find.text('To-dos').last);
      await tester.pumpAndSettle();
      await tester.longPress(find.text('Batch A'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Select all'));
      await tester.pumpAndSettle();

      final completeBtn = find.widgetWithText(R9Button, 'Complete');
      await tester.tap(completeBtn);
      await tester.pump();

      expect(calls, 1);
      expect(tester.widget<R9Button>(completeBtn).onPressed, isNull);
      expect(
        tester.widget<R9Button>(find.widgetWithText(R9Button, 'Delete')).onPressed,
        isNull,
      );

      await tester.tap(completeBtn, warnIfMissed: false);
      await tester.pump();
      expect(calls, 1);

      completer.complete(
        const TodoBatchResult(
          action: TodoBatchAction.complete,
          changedIds: [1, 2],
          skippedIds: [],
          skipReasons: {},
          undo: null,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(SnackBar), findsOneWidget);
    },
  );

  r9TestWidgets(
    'today and todo pages catch delete and Undo failures with snackbars',
    (tester) async {
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      var failDelete = true;
      final db = await pumpR9App(
        tester,
        locale: const Locale('en'),
        desktop: true,
        overrides: [
          deleteTodoProvider.overrideWithValue((id) async {
            if (failDelete) throw StateError('delete boom');
          }),
          restoreTodoProvider.overrideWithValue(
            (_) async => throw StateError('restore boom'),
          ),
        ],
      );
      await seedTodo(db, summary: 'Fragile task', dueDate: today);
      await tester.pumpAndSettle();

      // Today page: delete failure + Undo failure.
      await tester.tap(find.byTooltip('More').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Move to trash'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Delete did not complete. Retry.'), findsOneWidget);

      failDelete = false;
      await tester.tap(find.byTooltip('More').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Move to trash'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('That did not complete. Retry.'), findsOneWidget);

      // To-dos page: delete failure + Undo failure.
      failDelete = true;
      await tester.tap(find.text('To-dos').last);
      await tester.pumpAndSettle();
      final todoRowMenu = find
          .descendant(
            of: find.byType(R9TodoRow),
            matching: find.byTooltip('More'),
          )
          .first;
      await tester.ensureVisible(todoRowMenu);
      await tester.pumpAndSettle();
      await tester.tap(todoRowMenu);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete whole series'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Delete did not complete. Retry.'), findsOneWidget);

      failDelete = false;
      await tester.tap(todoRowMenu);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete whole series'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('That did not complete. Retry.'), findsOneWidget);
    },
  );

  r9TestWidgets(
    'account WebDAV sync locks buttons through syncNow and clear catches errors',
    (tester) async {
      final syncCompleter = Completer<bool>();
      late _GatedCloudSyncController controller;
      await pumpR9App(
        tester,
        locale: const Locale('en'),
        initialQuery: const {'open': 'account'},
        overrides: [
          cloudSyncControllerProvider.overrideWith((ref) {
            controller = _GatedCloudSyncController(
              ref,
              syncCompleter: syncCompleter,
              clearError: StateError('clear boom'),
            );
            return controller;
          }),
        ],
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('WebDAV'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextField).at(0),
        'https://dav.example.com',
      );
      await tester.pump();

      final syncBtn = find.widgetWithText(R9Button, 'Sync now');
      await tester.ensureVisible(syncBtn);
      await tester.pumpAndSettle();
      await tester.tap(syncBtn);
      await tester.pump();

      expect(controller.syncCalls, 1);
      expect(tester.widget<R9Button>(syncBtn).onPressed, isNull);
      expect(
        tester.widget<R9Button>(find.widgetWithText(R9Button, 'Save')).onPressed,
        isNull,
      );

      await tester.tap(syncBtn, warnIfMissed: false);
      await tester.pump();
      expect(controller.syncCalls, 1);

      syncCompleter.complete(true);
      await tester.pumpAndSettle();
      expect(tester.widget<R9Button>(syncBtn).onPressed, isNotNull);
    },
  );

  r9TestWidgets(
    'account WebDAV clear catches errors and re-enables buttons',
    (tester) async {
      final backend = MemoryCloudBackend();
      await pumpR9App(
        tester,
        // Use Chinese labels so the Ahem test font fits the pre-existing
        // r9Confirm action row (matching r9_todo_batch_test.dart).
        locale: const Locale('zh'),
        desktop: true,
        initialQuery: const {'open': 'account'},
        overrides: [
          cloudSyncBackendFactoryProvider.overrideWithValue((_) => backend),
          cloudWebDavConfigProvider.overrideWith(
            (_) async => const CloudWebDavConfig(
              baseUrl: 'https://dav.example.com',
              documentPath: '/dayspark/state.json',
            ),
          ),
          cloudSyncControllerProvider.overrideWith(
            (ref) => _GatedCloudSyncController(
              ref,
              clearError: StateError('clear boom'),
            ),
          ),
        ],
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('WebDAV'));
      await tester.pumpAndSettle();

      final clearBtn = find.widgetWithText(R9Button, '清除 WebDAV 配置');
      await tester.ensureVisible(clearBtn);
      await tester.pumpAndSettle();
      await tester.tap(clearBtn);
      await tester.pumpAndSettle();
      await tester.tap(find.text('清除 WebDAV 配置').last);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(tester.widget<R9Button>(clearBtn).onPressed, isNotNull);
      expect(find.byType(SnackBar), findsOneWidget);
    },
  );

  r9TestWidgets(
    'trash empty button disables row actions while emptying',
    (tester) async {
      final completer = Completer<void>();
      var emptyCalls = 0;
      final db = await pumpR9App(
        tester,
        locale: const Locale('en'),
        initialQuery: const {'open': 'settings', 'section': 'trash'},
        overrides: [
          emptyTrashProvider.overrideWithValue(() {
            emptyCalls++;
            return completer.future;
          }),
        ],
      );
      final id = await seedTodo(db, summary: 'Trashed task');
      await (db.update(db.todos)..where((t) => t.id.equals(id))).write(
        TodosCompanion(deletedAt: Value(DateTime.now())),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(R9Button, 'Empty trash'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(R9Button, 'Empty trash').last);
      await tester.pump();

      expect(emptyCalls, 1);
      expect(
        tester
            .widget<R9Button>(
              find.widgetWithText(R9Button, 'Empty trash').first,
            )
            .onPressed,
        isNull,
      );
      expect(
        tester
            .widget<R9Button>(find.widgetWithText(R9Button, 'Restore'))
            .onPressed,
        isNull,
      );

      completer.complete();
      await tester.pumpAndSettle();
    },
  );
}
