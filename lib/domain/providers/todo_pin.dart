import 'package:dayspark/data/local/database/app_database.dart';

/// Pinned to-dos live at the edges of their list group. The pin state is
/// encoded in the synced `sortOrder` column so it travels across devices
/// without a schema change:
///   * top pins are `<= -kTodoPinThreshold` (also where the rollover action
///     parks today's moved items);
///   * bottom pins are `>= kTodoPinThreshold`;
///   * everything in between is the ordinary custom order.
const int kTodoPinTopBase = -1000000000;
const int kTodoPinBottomBase = 1000000000;
const int kTodoPinThreshold = 500000000;

bool r9TodoPinnedTop(Todo todo) => todo.sortOrder <= -kTodoPinThreshold;

bool r9TodoPinnedBottom(Todo todo) => todo.sortOrder >= kTodoPinThreshold;

bool r9TodoPinned(Todo todo) => r9TodoPinnedTop(todo) || r9TodoPinnedBottom(todo);

/// Sort rank used to keep pins at the edges of a list sorted by another key:
/// top pins rank 0, ordinary rows 1, bottom pins 2.
int r9TodoPinRank(Todo todo) =>
    r9TodoPinnedTop(todo) ? 0 : (r9TodoPinnedBottom(todo) ? 2 : 1);

/// Sort order that places [todo] above every existing top pin.
int nextTodoPinTopSortOrder(Iterable<Todo> todos) {
  var next = kTodoPinTopBase;
  for (final todo in todos) {
    if (r9TodoPinnedTop(todo) && todo.sortOrder <= next) {
      next = todo.sortOrder - 1;
    }
  }
  return next;
}

/// Sort order that places [todo] below every existing bottom pin.
int nextTodoPinBottomSortOrder(Iterable<Todo> todos) {
  var next = kTodoPinBottomBase;
  for (final todo in todos) {
    if (r9TodoPinnedBottom(todo) && todo.sortOrder >= next) {
      next = todo.sortOrder + 1;
    }
  }
  return next;
}

/// Sort order that places an unpinned to-do after every existing middle item
/// but still inside the ordinary band.
int nextTodoMiddleSortOrder(Iterable<Todo> todos) {
  var next = 0;
  for (final todo in todos) {
    if (!r9TodoPinned(todo) && todo.sortOrder >= next) {
      next = todo.sortOrder + 1;
    }
  }
  return next < kTodoPinThreshold ? next : 0;
}

/// Moves top pins first and bottom pins last, preserving the mode's order for
/// everything in between. Pins within an edge keep their relative sortOrder.
List<T> applyTodoPins<T>(List<T> items, Todo Function(T) todoOf) {
  if (items.length < 2) return items;
  final top = <T>[];
  final middle = <T>[];
  final bottom = <T>[];
  for (final item in items) {
    final todo = todoOf(item);
    if (r9TodoPinnedTop(todo)) {
      top.add(item);
    } else if (r9TodoPinnedBottom(todo)) {
      bottom.add(item);
    } else {
      middle.add(item);
    }
  }
  if (top.isEmpty && bottom.isEmpty) return [...items];
  // Ascending sortOrder puts the most recently pinned top row (the most
  // negative order) first and keeps bottom pins in the order they were pinned.
  int byOrder(T a, T b) => todoOf(a).sortOrder.compareTo(todoOf(b).sortOrder);
  top.sort(byOrder);
  bottom.sort(byOrder);
  return [...top, ...middle, ...bottom];
}

/// Returns the ids to persist after a custom-order drag in [visible].
///
/// [visible] is the group in its displayed order (pins already at the edges).
/// The moved row lands at [newIndex] (already adjusted for removal, as
/// `ReorderableListView.onReorderItem` supplies it). Other pinned rows keep
/// their edges and are left out; a dragged pinned row becomes an ordinary
/// middle item, so dragging it also unpins it.
List<int> reorderTodoIds(
  List<Todo> visible, {
  required int oldIndex,
  required int newIndex,
}) {
  if (oldIndex < 0 || oldIndex >= visible.length) return const <int>[];
  final list = [...visible];
  final moved = list.removeAt(oldIndex);
  final target = newIndex.clamp(0, list.length);
  list.insert(target, moved);
  return [
    for (final todo in list)
      if (!r9TodoPinned(todo) || todo.id == moved.id) todo.id,
  ];
}
