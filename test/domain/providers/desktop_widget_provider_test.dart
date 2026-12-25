import 'dart:convert';

import 'package:dayspark/domain/providers/desktop_widget_provider.dart';
import 'package:flutter/material.dart' show Rect, Size;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('DesktopWidgetInstance JSON', () {
    test('round-trips all fields', () {
      const instance = DesktopWidgetInstance(
        id: 'primary',
        x: 120.5,
        y: -40,
        width: 340,
        height: 480,
        alwaysOnTop: false,
        visible: false,
      );
      final decoded = DesktopWidgetInstance.fromJson(
        jsonDecode(jsonEncode(instance.toJson())),
      );
      expect(decoded, isNotNull);
      expect(decoded!.id, 'primary');
      expect(decoded.x, 120.5);
      expect(decoded.y, -40);
      expect(decoded.width, 340);
      expect(decoded.height, 480);
      expect(decoded.alwaysOnTop, isFalse);
      expect(decoded.visible, isFalse);
    });

    test('rejects malformed or non-positive geometry', () {
      expect(DesktopWidgetInstance.fromJson(null), isNull);
      expect(DesktopWidgetInstance.fromJson('nope'), isNull);
      expect(DesktopWidgetInstance.fromJson({'id': 'primary'}), isNull);
      expect(
        DesktopWidgetInstance.fromJson({
          'id': 'primary',
          'x': 0,
          'y': 0,
          'width': 0,
          'height': 300,
        }),
        isNull,
      );
      expect(
        DesktopWidgetInstance.fromJson({
          'id': 'primary',
          'x': double.nan,
          'y': 0,
          'width': 300,
          'height': 300,
        }),
        isNull,
      );
    });
  });

  group('DesktopWidgetState', () {
    test('encode/decode keeps multiple instances in order', () {
      final state = DesktopWidgetState(
        instances: const [
          DesktopWidgetInstance(
            id: 'primary',
            x: 10,
            y: 20,
            width: 320,
            height: 420,
          ),
          DesktopWidgetInstance(
            id: 'secondary',
            x: 400,
            y: 60,
            width: 300,
            height: 360,
            alwaysOnTop: false,
          ),
        ],
      );
      final decoded = DesktopWidgetState.decode(state.encode());
      expect(decoded.instances.map((i) => i.id), ['primary', 'secondary']);
      expect(decoded.primary!.x, 10);
      expect(decoded.byId('secondary')!.alwaysOnTop, isFalse);
    });

    test('corrupt JSON, wrong shape and duplicates fall back safely', () {
      expect(DesktopWidgetState.decode(null).instances, isEmpty);
      expect(DesktopWidgetState.decode('').instances, isEmpty);
      expect(DesktopWidgetState.decode('{not json').instances, isEmpty);
      expect(DesktopWidgetState.decode('[]').instances, isEmpty);
      expect(DesktopWidgetState.decode('{"instances":"x"}').instances, isEmpty);
      final decoded = DesktopWidgetState.decode(
        jsonEncode({
          'instances': [
            {'id': 'primary', 'x': 1, 'y': 2, 'width': 300, 'height': 400},
            {'id': 'primary', 'x': 9, 'y': 9, 'width': 300, 'height': 400},
            {'id': 'bad', 'x': 'no'},
            'junk',
          ],
        }),
      );
      expect(decoded.instances.length, 1);
      expect(decoded.primary!.x, 1);
    });

    test('upsert replaces the same id and appends a new one', () {
      final base = DesktopWidgetState(
        instances: const [
          DesktopWidgetInstance(
            id: 'primary',
            x: 0,
            y: 0,
            width: 320,
            height: 420,
          ),
        ],
      );
      final replaced = base.upsert(base.primary!.copyWith(x: 50, visible: false));
      expect(replaced.instances.length, 1);
      expect(replaced.primary!.x, 50);
      expect(replaced.primary!.visible, isFalse);

      final appended = replaced.upsert(
        DesktopWidgetInstance.defaults(id: 'secondary'),
      );
      expect(appended.instances.map((i) => i.id), ['primary', 'secondary']);
      expect(appended.byId('missing'), isNull);
    });
  });

  group('clampDesktopWidgetBounds', () {
    const workArea = Rect.fromLTWH(0, 0, 1920, 1040);

    test('keeps a valid rect untouched', () {
      const desired = Rect.fromLTWH(100, 120, 340, 480);
      expect(clampDesktopWidgetBounds(desired, workArea), desired);
    });

    test('pulls an off-screen rect (disconnected monitor) back inside', () {
      const desired = Rect.fromLTWH(5000, -300, 320, 420);
      final clamped = clampDesktopWidgetBounds(desired, workArea);
      expect(clamped.left, workArea.right - 320);
      expect(clamped.top, workArea.top);
      expect(clamped.width, 320);
      expect(clamped.height, 420);
      expect(workArea.contains(clamped.topLeft), isTrue);
    });

    test('clamps size into the allowed range', () {
      final tiny = clampDesktopWidgetBounds(
        const Rect.fromLTWH(10, 10, 50, 50),
        workArea,
      );
      expect(tiny.size, kDesktopWidgetMinSize);

      final huge = clampDesktopWidgetBounds(
        const Rect.fromLTWH(0, 0, 5000, 5000),
        workArea,
      );
      expect(huge.size, kDesktopWidgetMaxSize);
    });

    test('a work area smaller than the minimum anchors at its top-left', () {
      const small = Rect.fromLTWH(10, 20, 200, 150);
      final clamped = clampDesktopWidgetBounds(
        const Rect.fromLTWH(500, 500, 320, 420),
        small,
      );
      expect(clamped.left, 10);
      expect(clamped.top, 20);
      expect(clamped.width, 200);
      expect(clamped.height, 150);
    });

    test('respects a non-zero work area origin (secondary monitor)', () {
      const secondary = Rect.fromLTWH(1920, 40, 1280, 984);
      final clamped = clampDesktopWidgetBounds(
        const Rect.fromLTWH(0, 0, 320, 420),
        secondary,
      );
      expect(clamped.left, 1920);
      expect(clamped.top, 40);
    });
  });

  group('restoreDesktopWidgetBounds', () {
    const workArea = Rect.fromLTWH(0, 0, 1920, 1040);

    test('first run uses the bottom-right default with a margin', () {
      final bounds = restoreDesktopWidgetBounds(
        DesktopWidgetState.empty,
        workArea,
      );
      expect(bounds.size, kDesktopWidgetDefaultSize);
      expect(bounds.right, workArea.right - 16);
      expect(bounds.bottom, workArea.bottom - 16);
    });

    test('restores saved position and size', () {
      final state = DesktopWidgetState(
        instances: const [
          DesktopWidgetInstance(
            id: 'primary',
            x: 240,
            y: 180,
            width: 360,
            height: 500,
          ),
        ],
      );
      expect(
        restoreDesktopWidgetBounds(state, workArea),
        const Rect.fromLTWH(240, 180, 360, 500),
      );
    });

    test('clamps a stale saved position back into the work area', () {
      final state = DesktopWidgetState(
        instances: const [
          DesktopWidgetInstance(
            id: 'primary',
            x: 4000,
            y: 3000,
            width: 360,
            height: 500,
          ),
        ],
      );
      final restored = restoreDesktopWidgetBounds(state, workArea);
      expect(restored.width, 360);
      expect(restored.height, 500);
      expect(restored.right, workArea.right);
      expect(restored.bottom, workArea.bottom);
    });

    test('ignores another instance id and falls back to defaults', () {
      final state = DesktopWidgetState(
        instances: const [
          DesktopWidgetInstance(
            id: 'secondary',
            x: 100,
            y: 100,
            width: 300,
            height: 300,
          ),
        ],
      );
      final restored = restoreDesktopWidgetBounds(state, workArea);
      expect(restored.size, kDesktopWidgetDefaultSize);
    });
  });

  group('desktopWidgetEnabledProvider', () {
    test('defaults to off and persists toggles', () async {
      SharedPreferences.setMockInitialValues({});
      final container = ProviderContainer();
      addTearDown(container.dispose);

      expect(container.read(desktopWidgetEnabledProvider), isFalse);
      await container.read(desktopWidgetEnabledProvider.notifier).set(true);
      expect(container.read(desktopWidgetEnabledProvider), isTrue);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(kDesktopWidgetEnabledPrefKey), isTrue);

      await container.read(desktopWidgetEnabledProvider.notifier).set(false);
      expect(prefs.getBool(kDesktopWidgetEnabledPrefKey), isFalse);
    });

    test('loads the stored value on start', () async {
      SharedPreferences.setMockInitialValues({
        kDesktopWidgetEnabledPrefKey: true,
      });
      final container = ProviderContainer();
      addTearDown(container.dispose);

      expect(container.read(desktopWidgetEnabledProvider), isFalse);
      await Future<void>.delayed(Duration.zero);
      expect(container.read(desktopWidgetEnabledProvider), isTrue);
    });
  });

  group('state persistence helpers', () {
    test('writeDesktopWidgetState/readDesktopWidgetState round-trip', () async {
      SharedPreferences.setMockInitialValues({});
      final state = DesktopWidgetState(
        instances: const [
          DesktopWidgetInstance(
            id: 'primary',
            x: 30,
            y: 40,
            width: 350,
            height: 450,
            alwaysOnTop: false,
          ),
        ],
      );
      await writeDesktopWidgetState(state);
      final restored = await readDesktopWidgetState();
      expect(restored.primary!.bounds, const Rect.fromLTWH(30, 40, 350, 450));
      expect(restored.primary!.alwaysOnTop, isFalse);
    });

    test('readDesktopWidgetState tolerates corrupt stored JSON', () async {
      SharedPreferences.setMockInitialValues({
        kDesktopWidgetStatePrefKey: 'not-json',
      });
      final restored = await readDesktopWidgetState();
      expect(restored.instances, isEmpty);
    });
  });

  group('defaultDesktopWidgetBounds', () {
    test('never overflows a small work area', () {
      const small = Rect.fromLTWH(0, 0, 280, 220);
      final bounds = defaultDesktopWidgetBounds(
        small,
        size: const Size(320, 420),
      );
      expect(bounds.left, 0);
      expect(bounds.top, 0);
      expect(bounds.width, lessThanOrEqualTo(small.width));
      expect(bounds.height, lessThanOrEqualTo(small.height));
    });
  });
}
