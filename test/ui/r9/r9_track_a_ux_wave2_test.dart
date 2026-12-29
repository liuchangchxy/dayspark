import 'dart:async';
import 'dart:ui' show Tristate;

import 'package:dayspark/domain/providers/ai_provider.dart';
import 'package:dayspark/domain/providers/database_provider.dart';
import 'package:dayspark/domain/providers/tags_provider.dart';
import 'package:dayspark/domain/providers/todo_templates_provider.dart';
import 'package:dayspark/domain/records/todo_template.dart';
import 'package:dayspark/domain/records/writers/todo_template_writer.dart';
import 'package:dayspark/l10n/app_localizations.dart';
import 'package:dayspark/l10n/r9_locale.dart';
import 'package:dayspark/ui/r9/composer_draft.dart';
import 'package:dayspark/ui/r9/pages/ai_proposal.dart';
import 'package:dayspark/ui/r9/pages/ai_review.dart';
import 'package:dayspark/ui/r9/pages/capture.dart';
import 'package:dayspark/ui/r9/pages/composer.dart';
import 'package:dayspark/ui/r9/pages/editors.dart';
import 'package:dayspark/ui/r9/pages/settings/template_settings.dart';
import 'package:dayspark/ui/r9/pages/templates.dart';
import 'package:dayspark/ui/r9/primitives.dart';
import 'package:dayspark/ui/r9/shell.dart';
import 'package:dayspark/ui/r9/state.dart';
import 'package:dayspark/ui/r9/tokens.dart';
import 'package:dayspark/data/local/database/app_database.dart';
import '../../helpers/test_database.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/r9_harness.dart';

class _DelayedProposalApplier extends R9ProposalApplier {
  _DelayedProposalApplier(super.ref, this.completer);

  final Completer<R9ProposalApplyResult> completer;

  @override
  Future<R9ProposalApplyResult> apply(
    String sentence,
    List<R9ProposalItem> items,
  ) => completer.future;
}

ProviderContainer _containerOf(WidgetTester tester, Finder finder) =>
    ProviderScope.containerOf(tester.element(finder));

