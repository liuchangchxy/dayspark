import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../data/local/database/app_database.dart';
import '../records/record_scope.dart';
import '../records/writers/event_writer.dart';
import '../records/writers/todo_writer.dart';
import 'database_provider.dart';
import 'todos_ui_prefs_provider.dart';

/// How long a trashed to-do or event stays recoverable before automatic
/// cleanup hard-deletes it. `0` keeps trashed items forever (cleanup off).
const kTrashRetentionDaysPrefKey = 'trash_retention_days';

/// Civil date (yyyy-MM-dd) of the last automatic cleanup run, so the sweep
/// runs once per day instead of on every resume.
const kTrashRetentionLastRunKey = 'trash_retention_last_run';

/// Default retention: 30 days. The benchmark allows 30 or 7; 30 is the less
/// surprising default for a local-first app where deletion is recoverable.
const kDefaultTrashRetentionDays = 30;

/// Choices offered in Settings · Trash. `0` means never auto-clean.
const kTrashRetentionChoices = <int>[7, 30, 90, 0];

class TrashRetentionNotifier extends Notifier<int> {
  @override
  int build() {
    Future.microtask(_load);
    return kDefaultTrashRetentionDays;
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final stored = prefs.getInt(kTrashRetentionDaysPrefKey);
      if (stored != null && stored >= 0) state = stored;
    } catch (error) {
      debugPrint('trash retention preference: $error');
    }
  }

  Future<void> set(int days) async {
    state = days < 0 ? 0 : days;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(kTrashRetentionDaysPrefKey, state);
    } catch (error) {
      debugPrint('trash retention preference: $error');
    }
  }
}

final trashRetentionDaysProvider =
    NotifierProvider<TrashRetentionNotifier, int>(
      TrashRetentionNotifier.new,
    );

/// Reads the stored retention directly: the notifier loads lazily, so the
/// startup sweep cannot rely on its state having settled yet.
Future<int> readTrashRetentionDays() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final stored = prefs.getInt(kTrashRetentionDaysPrefKey);
    if (stored != null && stored >= 0) return stored;
  } catch (error) {
    debugPrint('trash retention preference: $error');
  }
  return kDefaultTrashRetentionDays;
}

/// Hard-deletes trashed to-dos and events deleted strictly before [cutoff]
/// through the writers' hard-delete paths, so allocations, instance states,
/// child records and outbox delete facts follow the same rules as permanent
/// delete. Rows deleted at exactly [cutoff] stay. Returns the number of
/// parent records removed.
Future<int> purgeTrashBefore(AppDatabase db, DateTime cutoff) {
  return RecordScope.run(db, (tx) async {
    final todos = await TodoWriter.emptyTrash(db, tx, before: cutoff);
    final events = await EventWriter.emptyTrash(db, tx, before: cutoff);
    return todos + events;
  });
}

/// Runs the retention sweep at most once per civil day. Returns the number of
/// records purged (0 when the sweep already ran today or retention is off).
Future<int> runTrashRetentionIfDue(
  AppDatabase db, {
  DateTime? now,
}) async {
  final localNow = now ?? DateTime.now();
  final today = rolloverPromptDateKey(localNow);
  final SharedPreferences prefs;
  try {
    prefs = await SharedPreferences.getInstance();
  } catch (error) {
    debugPrint('trash retention: preferences unavailable: $error');
    return 0;
  }
  if (prefs.getString(kTrashRetentionLastRunKey) == today) return 0;
  final days = await readTrashRetentionDays();
  var purged = 0;
  if (days > 0) {
    final cutoff = localNow.subtract(Duration(days: days));
    purged = await purgeTrashBefore(db, cutoff);
  }
  await prefs.setString(kTrashRetentionLastRunKey, today);
  return purged;
}

/// Purges trashed records past the current retention setting right now.
/// Used after the setting changes so a shorter retention takes effect without
/// waiting for the next launch.
final purgeExpiredTrashProvider = Provider<Future<int> Function()>((ref) {
  final db = ref.read(databaseProvider);
  return () async {
    final days = await readTrashRetentionDays();
    if (days <= 0) return 0;
    return purgeTrashBefore(db, DateTime.now().subtract(Duration(days: days)));
  };
});

/// Cold-start and daily-foreground retention sweep. Mounted for the app's
/// lifetime from `DaySparkApp` (one-shot read), like the reminder reconciler.
final trashRetentionRuntimeProvider = Provider<void>((ref) {
  final db = ref.watch(databaseProvider);

  Future<void> run() async {
    try {
      await runTrashRetentionIfDue(db);
    } catch (error) {
      debugPrint('trash retention: sweep failed: $error');
    }
  }

  unawaited(run());
  final lifecycle = AppLifecycleListener(
    onResume: () => unawaited(run()),
  );
  ref.onDispose(lifecycle.dispose);
});
