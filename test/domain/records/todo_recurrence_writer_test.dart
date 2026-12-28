import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/records/record_scope.dart';
import 'package:dayspark/domain/records/todo_recurrence.dart';
import 'package:dayspark/domain/records/writers/todo_writer.dart';
import 'package:dayspark/infrastructure/platform/notification_service.dart';
import 'package:dayspark/ui/r9/composer_draft.dart';
import 'package:dayspark/ui/r9/composer_submit.dart';
import 'package:dayspark_recurrence/dayspark_recurrence.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

RecurrenceSpec _spec({
  String timezone = 'Asia/Shanghai',
  String rule = 'FREQ=WEEKLY;COUNT=4',
}) => RecurrenceSpec.parse(
  anchor: RecurrenceAnchor(
    source: RecurrenceAnchorSource.start,
    value: LocalDateTime(2026, 10, 5, 9, 30, 0),
  ),
  timeZone: timezone,
  rrule: rule,
);

void main() {
  late AppDatabase db;
  late int calendarId;

  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(tzdata.initializeTimeZones);

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    calendarId = (await db.select(db.calendars).getSingle()).id;
  });

  tearDown(() => db.close());

  test(
    'knownZoned DATE-TIME spec round trips through structured columns',
    () async {
      final spec = _spec();
      late int id;
      await RecordScope.run(
        db,
        (tx) => TodoWriter.create(
          db,
          tx,
          TodosCompanion.insert(
            calendarId: calendarId,
            summary: 'series',
            startDate: Value(DateTime(2026, 10, 5, 9, 30)),
            rrule: Value(spec.rule.canonical),
          ),
          recurrenceSpec: spec,
        ).then((value) => id = value),
      );

      final row = await (db.select(
        db.todos,
      )..where((todo) => todo.id.equals(id))).getSingle();
      final recurrence = TodoRecurrence.fromTodo(row);
      expect(recurrence.legacyState, TodoRecurrenceLegacyState.knownZoned);
      expect(recurrence.revision, 1);
      expect(
        recurrence.spec!.anchor.value.valueType,
        RecurrenceValueType.dateTime,
      );
      expect(recurrence.spec!.anchor.value.canonical, '2026-10-05T09:30:00');
      expect(recurrence.spec!.timeZone, 'Asia/Shanghai');
      expect(recurrence.spec!.rule.canonical, 'FREQ=WEEKLY;COUNT=4');
    },
  );

  test(
    'DATE persistence stays a date and retains independent timezone',
    () async {
      final spec = RecurrenceSpec.parse(
        anchor: RecurrenceAnchor(
          source: RecurrenceAnchorSource.due,
          value: LocalDate(2026, 10, 5),
        ),
        timeZone: 'Pacific/Auckland',
        rrule: 'FREQ=DAILY;COUNT=3',
      );
      final id = await RecordScope.run(
        db,
        (tx) => TodoWriter.create(
          db,
          tx,
          TodosCompanion.insert(calendarId: calendarId, summary: 'date series'),
          recurrenceSpec: spec,
        ),
      );
      final row = await (db.select(
        db.todos,
      )..where((todo) => todo.id.equals(id))).getSingle();
      expect(row.recurrenceValueType, 'date');
      expect(row.recurrenceAnchorValue, '2026-10-05');
      expect(row.recurrenceTimeZone, 'Pacific/Auckland');
      expect(
        TodoRecurrence.fromTodo(row).spec!.anchor.value,
        LocalDate(2026, 10, 5),
      );
    },
  );

  test(
    'update replaces the whole tuple and removal clears every active field',
    () async {
      final id = await RecordScope.run(
        db,
        (tx) => TodoWriter.create(
          db,
          tx,
          TodosCompanion.insert(calendarId: calendarId, summary: 'series'),
          recurrenceSpec: _spec(),
        ),
      );
      final replacement = _spec(
        timezone: 'Asia/Tokyo',
        rule: 'FREQ=DAILY;COUNT=2',
      );
      await RecordScope.run(
        db,
        (tx) => TodoWriter.updateTodo(
          db,
          tx,
          id,
          const TodosCompanion(),
          recurrenceSpec: replacement,
          replaceRecurrence: true,
        ),
      );
      var row = await (db.select(
        db.todos,
      )..where((todo) => todo.id.equals(id))).getSingle();
      expect(TodoRecurrence.fromTodo(row).revision, 2);
      expect(row.recurrenceTimeZone, 'Asia/Tokyo');
      expect(row.recurrenceRule, 'FREQ=DAILY;COUNT=2');

      await RecordScope.run(
        db,
        (tx) => TodoWriter.updateTodo(
          db,
          tx,
          id,
          const TodosCompanion(),
          replaceRecurrence: true,
        ),
      );
      row = await (db.select(
        db.todos,
      )..where((todo) => todo.id.equals(id))).getSingle();
      expect(row.rrule, isNull);
      expect(row.recurrenceAnchorSource, isNull);
      expect(row.recurrenceValueType, isNull);
      expect(row.recurrenceAnchorValue, isNull);
      expect(row.recurrenceTimeZone, isNull);
      expect(row.recurrenceRule, isNull);
      expect(row.recurrenceLegacyState, isNull);
      expect(row.recurrenceRevision, 3);
    },
  );

  test('rrule-only creation and partial update are rejected', () async {
    await expectLater(
      RecordScope.run(
        db,
        (tx) => TodoWriter.create(
          db,
          tx,
          TodosCompanion.insert(
            calendarId: calendarId,
            summary: 'partial',
            rrule: const Value('FREQ=DAILY'),
          ),
        ),
      ),
      throwsStateError,
    );
    expect(await db.select(db.todos).get(), isEmpty);
  });

  test('DS-017: TodoWriter rejects startDate after dueDate on create and update', () async {
    final start = DateTime(2026, 10, 10);
    final due = DateTime(2026, 10, 5);

    // 1. Rejects on create
    expect(
      () => RecordScope.run(
        db,
        (tx) => TodoWriter.create(
          db,
          tx,
          TodosCompanion.insert(
            calendarId: calendarId,
            summary: 'invalid date todo',
            startDate: Value(start),
            dueDate: Value(due),
          ),
        ),
      ),
      throwsA(isA<ArgumentError>()),
    );

    // 2. Rejects on update
    late int validId;
    await RecordScope.run(
      db,
      (tx) async {
        validId = await TodoWriter.create(
          db,
          tx,
          TodosCompanion.insert(
            calendarId: calendarId,
            summary: 'valid todo',
            startDate: Value(DateTime(2026, 10, 1)),
            dueDate: Value(DateTime(2026, 10, 5)),
          ),
        );
      },
    );

    expect(
      () => RecordScope.run(
        db,
        (tx) => TodoWriter.updateTodo(
          db,
          tx,
          validId,
          TodosCompanion(
            startDate: Value(start),
          ),
        ),
      ),
      throwsA(isA<ArgumentError>()),
    );
  });

  test(
    'ensureTodoRecurrenceTimeZonesInitialized keeps pinned tz.local and composer repeat zone',
    () {
      tz.setLocalLocation(tz.getLocation('America/Los_Angeles'));

      ensureTodoRecurrenceTimeZonesInitialized();
      expect(tz.local.name, 'America/Los_Angeles');

      final draft = R9ComposerDraft(
        kind: R9ComposerKind.todo,
        origin: R9ComposerOrigin.todo,
        dueHasTime: true,
        repeatRule: 'FREQ=DAILY',
        calendarId: calendarId,
      );
      final spec = buildTodoRecurrenceSpec(draft, DateTime(2026, 12, 28, 17));
      expect(spec, isNotNull);
      expect(spec!.timeZone, 'America/Los_Angeles');
      expect(spec.anchor.value.canonical, '2026-12-28T17:00:00');
      final occurrences = const RecurrenceEngine().expand(
        spec,
        window: InstantWindow(
          startInclusive: DateTime.utc(2026, 12, 28, 0),
          endExclusive: DateTime.utc(2026, 12, 30, 0),
        ),
        limit: 1,
      );
      expect(occurrences, hasLength(1));
      // 2026-12-28 17:00 PST (UTC-8) resolves to 2026-12-29T01:00:00Z,
      // not 2026-12-28T17:00:00Z (which would happen if tz.local reset to UTC).
      expect(
        occurrences.single.resolvedInstant,
        DateTime.utc(2026, 12, 29, 1, 0),
      );
      expect(
        occurrences.single.occurrenceId.value,
        'v1:DT:2026-12-28T17:00:00@America/Los_Angeles',
      );
      expect(tz.local.name, 'America/Los_Angeles');
    },
  );

  test(
    'refreshLocalTimeZone keeps pinned tz.local when platform lookup fails',
    () async {
      tz.setLocalLocation(tz.getLocation('America/Los_Angeles'));
      const channel = MethodChannel('flutter_timezone');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        throw PlatformException(code: 'UNAVAILABLE', message: 'tz failed');
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      await NotificationService.refreshLocalTimeZone();

      expect(tz.local.name, 'America/Los_Angeles');
    },
  );
}
