import 'dart:async';

import 'package:drift/drift.dart';

import '../../data/local/database/app_database.dart';
import '../records/record_scope.dart';
import '../records/writers/event_writer.dart';
import '../records/writers/task_allocation_writer.dart';
import '../services/system_calendar_service.dart';
import '../utils/recurring_event_helper.dart';

/// How changes made in the system calendar flow back into DaySpark (R11
/// §27.4.3).
enum SystemCalendarSyncMode { sourceOfTruth, writeOnly, askOnConflict }

SystemCalendarSyncMode systemCalendarSyncModeFromName(String? raw) {
  for (final mode in SystemCalendarSyncMode.values) {
    if (mode.name == raw) return mode;
  }
  return SystemCalendarSyncMode.sourceOfTruth;
}

class SystemCalendarSyncConfig {
  const SystemCalendarSyncConfig({
    required this.enabled,
    required this.mode,
    required this.calendarId,
    required this.todoPrefix,
    required this.todoSourceLine,
  });

  final bool enabled;
  final SystemCalendarSyncMode mode;
  final String? calendarId;
  final String todoPrefix;
  final String todoSourceLine;
}

class SystemCalendarSyncFailure {
  const SystemCalendarSyncFailure({
    required this.entityKey,
    required this.message,
  });

  final String entityKey;
  final String message;
}

class SystemCalendarConflict {
  const SystemCalendarConflict({
    required this.id,
    required this.entityType,
    required this.entityId,
    required this.occurrenceStartMs,
    required this.link,
    required this.systemEvent,
    required this.localDeleted,
    required this.localTitle,
    required this.localStartMs,
    required this.localEndMs,
    required this.localAllDay,
    required this.localNotes,
    required this.localLocation,
    this.localTodoId,
  });

  final String id;
  final String entityType;
  final int entityId;
  final int occurrenceStartMs;
  final SystemCalendarLink link;

  /// Null when the system event was deleted.
  final ExternalCalendarEvent? systemEvent;
  final bool localDeleted;
  final String localTitle;
  final int localStartMs;
  final int localEndMs;
  final bool localAllDay;
  final String? localNotes;
  final String? localLocation;
  final int? localTodoId;

  DateTime get localStart =>
      DateTime.fromMillisecondsSinceEpoch(localStartMs, isUtc: false);
  DateTime get localEnd =>
      DateTime.fromMillisecondsSinceEpoch(localEndMs, isUtc: false);
  String get entityKey => '$entityType:$entityId';
}

class SystemCalendarSyncStatus {
  const SystemCalendarSyncStatus({
    this.running = false,
    this.lastSyncedAt,
    this.failures = const [],
    this.conflicts = const [],
    this.error,
    this.needsWritePermission = false,
  });

  final bool running;
  final DateTime? lastSyncedAt;
  final List<SystemCalendarSyncFailure> failures;
  final List<SystemCalendarConflict> conflicts;
  final String? error;
  final bool needsWritePermission;
}

class _State {
  const _State({
    required this.title,
    required this.startMs,
    required this.endMs,
    required this.allDay,
    this.notes,
    this.location,
  });

  final String title;
  final int startMs;
  final int endMs;
  final bool allDay;
  final String? notes;
  final String? location;

  factory _State.fromLocal(_LocalEntry entry) => _State(
    title: entry.title,
    startMs: _canonicalMs(entry.start, entry.allDay),
    endMs: _canonicalMs(entry.end, entry.allDay),
    allDay: entry.allDay,
    notes: _cleanText(entry.notes),
    location: _cleanText(entry.location),
  );

  factory _State.fromSystem(ExternalCalendarEvent event) => _State(
    title: event.title,
    startMs: _canonicalMs(event.start, event.allDay),
    endMs: _canonicalMs(event.end, event.allDay),
    allDay: event.allDay,
    notes: _cleanText(event.notes),
    location: _cleanText(event.location),
  );

  factory _State.fromLink(SystemCalendarLink link) => _State(
    title: link.snapshotTitle,
    startMs: link.snapshotStartMs,
    endMs: link.snapshotEndMs,
    allDay: link.snapshotAllDay,
    notes: _cleanText(link.snapshotNotes),
    location: _cleanText(link.snapshotLocation),
  );
}

class _LocalEntry {
  const _LocalEntry({
    required this.entityType,
    required this.entityId,
    required this.occurrenceStartMs,
    required this.title,
    required this.start,
    required this.end,
    required this.allDay,
    this.notes,
    this.location,
    this.todoId,
    this.recurringOccurrence = false,
  });

  final String entityType;
  final int entityId;
  final int occurrenceStartMs;
  final String title;
  final DateTime start;
  final DateTime end;
  final bool allDay;
  final String? notes;
  final String? location;
  final int? todoId;
  final bool recurringOccurrence;

  String get entityKey => '$entityType:$entityId';
}

class _LocalState {
  const _LocalState({
    required this.entries,
    required this.activeEntities,
    required this.windowStartMs,
  });

