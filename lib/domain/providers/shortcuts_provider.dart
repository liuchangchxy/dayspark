import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart'
    show
        DismissIntent,
        EditableTextState,
        FocusManager,
        Intent,
        ShortcutActivator;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/utils/platform_target.dart' show isMacOS;

/// Local-only preference key for customized in-app shortcuts.
///
/// The value is a JSON object mapping an action name to a serialized binding,
/// storing only actions that differ from their defaults. It lives in
/// SharedPreferences (device-local, never synced with an account).
const kShortcutBindingsPrefKey = 'r9_shortcut_bindings';

/// The in-app actions that can be rebound. These are the shortcuts the R9
/// shell, composer, capture surface and search page actually handle.
enum ShortcutAction { newTodo, newEvent, search, close }

/// One keyboard combination: a non-modifier [key] plus the modifiers held at
/// the same time.
///
/// [primary] is the cross-platform "command" modifier: it matches either Ctrl
/// or Meta (Cmd / Win). That preserves the original Ctrl+K / Cmd+K search
/// binding on every platform.
class ShortcutBinding implements ShortcutActivator {
  const ShortcutBinding({
    required this.key,
    this.primary = false,
    this.alt = false,
    this.shift = false,
  });

  final LogicalKeyboardKey key;
  final bool primary;
  final bool alt;
  final bool shift;

  /// Whether [event] is a fresh key-down of [key] with exactly these
  /// modifiers. Repeats are ignored, matching the original shell handler.
  bool matches(KeyEvent event, HardwareKeyboard state) {
    if (event is! KeyDownEvent) return false;
    if (event.logicalKey != key) return false;
    final primaryDown = state.isControlPressed || state.isMetaPressed;
    return primary == primaryDown &&
        alt == state.isAltPressed &&
        shift == state.isShiftPressed;
  }

  @override
  Iterable<LogicalKeyboardKey> get triggers => <LogicalKeyboardKey>[key];

  @override
  bool accepts(KeyEvent event, HardwareKeyboard state) =>
      matches(event, state);

  @override
  String debugDescribeKeys() => label();

  /// Stable serialization used in SharedPreferences: modifiers in a fixed
  /// order, then the logical key id as hex.
  String serialize() {
    final parts = <String>[
      if (primary) 'primary',
      if (alt) 'alt',
      if (shift) 'shift',
      '0x${key.keyId.toRadixString(16)}',
    ];
    return parts.join('+');
  }

  /// Parses [serialize] output. Returns null for anything malformed, an
  /// unknown or repeated modifier, a modifier key as the trigger, or a key
  /// that cannot be bound.
  static ShortcutBinding? tryParse(String raw) {
    final parts = raw.split('+');
    if (parts.isEmpty) return null;
    final keyToken = parts.last;
    if (!keyToken.startsWith('0x')) return null;
    final keyId = int.tryParse(keyToken.substring(2), radix: 16);
    if (keyId == null) return null;
    final key = LogicalKeyboardKey.findKeyByKeyId(keyId);
    if (key == null || !isBindableShortcutKey(key)) return null;
    var primary = false;
    var alt = false;
    var shift = false;
    for (final token in parts.take(parts.length - 1)) {
      switch (token) {
        case 'primary':
          if (primary) return null;
          primary = true;
        case 'alt':
          if (alt) return null;
          alt = true;
        case 'shift':
          if (shift) return null;
          shift = true;
        default:
          return null;
      }
    }
    return ShortcutBinding(key: key, primary: primary, alt: alt, shift: shift);
  }

  /// Display label, e.g. `Ctrl+Shift+K` (or `⌘⇧K` on macOS).
  String label({bool macOS = false}) {
    final parts = <String>[
      if (primary) macOS ? '⌘' : 'Ctrl',
      if (alt) macOS ? '⌥' : 'Alt',
      if (shift) macOS ? '⇧' : 'Shift',
      shortcutKeyLabel(key),
    ];
    return parts.join(macOS ? '' : '+');
  }

