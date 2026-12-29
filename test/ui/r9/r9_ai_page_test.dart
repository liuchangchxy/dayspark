import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/ui/r9/pages/ai_page.dart';
import 'package:dayspark/ui/r9/pages/settings_page.dart';
import 'package:dayspark/ui/r9/shell.dart';
import 'package:dayspark/ui/r9/state.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/r9_harness.dart';

/// The AI surface is not a chat box: one sentence becomes reviewable items,
/// nothing is written until Apply, the history records what really landed, and
/// Undo removes exactly that batch (me.js propose/review/applyProposal/U46).
void main() {
  Future<void> openAi(WidgetTester tester) async {
    await tester.tap(find.text('AI'));
    await tester.pumpAndSettle();
  }

  Future<void> generate(WidgetTester tester, String sentence) async {
    await tester.enterText(find.byType(TextField).first, sentence);
    await tester.pump();
    await tester.tap(find.text('Generate proposal'));
    await tester.pumpAndSettle();
  }

  r9TestWidgets('AI configuration opens from the chat tab header', (
    tester,
  ) async {
    await pumpR9App(
      tester,
      locale: const Locale('en'),
      preferences: const {'feature_aiAssistant': true},
      secureStorage: const {
        'ai_api_key': 'sk-test',
        'ai_base_url': 'https://api.example.com/v1',
        'ai_model': 'demo-model',
      },
    );

    await tester.tap(find.text('Me'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('AI assistant').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Chat'));
    await tester.pumpAndSettle();
    expect(find.text('No conversation yet'), findsOneWidget);

    await tester.tap(find.byTooltip('Configure'));
    await tester.pumpAndSettle();

    expect(find.text('ENDPOINT & MODEL'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'demo-model'), findsOneWidget);
    expect(
      find.widgetWithText(TextField, 'https://api.example.com/v1'),
      findsOneWidget,
    );

    // Back returns to the assistant page, not a settings landing.
    await tester.tap(find.byIcon(Icons.arrow_back).first);
    await tester.pumpAndSettle();
    expect(find.text('Chat'), findsOneWidget);
  });

  r9TestWidgets('desktop top bar always shows the AI entry and Settings configures it', (
    tester,
  ) async {
    await pumpR9App(tester, locale: const Locale('en'), desktop: true);

    // Desktop carries the same global entry as mobile, even before config.
    final entry = find.byKey(const ValueKey('r9-ai-entry'));
    expect(entry, findsOneWidget);
    expect(find.text('AI'), findsOneWidget);
    await tester.tap(entry);
    await tester.pumpAndSettle();
    expect(find.byType(R9AiPage), findsOneWidget);

    final container = ProviderScope.containerOf(
      tester.element(find.byType(R9AppShell)),
    );
    container.read(r9WorkspaceProvider.notifier).closeOverlay();
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('AI assistant').last);
    await tester.pumpAndSettle();
    expect(find.text('Enable AI assistant'), findsOneWidget);
    expect(find.text('ENDPOINT & MODEL'), findsOneWidget);

    // The desktop Settings column's AI item is a primary section: Esc/back
    // closes Settings instead of jumping to the assistant page.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(R9SettingsPage), findsNothing);
    expect(find.byType(R9AiPage), findsNothing);
  });

  r9TestWidgets('AI settings reached from the assistant returns to it on desktop', (
    tester,
  ) async {
    await pumpR9App(tester, locale: const Locale('en'), desktop: true);

    await tester.tap(find.byKey(const ValueKey('r9-ai-entry')));
    await tester.pumpAndSettle();
    expect(find.byType(R9AiPage), findsOneWidget);

    await tester.tap(find.byTooltip('Configure'));
    await tester.pumpAndSettle();
    expect(find.byType(R9SettingsPage), findsOneWidget);
    expect(find.text('ENDPOINT & MODEL'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(R9AiPage), findsOneWidget);
    expect(find.byType(R9SettingsPage), findsNothing);
  });

  r9TestWidgets('saving an AI configuration keeps the master switch untouched', (
    tester,
  ) async {
    await pumpR9App(tester, locale: const Locale('en'), desktop: true);
    expect(find.byKey(const ValueKey('r9-ai-entry')), findsOneWidget);

    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('AI assistant').last);
    await tester.pumpAndSettle();

    // Base URL, API key, model — the key is the second field.
    await tester.enterText(find.byType(TextField).at(1), 'sk-new');
    await tester.pump();
    expect(find.textContaining('The switch above is off'), findsOneWidget);
    await tester.tap(find.text('Save configuration'));
    await tester.pumpAndSettle();

    // The switch stays off: saving must not flip it on behind the user's back.
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('feature_aiAssistant') ?? false, isFalse);
    expect(find.text('AI configuration saved'), findsOneWidget);
    expect(
      find.textContaining('Current: https://api.openai.com/v1'),
      findsOneWidget,
    );

    // Clearing removes the saved config and leaves the switch off too.
    await tester.ensureVisible(find.text('Clear configuration'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Clear configuration'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Clear configuration').last);
    await tester.pumpAndSettle();
    expect(find.text('AI configuration cleared'), findsOneWidget);
    expect(prefs.getBool('feature_aiAssistant') ?? false, isFalse);
    expect(find.textContaining('Current:'), findsNothing);

    final container = ProviderScope.containerOf(
      tester.element(find.byType(R9AppShell)),
    );
    container.read(r9WorkspaceProvider.notifier).closeOverlay();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('r9-ai-entry')), findsOneWidget);
  });

  r9TestWidgets('mobile top-level headers share one AI entry', (tester) async {
    await pumpR9App(
      tester,
      locale: const Locale('en'),
      preferences: const {'feature_aiAssistant': true},
    );
    final entry = find.byKey(const ValueKey('r9-ai-entry'));

    // Every top-level page carries the same entry in its header.
    for (final tab in ['Today', 'To-dos', 'Calendar', 'Me']) {
      await tester.tap(find.text(tab).last);
      await tester.pumpAndSettle();
      expect(entry, findsOneWidget, reason: '$tab header shows the AI entry');
    }

    await tester.tap(entry);
    await tester.pumpAndSettle();
    expect(find.byType(R9AiPage), findsOneWidget);
  });

  r9TestWidgets('AI entry stays reachable while the feature switch is off', (
    tester,
  ) async {
    await pumpR9App(tester, locale: const Locale('en'));
    final entry = find.byKey(const ValueKey('r9-ai-entry'));
    expect(entry, findsOneWidget);
    await tester.tap(find.text('Me'));
    await tester.pumpAndSettle();
    expect(entry, findsOneWidget);
    await tester.tap(entry);
    await tester.pumpAndSettle();
    expect(find.byType(R9AiPage), findsOneWidget);
  });

  r9TestWidgets('a sentence becomes an editable review before any write', (
    tester,
  ) async {
    final db = await pumpR9App(
      tester,
      locale: const Locale('en'),
      desktop: true,
      preferences: const {'feature_aiAssistant': true},
    );

    await openAi(tester);
    expect(find.byType(R9AiPage), findsOneWidget);
    expect(find.text('No proposals yet'), findsOneWidget);

    await generate(tester, 'Write the paper tomorrow at 3pm');

    // Nothing is written by generating; the Review card owns the decision.
    expect(find.text('Confirm proposal'), findsOneWidget);
    expect(await db.select(db.todos).get(), isEmpty);
    expect(find.text('Write the paper'), findsWidgets);

    // The title field is editable before Apply (U163).
    final title = tester.widget<TextField>(
      find.widgetWithText(TextField, 'Write the paper'),
    );
    expect(title.controller?.text, 'Write the paper');

    await tester.tap(find.text('Apply all'));
    await tester.pumpAndSettle();

    final todos = await db.select(db.todos).get();
    expect(todos, hasLength(1));
    expect(todos.single.summary, 'Write the paper');
    expect(find.text('Confirm proposal'), findsNothing);
    // `section-h b` is uppercased in the prototype's CSS.
    expect(find.text('PROPOSAL HISTORY'), findsOneWidget);
  });

  r9TestWidgets('undo removes exactly the batch the proposal created', (
    tester,
  ) async {
    final db = await pumpR9App(
      tester,
      locale: const Locale('en'),
      desktop: true,
      preferences: const {'feature_aiAssistant': true},
    );

    await openAi(tester);
    await generate(tester, 'Write the paper tomorrow at 3pm');
    await tester.tap(find.text('Apply all'));
    await tester.pumpAndSettle();
    expect(await db.select(db.todos).get(), hasLength(1));

    // The history card's Undo proves the row is untouched, then removes it.
    await tester.tap(find.text('Undo').last);
    await tester.pumpAndSettle();

    // Undo is a soft delete: the row leaves every live query.
    final live = await (db.select(
      db.todos,
    )..where((t) => t.deletedAt.isNull())).get();
    expect(live, isEmpty);
    expect(find.text('Proposal undone'), findsOneWidget);
    expect(find.text('Undo'), findsNothing);
  });

  r9TestWidgets('undo refuses once the proposal’s output was edited', (
    tester,
  ) async {
    final db = await pumpR9App(
      tester,
      locale: const Locale('en'),
      desktop: true,
      preferences: const {'feature_aiAssistant': true},
    );

    await openAi(tester);
    await generate(tester, 'Write the paper tomorrow at 3pm');
    await tester.tap(find.text('Apply all'));
    await tester.pumpAndSettle();

    final todo = (await db.select(db.todos).get()).single;
    // A later edit that leaves status, description and children untouched —
    // the exact case the old guard missed.
    await (db.update(db.todos)..where((t) => t.id.equals(todo.id))).write(
      TodosCompanion(
        summary: const Value('Write the paper — final draft'),
        updatedAt: Value(DateTime.now().add(const Duration(minutes: 1))),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Undo').last);
    await tester.pumpAndSettle();

    final live = await (db.select(
      db.todos,
    )..where((t) => t.deletedAt.isNull())).get();
    expect(live.single.summary, 'Write the paper — final draft');
    expect(find.textContaining('has been edited since'), findsOneWidget);
  });

  r9TestWidgets('arrange uses busy-aware slots and effortMinutes', (
    tester,
  ) async {
    final browse = DateTime(2030, 1, 7);
    final db = await pumpR9App(
      tester,
      locale: const Locale('en'),
      desktop: true,
      preferences: {
        'feature_aiAssistant': true,
        'r9_workspace_browse': browse.millisecondsSinceEpoch,
      },
    );
    final calId = (await db.select(db.calendars).get()).first.id;
    await db
        .into(db.todos)
        .insert(
          TodosCompanion.insert(
            calendarId: calId,
            summary: 'Deep work',
            effortMinutes: const Value(120),
          ),
        );
    await db
        .into(db.events)
        .insert(
          EventsCompanion.insert(
            calendarId: calId,
            summary: 'Standup',
            startDt: DateTime(2030, 1, 7, 9),
            endDt: DateTime(2030, 1, 7, 10),
          ),
        );
    await tester.pumpAndSettle();
    await openAi(tester);
    await generate(tester, 'Deep work');

    expect(find.text('Confirm proposal'), findsOneWidget);
    await tester.tap(find.text('Apply all'));
    await tester.pumpAndSettle();

    final allocations = await db.select(db.taskAllocations).get();
    expect(allocations, hasLength(1));
    expect(allocations.single.startAt.toLocal(), DateTime(2030, 1, 7, 10));
    expect(allocations.single.endAt.toLocal(), DateTime(2030, 1, 7, 12));
  });

  r9TestWidgets('arrange Apply refuses a slot that became busy', (tester) async {
    final browse = DateTime(2030, 1, 7);
    final db = await pumpR9App(
      tester,
      locale: const Locale('en'),
      desktop: true,
      preferences: {
        'feature_aiAssistant': true,
        'r9_workspace_browse': browse.millisecondsSinceEpoch,
      },
    );
    final calId = (await db.select(db.calendars).get()).first.id;
    await db
        .into(db.todos)
        .insert(
          TodosCompanion.insert(calendarId: calId, summary: 'Deep work'),
        );
    await db
        .into(db.events)
        .insert(
          EventsCompanion.insert(
            calendarId: calId,
            summary: 'Standup',
            startDt: DateTime(2030, 1, 7, 9),
            endDt: DateTime(2030, 1, 7, 10),
          ),
        );
    await tester.pumpAndSettle();
    await openAi(tester);
    await generate(tester, 'Deep work');

    // The proposed 10:00-11:00 slot becomes occupied before confirmation.
    await db
        .into(db.events)
        .insert(
          EventsCompanion.insert(
            calendarId: calId,
            summary: 'Conflicting meeting',
            startDt: DateTime(2030, 1, 7, 10),
            endDt: DateTime(2030, 1, 7, 11),
          ),
        );
    await tester.tap(find.text('Apply all'));
    await tester.pumpAndSettle();

    expect(await db.select(db.taskAllocations).get(), isEmpty);
  });

  r9TestWidgets('an empty title blocks Apply and explains why', (tester) async {
    final db = await pumpR9App(
      tester,
      locale: const Locale('en'),
      desktop: true,
      preferences: const {'feature_aiAssistant': true},
    );

    await openAi(tester);
    await generate(tester, 'Write the paper tomorrow at 3pm');

    final title = find.widgetWithText(TextField, 'Write the paper');
    await tester.enterText(title, '');
    await tester.pump();
    await tester.tap(find.text('Apply all'));
    await tester.pumpAndSettle();

    expect(find.text('Confirm proposal'), findsOneWidget);
    expect(find.textContaining('A title is required'), findsOneWidget);
    expect(await db.select(db.todos).get(), isEmpty);
  });

  r9TestWidgets('switch off: online shows off while local rules still propose', (
    tester,
  ) async {
    await pumpR9App(tester, locale: const Locale('en'));
    await tester.tap(find.text('Me'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('r9-ai-entry')));
    await tester.pumpAndSettle();
    expect(find.text('Local rules available · Online off'), findsOneWidget);

    // Chat is the gated layer.
    await tester.tap(find.text('Chat'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Online chat is off'), findsOneWidget);

    // Proposals keep working without the switch, offline.
    await tester.tap(find.text('Proposals'));
    await tester.pumpAndSettle();
    await generate(tester, 'Write the paper tomorrow at 3pm');
    expect(find.text('Confirm proposal'), findsOneWidget);
  });

  r9TestWidgets('one configure entry per mode, never two at once', (
    tester,
  ) async {
    await pumpR9App(tester, locale: const Locale('en'), desktop: true);
    await openAi(tester);

    // Proposal mode: only the bottom "Configure" button; no tune icon.
    expect(find.byIcon(Icons.tune), findsNothing);
    expect(find.byTooltip('Configure'), findsOneWidget);

    // Chat mode while off: only the empty-state settings action; no tune icon.
    await tester.tap(find.text('Chat'));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.tune), findsNothing);
    expect(find.byTooltip('Configure'), findsNothing);
    expect(find.text('Open AI settings'), findsOneWidget);

    await tester.tap(find.text('Open AI settings'));
    await tester.pumpAndSettle();
    expect(find.byType(R9SettingsPage), findsOneWidget);
  });

  r9TestWidgets('mobile shows one AI title and one configure entry', (
    tester,
  ) async {
    await pumpR9App(
      tester,
      locale: const Locale('en'),
      preferences: const {'feature_aiAssistant': true},
      secureStorage: const {
        'ai_api_key': 'sk-test',
        'ai_base_url': 'https://api.example.com/v1',
        'ai_model': 'demo-model',
      },
    );

    await tester.tap(find.text('Me'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('r9-ai-entry')));
    await tester.pumpAndSettle();

    expect(find.text('AI assistant'), findsOneWidget);
    expect(find.byIcon(Icons.tune), findsNothing);
    expect(find.byTooltip('Configure'), findsOneWidget);
    expect(
      find.text('Local rules available · Online connected'),
      findsOneWidget,
    );

    // Ready chat keeps its single configure entry in the header.
    await tester.tap(find.text('Chat'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Configure'), findsOneWidget);
    expect(find.byIcon(Icons.tune), findsOneWidget);
    expect(find.text('Local rules available · Online connected'), findsOneWidget);
  });
}