  final Map<String, List<_LocalEntry>> entries;
  final Set<String> activeEntities;
  final int windowStartMs;
}

class _ApplyResult {
  const _ApplyResult({
    this.removeLink = false,
    this.newEntityId,
    this.newOccurrenceStartMs,
  });

  final bool removeLink;
  final int? newEntityId;
  final int? newOccurrenceStartMs;
}

String _cleanText(String? value) {
  if (value == null) return '';
  final trimmed = value.trim();
  return trimmed.isEmpty ? '' : value;
}

int _canonicalMs(DateTime value, bool allDay) => allDay
    ? DateTime(value.year, value.month, value.day).millisecondsSinceEpoch
    : value.millisecondsSinceEpoch;

bool _sameInstant(int aMs, int bMs, bool allDay) {
  if (allDay) {
    final a = DateTime.fromMillisecondsSinceEpoch(aMs);
    final b = DateTime.fromMillisecondsSinceEpoch(bMs);
    return a.year == b.year && a.month == b.month && a.day == b.day;
  }
  return (aMs - bMs).abs() <= 1000;
}

bool _sameState(_State a, _State b) {
  if (a.title != b.title) return false;
  if (a.allDay != b.allDay) return false;
  if (!_sameInstant(a.startMs, b.startMs, a.allDay)) return false;
  if (!_sameInstant(a.endMs, b.endMs, a.allDay)) return false;
  if (_cleanText(a.notes) != _cleanText(b.notes)) return false;
  if (_cleanText(a.location) != _cleanText(b.location)) return false;
  return true;
}

/// Local-only two-way sync between DaySpark and the dedicated “DaySpark”
/// calendar in Android CalendarContract / iOS EventKit.
///
/// - The mapping table [AppDatabase.systemCalendarLinks] is device-local and
///   never enters the outbox, cloud sync or backups.
/// - Local changes are pushed through the native bridge; system changes are
///   applied through the existing domain writers so outbox, trash, Undo and
///   reminders keep working.
class SystemCalendarSyncEngine {
  SystemCalendarSyncEngine({
    required AppDatabase db,
    required SystemCalendarService service,
    required SystemCalendarSyncConfig Function() readConfig,
    required Future<void> Function(String? calendarId) onCalendarIdChanged,
    required void Function(SystemCalendarSyncStatus status) onStatusChanged,
    DateTime Function()? clock,
    String dedicatedCalendarName = 'DaySpark',
    int dedicatedCalendarColor = 0xFF3F6F8F,
  }) : _db = db,
       _service = service,
       _readConfig = readConfig,
       _onCalendarIdChanged = onCalendarIdChanged,
       _onStatusChanged = onStatusChanged,
       _clock = clock ?? DateTime.now,
       _dedicatedCalendarName = dedicatedCalendarName,
       _dedicatedCalendarColor = dedicatedCalendarColor;

  static const int syncWindowDays = 90;
  static const int maxRecurringOccurrences = 60;

  final AppDatabase _db;
  final SystemCalendarService _service;
  final SystemCalendarSyncConfig Function() _readConfig;
  final Future<void> Function(String? calendarId) _onCalendarIdChanged;
  final void Function(SystemCalendarSyncStatus status) _onStatusChanged;
  final DateTime Function() _clock;
  final String _dedicatedCalendarName;
  final int _dedicatedCalendarColor;

  Future<void> _queue = Future<void>.value();
  bool _running = false;
  DateTime? _lastSyncedAt;
  List<SystemCalendarSyncFailure> _failures = const [];
  List<SystemCalendarConflict> _conflicts = const [];
  String? _error;
  bool _needsWritePermission = false;

  SystemCalendarSyncStatus get status => SystemCalendarSyncStatus(
    running: _running,
    lastSyncedAt: _lastSyncedAt,
    failures: _failures,
    conflicts: _conflicts,
    error: _error,
    needsWritePermission: _needsWritePermission,
  );

