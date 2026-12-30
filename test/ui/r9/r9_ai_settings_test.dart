import 'dart:async';

import 'package:dayspark/core/theme/app_theme.dart';
import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/providers/ai_provider.dart';
import 'package:dayspark/domain/providers/database_provider.dart';
import 'package:dayspark/domain/providers/feature_flags_provider.dart';
import 'package:dayspark/domain/providers/theme_provider.dart';
import 'package:dayspark/l10n/app_localizations.dart';
import 'package:dayspark/l10n/r9_ai_settings_strings.dart';
import 'package:dayspark/l10n/r9_settings_strings.dart';
import 'package:dayspark/ui/r9/pages/settings/ai_settings.dart';
import 'package:dayspark/ui/r9/shell.dart';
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

const _savedKey = 'ai_api_key';
const _savedBase = 'https://api.example.test/v1';
const _savedModel = 'example-model';
const _savedSecret = 'sk-secret-not-displayed';

Map<String, String> get _savedConfig => {
  _savedKey: _savedSecret,
  'ai_base_url': _savedBase,
  'ai_model': _savedModel,
};

/// Opens the AI settings section through the desktop Settings nav so the page
/// uses the exact same provider graph and responsive width as the product.
Future<void> openAiSettings(
  WidgetTester tester, {
  Locale locale = const Locale('en'),
  bool desktop = true,
  Map<String, String> secureStorage = const {},
  Map<String, Object> preferences = const {},
  List<Override> overrides = const [],
}) async {
  await pumpR9App(
    tester,
    locale: locale,
    desktop: desktop,
    secureStorage: secureStorage,
    preferences: preferences,
    initialQuery: const {'open': 'settings', 'section': 'ai'},
    overrides: overrides,
  );
}

