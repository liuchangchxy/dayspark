import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:dayspark/domain/sync/sync_config.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('PrefsSyncCursorStore.clear removes every capability key', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final store = PrefsSyncCursorStore(prefs);
    await store.write(42);
    await store.writeTaskAllocationCapabilityState(true);
    await store.writeTodoRecurrenceCapabilityState(true);
    await store.writeTaskInstanceStateCapabilityState(true);
    await store.writeReminderTagAttachmentCapabilityState(true);
    await store.writeCalendarEntityState(true);
    await store.writeEventTimezoneBackfillState(true);

    await store.clear();

    expect(await store.read(), isNull);
    expect(await store.readTaskAllocationCapabilityState(), isNull);
    expect(await store.readTodoRecurrenceCapabilityState(), isNull);
    expect(await store.readTaskInstanceStateCapabilityState(), isNull);
    expect(await store.readReminderTagAttachmentCapabilityState(), isNull);
    expect(await store.readCalendarEntityState(), isNull);
    expect(await store.readEventTimezoneBackfillState(), isNull);
  });
}
