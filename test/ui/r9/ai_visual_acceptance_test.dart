import 'dart:io';
import 'dart:ui' as ui;

import 'package:dayspark/domain/providers/ai_provider.dart';
import 'package:dayspark/domain/providers/feature_flags_provider.dart';
import 'package:dayspark/l10n/r9_ai_settings_strings.dart';
import 'package:dayspark/ui/r9/pages/ai_page.dart';
import 'package:dayspark/ui/r9/pages/settings/ai_settings.dart';
import 'package:dayspark/ui/r9/pages/settings/settings_common.dart';
import 'package:dayspark/ui/r9/pages/settings_page.dart';
import 'package:dayspark/ui/r9/shell.dart';
import 'package:dayspark/ui/r9/state.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/r9_harness.dart';

/// Optional local screenshot capture gate:
///   flutter test test/ui/r9/ai_visual_acceptance_test.dart
///     -> runs state & no-overflow assertions only; writes NO files.
///
///   flutter test --dart-define=DAYSPARK_AI_CAPTURE=true \
///     test/ui/r9/ai_visual_acceptance_test.dart
///     -> also saves PNG screenshots to `.local/ai-capture/`.
///
/// Never uses real user data, network calls, or localized copy/default-mode
/// assumptions so it stays runnable after future AI UI/copy changes.
const bool _captureEnabled = bool.fromEnvironment('DAYSPARK_AI_CAPTURE');
const String _captureDirPath = '.local/ai-capture';

const String _mockApiKey = 'sk-mock-visual-acceptance';
const String _mockBaseUrl = 'https://api.example.com/v1';
const String _mockModel = 'mock-visual-model';

final DateTime _fixedNow = DateTime(2026, 10, 5, 9, 30);

class _ViewportSpec {
  const _ViewportSpec({
    required this.name,
    required this.size,
    required this.desktop,
  });

  final String name;
  final Size size;
  final bool desktop;
}

class _AiScenario {
  const _AiScenario({
    required this.name,
    required this.enabled,
    required this.configured,
    required this.preferences,
    required this.secureStorage,
  });

  final String name;
  final bool enabled;
  final bool configured;
  final Map<String, Object> preferences;
  final Map<String, String> secureStorage;
}

const List<_ViewportSpec> _viewports = [
  _ViewportSpec(name: 'desktop', size: Size(1280, 720), desktop: true),
  _ViewportSpec(name: 'mobile', size: Size(390, 844), desktop: false),
];

const List<_AiScenario> _scenarios = [
  _AiScenario(
    name: 'unconfigured',
    enabled: false,
    configured: false,
    preferences: {},
    secureStorage: {},
  ),
  _AiScenario(
    name: 'configured_enabled',
    enabled: true,
    configured: true,
    preferences: {'feature_aiAssistant': true},
    secureStorage: {
      'ai_api_key': _mockApiKey,
      'ai_base_url': _mockBaseUrl,
      'ai_model': _mockModel,
    },
  ),
  _AiScenario(
    name: 'configured_disabled',
    enabled: false,
    configured: true,
    preferences: {'feature_aiAssistant': false},
    secureStorage: {
      'ai_api_key': _mockApiKey,
      'ai_base_url': _mockBaseUrl,
      'ai_model': _mockModel,
    },
  ),
];

/// Best-effort real font loading used ONLY when DAYSPARK_AI_CAPTURE=true so
/// generated screenshots show legible Latin/CJK text and icons instead of
/// Ahem boxes. Silently skips any missing host font.
Future<void> _loadCaptureFonts() async {
  Future<Uint8List?> readFirstExisting(List<String> candidates) async {
    for (final path in candidates) {
      final file = File(path);
      if (!file.existsSync()) continue;
      try {
        return await file.readAsBytes();
      } catch (_) {
        // Ignore unreadable font files and try the next candidate.
      }
    }
    return null;
  }

  Future<void> loadBytes(String family, Uint8List bytes) async {
    final loader = FontLoader(family)
      ..addFont(Future.value(ByteData.sublistView(bytes)));
    await loader.load();
  }

  final materialFontsDir = _findFlutterMaterialFontsDir();
  if (materialFontsDir != null) {
    final sep = Platform.pathSeparator;
    final icons = await readFirstExisting([
      '$materialFontsDir${sep}materialicons-regular.otf',
    ]);
    if (icons != null) await loadBytes('MaterialIcons', icons);
  }

  // Matches R9Type.fallback so CJK glyphs stay readable in local captures.
  // Register the CJK font under `Roboto` when available so it occupies the
  // primary slot ahead of the test harness's Ahem glyphs for common CJK
  // codepoints (e.g. 一/三/中/文/本/确/测); otherwise fall back to Roboto.
  final cjkCandidates = <String>[
    if (Platform.isWindows) ...[
      '${Platform.environment['SystemRoot'] ?? r'C:\Windows'}\\Fonts\\msyh.ttc',
      '${Platform.environment['SystemRoot'] ?? r'C:\Windows'}\\Fonts\\Deng.ttf',
      '${Platform.environment['SystemRoot'] ?? r'C:\Windows'}\\Fonts\\simhei.ttf',
    ] else if (Platform.isMacOS) ...[
      '/System/Library/Fonts/Supplemental/Arial Unicode.ttf',
    ] else if (Platform.isLinux) ...[
      '/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc',
      '/usr/share/fonts/truetype/noto/NotoSansCJK-Regular.ttc',
    ],
  ];
  final cjkBytes = await readFirstExisting(cjkCandidates);
  if (cjkBytes != null) {
    final cjkFamily = Platform.isWindows
        ? 'Microsoft YaHei'
        : Platform.isMacOS
            ? 'PingFang SC'
            : 'Noto Sans SC';
    await loadBytes('Roboto', cjkBytes);
    await loadBytes(cjkFamily, cjkBytes);
  } else if (materialFontsDir != null) {
    final sep = Platform.pathSeparator;
    final roboto = await readFirstExisting([
      '$materialFontsDir${sep}roboto-regular.ttf',
    ]);
    if (roboto != null) await loadBytes('Roboto', roboto);
  }
}

