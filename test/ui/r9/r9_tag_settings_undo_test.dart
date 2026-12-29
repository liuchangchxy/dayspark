import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/providers/tags_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/r9_harness.dart';

void main() {
  r9TestWidgets('deleting a tag and tapping Undo restores tag and both todo/event links', (
    tester,
  ) async {
    final db = await pumpR9App(
      tester,
      desktop: true,
      locale: const Locale('en'),
      initialQuery: const {'open': 'settings', 'section': 'tags'},
    );
    final calId = (await db.select(db.calendars).get()).first.id;
    final tagId = await db
        .into(db.tags)
        .insert(TagsCompanion.insert(name: 'Focus'));
    final todoId = await seedTodo(db, summary: 'Write spec');
    final eventId = await db
        .into(db.events)
        .insert(
          EventsCompanion.insert(
            calendarId: calId,
            summary: 'Design review',
            startDt: DateTime(2026, 6, 10, 14),
            endDt: DateTime(2026, 6, 10, 15),
          ),
        );
    await db
        .into(db.todoTags)
        .insert(TodoTagsCompanion.insert(todoId: todoId, tagId: tagId));
    await db
        .into(db.eventTags)
        .insert(EventTagsCompanion.insert(eventId: eventId, tagId: tagId));
    await tester.pumpAndSettle();

    expect(find.text('Focus'), findsOneWidget);
    expect(find.text('2 items'), findsOneWidget);

    await tester.tap(find.byTooltip('Delete tag'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();

    expect(await db.select(db.tags).get(), isEmpty);
    expect(await db.select(db.todoTags).get(), isEmpty);
    expect(await db.select(db.eventTags).get(), isEmpty);

    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();

    final tags = await db.select(db.tags).get();
    expect(tags, hasLength(1));
    expect(tags.single.name, 'Focus');
    final restoredTagId = tags.single.id;

    final todoLinks = await db.select(db.todoTags).get();
    expect(todoLinks, hasLength(1));
    expect(todoLinks.single.todoId, todoId);
    expect(todoLinks.single.tagId, restoredTagId);

    final eventLinks = await db.select(db.eventTags).get();
    expect(eventLinks, hasLength(1));
    expect(eventLinks.single.eventId, eventId);
    expect(eventLinks.single.tagId, restoredTagId);
  });

  r9TestWidgets('undoing a newly created tag refuses when referenced by an event', (
    tester,
  ) async {
    final db = await pumpR9App(
      tester,
      desktop: true,
      locale: const Locale('en'),
      initialQuery: const {'open': 'settings', 'section': 'tags'},
    );
    final calId = (await db.select(db.calendars).get()).first.id;
    final eventId = await db
        .into(db.events)
        .insert(
          EventsCompanion.insert(
            calendarId: calId,
            summary: 'Milestone meeting',
            startDt: DateTime(2026, 6, 10, 10),
            endDt: DateTime(2026, 6, 10, 11),
          ),
        );
    await tester.pumpAndSettle();

    await tester.tap(find.text('New tag'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'Launch');
    await tester.tap(find.text('Create'));
    await tester.pumpAndSettle();

    final created = (await db.select(db.tags).get()).single;
    expect(created.name, 'Launch');

    final container = ProviderScope.containerOf(
      tester.element(find.text('Launch')),
    );
    await container.read(addTagToEventProvider)(
      eventId: eventId,
      tagId: created.id,
    );

    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();

    // Must refuse deletion because the tag is used by an event.
    expect(await db.select(db.tags).get(), hasLength(1));
    expect(find.textContaining('Launch'), findsWidgets);
  });
}
