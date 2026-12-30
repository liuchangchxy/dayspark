import 'dart:async';

import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/providers/ai_provider.dart';
import 'package:dayspark/domain/providers/database_provider.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
// ignore: depend_on_referenced_packages
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/test_database.dart';
import '../../support/r9_harness.dart';

/// Real secure-storage channel errors, not `aiConfigProvider.overrideWith`.
/// The plugin's default platform implementation talks to this MethodChannel;
/// mocking it exercises the actual read/write/delete path used in production.
const _storageChannel =
    MethodChannel('plugins.it_nomads.com/flutter_secure_storage');

const _secret = 'sk-super-secret-value-1234567890';

void _useMockStorageChannel(
  FutureOr<dynamic> Function(MethodCall call) handler,
) {
  FlutterSecureStorage.setMockInitialValues({});
  FlutterSecureStoragePlatform.instance =
      MethodChannelFlutterSecureStorage();
  TestWidgetsFlutterBinding.ensureInitialized();
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(_storageChannel, (call) async {
    final args = call.arguments as Map<dynamic, dynamic>?;
    return handler(MethodCall(call.method, args));
  });
  addTearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_storageChannel, null);
  });
}

Future<void> _pumpShell(WidgetTester tester, AppDatabase db) async {
  SharedPreferences.setMockInitialValues({
    'app_locale': 'en',
    'theme_mode': 'light',
    'calendar_view_mode': 'week',
    'r9_onboarding_seen': true,
    'feature_aiAssistant': true,
  });
  tester.view.physicalSize = const Size(1440, 960);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  await db
      .into(db.calendars)
      .insert(
        CalendarsCompanion.insert(
          name: 'Personal',
          color: const Value('#5F7183'),
          isDefault: const Value(true),
        ),
      );
  // updateR9Query mounts the real shell without resetting the secure-storage
  // platform instance (pumpR9App's setMockInitialValues would replace it).
  await updateR9Query(
    tester,
    db,
    const {},
    locale: const Locale('en'),
    overrides: [databaseProvider.overrideWithValue(db)],
  );
}

Future<void> _openAi(WidgetTester tester) async {
  await tester.tap(find.text('AI'));
  await tester.pumpAndSettle();
}

/// Runs a test body while capturing debugPrint output. Restoration must happen
/// inside the body: flutter_test checks foundation invariants before tearDown.
void _captureLogsTest(
  String description,
  Future<void> Function(WidgetTester tester, List<String> logs) body,
) {
  testWidgets(description, (tester) async {
    final logs = <String>[];
    debugPrint = (String? message, {int? wrapWidth}) {
      if (message != null) logs.add(message);
      debugPrintSynchronously(message, wrapWidth: wrapWidth);
    };
    try {
      await body(tester, logs);
    } finally {
      debugPrint = debugPrintSynchronously;
    }
  });
}

void main() {
  _captureLogsTest(
    'secure storage read failure is distinguishable from unconfigured and retries cleanly',
    (tester, logs) async {
      final stored = <String, String>{'ai_api_key': _secret};
      var failReads = true;
      _useMockStorageChannel((call) {
        if (call.method == 'read' && failReads) {
          throw PlatformException(
            code: 'SECURE_STORAGE_UNAVAILABLE',
            message: 'failed to decrypt $_secret',
          );
        }
        final args = call.arguments!;
        final key = args['key'] as String;
        switch (call.method) {
          case 'read':
            return stored[key];
          case 'write':
            stored[key] = args['value'] as String;
            return null;
          case 'delete':
            stored.remove(key);
            return null;
          default:
            return null;
        }
      });
      final db = createTestDatabase();
      await _pumpShell(tester, db);
      await _openAi(tester);

      expect(
        find.text('Local rules available · Online status unavailable'),
        findsOneWidget,
      );
      await tester.tap(find.text('Chat'));
      await tester.pumpAndSettle();
      expect(find.text('Could not load online AI status'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
      expect(find.text('No conversation yet'), findsNothing);
      expect(logs.any((l) => l.contains(_secret)), isFalse);

      failReads = false;
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();

      expect(find.text('No conversation yet'), findsOneWidget);
      expect(find.text('gpt-4o-mini · api.openai.com'), findsOneWidget);
      expect(logs.any((l) => l.contains(_secret)), isFalse);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1));
      await db.close();
    },
  );

  _captureLogsTest(
    'missing key without storage error keeps the unconfigured semantics and local proposals',
    (tester, logs) async {
      final stored = <String, String>{};
      _useMockStorageChannel((call) {
        final args = call.arguments!;
        final key = args['key'] as String;
        switch (call.method) {
          case 'read':
            return stored[key];
          case 'write':
            stored[key] = args['value'] as String;
            return null;
          case 'delete':
            stored.remove(key);
            return null;
          default:
            return null;
        }
      });
      final db = createTestDatabase();
      await _pumpShell(tester, db);
      await _openAi(tester);

      expect(
        find.text('Local rules available · Online not configured'),
        findsOneWidget,
      );
      expect(find.text('No proposals yet'), findsOneWidget);
      expect(find.text('Could not load online AI status'), findsNothing);
      expect(find.text('Retry'), findsNothing);
      expect(logs.where((l) => l.startsWith('ai: readConfig')), isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1));
      await db.close();
    },
  );

  test(
    'save and delete storage errors never log the secret or arguments',
    () async {
      final logs = <String>[];
      final original = debugPrint;
      debugPrint = (String? message, {int? wrapWidth}) {
        if (message != null) logs.add(message);
      };
      try {
        _useMockStorageChannel((call) {
          if (call.method == 'write' || call.method == 'delete') {
            throw PlatformException(
              code: 'IO_ERROR',
              message: 'payload $_secret',
              details: {'key': 'ai_api_key', 'value': _secret},
            );
          }
          return null;
        });
        final container = ProviderContainer();
        await expectLater(
          container.read(saveAiConfigProvider)(
            apiKey: _secret,
            baseUrl: 'https://api.openai.com/v1',
            model: 'gpt-4o-mini',
          ),
          throwsA(isA<PlatformException>()),
        );
        await expectLater(
          container.read(deleteAiConfigProvider)(),
          throwsA(isA<PlatformException>()),
        );

        expect(logs.any((l) => l.contains(_secret)), isFalse);
        expect(logs.any((l) => l.contains('ai_api_key')), isFalse);
        expect(logs.where((l) => l.startsWith('ai: ')).length, 2);
        container.dispose();
      } finally {
        debugPrint = original;
      }
    },
  );
}
