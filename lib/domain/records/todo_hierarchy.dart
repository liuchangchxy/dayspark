import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark_contracts/dayspark_contracts.dart';

/// Aggregated descendant counts for a single [Todo], excluding the todo itself
/// and ignoring soft-deleted rows.
class TodoDescendantStats {
  const TodoDescendantStats({
    required this.total,
    required this.incomplete,
  });

  const TodoDescendantStats.empty()
      : total = 0,
        incomplete = 0;

  /// Total number of non-deleted descendants across all depths.
  final int total;

  /// Number of non-deleted descendants whose status is neither `COMPLETED`
  /// nor `CANCELLED`.
  final int incomplete;

  int get completed => total - incomplete;

  bool get hasChildren => total > 0;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is TodoDescendantStats &&
        other.total == total &&
        other.incomplete == incomplete;
  }

  @override
  int get hashCode => Object.hash(total, incomplete);

  @override
  String toString() =>
      'TodoDescendantStats(total: $total, incomplete: $incomplete)';
}

/// Shared, immutable in-memory hierarchy index built once from all non-deleted
/// todos so list rows and detail views never subscribe per-row to
/// `watchSubtasks()`.
class TodoHierarchy {
  TodoHierarchy._({
    required this.items,
    required this.byId,
    required this.childrenByParentId,
    required this.descendantStats,
  });

  static final TodoHierarchy empty = TodoHierarchy._(
    items: const <Todo>[],
    byId: const <int, Todo>{},
    childrenByParentId: const <int, List<Todo>>{},
    descendantStats: const <int, TodoDescendantStats>{},
  );

  /// All non-deleted todos retained in input order (including orphans whose
  /// parent is missing or deleted, and unfinished children of completed
  /// ancestors).
  final List<Todo> items;

  /// Map of non-deleted todo id -> [Todo].
  final Map<int, Todo> byId;

  /// Direct non-deleted children keyed by `parentId` (excluding self-loops and
  /// parents absent from [byId]). Preserves input order.
  final Map<int, List<Todo>> childrenByParentId;

  /// Post-order aggregated descendant stats keyed by todo id.
  ///
  /// Every entry excludes the todo itself, ignores soft-deleted rows, and
  /// counts a descendant as incomplete iff its status is neither `COMPLETED`
  /// nor `CANCELLED`.
  final Map<int, TodoDescendantStats> descendantStats;

  /// Incomplete predicate aligned with `TodosDao.watchPending`.
  static bool isIncomplete(Todo todo) =>
      todo.status != 'COMPLETED' && todo.status != 'CANCELLED';

  /// Normalizes a todo's `spaceId`, treating null/blank values as
  /// [personalSpaceSlug].
  static String normalizedSpaceId(Todo todo) {
    final raw = todo.spaceId?.trim();
    return (raw == null || raw.isEmpty) ? personalSpaceSlug : raw;
  }

