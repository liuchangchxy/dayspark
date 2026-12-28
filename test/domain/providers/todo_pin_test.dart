import 'package:flutter_test/flutter_test.dart';

import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/providers/todo_pin.dart';
import 'package:dayspark/domain/providers/todos_ui_prefs_provider.dart';

void main() {
  final now = DateTime(2026, 12, 21);
  Todo todo(
    int id,
    String name, {
    int sortOrder = 0,
    DateTime? createdAt,
    int? effort,
  }) => Todo(
    id: id,
    calendarId: 1,
    summary: name,
    status: 'NEEDS-ACTION',
    priority: 0,
    effortMinutes: effort,
    recurrenceRevision: 0,
    percentComplete: 0,
    sortOrder: sortOrder,
    serverRev: 0,
    createdAt: createdAt ?? now,
    updatedAt: now,
  );

  test('pin bands classify top, middle and bottom rows', () {
    expect(r9TodoPinnedTop(todo(1, 'a', sortOrder: kTodoPinTopBase)), isTrue);
    expect(r9TodoPinnedBottom(todo(2, 'b', sortOrder: kTodoPinBottomBase)), isTrue);
    expect(r9TodoPinned(todo(3, 'c', sortOrder: 0)), isFalse);
    expect(r9TodoPinRank(todo(1, 'a', sortOrder: kTodoPinTopBase)), 0);
    expect(r9TodoPinRank(todo(3, 'c')), 1);
    expect(r9TodoPinRank(todo(2, 'b', sortOrder: kTodoPinBottomBase)), 2);
  });

  test('next pin orders stack new pins outside existing ones', () {
    final items = [
      todo(1, 'top-a', sortOrder: kTodoPinTopBase),
      todo(2, 'top-b', sortOrder: kTodoPinTopBase - 1),
      todo(3, 'mid', sortOrder: 4),
      todo(4, 'bottom-a', sortOrder: kTodoPinBottomBase),
    ];
    expect(nextTodoPinTopSortOrder(items), kTodoPinTopBase - 2);
    expect(nextTodoPinBottomSortOrder(items), kTodoPinBottomBase + 1);
    expect(nextTodoMiddleSortOrder(items), 5);
  });

  test('applyTodoPins puts top pins first, bottom pins last, mode order between', () {
    final items = [
      todo(1, 'middle-1', sortOrder: 0),
      todo(2, 'bottom-2', sortOrder: kTodoPinBottomBase + 1),
      todo(3, 'middle-2', sortOrder: 1),
      todo(4, 'bottom-1', sortOrder: kTodoPinBottomBase),
      todo(5, 'top-2', sortOrder: kTodoPinTopBase - 1),
      todo(6, 'top-1', sortOrder: kTodoPinTopBase),
    ];
    final ordered = applyTodoPins(items, (item) => item);
    // Newer pins sit closer to their edge: top-2 (most negative) leads, and
    // bottom-2 (largest) ends the list.
    expect(ordered.map((item) => item.summary).toList(), [
      'top-2',
      'top-1',
      'middle-1',
      'middle-2',
      'bottom-1',
      'bottom-2',
    ]);
    // The input list is never mutated.
    expect(items.first.summary, 'middle-1');
  });

  test('applyTodoPins leaves unpinned lists in their incoming order', () {
    final items = [
      todo(1, 'a', sortOrder: 9),
      todo(2, 'b', sortOrder: 2),
    ];
    final ordered = applyTodoPins(items, (item) => item);
    expect(ordered.map((item) => item.summary).toList(), ['a', 'b']);
    expect(identical(ordered, items), isFalse);
  });

  test('reorderTodoIds moves an unpinned row and keeps pins at the edges', () {
    final visible = [
      todo(1, 'top', sortOrder: kTodoPinTopBase),
      todo(2, 'a', sortOrder: 0),
      todo(3, 'b', sortOrder: 1),
      todo(4, 'c', sortOrder: 2),
      todo(5, 'bottom', sortOrder: kTodoPinBottomBase),
    ];
    // Drag 'c' (index 3) above 'a' (newIndex 1).
    expect(
      reorderTodoIds(visible, oldIndex: 3, newIndex: 1),
      [4, 2, 3],
    );
    // Drag 'a' (index 1) below 'c' (newIndex 3).
    expect(
      reorderTodoIds(visible, oldIndex: 1, newIndex: 3),
      [3, 4, 2],
    );
  });

  test('dragging a pinned row unpins it into the middle band', () {
    final visible = [
      todo(1, 'top', sortOrder: kTodoPinTopBase),
      todo(2, 'a', sortOrder: 0),
      todo(3, 'b', sortOrder: 1),
    ];
    // Move 'top' after 'b'.
    expect(
      reorderTodoIds(visible, oldIndex: 0, newIndex: 2),
      [2, 3, 1],
    );
  });

  test('created-newest order sorts by createdAt descending', () {
    final items = [
      todo(1, 'old', createdAt: DateTime(2026, 12, 1)),
      todo(2, 'new', createdAt: DateTime(2026, 12, 20)),
      todo(3, 'mid', createdAt: DateTime(2026, 12, 10)),
    ];
    expect(
      applyTodoSortMode(items, TodoSortMode.createdNewest, (item) => item)
          .map((item) => item.summary)
          .toList(),
      ['new', 'mid', 'old'],
    );
  });

  test('custom order sorts by sortOrder ascending', () {
    final items = [
      todo(1, 'third', sortOrder: 2),
      todo(2, 'first', sortOrder: 0),
      todo(3, 'second', sortOrder: 1),
    ];
    expect(
      applyTodoSortMode(items, TodoSortMode.custom, (item) => item)
          .map((item) => item.summary)
          .toList(),
      ['first', 'second', 'third'],
    );
  });
}