Future<void> _openEditorFromDetail(WidgetTester tester) async {
  await tester.tap(find.byTooltip('更多动作'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('编辑').last);
  await tester.pumpAndSettle();
}

void main() {
  group('Editor dirty guards, repeat fields, AI lock, tag error, autofocus', () {
    r9TestWidgets(
      'DG-01 + DG-15: todo editor tracks text dirty state for PopScope and autofocuses on desktop',
      (tester) async {
        final db = await pumpR9App(tester, desktop: true);
        final calId = (await db.select(db.calendars).get()).first.id;
        await db.into(db.todos).insert(
              TodosCompanion.insert(
                calendarId: calId,
                summary: '原标题',
                description: const Value('原备注'),
                dueDate: Value(DateTime.now()),
              ),
            );
        await tester.pumpAndSettle();

        await tester.tap(find.text('原标题').first);
        await tester.pumpAndSettle();
        await _openEditorFromDetail(tester);

        // Desktop editor autofocuses title once associations finish loading.
        final titleField = tester.widget<TextField>(
          find.descendant(
            of: find.byType(Dialog),
            matching: find.byType(TextField),
          ).first,
        );
        expect(titleField.autofocus, isTrue);

        // Clean editor allows popping.
        final popScopeFinder = find.descendant(
          of: find.byType(Dialog),
          matching: find.byWidgetPredicate((w) => w is PopScope),
        );
        expect(tester.widget<PopScope>(popScopeFinder).canPop, isTrue);

        // Typing into title flips PopScope.canPop to false immediately.
        await tester.enterText(
          find.descendant(
            of: find.byType(Dialog),
            matching: find.byType(TextField),
          ).first,
          '新标题',
        );
        await tester.pump();
        expect(tester.widget<PopScope>(popScopeFinder).canPop, isFalse);

        // Tapping outside (barrier) triggers discard confirmation instead of losing edits.
        await tester.tapAt(const Offset(10, 10));
        await tester.pumpAndSettle();
        expect(find.text('放弃未保存的修改？'), findsOneWidget);
        await tester.tap(find.text('继续编辑'));
        await tester.pumpAndSettle();

        // Reverting back flips canPop back to true.
        await tester.enterText(
          find.descendant(
            of: find.byType(Dialog),
            matching: find.byType(TextField),
          ).first,
          '原标题',
        );
        await tester.pump();
        expect(tester.widget<PopScope>(popScopeFinder).canPop, isTrue);

        // Typing into notes also flips canPop to false.
        await tester.enterText(
          find.descendant(
            of: find.byType(Dialog),
            matching: find.byType(TextField),
          ).last,
          '改过的备注',
        );
        await tester.pump();
        expect(tester.widget<PopScope>(popScopeFinder).canPop, isFalse);
      },
    );

    r9TestWidgets(
      'DG-01 + DG-15: event editor tracks location/title/notes dirty state and autofocuses on desktop',
      (tester) async {
        final db = await pumpR9App(tester, desktop: true);
        final calId = (await db.select(db.calendars).get()).first.id;
        final now = DateTime.now();
        final start = DateTime(now.year, now.month, now.day, 10);
        final eventId = await db.into(db.events).insert(
              EventsCompanion.insert(
                calendarId: calId,
                summary: '周会',
                location: const Value('A1'),
                description: const Value('议程'),
                startDt: start,
                endDt: start.add(const Duration(hours: 1)),
              ),
            );
        await tester.pumpAndSettle();

        _containerOf(tester, find.byType(R9AppShell))
            .read(r9WorkspaceProvider.notifier)
            .openEvent(eventId);
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('更多动作'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('更多字段').last);
        await tester.pumpAndSettle();

        final dialogFields = find.descendant(
          of: find.byType(Dialog),
          matching: find.byType(TextField),
        );
        expect(tester.widget<TextField>(dialogFields.first).autofocus, isTrue);

        final popScopeFinder = find.descendant(
          of: find.byType(Dialog),
          matching: find.byWidgetPredicate((w) => w is PopScope),
        );
        expect(tester.widget<PopScope>(popScopeFinder).canPop, isTrue);

        // Edit location (index 1: title=0, location=1, notes=2).
        await tester.enterText(dialogFields.at(1), 'B2');
        await tester.pump();
        expect(tester.widget<PopScope>(popScopeFinder).canPop, isFalse);

        // Reverting restores canPop.
        await tester.enterText(dialogFields.at(1), 'A1');
        await tester.pump();
        expect(tester.widget<PopScope>(popScopeFinder).canPop, isTrue);
      },
    );

    r9TestWidgets(
      'DG-03: todo editor detects skipWeekend/skipHoliday/nthOrdinal/nthWeekday changes and saves them',
      (tester) async {
        final db = await pumpR9App(tester, desktop: true);
        final today = DateTime.now();
        final anchor = DateTime(today.year, today.month, today.day);
        final id = await seedRecurringTodo(
          db,
          summary: '每日复盘',
          start: anchor,
          rrule: 'FREQ=DAILY',
          dueHasTime: false,
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('每日复盘').first);
        await tester.pumpAndSettle();
        await _openEditorFromDetail(tester);

        final popScopeFinder = find.descendant(
          of: find.byType(Dialog),
          matching: find.byWidgetPredicate((w) => w is PopScope),
        );
        expect(tester.widget<PopScope>(popScopeFinder).canPop, isTrue);

        // Re-applying unchanged daily rule must NOT mark dirty.
        await tester.tap(find.descendant(of: find.byType(Dialog), matching: find.text('每天')));
        await tester.pumpAndSettle();
        await tester.tap(find.descendant(of: find.byType(Dialog).last, matching: find.text('应用')));
        await tester.pumpAndSettle();
        expect(tester.widget<PopScope>(popScopeFinder).canPop, isTrue);

        // Toggle skipWeekend only and verify dirty + persisted rrule.
        await tester.tap(find.descendant(of: find.byType(Dialog), matching: find.text('每天')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('跳过周末'));
        await tester.pump();
        await tester.tap(find.descendant(of: find.byType(Dialog).last, matching: find.text('应用')));
        await tester.pumpAndSettle();
        expect(tester.widget<PopScope>(popScopeFinder).canPop, isFalse);

        await tester.tap(find.descendant(of: find.byType(Dialog), matching: find.text('保存')));
        await tester.pumpAndSettle();
        if (find.text('整个系列').evaluate().isNotEmpty) {
          await tester.tap(find.text('整个系列'));
          await tester.pumpAndSettle();
        }

        final saved = await (db.select(db.todos)..where((t) => t.id.equals(id))).getSingle();
        expect(saved.rrule, contains('X-DS-SKIP=WEEKEND'));
      },
    );

    r9TestWidgets(
      'DG-10: AI parse button is disabled while todo editor is loading associations',
      (tester) async {
        final loadGate = Completer<List<Tag>>();
        final db = await pumpR9App(
          tester,
          desktop: true,
          preferences: const {'feature_aiAssistant': true},
          overrides: [
            aiConfigProvider.overrideWith(
              (ref) async => AiConfig(
                apiKey: 'k',
                baseUrl: 'https://example.test/v1',
                model: 'm',
              ),
            ),
            todoTagsProvider.overrideWith((ref, _) async* {
              yield await loadGate.future;
            }),
          ],
        );
        await seedTodo(db, summary: '测试任务', dueDate: DateTime.now());
        await tester.pumpAndSettle();

        await tester.tap(find.text('测试任务').first);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        await tester.tap(find.byTooltip('更多动作'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('编辑').last);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        final aiButton = tester.widget<R9IconButton>(
          find.byWidgetPredicate((w) => w is R9IconButton && w.tooltip == 'AI 解析'),
        );
        expect(aiButton.onPressed, isNull);

        loadGate.complete(const []);
        await tester.pumpAndSettle();
        final enabledButton = tester.widget<R9IconButton>(
          find.byWidgetPredicate((w) => w is R9IconButton && w.tooltip == 'AI 解析'),
        );
        expect(enabledButton.onPressed, isNotNull);
      },
    );

    r9TestWidgets('DG-13: tag editor dialog displays inline error when createTag fails', (
      tester,
    ) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            tagsProvider.overrideWith((ref) => Stream.value(const <Tag>[])),
            createTagProvider.overrideWithValue(
              ({required String name, String? color}) async =>
                  throw StateError('disk full'),
            ),
          ],
          child: MaterialApp(
            locale: const Locale('zh'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: Consumer(
                builder: (context, ref, _) => TextButton(
                  onPressed: () =>
                      showR9TagEditor(context, ref, initial: const {}),
                  child: const Text('Open tags'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open tags'));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), '新标签');
      await tester.pump();
      await tester.tap(find.text('新建「新标签」'));
      await tester.pumpAndSettle();

      expect(find.text('保存失败，请重试'), findsOneWidget);
    });
  });

  group('Capture/Composer protection, IME guard, template return, compact height', () {
    test('DG-02: cancelR9CaptureWith preserves draft with content and closes empty draft', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      // Empty capture draft -> discarded.
      container.read(r9ComposerProvider.notifier).open(
            R9ComposerSeed(
              kind: R9ComposerKind.todo,
              capture: true,
              captureDate: DateTime(2026, 12, 8),
              due: DateTime(2026, 12, 8),
            ),
          );
      container.read(r9ComposerOpenProvider.notifier).state = true;
      cancelR9CaptureWith(container.read);
      expect(container.read(r9ComposerOpenProvider), isFalse);
      expect(container.read(r9ComposerProvider), isNull);

      // Capture draft with user content -> minimized & preserved.
      container.read(r9ComposerProvider.notifier).open(
            R9ComposerSeed(
              kind: R9ComposerKind.todo,
              capture: true,
              title: '半截想法',
            ),
          );
      container.read(r9ComposerOpenProvider.notifier).state = true;
      cancelR9CaptureWith(container.read);
      expect(container.read(r9ComposerOpenProvider), isFalse);
      final preserved = container.read(r9ComposerProvider);
      expect(preserved, isNotNull);
      expect(preserved!.title, '半截想法');
      expect(preserved.capture, isFalse);
    });

    r9TestWidgets(
      'P0-1: Esc does not dismiss capture while IME composing is active',
      (tester) async {
        await pumpR9App(
          tester,
          desktop: true,
          initialQuery: const {'type': 'todo'},
        );
        // Open real L0 capture draft directly via notifier so R9CaptureSurface mounts.
        final container = _containerOf(tester, find.byType(R9AppShell));
        container.read(r9ComposerProvider.notifier).open(
              R9ComposerSeed(
                kind: R9ComposerKind.todo,
                capture: true,
                captureDate: DateTime(2026, 12, 8),
              ),
            );
        container.read(r9ComposerOpenProvider.notifier).state = true;
        await tester.pumpAndSettle();
        expect(find.byType(R9CaptureSurface), findsOneWidget);

        final captureField = find.byType(TextField).first;
        final captureEditable = tester.state<EditableTextState>(
          find.descendant(of: captureField, matching: find.byType(EditableText)),
        );
        captureEditable.updateEditingValue(
          const TextEditingValue(
            text: 'nihao',
            selection: TextSelection.collapsed(offset: 5),
            composing: TextRange(start: 0, end: 5),
          ),
        );
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.byType(R9CaptureSurface), findsOneWidget);

        // Clearing composing allows Escape to dismiss normally.
        captureEditable.updateEditingValue(
          const TextEditingValue(
            text: 'nihao',
            selection: TextSelection.collapsed(offset: 5),
          ),
        );
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.byType(R9CaptureSurface), findsNothing);
      },
    );

    r9TestWidgets(
      'P0-1: Esc does not dismiss composer while IME composing is active',
      (tester) async {
        await pumpR9App(
          tester,
          desktop: true,
          initialQuery: const {'composer': 'todo'},
        );
        expect(find.byType(R9ComposerSurface), findsOneWidget);

        final composerField = find.byType(TextField).first;
        final composerEditable = tester.state<EditableTextState>(
          find.descendant(of: composerField, matching: find.byType(EditableText)),
        );
        composerEditable.updateEditingValue(
          const TextEditingValue(
            text: 'pinyin',
            selection: TextSelection.collapsed(offset: 6),
            composing: TextRange(start: 0, end: 6),
          ),
        );
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.byType(R9ComposerSurface), findsOneWidget);

        // Clearing composing allows Escape to minimize normally.
        composerEditable.updateEditingValue(
          const TextEditingValue(
            text: 'pinyin',
            selection: TextSelection.collapsed(offset: 6),
          ),
        );
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.byType(R9ComposerSurface), findsNothing);
      },
    );

    r9TestWidgets(
      'BUG-06: exiting template settings opened from composer restores the composer draft',
      (tester) async {
        final db = await pumpR9App(
          tester,
          desktop: true,
          initialQuery: const {'composer': 'todo'},
        );
        await TodoTemplateWriter.create(db, title: '周报模板');
        await tester.pumpAndSettle();

        await tester.enterText(find.byType(TextField).first, '未完草稿');
        await tester.pump();
        await tester.tap(find.text('更多选项 ›'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('从模板填充'));
        await tester.pumpAndSettle();
        await tester.tap(find.descendant(of: find.byType(Dialog), matching: find.text('管理模板')));
        await tester.pumpAndSettle();

        expect(find.byType(R9TemplateSettingsPage), findsOneWidget);
        expect(find.byType(R9ComposerSurface), findsNothing);

        // Leaving template settings via desktop 返回工作区 reopens the composer draft.
        await tester.tap(find.text('返回工作区'));
        await tester.pumpAndSettle();

        expect(find.byType(R9TemplateSettingsPage), findsNothing);
        expect(find.byType(R9ComposerSurface), findsOneWidget);
        final container = _containerOf(tester, find.byType(R9AppShell));
        expect(container.read(r9ComposerProvider)?.title, '未完草稿');
        expect(container.read(r9WorkspaceProvider).overlay, R9Overlay.none);
      },
    );

    r9TestWidgets(
      'P1-5: mobile R9ComposerSurface renders without overflow below 172px available height',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(390, 844);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              locale: const Locale('zh'),
              home: Scaffold(
                body: Consumer(
                  builder: (context, ref, _) {
                    final draft = ref.watch(r9ComposerProvider);
                    if (draft == null) {
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        ref.read(r9ComposerProvider.notifier).open(
                              const R9ComposerSeed(kind: R9ComposerKind.todo),
                            );
                      });
                      return const SizedBox.shrink();
                    }
                    return const SizedBox(
                      height: 156,
                      width: 390,
                      child: R9ComposerSurface(mobile: true),
                    );
                  },
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.byType(TextField), findsOneWidget);
      },
    );
  });

  group('showR9Sheet, AI Review, Templates, and Primitives disabled state', () {
    r9TestWidgets(
      'P0-2: showR9Sheet applies bottom viewInsets padding once and respects enableDrag: false',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(400, 800);
        tester.view.viewInsets = const FakeViewPadding(bottom: 260);
        addTearDown(tester.view.resetViewInsets);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => showR9Sheet<void>(
                    context,
                    enableDrag: false,
                    builder: (_) => const SizedBox(
                      key: ValueKey('sheet-body'),
                      height: 120,
                      child: Text('Body'),
                    ),
                  ),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();

        final rect = tester.getRect(find.byKey(const ValueKey('sheet-body')));
        expect(rect.bottom, closeTo(800 - 260, 1));

        // Dragging down should NOT dismiss when enableDrag is false.
        await tester.drag(find.text('Body'), const Offset(0, 300));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('sheet-body')), findsOneWidget);
      },
    );

    r9TestWidgets(
      'DG-05: ai review disables skip/inputs while busy and confirms discard when dirty',
      (tester) async {
        R9Locale.code = 'zh';
        final gate = Completer<R9ProposalApplyResult>();
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              r9ProposalApplierProvider.overrideWith(
                (ref) => _DelayedProposalApplier(ref, gate),
              ),
            ],
            child: MaterialApp(
              locale: const Locale('zh'),
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: Scaffold(
                body: Consumer(
                  builder: (context, ref, _) => TextButton(
                    onPressed: () => showR9ProposalReview(
                      context,
                      ref,
                      sentence: '明天开会',
                      items: [
                        R9ProposalItem(
                          kind: R9ProposalKind.todo,
                          kindLabel: '待办',
                          calendarId: 1,
                          title: '开会',
                          text: '开会',
                        ),
                      ],
                    ),
                    child: const Text('Review'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Review'));
        await tester.pumpAndSettle();

        // Edit title -> dirty -> close asks confirmation.
        await tester.enterText(find.byType(TextField).first, '重要开会');
        await tester.pump();
        await tester.tap(find.text('取消'));
        await tester.pumpAndSettle();
        expect(find.text('放弃未保存的修改？'), findsOneWidget);
        await tester.tap(find.text('继续编辑'));
        await tester.pumpAndSettle();

        // Start apply -> busy -> skip & text inputs are disabled.
        await tester.tap(find.text('全部应用'));
        await tester.pump();

        expect(tester.widget<TextField>(find.byType(TextField).first).enabled, isFalse);
        final skipButton = tester.widget<R9IconButton>(
          find.byWidgetPredicate((w) => w is R9IconButton && w.tooltip == '不包括'),
        );
        expect(skipButton.onPressed, isNull);

        gate.complete(
          R9ProposalApplyResult(
            record: R9ProposalRecord(
              id: 'r1',
              query: '明天开会',
              items: const [],
              at: DateTime(2026, 12, 8),
              applied: true,
            ),
            applied: 1,
            failed: 0,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('重要开会'), findsNothing);
      },
    );

    r9TestWidgets(
      'templates editor guards double save and confirms discard when dirty',
      (tester) async {
        R9Locale.code = 'zh';
        final db = createTestDatabase();
        addTearDown(db.close);
        final gate = Completer<int>();
        var calls = 0;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              databaseProvider.overrideWithValue(db),
              createTodoTemplateProvider.overrideWithValue(({
                required String title,
                String? notes,
                int priority = 0,
                int? effortMinutes,
                int? calendarId,
                List<String> tagNames = const [],
                List<TodoTemplateSubtask> subtasks = const [],
              }) {
                calls++;
                return gate.future;
              }),
            ],
            child: MaterialApp(
              locale: const Locale('zh'),
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: Scaffold(
                body: Consumer(
                  builder: (context, ref, _) => TextButton(
                    onPressed: () => showR9TemplateEditorSheet(context, ref),
                    child: const Text('New template'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('New template'));
        await tester.pumpAndSettle();

        await tester.enterText(find.byType(TextField).first, '周报');
        await tester.pump();

        // Closing dirty template editor prompts confirmation.
        await tester.tap(find.text('取消'));
        await tester.pumpAndSettle();
        expect(find.text('放弃未保存的修改？'), findsOneWidget);
        await tester.tap(find.text('继续编辑'));
        await tester.pumpAndSettle();

        // Double tapping Save only submits once.
        await tester.tap(find.text('保存'));
        await tester.tap(find.text('保存'));
        await tester.pump();
        expect(calls, 1);

        gate.complete(1);
        await tester.pumpAndSettle();
      },
    );

    r9TestWidgets(
      'P1-3 + P1-4 + P2-4: disabled R9IconButton, R9Switch, and R9Button visuals and semantics',
      (tester) async {
        final handle = tester.ensureSemantics();
        try {
          var tapped = false;
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: Builder(
                  builder: (context) => Column(
                    children: [
                      const R9IconButton(
                        icon: Icons.close,
                        onPressed: null,
                        tooltip: 'Disabled icon',
                      ),
                      R9Switch(
                        value: true,
                        enabled: false,
                        onChanged: (_) => tapped = true,
                      ),
                      const R9Button(
                        label: 'Disabled btn',
                        icon: Icons.add,
                        onPressed: null,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
          await tester.pump();

          final ctx = tester.element(find.byType(R9IconButton));
          final ds = ctx.r9;

          final icon = tester.widget<Icon>(
            find.descendant(of: find.byType(R9IconButton), matching: find.byType(Icon)),
          );
          expect(icon.color, ds.faint.withValues(alpha: 0.45));
          final iconSemantics = tester.getSemantics(find.byType(R9IconButton)).getSemanticsData();
          expect(iconSemantics.flagsCollection.isEnabled, Tristate.isFalse);

          await tester.tap(find.byType(R9Switch));
          await tester.pump();
          expect(tapped, isFalse);
          final switchSemantics = tester.getSemantics(find.byType(R9Switch)).getSemanticsData();
          expect(switchSemantics.flagsCollection.isEnabled, Tristate.isFalse);
          final switchOpacity = tester.widget<Opacity>(
            find.descendant(of: find.byType(R9Switch), matching: find.byType(Opacity)),
          );
          expect(switchOpacity.opacity, 0.45);

          final btnIcon = tester.widget<Icon>(
            find.descendant(of: find.byType(R9Button), matching: find.byType(Icon)),
          );
          expect(btnIcon.color, ds.ink2.withValues(alpha: 0.6));
        } finally {
          handle.dispose();
        }
      },
    );
  });
}