String? _findFlutterMaterialFontsDir() {
  final sep = Platform.pathSeparator;
  final envRoot = Platform.environment['FLUTTER_ROOT'];
  if (envRoot != null && envRoot.isNotEmpty) {
    final candidate = Directory(
      '$envRoot${sep}bin${sep}cache${sep}artifacts${sep}material_fonts',
    );
    if (candidate.existsSync()) return candidate.path;
  }

  var dir = File(Platform.resolvedExecutable).parent;
  for (var i = 0; i < 8; i++) {
    final candidate = Directory(
      '${dir.path}${sep}artifacts${sep}material_fonts',
    );
    if (candidate.existsSync()) return candidate.path;
    final parent = dir.parent;
    if (parent.path == dir.path) break;
    dir = parent;
  }
  return null;
}

void _applyViewport(WidgetTester tester, _ViewportSpec viewport) {
  tester.view.physicalSize = viewport.size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

void _assertNoExceptions(WidgetTester tester, String contextLabel) {
  final errors = <Object>[];
  Object? next;
  while ((next = tester.takeException()) != null) {
    errors.add(next!);
  }
  expect(
    errors,
    isEmpty,
    reason: 'Unexpected exceptions/overflow on $contextLabel: $errors',
  );
}

Future<void> _assertProviderState(
  WidgetTester tester,
  _AiScenario scenario,
) async {
  final container = ProviderScope.containerOf(
    tester.element(find.byType(R9AppShell)),
  );
  final flags = await container.read(featureFlagsProvider.future);
  final config = await container.read(aiConfigProvider.future);
  final configured = await container.read(isAiConfiguredProvider.future);
  await tester.pumpAndSettle();

  expect(flags.isEnabled(FeatureFlag.aiAssistant), scenario.enabled);
  expect(configured, scenario.configured);
  if (scenario.configured) {
    expect(config, isNotNull);
    expect(config!.baseUrl, _mockBaseUrl);
    expect(config.model, _mockModel);
  } else {
    expect(config, isNull);
  }
}

Future<void> _captureIfEnabled(
  WidgetTester tester,
  String fileName,
  Size logicalSize,
) async {
  if (!_captureEnabled) return;

  final renderView = tester.binding.renderViews.first;
  final layer = renderView.debugLayer;
  if (layer is! OffsetLayer) {
    fail('Expected OffsetLayer on renderView to capture $fileName');
  }

  final bounds = Offset.zero & logicalSize;
  await tester.runAsync(() async {
    final image = await layer.toImage(bounds, pixelRatio: 1.0);
    try {
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      if (byteData == null || byteData.lengthInBytes == 0) {
        fail('Failed to encode PNG for $fileName');
      }
      final dir = Directory(_captureDirPath);
      if (!dir.existsSync()) {
        dir.createSync(recursive: true);
      }
      final file = File('${dir.path}${Platform.pathSeparator}$fileName');
      await file.writeAsBytes(byteData.buffer.asUint8List(), flush: true);
    } finally {
      image.dispose();
    }
  });
}

Future<void> _openAiSettingsEditor(
  WidgetTester tester,
  String actionLabel,
) async {
  final settings = find.byType(R9AiSettings);
  final action = find.descendant(
    of: settings,
    matching: find.text(actionLabel),
  );
  final scrollable = find
      .descendant(of: settings, matching: find.byType(Scrollable))
      .first;
  await tester.scrollUntilVisible(action, 160, scrollable: scrollable);
  await tester.pumpAndSettle();
  await tester.tap(action);
  await tester.pumpAndSettle();
}

void _assertEditorForm(
  WidgetTester tester,
  _AiScenario scenario,
  _ViewportSpec viewport,
) {
  final textFields = tester
      .widgetList<TextField>(
        find.descendant(
          of: find.byType(R9AiSettings),
          matching: find.byType(TextField),
        ),
      )
      .toList();
  expect(textFields.length, greaterThanOrEqualTo(3));

  final obscureFields = textFields.where((f) => f.obscureText).toList();
  expect(obscureFields, hasLength(1));
  // Saved API keys must never be echoed back into the input field.
  expect(obscureFields.single.controller?.text ?? '', isEmpty);
  expect(find.textContaining(_mockApiKey), findsNothing);

  if (scenario.configured) {
    final values = textFields.map((f) => f.controller?.text ?? '').toList();
    expect(values, contains(_mockBaseUrl));
    expect(values, contains(_mockModel));
  }

  _assertNoExceptions(
    tester,
    '${viewport.name}/${scenario.name}/ai_settings_editor',
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    if (_captureEnabled) {
      await _loadCaptureFonts();
    }
  });

  for (final viewport in _viewports) {
    for (final scenario in _scenarios) {
      r9TestWidgets(
        '${viewport.name} ${scenario.name} - AI assistant default entry',
        (tester) async {
          _applyViewport(tester, viewport);
          await pumpR9App(
            tester,
            locale: const Locale('zh'),
            desktop: viewport.desktop,
            preferences: scenario.preferences,
            secureStorage: scenario.secureStorage,
            overrides: [r9ClockProvider.overrideWith((ref) => _fixedNow)],
          );
          _applyViewport(tester, viewport);
          await tester.pumpAndSettle();

          final entry = find.byKey(const ValueKey('r9-ai-entry'));
          expect(entry, findsOneWidget);
          await tester.tap(entry);
          await tester.pumpAndSettle();

          expect(find.byType(R9AiPage), findsOneWidget);
          await _assertProviderState(tester, scenario);
          _assertNoExceptions(
            tester,
            '${viewport.name}/${scenario.name}/ai_default',
          );

          await _captureIfEnabled(
            tester,
            '${viewport.name}_${scenario.name}_ai_default.png',
            viewport.size,
          );
        },
      );

      r9TestWidgets(
        '${viewport.name} ${scenario.name} - AI settings',
        (tester) async {
          _applyViewport(tester, viewport);
          await pumpR9App(
            tester,
            locale: const Locale('zh'),
            desktop: viewport.desktop,
            preferences: scenario.preferences,
            secureStorage: scenario.secureStorage,
            initialQuery: const {'open': 'settings', 'section': 'ai'},
            overrides: [r9ClockProvider.overrideWith((ref) => _fixedNow)],
          );
          _applyViewport(tester, viewport);
          await tester.pumpAndSettle();

          expect(find.byType(R9SettingsPage), findsOneWidget);
          expect(find.byType(R9AiSettings), findsOneWidget);
          await _assertProviderState(tester, scenario);

          final toggleRow = tester.widget<R9SettingsToggleRow>(
            find.byType(R9SettingsToggleRow).first,
          );
          expect(toggleRow.value, scenario.enabled);

          const strings = R9AiSettingsStrings(Locale('zh'));
          final settings = find.byType(R9AiSettings);
          final settingsFields = find.descendant(
            of: settings,
            matching: find.byType(TextField),
          );

          // Saved and unconfigured states both land on summary cards without
          // expanding the credential form.
          expect(settingsFields, findsNothing);

          if (scenario.configured) {
            final expectedHost = Uri.parse(_mockBaseUrl).host;
            expect(
              find.descendant(
                of: settings,
                matching: find.text(strings.overviewTitle),
              ),
              findsOneWidget,
            );
            expect(
              find.descendant(
                of: settings,
                matching: find.textContaining(expectedHost),
              ),
              findsOneWidget,
            );
            expect(
              find.descendant(
                of: settings,
                matching: find.textContaining(_mockModel),
              ),
              findsOneWidget,
            );
            expect(
              find.descendant(
                of: settings,
                matching: find.text(strings.keySaved),
              ),
              findsOneWidget,
            );
            expect(find.textContaining(_mockApiKey), findsNothing);
          } else {
            expect(
              find.descendant(
                of: settings,
                matching: find.text(strings.emptyNoConfig),
              ),
              findsOneWidget,
            );
            expect(
              find.descendant(
                of: settings,
                matching: find.text(strings.newConfig),
              ),
              findsOneWidget,
            );
          }

          _assertNoExceptions(
            tester,
            '${viewport.name}/${scenario.name}/ai_settings',
          );

          await _captureIfEnabled(
            tester,
            '${viewport.name}_${scenario.name}_ai_settings.png',
            viewport.size,
          );

          final editorAction = scenario.configured
              ? strings.editConfig
              : strings.newConfig;
          await _openAiSettingsEditor(tester, editorAction);
          _assertEditorForm(tester, scenario, viewport);

          if (_captureEnabled) {
            final scrollState = tester.state<ScrollableState>(
              find.descendant(of: settings, matching: find.byType(Scrollable)).first,
            );
            scrollState.position.jumpTo(0);
            await tester.pumpAndSettle();
            await _captureIfEnabled(
              tester,
              '${viewport.name}_${scenario.name}_ai_settings_editor.png',
              viewport.size,
            );
          }
        },
      );
    }
  }
}