  @override
  bool operator ==(Object other) =>
      other is ShortcutBinding &&
      other.key == key &&
      other.primary == primary &&
      other.alt == alt &&
      other.shift == shift;

  @override
  int get hashCode => Object.hash(key, primary, alt, shift);

  @override
  String toString() => serialize();
}

/// Keys that only modify other keys or toggle locks; they cannot trigger a
/// shortcut and recording waits for the real key.
bool isShortcutModifierKey(LogicalKeyboardKey key) => switch (key) {
  LogicalKeyboardKey.control ||
  LogicalKeyboardKey.controlLeft ||
  LogicalKeyboardKey.controlRight ||
  LogicalKeyboardKey.shift ||
  LogicalKeyboardKey.shiftLeft ||
  LogicalKeyboardKey.shiftRight ||
  LogicalKeyboardKey.alt ||
  LogicalKeyboardKey.altLeft ||
  LogicalKeyboardKey.altRight ||
  LogicalKeyboardKey.meta ||
  LogicalKeyboardKey.metaLeft ||
  LogicalKeyboardKey.metaRight ||
  LogicalKeyboardKey.capsLock ||
  LogicalKeyboardKey.numLock ||
  LogicalKeyboardKey.scrollLock ||
  LogicalKeyboardKey.fn => true,
  _ => false,
};

/// Human-readable key name used by [ShortcutBinding.label]. Printable keys
/// keep their character; special keys get short conventional names. Unknown
/// keys return an empty string.
String shortcutKeyLabel(LogicalKeyboardKey key) {
  if (key == LogicalKeyboardKey.escape) return 'Esc';
  if (key == LogicalKeyboardKey.space) return 'Space';
  if (key == LogicalKeyboardKey.enter ||
      key == LogicalKeyboardKey.numpadEnter) {
    return 'Enter';
  }
  if (key == LogicalKeyboardKey.tab) return 'Tab';
  if (key == LogicalKeyboardKey.backspace) return 'Backspace';
  if (key == LogicalKeyboardKey.delete) return 'Delete';
  if (key == LogicalKeyboardKey.insert) return 'Insert';
  if (key == LogicalKeyboardKey.home) return 'Home';
  if (key == LogicalKeyboardKey.end) return 'End';
  if (key == LogicalKeyboardKey.pageUp) return 'PgUp';
  if (key == LogicalKeyboardKey.pageDown) return 'PgDn';
  if (key == LogicalKeyboardKey.arrowUp) return '↑';
  if (key == LogicalKeyboardKey.arrowDown) return '↓';
  if (key == LogicalKeyboardKey.arrowLeft) return '←';
  if (key == LogicalKeyboardKey.arrowRight) return '→';
  if (key == LogicalKeyboardKey.minus) return '-';
  if (key == LogicalKeyboardKey.equal) return '=';
  if (key == LogicalKeyboardKey.bracketLeft) return '[';
  if (key == LogicalKeyboardKey.bracketRight) return ']';
  if (key == LogicalKeyboardKey.backslash) return '\\';
  if (key == LogicalKeyboardKey.semicolon) return ';';
  if (key == LogicalKeyboardKey.quote) return "'";
  if (key == LogicalKeyboardKey.comma) return ',';
  if (key == LogicalKeyboardKey.period) return '.';
  if (key == LogicalKeyboardKey.slash) return '/';
  if (key == LogicalKeyboardKey.backquote) return '`';
  return key.keyLabel;
}

/// Whether [key] can be the trigger of a binding. Modifier/lock keys and keys
/// without a printable label are rejected.
bool isBindableShortcutKey(LogicalKeyboardKey key) {
  if (isShortcutModifierKey(key)) return false;
  return shortcutKeyLabel(key).isNotEmpty;
}

/// Display label for the current platform (⌘ on macOS, Ctrl elsewhere).
String shortcutBindingLabel(ShortcutBinding binding) =>
    binding.label(macOS: isMacOS);

/// Compact badge label for a UI hint: the binding's platform label, so the
/// default search binding reads `Ctrl+K` on Windows/Linux and `⌘K` on macOS.
String shortcutBadgeLabel(ShortcutBinding binding) =>
    shortcutBindingLabel(binding);