Future<void> enterEditor(WidgetTester tester, {required String action}) async {
  final finder = find.text(action);
  await tester.scrollUntilVisible(
    finder,
    180,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pumpAndSettle();
  await tester.tap(finder.first);
  await tester.pumpAndSettle();
}

const _storageChannel =
    MethodChannel('plugins.it_nomads.com/flutter_secure_storage');

void _useMockStorageChannel(
  FutureOr<dynamic> Function(MethodCall call) handler,
) {
  FlutterSecureStorage.setMockInitialValues({});
  FlutterSecureStoragePlatform.instance = MethodChannelFlutterSecureStorage();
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

Future<AppDatabase> _openAiSettingsWithChannel(
  WidgetTester tester, {
  List<Override> overrides = const [],
}) async {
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
  final db = createTestDatabase();
  await db
      .into(db.calendars)
      .insert(
        CalendarsCompanion.insert(
          name: 'Personal',
          color: const Value('#5F7183'),
          isDefault: const Value(true),
        ),
      );
  await updateR9Query(
    tester,
    db,
    const {'open': 'settings', 'section': 'ai'},
    locale: const Locale('en'),
    overrides: [databaseProvider.overrideWithValue(db), ...overrides],
  );
  return db;
}

/// Runs a widget test while capturing debugPrint output and restoring it
/// before flutter_test runs foundation invariants in tearDown.
void _captureLogsTest(
  String description,
  Future<void> Function(WidgetTester tester, List<String> logs) body,
) {
  r9TestWidgets(description, (tester) async {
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

/// Minimal MaterialApp for the loading-state test, which pumps a shell whose
/// config future intentionally stays pending (and so cannot use pumpAndSettle).
class _LoadingTestApp extends ConsumerWidget {
  const _LoadingTestApp({required this.home});

  final Widget home;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return MaterialApp(
      locale: const Locale('en'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: AppTheme.light(
        accent: ref.watch(themeColorProvider).light,
        palette: ref.watch(themeStyleProvider).palette(Brightness.light),
      ),
      home: home,
    );
  }
}

void main() {
  r9TestWidgets('unconfigured state offers setup and keeps online switch off', (
    tester,
  ) async {
    await openAiSettings(tester);
    final t = const R9AiSettingsStrings(Locale('en'));

    expect(find.text(t.emptyNoConfig), findsOneWidget);
    expect(find.text(t.emptyNoConfigBody), findsOneWidget);
    expect(find.text(t.newConfig), findsOneWidget);
    expect(find.text(t.editConfig), findsNothing);
    expect(find.text(t.verify), findsNothing);
    expect(find.text(t.clearAction), findsNothing);
    expect(find.text('API key'), findsNothing);
    expect(find.text('Base URL'), findsNothing);
  });

  r9TestWidgets('saved enabled overview shows host and model, never the key, and does not claim connectivity', (
    tester,
  ) async {
    await openAiSettings(
      tester,
      secureStorage: _savedConfig,
      preferences: const {'feature_aiAssistant': true},
    );
    final t = const R9AiSettingsStrings(Locale('en'));

    expect(find.text(t.overviewTitle), findsOneWidget);
    expect(find.text(t.overviewSubtitle), findsOneWidget);
    expect(find.text(t.overviewProvider), findsOneWidget);
    expect(find.textContaining('api.example.test'), findsWidgets);
    expect(find.textContaining('example-model'), findsWidgets);
    expect(find.text(t.keySaved), findsOneWidget);
    expect(find.text(_savedSecret), findsNothing);
    expect(find.text(t.statusEnabled), findsOneWidget);
    expect(find.text(t.notConnected), findsOneWidget);
    expect(find.text(t.editConfig), findsOneWidget);
    expect(find.text(t.verify), findsOneWidget);
    expect(find.text('Clear configuration'), findsOneWidget);
    expect(find.text('Base URL'), findsNothing);
  });

  r9TestWidgets('saved disabled overview shows online off and keeps the switch off', (
    tester,
  ) async {
    await openAiSettings(
      tester,
      secureStorage: _savedConfig,
      preferences: const {'feature_aiAssistant': false},
    );
    final t = const R9AiSettingsStrings(Locale('en'));

    expect(find.text(t.overviewTitle), findsOneWidget);
    expect(find.text(t.statusDisabled), findsOneWidget);
    expect(find.text(t.statusOffNote), findsOneWidget);
    expect(find.text(t.notConnected), findsNothing);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(R9AiSettings)),
    );
    expect(
      container.read(featureFlagsProvider).valueOrNull?.isEnabled(
            FeatureFlag.aiAssistant,
          ),
      isFalse,
    );
  });

  r9TestWidgets('editing keeps the saved key when the key field is left empty', (
    tester,
  ) async {
    final writes = <Map<String, String>>[];
    FlutterSecureStorage.setMockInitialValues({..._savedConfig});

    await openAiSettings(
      tester,
      secureStorage: _savedConfig,
      overrides: [
        saveAiConfigProvider.overrideWith(
          (ref) => ({required apiKey, required baseUrl, required model}) async {
            writes.add({
              'apiKey': apiKey,
              'baseUrl': baseUrl,
              'model': model,
            });
            await FlutterSecureStorage().write(key: _savedKey, value: apiKey);
            await FlutterSecureStorage().write(key: 'ai_base_url', value: baseUrl);
            await FlutterSecureStorage().write(key: 'ai_model', value: model);
            ref.invalidate(aiConfigProvider);
          },
        ),
      ],
    );
    final t = const R9AiSettingsStrings(Locale('en'));

    await enterEditor(tester, action: t.editConfig);
    expect(find.text('Base URL'), findsOneWidget);
    expect(find.text(t.keepKeyHint), findsOneWidget);
    expect(find.text(_savedSecret), findsNothing);

    final fields = find.byType(TextField);
    expect(fields, findsNWidgets(3));
    await tester.enterText(fields.at(2), 'updated-model');
    await tester.tap(find.text('Save configuration'));
    await tester.pumpAndSettle();

    expect(writes, hasLength(1));
    expect(writes.single['apiKey'], _savedSecret);
    expect(writes.single['baseUrl'], _savedBase);
    expect(writes.single['model'], 'updated-model');
    expect(find.text(t.overviewTitle), findsOneWidget);
    expect(find.textContaining('updated-model'), findsWidgets);
    expect(find.text(_savedSecret), findsNothing);
  });

  r9TestWidgets('empty key with trailing-slash-only gateway change keeps the saved key', (
    tester,
  ) async {
    final writes = <Map<String, String>>[];
    FlutterSecureStorage.setMockInitialValues({..._savedConfig});

    await openAiSettings(
      tester,
      secureStorage: _savedConfig,
      overrides: [
        saveAiConfigProvider.overrideWith(
          (ref) => ({required apiKey, required baseUrl, required model}) async {
            writes.add({
              'apiKey': apiKey,
              'baseUrl': baseUrl,
              'model': model,
            });
            await FlutterSecureStorage().write(key: _savedKey, value: apiKey);
            await FlutterSecureStorage().write(key: 'ai_base_url', value: baseUrl);
            await FlutterSecureStorage().write(key: 'ai_model', value: model);
            ref.invalidate(aiConfigProvider);
          },
        ),
      ],
    );
    final t = const R9AiSettingsStrings(Locale('en'));

    await enterEditor(tester, action: t.editConfig);
    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), '$_savedBase/');
    await tester.enterText(fields.at(2), 'same-gateway-model');
    await tester.tap(find.text('Save configuration'));
    await tester.pumpAndSettle();

    expect(writes, hasLength(1));
    expect(writes.single['apiKey'], _savedSecret);
    expect(writes.single['baseUrl'], '$_savedBase/');
    expect(writes.single['model'], 'same-gateway-model');
    expect(find.text(t.overviewTitle), findsOneWidget);
  });

  r9TestWidgets('saving a new gateway with an empty key is blocked and never sends the old key', (
    tester,
  ) async {
    final writes = <Map<String, String>>[];
    FlutterSecureStorage.setMockInitialValues({..._savedConfig});

    await openAiSettings(
      tester,
      secureStorage: _savedConfig,
      overrides: [
        saveAiConfigProvider.overrideWith(
          (ref) => ({required apiKey, required baseUrl, required model}) async {
            writes.add({
              'apiKey': apiKey,
              'baseUrl': baseUrl,
              'model': model,
            });
            await FlutterSecureStorage().write(key: _savedKey, value: apiKey);
            await FlutterSecureStorage().write(key: 'ai_base_url', value: baseUrl);
            await FlutterSecureStorage().write(key: 'ai_model', value: model);
            ref.invalidate(aiConfigProvider);
          },
        ),
      ],
    );
    final t = const R9AiSettingsStrings(Locale('en'));

    await enterEditor(tester, action: t.editConfig);
    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'https://new-gateway.example/v1');
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Save configuration'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save configuration'));
    await tester.pumpAndSettle();

    expect(writes, isEmpty);
    expect(find.text(t.apiKeyRequiredForNewBase), findsOneWidget);
    expect(find.text(t.cancelEdit), findsOneWidget);

    final keyField = fields.at(1);
    await tester.ensureVisible(keyField);
    await tester.enterText(keyField, 'sk-new-gateway');
    await tester.ensureVisible(find.text('Save configuration'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save configuration'));
    await tester.pumpAndSettle();

    expect(writes, hasLength(1));
    expect(writes.single['apiKey'], 'sk-new-gateway');
    expect(writes.single['baseUrl'], 'https://new-gateway.example/v1');
    expect(writes.single['apiKey'], isNot(_savedSecret));
    expect(find.text(t.overviewTitle), findsOneWidget);
  });

  r9TestWidgets('detecting models with an empty key never sends the saved key to a new gateway', (
    tester,
  ) async {
    final calls = <(String, String)>[];
    FlutterSecureStorage.setMockInitialValues({..._savedConfig});

    await openAiSettings(
      tester,
      secureStorage: _savedConfig,
      overrides: [
        fetchModelsProvider.overrideWithValue((
          String baseUrl,
          String apiKey,
        ) async {
          calls.add((baseUrl, apiKey));
          return const ['alpha-model'];
        }),
      ],
    );
    final t = const R9AiSettingsStrings(Locale('en'));

    await enterEditor(tester, action: t.editConfig);
    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'https://new-gateway.example/v1');
    await tester.tap(find.text('Detect models'));
    await tester.pumpAndSettle();

    expect(calls, isEmpty);
    expect(find.text(t.apiKeyRequiredForNewBase), findsOneWidget);

    await tester.enterText(fields.at(1), 'sk-new-gateway');
    await tester.tap(find.text('Detect models'));
    await tester.pumpAndSettle();

    expect(calls, hasLength(1));
    expect(calls.single.$1, 'https://new-gateway.example/v1');
    expect(calls.single.$2, 'sk-new-gateway');
    expect(find.textContaining('alpha-model'), findsWidgets);
  });

  r9TestWidgets('detecting models on the same gateway still reuses the saved key', (
    tester,
  ) async {
    final calls = <(String, String)>[];
    FlutterSecureStorage.setMockInitialValues({..._savedConfig});

    await openAiSettings(
      tester,
      secureStorage: _savedConfig,
      overrides: [
        fetchModelsProvider.overrideWithValue((
          String baseUrl,
          String apiKey,
        ) async {
          calls.add((baseUrl, apiKey));
          return const ['alpha-model'];
        }),
      ],
    );
    final t = const R9AiSettingsStrings(Locale('en'));

    await enterEditor(tester, action: t.editConfig);
    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), '$_savedBase/');
    await tester.tap(find.text('Detect models'));
    await tester.pumpAndSettle();

    expect(calls, hasLength(1));
    expect(calls.single.$1, '$_savedBase/');
    expect(calls.single.$2, _savedSecret);
    expect(find.textContaining('alpha-model'), findsWidgets);
  });

  r9TestWidgets('saving a new configuration does not enable the online switch and returns to overview', (
    tester,
  ) async {
    await openAiSettings(
      tester,
      preferences: const {'feature_aiAssistant': false},
    );
    final t = const R9AiSettingsStrings(Locale('en'));

    await enterEditor(tester, action: t.newConfig);
    await tester.enterText(find.byType(TextField).at(0), 'https://gateway.example/v1');
    await tester.enterText(find.byType(TextField).at(1), 'sk-new-secret');
    await tester.enterText(find.byType(TextField).at(2), 'gateway-model');
    await tester.tap(find.text('Save configuration'));
    await tester.pumpAndSettle();

    expect(find.text(t.overviewTitle), findsOneWidget);
    expect(find.text(t.statusDisabled), findsOneWidget);
    expect(find.text('sk-new-secret'), findsNothing);
    expect(find.textContaining('gateway.example'), findsWidgets);
    expect(find.textContaining('gateway-model'), findsWidgets);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(R9AiSettings)),
    );
    expect(
      container.read(featureFlagsProvider).valueOrNull?.isEnabled(
            FeatureFlag.aiAssistant,
          ),
      isFalse,
    );
  });

  r9TestWidgets('clear requires confirmation and removes the saved configuration', (
    tester,
  ) async {
    await openAiSettings(tester, secureStorage: _savedConfig);
    final t = const R9AiSettingsStrings(Locale('en'));

    await tester.tap(find.text('Clear configuration'));
    await tester.pumpAndSettle();
    expect(find.text(t.clearConfigTitle), findsOneWidget);
    expect(find.text(t.clearConfigBody), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text(t.overviewTitle), findsOneWidget);

    await tester.tap(find.text('Clear configuration'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(t.clearAction));
    await tester.pumpAndSettle();
    expect(find.text(t.emptyNoConfig), findsOneWidget);
  });

  r9TestWidgets('user-initiated verify calls fetchModels and reports connection without changing config', (
    tester,
  ) async {
    final calls = <(String, String)>[];
    await openAiSettings(
      tester,
      secureStorage: _savedConfig,
      overrides: [
        fetchModelsProvider.overrideWithValue((
          String baseUrl,
          String apiKey,
        ) async {
          calls.add((baseUrl, apiKey));
          return const ['alpha-model', 'beta-model'];
        }),
      ],
    );
    final t = const R9AiSettingsStrings(Locale('en'));

    expect(calls, isEmpty);
    await tester.tap(find.text(t.verify));
    await tester.pumpAndSettle();

    expect(calls, hasLength(1));
    expect(calls.single.$1, _savedBase);
    expect(calls.single.$2, _savedSecret);
    expect(find.textContaining(t.verifySuccess), findsOneWidget);
    expect(find.textContaining('alpha-model'), findsWidgets);
    expect(find.text(_savedSecret), findsNothing);
    expect(find.text(t.overviewTitle), findsOneWidget);
  });

  r9TestWidgets('failed verify shows localized error and leaves overview intact', (
    tester,
  ) async {
    await openAiSettings(
      tester,
      secureStorage: _savedConfig,
      overrides: [
        fetchModelsProvider.overrideWithValue((
          String baseUrl,
          String apiKey,
        ) async {
          throw Exception('offline');
        }),
      ],
    );
    final t = const R9AiSettingsStrings(Locale('en'));

    await tester.tap(find.text(t.verify));
    await tester.pumpAndSettle();

    expect(find.text(t.verifyFailed), findsOneWidget);
    expect(find.text(t.overviewTitle), findsOneWidget);
    expect(find.text(_savedSecret), findsNothing);
  });

  r9TestWidgets('loading and error states are distinct from unconfigured', (
    tester,
  ) async {
    final completer = Completer<AiConfig?>();
    SharedPreferences.setMockInitialValues({
      'app_locale': 'en',
      'theme_mode': 'light',
      'calendar_view_mode': 'week',
      'r9_onboarding_seen': true,
    });
    FlutterSecureStorage.setMockInitialValues({});
    tester.view.physicalSize = const Size(1440, 960);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final db = createTestDatabase();
    addTearDown(db.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          aiConfigProvider.overrideWith((ref) => completer.future),
        ],
        child: _LoadingTestApp(
          home: R9AppShell(
            initialQuery: const {'open': 'settings', 'section': 'ai'},
          ),
        ),
      ),
    );
    await tester.pump();
    final t = const R9AiSettingsStrings(Locale('en'));

    expect(find.text(t.loading), findsOneWidget);
    expect(find.text(t.emptyNoConfig), findsNothing);

    completer.completeError(StateError('secure storage unavailable'));
    await tester.pumpAndSettle();

    expect(find.text(t.loadFailed), findsOneWidget);
    expect(find.text(t.loadRetry), findsOneWidget);
    expect(find.text(t.emptyNoConfig), findsNothing);
  });

  r9TestWidgets('narrow mobile viewport renders overview actions without overflow', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await openAiSettings(
      tester,
      desktop: false,
      secureStorage: _savedConfig,
      preferences: const {'feature_aiAssistant': true},
    );
    final t = const R9AiSettingsStrings(Locale('en'));

    expect(find.text(t.editConfig), findsOneWidget);
    expect(find.text(t.verify), findsOneWidget);
    expect(tester.takeException(), isNull);

    await enterEditor(tester, action: t.editConfig);
    expect(tester.takeException(), isNull);
  });

  _captureLogsTest(
    'detect, verify, save and clear failures log only exception runtimeType',
    (tester, logs) async {
      final stored = <String, String>{..._savedConfig};
      const detectSecret = 'sk-detect-secret-leak';
      const saveSecret = 'sk-save-secret-leak';
      _useMockStorageChannel((call) {
        final args = call.arguments as Map<dynamic, dynamic>;
        final key = args['key'] as String;
        switch (call.method) {
          case 'read':
            return stored[key];
          case 'write':
            throw PlatformException(
              code: 'IO_ERROR',
              message: 'write failed for $saveSecret',
              details: {'key': key, 'value': saveSecret},
            );
          case 'delete':
            throw PlatformException(
              code: 'IO_ERROR',
              message: 'delete failed for $_savedSecret',
              details: {'key': key, 'value': _savedSecret},
            );
          default:
            return null;
        }
      });
      final db = await _openAiSettingsWithChannel(
        tester,
        overrides: [
          fetchModelsProvider.overrideWithValue((
            String baseUrl,
            String apiKey,
          ) async {
            throw StateError('request failed with $apiKey at $baseUrl');
          }),
        ],
      );
      final t = const R9AiSettingsStrings(Locale('en'));
      final s = R9SettingsStrings(const Locale('en'));

      // 1. Verify failure logs runtimeType only.
      await tester.tap(find.text(t.verify));
      await tester.pumpAndSettle();
      expect(find.text(t.verifyFailed), findsOneWidget);
      expect(
        logs,
        contains('settings: verify AI connection failed: StateError'),
      );

      // 2. Clear failure logs runtimeType only.
      await tester.tap(find.text('Clear configuration'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(t.clearAction));
      await tester.pumpAndSettle();
      expect(find.text(t.clearFailed), findsOneWidget);
      expect(
        logs,
        contains('settings: clear AI config failed: PlatformException'),
      );

      // 3. Detect models failure logs runtimeType only.
      await enterEditor(tester, action: t.editConfig);
      final fields = find.byType(TextField);
      await tester.enterText(fields.at(1), detectSecret);
      await tester.tap(find.text('Detect models'));
      await tester.pumpAndSettle();
      expect(find.text(s.detectFailed), findsOneWidget);
      expect(logs, contains('settings: detect models failed: StateError'));

      // 4. Save failure logs runtimeType only.
      await tester.enterText(fields.at(1), saveSecret);
      await tester.tap(find.text('Save configuration'));
      await tester.pumpAndSettle();
      expect(find.text(t.saveFailed), findsOneWidget);
      expect(
        logs,
        contains('settings: save AI config failed: PlatformException'),
      );

      for (final secret in [_savedSecret, detectSecret, saveSecret, _savedBase]) {
        expect(logs.any((l) => l.contains(secret)), isFalse);
      }
      for (final leaked in [
        'request failed with',
        'write failed for',
        'delete failed for',
        'ai_api_key',
      ]) {
        expect(logs.any((l) => l.contains(leaked)), isFalse);
      }

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1));
      await db.close();
    },
  );

  _captureLogsTest(
    'refresh failure with cached config hides stale credential actions and recovers on retry',
    (tester, logs) async {
      final stored = <String, String>{..._savedConfig};
      final calls = <(String, String)>[];
      var failReads = false;
      _useMockStorageChannel((call) {
        if (call.method == 'read' && failReads) {
          throw PlatformException(
            code: 'SECURE_STORAGE_UNAVAILABLE',
            message: 'decrypt failed for $_savedSecret',
          );
        }
        final args = call.arguments as Map<dynamic, dynamic>;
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
      final db = await _openAiSettingsWithChannel(
        tester,
        overrides: [
          fetchModelsProvider.overrideWithValue((
            String baseUrl,
            String apiKey,
          ) async {
            calls.add((baseUrl, apiKey));
            return const ['alpha-model'];
          }),
        ],
      );
      final t = const R9AiSettingsStrings(Locale('en'));
      expect(find.text(t.overviewTitle), findsOneWidget);
      expect(find.text(t.verify), findsOneWidget);

      failReads = true;
      final container = ProviderScope.containerOf(
        tester.element(find.byType(R9AiSettings)),
      );
      container.invalidate(aiConfigProvider);
      await tester.pumpAndSettle();

      final errored = container.read(aiConfigProvider);
      expect(errored.hasError, isTrue);
      expect(errored.hasValue, isTrue);
      expect(find.text(t.loadFailed), findsOneWidget);
      expect(find.text(t.loadRetry), findsOneWidget);
      expect(find.text(t.overviewTitle), findsNothing);
      expect(find.text(t.emptyNoConfig), findsNothing);
      expect(find.text(t.verify), findsNothing);
      expect(find.text(t.editConfig), findsNothing);
      expect(find.text('Clear configuration'), findsNothing);
      expect(find.text(_savedSecret), findsNothing);
      expect(calls, isEmpty);
      expect(logs.any((l) => l.contains(_savedSecret)), isFalse);
      expect(logs.any((l) => l.contains('decrypt failed')), isFalse);

      failReads = false;
      await tester.tap(find.text(t.loadRetry));
      await tester.pumpAndSettle();

      expect(find.text(t.loadFailed), findsNothing);
      expect(find.text(t.overviewTitle), findsOneWidget);
      expect(find.text(t.verify), findsOneWidget);
      await tester.tap(find.text(t.verify));
      await tester.pumpAndSettle();
      expect(calls, hasLength(1));
      expect(calls.single, (_savedBase, _savedSecret));

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1));
      await db.close();
    },
  );

  _captureLogsTest(
    'editor refresh failure after save error disables stale reuse and recovers to overview',
    (tester, logs) async {
      final stored = <String, String>{..._savedConfig};
      var failWrites = false;
      var failReads = false;
      _useMockStorageChannel((call) {
        if (call.method == 'read' && failReads) {
          throw PlatformException(
            code: 'SECURE_STORAGE_UNAVAILABLE',
            message: 'decrypt failed for $_savedSecret',
          );
        }
        if (call.method == 'write' && failWrites) {
          throw PlatformException(
            code: 'IO_ERROR',
            message: 'write failed for $_savedSecret',
          );
        }
        final args = call.arguments as Map<dynamic, dynamic>;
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
      final db = await _openAiSettingsWithChannel(tester);
      final t = const R9AiSettingsStrings(Locale('en'));
      final s = R9SettingsStrings(const Locale('en'));

      await enterEditor(tester, action: t.editConfig);
      expect(find.text(t.editorTitle.toUpperCase()), findsOneWidget);

      failWrites = true;
      failReads = true;
      await tester.enterText(find.byType(TextField).at(2), 'unsaved-model');
      await tester.tap(find.text('Save configuration'));
      await tester.pumpAndSettle();

      final container = ProviderScope.containerOf(
        tester.element(find.byType(R9AiSettings)),
      );
      final errored = container.read(aiConfigProvider);
      expect(errored.hasError, isTrue);
      expect(errored.hasValue, isTrue);
      expect(find.text(s.aiConfigTitle.toUpperCase()), findsOneWidget);
      expect(find.text(t.editorTitle.toUpperCase()), findsNothing);
      expect(find.text(t.loadFailed), findsOneWidget);
      expect(find.text(t.loadRetry), findsOneWidget);
      expect(find.text('Detect models'), findsNothing);
      expect(find.text('Save configuration'), findsNothing);
      expect(find.text(t.cancelEdit), findsNothing);
      expect(
        logs,
        contains('settings: save AI config failed: PlatformException'),
      );
      expect(logs.any((l) => l.contains(_savedSecret)), isFalse);
      expect(logs.any((l) => l.contains('write failed')), isFalse);
      expect(logs.any((l) => l.contains('decrypt failed')), isFalse);

      failWrites = false;
      failReads = false;
      await tester.tap(find.text(t.loadRetry));
      await tester.pumpAndSettle();

      expect(find.text(t.loadFailed), findsNothing);
      expect(find.text(t.overviewTitle), findsOneWidget);
      expect(find.textContaining(_savedModel), findsWidgets);
      expect(find.textContaining('unsaved-model'), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1));
      await db.close();
    },
  );
}
