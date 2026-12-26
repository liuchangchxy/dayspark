import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:dayspark/infrastructure/platform/notification_service.dart';

/// A cold-start toast activation (Windows COM LocalServer32, or a launch
/// detail reported by init()) can reach NotificationService before the shell
/// has attached its handlers. The response must be kept, not dropped.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  NotificationResponse tapResponse() => NotificationResponse(
    notificationResponseType: NotificationResponseType.selectedNotification,
    id: 17,
    payload: NotificationPayload(
      parentType: 'todo',
      parentId: 3,
      reminderId: 7,
      kind: NotificationKind.series,
      fireAt: DateTime(2026, 6, 1, 12),
    ).encode(),
  );

  tearDown(() {
    final service = NotificationService();
    service.onNotificationTapped = null;
    service.onNotificationAction = null;
  });

  test('a tap before handlers are wired is delivered when they attach', () {
    final service = NotificationService();
    service.onNotificationTapped = null;
    service.onNotificationAction = null;

    var taps = 0;
    int? parentId;
    String? parentType;
    service.handleResponseForTest(tapResponse());
    expect(taps, 0);

    service.onNotificationTapped = (id, type, {occurrenceId}) async {
      taps++;
      parentId = id;
      parentType = type;
    };
    expect(taps, 1);
    expect(parentId, 3);
    expect(parentType, 'todo');
  });

  test('a tap delivered after a handler is attached is not buffered', () {
    final service = NotificationService();
    var taps = 0;
    service.onNotificationTapped = (id, type, {occurrenceId}) async {
      taps++;
    };
    service.handleResponseForTest(tapResponse());
    expect(taps, 1);
  });

  test('an action waits for the action handler, not the tap handler', () {
    final service = NotificationService();
    service.onNotificationTapped = null;
    service.onNotificationAction = null;

    var taps = 0;
    var actions = 0;
    final action = NotificationResponse(
      notificationResponseType:
          NotificationResponseType.selectedNotificationAction,
      id: 17,
      actionId: NotificationActions.snooze,
      payload:
          '${NotificationActions.snooze}|${NotificationPayload(parentType: 'todo', parentId: 3, reminderId: 7, kind: NotificationKind.series, fireAt: DateTime(2026, 6, 1, 12)).encode()}',
    );
    service.handleResponseForTest(action);
    service.onNotificationTapped = (id, type, {occurrenceId}) async {
      taps++;
    };
    expect(taps, 0);
    expect(actions, 0);

    service.onNotificationAction =
        (actionId, id, type, reminderId, {occurrenceId}) async {
          actions++;
        };
    expect(actions, 1);
    expect(taps, 0);
  });
}