/// The factory defaults, identical to the fixed shortcuts the app shipped
/// before customization: N, E, Ctrl/Cmd+K and Esc.
const Map<ShortcutAction, ShortcutBinding> defaultShortcutBindings = {
  ShortcutAction.newTodo: ShortcutBinding(key: LogicalKeyboardKey.keyN),
  ShortcutAction.newEvent: ShortcutBinding(key: LogicalKeyboardKey.keyE),
  ShortcutAction.search: ShortcutBinding(
    key: LogicalKeyboardKey.keyK,
    primary: true,
  ),
  ShortcutAction.close: ShortcutBinding(key: LogicalKeyboardKey.escape),
};

/// Returns the other action already using [binding], or null when the
/// combination is free.
ShortcutAction? findShortcutConflict(
  Map<ShortcutAction, ShortcutBinding> bindings,
  ShortcutAction action,
  ShortcutBinding binding,
) {
  for (final other in ShortcutAction.values) {
    if (other == action) continue;
    if (bindings[other] == binding) return other;
  }
  return null;
}

/// Why a candidate binding is not accepted for an action.
enum ShortcutBindingIssue {
  /// The trigger is a modifier/lock key or a key with no readable name.
  unsupportedKey,

  /// A combination with Ctrl/Cmd or Alt is required so the shortcut cannot
  /// hijack ordinary typing.
  needsModifier,

  /// Bare Esc is reserved for the Close / dismiss action.
  reservedKey,
}

/// Validates [binding] for [action] independent of the other actions.
///
/// Search is handled before the shell's text-field guard (like the original
/// Ctrl/Cmd+K), so it must carry Ctrl/Cmd or Alt; otherwise typing that letter
/// would toggle Search. Close is also handled before the guard and stays live
/// while typing, so it only accepts bare Esc (the original default) or a
/// combination with Ctrl/Cmd or Alt. New to-do/event run after the guard and
/// may stay bare like their N/E defaults. Bare Esc is reserved for Close.
ShortcutBindingIssue? validateShortcutBinding(
  ShortcutAction action,
  ShortcutBinding binding,
) {
  if (!isBindableShortcutKey(binding.key)) {
    return ShortcutBindingIssue.unsupportedKey;
  }
  final hasCommand = binding.primary || binding.alt;
  if (action == ShortcutAction.search && !hasCommand) {
    return ShortcutBindingIssue.needsModifier;
  }
  if (action == ShortcutAction.close &&
      binding.key != LogicalKeyboardKey.escape &&
      !hasCommand) {
    return ShortcutBindingIssue.needsModifier;
  }
  if (action != ShortcutAction.close &&
      binding.key == LogicalKeyboardKey.escape &&
      !hasCommand) {
    return ShortcutBindingIssue.reservedKey;
  }
  return null;
}

/// Rebuilds a conflict-free binding map from stored overrides.
///
/// Unknown actions/keys and bindings that violate [validateShortcutBinding]
/// are ignored. If the stored overrides create a conflict, every action
/// involved falls back to its default; if that still conflicts (a hand-edited
/// swap that collides with a default), all actions return to defaults.
Map<ShortcutAction, ShortcutBinding> normalizeShortcutBindings(
  Map<String, String>? stored,
) {
  final tentative = Map<ShortcutAction, ShortcutBinding>.of(
    defaultShortcutBindings,
  );
  if (stored != null) {
    for (final action in ShortcutAction.values) {
      final raw = stored[action.name];
      if (raw == null) continue;
      final binding = ShortcutBinding.tryParse(raw);
      if (binding == null) continue;
      if (validateShortcutBinding(action, binding) != null) continue;
      tentative[action] = binding;
    }
  }
  bool hasConflict(Map<ShortcutAction, ShortcutBinding> map) {
    final seen = <ShortcutBinding>{};
    for (final binding in map.values) {
      if (!seen.add(binding)) return true;
    }
    return false;
  }

  if (!hasConflict(tentative)) return tentative;
  final conflicting = <ShortcutAction>{};
  for (final a in ShortcutAction.values) {
    for (final b in ShortcutAction.values) {
      if (a != b && tentative[a] == tentative[b]) {
        conflicting
          ..add(a)
          ..add(b);
      }
    }
  }
  for (final action in conflicting) {
    tentative[action] = defaultShortcutBindings[action]!;
  }
  if (!hasConflict(tentative)) return tentative;
  return Map<ShortcutAction, ShortcutBinding>.of(defaultShortcutBindings);
}

