import 'package:flutter_test/flutter_test.dart';

import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/providers/todos_ui_prefs_provider.dart';

void main() {
  final now = DateTime(2026, 12, 21);
  Todo todo(String name, int? effort) => Todo(
    id: 0,
    calendarId: 1,
    summary: name,
    status: 'NEEDS-ACTION',
    priority: 0,
    effortMinutes: effort,
    recurrenceRevision: 0,
    percentComplete: 0,
    sortOrder: 0,
    serverRev: 0,
    createdAt: now,
    updatedAt: now,
  );

  final items = [
    todo('unestimated-a', null),
    todo('long', 90),
    todo('short', 15),
    todo('unestimated-b', null),
    todo('medium', 45),
    todo('same-short', 15),
    todo('zero', 0),
  ];

  List<String> namesFor(TodoSortMode mode) => applyTodoSortMode(
    items,
    mode,
    (item) => item,
  ).map((item) => item.summary).toList();

  test('default order leaves the incoming list untouched', () {
    expect(namesFor(TodoSortMode.defaultOrder), [
      'unestimated-a',
      'long',
      'short',
      'unestimated-b',
      'medium',
      'same-short',
      'zero',
    ]);
  });

  test('ascending order puts lowest estimates first and keeps ties stable', () {
    expect(namesFor(TodoSortMode.effortAsc), [
      'short',
      'same-short',
      'medium',
      'long',
      'unestimated-a',
      'unestimated-b',
      'zero',
    ]);
  });

  test('descending order puts highest estimates first and keeps ties stable', () {
    expect(namesFor(TodoSortMode.effortDesc), [
      'long',
      'medium',
      'short',
      'same-short',
      'unestimated-a',
      'unestimated-b',
      'zero',
    ]);
  });
}
