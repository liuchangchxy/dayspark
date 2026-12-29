import 'package:dayspark/l10n/r9_locale.dart';
import 'package:dayspark/l10n/r9_strings.dart';
import 'package:dayspark/ui/r9/state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() => R9Locale.code = 'zh');

  /// Waits for the notifier's microtask `_restore` (which awaits the
  /// SharedPreferences platform channel) to apply saved values.
  Future<void> settleRestore(ProviderContainer container) async {
    container.read(r9WorkspaceProvider.notifier);
    await pumpEventQueue();
    await Future<void>.delayed(Duration.zero);
    await pumpEventQueue();
  }

  test('includeSubtasks defaults to true and copyWith preserves it', () {
    SharedPreferences.setMockInitialValues({});
    final workspace = R9Workspace(browseDate: DateTime(2026, 12, 29));
    expect(workspace.includeSubtasks, isTrue);
    expect(
      workspace.copyWith(todoMode: R9TodoMode.due).includeSubtasks,
      isTrue,
    );
    expect(workspace.copyWith(includeSubtasks: false).includeSubtasks, isFalse);
  });

  test('setIncludeSubtasks persists and survives a restart', () async {
    SharedPreferences.setMockInitialValues({});
    final container = ProviderContainer();
    addTearDown(container.dispose);

    expect(container.read(r9WorkspaceProvider).includeSubtasks, isTrue);
    await settleRestore(container);
    expect(container.read(r9WorkspaceProvider).includeSubtasks, isTrue);

    final notifier = container.read(r9WorkspaceProvider.notifier);
    notifier.openTodo(42);
    notifier.setIncludeSubtasks(false);
    expect(container.read(r9WorkspaceProvider).includeSubtasks, isFalse);
    // Changing the display preference must not close an open detail.
    expect(container.read(r9WorkspaceProvider).todoDetailId, 42);

    await pumpEventQueue();
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('r9_workspace_include_subtasks'), isFalse);

    // Simulate a restart: re-seed mock prefs from the saved snapshot and build
    // a fresh ProviderContainer.
    final saved = {
      for (final key in prefs.getKeys()) key: prefs.get(key)!,
    };
    SharedPreferences.setMockInitialValues(saved);
    final restarted = ProviderContainer();
    addTearDown(restarted.dispose);
    await settleRestore(restarted);
    expect(restarted.read(r9WorkspaceProvider).includeSubtasks, isFalse);

    restarted.read(r9WorkspaceProvider.notifier).setIncludeSubtasks(true);
    await pumpEventQueue();
    final restartedPrefs = await SharedPreferences.getInstance();
    expect(restartedPrefs.getBool('r9_workspace_include_subtasks'), isTrue);

    SharedPreferences.setMockInitialValues({
      for (final key in restartedPrefs.getKeys())
        key: restartedPrefs.get(key)!,
    });
    final restartedAgain = ProviderContainer();
    addTearDown(restartedAgain.dispose);
    await settleRestore(restartedAgain);
    expect(restartedAgain.read(r9WorkspaceProvider).includeSubtasks, isTrue);
  });

  test('hierarchy copy has exact Chinese and English wording', () {
    R9Locale.code = 'zh';
    expect(r9s.includeSubtasks, '包含子任务');
    expect(r9s.onlyTopLevel, '仅顶层');
    expect(r9s.openItemsTopLevel(3), '3 项顶层未完成');
    expect(r9s.descendantOpen(2), '2 项未完成');
    expect(r9s.descendantAllDone, '已全部结束');
    expect(r9s.descendantScopeHint, '含所有层级的子任务');
    expect(r9s.parentPathSeparator, ' › ');

    R9Locale.code = 'en';
    expect(r9s.includeSubtasks, 'Include subtasks');
    expect(r9s.onlyTopLevel, 'Top level only');
    expect(r9s.openItemsTopLevel(3), '3 top-level open');
    expect(r9s.descendantOpen(2), '2 open');
    expect(r9s.descendantAllDone, 'All finished');
    expect(r9s.descendantScopeHint, 'Includes subtasks at every level');
    expect(r9s.parentPathSeparator, ' › ');
  });
}