/// Decodes the stored JSON override map. Returns null when absent or invalid.
Map<String, String>? decodeStoredShortcutBindings(String? raw) {
  if (raw == null || raw.isEmpty) return null;
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! Map) return null;
    final result = <String, String>{};
    decoded.forEach((key, value) {
      if (key is String && value is String) result[key] = value;
    });
    return result;
  } catch (error) {
    debugPrint('shortcut bindings: decode failed: $error');
    return null;
  }
}

/// Encodes only the actions that differ from their defaults; returns null when
/// everything is at its default (so the preference key can be removed).
String? encodeShortcutOverrides(
  Map<ShortcutAction, ShortcutBinding> bindings,
) {
  final overrides = <String, String>{};
  for (final action in ShortcutAction.values) {
    final binding = bindings[action]!;
    if (binding != defaultShortcutBindings[action]) {
      overrides[action.name] = binding.serialize();
    }
  }
  if (overrides.isEmpty) return null;
  return jsonEncode(overrides);
}

bool _sameBindings(
  Map<ShortcutAction, ShortcutBinding> a,
  Map<ShortcutAction, ShortcutBinding> b,
) {
  for (final action in ShortcutAction.values) {
    if (a[action] != b[action]) return false;
  }
  return true;
}

/// True while a text field owns focus, i.e. the user is typing.
///
/// The original shell checked `primaryFocus.context.widget is EditableText`,
/// but Flutter attaches a TextField's node to the inner `Focus` widget, so
/// that test was always false; looking for the enclosing [EditableTextState]
/// is the check the home-widget refresh path already relies on.
bool isEditingFocusActive() {
  final focus = FocusManager.instance.primaryFocus;
  return focus?.context?.findAncestorStateOfType<EditableTextState>() != null;
}

/// True while an active text field has an unfinished IME composition (e.g.
/// pinyin/kana candidate selection). Shell shortcuts should yield to the IME
/// so they never dismiss overlays or steal keystrokes mid-word.
bool isImeComposingActive() {
  final focus = FocusManager.instance.primaryFocus;
  final editable = focus?.context
      ?.findAncestorStateOfType<EditableTextState>();
  if (editable == null) return false;
  final composing = editable.textEditingValue.composing;
  return composing.isValid && !composing.isCollapsed;
}

/// Whether [binding] triggers [action] for [event].
///
/// The default Search binding (Ctrl/Cmd+K) keeps its loose Shift/Alt handling;
/// the default single-key bindings (N/E/Esc) require no Ctrl/Meta/Alt so
/// chords like Ctrl+N, Alt+E or Ctrl+Esc never fire them by accident. A
/// customized binding always matches its exact modifiers.
bool shortcutMatches(
  ShortcutAction action,
  ShortcutBinding binding,
  KeyEvent event,
  HardwareKeyboard state,
) {
  if (event is! KeyDownEvent) return false;
  final fallback = defaultShortcutBindings[action];
  if (binding == fallback) {
    if (action == ShortcutAction.search) {
      return (state.isControlPressed || state.isMetaPressed) &&
          event.logicalKey == binding.key;
    }
    return !state.isControlPressed &&
        !state.isMetaPressed &&
        !state.isAltPressed &&
        event.logicalKey == binding.key;
  }
  return binding.matches(event, state);
}

