import 'dart:async';

import 'package:drift/drift.dart' show TableUpdateQuery;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/todo_stats.dart';
import 'database_provider.dart';

/// Live local aggregation for the review page. Watches the to-do and task
/// instance tables so completing or reopening a task updates the numbers.
final todoStatsProvider =
    StreamProvider.autoDispose
        .family<TodoStatsReport, ({TodoStatsPeriod period, DateTime day})>((
          ref,
          query,
        ) {
          final db = ref.watch(databaseProvider);
          Future<TodoStatsReport> load() async {
            final todos = await db.select(db.todos).get();
            final states = await db.select(db.taskInstanceStates).get();
            return TodoStatsService.build(
              todos: todos,
              instanceStates: states,
              today: query.day,
              period: query.period,
            );
          }

          Stream<TodoStatsReport> stream() async* {
            yield await load();
            await for (final _ in db.tableUpdates(
              TableUpdateQuery.onAllTables([db.todos, db.taskInstanceStates]),
            )) {
              yield await load();
            }
          }

          return stream();
        });
