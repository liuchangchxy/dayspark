import 'package:dayspark/core/router/app_router.dart';
import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/ui/r9/composer_draft.dart';
import 'package:dayspark/ui/r9/pages/ai_page.dart';
import 'package:dayspark/ui/r9/pages/calendar_page.dart';
import 'package:dayspark/ui/r9/pages/capture.dart';
import 'package:dayspark/ui/r9/pages/composer.dart';
import 'package:dayspark/ui/r9/pages/detail_page.dart';
import 'package:dayspark/ui/r9/pages/search_page.dart';
import 'package:dayspark/ui/r9/pages/todo_page.dart';
import 'package:dayspark/ui/r9/pages/settings_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/r9_harness.dart';
import 'r9_capture_and_tiers_test.dart' show containerOf, quickAddFrom;

/// Widget links are a public contract: native home-screen widgets still send
/// `dayspark://open/…` and `/todo/detail` / `/event/detail` paths. Each one
/// must land on the same capability in the rebuilt shell. Retired legacy
/// routes no longer redirect.
void main() {
  group('widget paths map to the rebuilt surfaces', () {
    Map<String, String> redirect(String path) {
      final location = legacyRedirectForTest(Uri.parse(path));
      expect(location, isNotNull, reason: '$path should redirect');
      return Uri.parse(location!).queryParameters;
    }

    test('widget detail links open the same live record', () {
      expect(redirect('/todo/detail?id=7&occurrence=occ-7'), {
        'tab': '2',
        'open': 'todo',
        'id': '7',
        'occurrence': 'occ-7',
      });
      expect(redirect('/event/detail?id=9&occurrenceStart=2026-01-02T09:00:00'), {
        'tab': '1',
        'open': 'event',
        'id': '9',
        'occurrenceStart': '2026-01-02T09:00:00',
      });
    });

    test('retired legacy routes no longer redirect', () {
      for (final location in [
        '/todo/edit?id=7',
        '/event/edit?id=9',
        '/todo/new?due=2026-01-02&summary=Buy+milk',
        '/event/new?summary=Design+review',
        '/settings?section=tags',
        '/settings?section=account',
        '/tags',
        '/trash',
        '/calendars',
        '/about',
        '/feedback',
        '/search?q=paper',
        '/ai-chat',
        '/account',
        '/me',
      ]) {
        expect(
          legacyRedirectForTest(Uri.parse(location)),
          isNull,
          reason: '$location is a retired route and must not redirect',
        );
      }
    });

    test('widget links keep their existing behaviour', () {
      expect(redirect('dayspark://open/todos?view=inbox'), {
        'tab': '2',
        'view': 'inbox',
      });
      expect(redirect('dayspark://open/calendar?date=2026-01-02'), {
        'tab': '1',
        'date': '2026-01-02',
      });
      expect(
        redirect('dayspark://open/new-todo?date=2026-12-08&summary=Call'),
        containsPair('type', 'todo'),
      );
      expect(
        redirect('dayspark://open/new-event?date=2026-12-08'),
        containsPair('type', 'event'),
      );
      // `/quick-add` is a real route, so the redirect stays out of its way.
      expect(legacyRedirectForTest(Uri.parse('/quick-add?type=event')), isNull);
    });

    test('cold-start initial routes map to shell locations', () {
      // Android reports a cold-start `dayspark://quick-add…` intent only with
      // scheme + host (empty path); the initial location must still be the
      // `/quick-add` route, not `/?date=…` with the host lost.
      final quickAdd = Uri.parse(
        appRouterInitialLocation('dayspark://quick-add?date=2026-12-27'),
      );
      expect(quickAdd.path, '/quick-add');
      expect(quickAdd.queryParameters['date'], '2026-12-27');

      // A widget detail link is not a registered route; the initial location
      // must already be the shell query, not the `/todo/detail` path.
      final todo = Uri.parse(
        appRouterInitialLocation('dayspark://open/todo?id=7'),
      );
      expect(todo.path, '/');
      expect(todo.queryParameters, {
        'tab': '2',
        'open': 'todo',
        'id': '7',
      });
      // Path-only form reported for cold-start ACTION_VIEW on some engines.
      expect(
        Uri.parse(appRouterInitialLocation('/todo?id=7')).queryParameters,
        {'tab': '2', 'open': 'todo', 'id': '7'},
      );
      // A bare launch keeps the default home location.
      expect(appRouterInitialLocation('/'), '/');
      expect(appRouterInitialLocation(''), '/');
    });
  });

  group('the shell applies a deep link', () {
    r9TestWidgets('settings section link opens that section', (tester) async {
      await pumpR9App(
        tester,
        desktop: true,
        initialQuery: const {'open': 'settings', 'section': 'tags'},
      );
      expect(find.byType(R9SettingsPage), findsOneWidget);
      expect(find.text('全部标签'), findsOneWidget);
    });

    r9TestWidgets('ai-chat link lands on the conversation', (tester) async {
      await pumpR9App(
        tester,
        desktop: true,
        preferences: const {'feature_aiAssistant': true},
        initialQuery: const {'open': 'ai', 'aimode': 'chat'},
      );
      expect(find.byType(R9AiPage), findsOneWidget);
      expect(find.textContaining('还没有模型配置'), findsOneWidget);
    });

    r9TestWidgets('a creation link seeds the composer', (tester) async {
      final start = DateTime(2026, 1, 2, 10);
      final end = start.add(const Duration(hours: 1));
      await pumpR9App(
        tester,
        desktop: true,
        initialQuery: {
          'composer': 'event',
          'summary': '设计评审',
          'location': '三楼会议室',
          'start': '${start.millisecondsSinceEpoch}',
          'end': '${end.millisecondsSinceEpoch}',
        },
      );
      expect(find.text('设计评审'), findsWidgets);
      expect(find.text('三楼会议室'), findsWidgets);
    });

    r9TestWidgets('a search link lands with its query painted', (tester) async {
      await pumpR9App(
        tester,
        desktop: true,
        initialQuery: const {'open': 'search', 'q': '论文'},
      );
      final field = tester.widget<TextField>(find.byType(TextField).first);
      expect(field.controller?.text, '论文');
    });

    r9TestWidgets('the tab and view links still select the right page', (
      tester,
    ) async {
      await pumpR9App(
        tester,
        desktop: true,
        initialQuery: const {'tab': '2', 'view': 'all'},
      );
      expect(find.byType(TodoPage), findsOneWidget);
      expect(find.byType(CalendarPage), findsNothing);
    });
  });

  group('non-L0 deep links meet a live draft', () {
    Future<AppDatabase> pumpWithDraft(WidgetTester tester) async {
      final db = await pumpR9App(tester, desktop: true);
      await tester.tap(find.text('记一件事……'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, '旧待办草稿');
      await tester.pump();
      return db;
    }

    r9TestWidgets('event deep link offers replacement', (
      tester,
    ) async {
      final db = await pumpWithDraft(tester);
      await updateR9Query(
        tester,
        db,
        quickAddFrom('dayspark://quick-add?type=event&date=2026-12-08'),
      );
      expect(find.text('现有草稿还在'), findsOneWidget);

      await tester.tap(find.text('放弃旧草稿并新建'));
      await tester.pumpAndSettle();

      expect(find.byType(R9ComposerSurface), findsOneWidget);
      final container = containerOf(tester, find.byType(R9ComposerSurface));
      final draft = container.read(r9ComposerProvider)!;
      expect(draft.kind, R9ComposerKind.event);
      expect(draft.title, isEmpty);
      expect(draft.eventStart, DateTime(2026, 12, 8, 9));
    });

    r9TestWidgets('event deep link respects keep on a live L1 draft', (
      tester,
    ) async {
      final db = await pumpWithDraft(tester);
      await updateR9Query(
        tester,
        db,
        quickAddFrom('dayspark://quick-add?type=event&date=2026-12-08'),
      );
      expect(find.text('现有草稿还在'), findsOneWidget);

      await tester.tap(find.text('保留草稿，继续编辑'));
      await tester.pumpAndSettle();

      expect(find.byType(R9ComposerSurface), findsOneWidget);
      final container = containerOf(tester, find.byType(R9ComposerSurface));
      final draft = container.read(r9ComposerProvider)!;
      expect(draft.kind, R9ComposerKind.todo);
      expect(draft.title, '旧待办草稿');
      expect(draft.capture, isFalse);
    });

    r9TestWidgets(
      'search keep resolves a suspended capture draft to the full composer',
      (tester) async {
        final db = await pumpWithDraft(tester);
        // L0 suspends the live draft with capture flags set.
        await updateR9Query(
          tester,
          db,
          quickAddFrom('dayspark://quick-add?date=2026-12-08'),
        );
        expect(find.byType(R9CaptureSurface), findsOneWidget);
        final container = containerOf(tester, find.byType(R9CaptureSurface));
        expect(container.read(r9ComposerProvider)!.capture, isTrue);
        expect(container.read(r9ComposerProvider)!.captureResumed, isTrue);

        // Navigating to Search hides the surface while keeping capture flags.
        await updateR9Query(tester, db, const {'open': 'search'});
        expect(find.byType(R9SearchPage), findsOneWidget);
        expect(find.byType(R9CaptureSurface), findsNothing);

        await tester.tap(find.text('新建待办').last);
        await tester.pumpAndSettle();
        expect(find.text('现有草稿还在'), findsOneWidget);

        await tester.tap(find.text('保留草稿，继续编辑'));
        await tester.pumpAndSettle();

        expect(find.byType(R9SearchPage), findsNothing);
        expect(find.byType(R9CaptureSurface), findsNothing);
        expect(find.byType(R9ComposerSurface), findsOneWidget);
        final draft = container.read(r9ComposerProvider)!;
        expect(draft.title, '旧待办草稿');
        expect(draft.capture, isFalse);
        expect(draft.captureResumed, isFalse);
        expect(draft.captureDate, isNull);
      },
    );

    r9TestWidgets('keep resolves a capture draft to the full composer', (
      tester,
    ) async {
      final db = await pumpWithDraft(tester);
      // L0 resumes the live draft without replacing it.
      await updateR9Query(
        tester,
        db,
        quickAddFrom('dayspark://quick-add?date=2026-12-08'),
      );
      expect(find.byType(R9CaptureSurface), findsOneWidget);
      final container = containerOf(tester, find.byType(R9CaptureSurface));
      expect(container.read(r9ComposerProvider)!.captureResumed, isTrue);

      await updateR9Query(
        tester,
        db,
        quickAddFrom('dayspark://quick-add?type=event&date=2026-12-08'),
      );
      expect(find.text('现有草稿还在'), findsOneWidget);
      await tester.tap(find.text('保留草稿，继续编辑'));
      await tester.pumpAndSettle();

      expect(find.byType(R9CaptureSurface), findsNothing);
      expect(find.byType(R9ComposerSurface), findsOneWidget);
      final draft = container.read(r9ComposerProvider)!;
      expect(draft.title, '旧待办草稿');
      expect(draft.capture, isFalse);
      expect(draft.captureResumed, isFalse);
      expect(draft.captureDate, isNull);
    });

    r9TestWidgets('closing the confirmation dialog leaves the draft intact', (
      tester,
    ) async {
      final db = await pumpWithDraft(tester);
      await updateR9Query(
        tester,
        db,
        quickAddFrom('dayspark://quick-add?type=event&date=2026-12-08'),
      );
      expect(find.text('现有草稿还在'), findsOneWidget);
      await tester.tap(find.text('取消').last);
      await tester.pumpAndSettle();

      expect(find.text('现有草稿还在'), findsNothing);
      final container = containerOf(tester, find.byType(R9ComposerSurface));
      final draft = container.read(r9ComposerProvider)!;
      expect(draft.title, '旧待办草稿');
      expect(draft.kind, R9ComposerKind.todo);
    });
  });

  group('target deep links reveal the destination over a live draft', () {
    r9TestWidgets('capture surface hides on a todo detail link', (tester) async {
      final db = await pumpR9App(tester, desktop: true);
      final id = await seedTodo(db, summary: '目标待办');
      await updateR9Query(
        tester,
        db,
        quickAddFrom('dayspark://quick-add?date=2026-12-08'),
      );
      expect(find.byType(R9CaptureSurface), findsOneWidget);
      final container = containerOf(tester, find.byType(R9CaptureSurface));
      await tester.enterText(find.byType(TextField), '捕获中的草稿');
      await tester.pump();

      await updateR9Query(
        tester,
        db,
        {'tab': '2', 'open': 'todo', 'id': '$id'},
      );

      expect(find.byType(R9CaptureSurface), findsNothing);
      expect(find.byType(R9DetailPane), findsOneWidget);
      final draft = container.read(r9ComposerProvider)!;
      expect(draft.title, '捕获中的草稿');
      expect(container.read(r9ComposerOpenProvider), isFalse);
    });

    r9TestWidgets('full L1 composer hides on a todo detail link', (
      tester,
    ) async {
      final db = await pumpR9App(tester, desktop: true);
      final id = await seedTodo(db, summary: '目标待办');
      await tester.tap(find.text('记一件事……'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, '完整草稿');
      await tester.pump();
      final container = containerOf(tester, find.byType(R9ComposerSurface));
      expect(container.read(r9ComposerOpenProvider), isTrue);

      await updateR9Query(
        tester,
        db,
        {'tab': '2', 'open': 'todo', 'id': '$id'},
      );

      expect(find.byType(R9ComposerSurface), findsNothing);
      expect(find.byType(R9DetailPane), findsOneWidget);
      expect(container.read(r9ComposerProvider)!.title, '完整草稿');
      expect(container.read(r9ComposerOpenProvider), isFalse);
    });
  });
}