  Future<T> _serial<T>(Future<T> Function() body) {
    final completer = Completer<T>();
    _queue = _queue.then((_) async {
      try {
        completer.complete(await body());
      } catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      }
    });
    return completer.future;
  }

  void _emit() {
    _onStatusChanged(status);
  }

  Future<void> syncNow() => _serial(_syncNow);

  Future<void> _syncNow() async {
    final cfg = _readConfig();
    if (!cfg.enabled) {
      _running = false;
      _conflicts = const [];
      _failures = const [];
      _error = null;
      _needsWritePermission = false;
      _emit();
      return;
    }
    _running = true;
    _error = null;
    _needsWritePermission = false;
    _emit();
    try {
      final access = await _service.checkWriteAccess();
      if (access != SystemCalendarAccess.granted) {
        _needsWritePermission = true;
        _error = access == SystemCalendarAccess.unsupported
            ? 'unsupported'
            : 'permission';
        _running = false;
        _emit();
        return;
      }
      final calendar = await _service.ensureDedicatedCalendar(
        name: _dedicatedCalendarName,
        colorValue: _dedicatedCalendarColor,
        existingId: cfg.calendarId,
      );
      if (calendar == null) {
        _error = 'calendar';
        _running = false;
        _emit();
        return;
      }
      if (calendar.id != cfg.calendarId) {
        if (cfg.calendarId != null) {
          // The whole dedicated calendar disappeared or had to be rebuilt:
          // stale mappings from the old calendar are void, DaySpark data is
          // not treated as deleted.
          await (_db.delete(
            _db.systemCalendarLinks,
          )..where((row) => row.systemCalendarId.equals(cfg.calendarId!))).go();
        }
        await _onCalendarIdChanged(calendar.id);
      }
      await _reconcile(cfg, calendar.id);
      _lastSyncedAt = _clock();
      _error = null;
    } catch (error) {
      _error = '$error';
    } finally {
      _running = false;
      _emit();
    }
  }

  Future<void> _reconcile(
    SystemCalendarSyncConfig cfg,
    String calendarId,
  ) async {
    final now = _clock();
    final local = await _loadLocalState(now, cfg);
    final links = await (_db.select(
      _db.systemCalendarLinks,
    )..where((row) => row.systemCalendarId.equals(calendarId))).get();
    final systemEvents = await _service.getEventsByIds(
      links.map((link) => link.systemEventId),
    );
    final systemById = <String, ExternalCalendarEvent>{
      for (final event in systemEvents) event.eventId: event,
    };

    final linksByEntity = <String, List<SystemCalendarLink>>{};
    for (final link in links) {
      linksByEntity
          .putIfAbsent('${link.entityType}:${link.entityId}', () => [])
          .add(link);
    }

    final conflicts = <SystemCalendarConflict>[];
    final failures = <SystemCalendarSyncFailure>[];
    final nowMs = now.millisecondsSinceEpoch;

    final entityKeys = <String>{
      ...linksByEntity.keys,
      ...local.entries.keys,
    };
    for (final entityKey in entityKeys) {
      final entityLinks = linksByEntity[entityKey] ?? const <SystemCalendarLink>[];
      final desired = [...(local.entries[entityKey] ?? const <_LocalEntry>[])];
      final isLive = local.activeEntities.contains(entityKey);
      try {
        if (!isLive) {
          await _reconcileDeletedEntity(
            cfg: cfg,
            nowMs: nowMs,
            entityLinks: entityLinks,
            systemById: systemById,
            conflicts: conflicts,
          );
          continue;
        }
        await _reconcileLiveEntity(
          cfg: cfg,
          calendarId: calendarId,
          entityKey: entityKey,
          nowMs: nowMs,
          windowStartMs: local.windowStartMs,
          desired: desired,
          entityLinks: entityLinks,
          systemById: systemById,
          conflicts: conflicts,
        );
      } catch (error) {
        failures.add(
          SystemCalendarSyncFailure(entityKey: entityKey, message: '$error'),
        );
      }
    }
    _conflicts = conflicts;
    _failures = failures;
  }

  Future<void> _reconcileDeletedEntity({
    required SystemCalendarSyncConfig cfg,
    required int nowMs,
    required List<SystemCalendarLink> entityLinks,
    required Map<String, ExternalCalendarEvent> systemById,
    required List<SystemCalendarConflict> conflicts,
  }) async {
    for (final link in entityLinks) {
      final sys = systemById[link.systemEventId];
      final systemChanged =
          sys != null && !_sameState(_State.fromSystem(sys), _State.fromLink(link));
      if (!systemChanged) {
        if (sys != null) {
          final deleted = await _service.deleteEvent(link.systemEventId);
          if (!deleted) {
            throw StateError('system calendar delete failed');
          }
        }
        await _deleteLink(link);
        continue;
      }
      if (cfg.mode == SystemCalendarSyncMode.writeOnly) {
        final deleted = await _service.deleteEvent(link.systemEventId);
        if (!deleted) {
          throw StateError('system calendar delete failed');
        }
        await _deleteLink(link);
        continue;
      }
      if (cfg.mode == SystemCalendarSyncMode.askOnConflict) {
        conflicts.add(_conflictFromLink(link, sys, localDeleted: true));
        continue;
      }
      // sourceOfTruth: system changed while DaySpark deleted the record —
      // both sides changed, system wins.
      final result = await _applySystemToLocal(link, sys);
      if (result.removeLink) {
        await _dropLinkAndSystemEvent(link);
      } else {
        await _updateLinkSnapshot(
          link,
          _State.fromSystem(sys),
          systemEventId: sys.eventId,
          entityId: result.newEntityId,
          occurrenceStartMs: result.newOccurrenceStartMs,
          nowMs: nowMs,
        );
      }
    }
  }

  Future<void> _reconcileLiveEntity({
    required SystemCalendarSyncConfig cfg,
    required String calendarId,
    required String entityKey,
    required int nowMs,
    required int windowStartMs,
    required List<_LocalEntry> desired,
    required List<SystemCalendarLink> entityLinks,
    required Map<String, ExternalCalendarEvent> systemById,
    required List<SystemCalendarConflict> conflicts,
  }) async {
    final relevantLinks = [
      for (final link in entityLinks)
        if (link.occurrenceStartMs == 0 || link.occurrenceStartMs >= windowStartMs)
          link,
    ];
    final pool = [...relevantLinks];
    final remainingDesired = [...desired];
    final pairs = <(_LocalEntry, SystemCalendarLink)>[];

    // Exact occurrence match first, then ordinal pairing for recurring series
    // whose occurrence times moved so existing system events are updated
    // instead of duplicated.
    final unmatchedDesired = <_LocalEntry>[];
    for (final entry in remainingDesired) {
      final index = pool.indexWhere(
        (link) => link.occurrenceStartMs == entry.occurrenceStartMs,
      );
      if (index >= 0) {
        pairs.add((entry, pool.removeAt(index)));
      } else {
        unmatchedDesired.add(entry);
      }
    }
    final recurringDesired =
        unmatchedDesired.where((entry) => entry.occurrenceStartMs != 0).toList()
          ..sort((a, b) => a.occurrenceStartMs.compareTo(b.occurrenceStartMs));
    final recurringLinks = pool.where((link) => link.occurrenceStartMs != 0).toList()
      ..sort((a, b) => a.occurrenceStartMs.compareTo(b.occurrenceStartMs));
    final count = recurringDesired.length < recurringLinks.length
        ? recurringDesired.length
        : recurringLinks.length;
    for (var index = 0; index < count; index++) {
      final entry = recurringDesired[index];
      final link = recurringLinks[index];
      pairs.add((entry, link));
      unmatchedDesired.remove(entry);
      pool.remove(link);
    }

    for (final (entry, link) in pairs) {
      final sys = systemById[link.systemEventId];
      final localChanged = !_sameState(
        _State.fromLocal(entry),
        _State.fromLink(link),
      );
      final systemChanged =
          sys == null || !_sameState(_State.fromSystem(sys), _State.fromLink(link));
      if (!localChanged && !systemChanged) continue;

      if (localChanged && !systemChanged) {
        await _pushUpdate(link, entry, nowMs);
        continue;
      }
      if (!localChanged && systemChanged) {
        if (cfg.mode == SystemCalendarSyncMode.writeOnly) continue;
        // sourceOfTruth and ask-on-conflict both merge a one-sided system
        // change by the system value.
        if (sys == null) {
          await _deleteLocalFromSystem(link);
          await _deleteLink(link);
        } else {
          final result = await _applySystemToLocal(link, sys);
          if (result.removeLink) {
            await _dropLinkAndSystemEvent(link);
          } else {
            await _updateLinkSnapshot(
              link,
              _State.fromSystem(sys),
              systemEventId: sys.eventId,
              entityId: result.newEntityId,
              occurrenceStartMs: result.newOccurrenceStartMs,
              nowMs: nowMs,
            );
          }
        }
        continue;
      }
      // Both sides changed since the snapshot.
      switch (cfg.mode) {
        case SystemCalendarSyncMode.sourceOfTruth:
          if (sys == null) {
            await _deleteLocalFromSystem(link);
            await _deleteLink(link);
          } else {
            final result = await _applySystemToLocal(link, sys);
            if (result.removeLink) {
              await _dropLinkAndSystemEvent(link);
            } else {
              await _updateLinkSnapshot(
                link,
                _State.fromSystem(sys),
                systemEventId: sys.eventId,
                entityId: result.newEntityId,
                occurrenceStartMs: result.newOccurrenceStartMs,
                nowMs: nowMs,
              );
            }
          }
          break;
        case SystemCalendarSyncMode.writeOnly:
          if (sys == null) {
            await _recreateForLink(link, entry, nowMs);
          } else {
            await _pushUpdate(link, entry, nowMs);
          }
          break;
        case SystemCalendarSyncMode.askOnConflict:
          conflicts.add(
            SystemCalendarConflict(
              id: '${link.entityType}:${link.entityId}:${link.occurrenceStartMs}',
              entityType: link.entityType,
              entityId: link.entityId,
              occurrenceStartMs: link.occurrenceStartMs,
              link: link,
              systemEvent: sys,
              localDeleted: false,
              localTitle: entry.title,
              localStartMs: _canonicalMs(entry.start, entry.allDay),
              localEndMs: _canonicalMs(entry.end, entry.allDay),
              localAllDay: entry.allDay,
              localNotes: _cleanText(entry.notes),
              localLocation: _cleanText(entry.location),
              localTodoId: entry.todoId,
            ),
          );
          break;
      }
    }

    for (final entry in unmatchedDesired) {
      await _createLink(calendarId, entry, nowMs);
    }

    for (final link in pool) {
      final sys = systemById[link.systemEventId];
      final systemChanged =
          sys != null && !_sameState(_State.fromSystem(sys), _State.fromLink(link));
      // The occurrence/entity is gone locally while the DaySpark entity itself
      // still exists (e.g. an EXDATE or a shortened series).
      if (systemChanged &&
          cfg.mode == SystemCalendarSyncMode.askOnConflict) {
        conflicts.add(_conflictFromLink(link, sys, localDeleted: true));
        continue;
      }
      if (systemChanged && cfg.mode == SystemCalendarSyncMode.sourceOfTruth) {
        final result = await _applySystemToLocal(link, sys);
        if (result.removeLink) {
          await _dropLinkAndSystemEvent(link);
        } else {
          await _updateLinkSnapshot(
            link,
            _State.fromSystem(sys),
            systemEventId: sys.eventId,
            entityId: result.newEntityId,
            occurrenceStartMs: result.newOccurrenceStartMs,
            nowMs: nowMs,
          );
        }
        continue;
      }
      if (sys != null) {
        final deleted = await _service.deleteEvent(link.systemEventId);
        if (!deleted) {
          throw StateError('system calendar delete failed');
        }
      }
      await _deleteLink(link);
    }
  }

  SystemCalendarConflict _conflictFromLink(
    SystemCalendarLink link,
    ExternalCalendarEvent? sys, {
    required bool localDeleted,
  }) {
    final snapshot = _State.fromLink(link);
    return SystemCalendarConflict(
      id: '${link.entityType}:${link.entityId}:${link.occurrenceStartMs}',
      entityType: link.entityType,
      entityId: link.entityId,
      occurrenceStartMs: link.occurrenceStartMs,
      link: link,
      systemEvent: sys,
      localDeleted: localDeleted,
      localTitle: snapshot.title,
      localStartMs: snapshot.startMs,
      localEndMs: snapshot.endMs,
      localAllDay: snapshot.allDay,
      localNotes: snapshot.notes,
      localLocation: snapshot.location,
    );
  }

  Future<void> _pushUpdate(
    SystemCalendarLink link,
    _LocalEntry entry,
    int nowMs,
  ) async {
    final sys = await _service.updateEvent(
      link.systemEventId,
      link.systemCalendarId,
      _draftFromEntry(entry),
    );
    if (sys == null) {
      throw StateError('system calendar update failed');
    }
    await _updateLinkSnapshot(
      link,
      _State.fromLocal(entry),
      systemEventId: sys.eventId,
      occurrenceStartMs: entry.occurrenceStartMs,
      nowMs: nowMs,
    );
  }

  Future<void> _recreateForLink(
    SystemCalendarLink link,
    _LocalEntry entry,
    int nowMs,
  ) async {
    final sys = await _service.createEvent(
      link.systemCalendarId,
      _draftFromEntry(entry),
    );
    if (sys == null) {
      throw StateError('system calendar create failed');
    }
    await _updateLinkSnapshot(
      link,
      _State.fromLocal(entry),
      systemEventId: sys.eventId,
      occurrenceStartMs: entry.occurrenceStartMs,
      nowMs: nowMs,
    );
  }

  Future<void> _createLink(
    String calendarId,
    _LocalEntry entry,
    int nowMs,
  ) async {
    final sys = await _service.createEvent(
      calendarId,
      _draftFromEntry(entry),
    );
    if (sys == null) {
      throw StateError('system calendar create failed');
    }
    final state = _State.fromLocal(entry);
    await _db.into(_db.systemCalendarLinks).insert(
      SystemCalendarLinksCompanion.insert(
        entityType: entry.entityType,
        entityId: entry.entityId,
        occurrenceStartMs: Value(entry.occurrenceStartMs),
        systemCalendarId: calendarId,
        systemEventId: sys.eventId,
        snapshotTitle: Value(state.title),
        snapshotStartMs: state.startMs,
        snapshotEndMs: state.endMs,
        snapshotAllDay: Value(state.allDay),
        snapshotNotes: Value(_nullableText(state.notes)),
        snapshotLocation: Value(_nullableText(state.location)),
        lastSyncedAt: nowMs,
      ),
    );
  }

  Future<void> _updateLinkSnapshot(
    SystemCalendarLink link,
    _State snapshot, {
    required String systemEventId,
    int? entityId,
    int? occurrenceStartMs,
    required int nowMs,
  }) async {
    await (_db.update(
      _db.systemCalendarLinks,
    )..where((row) => row.id.equals(link.id))).write(
      SystemCalendarLinksCompanion(
        entityId: entityId == null ? const Value.absent() : Value(entityId),
        occurrenceStartMs: occurrenceStartMs == null
            ? const Value.absent()
            : Value(occurrenceStartMs),
        systemEventId: Value(systemEventId),
        snapshotTitle: Value(snapshot.title),
        snapshotStartMs: Value(snapshot.startMs),
        snapshotEndMs: Value(snapshot.endMs),
        snapshotAllDay: Value(snapshot.allDay),
        snapshotNotes: Value(_nullableText(snapshot.notes)),
        snapshotLocation: Value(_nullableText(snapshot.location)),
        lastSyncedAt: Value(nowMs),
      ),
    );
  }

  Future<void> _deleteLink(SystemCalendarLink link) async {
    await (_db.delete(
      _db.systemCalendarLinks,
    )..where((row) => row.id.equals(link.id))).go();
  }

  /// Removes a link whose DaySpark entity can no longer be restored, together
  /// with the mapped system event so the dedicated calendar has no orphan copy.
  Future<void> _dropLinkAndSystemEvent(SystemCalendarLink link) async {
    final deleted = await _service.deleteEvent(link.systemEventId);
    if (!deleted) {
      throw StateError('system calendar delete failed');
    }
    await _deleteLink(link);
  }

  String? _nullableText(String? value) {
    final cleaned = _cleanText(value);
    return cleaned.isEmpty ? null : cleaned;
  }

  SystemCalendarEventDraft _draftFromEntry(_LocalEntry entry) {
    var start = entry.start;
    var end = entry.end;
    if (entry.allDay) {
      start = DateTime(start.year, start.month, start.day);
      end = DateTime(end.year, end.month, end.day);
      if (!end.isAfter(start)) {
        end = DateTime(start.year, start.month, start.day + 1);
      }
    }
    return SystemCalendarEventDraft(
      title: entry.title,
      start: start,
      end: end,
      allDay: entry.allDay,
      location: _nullableText(entry.location),
      notes: _nullableText(entry.notes),
    );
  }

  Future<_ApplyResult> _applySystemToLocal(
    SystemCalendarLink link,
    ExternalCalendarEvent event,
  ) {
    if (link.entityType == 'allocation') {
      return _applySystemAllocationToLocal(link, event);
    }
    return _applySystemEventToLocal(link, event);
  }

  Future<int> _defaultCalendarId() async {
    final rows = await (_db.select(
      _db.calendars,
    )..orderBy([(row) => OrderingTerm.desc(row.isDefault), (row) => OrderingTerm.asc(row.id)]))
        .get();
    if (rows.isNotEmpty) return rows.first.id;
    return _db.into(_db.calendars).insert(
      CalendarsCompanion.insert(
        name: 'Personal',
        color: const Value('#5F7183'),
        isDefault: const Value(true),
      ),
    );
  }

  Future<_ApplyResult> _applySystemEventToLocal(
    SystemCalendarLink link,
    ExternalCalendarEvent event,
  ) async {
    var result = const _ApplyResult();
    final cleanNotes = _nullableText(event.notes);
    final cleanLocation = _nullableText(event.location);
    await RecordScope.run(_db, (tx) async {
      final row = await (_db.select(
        _db.events,
      )..where((row) => row.id.equals(link.entityId))).getSingleOrNull();
      final recurringSeries =
          row != null && row.rrule != null && row.rrule!.trim().isNotEmpty;
      if (link.occurrenceStartMs != 0 && row != null && recurringSeries) {
        final occurrenceStart = DateTime.fromMillisecondsSinceEpoch(
          link.occurrenceStartMs,
        );
        if (!isExcludedOccurrence(
          parseExdates(row.exdates),
          occurrenceStart,
        )) {
          await EventWriter.excludeOccurrence(
            _db,
            tx,
            row.id,
            occurrenceStart,
          );
        }
        final newId = await EventWriter.create(
          _db,
          tx,
          EventsCompanion.insert(
            calendarId: row.calendarId,
            summary: event.title,
            startDt: event.start,
            endDt: event.end,
            isAllDay: Value(event.allDay),
            description: Value(cleanNotes),
            location: Value(cleanLocation),
          ),
        );
        result = _ApplyResult(newEntityId: newId, newOccurrenceStartMs: 0);
        return;
      }
      if (row == null) {
        final calendarId = await _defaultCalendarId();
        final newId = await EventWriter.create(
          _db,
          tx,
          EventsCompanion.insert(
            calendarId: calendarId,
            summary: event.title,
            startDt: event.start,
            endDt: event.end,
            isAllDay: Value(event.allDay),
            description: Value(cleanNotes),
            location: Value(cleanLocation),
          ),
        );
        result = _ApplyResult(newEntityId: newId, newOccurrenceStartMs: 0);
        return;
      }
      if (row.deletedAt != null) {
        await EventWriter.restore(_db, tx, row.id);
      }
      await EventWriter.update(
        _db,
        tx,
        row.id,
        EventsCompanion(
          summary: Value(event.title),
          startDt: Value(event.start),
          endDt: Value(event.end),
          isAllDay: Value(event.allDay),
          description: Value(cleanNotes),
          location: Value(cleanLocation),
          updatedAt: Value(_clock()),
        ),
      );
    });
    return result;
  }

  Future<_ApplyResult> _applySystemAllocationToLocal(
    SystemCalendarLink link,
    ExternalCalendarEvent event,
  ) async {
    final startUtc = event.start.toUtc();
    final endUtc = event.end.toUtc();
    if (!endUtc.isAfter(startUtc)) {
      throw StateError('system event has an invalid time range');
    }
    var result = const _ApplyResult();
    await RecordScope.run(_db, (tx) async {
      final row = await (_db.select(
        _db.taskAllocations,
      )..where((row) => row.id.equals(link.entityId))).getSingleOrNull();
      if (row == null) {
        result = const _ApplyResult(removeLink: true);
        return;
      }
      if (row.state != 'active') {
        if (row.state == 'cancelledByUser') {
          await TaskAllocationWriter.restore(_db, tx, row.id);
        } else {
          result = const _ApplyResult(removeLink: true);
          return;
        }
      }
      await TaskAllocationWriter.reschedule(
        _db,
        tx,
        id: row.id,
        startAt: startUtc,
        endAt: endUtc,
      );
    });
    return result;
  }

  Future<void> _deleteLocalFromSystem(SystemCalendarLink link) async {
    await RecordScope.run(_db, (tx) async {
      if (link.entityType == 'allocation') {
        final row = await (_db.select(
          _db.taskAllocations,
        )..where((row) => row.id.equals(link.entityId))).getSingleOrNull();
        if (row == null || row.state != 'active') return;
        await TaskAllocationWriter.cancel(_db, tx, row.id);
        return;
      }
      final row = await (_db.select(
        _db.events,
      )..where((row) => row.id.equals(link.entityId))).getSingleOrNull();
      if (row == null) return;
      final recurring = row.rrule != null && row.rrule!.trim().isNotEmpty;
      if (recurring && link.occurrenceStartMs != 0) {
        final occurrenceStart = DateTime.fromMillisecondsSinceEpoch(
          link.occurrenceStartMs,
        );
        if (!isExcludedOccurrence(
          parseExdates(row.exdates),
          occurrenceStart,
        )) {
          await EventWriter.excludeOccurrence(
            _db,
            tx,
            row.id,
            occurrenceStart,
          );
        }
      } else if (row.deletedAt == null) {
        await EventWriter.softDelete(_db, tx, row.id);
      }
    });
  }

  Future<_LocalState> _loadLocalState(
    DateTime now,
    SystemCalendarSyncConfig cfg,
  ) async {
    final entries = <String, List<_LocalEntry>>{};
    final activeEntities = <String>{};
    final windowStart = DateTime(now.year, now.month, now.day);
    final windowEnd = now.add(const Duration(days: syncWindowDays));
    final windowStartMs = windowStart.millisecondsSinceEpoch;

    final allEvents = await _db.select(_db.events).get();
    for (final event in allEvents) {
      if (event.deletedAt != null) continue;
      final key = 'event:${event.id}';
      activeEntities.add(key);
      if (!event.endDt.isAfter(now)) continue;
      final recurring = event.rrule != null && event.rrule!.trim().isNotEmpty;
      if (!recurring) {
        entries.putIfAbsent(key, () => []).add(
          _LocalEntry(
            entityType: 'event',
            entityId: event.id,
            occurrenceStartMs: 0,
            title: event.summary,
            start: event.startDt,
            end: event.endDt,
            allDay: event.isAllDay,
            notes: event.description,
            location: event.location,
          ),
        );
        continue;
      }
      final expanded = expandRecurringEvents(
        [event],
        before: windowStart,
        after: windowEnd,
      );
      final future = [
        for (final occurrence in expanded)
          if (occurrence.occurrenceStart != null &&
              occurrence.end.isAfter(now) &&
              occurrence.end.isAfter(occurrence.start))
            occurrence,
      ]..sort((a, b) => a.start.compareTo(b.start));
      final list = entries.putIfAbsent(key, () => []);
      for (final occurrence in future.take(maxRecurringOccurrences)) {
        final occurrenceStart = occurrence.occurrenceStart!;
        list.add(
          _LocalEntry(
            entityType: 'event',
            entityId: event.id,
            occurrenceStartMs: occurrenceStart.millisecondsSinceEpoch,
            title: event.summary,
            start: occurrence.start,
            end: occurrence.end,
            allDay: event.isAllDay,
            notes: event.description,
            location: event.location,
            recurringOccurrence: true,
          ),
        );
      }
    }

    final todos = await _db.select(_db.todos).get();
    final todosById = {for (final todo in todos) todo.id: todo};
    final allocations = await _db.select(_db.taskAllocations).get();
    for (final allocation in allocations) {
      if (allocation.state != 'active') continue;
      final todoId = allocation.todoId;
      final todo = todoId == null ? null : todosById[todoId];
      if (todo == null || todo.deletedAt != null) continue;
      final key = 'allocation:${allocation.id}';
      activeEntities.add(key);
      final endLocal = allocation.endAt.toLocal();
      if (!endLocal.isAfter(now)) continue;
      entries.putIfAbsent(key, () => []).add(
        _LocalEntry(
          entityType: 'allocation',
          entityId: allocation.id,
          occurrenceStartMs: 0,
          title: '${cfg.todoPrefix}${todo.summary}',
          start: allocation.startAt.toLocal(),
          end: endLocal,
          allDay: false,
          notes: cfg.todoSourceLine,
          location: null,
          todoId: todo.id,
        ),
      );
    }

    return _LocalState(
      entries: entries,
      activeEntities: activeEntities,
      windowStartMs: windowStartMs,
    );
  }

  /// Resolves one pending conflict. [keepLocal] keeps the DaySpark version,
  /// otherwise the system calendar version wins.
  Future<void> resolveConflict(String conflictId, {required bool keepLocal}) =>
      _serial(() async {
        final index = _conflicts.indexWhere((item) => item.id == conflictId);
        if (index < 0) return;
        final conflict = _conflicts[index];
        try {
          await _resolveOne(conflict, keepLocal: keepLocal);
          _conflicts = [..._conflicts]..removeAt(index);
          _failures = [
            for (final failure in _failures)
              if (failure.entityKey != conflict.entityKey) failure,
          ];
        } catch (error) {
          _failures = [
            ..._failures.where((item) => item.entityKey != conflict.entityKey),
            SystemCalendarSyncFailure(
              entityKey: conflict.entityKey,
              message: '$error',
            ),
          ];
        }
        _emit();
      });

  Future<void> resolveAllConflicts({required bool keepLocal}) => _serial(
    () async {
      final pending = [..._conflicts];
      final remaining = <SystemCalendarConflict>[];
      for (final conflict in pending) {
        try {
          await _resolveOne(conflict, keepLocal: keepLocal);
        } catch (_) {
          remaining.add(conflict);
        }
      }
      _conflicts = remaining;
      _emit();
    },
  );

  Future<void> _resolveOne(
    SystemCalendarConflict conflict, {
    required bool keepLocal,
  }) async {
    final calendarId = _readConfig().calendarId;
    if (keepLocal) {
      if (conflict.localDeleted) {
        final sys = conflict.systemEvent;
        if (sys != null) {
          await _service.deleteEvent(conflict.link.systemEventId);
        }
        await _deleteLink(conflict.link);
        return;
      }
      final entry = _LocalEntry(
        entityType: conflict.entityType,
        entityId: conflict.entityId,
        occurrenceStartMs: conflict.occurrenceStartMs,
        title: conflict.localTitle,
        start: conflict.localStart,
        end: conflict.localEnd,
        allDay: conflict.localAllDay,
        notes: conflict.localNotes,
        location: conflict.localLocation,
        todoId: conflict.localTodoId,
      );
      final nowMs = _clock().millisecondsSinceEpoch;
      final sys = conflict.systemEvent;
      if (sys == null) {
        if (calendarId == null) {
          throw StateError('system calendar is not configured');
        }
        final created = await _service.createEvent(
          calendarId,
          _draftFromEntry(entry),
        );
        if (created == null) {
          throw StateError('system calendar create failed');
        }
        await _updateLinkSnapshot(
          conflict.link,
          _State.fromLocal(entry),
          systemEventId: created.eventId,
          nowMs: nowMs,
        );
      } else {
        await _pushUpdate(conflict.link, entry, nowMs);
      }
      return;
    }
    // Keep the system version.
    final sys = conflict.systemEvent;
    if (sys == null) {
      await _deleteLocalFromSystem(conflict.link);
      await _deleteLink(conflict.link);
      return;
    }
    final result = await _applySystemToLocal(conflict.link, sys);
    if (result.removeLink) {
      await _dropLinkAndSystemEvent(conflict.link);
    } else {
      await _updateLinkSnapshot(
        conflict.link,
        _State.fromSystem(sys),
        systemEventId: sys.eventId,
        entityId: result.newEntityId,
        occurrenceStartMs: result.newOccurrenceStartMs,
        nowMs: _clock().millisecondsSinceEpoch,
      );
    }
  }

  /// Deletes the dedicated “DaySpark” system calendar and clears every local
  /// mapping. DaySpark's own records are untouched.
  Future<bool> cleanupDedicatedCalendar() => _serial(() async {
    final cfg = _readConfig();
    if (cfg.calendarId != null) {
      final access = await _service.checkWriteAccess();
      if (access != SystemCalendarAccess.granted) return false;
      var deleted = await _service.deleteDedicatedCalendar(cfg.calendarId!);
      if (!deleted) {
        final calendars = await _service.listCalendars();
        deleted = !calendars.any((item) => item.id == cfg.calendarId);
      }
      if (!deleted) return false;
    }
    await _db.delete(_db.systemCalendarLinks).go();
    await _onCalendarIdChanged(null);
    _conflicts = const [];
    _failures = const [];
    _error = null;
    _needsWritePermission = false;
    _lastSyncedAt = null;
    _emit();
    return true;
  });

  /// Local entry count helper for tests and diagnostics.
  Future<int> localEntryCountForTest() async {
    final state = await _loadLocalState(_clock(), _readConfig());
    return state.entries.values.fold<int>(0, (sum, list) => sum + list.length);
  }
}
