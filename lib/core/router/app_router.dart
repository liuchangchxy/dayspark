import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import 'package:dayspark/infrastructure/platform/home_widget_interactivity.dart';
import 'package:dayspark/ui/r9/shell.dart';

Page<void> _page(Widget child) => NoTransitionPage(child: child);

/// Translate a legacy location (the old router's paths, or a widget deep link)
/// into the rebuilt shell's query language.
///
/// The shell owns navigation in-app; only the widget links that native code
/// still emits need paths here. Retired legacy routes are no longer redirected.
String? _legacyRedirect(Uri uri) {
  final schemeLocation = widgetDeepLinkLocation(uri);
  if (schemeLocation != null && schemeLocation != uri.toString()) {
    // A widget link can land on a detail path (`/todo/detail…`) that is not a
    // registered route; map it on to its shell location in the same redirect.
    // Returning the detail path here made go_router fail with "no routes for
    // location" before the path rule below could run.
    return _legacyRedirect(Uri.parse(schemeLocation)) ?? schemeLocation;
  }
  final path = uri.path;
  final query = uri.queryParameters;
  String withQuery(String location, Map<String, String> extra) {
    final merged = {...query, ...extra};
    return Uri(path: location, queryParameters: merged).toString();
  }

  if (path == '/quick-add') return null;
  if (path == '/todo/detail') {
    final id = query['id'];
    return withQuery('/', {
      'tab': '2',
      'open': 'todo',
      if (id != null) 'id': id,
      if (query['occurrence'] != null) 'occurrence': query['occurrence']!,
    });
  }
  if (path == '/event/detail') {
    final id = query['id'];
    return withQuery('/', {
      'tab': '1',
      'open': 'event',
      if (id != null) 'id': id,
      if (query['occurrenceStart'] != null)
        'occurrenceStart': query['occurrenceStart']!,
    });
  }
  return null;
}

String _initialLocationFromPlatform() {
  final raw = WidgetsBinding.instance.platformDispatcher.defaultRouteName;
  return appRouterInitialLocation(raw);
}

/// Translates the platform's initial route (cold-start deep link or `/`) into
/// the shell's first location.
///
/// Android reports a VIEW-launch URI either whole (`dayspark://open/todo?id=5`)
/// or as path + query (`/todo?id=5`); both forms go through the same
/// `widgetDeepLinkLocation` translator, and the result is then passed through
/// [_legacyRedirect] so detail paths land on their shell query.
@visibleForTesting
String appRouterInitialLocation(String raw) {
  final location = widgetDeepLinkLocation(Uri.tryParse(raw));
  if (location == null) return '/';
  return _legacyRedirect(Uri.parse(location)) ?? location;
}

/// The legacy-path mapping, exposed so route-contract tests can assert it
/// without booting the singleton router.
@visibleForTesting
String? legacyRedirectForTest(Uri uri) => _legacyRedirect(uri);

/// Initial query for the standalone `/quick-add` page. Marks quick-add entries
/// so the shell renders the L0 capture tier for plain Todo links, while
/// advanced query fields still open L2 with every value preserved.
Map<String, String> quickAddInitialQuery(Map<String, String> params) {
  final isEvent = params['type'] == 'event';
  final hasComposer = params.containsKey('composer');
  return {
    ...params,
    'composer': hasComposer
        ? params['composer']!
        : (isEvent ? 'event' : 'todo'),
    if (!hasComposer) 'quickAdd': '1',
  };
}

abstract final class AppRouter {
  static final GoRouter router = GoRouter(
    // Android reports a cold-start `dayspark://quick-add…` intent only by its
    // scheme+host (the path is empty), and go_router would otherwise replace
    // the location with `/?date=…` — the host, and with it the quick-add
    // entry, is lost. Take the location from `_initialLocationFromPlatform`
    // instead, which already translates scheme URIs through the single
    // `widgetDeepLinkLocation` mapping.
    initialLocation: _initialLocationFromPlatform(),
    overridePlatformDefaultLocation: true,
    redirect: (context, state) => _legacyRedirect(state.uri),
    errorBuilder: (context, state) {
      if (!kReleaseMode) {
        debugPrint(
          '[GoRouter] ERROR at ${state.matchedLocation}: ${state.error}',
        );
      }
      return R9AppShell(initialQuery: const {'tab': 'today'});
    },
    routes: [
      GoRoute(
        path: '/',
        name: 'home',
        pageBuilder: (context, state) =>
            _page(R9AppShell(initialQuery: state.uri.queryParameters)),
      ),
      GoRoute(
        path: '/quick-add',
        name: 'quickAdd',
        pageBuilder: (context, state) => _page(
          R9AppShell(
            initialQuery: quickAddInitialQuery(state.uri.queryParameters),
          ),
        ),
      ),
    ],
  );
}
