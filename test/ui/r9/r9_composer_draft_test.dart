import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:dayspark/ui/r9/composer_draft.dart';

void main() {
  late ProviderContainer container;

  setUp(() {
    container = ProviderContainer();
  });

  tearDown(() => container.dispose());

  R9ComposerDraft? draft() => container.read(r9ComposerProvider);

  void open(R9ComposerSeed seed, {DateTime? now}) {
    container.read(r9ComposerProvider.notifier).open(seed, now: now);
  }

  test('default start rounds up to the next half hour, including midnight', () {
    open(
      const R9ComposerSeed(kind: R9ComposerKind.event),
      now: DateTime(2026, 12, 8, 10, 7),
    );
    expect(draft()!.eventStart, DateTime(2026, 12, 8, 10, 30));

    // 23:45 is the case where modular arithmetic used to wrap back to 00:00
    // of the same day, i.e. a start in the past.
    open(
      const R9ComposerSeed(kind: R9ComposerKind.event, replace: true),
      now: DateTime(2026, 12, 8, 23, 45),
    );
    expect(draft()!.eventStart, DateTime(2026, 12, 9));
  });

  test('a deep link all-day end names the last visible day', () {
    open(
      R9ComposerSeed(
        kind: R9ComposerKind.event,
        allDay: true,
        date: DateTime(2026, 12, 8),
        start: DateTime(2026, 12, 8),
        end: DateTime(2026, 12, 10),
      ),
      now: DateTime(2026, 12, 1, 9),
    );
    final seeded = draft()!;
    expect(seeded.eventStart, DateTime(2026, 12, 8));
    // Storage and the picker use the exclusive midnight after the last day.
    expect(seeded.eventEnd, DateTime(2026, 12, 11));
  });

  test('a new entry keeps a live draft until the user confirms replacing it', () {
    open(
      R9ComposerSeed(
        kind: R9ComposerKind.todo,
        title: '买牛奶',
        date: DateTime(2026, 12, 8),
      ),
      now: DateTime(2026, 12, 8, 9),
    );

    final next = R9ComposerSeed(
      kind: R9ComposerKind.todo,
      title: '写周报',
      date: DateTime(2026, 12, 9),
      fresh: true,
    );
    open(next, now: DateTime(2026, 12, 8, 9, 5));
    expect(draft()!.title, '买牛奶');

    open(next.confirmReplace(), now: DateTime(2026, 12, 8, 9, 6));
    expect(draft()!.title, '写周报');
  });

  test(
    'applyTemplate overwrites only template fields and keeps date, plan, reminders, repeat and attachments',
    () {
      final notifier = container.read(r9ComposerProvider.notifier);
      final due = DateTime(2026, 12, 10, 18);
      final planStart = DateTime(2026, 12, 10, 9);
      final planEnd = DateTime(2026, 12, 10, 10);
      final reminder = DateTime(2026, 12, 10, 17);
      notifier.open(
        const R9ComposerSeed(
          kind: R9ComposerKind.todo,
          title: '原草稿',
          notes: '旧备注',
          priority: 1,
          tags: [1],
          calendarId: 5,
        ),
        now: DateTime(2026, 12, 8, 9),
      );
      notifier.update(
        (d) => d.copyWith(
          due: due,
          dueHasTime: true,
          planDate: DateTime(2026, 12, 10),
          planStart: planStart,
          planEnd: planEnd,
          reminders: [reminder],
          repeatRule: 'FREQ=WEEKLY',
          location: '会议室',
          attachments: const [R9ComposerAttachment(fileName: 'a.pdf')],
          manualDue: true,
          manualPlan: true,
        ),
      );
      final before = draft()!;

      notifier.applyTemplate(
        title: '模板标题',
        notes: '模板备注',
        priority: 3,
        effortMinutes: 90,
        calendarId: 7,
        tagIds: const [2, 3],
        subtasks: const [
          R9DraftSubtask(title: '子任务', priority: 2, effortMinutes: 45),
        ],
        templateId: 11,
        templateTitle: '周模板',
      );

      final after = draft()!;
      expect(after.title, '模板标题');
      expect(after.notes, '模板备注');
      expect(after.priority, 3);
      expect(after.effortMinutes, 90);
      expect(after.calendarId, 7);
      expect(after.manualCalendar, isTrue);
      expect(after.tags, [2, 3]);
      expect(after.subtasks, hasLength(1));
      expect(after.subtasks.single.title, '子任务');
      expect(after.subtasks.single.priority, 2);
      expect(after.subtasks.single.effortMinutes, 45);
      expect(after.appliedTemplateId, 11);
      expect(after.appliedTemplateTitle, '周模板');
      expect(after.suggestions, isEmpty);

      expect(after.due, due);
      expect(after.dueHasTime, isTrue);
      expect(after.planDate, before.planDate);
      expect(after.planStart, planStart);
      expect(after.planEnd, planEnd);
      expect(after.reminders, [reminder]);
      expect(after.repeatRule, 'FREQ=WEEKLY');
      expect(after.attachments.single.fileName, 'a.pdf');
      expect(after.location, '会议室');
      expect(after.manualDue, isTrue);
      expect(after.manualPlan, isTrue);
      expect(after.kind, R9ComposerKind.todo);

      notifier.clearAppliedTemplate();
      final cleared = draft()!;
      expect(cleared.appliedTemplateId, isNull);
      expect(cleared.appliedTemplateTitle, isNull);
      expect(cleared.title, '模板标题');
      expect(cleared.effortMinutes, 90);
    },
  );

  test('applyTemplate keeps the calendar when none is resolved and ignores events', () {
    final notifier = container.read(r9ComposerProvider.notifier);
    notifier.open(
      const R9ComposerSeed(
        kind: R9ComposerKind.todo,
        title: 'T',
        calendarId: 5,
      ),
      now: DateTime(2026, 12, 8, 9),
    );
    notifier.applyTemplate(
      title: '模板',
      notes: null,
      priority: 0,
      effortMinutes: null,
      calendarId: null,
      tagIds: const [],
      subtasks: const [],
      templateId: 1,
      templateTitle: '模板',
    );
    final todo = draft()!;
    expect(todo.calendarId, 5);
    expect(todo.manualCalendar, isFalse);
    expect(todo.title, '模板');
    expect(todo.notes, '');

    notifier.open(
      R9ComposerSeed(
        kind: R9ComposerKind.event,
        replace: true,
        title: '日程',
      ),
      now: DateTime(2026, 12, 8, 9),
    );
    final before = draft()!;
    notifier.applyTemplate(
      title: '模板',
      notes: 'x',
      priority: 3,
      effortMinutes: 30,
      calendarId: 9,
      tagIds: const [1],
      subtasks: const [R9DraftSubtask(title: 's')],
      templateId: 2,
      templateTitle: '模板',
    );
    final after = draft()!;
    expect(after.kind, R9ComposerKind.event);
    expect(after.title, '日程');
    expect(after.appliedTemplateId, isNull);
    expect(after.due, before.due);
    expect(after.eventStart, before.eventStart);
  });

  test('hasContent and copyWith cover effort, subtasks and template binding', () {
    final notifier = container.read(r9ComposerProvider.notifier);
    notifier.open(
      const R9ComposerSeed(kind: R9ComposerKind.todo),
      now: DateTime(2026, 12, 8, 9),
    );
    expect(draft()!.hasContent, isFalse);
    notifier.update(
      (d) => d.copyWith(subtasks: const [R9DraftSubtask(title: '子任务')]),
    );
    expect(draft()!.hasContent, isTrue);
    notifier.update(
      (d) => d.copyWith(subtasks: const [], effortMinutes: 30),
    );
    expect(draft()!.hasContent, isTrue);
    notifier.update((d) => d.copyWith(effortMinutes: null));
    expect(draft()!.hasContent, isFalse);

    notifier.update(
      (d) => d.copyWith(
        effortMinutes: 45,
        appliedTemplateId: 3,
        appliedTemplateTitle: '模板',
      ),
    );
    expect(draft()!.effortMinutes, 45);
    expect(draft()!.appliedTemplateId, 3);
    notifier.update(
      (d) => d.copyWith(
        effortMinutes: null,
        appliedTemplateId: null,
        appliedTemplateTitle: null,
      ),
    );
    expect(draft()!.effortMinutes, isNull);
    expect(draft()!.appliedTemplateId, isNull);
    expect(draft()!.appliedTemplateTitle, isNull);
  });

  test('closing a draft clears NLP suggestions and prevents stale reopen', () {
    final notifier = container.read(r9ComposerProvider.notifier);
    notifier.open(
      const R9ComposerSeed(kind: R9ComposerKind.todo, capture: true),
      now: DateTime(2026, 12, 8, 9),
    );
    notifier.setTitle('明天写周报');
    expect(draft()!.suggestions, isNotEmpty);

    notifier.close();
    expect(draft(), isNull);

    notifier.open(
      const R9ComposerSeed(kind: R9ComposerKind.todo, capture: true),
      now: DateTime(2026, 12, 8, 9),
    );
    expect(draft()!.suggestions, isEmpty);
  });

  test('reopening/switching drops suggestions whose source does not match title', () {
    final notifier = container.read(r9ComposerProvider.notifier);
    notifier.open(
      const R9ComposerSeed(kind: R9ComposerKind.todo),
      now: DateTime(2026, 12, 8, 9),
    );
    notifier.setTitle('明天写周报');
    final stale = draft()!.suggestions;
    expect(stale, isNotEmpty);

    // Simulate a live draft with notes whose title changed without clearing
    // stale suggestions (e.g. restored/switched draft state).
    notifier.update((d) => d.copyWith(title: '', notes: 'keep'));
    expect(draft()!.suggestions, stale);

    notifier.open(
      const R9ComposerSeed(kind: R9ComposerKind.todo, title: '普通待办'),
      now: DateTime(2026, 12, 8, 9),
    );
    expect(draft()!.title, '普通待办');
    expect(draft()!.suggestions, isEmpty);
  });
}