/// Resolves which shell action (if any) [event] triggers under [bindings].
///
/// Priority and guards mirror the original shell handler: IME composition is
/// ignored first, Search and Close are recognised next (Close even while
/// typing), while New to-do/event only fire in a real desktop workspace with no
/// text field focused, no composer, no auxiliary overlay, no detail and not on
/// the Me hub. The caller still owns the action bodies (toggling Search,
/// closing the topmost layer, opening the composer).
ShortcutAction? matchShellShortcut(
  Map<ShortcutAction, ShortcutBinding> bindings,
  KeyEvent event,
  HardwareKeyboard state, {
  required bool desktop,
  required bool typing,
  required bool composerOpen,
  required bool auxSurface,
  required bool hasDetail,
  required bool onMe,
  bool? composing,
}) {
  if (event is! KeyDownEvent) return null;
  if (composing ?? isImeComposingActive()) return null;
  if (shortcutMatches(
    ShortcutAction.search,
    bindings[ShortcutAction.search]!,
    event,
    state,
  )) {
    return ShortcutAction.search;
  }
  if (shortcutMatches(
    ShortcutAction.close,
    bindings[ShortcutAction.close]!,
    event,
    state,
  )) {
    return ShortcutAction.close;
  }
  if (typing || composerOpen || auxSurface || hasDetail || onMe) return null;
  if (!desktop) return null;
  if (shortcutMatches(
    ShortcutAction.newTodo,
    bindings[ShortcutAction.newTodo]!,
    event,
    state,
  )) {
    return ShortcutAction.newTodo;
  }
  if (shortcutMatches(
    ShortcutAction.newEvent,
    bindings[ShortcutAction.newEvent]!,
    event,
    state,
  )) {
    return ShortcutAction.newEvent;
  }
  return null;
}

/// Shortcuts map for surfaces whose Esc used to hard-dismiss (composer and L0
/// capture): the configured Close binding now triggers [DismissIntent].
Map<ShortcutActivator, Intent> r9DismissShortcuts(WidgetRef ref) {
  final close = ref.watch(shortcutBindingsProvider)[ShortcutAction.close]!;
  return {close: const DismissIntent()};
}

final shortcutBindingsProvider =
    NotifierProvider<
      ShortcutBindingsNotifier,
      Map<ShortcutAction, ShortcutBinding>
    >(ShortcutBindingsNotifier.new);

class ShortcutBindingsNotifier
    extends Notifier<Map<ShortcutAction, ShortcutBinding>> {
  bool _disposed = false;
  bool _touched = false;

  @override
  Map<ShortcutAction, ShortcutBinding> build() {
    ref.onDispose(() => _disposed = true);
    Future.microtask(_load);
    return Map<ShortcutAction, ShortcutBinding>.of(defaultShortcutBindings);
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final stored = decodeStoredShortcutBindings(
        prefs.getString(kShortcutBindingsPrefKey),
      );
      if (_disposed || _touched || stored == null) return;
      final normalized = normalizeShortcutBindings(stored);
      if (!_sameBindings(normalized, defaultShortcutBindings)) {
        state = normalized;
      }
    } catch (error) {
      debugPrint('shortcut bindings: load failed: $error');
    }
  }

  /// Applies [binding] to [action] and persists immediately. Returns the
  /// conflicting action without changing state when another action already
  /// owns the combination.
  Future<ShortcutAction?> update(
    ShortcutAction action,
    ShortcutBinding binding,
  ) async {
    final conflict = findShortcutConflict(state, action, binding);
    if (conflict != null) return conflict;
    if (state[action] == binding) return null;
    _touched = true;
    state = {...state, action: binding};
    await _persist();
    return null;
  }

  /// Restores every shortcut to its default and clears the stored overrides.
  Future<void> resetToDefaults() async {
    _touched = true;
    state = Map<ShortcutAction, ShortcutBinding>.of(defaultShortcutBindings);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(kShortcutBindingsPrefKey);
    } catch (error) {
      debugPrint('shortcut bindings: reset failed: $error');
    }
  }

  Future<void> _persist() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final encoded = encodeShortcutOverrides(state);
      if (encoded == null) {
        await prefs.remove(kShortcutBindingsPrefKey);
      } else {
        await prefs.setString(kShortcutBindingsPrefKey, encoded);
      }
    } catch (error) {
      debugPrint('shortcut bindings: save failed: $error');
    }
  }
}
