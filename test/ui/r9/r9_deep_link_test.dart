import 'package:dayspark/core/router/app_router.dart';
import 'package:dayspark/ui/r9/pages/ai_page.dart';
import 'package:dayspark/ui/r9/pages/calendar_page.dart';
import 'package:dayspark/ui/r9/pages/todo_page.dart';
import 'package:dayspark/ui/r9/pages/settings_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/r9_harness.dart';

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
}
