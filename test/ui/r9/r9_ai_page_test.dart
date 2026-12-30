import 'dart:async';

import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/providers/ai_provider.dart';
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

class _FakeChatNotifier extends AiChatNotifier {
  _FakeChatNotifier(super.ref);

  int sendCalls = 0;
  int retryCalls = 0;
  bool failNext = true;

  @override
  Future<void> sendMessage(String message) async {
    sendCalls++;
    if (failNext) {
      failNext = false;
      state = [
        ...state,
        AiChatMessage(role: 'user', content: message),
        AiChatMessage(role: 'assistant', content: '', isError: true),
      ];
      return;
    }
    state = [
      ...state,
      AiChatMessage(role: 'user', content: message),
      AiChatMessage(role: 'assistant', content: 'Recovered reply for: $message'),
    ];
  }

  @override
  Future<void> retry() async {
    retryCalls++;
    if (state.isEmpty) return;
    final history = state.last.isError
        ? state.sublist(0, state.length - 1)
        : state;
    if (history.isEmpty || history.last.role != 'user') return;
    final lastUser = history.last.content;
    state = history.sublist(0, history.length - 1);
    await sendMessage(lastUser);
  }
}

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
    expect(find.text('Saved configuration'), findsOneWidget);
    expect(find.text('demo-model'), findsOneWidget);
    expect(find.text('Saved (hidden)'), findsOneWidget);
    expect(find.textContaining('api.example.com'), findsWidgets);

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

    expect(find.text('No online model configured'), findsOneWidget);
    expect(find.textContaining('The switch above is off'), findsOneWidget);
    await tester.ensureVisible(find.text('Add configuration'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add configuration'));
    await tester.pumpAndSettle();

    // Base URL, API key, model — the key is the second field.
    await tester.enterText(find.byType(TextField).at(1), 'sk-new');
    await tester.pump();
    await tester.tap(find.text('Save configuration'));
    await tester.pumpAndSettle();

    // The switch stays off: saving must not flip it on behind the user's back.
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('feature_aiAssistant') ?? false, isFalse);
    expect(find.text('Saved configuration'), findsOneWidget);
    expect(find.text('OpenAI · api.openai.com'), findsOneWidget);
    expect(find.text('gpt-4o-mini'), findsOneWidget);
    expect(find.text('sk-new'), findsNothing);

    // Clearing removes the saved config and leaves the switch off too.
    await tester.ensureVisible(find.text('Clear configuration'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Clear configuration'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Clear').last);
    await tester.pumpAndSettle();
    expect(find.text('AI configuration cleared'), findsOneWidget);
    expect(prefs.getBool('feature_aiAssistant') ?? false, isFalse);
    expect(find.text('No online model configured'), findsOneWidget);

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

  r9TestWidgets('unconfigured with switch off shows not configured while local rules still propose', (
    tester,
  ) async {
    await pumpR9App(tester, locale: const Locale('en'));
    await tester.tap(find.text('Me'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('r9-ai-entry')));
    await tester.pumpAndSettle();
    expect(
      find.text('Local rules available · Online not configured'),
      findsOneWidget,
    );
    expect(find.text('Online not configured'), findsOneWidget);
    expect(find.text('Set up'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('r9-ai-saved-model-pill')),
      findsNothing,
    );
    expect(find.text('Turn on'), findsNothing);

    // Chat clearly explains it is not configured (never mislabelled "off").
    await tester.tap(find.text('Chat'));
    await tester.pumpAndSettle();
    expect(find.text('Online chat not configured'), findsOneWidget);
    expect(find.textContaining('No model is configured'), findsOneWidget);
    expect(find.text('Set up'), findsOneWidget);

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

    // Proposal mode (unconfigured): single "Set up" entry with Configure tooltip;
    // no tune icon and no second bottom Configure button.
    expect(find.byIcon(Icons.tune), findsNothing);
    expect(find.byTooltip('Configure'), findsOneWidget);
    expect(find.text('Set up'), findsOneWidget);
    expect(find.text('Configure'), findsNothing);

    // Chat mode while unconfigured: only the empty-state Set up action; no tune icon.
    await tester.tap(find.text('Chat'));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.tune), findsNothing);
    expect(find.byTooltip('Configure'), findsNothing);
    expect(find.text('Set up'), findsOneWidget);

    await tester.tap(find.text('Set up'));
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

    // Enabled + configured opens straight into chat without claiming live connection.
    expect(find.text('AI assistant'), findsOneWidget);
    expect(find.text('No conversation yet'), findsOneWidget);
    expect(find.byKey(const ValueKey('r9-ai-chat-input')), findsOneWidget);
    expect(find.textContaining('demo-model'), findsWidgets);
    expect(find.byTooltip('Configure'), findsOneWidget);
    expect(find.byIcon(Icons.tune), findsOneWidget);
    expect(
      find.text('Local rules available · Online enabled'),
      findsOneWidget,
    );
    expect(find.textContaining('Online connected'), findsNothing);

    // Switching to Proposals drops the header tune icon and keeps the single
    // bottom Configure button plus the configured online pill.
    await tester.tap(find.text('Proposals'));
    await tester.pumpAndSettle();
    expect(find.text('AI assistant'), findsOneWidget);
    expect(find.byIcon(Icons.tune), findsNothing);
    expect(find.byTooltip('Configure'), findsOneWidget);
    expect(find.text('Online configured · demo-model'), findsOneWidget);
    expect(
      find.text('Local rules available · Online enabled'),
      findsOneWidget,
    );
    expect(find.textContaining('Online connected'), findsNothing);
  });

  r9TestWidgets(
    'default desktop entry opens ready chat with model, boundary and examples without auto-send',
    (tester) async {
      await pumpR9App(
        tester,
        locale: const Locale('en'),
        desktop: true,
        preferences: const {'feature_aiAssistant': true},
        secureStorage: const {
          'ai_api_key': 'sk-test',
          'ai_base_url': 'https://api.example.com/v1',
          'ai_model': 'gpt-demo',
        },
      );

      await openAi(tester);

      // Lands directly in ready chat with model & endpoint host visible.
      expect(find.text('No conversation yet'), findsOneWidget);
      expect(find.text('gpt-demo · api.example.com'), findsOneWidget);
      expect(find.text('Online chat · Read-only'), findsOneWidget);
      expect(find.text('Prioritize today'), findsOneWidget);
      expect(find.text('Break down a task'), findsOneWidget);
      expect(find.byKey(const ValueKey('r9-ai-chat-input')), findsOneWidget);
      expect(find.byTooltip('Configure'), findsOneWidget);

      // Tapping an example fills the composer and never sends automatically.
      await tester.tap(find.text('Prioritize today'));
      await tester.pumpAndSettle();
      final input = tester.widget<TextField>(
        find.byKey(const ValueKey('r9-ai-chat-input')),
      );
      expect(
        input.controller?.text,
        'Help me pick the top 3 priorities for today and explain the order.',
      );
      final container = ProviderScope.containerOf(
        tester.element(find.byType(R9AiPage)),
      );
      expect(container.read(aiChatProvider), isEmpty);

      // Editing the draft and tapping another example keeps the draft until
      // the user explicitly taps Replace — still never auto-sending.
      await tester.enterText(
        find.byKey(const ValueKey('r9-ai-chat-input')),
        'My custom draft',
      );
      await tester.pump();
      await tester.tap(find.text('Break down a task'));
      await tester.pumpAndSettle();
      expect(input.controller?.text, 'My custom draft');
      expect(find.text('Current draft kept'), findsOneWidget);
      expect(container.read(aiChatProvider), isEmpty);

      await tester.tap(find.text('Replace'));
      await tester.pumpAndSettle();
      expect(input.controller?.text, contains('Prepare project presentation'));
      expect(container.read(aiChatProvider), isEmpty);
    },
  );

  r9TestWidgets(
    'proposal example chip fills input without generating or writing',
    (tester) async {
      final db = await pumpR9App(
        tester,
        locale: const Locale('en'),
        desktop: true,
      );

      await openAi(tester);
      expect(find.text('On-device · Review before write'), findsOneWidget);
      await tester.tap(find.text('Product review next Monday at 10am'));
      await tester.pumpAndSettle();

      final field = tester.widget<TextField>(find.byType(TextField).first);
      expect(field.controller?.text, 'Product review next Monday at 10am');
      expect(find.text('Confirm proposal'), findsNothing);
      expect(await db.select(db.todos).get(), isEmpty);
      expect(await db.select(db.events).get(), isEmpty);
    },
  );

  r9TestWidgets(
    'disabled switch with saved model shows saved model and turn-on entry on default proposals and chat',
    (tester) async {
      await pumpR9App(
        tester,
        locale: const Locale('en'),
        desktop: true,
        preferences: const {'feature_aiAssistant': false},
        secureStorage: const {
          'ai_api_key': 'sk-test',
          'ai_base_url': 'https://api.example.com/v1',
          'ai_model': 'saved-model',
        },
      );

      await openAi(tester);
      // Default entry lands in Proposals with the distinct saved+off banner.
      expect(find.text('Local rules available · Online off'), findsOneWidget);
      expect(find.text('No proposals yet'), findsOneWidget);
      expect(find.text('Online off'), findsOneWidget);
      expect(
        find.text('Saved · saved-model · api.example.com'),
        findsOneWidget,
      );
      expect(find.text('Turn on'), findsOneWidget);
      expect(find.text('Set up'), findsNothing);
      expect(find.byTooltip('Configure'), findsOneWidget);

      await tester.tap(find.text('Chat'));
      await tester.pumpAndSettle();
      expect(find.text('Online chat is off'), findsOneWidget);
      expect(
        find.textContaining('Model “saved-model” (api.example.com) is already saved'),
        findsOneWidget,
      );
      expect(find.text('Local proposals'), findsOneWidget);
      expect(find.text('Online chat'), findsOneWidget);
      expect(find.text('Turn on'), findsOneWidget);
      expect(find.byIcon(Icons.tune), findsNothing);
    },
  );

  r9TestWidgets(
    'zh default entry: unconfigured with switch off clearly guides setup',
    (tester) async {
      await pumpR9App(
        tester,
        locale: const Locale('zh'),
        desktop: true,
      );
      await tester.tap(find.byKey(const ValueKey('r9-ai-entry')));
      await tester.pumpAndSettle();
      expect(find.text('本地规则可用 · 在线未配置'), findsOneWidget);
      expect(find.text('在线未配置'), findsOneWidget);
      expect(find.text('去配置'), findsOneWidget);
      expect(find.text('去开启'), findsNothing);
      expect(find.byKey(const ValueKey('r9-ai-saved-model-pill')), findsNothing);
      expect(find.textContaining('在线已连接'), findsNothing);
    },
  );

  r9TestWidgets(
    'zh default entry: configured and disabled shows saved model and turn-on action',
    (tester) async {
      await pumpR9App(
        tester,
        locale: const Locale('zh'),
        desktop: true,
        preferences: const {'feature_aiAssistant': false},
        secureStorage: const {
          'ai_api_key': 'sk-test',
          'ai_base_url': 'https://api.example.com/v1',
          'ai_model': 'mock-saved',
        },
      );
      await tester.tap(find.byKey(const ValueKey('r9-ai-entry')));
      await tester.pumpAndSettle();
      expect(find.text('本地规则可用 · 在线已关闭'), findsOneWidget);
      expect(find.text('在线已关闭'), findsOneWidget);
      expect(find.text('已保存 · mock-saved · api.example.com'), findsOneWidget);
      expect(find.text('去开启'), findsOneWidget);
      expect(find.text('去配置'), findsNothing);
      expect(find.textContaining('在线已连接'), findsNothing);
    },
  );

  r9TestWidgets(
    'zh default entry: configured and enabled never claims connected',
    (tester) async {
      await pumpR9App(
        tester,
        locale: const Locale('zh'),
        desktop: true,
        preferences: const {'feature_aiAssistant': true},
        secureStorage: const {
          'ai_api_key': 'sk-test',
          'ai_base_url': 'https://api.example.com/v1',
          'ai_model': 'mock-enabled',
        },
      );
      await tester.tap(find.byKey(const ValueKey('r9-ai-entry')));
      await tester.pumpAndSettle();
      expect(find.text('本地规则可用 · 在线已启用'), findsOneWidget);
      expect(find.text('已配置模型: mock-enabled'), findsOneWidget);
      expect(find.textContaining('在线已连接'), findsNothing);
      expect(find.textContaining('已就绪'), findsNothing);

      // Switching to Proposals shows configured (not connected/ready).
      await tester.tap(find.text('提案'));
      await tester.pumpAndSettle();
      expect(find.text('在线已配置 · mock-enabled'), findsOneWidget);
      expect(find.textContaining('在线已连接'), findsNothing);
      expect(find.textContaining('已就绪'), findsNothing);
    },
  );

  r9TestWidgets(
    'loading resolves to ready chat unless user explicitly chose proposals',
    (tester) async {
      final completer = Completer<AiConfig?>();
      await pumpR9App(
        tester,
        locale: const Locale('en'),
        desktop: true,
        preferences: const {'feature_aiAssistant': true},
        overrides: [
          aiConfigProvider.overrideWith((ref) => completer.future),
        ],
      );

      await tester.tap(find.text('AI'));
      await tester.pump();
      await tester.pump();
      expect(find.text('Loading AI status…'), findsOneWidget);
      expect(
        find.text('Local rules available · Checking online status…'),
        findsOneWidget,
      );

      completer.complete(
        AiConfig(
          apiKey: 'sk-test',
          baseUrl: 'https://api.example.com/v1',
          model: 'late-model',
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('No conversation yet'), findsOneWidget);
      expect(find.text('late-model · api.example.com'), findsOneWidget);
    },
  );

  r9TestWidgets(
    'explicit proposal choice during loading is respected after config loads',
    (tester) async {
      final completer = Completer<AiConfig?>();
      await pumpR9App(
        tester,
        locale: const Locale('en'),
        desktop: true,
        preferences: const {'feature_aiAssistant': true},
        overrides: [
          aiConfigProvider.overrideWith((ref) => completer.future),
        ],
      );

      await tester.tap(find.text('AI'));
      await tester.pump();
      await tester.pump();
      await tester.tap(find.text('Proposals'));
      await tester.pump();

      completer.complete(
        AiConfig(
          apiKey: 'sk-test',
          baseUrl: 'https://api.example.com/v1',
          model: 'late-model',
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('No proposals yet'), findsOneWidget);
      expect(find.text('Online configured · late-model'), findsOneWidget);
      expect(find.text('No conversation yet'), findsNothing);
    },
  );

  r9TestWidgets(
    'config load error shows retry and recovers cleanly',
    (tester) async {
      var attempts = 0;
      await pumpR9App(
        tester,
        locale: const Locale('en'),
        desktop: true,
        preferences: const {'feature_aiAssistant': true},
        overrides: [
          aiConfigProvider.overrideWith((ref) async {
            attempts++;
            if (attempts == 1) {
              throw Exception('storage unavailable');
            }
            return AiConfig(
              apiKey: 'sk-test',
              baseUrl: 'https://api.example.com/v1',
              model: 'recovered-model',
            );
          }),
        ],
      );

      await openAi(tester);
      expect(
        find.text('Local rules available · Online status unavailable'),
        findsOneWidget,
      );
      await tester.tap(find.text('Chat'));
      await tester.pumpAndSettle();
      expect(find.text('Could not load online AI status'), findsOneWidget);

      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(attempts, 2);
      expect(find.text('No conversation yet'), findsOneWidget);
      expect(find.text('recovered-model · api.example.com'), findsOneWidget);
    },
  );

  r9TestWidgets(
    'chat send failure shows inline retry and recovers without losing message',
    (tester) async {
      late _FakeChatNotifier fake;
      await pumpR9App(
        tester,
        locale: const Locale('en'),
        desktop: true,
        preferences: const {'feature_aiAssistant': true},
        secureStorage: const {
          'ai_api_key': 'sk-test',
          'ai_base_url': 'https://api.example.com/v1',
          'ai_model': 'demo-model',
        },
        overrides: [
          aiChatProvider.overrideWith((ref) {
            fake = _FakeChatNotifier(ref);
            return fake;
          }),
        ],
      );

      await openAi(tester);
      await tester.enterText(
        find.byKey(const ValueKey('r9-ai-chat-input')),
        'Summarize my afternoon',
      );
      await tester.pump();
      await tester.tap(find.text('Send'));
      await tester.pumpAndSettle();

      expect(fake.sendCalls, 1);
      expect(find.text('Summarize my afternoon'), findsOneWidget);
      expect(find.text('This message did not go through.'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);

      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(fake.retryCalls, 1);
      expect(
        find.text('Recovered reply for: Summarize my afternoon'),
        findsOneWidget,
      );
      expect(find.text('This message did not go through.'), findsNothing);
    },
  );

  r9TestWidgets(
    'settings round-trip preserves drafts and explicit mode choice',
    (tester) async {
      await pumpR9App(
        tester,
        locale: const Locale('en'),
        desktop: true,
        preferences: const {'feature_aiAssistant': true},
        secureStorage: const {
          'ai_api_key': 'sk-test',
          'ai_base_url': 'https://api.example.com/v1',
          'ai_model': 'demo-model',
        },
      );

      await openAi(tester);
      // Ready chat draft survives Configure → Back without auto-sending.
      await tester.enterText(
        find.byKey(const ValueKey('r9-ai-chat-input')),
        'Keep this chat draft',
      );
      await tester.pump();
      await tester.tap(find.byTooltip('Configure'));
      await tester.pumpAndSettle();
      expect(find.byType(R9SettingsPage), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      final chatField = tester.widget<TextField>(
        find.byKey(const ValueKey('r9-ai-chat-input')),
      );
      expect(chatField.controller?.text, 'Keep this chat draft');
      final container = ProviderScope.containerOf(
        tester.element(find.byType(R9AiPage)),
      );
      expect(container.read(aiChatProvider), isEmpty);

      // Explicit switch to Proposals + proposal draft also survives Settings.
      await tester.tap(find.text('Proposals'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextField).first,
        'Keep proposal draft',
      );
      await tester.pump();
      await tester.tap(find.byTooltip('Configure'));
      await tester.pumpAndSettle();
      expect(find.byType(R9SettingsPage), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('No proposals yet'), findsOneWidget);
      final proposalField = tester.widget<TextField>(
        find.byType(TextField).first,
      );
      expect(proposalField.controller?.text, 'Keep proposal draft');
    },
  );

  r9TestWidgets(
    'configuring from untouched proposal screen returns directly into ready chat',
    (tester) async {
      await pumpR9App(
        tester,
        locale: const Locale('en'),
        desktop: true,
      );

      await openAi(tester);
      expect(find.text('No proposals yet'), findsOneWidget);
      await tester.tap(find.byTooltip('Configure'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Enable AI assistant'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Add configuration'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add configuration'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).at(1), 'sk-configured');
      await tester.pump();
      await tester.ensureVisible(find.text('Save configuration'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save configuration'));
      await tester.pumpAndSettle();

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('No conversation yet'), findsOneWidget);
      expect(find.text('gpt-4o-mini · api.openai.com'), findsOneWidget);
      expect(find.byKey(const ValueKey('r9-ai-chat-input')), findsOneWidget);
    },
  );

  r9TestWidgets(
    'ready chat renders without overflow on short desktop and small phone',
    (tester) async {
      await pumpR9App(
        tester,
        locale: const Locale('en'),
        desktop: true,
        preferences: const {'feature_aiAssistant': true},
        secureStorage: const {
          'ai_api_key': 'sk-test',
          'ai_base_url': 'https://api.example.com/v1',
          'ai_model': 'demo-model-long-name-v2',
        },
      );

      // Short desktop viewport (1024x560)
      tester.view.physicalSize = const Size(1024, 560);
      tester.view.devicePixelRatio = 1.0;
      await tester.pumpAndSettle();
      await openAi(tester);
      expect(find.text('No conversation yet'), findsOneWidget);
      expect(
        tester.getRect(find.byKey(const ValueKey('r9-ai-chat-input'))).bottom,
        lessThanOrEqualTo(560.0),
      );
      expect(tester.takeException(), isNull);

      // Compact phone viewport (360x640)
      tester.view.physicalSize = const Size(360, 640);
      await tester.pumpAndSettle();
      expect(find.text('No conversation yet'), findsOneWidget);
      expect(
        tester.getRect(find.byKey(const ValueKey('r9-ai-chat-input'))).bottom,
        lessThanOrEqualTo(640.0),
      );
      expect(tester.takeException(), isNull);
    },
  );
}
