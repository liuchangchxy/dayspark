import 'package:dayspark/ui/r9/composer_draft.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// R13 P2-8: a half-written composer draft must survive a forced stop.
/// Persistence lives in SharedPreferences so a fresh ProviderContainer (a new
/// process after relaunch) restores the same draft with the surface closed.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test(
    'draft writes, restores in a new container, and clears on close',
    () async {
      final first = ProviderContainer();
      addTearDown(first.dispose);
      final notifier = first.read(r9ComposerProvider.notifier);
      notifier.open(
        const R9ComposerSeed(
          kind: R9ComposerKind.todo,
          origin: R9ComposerOrigin.today,
          title: '写一半',
        ),
        now: DateTime(2026, 12, 26, 9),
      );
      notifier.update(
        (d) => d.copyWith(
          notes: '备注草稿',
          priority: 2,
          effortMinutes: 45,
          due: DateTime(2026, 12, 28),
          dueHasTime: true,
          planDate: DateTime(2026, 12, 27),
          planStart: DateTime(2026, 12, 27, 10),
          planEnd: DateTime(2026, 12, 27, 11),
          tags: const [1, 2],
          reminders: [DateTime(2026, 12, 27, 9)],
          location: '会议室',
          repeatRule: 'FREQ=WEEKLY',
          manualDue: true,
          manualPlan: true,
          manualCalendar: true,
          calendarId: 3,
        ),
      );
      notifier.setTitle('写一半的待办，明天 10:00');
      // Let the async persistence run to completion.
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('r9_composer_draft'), isNotNull);

      // A fresh container has no in-memory state: build() restores from disk.
      final second = ProviderContainer();
      addTearDown(second.dispose);
      // build() returns null synchronously; restore completes on a microtask.
      expect(second.read(r9ComposerProvider), isNull);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final restored = second.read(r9ComposerProvider);
      expect(
        restored,
        isNotNull,
        reason: 'restart should restore a non-empty draft',
      );
      expect(restored!.title, '写一半的待办，明天 10:00');
      expect(restored.notes, '备注草稿');
      expect(restored.kind, R9ComposerKind.todo);
      expect(restored.priority, 2);
      expect(restored.effortMinutes, 45);
      expect(restored.due, DateTime(2026, 12, 28));
      expect(restored.dueHasTime, isTrue);
      expect(restored.planStart, DateTime(2026, 12, 27, 10));
      expect(restored.planEnd, DateTime(2026, 12, 27, 11));
      expect(restored.tags, [1, 2]);
      expect(restored.reminders, [DateTime(2026, 12, 27, 9)]);
      expect(restored.location, '会议室');
      expect(restored.repeatRule, 'FREQ=WEEKLY');
      expect(restored.manualDue, isTrue);
      expect(restored.manualPlan, isTrue);
      expect(restored.manualCalendar, isTrue);
      expect(restored.calendarId, 3);
      expect(second.read(r9ComposerOpenProvider), isFalse);
      expect(restored.capture, isFalse);
      expect(restored.captureResumed, isFalse);

      // Read again after the restore microtask completes.
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final afterRestore = second.read(r9ComposerProvider);
      expect(afterRestore, isNotNull);
      second.read(r9ComposerProvider.notifier).close();
      await Future<void>.delayed(Duration.zero);
      expect(prefs.getString('r9_composer_draft'), isNull);
      final third = ProviderContainer();
      addTearDown(third.dispose);
      expect(third.read(r9ComposerProvider), isNull);
    },
  );

  test('empty drafts and malformed JSON are silently ignored', () async {
    final empty = ProviderContainer();
    addTearDown(empty.dispose);
    empty
        .read(r9ComposerProvider.notifier)
        .open(
          const R9ComposerSeed(kind: R9ComposerKind.todo),
          now: DateTime(2026, 12, 26, 9),
        );
    await Future<void>.delayed(Duration.zero);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('r9_composer_draft'), isNull);

    await prefs.setString('r9_composer_draft', '{not json');
    final broken = ProviderContainer();
    addTearDown(broken.dispose);
    expect(broken.read(r9ComposerProvider), isNull);
    expect(broken.read(r9ComposerOpenProvider), isFalse);

    await prefs.setString('r9_composer_draft', '{"kind":"unknown"}');
    final badKind = ProviderContainer();
    addTearDown(badKind.dispose);
    expect(badKind.read(r9ComposerProvider), isNull);
  });

  test('a confirmed replacement clears the old draft on disk', () async {
    final first = ProviderContainer();
    addTearDown(first.dispose);
    final notifier = first.read(r9ComposerProvider.notifier);
    notifier.open(
      const R9ComposerSeed(kind: R9ComposerKind.todo, title: '旧草稿'),
      now: DateTime(2026, 12, 26, 9),
    );
    await Future<void>.delayed(Duration.zero);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('r9_composer_draft'), isNotNull);

    // Discard and start an empty event draft: nothing is persisted, so the old
    // to-do draft must not come back after a restart.
    notifier.open(
      const R9ComposerSeed(kind: R9ComposerKind.event).confirmReplace(),
      now: DateTime(2026, 12, 26, 9, 5),
    );
    await Future<void>.delayed(Duration.zero);
    expect(prefs.getString('r9_composer_draft'), isNull);

    final second = ProviderContainer();
    addTearDown(second.dispose);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(second.read(r9ComposerProvider), isNull);
  });

  test('an untouched capture carrying only its landing date is not content', () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final notifier = container.read(r9ComposerProvider.notifier);
    notifier.open(
      R9ComposerSeed(
        kind: R9ComposerKind.todo,
        capture: true,
        captureDate: DateTime(2026, 12, 27),
        due: DateTime(2026, 12, 27),
      ),
      now: DateTime(2026, 12, 27, 9),
    );
    await Future<void>.delayed(Duration.zero);
    final prefs = await SharedPreferences.getInstance();
    expect(container.read(r9ComposerProvider)!.hasContent, isFalse);
    expect(prefs.getString('r9_composer_draft'), isNull);

    // A new Event entry replaces that empty capture instead of merging into it.
    notifier.open(
      const R9ComposerSeed(
        kind: R9ComposerKind.event,
        date: null,
        fresh: true,
      ),
      now: DateTime(2026, 12, 27, 9, 5),
    );
    final draft = container.read(r9ComposerProvider)!;
    expect(draft.kind, R9ComposerKind.event);
    expect(draft.capture, isFalse);
    expect(draft.title, isEmpty);
  });

  test('a capture whose landing date the user moved is content', () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final notifier = container.read(r9ComposerProvider.notifier);
    notifier.open(
      R9ComposerSeed(
        kind: R9ComposerKind.todo,
        capture: true,
        captureDate: DateTime(2026, 12, 27),
        due: DateTime(2026, 12, 27),
      ),
      now: DateTime(2026, 12, 27, 9),
    );
    notifier.update((d) => d.copyWith(due: DateTime(2026, 12, 28)));
    expect(container.read(r9ComposerProvider)!.hasContent, isTrue);
  });

  test(
    'an untouched capture resets to a new L0 landing date without persisting',
    () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final notifier = container.read(r9ComposerProvider.notifier);
      final prefs = await SharedPreferences.getInstance();

      notifier.open(
        R9ComposerSeed(
          kind: R9ComposerKind.todo,
          capture: true,
          captureDate: DateTime(2026, 12, 27),
          due: DateTime(2026, 12, 27),
        ),
        now: DateTime(2026, 12, 27, 9),
      );
      await Future<void>.delayed(Duration.zero);
      expect(prefs.getString('r9_composer_draft'), isNull);

      notifier.open(
        R9ComposerSeed(
          kind: R9ComposerKind.todo,
          capture: true,
          captureDate: DateTime(2026, 12, 28),
          due: DateTime(2026, 12, 28),
        ),
        now: DateTime(2026, 12, 27, 9, 5),
      );
      await Future<void>.delayed(Duration.zero);
      final moved = container.read(r9ComposerProvider)!;
      expect(moved.capture, isTrue);
      expect(moved.captureDate, DateTime(2026, 12, 28));
      expect(moved.due, DateTime(2026, 12, 28));
      expect(moved.hasContent, isFalse);
      expect(prefs.getString('r9_composer_draft'), isNull);

      notifier.open(
        const R9ComposerSeed(kind: R9ComposerKind.todo, capture: true),
        now: DateTime(2026, 12, 27, 9, 10),
      );
      await Future<void>.delayed(Duration.zero);
      final unscheduled = container.read(r9ComposerProvider)!;
      expect(unscheduled.capture, isTrue);
      expect(unscheduled.captureDate, isNull);
      expect(unscheduled.due, isNull);
      expect(unscheduled.hasContent, isFalse);
      expect(prefs.getString('r9_composer_draft'), isNull);
    },
  );

  test(
    'an untouched capture resets to a same-kind L2 todo seed with all fields',
    () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final notifier = container.read(r9ComposerProvider.notifier);
      final prefs = await SharedPreferences.getInstance();

      notifier.open(
        R9ComposerSeed(
          kind: R9ComposerKind.todo,
          capture: true,
          captureDate: DateTime(2026, 12, 27),
          due: DateTime(2026, 12, 27),
        ),
        now: DateTime(2026, 12, 27, 9),
      );

      notifier.open(
        R9ComposerSeed(
          kind: R9ComposerKind.todo,
          date: DateTime(2026, 12, 28),
          due: DateTime(2026, 12, 28, 15),
          dueHasTime: true,
          priority: 3,
          tags: const [1, 2],
          notes: 'abc',
          repeatRule: 'FREQ=WEEKLY',
          more: true,
        ),
        now: DateTime(2026, 12, 27, 9, 5),
      );
      await Future<void>.delayed(Duration.zero);

      final draft = container.read(r9ComposerProvider)!;
      expect(draft.kind, R9ComposerKind.todo);
      expect(draft.capture, isFalse);
      expect(draft.captureResumed, isFalse);
      expect(draft.captureDate, isNull);
      expect(draft.more, isTrue);
      expect(draft.due, DateTime(2026, 12, 28, 15));
      expect(draft.dueHasTime, isTrue);
      expect(draft.priority, 3);
      expect(draft.tags, [1, 2]);
      expect(draft.notes, 'abc');
      expect(draft.repeatRule, 'FREQ=WEEKLY');
      expect(draft.hasContent, isTrue);
      expect(prefs.getString('r9_composer_draft'), isNotNull);
    },
  );

  test(
    'an empty event draft resets to a new event date',
    () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final notifier = container.read(r9ComposerProvider.notifier);

      notifier.open(
        R9ComposerSeed(kind: R9ComposerKind.event, date: DateTime(2026, 12, 27)),
        now: DateTime(2026, 12, 26, 9),
      );
      expect(
        container.read(r9ComposerProvider)!.eventStart,
        DateTime(2026, 12, 27, 9),
      );

      notifier.open(
        R9ComposerSeed(kind: R9ComposerKind.event, date: DateTime(2026, 12, 29)),
        now: DateTime(2026, 12, 26, 9, 5),
      );
      final draft = container.read(r9ComposerProvider)!;
      expect(draft.kind, R9ComposerKind.event);
      expect(draft.eventStart, DateTime(2026, 12, 29, 9));
      expect(draft.eventEnd, DateTime(2026, 12, 29, 10));
    },
  );

  test(
    'plain unit tests without a SharedPreferences mock do not throw',
    () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final notifier = container.read(r9ComposerProvider.notifier);
      notifier.open(
        const R9ComposerSeed(kind: R9ComposerKind.event, title: '无 mock 草稿'),
        now: DateTime(2026, 12, 26, 9),
      );
      notifier.close();
      await Future<void>.delayed(Duration.zero);
      notifier.update((d) => d.copyWith(title: 'ignored'));
      expect(container.read(r9ComposerProvider), isNull);
    },
  );
}
