import 'dart:convert';

import 'package:dayspark/domain/providers/shortcuts_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('ShortcutBinding serialization', () {
    test('round-trips every modifier and a key id', () {
      const binding = ShortcutBinding(
        key: LogicalKeyboardKey.keyJ,
        primary: true,
        alt: true,
        shift: true,
      );
      final serialized = binding.serialize();
      expect(serialized, 'primary+alt+shift+0x6a');
      expect(ShortcutBinding.tryParse(serialized), binding);
    });

    test('defaults serialize without modifiers and parse back', () {
      for (final binding in defaultShortcutBindings.values) {
        final parsed = ShortcutBinding.tryParse(binding.serialize());
        expect(parsed, binding);
      }
    });

    test('rejects malformed, unknown, duplicate and modifier tokens', () {
      expect(ShortcutBinding.tryParse(''), isNull);
      expect(ShortcutBinding.tryParse('keyN'), isNull);
      expect(ShortcutBinding.tryParse('primary+primary+0x6e'), isNull);
      expect(ShortcutBinding.tryParse('ctrl+0x6e'), isNull);
      expect(ShortcutBinding.tryParse('primary+0xzz'), isNull);
      expect(ShortcutBinding.tryParse('primary+0xffffffffff'), isNull);
      // A modifier or lock key cannot be the trigger.
      final control = ShortcutBinding(
        key: LogicalKeyboardKey.controlLeft,
        primary: true,
      ).serialize();
      expect(ShortcutBinding.tryParse(control), isNull);
      final caps = ShortcutBinding(key: LogicalKeyboardKey.capsLock).serialize();
      expect(ShortcutBinding.tryParse(caps), isNull);
    });

    test('labels are readable and platform aware', () {
      const search = ShortcutBinding(
        key: LogicalKeyboardKey.keyK,
        primary: true,
      );
      expect(search.label(), 'Ctrl+K');
      expect(search.label(macOS: true), '⌘K');
      expect(
        const ShortcutBinding(
          key: LogicalKeyboardKey.keyJ,
          primary: true,
          shift: true,
        ).label(),
        'Ctrl+Shift+J',
      );
      expect(
        const ShortcutBinding(key: LogicalKeyboardKey.escape).label(),
        'Esc',
      );
      expect(
        const ShortcutBinding(key: LogicalKeyboardKey.space).label(),
        'Space',
      );
      expect(
        const ShortcutBinding(key: LogicalKeyboardKey.keyN).label(),
        'N',
      );
    });

    test('badge label follows the platform label of the binding', () {
      final defaultSearch = defaultShortcutBindings[ShortcutAction.search]!;
      expect(shortcutBadgeLabel(defaultSearch), shortcutBindingLabel(defaultSearch));
      const custom = ShortcutBinding(key: LogicalKeyboardKey.keyJ, primary: true);
      expect(shortcutBadgeLabel(custom), shortcutBindingLabel(custom));
    });
  });

  group('defaults', () {
    test('match the original fixed shortcuts', () {
      expect(defaultShortcutBindings[ShortcutAction.newTodo], const ShortcutBinding(key: LogicalKeyboardKey.keyN));
      expect(defaultShortcutBindings[ShortcutAction.newEvent], const ShortcutBinding(key: LogicalKeyboardKey.keyE));
      expect(
        defaultShortcutBindings[ShortcutAction.search],
        const ShortcutBinding(key: LogicalKeyboardKey.keyK, primary: true),
      );
      expect(
        defaultShortcutBindings[ShortcutAction.close],
        const ShortcutBinding(key: LogicalKeyboardKey.escape),
      );
      for (final action in ShortcutAction.values) {
        expect(
          validateShortcutBinding(action, defaultShortcutBindings[action]!),
          isNull,
          reason: '${action.name} default must stay valid',
        );
      }
    });
  });

  group('conflict detection', () {
    test('finds the action already owning a combination', () {
      final bindings = Map<ShortcutAction, ShortcutBinding>.of(
        defaultShortcutBindings,
      );
      expect(
        findShortcutConflict(
          bindings,
          ShortcutAction.newTodo,
          const ShortcutBinding(key: LogicalKeyboardKey.keyE),
        ),
        ShortcutAction.newEvent,
      );
      expect(
        findShortcutConflict(
          bindings,
          ShortcutAction.newEvent,
          const ShortcutBinding(key: LogicalKeyboardKey.keyE),
        ),
        isNull,
        reason: 'an action never conflicts with itself',
      );
      expect(
        findShortcutConflict(
          bindings,
          ShortcutAction.search,
          const ShortcutBinding(
            key: LogicalKeyboardKey.keyK,
            primary: true,
          ),
        ),
        isNull,
      );
    });

    test('normalize drops conflicting stored overrides', () {
      final stored = {
        'newTodo': const ShortcutBinding(key: LogicalKeyboardKey.keyE).serialize(),
      };
      final normalized = normalizeShortcutBindings(stored);
      expect(normalized[ShortcutAction.newTodo], defaultShortcutBindings[ShortcutAction.newTodo]);
      expect(normalized[ShortcutAction.newEvent], defaultShortcutBindings[ShortcutAction.newEvent]);
    });

    test('normalize keeps a clean stored override', () {
      final custom = const ShortcutBinding(
        key: LogicalKeyboardKey.keyJ,
        primary: true,
      );
      final normalized = normalizeShortcutBindings({
        'search': custom.serialize(),
      });
      expect(normalized[ShortcutAction.search], custom);
      expect(normalized[ShortcutAction.newTodo], defaultShortcutBindings[ShortcutAction.newTodo]);
    });

    test('normalize ignores unknown actions, bad strings and invalid rules', () {
      final normalized = normalizeShortcutBindings({
        'nope': 'primary+0x6a',
        'newTodo': 'garbage',
        'search': const ShortcutBinding(key: LogicalKeyboardKey.keyJ).serialize(),
        'close': const ShortcutBinding(key: LogicalKeyboardKey.keyC).serialize(),
      });
      expect(normalized, defaultShortcutBindings);
    });
  });

  group('binding rules', () {
    test('search needs a primary or alt modifier', () {
      expect(
        validateShortcutBinding(
          ShortcutAction.search,
          const ShortcutBinding(key: LogicalKeyboardKey.keyK),
        ),
        ShortcutBindingIssue.needsModifier,
      );
      expect(
        validateShortcutBinding(
          ShortcutAction.search,
          const ShortcutBinding(key: LogicalKeyboardKey.keyK, shift: true),
        ),
        ShortcutBindingIssue.needsModifier,
      );
      expect(
        validateShortcutBinding(
          ShortcutAction.search,
          const ShortcutBinding(key: LogicalKeyboardKey.keyK, primary: true),
        ),
        isNull,
      );
      expect(
        validateShortcutBinding(
          ShortcutAction.search,
          const ShortcutBinding(key: LogicalKeyboardKey.keyK, alt: true),
        ),
        isNull,
      );
    });

    test('close accepts bare Esc or modified keys but not bare letters', () {
      expect(
        validateShortcutBinding(
          ShortcutAction.close,
          const ShortcutBinding(key: LogicalKeyboardKey.escape),
        ),
        isNull,
      );
      expect(
        validateShortcutBinding(
          ShortcutAction.close,
          const ShortcutBinding(key: LogicalKeyboardKey.keyX, primary: true),
        ),
        isNull,
      );
      expect(
        validateShortcutBinding(
          ShortcutAction.close,
          const ShortcutBinding(key: LogicalKeyboardKey.keyX),
        ),
        ShortcutBindingIssue.needsModifier,
      );
    });

    test('bare Esc is reserved for close; modified Esc is allowed elsewhere', () {
      expect(
        validateShortcutBinding(
          ShortcutAction.newTodo,
          const ShortcutBinding(key: LogicalKeyboardKey.escape),
        ),
        ShortcutBindingIssue.reservedKey,
      );
      expect(
        validateShortcutBinding(
          ShortcutAction.newTodo,
          const ShortcutBinding(key: LogicalKeyboardKey.escape, alt: true),
        ),
        isNull,
      );
    });

    test('modifier and lock keys are unsupported triggers', () {
      for (final key in [
        LogicalKeyboardKey.controlLeft,
        LogicalKeyboardKey.shiftRight,
        LogicalKeyboardKey.altLeft,
        LogicalKeyboardKey.metaLeft,
        LogicalKeyboardKey.capsLock,
      ]) {
        expect(
          validateShortcutBinding(
            ShortcutAction.newTodo,
            ShortcutBinding(key: key),
          ),
          ShortcutBindingIssue.unsupportedKey,
        );
      }
    });
  });

  group('encode / decode overrides', () {
    test('defaults encode to null; overrides round-trip', () {
      expect(encodeShortcutOverrides(defaultShortcutBindings), isNull);
      final custom = {
        ...defaultShortcutBindings,
        ShortcutAction.newTodo: const ShortcutBinding(
          key: LogicalKeyboardKey.keyJ,
          primary: true,
          shift: true,
        ),
      };
      final encoded = encodeShortcutOverrides(custom)!;
      final decoded = decodeStoredShortcutBindings(encoded)!;
      expect(decoded.keys, ['newTodo']);
      expect(
        normalizeShortcutBindings(decoded)[ShortcutAction.newTodo],
        custom[ShortcutAction.newTodo],
      );
    });

    test('decode tolerates garbage and non-string values', () {
      expect(decodeStoredShortcutBindings(null), isNull);
      expect(decodeStoredShortcutBindings(''), isNull);
      expect(decodeStoredShortcutBindings('not json'), isNull);
      expect(decodeStoredShortcutBindings('[1,2]'), isNull);
      expect(
        decodeStoredShortcutBindings(jsonEncode({'a': 1, 'b': 'x'})),
        {'b': 'x'},
      );
    });
  });

  group('matchShellShortcut', () {
    KeyDownEvent down(LogicalKeyboardKey key) => KeyDownEvent(
      physicalKey: PhysicalKeyboardKey.keyA,
      logicalKey: key,
      timeStamp: Duration.zero,
    );

    test('matches defaults in a desktop workspace', () {
      final keyboard = HardwareKeyboard.instance;
      expect(
        matchShellShortcut(
          defaultShortcutBindings,
          down(LogicalKeyboardKey.keyN),
          keyboard,
          desktop: true,
          typing: false,
          composerOpen: false,
          auxSurface: false,
          hasDetail: false,
          onMe: false,
        ),
        ShortcutAction.newTodo,
      );
      expect(
        matchShellShortcut(
          defaultShortcutBindings,
          down(LogicalKeyboardKey.keyE),
          keyboard,
          desktop: true,
          typing: false,
          composerOpen: false,
          auxSurface: false,
          hasDetail: false,
          onMe: false,
        ),
        ShortcutAction.newEvent,
      );
      expect(
        matchShellShortcut(
          defaultShortcutBindings,
          down(LogicalKeyboardKey.escape),
          keyboard,
          desktop: true,
          typing: false,
          composerOpen: false,
          auxSurface: false,
          hasDetail: false,
          onMe: false,
        ),
        ShortcutAction.close,
      );
    });

    test('ignores non-KeyDown events', () {
      final keyboard = HardwareKeyboard.instance;
      final up = KeyUpEvent(
        physicalKey: PhysicalKeyboardKey.keyN,
        logicalKey: LogicalKeyboardKey.keyN,
        timeStamp: Duration.zero,
      );
      expect(
        matchShellShortcut(
          defaultShortcutBindings,
          up,
          keyboard,
          desktop: true,
          typing: false,
          composerOpen: false,
          auxSurface: false,
          hasDetail: false,
          onMe: false,
        ),
        isNull,
      );
    });

    test('guards creation and close with typing, overlays and detail', () {
      final keyboard = HardwareKeyboard.instance;
      ShortcutAction? at(LogicalKeyboardKey key, {required bool typing, required bool composer, required bool aux, required bool detail, required bool me, bool desktop = true}) =>
          matchShellShortcut(
            defaultShortcutBindings,
            down(key),
            keyboard,
            desktop: desktop,
            typing: typing,
            composerOpen: composer,
            auxSurface: aux,
            hasDetail: detail,
            onMe: me,
          );
      // Creation is suppressed while typing or on auxiliary/detail/Me surfaces.
      for (final key in [LogicalKeyboardKey.keyN, LogicalKeyboardKey.keyE]) {
        expect(at(key, typing: true, composer: false, aux: false, detail: false, me: false), isNull);
        expect(at(key, typing: false, composer: true, aux: false, detail: false, me: false), isNull);
        expect(at(key, typing: false, composer: false, aux: true, detail: false, me: false), isNull);
        expect(at(key, typing: false, composer: false, aux: false, detail: true, me: false), isNull);
        expect(at(key, typing: false, composer: false, aux: false, detail: false, me: true), isNull);
        expect(at(key, typing: false, composer: false, aux: false, detail: false, me: false, desktop: false), isNull);
      }
      // Close stays live while typing and over overlays.
      expect(at(LogicalKeyboardKey.escape, typing: true, composer: false, aux: false, detail: false, me: false), ShortcutAction.close);
      expect(at(LogicalKeyboardKey.escape, typing: false, composer: true, aux: false, detail: false, me: false), ShortcutAction.close);
    });

    test('custom bindings change which key matches', () {
      final keyboard = HardwareKeyboard.instance;
      final custom = {
        ...defaultShortcutBindings,
        ShortcutAction.newTodo: const ShortcutBinding(
          key: LogicalKeyboardKey.keyJ,
          primary: true,
        ),
      };
      // Plain N no longer creates.
      expect(
        matchShellShortcut(
          custom,
          down(LogicalKeyboardKey.keyN),
          keyboard,
          desktop: true,
          typing: false,
          composerOpen: false,
          auxSurface: false,
          hasDetail: false,
          onMe: false,
        ),
        isNull,
      );
    });

    testWidgets('defaults keep loose modifiers; custom bindings are exact', (
      tester,
    ) async {
      final keyboard = HardwareKeyboard.instance;
      KeyDownEvent key(LogicalKeyboardKey logical) => KeyDownEvent(
        physicalKey: PhysicalKeyboardKey.keyA,
        logicalKey: logical,
        timeStamp: Duration.zero,
      );
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      try {
        // Original Ctrl+K also fired with Shift held.
        expect(
          shortcutMatches(
            ShortcutAction.search,
            defaultShortcutBindings[ShortcutAction.search]!,
            key(LogicalKeyboardKey.keyK),
            keyboard,
          ),
          isTrue,
        );
        // A recorded Ctrl+J does not accept Ctrl+Shift+J.
        const custom = ShortcutBinding(
          key: LogicalKeyboardKey.keyJ,
          primary: true,
        );
        expect(
          shortcutMatches(
            ShortcutAction.newTodo,
            custom,
            key(LogicalKeyboardKey.keyJ),
            keyboard,
          ),
          isFalse,
        );
      } finally {
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      }
      expect(
        shortcutMatches(
          ShortcutAction.newTodo,
          const ShortcutBinding(key: LogicalKeyboardKey.keyJ, primary: true),
          key(LogicalKeyboardKey.keyJ),
          keyboard,
        ),
        isFalse,
      );
    });
  });

    testWidgets('isEditingFocusActive follows text-field focus', (tester) async {
    final focus = FocusNode();
    addTearDown(focus.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TextField(focusNode: focus),
        ),
      ),
    );
    await tester.pump();
    expect(isEditingFocusActive(), isFalse);
    focus.requestFocus();
    await tester.pump();
    expect(isEditingFocusActive(), isTrue);
    focus.unfocus();
    await tester.pump();
    expect(isEditingFocusActive(), isFalse);
  });

  testWidgets('isImeComposingActive detects active composing range only', (
    tester,
  ) async {
    final controller = TextEditingController();
    final focus = FocusNode();
    addTearDown(controller.dispose);
    addTearDown(focus.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TextField(controller: controller, focusNode: focus),
        ),
      ),
    );
    await tester.pump();
    expect(isImeComposingActive(), isFalse);

    focus.requestFocus();
    await tester.pump();
    expect(isImeComposingActive(), isFalse);

    controller.value = const TextEditingValue(
      text: 'ni',
      selection: TextSelection.collapsed(offset: 2),
      composing: TextRange(start: 0, end: 2),
    );
    await tester.pump();
    expect(isImeComposingActive(), isTrue);

    final keyboard = HardwareKeyboard.instance;
    for (final key in [
      LogicalKeyboardKey.escape,
      LogicalKeyboardKey.keyN,
      LogicalKeyboardKey.keyE,
    ]) {
      expect(
        matchShellShortcut(
          defaultShortcutBindings,
          KeyDownEvent(
            physicalKey: PhysicalKeyboardKey.keyA,
            logicalKey: key,
            timeStamp: Duration.zero,
          ),
          keyboard,
          desktop: true,
          typing: true,
          composerOpen: false,
          auxSurface: false,
          hasDetail: false,
          onMe: false,
        ),
        isNull,
      );
    }

    // Collapsed range is not an active composition.
    controller.value = const TextEditingValue(
      text: '你',
      selection: TextSelection.collapsed(offset: 1),
      composing: TextRange.collapsed(1),
    );
    await tester.pump();
    expect(isImeComposingActive(), isFalse);
  });

  testWidgets('default single-key shortcuts reject Ctrl/Meta/Alt chords', (
    tester,
  ) async {
    final keyboard = HardwareKeyboard.instance;
    KeyDownEvent down(LogicalKeyboardKey key) => KeyDownEvent(
      physicalKey: PhysicalKeyboardKey.keyA,
      logicalKey: key,
      timeStamp: Duration.zero,
    );
    for (final modifier in [
      LogicalKeyboardKey.controlLeft,
      LogicalKeyboardKey.metaLeft,
      LogicalKeyboardKey.altLeft,
    ]) {
      await tester.sendKeyDownEvent(modifier);
      try {
        for (final (action, key) in [
          (ShortcutAction.newTodo, LogicalKeyboardKey.keyN),
          (ShortcutAction.newEvent, LogicalKeyboardKey.keyE),
          (ShortcutAction.close, LogicalKeyboardKey.escape),
        ]) {
          expect(
            shortcutMatches(
              action,
              defaultShortcutBindings[action]!,
              down(key),
              keyboard,
            ),
            isFalse,
            reason: '${action.name} must ignore chord with $modifier',
          );
        }
      } finally {
        await tester.sendKeyUpEvent(modifier);
      }
    }
  });

  group('provider persistence', () {
    test('loads stored overrides and persists updates and reset', () async {
      final custom = const ShortcutBinding(
        key: LogicalKeyboardKey.keyJ,
        primary: true,
      );
      SharedPreferences.setMockInitialValues({
        kShortcutBindingsPrefKey: jsonEncode({
          ShortcutAction.search.name: custom.serialize(),
        }),
      });
      final container = ProviderContainer();
      addTearDown(container.dispose);
      // Trigger build and let the microtask load complete.
      expect(container.read(shortcutBindingsProvider)[ShortcutAction.search], defaultShortcutBindings[ShortcutAction.search]);
      await Future<void>.delayed(Duration.zero);
      expect(container.read(shortcutBindingsProvider)[ShortcutAction.search], custom);

      final notifier = container.read(shortcutBindingsProvider.notifier);
      final newEvent = const ShortcutBinding(
        key: LogicalKeyboardKey.keyD,
        primary: true,
      );
      expect(await notifier.update(ShortcutAction.newEvent, newEvent), isNull);
      expect(container.read(shortcutBindingsProvider)[ShortcutAction.newEvent], newEvent);
      final prefs = await SharedPreferences.getInstance();
      final saved = decodeStoredShortcutBindings(
        prefs.getString(kShortcutBindingsPrefKey),
      )!;
      expect(saved[ShortcutAction.newEvent.name], newEvent.serialize());
      expect(saved[ShortcutAction.search.name], custom.serialize());

      // A conflict is reported without changing state or storage.
      final conflict = await notifier.update(
        ShortcutAction.newTodo,
        newEvent,
      );
      expect(conflict, ShortcutAction.newEvent);
      expect(container.read(shortcutBindingsProvider)[ShortcutAction.newTodo], defaultShortcutBindings[ShortcutAction.newTodo]);
      final afterConflict = decodeStoredShortcutBindings(
        prefs.getString(kShortcutBindingsPrefKey),
      )!;
      expect(afterConflict.containsKey(ShortcutAction.newTodo.name), isFalse);

      await notifier.resetToDefaults();
      expect(container.read(shortcutBindingsProvider), defaultShortcutBindings);
      expect(prefs.getString(kShortcutBindingsPrefKey), isNull);
    });

    test('update rejects conflicts but still reports a no-op', () async {
      SharedPreferences.setMockInitialValues({});
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final notifier = container.read(shortcutBindingsProvider.notifier);
      expect(
        await notifier.update(
          ShortcutAction.newTodo,
          defaultShortcutBindings[ShortcutAction.newTodo]!,
        ),
        isNull,
      );
      expect(
        await notifier.update(
          ShortcutAction.newTodo,
          defaultShortcutBindings[ShortcutAction.newEvent]!,
        ),
        ShortcutAction.newEvent,
      );
    });

    test('stored garbage falls back to defaults', () async {
      SharedPreferences.setMockInitialValues({
        kShortcutBindingsPrefKey: 'not json',
      });
      final container = ProviderContainer();
      addTearDown(container.dispose);
      container.read(shortcutBindingsProvider);
      await Future<void>.delayed(Duration.zero);
      expect(container.read(shortcutBindingsProvider), defaultShortcutBindings);
    });
  });
}
