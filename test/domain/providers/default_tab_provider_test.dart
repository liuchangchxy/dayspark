import 'package:dayspark/domain/navigation/start_view.dart';
import 'package:dayspark/ui/r9/state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('start page (unified with workspace views)', () {
    test('maps retired AppTab values and current view names to R9View', () {
      expect(parseStartView(null), R9View.today);
      expect(parseStartView('action'), R9View.today);
      expect(parseStartView('today'), R9View.today);
      expect(parseStartView('todos'), R9View.todo);
      expect(parseStartView('todo'), R9View.todo);
      expect(parseStartView('calendar'), R9View.calendar);
      expect(parseStartView('me'), R9View.me);
      expect(parseStartView('unknown'), R9View.today);
    });

    test('workspace restores the start view, including Me', () async {
      SharedPreferences.setMockInitialValues({'default_tab': 'me'});
      final container = ProviderContainer();
      addTearDown(container.dispose);

      expect(container.read(r9WorkspaceProvider).startView, R9View.today);
      await pumpEventQueue();
      expect(container.read(r9WorkspaceProvider).startView, R9View.me);
    });

    test('workspace migrates the legacy todos preference', () async {
      SharedPreferences.setMockInitialValues({'default_tab': 'todos'});
      final container = ProviderContainer();
      addTearDown(container.dispose);

      container.read(r9WorkspaceProvider.notifier);
      await pumpEventQueue();
      expect(container.read(r9WorkspaceProvider).startView, R9View.todo);
    });

    test('setStartView persists an R9View name', () async {
      SharedPreferences.setMockInitialValues({});
      final container = ProviderContainer();
      addTearDown(container.dispose);

      await pumpEventQueue();
      container.read(r9WorkspaceProvider.notifier).setStartView(R9View.calendar);
      expect(container.read(r9WorkspaceProvider).startView, R9View.calendar);
      await pumpEventQueue();
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(defaultTabPrefKey), 'calendar');

      container.read(r9WorkspaceProvider.notifier).setStartView(R9View.me);
      expect(container.read(r9WorkspaceProvider).startView, R9View.me);
      await pumpEventQueue();
      expect(prefs.getString(defaultTabPrefKey), 'me');
    });

    test('dock order is shared and reset restores the default', () async {
      SharedPreferences.setMockInitialValues({});
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final notifier = container.read(r9WorkspaceProvider.notifier);
      await pumpEventQueue();

      notifier.reorderDock(0, 2);
      await pumpEventQueue();
      expect(container.read(r9WorkspaceProvider).dockOrder, [
        R9View.todo,
        R9View.calendar,
        R9View.today,
        R9View.me,
      ]);
      final prefs = await SharedPreferences.getInstance();
      expect(
        prefs.getString('r9_workspace_dock_order'),
        'todo,calendar,today,me',
      );

      notifier.resetDockOrder();
      await pumpEventQueue();
      expect(
        container.read(r9WorkspaceProvider).dockOrder,
        R9Workspace.defaultDockOrder,
      );
      expect(
        prefs.getString('r9_workspace_dock_order'),
        'today,todo,calendar,me',
      );
    });
  });
}