  /// Builds a [TodoHierarchy] in linear time using an iterative 3-color
  /// post-order DFS so arbitrarily deep chains never overflow the stack and
  /// cycles never hang or count a node as its own descendant.
  factory TodoHierarchy.fromTodos(Iterable<Todo> todos) {
    final activeItems = <Todo>[];
    final byIdMutable = <int, Todo>{};
    for (final todo in todos) {
      if (todo.deletedAt != null) continue;
      if (byIdMutable.containsKey(todo.id)) continue;
      activeItems.add(todo);
      byIdMutable[todo.id] = todo;
    }
    if (activeItems.isEmpty) return empty;

    final mutableChildren = <int, List<Todo>>{};
    for (final todo in activeItems) {
      final parentId = todo.parentId;
      if (parentId != null &&
          parentId != todo.id &&
          byIdMutable.containsKey(parentId)) {
        mutableChildren.putIfAbsent(parentId, () => <Todo>[]).add(todo);
      }
    }

    final childrenByParent = Map<int, List<Todo>>.unmodifiable({
      for (final entry in mutableChildren.entries)
        entry.key: List<Todo>.unmodifiable(entry.value),
    });

    // 0 = unvisited, 1 = active on stack, 2 = finished.
    final visitState = <int, int>{};
    final totals = <int, int>{};
    final incompletes = <int, int>{};

    void aggregateFrom(int startId) {
      final stack = <(int id, int nextChildIndex)>[(startId, 0)];
      visitState[startId] = 1;
      while (stack.isNotEmpty) {
        final (id, childIndex) = stack.last;
        final children = childrenByParent[id];
        if (children != null && childIndex < children.length) {
          stack[stack.length - 1] = (id, childIndex + 1);
          final childId = children[childIndex].id;
          if ((visitState[childId] ?? 0) == 0) {
            visitState[childId] = 1;
            stack.add((childId, 0));
          }
          continue;
        }
        var total = 0;
        var incomplete = 0;
        if (children != null) {
          for (final child in children) {
            // Skip back-edges pointing to ancestors currently on the stack.
            // Because each todo has at most one parentId, a child not yet
            // finished (state != 2) can only be a cycle back-edge.
            if (visitState[child.id] != 2) continue;
            total += 1 + (totals[child.id] ?? 0);
            incomplete +=
                (isIncomplete(child) ? 1 : 0) + (incompletes[child.id] ?? 0);
          }
        }
        totals[id] = total;
        incompletes[id] = incomplete;
        visitState[id] = 2;
        stack.removeLast();
      }
    }

    // Visit roots (null, self, missing, or deleted parent) first so tree
    // branches are always aggregated cleanly before any pure-cycle components.
    for (final todo in activeItems) {
      final parentId = todo.parentId;
      final isRoot = parentId == null ||
          parentId == todo.id ||
          !byIdMutable.containsKey(parentId);
      if (isRoot && (visitState[todo.id] ?? 0) == 0) {
        aggregateFrom(todo.id);
      }
    }

    // Visit remaining nodes belonging to pure cycles.
    for (final todo in activeItems) {
      if ((visitState[todo.id] ?? 0) == 0) {
        aggregateFrom(todo.id);
      }
    }

    final statsMutable = <int, TodoDescendantStats>{};
    for (final todo in activeItems) {
      final total = totals[todo.id] ?? 0;
      final incomplete = incompletes[todo.id] ?? 0;
      statsMutable[todo.id] = total == 0 && incomplete == 0
          ? const TodoDescendantStats.empty()
          : TodoDescendantStats(total: total, incomplete: incomplete);
    }

    return TodoHierarchy._(
      items: List<Todo>.unmodifiable(activeItems),
      byId: Map<int, Todo>.unmodifiable(byIdMutable),
      childrenByParentId: childrenByParent,
      descendantStats: Map<int, TodoDescendantStats>.unmodifiable(statsMutable),
    );
  }

  /// Returns aggregated descendant stats for [id], or
  /// [TodoDescendantStats.empty] when absent or childless.
  TodoDescendantStats statsFor(int id) =>
      descendantStats[id] ?? const TodoDescendantStats.empty();

  /// Returns direct non-deleted children of [parentId].
  List<Todo> childrenOf(int parentId) =>
      childrenByParentId[parentId] ?? const <Todo>[];

  /// Computes the ancestor chain for [todoId] ordered from root-most valid
  /// ancestor down to the direct parent (`[root, ..., parent]`), excluding
  /// [todoId] itself.
  ///
  /// Stops tracing on missing or deleted parents, cycles, or a space boundary
  /// (when an ancestor's normalized `spaceId` differs from [todoId]'s) so
  /// cross-space parent titles are never exposed.
  List<Todo> ancestorPath(int todoId) {
    final origin = byId[todoId];
    if (origin == null) return const <Todo>[];
    final originSpace = normalizedSpaceId(origin);
    final visited = <int>{origin.id};
    final reversed = <Todo>[];
    var current = origin;
    while (true) {
      final parentId = current.parentId;
      if (parentId == null || !visited.add(parentId)) break;
      final parent = byId[parentId];
      if (parent == null || normalizedSpaceId(parent) != originSpace) break;
      reversed.add(parent);
      current = parent;
    }
    if (reversed.isEmpty) return const <Todo>[];
    return List<Todo>.unmodifiable(reversed.reversed);
  }
}
