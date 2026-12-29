import 'dart:convert';

import 'package:crypto/crypto.dart';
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

  group('loadOrCreateDeviceId', () {
    test('uses default key when accountIdentity is absent or empty', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();

      final id = await loadOrCreateDeviceId(prefs);
      expect(prefs.getString('sync_device_id'), id);
      expect(await loadOrCreateDeviceId(prefs, accountIdentity: ''), id);
    });

    test('uses deterministic SHA-256 prefix key for accountIdentity', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      const identity = 'https://sync.example.com|user-123';
      final expectedHash = sha256
          .convert(utf8.encode(identity))
          .toString()
          .substring(0, 16);
      final expectedKey = 'sync_device_id_$expectedHash';

      final created = await loadOrCreateDeviceId(
        prefs,
        accountIdentity: identity,
      );
      expect(prefs.getString(expectedKey), created);
      expect(
        await loadOrCreateDeviceId(prefs, accountIdentity: identity),
        created,
      );
    });

    test('migrates existing device id from legacy hashCode key', () async {
      const identity = 'https://sync.example.com|legacy-user';
      final legacyKey = 'sync_device_id_${identity.hashCode.abs()}';
      final expectedHash = sha256
          .convert(utf8.encode(identity))
          .toString()
          .substring(0, 16);
      final expectedKey = 'sync_device_id_$expectedHash';

      SharedPreferences.setMockInitialValues({legacyKey: 'legacy-device-id'});
      final prefs = await SharedPreferences.getInstance();

      final resolved = await loadOrCreateDeviceId(
        prefs,
        accountIdentity: identity,
      );
      expect(resolved, 'legacy-device-id');
      expect(prefs.getString(expectedKey), 'legacy-device-id');
      expect(prefs.getString(legacyKey), 'legacy-device-id');
    });
  });
}
